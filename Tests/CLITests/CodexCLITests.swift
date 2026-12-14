import Core
import Foundation
import Testing

/// `add --engine codex`, `refresh` and `status` for a Codex account, through the built tool and a
/// fake `codex app-server` in the temporary home. No test starts a real `codex`: the lookup tries
/// the home's own `.local/bin` first and looks nowhere else the temporary home could be outranked.
@Suite struct CodexCLITests {
    func setUp(claude: Bool = true, add: Bool = true, timeout: Int? = nil) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.installVendorFakes()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        try cli.fake("default.exit", "0")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(
            accounts: claude
                ? [
                    Account(
                        label: "main", kind: Kind.login, role: Role.pool,
                        email: "main@example.com", expectedPlanTier: "max_20x")
                ] : [])
        config.fable.probe = false
        if let timeout { config.probe.timeoutSeconds = timeout }
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        try cli.stageCodex()
        if add { #expect(try cli.run(["add", "cx", "--engine", "codex"]).status == 0) }
        return cli
    }

    func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    func object(_ out: Support.Output) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
    }

    func requests(_ cli: CLIHome) -> [String] {
        cli.fakeRecord("codex-requests.log").split(separator: "\n").map(String.init)
    }

    /// The seconds the fake has waited for a program to end, up to `seconds`.
    func gone(_ cli: CLIHome, within seconds: Double = 5) -> Bool {
        let pids = cli.fakeRecord("codex-pids.log").split(separator: "\n").compactMap {
            Int32($0)
        }
        return pids.allSatisfy { Self.processGone($0, within: seconds) }
    }

    /// True once no process has `pid`, waiting up to `seconds` for a child that is still ending.
    static func processGone(_ pid: Int32, within seconds: Double) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if kill(pid, 0) == -1 && errno == ESRCH { return true }
            usleep(50_000)
        } while Date() < end
        return false
    }

    /// The path by the system's own resolution, which keeps `/private` where Foundation drops it.
    static func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    // MARK: add

    @Test func addMakesALoginAccountOfTheCodexEngineAndStartsNoProgram() throws {
        let cli = try setUp(add: false)
        defer { cli.cleanup() }
        let out = try cli.run(["add", "cx", "--engine", "codex"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(text(out.stdout).contains("as a Codex account in the pool"))
        let context = ToolContext(home: cli.home, ambient: [:])
        let config = try ConfigStore(context: context).loadRequired()
        let account = try #require(config.account("cx"))
        #expect(
            account.engine == "codex" && account.kind == Kind.login && account.role == Role.pool)
        #expect(config.loginAccount?.label == "main")
        #expect(cli.fakeRecord("codex-args.log").isEmpty)
        #expect(
            !FileManager.default.fileExists(
                atPath: cli.dataRoot.appendingPathComponent("engines").path))
    }

    @Test func addRefusesAnotherKindASecondCodexAccountAndAnUnknownEngine() throws {
        let cli = try setUp(add: false)
        defer { cli.cleanup() }
        for args in [
            ["add", "cx", "--engine", "codex", "--kind", "token"],
            ["add", "cx", "--engine", "codex", "--kind", "folder"],
            ["add", "cx", "--engine", "antigravity"], ["add", "cx", "--engine", "nope"],
        ] {
            let out = try cli.run(args)
            #expect(out.status == 1, "\(args)")
            #expect(!cli.read("config.json").contains("\"cx\""), "\(args)")
        }
        #expect(try cli.run(["add", "cx", "--engine", "codex", "--kind", "login"]).status == 0)
        let second = try cli.run(["add", "cy", "--engine", "codex"])
        #expect(second.status == 1)
        #expect(text(second.stderr).contains("A Codex account already exists"))
        #expect(!cli.read("config.json").contains("\"cy\""))
        // The kinds a Claude Code account takes are as they were.
        #expect(try cli.run(["add", "tok"]).status == 0)
        #expect(try cli.run(["add", "login1", "--kind", "login"]).status == 1)
    }

    @Test func theAddHelpPageListsTheEngineOption() throws {
        let page = try LeakMatrixTests.help(["add"])
        #expect(page.contains("--engine"))
        #expect(page.contains("claude") && page.contains("codex"))
    }

    // MARK: refresh

    @Test func theExchangeSendsOnlyTheFourRequestsInOrder() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        let out = try cli.run(["refresh"])
        #expect(out.status == 0, "\(text(out.stdout)) \(text(out.stderr))")
        let sent = requests(cli)
        #expect(sent == CodexWire.requests.map { String(decoding: $0, as: UTF8.self) })
        let methods = try sent.map {
            try #require(
                (JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["method"]
                    as? String)
        }
        #expect(
            methods == ["initialize", "initialized", "account/read", "account/rateLimits/read"])
        #expect(
            sent.allSatisfy { !$0.contains("jsonrpc") && !$0.contains("supports" + "LunaReserve") })
        #expect(sent[2].contains("\"refreshToken\":false"))
        #expect(sent[3].contains("\"excludeResetCreditDetails\":true"))
        // The program was started with `--version` and `app-server` and nothing else.
        let started = cli.fakeRecord("codex-args.log").split(separator: "\n").map(String.init)
        #expect(started == ["--version", "app-server"])
    }

    @Test func refreshStoresTwoWindowsAndStatusShowsTheRow() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(["refresh"])
        #expect(out.status == 0)
        let shown = text(out.stdout)
        #expect(shown.contains("cx: read (5 hour 12.0%, week 34.0%)"), "\(shown)")
        #expect(shown.contains("main: read"))
        let reading = cli.read("state/readings/cx.json")
        #expect(reading.contains("\"app_server\"") && reading.contains("\"five_hour\""))
        #expect(reading.contains("\"seven_day\"") && reading.contains("\"0.177.4\""))
        let json = try object(try cli.run(["status", "--cached", "--json"]))
        let engines = try #require(json["engines"] as? [String: Any])
        let codex = try #require(engines["codex"] as? [String: Any])
        let rows = try #require(codex["accounts"] as? [[String: Any]])
        let row = try #require(rows.first)
        #expect(row["label"] as? String == "cx" && row["signIn"] as? String == "ok")
        #expect((row["windows"] as? [[String: Any]])?.count == 2)
        #expect(row["allowed"] as? Bool == true && row["vendorVersion"] as? String == "0.177.4")
        #expect(row["unavailable"] is NSNull && row["plan"] is NSNull)
        let table = text(try cli.run(["status", "--cached"]).stdout)
        #expect(
            table.contains("cx [codex, login] sign-in ok week 34.0% 5h 12.0% resets "), "\(table)")
        // The Claude account is a Claude row and never a Codex one.
        let claudeRows = try #require(json["accounts"] as? [[String: Any]])
        #expect(claudeRows.map { $0["label"] as? String } == ["main"])
    }

    @Test func aCodexOnlySetupShowsItsRowAndNoEmptyMessage() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        let table = text(try cli.run(["status", "--cached"]).stdout)
        #expect(table.contains("cx [codex, login]"))
        #expect(!table.contains("No accounts are set up."))
        // Nothing here started Claude Code.
        #expect(cli.fakeRecord("args.log").isEmpty)
    }

    @Test func aRefreshOfBothEnginesProbesClaudeOnceAndReadsCodexOnce() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        let probes = cli.fakeRecord("args.log").split(separator: "\n").filter { $0.hasPrefix("-p") }
        #expect(probes.count == 1)
        #expect(
            cli.fakeRecord("codex-args.log").split(separator: "\n").filter { $0 == "app-server" }
                .count == 1)
        let one = try cli.run(["refresh", "--label", "cx", "--force"])
        #expect(one.status == 0)
        #expect(text(one.stdout).contains("cx: read") && !text(one.stdout).contains("main:"))
    }

    struct Case: Sendable, CustomStringConvertible {
        let name: String
        let stage: @Sendable (CLIHome) throws -> Void
        var description: String { name }
    }

    static let at = Int(Date().timeIntervalSince1970)

    static let cases: [Case] = [
        Case(name: "schema drift") {
            try $0.fake("codex-reply-limits.json", "{\"limits\":{\"weekly\":5}}")
        },
        Case(name: "a missing field") {
            try $0.fake(
                "codex-reply-limits.json",
                CodexStage.limits(["{\"windowDurationMins\":10080,\"resetsAt\":\(at + 100_000)}"]))
        },
        Case(name: "an out-of-range field") {
            try $0.fake(
                "codex-reply-limits.json",
                CodexStage.limits([CodexStage.window(101, minutes: 10080, reset: at + 100_000)]))
        },
        Case(name: "an error answer") {
            try $0.fake("codex-error-limits.json", "{\"code\":-32000,\"message\":\"not allowed\"}")
        },
        Case(name: "a signed-out account") {
            try $0.fake("codex-reply-account.json", CodexStage.account(signedIn: false))
        },
        Case(name: "no weekly window") {
            try $0.fake(
                "codex-reply-limits.json",
                CodexStage.limits([CodexStage.window(5, minutes: 300, reset: at + 1_000)]))
        },
    ]

    @Test(arguments: cases)
    func eachFailureIsUnavailableAndTheAccountCannotBePicked(item: Case) throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(try cli.run(["pick", "--engine", "codex", "--json", "--dry-run"]).status == 0)
        try item.stage(cli)
        let out = try cli.run(["refresh", "--force"])
        #expect(out.status == 1, "\(item.name)")
        #expect(text(out.stdout).contains("cx: unavailable ("), "\(item.name): \(text(out.stdout))")
        #expect(cli.read("state/readings/cx.json").isEmpty, "\(item.name) left a reading")
        let pick = try cli.run(["pick", "--engine", "codex", "--json"])
        #expect(pick.status == 2, "\(item.name) was picked")
        let answer = try object(pick)
        #expect(answer["label"] is NSNull && answer["args"] is NSNull)
        let status = try object(try cli.run(["status", "--cached", "--json"]))
        let engines = try #require(status["engines"] as? [String: Any])
        let rows = try #require(
            (engines["codex"] as? [String: Any])?["accounts"] as? [[String: Any]])
        #expect(rows.first?["unavailable"] is [String: Any], "\(item.name)")
    }

    @Test func aProgramThatNeverAnswersTimesOutAndNoChildOutlivesTheCLI() throws {
        let cli = try setUp(claude: false, timeout: 2)
        defer { cli.cleanup() }
        try cli.fake("codex-hang-limits", "1")
        let start = Date()
        let out = try cli.run(["refresh"])
        let took = Date().timeIntervalSince(start)
        #expect(out.status == 1)
        #expect(text(out.stdout).contains("did not answer in time"))
        #expect(took < 20, "took \(took)")
        #expect(cli.read("state/readings/cx.json").isEmpty)
        #expect(gone(cli))
    }

    @Test func theCodexReadStopsAtTheRefreshDeadlineLikeTheSignInChecks() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        try cli.fake("codex-hang-limits", "1")
        let start = Date()
        let out = try cli.run(["refresh"], env: ["AGENT_BALANCER_TEST_DEADLINE_SECONDS": "2"])
        let took = Date().timeIntervalSince(start)
        // The probe timeout alone is 60 seconds; only the shared end cuts the wait to a few.
        #expect(took < 25, "took \(took)")
        #expect(out.status == 1)
        #expect(cli.read("state/readings/cx.json").isEmpty)
        #expect(gone(cli))
    }

    @Test func aProgramThatIgnoresTheEndOfItsInputIsTerminatedAndNoChildOutlivesTheCLI() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        try cli.fake("codex-ignore-eof", "1")
        let start = Date()
        let out = try cli.run(["refresh"])
        let took = Date().timeIntervalSince(start)
        #expect(out.status == 0)
        // Five seconds of grace after the input closed, then the terminate signal.
        #expect(took >= 5, "took \(took)")
        #expect(gone(cli, within: 1), "a child outlived the CLI")
        let life = cli.fakeRecord("codex-life.log")
        #expect(life.contains("eof") && life.contains("term"))
    }

    @Test func aOneMebibyteAdversarialReplyIsRejectedInBoundedTime() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        let filler = String(repeating: "x", count: 1_048_576)
        try cli.fake(
            "codex-raw-limits.txt", "{\"id\":3,\"result\":{\"rateLimits\":\"\(filler)\"}}\n")
        let start = Date()
        let out = try cli.run(["refresh"])
        let took = Date().timeIntervalSince(start)
        #expect(out.status == 1)
        #expect(took < 15, "took \(took)")
        #expect(text(out.stdout).contains("unavailable (the reply did not match"))
        #expect(cli.read("state/readings/cx.json").isEmpty)
        #expect(gone(cli))
        #expect(out.stdout.count < 2000)
    }

    @Test func ordinaryUsageAllowedFalseReadsAsLimitedAndIsNotPicked() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        try cli.stageCodex(allowed: "false")
        let out = try cli.run(["refresh"])
        #expect(out.status == 0 && text(out.stdout).contains(", limited)"))
        let table = text(try cli.run(["status", "--cached"]).stdout)
        #expect(table.contains("limited: the vendor says ordinary use is closed"))
        let pick = try cli.run(["pick", "--engine", "codex", "--json"])
        #expect(pick.status == 2)
        let candidates = try #require(try object(pick)["candidates"] as? [[String: Any]])
        #expect((candidates.first?["reason"] as? String)?.hasPrefix("Limited until") == true)
    }

    @Test func aVersionOutsideTheTestedWindowIsReadButNeverPicked() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        try cli.stageCodex(version: "codex-cli 0.178.0")
        #expect(try cli.run(["refresh"]).status == 0)
        let table = text(try cli.run(["status", "--cached"]).stdout)
        #expect(table.contains("unavailable version_untested"), "\(table)")
        #expect(try cli.run(["pick", "--engine", "codex", "--json"]).status == 2)
    }

    @Test func aHealthyAccountIsPickedWithAProgramAloneRecipe() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        let out = try cli.run(["pick", "--engine", "codex", "--json"])
        #expect(out.status == 0, "\(text(out.stdout))")
        let answer = try object(out)
        #expect(answer["engine"] as? String == "codex" && answer["program"] as? String == "codex")
        #expect(answer["label"] as? String == "cx")
        #expect((answer["args"] as? [String]) == [] && (answer["env"] as? [String: String]) == [:])
        #expect(!text(out.stdout).contains("--settings"))
        // No program started for the pick.
        #expect(cli.fakeRecord("codex-args.log").split(separator: "\n").count == 2)
    }

    @Test func aPickAndACachedStatusNeverStartCodex() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let task = try cli.run(["config", "set", "task.review", "claude,codex"])
        #expect(task.status == 0, "\(text(task.stderr))")
        #expect(try cli.run(["refresh"]).status == 0)
        func starts() -> Int {
            ["codex-args.log", "agy-args.log"].flatMap {
                cli.fakeRecord($0).split(separator: "\n")
            }.count
        }
        let before = starts()
        for args in [
            ["pick", "--json"], ["pick", "--json", "--engine", "codex"],
            ["pick", "--json", "--task", "review"],
            ["pick", "--json", "--dry-run", "--engine", "codex"],
            ["status", "--cached", "--json"], ["status", "--cached"],
        ] {
            _ = try cli.run(args)
        }
        #expect(starts() == before, "a pick or a cached status started a vendor program")
        #expect(before == 2)
    }

    // MARK: no live vendor call, nothing outside the data folder

    @Test func theFakeIsTheProgramThatRanAndADecoyOutsideTheHomeNeverRuns() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        let decoys = Support.temporaryFolder.appendingPathComponent("ab-decoy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: decoys, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: decoys) }
        let marker = decoys.appendingPathComponent("ran")
        let decoy = decoys.appendingPathComponent("codex")
        try "#!/bin/sh\ntouch '\(marker.path)'\n".write(
            to: decoy, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: decoy.path)
        let out = try cli.run(["refresh"], env: ["PATH": decoys.path + ":/usr/bin:/bin"])
        #expect(out.status == 0)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        let ran = cli.fakeRecord("codex-identity.log").split(separator: "\n").map(String.init)
        #expect(ran.count == 2)
        let fake = cli.home.appendingPathComponent(".local/bin/codex").path
        for path in ran {
            #expect(Self.real(path) == Self.real(fake))
        }
    }

    @Test func nothingOutsideTheDataFolderChangesAndTheVendorHomeIsNeverWritten() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try EngineHomes.plant(EngineHomes.signIns(), under: cli.home)
        let before = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        for args in [
            ["refresh"], ["status", "--json"], ["pick", "--engine", "codex", "--json"],
            ["remove", "cx"],
        ] {
            _ = try cli.run(args)
        }
        let after = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        #expect(
            TreeSnapshot.differences(before, after).isEmpty,
            "\(TreeSnapshot.differences(before, after))")
        // The account and its reading are gone together.
        #expect(!cli.read("config.json").contains("\"cx\""))
        #expect(cli.read("state/readings/cx.json").isEmpty)
    }

    @Test func noCommandStartsClaudeCodeForACodexAccount() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        for args in [
            ["login", "cx"], ["run", "cx"], ["run", "--print-command", "cx"], ["verify", "cx"],
            ["signin-check"], ["status"], ["refresh"],
        ] {
            let out = try cli.run(args)
            if ["login", "verify"].contains(args[0]) {
                #expect(out.status != 0, "\(args)")
            }
        }
        #expect(cli.fakeRecord("args.log").isEmpty, "Claude Code was started")
        let login = try cli.run(["login", "cx"])
        #expect(
            text(login.stderr).contains("`codex login`")
                || text(login.stdout).contains("`codex login`") || login.status != 0)
        // `run` starts Codex itself for a Codex account, and never Claude Code.
        let run = try cli.run(["run", "cx"])
        #expect(run.status == 0)
        #expect(!text(run.stderr).contains("is not a Claude Code account"))
    }

    @Test func doctorNamesTheEngineAndChecksNoSignInForIt() throws {
        func checks(_ cli: CLIHome) -> Int {
            cli.fakeRecord("args.log").split(separator: "\n").filter { $0.hasPrefix("auth status") }
                .count
        }
        let alone = try setUp(add: false)
        defer { alone.cleanup() }
        _ = try alone.run(["doctor"])
        let both = try setUp()
        defer { both.cleanup() }
        let shown = text(try both.run(["doctor"]).stdout)
        #expect(shown.contains("account cx (login, pool)"), "\(shown)")
        #expect(shown.contains("engine: codex"))
        #expect(shown.contains("not checked here"))
        // Claude's sign-in check ran for `main` as it does with no Codex account.
        #expect(checks(both) == checks(alone) && checks(both) > 0)
    }

    // MARK: the documents say what the tool does

    @Test func theContractNamesTheCommandTheRowsAndEveryCodeTheTableCanShow() throws {
        let contract = try ContractAndArchitectureTextTests.prose("docs/CONTRACT.md")
        let part = try #require(contract.components(separatedBy: "### Codex accounts").last)
        #expect(part.contains("agent-balancer add <label> --engine codex"))
        // Every `unavailable` code the status can give for a Codex account is in the sentence.
        for code in ["no_reading", "signed_out", "version_untested", "unknown"] {
            #expect(part.contains("`\(code)`") || part.contains(" \(code) "), "\(code)")
        }
        #expect(part.contains("`codex login`") && part.contains("`engines.codex.accounts[]`"))
        // The row of the example has the shape of the row the tool prints.
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        let row = try #require(
            text(try cli.run(["status", "--cached"]).stdout).split(separator: "\n").first {
                $0.hasPrefix("cx [codex, login]")
            })
        let shape = #"^cx \[codex, login\] sign-in ok week [0-9.]+% 5h [0-9.]+% resets .+$"#
        #expect(row.range(of: shape, options: .regularExpression) != nil, "\(row)")
        #expect(part.contains("cx [codex, login] sign-in ok week 34.0% 5h 12.0% resets"))
    }

    @Test func theArchitectureNamesTheRequestsTheLimitsAndTheWindows() throws {
        let doc = try ContractAndArchitectureTextTests.prose("docs/ARCHITECTURE.md")
        let part = try #require(doc.components(separatedBy: "### Codex").dropFirst().first)
        for method in ["initialize", "initialized", "account/read", "account/rateLimits/read"] {
            #expect(part.contains(method), "\(method)")
        }
        for fact in [
            "`refreshToken: false`", "`excludeResetCreditDetails: true`", "`supportsLunaReserve`",
            "5 seconds", "1 MiB", "256 KiB", "300 minutes is `five_hour`", "10080 is `seven_day`",
            "`0.177.0` to `0.177.999`",
        ] {
            #expect(part.contains(fact), "\(fact)")
        }
    }
}
