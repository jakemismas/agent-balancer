import Core
import Foundation
import Testing

/// `pick --engine`, `pick --task`, `config set task.<name>` and the `engines` key of `status`,
/// through the built tool. No program but the fake `claude` exists, so another engine can only be
/// off here; the answers of an engine that has accounts are proven in the core suites.
@Suite struct EnginePickCLITests {
    func login() -> Account {
        Account(
            label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
            expectedPlanTier: "max_20x")
    }

    func setUp(
        _ accounts: [Account]? = nil, tasks: [String: [String]] = [:]
    ) throws -> CLIHome {
        let cli = try CLIHome()
        // The fake `codex` and `agy` stand where a real one would, so a start of either is logged.
        try cli.installVendorFakes()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: accounts ?? [login()], tasks: tasks)
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        return cli
    }

    func object(_ out: Support.Output) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
    }

    func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    /// Every start of a fake program: the fake `claude`, `codex` and `agy` each keep a log, so a
    /// pick or a cached status that starts any of them is counted.
    func argsLog(_ cli: CLIHome) -> [String] {
        ["args.log", "codex-args.log", "agy-args.log"].flatMap {
            cli.fakeRecord($0).split(separator: "\n").map(String.init)
        }
    }

    var codexAccount: Account {
        var account = Account(label: "codex-a", kind: Kind.login, role: Role.pool)
        account.engine = "codex"
        return account
    }

    // MARK: pick --engine and --task

    @Test func engineClaudeAnswersInSchemaTwoWithTodaysRecipe() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let plain = try object(try cli.run(["pick", "--json", "--dry-run"]))
        let out = try cli.run(["pick", "--json", "--engine", "claude"])
        #expect(out.status == 0)
        let answer = try object(out)
        #expect(answer["schemaVersion"] as? Int == 2)
        #expect(answer["engine"] as? String == "claude")
        #expect(answer["program"] as? String == "claude")
        #expect(answer["label"] as? String == "main")
        let args = try #require(answer["args"] as? [String])
        #expect(args.count == 2 && args[0] == "--settings")
        #expect(answer["launchArgs"] as? String == "--settings '\(args[1])'")
        #expect(answer["launchPrefix"] as? String == "")
        #expect(answer["backgroundOnly"] as? Bool == false)
        let candidates = try #require(answer["candidates"] as? [[String: Any]])
        #expect(candidates.first?["engine"] as? String == "claude")
        #expect(plain["schemaVersion"] as? Int == 1)
        #expect(plain["engine"] == nil && plain["program"] == nil)
        // Every field of schema 1 is in schema 2.
        #expect(Set(plain.keys).subtracting(["dryRun"]).isSubset(of: Set(answer.keys)))
    }

    @Test func aTaskListsTheEnginesInThePersonsOrder() throws {
        let cli = try setUp(tasks: ["review": ["codex", "claude"], "solo": ["claude"]])
        defer { cli.cleanup() }
        let out = try cli.run(["pick", "--json", "--task", "review"])
        #expect(out.status == 0)
        let answer = try object(out)
        #expect(answer["schemaVersion"] as? Int == 2)
        #expect(answer["engine"] as? String == "claude")
        let solo = try object(try cli.run(["pick", "--json", "--task", "solo", "--dry-run"]))
        #expect(solo["label"] as? String == "main")
    }

    @Test func anUnknownTaskAnUnknownEngineAndBothFlagsExitOne() throws {
        let cli = try setUp(tasks: ["review": ["claude"]])
        defer { cli.cleanup() }
        for args in [
            ["pick", "--task", "nope"], ["pick", "--engine", "nope"],
            ["pick", "--task", "review", "--engine", "claude"],
        ] {
            let out = try cli.run(args + ["--json"])
            #expect(out.status == 1, "\(args)")
            #expect(out.stdout.isEmpty)
            #expect(!text(out.stderr).isEmpty)
        }
        #expect(cli.read("state/leases.json").isEmpty)
        #expect(cli.read("state/picks.log").isEmpty)
        #expect(argsLog(cli).isEmpty)
    }

    @Test func anEngineThatIsOffExitsTwoWithNoRecipeAndStartsNoChild() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(["pick", "--json", "--engine", "codex"])
        #expect(out.status == 2)
        let answer = try object(out)
        #expect(answer["label"] is NSNull && answer["engine"] is NSNull)
        #expect(answer["env"] is NSNull && answer["args"] is NSNull)
        #expect((answer["reason"] as? String)?.contains("off") == true)
        #expect(argsLog(cli).isEmpty)
        #expect(cli.read("state/leases.json").isEmpty)
    }

    @Test func aTaskNotListingClaudeNeverRunsOrReadsClaude() throws {
        let cli = try setUp([login(), codexAccount], tasks: ["other": ["codex"]])
        defer { cli.cleanup() }
        let out = try cli.run(["pick", "--json", "--task", "other"])
        #expect(out.status == 2)
        #expect(argsLog(cli).isEmpty)
        let candidates = try #require(try object(out)["candidates"] as? [[String: Any]])
        #expect(candidates.map { $0["label"] as? String } == ["codex-a"])
        #expect(candidates.first?["engine"] as? String == "codex")
        #expect(cli.read("state/leases.json").isEmpty)
    }

    @Test func theTextFormNamesTheEngineAndProgram() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(["pick", "--engine", "claude"])
        #expect(out.status == 0)
        let shown = text(out.stdout)
        #expect(shown.contains("engine: claude") && shown.contains("program: claude"))
        let plain = text(try cli.run(["pick", "--dry-run"]).stdout)
        #expect(!plain.contains("engine:") && !plain.contains("program:"))
    }

    // MARK: config set task.<name>

    @Test func aTaskIsSetThroughConfigSetAndShownAndTakenBack() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let set = try cli.runOnTerminal(["config", "set", "task.review", "claude,codex"])
        #expect(set.status == 0, "\(text(set.stderr))")
        #expect(cli.read("config.json").contains("\"review\""))
        let show = text(try cli.run(["config", "show"]).stdout)
        #expect(show.contains("task.review: claude, codex"))
        let gone = try cli.runOnTerminal(["config", "set", "task.review", "none"])
        #expect(gone.status == 0)
        #expect(!cli.read("config.json").contains("tasks"))
    }

    @Test func aBadTaskIsRefusedAndChangesNothing() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let before = cli.read("config.json")
        for words in [
            ["task.Bad", "claude"], ["task.ok", "grok"], ["task.ok", "claude,claude"],
            ["task.ok", ""], ["task.ok", "claude,,codex"], ["task.", "claude"],
        ] {
            let out = try cli.runOnTerminal(["config", "set"] + words)
            #expect(out.status == 1, "\(words)")
        }
        #expect(cli.read("config.json") == before)
    }

    @Test func settingATaskIsRefusedInAChatShell() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(
            ["config", "set", "task.review", "claude"],
            env: [ProtectedEnv.childSessionVariable: "1"])
        #expect(out.status == 1)
        #expect(text(out.stderr).contains(Messages.chatShellRefusal))
        #expect(!cli.read("config.json").contains("tasks"))
    }

    // MARK: status

    @Test func theEnginesAndTasksKeysAppearOnlyWithAnotherEnabledEngine() throws {
        let alone = try setUp(tasks: ["review": ["claude"]])
        defer { alone.cleanup() }
        let one = try object(try alone.run(["status", "--cached", "--json"]))
        #expect(one["engines"] == nil && one["tasks"] == nil)

        let both = try setUp([login(), codexAccount], tasks: ["review": ["claude", "codex"]])
        defer { both.cleanup() }
        let out = try both.run(["status", "--cached", "--json"])
        #expect(out.status == 0)
        let status = try object(out)
        let engines = try #require(status["engines"] as? [String: Any])
        #expect(Set(engines.keys) == ["codex"])
        let rows = try #require(
            (engines["codex"] as? [String: Any])?["accounts"] as? [[String: Any]])
        #expect(rows.first?["label"] as? String == "codex-a")
        #expect(rows.first?["signIn"] as? String == "unknown")
        #expect((rows.first?["unavailable"] as? [String: Any])?["code"] as? String == "no_reading")
        #expect(status["tasks"] as? [String: [String]] == ["review": ["claude", "codex"]])
        // accounts[] stays the accounts of claude.
        let accounts = try #require(status["accounts"] as? [[String: Any]])
        #expect(accounts.map { $0["label"] as? String } == ["main"])
    }

    @Test func cachedStatusStartsNoChildProcessWithAnotherEngineEnabled() throws {
        let cli = try setUp([login(), codexAccount], tasks: ["review": ["claude", "codex"]])
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let before = argsLog(cli).count
        let out = try cli.run(["status", "--cached", "--json"])
        #expect(out.status == 0)
        #expect(argsLog(cli).count == before)
    }
}
