import Core
import Foundation
import Testing

/// `run` and `pick --task` for a Codex account, through the built tool and the fake `codex` in a
/// temporary home. No test starts a real `codex`: the lookup finds the home's own fake first.
@Suite struct CodexRunCLITests {
    static let planted = [
        "CLAUDE_CONFIG_DIR", "CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY", "GEMINI_API_KEY",
        "GOOGLE_API_KEY", "XAI_API_KEY",
    ]

    func setUp(tasks: [String: [String]] = [:]) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.installVendorFakes()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        try cli.fake("default.exit", "0")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(
            accounts: [
                Account(
                    label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                    expectedPlanTier: "max_20x")
            ], tasks: tasks)
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        try cli.stageCodex()
        #expect(try cli.run(["add", "cx", "--engine", "codex"]).status == 0)
        return cli
    }

    func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    func object(_ out: Support.Output) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
    }

    func launches(_ cli: CLIHome) -> Int {
        cli.fakeRecord("codex-launches.log").split(separator: "\n").count
    }

    // MARK: run starts Codex in the person's terminal

    @Test func aRunStartsTheFakeCodexWithNoArgumentAndNoSettings() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(["run", "cx"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(launches(cli) == 1)
        // The one start with no argument is the launch; the others are the read before and after.
        let args = cli.fakeRecord("codex-args.log").split(
            separator: "\n", omittingEmptySubsequences: false
        ).map(String.init)
        #expect(args.contains(""))
        #expect(!args.contains { $0.contains("--settings") })
        // Claude Code never started, and no launch file or token file was made.
        #expect(cli.fakeRecord("args.log").isEmpty)
        #expect(
            !FileManager.default.fileExists(
                atPath: cli.dataRoot.appendingPathComponent(LeakMatrix.launchFolder).path))
        let leases = cli.read("state/leases.json")
        #expect(leases.contains("\"cx\""))
        #expect(cli.read("state/picks.log").contains("run by name"))
        // It started the home's fake, not a program found elsewhere.
        let identity = cli.fakeRecord("codex-identity.log").split(separator: "\n").map(String.init)
        let fake = cli.home.appendingPathComponent(".local/bin/codex").path
        for path in identity { #expect(CodexCLITests.real(path) == CodexCLITests.real(fake)) }
    }

    @Test func theChildOfARunReceivesExactlyTheAllowedNamesWhateverTheCallerPlants() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        var env = ["TERM": "xterm", "EDITOR": "vi"]
        for name in Self.planted { env[name] = "planted-value" }
        env[ProtectedEnv.tokenVariable] = "planted-value"
        let out = try cli.run(["run", "cx"], env: env)
        #expect(out.status == 0, "\(text(out.stderr))")
        let received = Set(
            cli.fakeRecord("codex-launch-env-names.txt").split(separator: "\n").map(String.init))
        // The shell that runs the fake adds these; they come from no caller.
        let shell: Set<String> = ["_", "SHLVL", "PWD", "OLDPWD", "__CF_USER_TEXT_ENCODING"]
        let unrelated: Set<String> = ["GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY"]
        let own: Set<String> = ["HOME", "PATH", "USER", "LOGNAME", "TERM", "EDITOR"]
        #expect(received.subtracting(shell) == unrelated.union(own))
        for name in Self.planted where !unrelated.contains(name) {
            #expect(!received.contains(name), "\(name)")
        }
        #expect(cli.fakeRecord("codex-launch-home.txt") == "unset\n")
        #expect(!cli.everything(out).contains("planted-value"))
    }

    // MARK: the chat shell

    @Test func aChatShellGetsTheLineToTypeAndNothingStarts() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let before = cli.fakeRecord("codex-identity.log")
        for args in [["run", "cx"], ["run", "--print-command", "cx"]] {
            let out = try cli.run(args, env: [ProtectedEnv.childSessionVariable: "1"])
            #expect(out.status == 1, "\(args)")
            #expect(text(out.stdout) == "agent-balancer run cx\n")
            #expect(text(out.stderr).contains(Messages.chatShellRefusal))
        }
        #expect(cli.fakeRecord("codex-identity.log") == before)
        #expect(launches(cli) == 0)
        #expect(!cli.read("state/leases.json").contains("\"cx\""))
    }

    @Test func aPrintedLineNamesTheProgramAndStartsNothing() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(["run", "--print-command", "cx"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(text(out.stdout) == "codex\n")
        #expect(launches(cli) == 0)
        let refused = try cli.run(["run", "--print-command", "cx"], env: ["OPENAI_API_KEY": "x"])
        #expect(refused.status == 1 && text(refused.stderr).contains("OPENAI_API_KEY"))
    }

    @Test func aRunWithArgumentsForCodexIsRefusedBeforeAnythingStarts() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(["run", "cx", "--", "--model", "x"])
        #expect(out.status == 1 && launches(cli) == 0)
        #expect(!cli.read("state/leases.json").contains("\"cx\""))
    }

    // MARK: the read after a run

    @Test func aLimitTheReadAfterARunShowsIsRecordedAndShown() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let quiet = try cli.run(["run", "cx"])
        #expect(quiet.status == 0 && !text(quiet.stdout).contains("limited"))
        #expect(!cli.read("state/events.jsonl").contains("\"limited\""))
        try cli.stageCodex(allowed: "false")
        let out = try cli.run(["run", "cx"])
        #expect(out.status == 0)
        #expect(text(out.stdout).contains("'cx' is limited until"))
        let events = try object(try cli.run(["events", "--json"]))
        let list = try #require(events["events"] as? [[String: Any]])
        let hit = list.filter {
            $0["label"] as? String == "cx" && $0["type"] as? String == "limited"
        }
        #expect(hit.count == 1)
        // The launch (the one start with no argument) comes before the read that follows it.
        let args = cli.fakeRecord("codex-args.log").split(
            separator: "\n", omittingEmptySubsequences: false
        ).map(String.init)
        let launch = try #require(args.firstIndex(of: ""))
        let read = try #require(args.firstIndex(of: "app-server"))
        #expect(launch < read)
        // A pick now leaves the account out.
        let pick = try cli.run(["pick", "--json", "--engine", "codex"])
        #expect(pick.status == 2)
    }

    @Test func aWindowLimitAfterARunIsListedAndItsEndIsListedToo() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.stageCodex(week: 98)
        let hit = try cli.run(["run", "cx"])
        #expect(text(hit.stdout).contains("'cx' is limited until"))
        func types() throws -> [String] {
            let events = try object(try cli.run(["events", "--json", "--label", "cx"]))
            let list = try #require(events["events"] as? [[String: Any]])
            return list.compactMap { $0["type"] as? String }
        }
        #expect(try types().contains("limited"))
        try cli.stageCodex(week: 5)
        _ = try cli.run(["run", "cx"])
        #expect(try types().suffix(2) == ["limited", "limit_cleared"])
    }

    @Test func eventsWrittenWithTheLongWindowNameStillShow() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let path = cli.dataRoot.appendingPathComponent("state/events.jsonl")
        var body = try String(contentsOf: path, encoding: .utf8)
        let id = try #require(body.split(separator: "\n").first.map(String.init))
        _ = id
        body += """
            {"accountKey":"x","at":"2026-12-20T10:00:00Z","label":"cx","resetsAt":"2026-12-21T10:00:00Z","seq":99,"text":"Limited.","type":"limited","window":"seven_day"}

            """
        try body.write(to: path, atomically: true, encoding: .utf8)
        let list = try #require(
            try object(try cli.run(["events", "--json", "--label", "cx"]))["events"]
                as? [[String: Any]])
        #expect(list.contains { $0["seq"] as? Int == 99 })
    }

    @Test func aClearCopiesTheWindowOfAStoredLineInTheShortSpelling() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.stageCodex(week: 98)
        _ = try cli.run(["run", "cx"])
        // A limit written by 1.5.0 names its window seven_day.
        let path = cli.dataRoot.appendingPathComponent("state/events.jsonl")
        let body = try String(contentsOf: path, encoding: .utf8)
        #expect(body.contains("\"window\":\"weekly\""))
        try body.replacingOccurrences(of: "\"window\":\"weekly\"", with: "\"window\":\"seven_day\"")
            .write(to: path, atomically: true, encoding: .utf8)
        try cli.stageCodex(week: 5)
        _ = try cli.run(["run", "cx"])
        let after = try String(contentsOf: path, encoding: .utf8)
        let cleared = try #require(
            after.split(separator: "\n").last { $0.contains("limit_cleared") })
        #expect(cleared.contains("\"window\":\"weekly\""))
        #expect(!cleared.contains("seven_day"))
    }

    @Test func theExitStatusOfCodexIsTheExitStatusOfRun() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fake("codex-exit", "3")
        #expect(try cli.run(["run", "cx"]).status == 3)
        // The read after it still happened, and the account is not left limited by it.
        #expect(cli.fakeRecord("codex-args.log").contains("app-server"))
    }

    // MARK: pick --task with a Claude-only refusal

    @Test func claudeIsSkippedNotFatalWhenTheTaskListsCodexAndHooksAreOff() throws {
        let cli = try setUp(tasks: ["both": ["claude", "codex"], "solo": ["claude"]])
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let env = ["CLAUDE_CODE_SIMPLE": "1"]
        let both = try cli.run(["pick", "--json", "--task", "both"], env: env)
        #expect(both.status == 0, "\(text(both.stderr))")
        let answer = try object(both)
        #expect(answer["engine"] as? String == "codex" && answer["program"] as? String == "codex")
        let candidates = try #require(answer["candidates"] as? [[String: Any]])
        let claude = try #require(candidates.first { $0["engine"] as? String == "claude" })
        #expect(claude["eligible"] as? Bool == false)
        #expect((claude["reason"] as? String)?.contains("CLAUDE_CODE_SIMPLE") == true)
        let solo = try cli.run(["pick", "--json", "--task", "solo"], env: env)
        #expect(solo.status == 1)
        let plain = try cli.run(["pick", "--json"], env: env)
        #expect(plain.status == 1)
    }

    // MARK: an account whose end date has passed

    @Test func anEndedCodexAccountIsRefusedByNameAsAClaudeAccountIs() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = try ConfigStore(context: context).loadRequired()
        let index = try #require(config.accounts.firstIndex { $0.label == "cx" })
        config.accounts[index].endsAt = "2020-01-01"
        try ConfigStore(context: context).save(config)
        let before = launches(cli)
        for args in [["run", "cx"], ["run", "--print-command", "cx"]] {
            let out = try cli.run(args)
            #expect(out.status == 1, "\(args)")
            #expect(
                text(out.stderr)
                    == "Error: account ended. Run `agent-balancer config set cx ends none` to use it again.\n",
                "\(text(out.stderr))")
            #expect(out.stdout.isEmpty, "\(args)")
        }
        #expect(launches(cli) == before)
        #expect(!cli.read("state/leases.json").contains("\"cx\""))
        #expect(!cli.read("state/picks.log").contains("run by name"))
    }
}
