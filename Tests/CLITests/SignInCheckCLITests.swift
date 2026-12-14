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
        try expectNotFresh(try cli.run(["signin-check"]), cli)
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
}
