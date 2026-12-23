import Foundation
import Testing

@testable import Core

/// `config set <label> fable-launches`, the line `config show` prints for it, the note
/// `config set-main` adds, and what `pick` and `status` make of the setting on the main account,
/// end to end against the fake `claude`.
@Suite struct FableLaunchesCLITests {
    static let refusedFable = "Fable launches not allowed on the main account."
    static let refusedUnknown = "Model unknown, and Fable launches not allowed on the main account."
    static let reserveLine = "'main' is the main account. Reserve: 5 days 50, 2 days 90, margin 5."
    static let setMainNote =
        "Fable launches on 'main' are off while it is the main account. To allow them, run `agent-balancer config set main fable-launches true`."

    func setUp(_ accounts: [Account]) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.fakeFixture("logged_in")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: accounts)
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        // Weekly and 5-hour use of 10 percent: the main account's reserve and the Fable room pass.
        let now = Int(Date().timeIntervalSince1970)
        try cli.fake(
            "probe.jsonl",
            "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"status\":\"allowed\","
                + "\"unifiedWindows\":{\"five_hour\":{\"utilization\":0.1,\"resetsAt\":\(now + 3_600)},"
                + "\"seven_day\":{\"utilization\":0.1,\"resetsAt\":\(now + 3 * 86_400)}}}}\n")
        return cli
    }

    func login(role: String, fable: Bool? = nil) -> Account {
        Account(
            label: "main", kind: Kind.login, role: role, email: "main@example.com",
            expectedPlanTier: "max_20x", fable: fable.map { AccountFable(allowLaunches: $0) })
    }

    var spare: Account { Account(label: "spare", kind: Kind.token, role: Role.pool) }

    var codex: Account {
        var account = Account(label: "cx", kind: Kind.login, role: Role.pool)
        account.engine = Engine.codex
        return account
    }

    func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    func object(_ out: Support.Output) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
    }

    /// The account's object in `config.json` as saved.
    func saved(_ cli: CLIHome, _ label: String = "main") throws -> [String: Any] {
        let data = Data(cli.read("config.json").utf8)
        let config = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let accounts = try #require(config["accounts"] as? [[String: Any]])
        return try #require(accounts.first { $0["label"] as? String == label })
    }

    func loaded(_ cli: CLIHome, _ label: String) throws -> Account {
        let context = ToolContext(home: cli.home, ambient: [:])
        return try #require(try ConfigStore(context: context).loadRequired().account(label))
    }

    func backups(_ cli: CLIHome) -> Int {
        let folder = cli.dataRoot.appendingPathComponent("backups").path
        return (try? FileManager.default.contentsOfDirectory(atPath: folder))?.count ?? 0
    }

    func shown(_ cli: CLIHome) throws -> String {
        let out = try cli.run(["config", "show"])
        #expect(out.status == 0, "\(text(out.stderr))")
        return text(out.stdout)
    }

    /// The lines `config show` prints under the account `label`.
    func lines(_ show: String, _ label: String) -> [String] {
        let all = show.split(separator: "\n").map(String.init)
        guard let start = all.firstIndex(of: "account \(label)") else { return [] }
        return Array(all[(start + 1)...].prefix { $0.hasPrefix("  ") })
    }

    // MARK: config set and config show

    @Test func theFieldIsSavedAndShownAndTheDefaultSaysSo() throws {
        let cli = try setUp([login(role: Role.main), spare])
        defer { cli.cleanup() }
        let show = try shown(cli)
        #expect(
            lines(show, "main") == [
                "  kind: login", "  role: main",
                "  no-limit: auto (a main account keeps its 5-hour guard)",
                "  fable-launches: false (default)",
            ], "\(show)")
        #expect(
            lines(show, "spare") == [
                "  kind: token", "  role: pool", "  no-limit: auto (not detected)",
                "  fable-launches: true (default)",
            ], "\(show)")
        #expect(try saved(cli)["fable"] == nil)

        for (label, value) in [
            ("main", "true"), ("main", "false"), ("spare", "false"), ("spare", "true"),
        ] {
            let before = backups(cli)
            let out = try cli.run(["config", "set", label, "fable-launches", value])
            #expect(out.status == 0, "\(text(out.stderr))")
            #expect(text(out.stdout) == "Updated fable-launches for '\(label)'.\n")
            let fable = try #require(try saved(cli, label)["fable"] as? [String: Any])
            #expect(Array(fable.keys) == ["allowLaunches"], "\(label) \(value)")
            #expect(cli.read("config.json").contains("\"allowLaunches\" : \(value)"))
            #expect(
                try loaded(cli, label).fable == AccountFable(allowLaunches: value == "true"),
                "\(label) \(value)")
            #expect(backups(cli) == before + 1, "\(label) \(value)")
            #expect(
                lines(try shown(cli), label).last == "  fable-launches: \(value)",
                "\(label) \(value)")
        }
    }

    @Test func aBadValueAnotherEngineAndAChatShellChangeNothing() throws {
        let cli = try setUp([login(role: Role.main), codex])
        defer { cli.cleanup() }
        let bytes = cli.read("config.json")
        let kept = backups(cli)
        for value in ["yes", "TRUE", "1", "none", ""] {
            let out = try cli.run(["config", "set", "main", "fable-launches", value])
            #expect(out.status == 1, "\(value)")
            #expect(text(out.stderr).contains("fable-launches must be true or false."), "\(value)")
        }
        for value in ["true", "false", "maybe"] {
            let out = try cli.run(["config", "set", "cx", "fable-launches", value])
            #expect(out.status == 1, "\(value)")
            #expect(
                text(out.stderr).contains("fable-launches applies only to Claude Code accounts."),
                "\(value)")
        }
        let chat = try cli.run(
            ["config", "set", "main", "fable-launches", "true"],
            env: ["CLAUDE_CODE_CHILD_SESSION": "1"])
        #expect(chat.status == 1)
        #expect(text(chat.stderr).contains(Messages.chatShellRefusal))
        #expect(cli.read("config.json") == bytes)
        #expect(backups(cli) == kept)

        // Another engine's account has no such line.
        let show = try shown(cli)
        #expect(lines(show, "cx") == ["  kind: login", "  role: pool"], "\(show)")
        #expect(lines(show, "main").last == "  fable-launches: false (default)", "\(show)")

        // The usage line, the unknown-field text and the help name the field.
        let missing = try cli.run(["config", "set", "main", "fable-launches"])
        #expect(missing.status == 1)
        #expect(
            text(missing.stderr).contains(
                "<value>, or config set <label> fable-launches true|false, or config set <label> model-group"
            ))
        let unknown = try cli.run(["config", "set", "main", "colour", "red"])
        #expect(unknown.status == 1)
        #expect(
            text(unknown.stderr).contains(
                "Unknown field 'colour'. Use email, ends, ending-soon, label, no-limit or fable-launches. An Antigravity account also takes model-group."
            ))
        let help = try cli.run(["config", "set", "--help"])
        #expect(help.status == 0)
        #expect(text(help.stdout).contains("config set <label> fable-launches true|false\n"))
        #expect(
            ReadmeTests.flat(text(help.stdout)).contains(
                "with neither, the main account takes none and a pool account may."))
    }

    // MARK: config set-main and init

    @Test(arguments: [nil, true, false] as [Bool?])
    func setMainNotesTheDefaultOnlyWhenTheKeyIsAbsent(fable: Bool?) throws {
        let cli = try setUp([login(role: Role.pool, fable: fable)])
        defer { cli.cleanup() }
        let out = try cli.run(["config", "set-main", "main"])
        #expect(out.status == 0, "\(text(out.stderr))")
        let want = fable == nil ? [Self.reserveLine, Self.setMainNote] : [Self.reserveLine]
        #expect(text(out.stdout) == want.joined(separator: "\n") + "\n")
        // The command writes no key: an absent one stays absent and a set one keeps its value.
        let account = try saved(cli)
        #expect((account["fable"] == nil) == (fable == nil))
        #expect(try loaded(cli, "main").fable == fable.map { AccountFable(allowLaunches: $0) })
        let line = fable.map { "  fable-launches: \($0)" } ?? "  fable-launches: false (default)"
        #expect(lines(try shown(cli), "main").last == line)
    }

    @Test func setMainOnAnotherEnginesAccountIsRefusedWithNoNote() throws {
        let cli = try setUp([login(role: Role.pool), codex])
        defer { cli.cleanup() }
        let out = try cli.run(["config", "set-main", "cx"])
        #expect(out.status == 1, "\(text(out.stderr))")
        #expect(text(out.stderr).contains("set-main applies only to Claude Code accounts."))
        #expect(!text(out.stdout).contains("Fable"))
        #expect(try saved(cli, "cx")["fable"] == nil)
    }

    @Test func initWritesNoKeyAndItsAccountMayTakeFableLaunches() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        try cli.fakeFixture("logged_in")
        let initialized = try cli.run(["init", "--label", "main"])
        #expect(initialized.status == 0, "\(text(initialized.stderr))")
        #expect(try saved(cli)["role"] as? String == Role.pool)
        #expect(try saved(cli)["fable"] == nil)
        #expect(lines(try shown(cli), "main").last == "  fable-launches: true (default)")
        let main = try cli.run(["config", "set-main", "main"])
        #expect(text(main.stdout).contains(Self.setMainNote))
        #expect(try saved(cli)["fable"] == nil)
        #expect(lines(try shown(cli), "main").last == "  fable-launches: false (default)")
    }

    // MARK: pick and status

    @Test func pickAndStatusFollowTheMainAccountsSetting() throws {
        let cli = try setUp([login(role: Role.main)])
        defer { cli.cleanup() }
        func pick(_ model: String?) throws -> (status: Int32, answer: [String: Any]) {
            var args = ["pick", "--json", "--dry-run"]
            if let model { args += ["--model", model] }
            let out = try cli.run(args)
            return (out.status, try object(out))
        }
        func nextFable() throws -> String? {
            let out = try cli.run(["status", "--json", "--cached"])
            #expect(out.status == 0, "\(text(out.stderr))")
            let next = try #require(try object(out)["next"] as? [String: Any])
            return try #require(next["fable"] as? [String: Any])["label"] as? String
        }
        #expect(try cli.run(["refresh", "--label", "main"]).status == 0)

        // No key, then false: no Fable launch and no model the tool cannot place.
        for value in [nil, "false"] as [String?] {
            if let value {
                #expect(
                    try cli.run(["config", "set", "main", "fable-launches", value]).status == 0)
            }
            let unknown = try pick(nil)
            #expect(unknown.status == 2)
            #expect(
                unknown.answer["reason"] as? String == "No account has room. main: "
                    + Self.refusedUnknown)
            let fable = try pick("claude-fable-5")
            #expect(fable.status == 2)
            #expect(
                fable.answer["reason"] as? String == "No account has room. main: "
                    + Self.refusedFable)
            let opus = try pick("opus")
            #expect(opus.status == 0)
            #expect(opus.answer["label"] as? String == "main")
            #expect(try nextFable() == nil)
        }

        #expect(try cli.run(["config", "set", "main", "fable-launches", "true"]).status == 0)
        let unknown = try pick(nil)
        #expect(unknown.status == 0)
        #expect(unknown.answer["label"] as? String == "main")
        #expect(
            (unknown.answer["reason"] as? String)?.hasSuffix(
                "Model unknown, so Fable room not checked.") == true)
        let fable = try pick("claude-fable-5")
        #expect(fable.status == 0)
        #expect(fable.answer["label"] as? String == "main")
        #expect(
            (fable.answer["reason"] as? String)?.hasSuffix(
                "Fable room guaranteed at 80% of cap.") == true)
        #expect(try nextFable() == "main")
    }
}
