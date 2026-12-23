import Foundation
import Testing

@testable import Core

/// Antigravity through the CLI, against the fake `agy` in a temporary home: off until a person
/// turns it on, then one confirmed account, read only by `refresh --engine antigravity`. Not one
/// other command, a timer's or a pick's, starts the program.
@Suite struct AntigravityCLITests {
    static let label = "gx1"

    /// A home with a Claude Code login account `main`, the fakes and their replies, and, as asked,
    /// Antigravity on, its account `gx1`, a task that lists it and a stored reading of it.
    static func home(
        on: Bool, account: Bool = false, tasks: Bool = false, reading: Bool = false
    ) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.installVendorFakes()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        try cli.fake("default.exit", "0")
        try cli.stageAgy()
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: [Account(label: "main", kind: Kind.login, role: Role.pool)])
        config.fable.probe = false
        config.antigravity.enabled = on
        if account {
            var agy = Account(label: label, kind: Kind.login, role: Role.pool)
            agy.engine = Engine.antigravity
            agy.freePersonal = true
            config.accounts.append(agy)
        }
        if tasks {
            config.tasks = [
                "t": [Engine.claude, Engine.antigravity], "agy": [Engine.antigravity],
            ]
        }
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        if reading {
            let now = Date()
            func window(_ used: Double, _ reset: TimeInterval) -> WindowReading {
                WindowReading(
                    usedPercent: used, resetsAt: now.addingTimeInterval(reset), readAt: now)
            }
            var stored = Reading(source: ReadingSource.usageCommand, readAt: now)
            stored.engine = Engine.antigravity
            stored.vendorVersion = "1.5.22"
            stored.groups = [
                "Gemini models": [
                    WindowName.fiveHour: window(10, 10_000),
                    WindowName.sevenDay: window(20, 300_000),
                ]
            ]
            try ReadingStore(context: context).save(stored, label: label)
        }
        return cli
    }

    static func text(_ out: Support.Output) -> String {
        String(decoding: out.stdout, as: UTF8.self) + String(decoding: out.stderr, as: UTF8.self)
    }

    static func stderr(_ out: Support.Output) -> String {
        String(decoding: out.stderr, as: UTF8.self)
    }

    static func statusJSON(_ cli: CLIHome) throws -> [String: Any] {
        let out = try cli.run(["status", "--json", "--cached"])
        return try #require(
            try JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
    }

    // MARK: off, the default

    @Test func antigravityIsOffByDefaultAndTheRegistryBytesDoNotChange() throws {
        #expect(Config().antigravity.enabled == false)
        let plain = String(decoding: try JSONEncoder().encode(Config()), as: UTF8.self)
        #expect(!plain.contains("antigravity"))
        var on = Config()
        on.antigravity.enabled = true
        let written = String(decoding: try JSONEncoder().encode(on), as: UTF8.self)
        #expect(written.contains("\"antigravity\":{\"enabled\":true}"))
        let back = try JSONDecoder().decode(Config.self, from: Data(written.utf8))
        #expect(back.antigravity.enabled)
    }

    /// While it is off, `add`, a refresh of it and a task that lists it refuse with one line that
    /// names the command that turns it on, and nothing is written or started.
    @Test func whileOffAddARefreshAndATaskRefuseWithTheCommandThatTurnsItOn() throws {
        let cli = try Self.home(on: false)
        defer { cli.cleanup() }
        let before = cli.read("config.json")
        for args in [
            ["add", Self.label, "--engine", "antigravity", "--free-personal"],
            ["add", Self.label, "--engine", "antigravity"],
            ["refresh", "--engine", "antigravity"],
            ["config", "set", "task.t", "claude,antigravity"],
        ] {
            let out = try cli.run(args)
            #expect(out.status == 1, "\(args)")
            let said = Self.stderr(out)
            #expect(said.contains(Messages.antigravityOff), "\(args): \(said)")
            #expect(said.contains("agent-balancer config set antigravity.enabled true"))
            #expect(said.split(separator: "\n").count == 1, "\(args): \(said)")
        }
        #expect(cli.read("config.json") == before)
        #expect(cli.agyStarts.isEmpty)
    }

    /// A task that lists only Antigravity, picked while it is off, says why nothing is picked, and
    /// a task that lists Claude Code too says nothing of it.
    @Test func whileOffATaskThatListsOnlyItSaysItIsOffAndAMixedTaskStillPicksMain() throws {
        let cli = try Self.home(on: false, account: true, tasks: true)
        defer { cli.cleanup() }
        let only = try cli.run(["pick", "--json", "--task", "agy"])
        #expect(only.status == 2)
        let said = Self.text(only)
        #expect(
            said.contains(
                "Engine antigravity is off: turn it on with `agent-balancer config set antigravity.enabled true`."
            ), "\(said)")
        #expect(!said.contains("No account is configured."), "\(said)")
        // The Claude Code half of a mixed task is judged as before and says nothing of the engine.
        let mixed = try cli.run(["pick", "--json", "--task", "t"])
        #expect(!Self.text(mixed).lowercased().contains("antigravity"))
        #expect(cli.agyStarts.isEmpty)
    }

    /// While it is off, an account, a task and a reading of it all stay in place, and status, the
    /// pick, the menu and both MCP tools show nothing of it, and `agy` never starts.
    @Test func whileOffStatusPickTheMenuAndMCPShowNothingOfIt() throws {
        let cli = try Self.home(on: false, account: true, tasks: true, reading: true)
        defer { cli.cleanup() }
        let mcp = MCPWire.session([
            MCPWire.call(1, "status"), MCPWire.call(2, "pick", "{\"task\":\"t\"}"),
            MCPWire.call(3, "pick", "{\"engine\":\"antigravity\"}"),
        ])
        let runs: [([String], String?)] = [
            (["status"], nil), (["status", "--json"], nil),
            (["status", "--cached", "--json"], nil),
            (["pick", "--json"], nil), (["pick", "--json", "--task", "t"], nil),
            (["pick", "--json", "--engine", "antigravity"], nil), (["refresh"], nil),
            (["refresh", "--force"], nil), (["mcp"], mcp), (["doctor"], nil),
        ]
        for (args, input) in runs {
            let out = try cli.run(args, stdin: input)
            let said = Self.text(out).lowercased()
            #expect(!said.contains("antigravity"), "\(args): \(said)")
            #expect(!said.contains(Self.label), "\(args): \(said)")
            #expect(out.status != 64, "\(args)")
        }
        let status = cli.read("state/status.json")
        #expect(!status.lowercased().contains("antigravity") && !status.contains(Self.label))
        // The menu draws from that file alone, so it draws no Antigravity section.
        guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(status.utf8)) else {
            Issue.record("the status did not load")
            return
        }
        let screen = MenuBuilder.screen(
            MenuInputs(
                configExists: true, configAccounts: 2, cliFound: true, cliTried: [],
                status: .loaded(snapshot), now: Date(), backgroundMinutes: 60))
        guard case .accounts(let accounts) = screen else {
            Issue.record("no accounts screen")
            return
        }
        #expect(accounts.sections.allSatisfy { $0.engine != Engine.antigravity })
        // The registry views show the registry as stored: `config show` the account and the task
        // as written, `history` the label.
        let show = String(decoding: try cli.run(["config", "show"]).stdout, as: UTF8.self)
        #expect(show.contains("account \(Self.label)\n  kind: login"), "\(show)")
        #expect(show.contains("task.t: claude, antigravity"), "\(show)")
        #expect(!show.contains("antigravity.enabled"), "\(show)")
        let history = try cli.run(["history", "--json"])
        #expect(history.status == 0)
        #expect(String(decoding: history.stdout, as: UTF8.self).contains("\"\(Self.label)\""))
        #expect(cli.agyStarts.isEmpty)
        // Still there, untouched, for when it is turned on again.
        #expect(cli.read("config.json").contains("\"\(Self.label)\""))
        #expect(!cli.read("state/readings/\(Self.label).json").isEmpty)
    }

    // MARK: on

    @Test func onAnAccountNeedsTheConfirmationYourOwnTerminalAndOneAtMost() throws {
        let cli = try Self.home(on: true)
        defer { cli.cleanup() }
        let before = cli.read("config.json")
        let refused: [([String], [String: String], String)] = [
            (
                ["add", Self.label, "--engine", "antigravity"], [:],
                "confirm it with --free-personal. Nothing was added."
            ),
            (
                [
                    "add", Self.label, "--engine", "antigravity", "--kind", "folder",
                    "--free-personal",
                ],
                [:], "An Antigravity account is a login account"
            ),
            (
                ["add", "cx", "--engine", "codex", "--free-personal"], [:],
                "--free-personal is for an Antigravity account."
            ),
            (
                ["add", Self.label, "--engine", "antigravity", "--free-personal"],
                [ProtectedEnv.childSessionVariable: "1"], Messages.chatShellRefusal
            ),
        ]
        for (args, env, words) in refused {
            let out = try cli.run(args, env: env)
            #expect(out.status == 1, "\(args)")
            #expect(Self.stderr(out).contains(words), "\(args): \(Self.stderr(out))")
        }
        #expect(cli.read("config.json") == before)
        let added = try cli.run(["add", Self.label, "--engine", "antigravity", "--free-personal"])
        #expect(added.status == 0, "\(Self.stderr(added))")
        let said = String(decoding: added.stdout, as: UTF8.self)
        #expect(said.contains("your own free personal Google account"))
        #expect(said.contains("agy login") && said.contains("refresh --engine antigravity"))
        let config = try ConfigStore(context: ToolContext(home: cli.home, ambient: [:]))
            .loadRequired()
        let account = try #require(config.account(Self.label))
        #expect(account.resolvedEngine == Engine.antigravity && account.kind == Kind.login)
        #expect(account.freePersonal == true && account.role == Role.pool)
        let second = try cli.run(["add", "gx2", "--engine", "antigravity", "--free-personal"])
        #expect(second.status == 1)
        #expect(Self.stderr(second).contains("An Antigravity account already exists"))
        #expect(cli.agyStarts.isEmpty)
    }

    /// The spawn count: every command a timer, a scheduler, the menu's own refresh or a pick runs
    /// leaves `agy` unstarted; only `refresh --engine antigravity` starts it, for its version and
    /// its one usage read.
    @Test func onlyARefreshThatNamesTheEngineStartsAgy() throws {
        let cli = try Self.home(on: true, account: true, tasks: true)
        defer { cli.cleanup() }
        let mcp = MCPWire.session([
            MCPWire.call(1, "status"), MCPWire.call(2, "pick", "{\"task\":\"t\"}"),
        ])
        let runs: [([String], String?)] = [
            (["refresh"], nil), (["refresh", "--force"], nil),
            (["refresh", "--label", Self.label], nil),
            (["refresh", "--force", "--label", Self.label], nil),
            (["refresh", "--engine", "claude"], nil), (["refresh", "--engine", "codex"], nil),
            (["status"], nil), (["status", "--json"], nil), (["status", "--cached"], nil),
            (["status", "--cached", "--json"], nil), (["signin-check"], nil),
            (["pick", "--json"], nil), (["pick", "--json", "--task", "t"], nil),
            (["pick", "--json", "--task", "agy"], nil),
            (["pick", "--json", "--dry-run", "--task", "agy"], nil),
            (["pick", "--json", "--engine", "antigravity"], nil), (["run", Self.label], nil),
            (["doctor"], nil), (["events", "--json"], nil), (["history", "--json"], nil),
            (["config", "show"], nil), (["mcp"], mcp),
            (["config", "set", Self.label, "model-group", "Gemini models"], nil),
        ]
        for (args, input) in runs {
            let out = try cli.run(args, stdin: input)
            #expect(out.status != 64, "\(args)")
            #expect(cli.agyStarts.isEmpty, "\(args) started agy: \(cli.agyStarts)")
        }
        let plain = try cli.run(["refresh"])
        #expect(
            String(decoding: plain.stdout, as: UTF8.self).contains(
                "\(Self.label): not read: Antigravity waits for a tested agy version."))
        let engine = try cli.run(["pick", "--json", "--engine", "antigravity"])
        #expect(engine.status == 1)
        #expect(Self.stderr(engine).contains("Antigravity is picked only for a task that lists it"))
        // No agy version is tested, so its own refresh, the call the menu's button runs, refuses
        // in every form before anything starts.
        for args in [
            ["refresh", "--engine", "antigravity"], ["refresh", "--engine=antigravity", "--force"],
            ["refresh", "--engine", "antigravity", "--label", Self.label],
        ] {
            let waits = try cli.run(args)
            #expect(waits.status == 1, "\(args)")
            #expect(
                String(decoding: waits.stdout, as: UTF8.self).contains(
                    "\(Self.label): Antigravity waits for a tested agy version."), "\(args)")
        }
        #expect(cli.agyStarts.isEmpty)
        // A chat shell is refused first, even with a window: only a person reads Antigravity.
        for args in [["refresh", "--engine", "antigravity"], ["refresh", "--engine=antigravity"]] {
            let shell = try cli.run(
                args, env: AgyStage.window.merging([ProtectedEnv.childSessionVariable: "1"]) { $1 })
            #expect(shell.status == 1, "\(args)")
            #expect(Self.stderr(shell).contains(Messages.chatShellRefusal), "\(args)")
        }
        #expect(cli.agyStarts.isEmpty)
        // A test's window stands in for the one a recorded reply will give the table.
        let read = try cli.run(["refresh", "--engine", "antigravity"], env: AgyStage.window)
        #expect(read.status == 0, "\(Self.text(read))")
        #expect(cli.agyStarts == ["--version", "usage --json"])
        #expect(
            String(decoding: read.stdout, as: UTF8.self).contains(
                "\(Self.label): read (Claude and GPT models: week 5.0%, 5 hour 0.0%; "
                    + "Gemini models: week 34.0%, 5 hour 12.0%)"))
        // The named group's windows show, with the group and its age.
        let status = String(decoding: try cli.run(["status"]).stdout, as: UTF8.self)
        #expect(
            status.contains("\(Self.label) [antigravity, login] sign-in ok week 34.0% 5h 12.0%"))
        #expect(status.contains("  model group: Gemini models"))
        // The table itself holds no window, so the row waits, with a command that runs.
        #expect(status.contains("  unavailable no_tested_version: run agent-balancer doctor"))
        #expect(cli.agyStarts.count == 2)
    }

    @Test func theStatusShowsEveryGroupAndTheOneAPickJudges() throws {
        let cli = try Self.home(on: true, account: true)
        defer { cli.cleanup() }
        let now = Date()
        let reply =
            "["
            + [
                ("Gemini models", "five_hour", 90, 10_000.0),
                ("Gemini models", "weekly", 80, 400_000),
                ("Claude and GPT models", "five_hour", 50, 10_000),
                ("Claude and GPT models", "weekly", 30, 400_000),
            ].map { group, limit, left, reset in
                "{\"model_group\":\"\(group)\",\"limit\":\"\(limit)\",\"remaining_percent\":\(left),"
                    + "\"reset_time\":\"\(AgyStage.iso(now.addingTimeInterval(reset)))\"}"
            }.joined(separator: ",") + "]"
        try cli.stageAgy(reply: reply)
        #expect(
            try cli.run(["refresh", "--engine", "antigravity"], env: AgyStage.window).status == 0)
        func row() throws -> [String: Any] {
            let engines = try #require(try Self.statusJSON(cli)["engines"] as? [String: Any])
            let entry = try #require(engines[Engine.antigravity] as? [String: Any])
            return try #require((entry["accounts"] as? [[String: Any]])?.first)
        }
        // With no group named, the most used one: Claude and GPT models at 70 percent of its week.
        var shown = try row()
        #expect(shown["modelGroup"] as? String == "Claude and GPT models")
        #expect(
            (shown["modelGroups"] as? [[String: Any]])?.compactMap { $0["name"] as? String } == [
                "Claude and GPT models", "Gemini models",
            ])
        let named = try cli.run(["config", "set", Self.label, "model-group", "Gemini models"])
        #expect(named.status == 0, "\(Self.stderr(named))")
        shown = try row()
        #expect(shown["modelGroup"] as? String == "Gemini models")
        let week = (shown["windows"] as? [[String: Any]])?.first {
            $0["name"] as? String == "seven_day"
        }
        #expect(week?["usedPercent"] as? Double == 20)
        // A group the reading lacks judges none; `none` judges the most used one again.
        #expect(
            try cli.run(["config", "set", Self.label, "model-group", "Gemini Ultra"]).status == 0)
        shown = try row()
        #expect(shown["modelGroup"] is NSNull)
        #expect((shown["windows"] as? [Any])?.isEmpty == true)
        // The table holds no window yet, so the row waits ahead of every other reason; with one,
        // a named group the reading lacks is `model_group_missing` (AntigravityReaderTests).
        let missing = shown["unavailable"] as? [String: Any]
        #expect(missing?["code"] as? String == "no_tested_version")
        #expect(missing?["command"] as? String == "agent-balancer doctor")
        #expect(try cli.run(["config", "set", Self.label, "model-group", "none"]).status == 0)
        #expect(try row()["modelGroup"] as? String == "Claude and GPT models")
        // Only an Antigravity account has a group, and a name has the shape of one.
        let claude = try cli.run(["config", "set", "main", "model-group", "Gemini models"])
        #expect(claude.status == 1)
        #expect(Self.stderr(claude).contains("model-group is for an Antigravity account."))
        let odd = try cli.run(["config", "set", Self.label, "model-group", "pat@example.com"])
        #expect(odd.status == 1)
        #expect(cli.agyStarts.count == 2)
    }

    /// A name with a run of more than 16 letters, digits and underscores is refused with a message
    /// that states that rule, as the contract does; a run of 16 is still a name.
    @Test func aGroupNameWithALongRunIsRefusedByTheRuleItsMessageStates() throws {
        let cli = try Self.home(on: true, account: true)
        defer { cli.cleanup() }
        let rule =
            "A model group is 1 to 48 letters, digits, spaces or . _ ( ) + / -, starting with a letter or digit, with no run of more than 16 letters, digits and underscores, or none."
        func set(_ name: String) throws -> Support.Output {
            try cli.run(["config", "set", Self.label, "model-group", name])
        }
        let long = try set("Gemini_2_5_Flash_Lite")
        #expect(long.status == 1)
        #expect(Self.stderr(long).contains(rule), "\(Self.stderr(long))")
        let sixteen = String(repeating: "a", count: 16)
        #expect(try set(sixteen).status == 0)
        let seventeen = try set(sixteen + "a")
        #expect(seventeen.status == 1)
        #expect(Self.stderr(seventeen).contains(rule), "\(Self.stderr(seventeen))")
    }

    @Test func aGeminiAPIKeySignInReadsAsSignedOutAndLeavesNoReading() throws {
        let cli = try Self.home(on: true, account: true, reading: true)
        defer { cli.cleanup() }
        try cli.stageAgy(
            reply: "The agy usage command isn't available when you sign in with a Gemini API key.",
            exit: 1)
        let out = try cli.run(["refresh", "--engine", "antigravity"], env: AgyStage.window)
        #expect(out.status == 1)
        #expect(
            String(decoding: out.stdout, as: UTF8.self).contains(
                "\(Self.label): unavailable (signed out, or signed in with a Gemini API key: "
                    + "sign in with your Google account in your own terminal (agy login))"))
        #expect(cli.read("state/readings/\(Self.label).json").isEmpty)
        let status = String(decoding: try cli.run(["status"]).stdout, as: UTF8.self)
        #expect(status.contains("  unavailable no_tested_version: run agent-balancer doctor"))
    }

    /// The bound of the read reaches the program: a test shortens the command's deadline, the read
    /// ends there, no child outlives the command, and no reading is left to pick.
    @Test func aReadThatNeverAnswersEndsAtTheDeadlineAndNoChildOutlivesIt() throws {
        let cli = try Self.home(on: true, account: true, reading: true)
        defer { cli.cleanup() }
        try cli.fake("agy-hang-usage", "1")
        let start = Date()
        let out = try cli.run(
            ["refresh", "--engine", "antigravity"],
            env: AgyStage.window.merging(["AGENT_BALANCER_TEST_DEADLINE_SECONDS": "2"]) { $1 })
        #expect(Date().timeIntervalSince(start) < 20)
        #expect(out.status == 1)
        #expect(
            String(decoding: out.stdout, as: UTF8.self).contains(
                "\(Self.label): unavailable (agy did not answer in time)"))
        #expect(cli.read("state/readings/\(Self.label).json").isEmpty)
        #expect(cli.fakeRecord("agy-life.log").contains("term"))
        for line in cli.fakeRecord("agy-pids.log").split(separator: "\n") {
            #expect(CodexCLITests.processGone(Int32(line) ?? 0, within: 5))
        }
    }

    /// `doctor` names the Antigravity account while it is on and says what reads it: nothing
    /// until a version of `agy` is tested, and never a plain `refresh`.
    @Test func doctorSaysAntigravityWaitsAndNeverThatAPlainRefreshReadsIt() throws {
        let cli = try Self.home(on: true, account: true)
        defer { cli.cleanup() }
        let said = String(decoding: try cli.run(["doctor"]).stdout, as: UTF8.self)
        #expect(
            said.contains(
                "account \(Self.label) (login, pool)\n  engine: antigravity\n"
                    + "  sign-in: not checked here; Antigravity waits for a tested agy version.\n"),
            "\(said)")
        #expect(!said.contains("`agent-balancer refresh` reads it"), "\(said)")
        #expect(cli.agyStarts.isEmpty)
    }

    @Test func loginAndLogoutNameTheAccountsOwnEngine() throws {
        let cli = try Self.home(on: true, account: true)
        defer { cli.cleanup() }
        #expect(try cli.run(["add", "cx", "--engine", "codex"]).status == 0)
        let login = try cli.run(["login", Self.label])
        #expect(login.status == 1)
        #expect(
            Self.stderr(login).contains(
                "'\(Self.label)' is an Antigravity account. Sign in with `agy login` in Terminal; once a tested agy version is recorded, `agent-balancer refresh --engine antigravity` reads it."
            ))
        let codex = try cli.run(["login", "cx"])
        #expect(Self.stderr(codex).contains("'cx' is a Codex account. Sign in with `codex login`"))
        let logout = try cli.run(["logout", Self.label])
        #expect(logout.status == 1)
        #expect(
            Self.stderr(logout).contains(
                "'\(Self.label)' uses Antigravity's own profile. Sign it out with `agy logout` in Terminal."
            ))
        #expect(cli.agyStarts.isEmpty)
    }

    /// `agy` is found only in its fixed folders: a copy on the path or in another folder of the
    /// person's never runs, and the read starts the fake in the home's own folder, the first one
    /// the lookup tries, so no test can reach a program installed on the host.
    @Test func aDecoyOutsideTheFixedFoldersNeverRuns() throws {
        let cli = try Self.home(on: true, account: true)
        defer { cli.cleanup() }
        let decoys = Support.temporaryFolder.appendingPathComponent("ab-decoy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: decoys, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: decoys) }
        let marker = decoys.appendingPathComponent("ran")
        let places = [
            decoys, cli.home.appendingPathComponent("bin"),
            cli.home.appendingPathComponent(".npm-global/bin"),
            cli.home.appendingPathComponent("Applications/Antigravity.app/Contents/MacOS"),
        ]
        for place in places {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            let decoy = place.appendingPathComponent("agy")
            try "#!/bin/sh\ntouch '\(marker.path)'\nexit 0\n".write(
                to: decoy, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: decoy.path)
        }
        let path = places.map(\.path).joined(separator: ":") + ":/usr/bin:/bin"
        let out = try cli.run(
            ["refresh", "--engine", "antigravity"],
            env: AgyStage.window.merging(["PATH": path]) { $1 })
        #expect(out.status == 0, "\(Self.text(out))")
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        let ran = cli.fakeRecord("agy-identity.log").split(separator: "\n").map(String.init)
        #expect(ran.count == 2)
        let fake = cli.home.appendingPathComponent(".local/bin/agy").path
        for started in ran {
            #expect(CodexCLITests.real(started) == CodexCLITests.real(fake))
        }
    }

    // MARK: the documents say what the tool does

    @Test func theContractNamesTheSettingTheCommandsTheShapeAndTheRows() throws {
        let contract = try ContractAndArchitectureTextTests.prose("docs/CONTRACT.md")
        let part = try #require(
            contract.components(separatedBy: "### Antigravity accounts").dropFirst().first)
        for fact in [
            "Antigravity is not verified with a real account yet, and it is off unless you turn it on",
            "agent-balancer config set antigravity.enabled true",
            "agent-balancer add <label> --engine antigravity --free-personal",
            "agent-balancer refresh --engine antigravity", "within 30 seconds", "`agy login`",
            "`model_group`, `limit`, `remaining_percent` and `reset_time`",
            "`engines.antigravity.accounts[].modelGroups`", "`modelGroup`",
            "`agent-balancer config set <label> model-group <name>`",
            "`CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `GEMINI_API_KEY` and `GOOGLE_API_KEY`",
            "reads as signed out", "`run` does not start it.",
            "`Antigravity waits for a tested agy version.` and exits 1",
            "refuse before anything starts, not even `agy --version`",
            "in a chat shell the command refuses", "`no_tested_version`",
            "asks only a version inside the window for its usage",
            "antigravity.google/docs/cli/reference",
            "Google documents no exit status, so any failed run reads as signed out",
            "`config show` and `history` show the registry as it is stored",
        ] {
            #expect(part.contains(fact), "\(fact)")
        }
        // The rows of the example have the shape of the rows the tool prints.
        let cli = try Self.home(on: true, account: true)
        defer { cli.cleanup() }
        #expect(
            try cli.run(["config", "set", Self.label, "model-group", "Gemini models"]).status == 0)
        #expect(
            try cli.run(["refresh", "--engine", "antigravity"], env: AgyStage.window).status == 0)
        let lines = String(decoding: try cli.run(["status", "--cached"]).stdout, as: UTF8.self)
            .split(separator: "\n").map(String.init)
        let index = try #require(lines.firstIndex { $0.hasPrefix("\(Self.label) [antigravity,") })
        let shape =
            #"^gx1 \[antigravity, login\] sign-in ok week [0-9.]+% 5h [0-9.]+% resets .+$"#
        #expect(lines[index].range(of: shape, options: .regularExpression) != nil, "\(lines)")
        #expect(lines[index + 1] == "  model group: Gemini models")
        #expect(part.contains("ag [antigravity, login] sign-in ok week 34.0% 5h 12.0% resets"))
        #expect(part.contains("model group: Gemini models"))
    }

    @Test func theArchitectureNamesTheReadItsBoundsItsShapeAndTheSetting() throws {
        let part = try ContractAndArchitectureTextTests.section("### Antigravity", level: "##")
        for fact in [
            "Antigravity is not verified with a real account yet",
            "`config set antigravity.enabled true`", "`Config.active`",
            "`refresh --engine antigravity`", "`MenuController.refreshEngine`", "`personOnly`",
            "30 seconds (`AntigravityReader.killSeconds`)", "`AntigravityShape`",
            "at most 16 rows", "at most 8 groups", "`weekly` or `five_hour`",
            "`Tests/Fixtures/antigravity/usage_reply_doc_derived.json`", "most used group",
            "`pick --engine antigravity` exits 1",
            "an `agy` child gets no profile variable", "`freePersonal`",
            "`Unavailable.noTestedVersion`", "`AGENT_BALANCER_TEST_AGY_WINDOW`",
            "asks only a version inside the window for its usage",
            "with no run of more than 16 letters, digits and underscores",
            "Google documents no exit status, so any failed run is signed out",
        ] {
            #expect(part.contains(fact), "\(fact)")
        }
        #expect(AntigravityShape.maxGroups == 8)
    }

    /// Turning it off hides the account at once, and turning it on shows it again as it was.
    @Test func turningItOffHidesItAndTurningItOnShowsItAgain() throws {
        let cli = try Self.home(on: true, account: true)
        defer { cli.cleanup() }
        #expect(
            try cli.run(["refresh", "--engine", "antigravity"], env: AgyStage.window).status == 0)
        #expect((try Self.statusJSON(cli)["engines"] as? [String: Any])?[Engine.antigravity] != nil)
        #expect(
            String(decoding: try cli.run(["config", "show"]).stdout, as: UTF8.self).contains(
                "antigravity.enabled: true"))
        let off = try cli.run(["config", "set", "antigravity.enabled", "false"])
        #expect(off.status == 0, "\(Self.stderr(off))")
        #expect(String(decoding: off.stdout, as: UTF8.self).contains("Antigravity is off"))
        #expect(try Self.statusJSON(cli)["engines"] == nil)
        let config = try #require(
            try JSONSerialization.jsonObject(with: Data(cli.read("config.json").utf8))
                as? [String: Any])
        #expect(config["antigravity"] == nil)
        #expect(
            !String(decoding: try cli.run(["config", "show"]).stdout, as: UTF8.self).contains(
                "antigravity.enabled"))
        #expect(try cli.run(["config", "set", "antigravity.enabled", "true"]).status == 0)
        #expect((try Self.statusJSON(cli)["engines"] as? [String: Any])?[Engine.antigravity] != nil)
        // A consent command: a chat shell cannot turn it on.
        let shell = try cli.run(
            ["config", "set", "antigravity.enabled", "true"],
            env: [ProtectedEnv.childSessionVariable: "1"])
        #expect(shell.status == 1)
        #expect(cli.agyStarts.count == 2)
    }
}
