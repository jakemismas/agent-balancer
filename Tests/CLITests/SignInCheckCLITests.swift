import Foundation
import Testing

@testable import Core

/// `signin-check` and the sign-in end of `status --json`, end to end against the fake `claude`.
@Suite struct SignInCheckCLITests {
    func login() -> Account {
        Account(
            label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
            expectedPlanTier: "max_20x")
    }

    func token() -> Account {
        Account(
            label: "pool-a", kind: Kind.token, role: Role.pool, email: "note@example.com",
            tokenCreatedAt: ISO8601DateFormatter().string(
                from: Date().addingTimeInterval(-360 * 86_400)))
    }

    func setUp(_ accounts: [Account], installFake: Bool = true) throws -> CLIHome {
        let cli = try CLIHome(installFake: installFake)
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: accounts)
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        return cli
    }

    static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// Stages a signed-in answer whose later end is `later`, and a text line whose earlier day
    /// is `earlier` (none when nil).
    func stage(_ cli: CLIHome, later: Date, earlier: Date?) throws {
        try cli.fake(
            "auth.json",
            #"{"loggedIn":true,"email":"main@example.com","planTier":"max_20x","loginExpiresAt":"\#(Self.iso(later))"}"#
        )
        if let earlier {
            try cli.fake(
                "auth-text.txt",
                "Login method: Claude account\nEmail: main@example.com\n"
                    + "Sign-in ends: between \(Self.day(earlier)) and \(Self.day(later)) "
                    + "(\(Self.iso(later)))\n")
        }
    }

    func rows(_ out: Support.Output) throws -> [[String: Any]] {
        let object = try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
        return try #require(object["accounts"] as? [[String: Any]])
    }

    func args(_ cli: CLIHome) -> [String] {
        cli.fakeRecord("args.log").split(separator: "\n").map(String.init)
    }

    /// A check that began first and ended last is older news than one that began later, so it is
    /// dated when it began and not when it ended.
    @Test func aCheckThatBeganBeforeANewerOneAndEndedAfterItLeavesTheNewerSignIn() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        try cli.fakeFixture("logged_out", exit: 1)
        try cli.fake("hold-auth", "")
        let slow = SignInRace.started(cli, ["signin-check"])
        #expect(SignInRace.waitUntil { SignInRace.faked(cli, "held-auth") })
        // A check is dated to the second, so the newer one begins in a later second.
        Thread.sleep(forTimeInterval: 1.2)
        try cli.fakeFixture("logged_in")
        #expect(try cli.run(["signin-check"]).status == 0)
        try cli.fakeFixture("logged_out", exit: 1)
        try cli.fake("go-auth", "")
        #expect(SignInRace.waitUntil { slow.isDone })
        let file = try EventLog.decoder().decode(
            CurrentFile.self, from: Data(cli.read("state/current.json").utf8))
        #expect(file.accounts["main"]?.signInCheck == "signed_in")
    }

    @Test func theCheckRunsAuthStatusOnlyAndNeverAProbe() throws {
        let cli = try setUp([login(), token()])
        defer { cli.cleanup() }
        let later = Date().addingTimeInterval(20 * 86_400)
        try stage(cli, later: later, earlier: Date().addingTimeInterval(18 * 86_400))
        let out = try cli.run(["signin-check"])
        #expect(out.status == 0)
        let log = args(cli)
        #expect(log.contains("auth status --json") && log.contains("auth status --text"))
        #expect(log.allSatisfy { $0.hasPrefix("auth status") }, "\(log)")
        #expect(!cli.fakeRecord("args.log").contains("-p"))
    }

    @Test func theCheckStoresTheTextEndAndStatusReadsIt() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        let later = Date().addingTimeInterval(20 * 86_400)
        let earlier = Date().addingTimeInterval(18 * 86_400)
        try stage(cli, later: later, earlier: earlier)
        #expect(try cli.run(["signin-check"]).status == 0)
        let cached = try rows(try cli.run(["status", "--json", "--cached"]))
        let sign = try #require(cached.first?["signIn"] as? [String: Any])
        #expect(sign["endsSource"] as? String == "auth-text")
        let ends = try #require(sign["endsAt"] as? String)
        #expect(ends.hasPrefix(Self.day(earlier)))
        #expect((sign["latestEndsAt"] as? String)?.isEmpty == false)
        #expect(sign["level"] as? String == "ok" && sign["command"] is NSNull)
        // The file the app reads carries it too.
        #expect(cli.read("state/status.json").contains("\"endsSource\" : \"auth-text\""))
    }

    @Test func aMissingTextLineFallsBackToTheJSONEnd() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        try stage(cli, later: Date().addingTimeInterval(2 * 86_400), earlier: nil)
        #expect(try cli.run(["signin-check"]).status == 0)
        let sign = try #require(
            try rows(try cli.run(["status", "--json", "--cached"])).first?["signIn"]
                as? [String: Any])
        #expect(sign["endsSource"] as? String == "auth-json" && sign["latestEndsAt"] is NSNull)
        #expect(sign["level"] as? String == "warning")
        #expect(sign["command"] as? String == "claude auth login")
    }

    @Test func aLineThatDoesNotParseFallsBackToTheJSONEnd() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        try stage(cli, later: Date().addingTimeInterval(10 * 86_400), earlier: nil)
        try cli.fake("auth-text.txt", "Sign-in ends: between soon and later\n")
        #expect(try cli.run(["signin-check"]).status == 0)
        let sign = try #require(
            try rows(try cli.run(["status", "--json", "--cached"])).first?["signIn"]
                as? [String: Any])
        #expect(sign["endsSource"] as? String == "auth-json")
        #expect(sign["level"] as? String == "notice")
    }

    @Test func aTokenAccountIsEstimatedWithNoCommandRunForIt() throws {
        let cli = try setUp([token()])
        defer { cli.cleanup() }
        try TokenStore.save(
            context: ToolContext(home: cli.home, ambient: [:]), label: "pool-a",
            token: Canary.realShapeToken())
        #expect(try cli.run(["signin-check"]).status == 0)
        #expect(args(cli).isEmpty)
        let sign = try #require(
            try rows(try cli.run(["status", "--json", "--cached"])).first?["signIn"]
                as? [String: Any])
        #expect(sign["endsSource"] as? String == "token-estimate")
        #expect(sign["level"] as? String == "notice")
        #expect(sign["command"] as? String == "agent-balancer login pool-a")
    }

    @Test func thePrintedLineNamesTheLevelAndTheCommand() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        try stage(
            cli, later: Date().addingTimeInterval(2 * 86_400),
            earlier: Date().addingTimeInterval(1 * 86_400))
        let out = try cli.run(["signin-check"])
        let text = String(decoding: out.stdout, as: UTF8.self)
        #expect(text.contains("main: sign-in warning, ends "))
        #expect(text.contains("Run `claude auth login`."))
    }

    /// The printed end is the day `status` and `doctor` show: the person's own day for an instant,
    /// and the stated day of Claude Code's text line everywhere.
    @Test func theEndOfAnInstantIsPrintedOnTheLocalDay() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        let end = try #require(ISO8601DateFormatter().date(from: "2099-12-25T03:02:00Z"))
        try stage(cli, later: end, earlier: nil)
        let out = try cli.run(["signin-check"], env: ["TZ": "America/Los_Angeles"])
        #expect(String(decoding: out.stdout, as: UTF8.self).contains("ends 2099-12-24"))
        let east = try cli.run(["signin-check"], env: ["TZ": "Pacific/Kiritimati"])
        #expect(String(decoding: east.stdout, as: UTF8.self).contains("ends 2099-12-25"))
    }

    @Test func theDayOfTheTextLineIsPrintedAsItIsInEveryZone() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        let later = try #require(ISO8601DateFormatter().date(from: "2099-12-25T03:02:00Z"))
        let earlier = try #require(ISO8601DateFormatter().date(from: "2099-12-20T00:00:00Z"))
        try stage(cli, later: later, earlier: earlier)
        let out = try cli.run(["signin-check"], env: ["TZ": "America/Los_Angeles"])
        // The later end is an instant, shown on the person's own day as `status` shows it.
        #expect(
            String(decoding: out.stdout, as: UTF8.self).contains("ends 2099-12-20 to 2099-12-24"))
        let east = try cli.run(["signin-check"], env: ["TZ": "Pacific/Kiritimati"])
        #expect(
            String(decoding: east.stdout, as: UTF8.self).contains("ends 2099-12-20 to 2099-12-25"))
    }

    // MARK: a check that could not be made, and one that found the account signed out

    /// A good check first, so a stored end exists.
    func checkedOnce() throws -> CLIHome {
        let cli = try setUp([login()])
        try stage(
            cli, later: Date().addingTimeInterval(2 * 86_400),
            earlier: Date().addingTimeInterval(1 * 86_400))
        #expect(try cli.run(["signin-check"]).status == 0)
        return cli
    }

    func text(_ out: Support.Output) -> String { String(decoding: out.stdout, as: UTF8.self) }

    func expectNotFresh(_ out: Support.Output, _ cli: CLIHome) throws {
        let said = text(out)
        #expect(out.status == 1, "\(said)")
        #expect(said.contains("main: sign-in check failed: "), "\(said)")
        #expect(said.contains("Not checked now. Stored from an earlier check: sign-in warning"))
        #expect(!said.contains("main: sign-in warning"), "\(said)")
        // The stored state stays.
        let row = try #require(try rows(try cli.run(["status", "--json", "--cached"])).first)
        #expect((row["signIn"] as? [String: Any])?["level"] as? String == "warning")
    }

    /// Without the guard the check would start the host's own `claude`.
    @Test(.enabled(if: Support.noHostClaude))
    func aMissingClaudeFailsTheCheckAndExitsOne() throws {
        let cli = try checkedOnce()
        defer { cli.cleanup() }
        try FileManager.default.removeItem(at: cli.fakePath)
        let out = try cli.run(["signin-check"])
        try expectNotFresh(out, cli)
        // The install step is shown whole, then the stored sign-in.
        #expect(text(out).contains("then run this command again."), "\(text(out))")
        #expect(!text(out).contains("..."), "\(text(out))")
    }

    @Test func aFailingClaudeFailsTheCheckAndExitsOne() throws {
        let cli = try checkedOnce()
        defer { cli.cleanup() }
        try cli.fake("auth.json", "")
        try cli.fake("auth.exit", "2")
        try expectNotFresh(try cli.run(["signin-check"]), cli)
    }

    @Test func outputThatDoesNotParseFailsTheCheckAndExitsOne() throws {
        let cli = try checkedOnce()
        defer { cli.cleanup() }
        try cli.fake("auth.json", "this is not a status\n")
        try cli.fake("auth.exit", "0")
        let out = try cli.run(["signin-check"])
        try expectNotFresh(out, cli)
        #expect(text(out).contains("not JSON"))
    }

    @Test func aFailedCheckWithNoStoredEndSaysNoEarlierEndIsStored() throws {
        // The fake is installed and answers with text that is not a status, so the runner uses it
        // first and never falls through to a claude on the host.
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        try cli.fake("auth.json", "this is not a status\n")
        try cli.fake("auth.exit", "0")
        let out = try cli.run(["signin-check"])
        #expect(out.status == 1)
        #expect(text(out).contains("No earlier sign-in end is stored."), "\(text(out))")
    }

    @Test func aSignedOutAnswerIsAFinishedCheckWithAnErrorAndExitsZero() throws {
        let cli = try checkedOnce()
        defer { cli.cleanup() }
        try cli.fakeFixture("logged_out", exit: 1)
        let out = try cli.run(["signin-check"])
        #expect(out.status == 0, "\(text(out))")
        #expect(text(out).contains("main: signed out, sign-in error. Run `claude auth login`."))
        #expect(!text(out).contains("check failed"))
        let sign = try #require(
            try rows(try cli.run(["status", "--json", "--cached"])).first?["signIn"]
                as? [String: Any])
        #expect(sign["level"] as? String == "error")
        #expect(sign["command"] as? String == "claude auth login")
    }

    @Test func anotherAccountsSignInIsNotReportedAsTheStoredEnd() throws {
        let cli = try checkedOnce()
        defer { cli.cleanup() }
        try cli.fakeFixture("wrong_account")
        let out = try cli.run(["signin-check"])
        #expect(out.status == 0, "\(text(out))")
        #expect(
            text(out)
                == "main: another account is signed in here. The stored end is from an earlier sign-in.\n",
            "\(text(out))")
    }

    @Test func anEndedAccountIsToldItEndedAndGetsNoLoginAdvice() throws {
        var ended = login()
        ended.endsAt = "2020-01-01"
        let cli = try setUp([ended])
        defer { cli.cleanup() }
        try cli.fakeFixture("logged_out", exit: 1)
        let out = try cli.run(["signin-check"])
        #expect(out.status == 0, "\(text(out))")
        #expect(text(out) == "main: account ended\n", "\(text(out))")
    }

    @Test func aSignedOutAnswerWithNoKnownEndStillGivesTheLevelAndCommand() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        try cli.fakeFixture("logged_out", exit: 1)
        let out = try cli.run(["signin-check"])
        #expect(out.status == 0, "\(text(out))")
        let sign = try #require(
            try rows(try cli.run(["status", "--json", "--cached"])).first?["signIn"]
                as? [String: Any])
        #expect(sign["level"] as? String == "error")
        #expect(sign["command"] as? String == "claude auth login")
        for key in ["endsAt", "latestEndsAt", "endsSource"] {
            #expect(sign[key] is NSNull, Comment(rawValue: key))
        }
    }

    @Test func aGoodAnswerPrintsTheFreshLineAndExitsZero() throws {
        let cli = try checkedOnce()
        defer { cli.cleanup() }
        let out = try cli.run(["signin-check"])
        #expect(out.status == 0)
        #expect(text(out).contains("main: sign-in warning, ends "))
        #expect(!text(out).contains("failed") && !text(out).contains("earlier check"))
    }

    @Test func oneFailedAccountFailsTheRunButTheOthersArePrinted() throws {
        let folder = Account(label: "spare", kind: Kind.folder, role: Role.pool)
        let cli = try setUp([login(), folder])
        defer { cli.cleanup() }
        try stage(
            cli, later: Date().addingTimeInterval(2 * 86_400),
            earlier: Date().addingTimeInterval(1 * 86_400))
        let out = try cli.run(["signin-check"])
        let said = text(out)
        #expect(out.status == 1, "\(said)")
        #expect(said.contains("main: sign-in warning, ends "), "\(said)")
        #expect(said.contains("spare: sign-in check failed: "), "\(said)")
    }

    @Test func everyFailedAccountIsToldNotJustTheFirst() throws {
        let one = Account(label: "spare", kind: Kind.folder, role: Role.pool)
        let two = Account(label: "other", kind: Kind.folder, role: Role.pool)
        let cli = try setUp([one, two])
        defer { cli.cleanup() }
        let said = text(try cli.run(["signin-check"]))
        #expect(said.contains("spare: sign-in check failed: "), "\(said)")
        #expect(said.contains("other: sign-in check failed: "), "\(said)")
    }

    // MARK: Output of a claude that does not answer with JSON

    /// Nothing a vendor program wrote on either stream is stored or printed: the text for an
    /// answer that is not JSON has fixed words, and every file the run left holds none of it.
    @Test func aSignInCheckWhoseAnswerIsNotJSONKeepsNoWordOfEitherStream() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        let org = "3f2a9c1e-77b4-4d0e" + "-9a51-c0ffee123456"
        let plan = "Zeta" + "Tier" + "Nine"
        let said =
            "Your organization \(org) is on the \(plan) plan for person@example.com Acme"
            + "Holdings"
        try cli.fake("auth.json", said + "\n")
        try cli.fake("auth.exit", "1")
        try cli.fake("stderr.txt", said + "\n")
        var seen = ""
        for args in [
            ["signin-check"], ["refresh", "--force"], ["status", "--json"], ["events", "--json"],
            ["history", "--json"], ["doctor"],
        ] {
            let out = try cli.run(args)
            seen += text(out)
        }
        let planted = [org, plan, "person@example.com", "Acme" + "Holdings", "[email]"]
        for word in planted { #expect(!seen.contains(word), "an output holds \(word)") }
        #expect(seen.contains("claude auth status"), "\(seen)")
        var files = Gathered.regularFiles(under: cli.home)
        for path in files.keys where path.hasPrefix(".ab-fake") || path.hasPrefix(".local") {
            files[path] = nil
        }
        for (path, data) in files {
            let body = String(decoding: data, as: UTF8.self)
            for word in planted { #expect(!body.contains(word), "\(path) holds \(word)") }
        }
    }

    // MARK: A claude that starts agent-balancer again

    /// Puts a wrapper at the place `claude` is looked for. It counts its starts in `hops`, asks
    /// `pick` before it starts the real program, as a person's own script would, and stops asking
    /// once `levels` starts are counted.
    func wrap(_ cli: CLIHome, levels: Int) throws {
        let real = cli.home.appendingPathComponent(".local/share/claude-real/claude")
        try FileManager.default.createDirectory(
            at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: cli.fakePath, to: real)
        let script = """
            #!/bin/sh
            n=$(wc -l < "$HOME/hops" 2>/dev/null || echo 0)
            if [ "$n" -ge \(levels) ]; then exec "\(real.path)" "$@"; fi
            echo "$$" >> "$HOME/hops"
            "\(cli.exe.path)" pick --json --caller launcher >> "$HOME/seen.log" 2>&1 || exit 9
            exec "\(real.path)" "$@"
            """
        try script.write(to: cli.fakePath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: cli.fakePath.path)
    }

    func hops(_ cli: CLIHome) -> Int {
        let text = (try? String(contentsOf: cli.home.appendingPathComponent("hops"))) ?? ""
        return text.split(separator: "\n").count
    }

    @Test func aClaudeThatStartsAgentBalancerWithoutEndIsStoppedAtTheDepthLimit() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        try wrap(cli, levels: 1000)
        let out = try cli.run(["pick", "--json"])
        // Documented: no account could be checked.
        #expect(out.status == 2, "\(text(out))")
        #expect(hops(cli) <= 9, "\(hops(cli))")
        let seen = (try? String(contentsOf: cli.home.appendingPathComponent("seen.log"))) ?? ""
        // A slow machine can end the first check at its time limit before the depth limit is
        // reached. The border itself is proven in ClaudeRunnerTests.
        guard hops(cli) >= 8 else { return }
        #expect(seen.contains("starts agent-balancer again"), "\(seen)")
        #expect(seen.contains("by its full path"), "\(seen)")
        #expect(seen.contains("keep a script of your own out of"), "\(seen)")
    }

    /// Two levels, as a person's own script has them. ClaudeRunnerTests proves the seventh: here
    /// every level spends time of the one check that all of them share, much on a busy machine.
    @Test func aScriptNamedClaudeThatAsksForAPickFirstStillWorks() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        try wrap(cli, levels: 2)
        let out = try cli.run(["pick", "--json"])
        #expect(out.status == 0, "\(text(out))")
        #expect(hops(cli) == 2)
        let seen = (try? String(contentsOf: cli.home.appendingPathComponent("seen.log"))) ?? ""
        #expect(!seen.contains("starts agent-balancer again"), "\(seen)")
    }

    @Test func aCheckWhoseDataFolderWentWhileItRanNamesTheRemovalAndMakesNoFolder() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        try cli.fake("hold-auth", "")
        defer { try? cli.fake("go-auth", "") }
        let check = SignInRace.started(cli, ["signin-check"])
        try #require(SignInRace.waitUntil { SignInRace.faked(cli, "held-auth") })
        // As `uninstall` removes it, while the first check is held.
        try UninstallScene.take(cli.dataRoot)
        try cli.fake("go-auth", "")
        try #require(SignInRace.waitUntil { check.isDone })
        let out = try #require(check.value)
        #expect(out.status == 1)
        #expect(String(decoding: out.stderr, as: UTF8.self).contains(Messages.setupRemoved))
        #expect(UninstallScene.holds(cli.dataRoot))
    }
}
