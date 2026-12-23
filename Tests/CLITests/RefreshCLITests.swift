import Core
import Foundation
import Testing

@Suite struct RefreshCLITests {
    func setUp(_ accounts: [Account], probe: String = "ok.jsonl") throws -> CLIHome {
        let cli = try CLIHome()
        try cli.fakeProbe(probe)
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: accounts)
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        return cli
    }

    func login() -> Account {
        Account(label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com")
    }

    @Test func refreshStoresAReadingAndPrintsOnlyNumbers() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        let out = try cli.run(["refresh"])
        #expect(out.status == 0)
        let text = String(decoding: out.stdout, as: UTF8.self)
        #expect(text.contains("main: read (5 hour 12.3%, week 45.6%)"))
        #expect(cli.read("state/readings/main.json").contains("\"usedPercent\" : 45.6"))
        #expect(cli.expectPrivateModes().isEmpty)
        #expect(
            !cli.everything(out).contains("example.com")
                || cli.read("config.json").contains("example.com"))
        let second = try cli.run(["refresh"])
        #expect(String(decoding: second.stdout, as: UTF8.self).contains("main: fresh"))
        let forced = try cli.run(["refresh", "--force", "--label", "main"])
        #expect(String(decoding: forced.stdout, as: UTF8.self).contains("main: read"))
    }

    /// The status is the purpose of a refresh, so one that cannot save it fails with the file.
    @Test func aRefreshThatCannotSaveTheStatusExitsWithTheFile() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        let file = cli.dataRoot.appendingPathComponent("state/status.json")
        #expect(chflags(file.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(file.path, 0) }
        let out = try cli.run(["refresh", "--force"])
        let said = String(decoding: out.stdout + out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(said)")
        #expect(said.contains("status.json"), "\(said)")
    }

    @Test func aTokenAccountLeaksNothingAnywhere() throws {
        let label = "pool-a"
        let cli = try setUp([Account(label: label, kind: Kind.token, role: Role.pool)])
        defer { cli.cleanup() }
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        let tail = String((0..<40).map { _ in alphabet.randomElement()! })
        let secret = "sk-" + "ant-" + "oat01-" + tail
        let context = ToolContext(home: cli.home, ambient: [:])
        let file = try TokenPaths.fileURL(context: context, label: label)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let body = "{\"env\":{\"\(ProtectedEnv.tokenVariable)\":\"\(secret)\"}}"
        try body.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)

        let out = try cli.run(["refresh"])
        #expect(out.status == 0)
        var everything =
            String(decoding: out.stdout, as: UTF8.self)
            + String(decoding: out.stderr, as: UTF8.self)
        for url in cli.dataEntries()
        where url.resolvingSymlinksInPath().path != file.resolvingSymlinksInPath().path {
            everything += (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        }
        everything += cli.fakeRecord("args.log") + cli.fakeRecord("env-names.txt")
        #expect(!everything.contains(secret))
        #expect(cli.fakeRecord("args.log").contains("--settings " + file.path))
        #expect(!cli.fakeRecord("env-names.txt").contains(ProtectedEnv.tokenVariable))
        #expect(cli.expectPrivateModes().isEmpty)
    }

    @Test func aFailedProbeExitsOneAndStoresNothing() throws {
        let cli = try setUp([login()], probe: "auth_error.jsonl")
        defer { cli.cleanup() }
        let out = try cli.run(["refresh"])
        #expect(out.status == 1)
        #expect(String(decoding: out.stdout, as: UTF8.self).contains("login_rejected"))
        #expect(cli.read("state/readings/main.json").isEmpty)
    }

    @Test(arguments: ["seven_day", "five_hour"])
    func aUseRunPastTheCapShowsTheAccountLimitedUntilThatWindowResets(window: String) throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        let now = Int(Date().timeIntervalSince1970)
        let resets = ["five_hour": now + 10_000, "seven_day": now + 400_000]
        // The probe reports use past the cap in one window, as the client does once it is spent.
        let entries = ["five_hour", "seven_day"].map { name in
            let used = name == window ? "1.5" : "0.2"
            return "\"\(name)\":{\"utilization\":\(used),\"resetsAt\":\(resets[name] ?? 0)}"
        }
        let stream =
            "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"status\":\"allowed\","
            + "\"unifiedWindows\":{\(entries.joined(separator: ","))}}}\n"
            + "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"OK\"}\n"
        try cli.fake("probe.jsonl", stream)
        let out = try cli.run(["refresh"])
        #expect(out.status == 0)
        let shown = String(decoding: out.stdout, as: UTF8.self)
        #expect(
            shown.contains(
                window == "seven_day"
                    ? "main: read (5 hour 20.0%, week 100.0%)"
                    : "main: read (5 hour 100.0%, week 20.0%)"))
        let status = try cli.run(["status", "--json"])
        let doc = try #require(JSONSerialization.jsonObject(with: status.stdout) as? [String: Any])
        let rows = try #require(doc["accounts"] as? [[String: Any]])
        let row = try #require(rows.first { $0["label"] as? String == "main" })
        #expect(row["state"] as? String == "limited")
        #expect(row["error"] == nil || row["error"] is NSNull)
        let name = window == "seven_day" ? "weekly" : "fiveHour"
        let limited = try #require(row["limited"] as? [String: Any])
        #expect(limited["window"] as? String == name)
        // It stays limited until that window's reset time.
        let shownWindow = try #require(row[name] as? [String: Any])
        #expect(shownWindow["usedPercent"] as? Double == 100)
        let until = try #require(limited["until"] as? String)
        #expect(until == shownWindow["resetsAt"] as? String)
    }

    @Test func anUnknownLabelAndAMissingConfigAreRefused() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        let refused = try cli.run(["refresh", "--label", "nope"])
        #expect(refused.status != 0)
        #expect(
            String(decoding: refused.stderr, as: UTF8.self).contains(
                Messages.noAccountLabelled("nope")))
        let bare = try CLIHome()
        defer { bare.cleanup() }
        #expect(try bare.run(["refresh"]).status != 0)
    }

    // MARK: A passed reset time

    func say(_ out: Support.Output) -> String { String(decoding: out.stdout, as: UTF8.self) }

    func probes(_ cli: CLIHome) -> Int {
        cli.fakeRecord("models.log").split(separator: "\n").count
    }

    func row(_ cli: CLIHome, _ label: String) throws -> [String: Any] {
        let out = try cli.run(["status", "--json", "--cached"])
        let doc = try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
        let rows = try #require(doc["accounts"] as? [[String: Any]])
        return try #require(rows.first { $0["label"] as? String == label })
    }

    /// Stores a reading of `main` made two minutes ago, whose five-hour use is at the limit and
    /// whose five-hour window resets `reset` seconds from now.
    func storeAtItsLimit(_ cli: CLIHome, reset: TimeInterval) throws {
        let now = Date()
        let read = now.addingTimeInterval(-120)
        try ReadingStore(context: ToolContext(home: cli.home, ambient: [:])).save(
            Reading(
                readAt: read,
                windows: [
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 97, resetsAt: now.addingTimeInterval(reset), readAt: read),
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 20, resetsAt: now.addingTimeInterval(3 * 86_400), readAt: read),
                ]), label: "main")
    }

    @Test func refreshReadsAgainAnAccountWhoseLimitHasReset() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        try storeAtItsLimit(cli, reset: -60)
        // A probe that fails just after the reset leaves its error, and the next refresh clears it.
        try cli.fakeProbe("no_event.jsonl")
        #expect(try cli.run(["refresh"]).status == 1)
        #expect(
            (try row(cli, "main")["error"] as? [String: Any])?["code"] as? String == "check_failed")

        try cli.fakeProbe("ok.jsonl")
        let out = try cli.run(["refresh"])
        #expect(out.status == 0 && say(out).contains("main: read"), "\(say(out))")
        #expect(probes(cli) == 2)
        let shown = try row(cli, "main")
        #expect(shown["state"] as? String == "ok")
        #expect(shown["limited"] is NSNull && shown["error"] is NSNull)
        // The new reading's reset times are ahead, so it is kept.
        #expect(say(try cli.run(["refresh"])).contains("main: fresh"))
        #expect(probes(cli) == 2)
    }

    @Test func refreshKeepsAFreshReadingWhoseLimitHasNotReset() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        try storeAtItsLimit(cli, reset: 3_600)
        #expect(say(try cli.run(["refresh"])).contains("main: fresh"))
        #expect(probes(cli) == 0)
        #expect(try row(cli, "main")["state"] as? String == "limited")
    }

    // MARK: Accounts whose last day is over

    /// `main` and the folder account `spare`, whose last day is `ends`, each answering its own
    /// sign-in check.
    func setUpEnding(_ ends: String, signedIn: Bool, main: Bool = true) throws -> CLIHome {
        let spare = Account(
            label: "spare", kind: Kind.folder, role: Role.pool, email: "spare@example.com",
            endsAt: ends)
        let cli = try setUp((main ? [login()] : []) + [spare])
        let context = ToolContext(home: cli.home, ambient: [:])
        try NoFollowWriter(root: context.dataRoot).prepare(
            folders: FolderPaths.folders(label: "spare"))
        let folder = try FolderPaths.configDir(context: context, label: "spare").path
        try cli.fake(
            "auth-folder-spare.json",
            #"{"loggedIn":\#(signedIn),"email":"spare@example.com","planTier":"max_20x","configDirectory":"\#(folder)"}"#
        )
        // A check never starts Claude Code in a folder whose settings are not shared.
        try cli.settings(
            #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo one"}]}]}}"#)
        let hooks = HookRecord(context: context)
        try hooks.record(try hooks.readSettings())
        #expect(try cli.runOnTerminal(["link", "spare"], typing: "spare\n").status == 0)
        return cli
    }

    @Test(arguments: [false, true])
    func refreshProbesNoAccountWhoseLastDayIsOver(signedIn: Bool) throws {
        let cli = try setUpEnding("2026-01-01", signedIn: signedIn)
        defer { cli.cleanup() }
        for force in [[], ["--force"]] {
            let before = probes(cli)
            let out = try cli.run(["refresh"] + force)
            #expect(out.status == 0, "\(force) \(say(out))")
            #expect(say(out).contains("main: read"), "\(force)")
            #expect(say(out).contains("spare: not read: the account has ended\n"), "\(force)")
            // The row says that it has ended, so its sign-in adds no error line.
            #expect(!say(out).contains("Error"), "\(force) \(say(out))")
            #expect(probes(cli) == before + 1, "\(force)")
        }
        let shown = try row(cli, "spare")
        #expect(shown["state"] as? String == "ended")
        #expect((shown["error"] as? [String: Any])?["code"] as? String == "account_ended")
        // The free check still ran.
        #expect(shown["signInCheck"] as? String == (signedIn ? "signed_in" : "signed_out"))
    }

    @Test func refreshStillProbesAnEndedAccountYouNameAndOneOnItsLastDay() throws {
        let named = try setUpEnding("2026-01-01", signedIn: false)
        defer { named.cleanup() }
        let out = try named.run(["refresh", "--label", "spare"])
        #expect(out.status == 1 && say(out).contains("spare: Error login_rejected"))

        // Midnight may pass during a slow run, so a run that began on an earlier day is repeated.
        func today() -> String { TimeFormat.day(Date(), in: LocalTime.zone) }
        for _ in 1...2 {
            let day = today()
            let lastDay = try setUpEnding(day, signedIn: false)
            defer { lastDay.cleanup() }
            let failed = try lastDay.run(["refresh"])
            guard today() == day else { continue }
            #expect(failed.status == 1 && say(failed).contains("spare: Error login_rejected"))
            return
        }
        Issue.record("the day changed twice")
    }

    /// The row says that the account has ended, so a changed plan of it is no news.
    @Test func refreshOfAnEndedAccountYouNamePrintsNoSignInError() throws {
        let cli = try setUpEnding("2026-01-01", signedIn: true)
        defer { cli.cleanup() }
        let store = ConfigStore(context: ToolContext(home: cli.home, ambient: [:]))
        var config = try store.loadRequired()
        let index = try #require(config.accounts.firstIndex { $0.label == "spare" })
        config.accounts[index].expectedPlanTier = "pro"
        try store.save(config)
        let out = try cli.run(["refresh", "--label", "spare"])
        #expect(out.status == 0 && say(out).contains("spare: read ("), "\(say(out))")
        #expect(!say(out).contains("Error"), "\(say(out))")
        #expect(
            (try row(cli, "spare")["error"] as? [String: Any])?["code"] as? String
                == "account_ended")
    }

    @Test func refreshOfNothingButAnEndedAccountEndsWell() throws {
        let cli = try setUpEnding("2026-01-01", signedIn: false, main: false)
        defer { cli.cleanup() }
        let out = try cli.run(["refresh"])
        #expect(out.status == 0 && say(out).contains("spare: not read: the account has ended"))
        #expect(probes(cli) == 0)
    }

    /// An ended Codex account is not read unless it is named, so it fails no refresh; a named one is.
    @Test func anEndedCodexAccountThatCannotBeReadFailsNoRefresh() throws {
        for (ends, failed) in [("2026-01-01", false), (nil, true)] as [(String?, Bool)] {
            var codex = Account(label: "cx", kind: Kind.login, role: Role.pool, endsAt: ends)
            codex.engine = Engine.codex
            let cli = try setUp([login(), codex])
            defer { cli.cleanup() }
            try cli.installVendorFakes()
            try cli.stageCodex()
            try cli.fake("codex-reply-account.json", CodexStage.account(signedIn: false))
            let out = try cli.run(["refresh"])
            #expect(say(out).contains("unavailable (") == failed, "\(say(out))")
            #expect(
                say(out).contains("cx: not read: the account has ended") == !failed,
                "\(say(out))")
            #expect(out.status == (failed ? 1 : 0), "\(say(out))")
            // The menu takes the first line of this form as the reason of a failed refresh.
            #expect(say(out).contains("cx: unavailable (") == failed)
            let named = try cli.run(["refresh", "--label", "cx"])
            #expect(named.status == 1 && say(named).contains("cx: unavailable ("))
        }
    }

    /// The menu app clears a failed refresh only when its first error line names this message.
    @Test func refreshBeforeInitNamesTheSetupMessageOnItsFirstErrorLine() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        let out = try cli.run(["refresh"])
        #expect(out.status != 0)
        let first = String(decoding: out.stderr, as: UTF8.self)
            .split(whereSeparator: \.isNewline).first.map(String.init)
        #expect(first?.contains(Messages.notSetUp) == true)
    }
}
