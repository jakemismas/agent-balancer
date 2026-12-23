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

    @Test func theAddHelpSaysWhatEndingSoonDoesWithNoFiveHourLimit() throws {
        let page = try LeakMatrixTests.help(["add"])
        let flat = page.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(
            flat.contains(
                "once its 5-hour use is known or `no-limit five_hour` is set or detected. Use it or --ends, not both."
            ))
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

    @Test func aRefreshReadsNoCodexAccountWhoseLastDayIsOverUnlessItIsNamed() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = try ConfigStore(context: context).loadRequired()
        let at = try #require(config.accounts.firstIndex { $0.label == "cx" })
        config.accounts[at].endsAt = "2026-01-01"
        try ConfigStore(context: context).save(config)
        func starts() -> Int {
            cli.fakeRecord("codex-args.log").split(separator: "\n").filter { $0 == "app-server" }
                .count
        }
        for force in [[], ["--force"]] {
            let out = try cli.run(["refresh"] + force)
            #expect(out.status == 0, "\(force) \(text(out.stdout))")
            #expect(text(out.stdout).contains("cx: not read: the account has ended\n"), "\(force)")
            #expect(!text(out.stdout).contains("cx: read"), "\(force)")
            #expect(starts() == 0, "\(force)")
        }
        let named = try cli.run(["refresh", "--label", "cx"])
        #expect(text(named.stdout).contains("cx: read"), "\(text(named.stdout))")
        #expect(starts() == 1)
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
        // A signed-out read keeps only its reason there, which no reader takes for a reading.
        #expect(
            !cli.read("state/readings/cx.json").contains("usedPercent"),
            "\(item.name) left a reading")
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

    @Test func aPickWithNoCodexProgramGivesTheWholeInstallSentence() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        try FileManager.default.removeItem(at: cli.home.appendingPathComponent(".local/bin/codex"))
        for flags in [["--dry-run"], ["--json"]] {
            let out = try cli.run(["pick", "--engine", "codex"] + flags)
            let said = text(out.stdout) + text(out.stderr)
            #expect(said.contains("custom install folder is not found."), "\(said)")
            #expect(!said.contains("..."), "\(said)")
        }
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

    @Test func aWeeklyUseOverTheLimitSettingReadsAsLimitedInStatusAndRecordsNoEvent() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        try cli.stageCodex(week: 99)
        #expect(try cli.run(["refresh", "--force"]).status == 0)
        let table = text(try cli.run(["status", "--cached"]).stdout)
        #expect(table.contains("  limited (weekly) until "), "\(table)")
        let json = try object(try cli.run(["status", "--cached", "--json"]))
        let engines = try #require(json["engines"] as? [String: Any])
        let accounts = try #require(
            (engines["codex"] as? [String: Any])?["accounts"] as? [[String: Any]])
        let limited = try #require(accounts.first?["limited"] as? [String: Any])
        #expect(limited["window"] as? String == "weekly" && limited["resetsAt"] is String)
        #expect(!cli.read("state/events.jsonl").contains("limited"))
        // The picker refuses the same account for the same reason.
        let pick = try cli.run(["pick", "--engine", "codex", "--json"])
        #expect(pick.status == 2)
        // A lower setting that the use stays under shows no line.
        try cli.stageCodex(week: 50)
        #expect(try cli.run(["refresh", "--force"]).status == 0)
        #expect(!text(try cli.run(["status", "--cached"]).stdout).contains("limited ("))
    }

    @Test func aWindowThatHasResetSinceTheReadingShowsNoLimitedLine() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        try cli.stageCodex(week: 99, weekResetIn: -100)
        #expect(try cli.run(["refresh", "--force"]).status == 0)
        let table = text(try cli.run(["status", "--cached"]).stdout)
        #expect(!table.contains("limited ("), "\(table)")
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

    @Test func aPlainRefreshReadsAgainWhenTheStoredVersionIsOutsideTheWindow() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        try cli.stageCodex(version: "codex-cli 0.178.0")
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(try cli.run(["pick", "--engine", "codex", "--json"]).status == 2)
        // Codex is updated into the window: the stored reading is not trusted as fresh.
        try cli.stageCodex(version: "codex-cli 0.177.4")
        let again = text(try cli.run(["refresh"]).stdout)
        #expect(again.contains("cx: read"), "\(again)")
        #expect(!again.contains("cx: fresh"), "\(again)")
        let pick = try object(try cli.run(["pick", "--engine", "codex", "--json"]))
        #expect(pick["label"] as? String == "cx")
        // A reading inside the window stays fresh.
        #expect(text(try cli.run(["refresh"]).stdout).contains("cx: fresh"))
    }

    @Test func aPlainRefreshKeepsAReadingFreshWhenTheUntestedVersionDidNotChange() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        try cli.stageCodex(version: "codex-cli 0.178.0")
        #expect(text(try cli.run(["refresh"]).stdout).contains("cx: read"))
        let again = text(try cli.run(["refresh"]).stdout)
        #expect(again.contains("cx: fresh"), "\(again)")
    }

    @Test func aVersionTheToolCannotParseIsUntestedAndEveryPickReasonNamesAStep() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        try cli.stageCodex(version: "codex-cli unknown-build")
        #expect(try cli.run(["refresh", "--engine", "codex"]).status == 0)
        let table = text(try cli.run(["status", "--cached"]).stdout)
        #expect(table.contains("unavailable version_untested"), "\(table)")
        func reason(_ cli: CLIHome) throws -> String {
            let pick = try cli.run(["pick", "--engine", "codex", "--json"])
            #expect(pick.status == 2)
            let candidates = try #require(try object(pick)["candidates"] as? [[String: Any]])
            return try #require(candidates.first?["reason"] as? String)
        }
        #expect(try reason(cli).contains("`agent-balancer doctor`"))
        let doctor = text(try cli.run(["doctor"]).stdout)
        #expect(doctor.contains("codex --version"), "\(doctor)")
        // A version outside the window names the same step.
        try cli.stageCodex(version: "codex-cli 0.178.0")
        #expect(try cli.run(["refresh", "--engine", "codex", "--force"]).status == 0)
        #expect(try reason(cli).contains("`agent-balancer doctor`"))
    }

    @Test func aFailedRefreshOfTheProgramThatEndsAtStartNamesItsExitAndAStep() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        let program = cli.home.appendingPathComponent(".local/bin/codex")
        let script = """
            #!/bin/sh
            if [ "$1" = "--version" ]; then echo "codex-cli 0.177.4"; exit 0; fi
            echo "stderr-words-of-the-program" >&2
            exit 3
            """
        try script.write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: program.path)
        let out = try cli.run(["refresh", "--engine", "codex", "--force"])
        let shown = cli.everything(out)
        #expect(shown.contains("exit status 3"), "\(shown)")
        #expect(shown.contains("run `codex` in your own terminal to see why"), "\(shown)")
        #expect(!shown.contains("stderr-words-of-the-program"))
    }

    @Test func doctorNamesAMissingCodexProgramAndStartsNoCodex() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh", "--engine", "codex"]).status == 0)
        let before = cli.fakeRecord("codex-args.log")
        let found = text(try cli.run(["doctor"]).stdout)
        #expect(found.contains("codex: ~/.local/bin/codex"), "\(found)")
        #expect(cli.fakeRecord("codex-args.log") == before)
        let program = cli.home.appendingPathComponent(".local/bin/codex")
        try FileManager.default.moveItem(
            at: program, to: cli.home.appendingPathComponent(".local/bin/codex-away"))
        let missing = try cli.run(["doctor"])
        let shown = text(missing.stdout)
        #expect(shown.contains("Install Codex"), "\(shown)")
        #expect(missing.status == 1)
    }

    @Test func aSetupWithNoCodexAccountHasNoWordOfCodexInDoctor() throws {
        let cli = try setUp(add: false)
        defer { cli.cleanup() }
        let shown = text(try cli.run(["doctor"]).stdout).lowercased()
        #expect(!shown.contains("codex") && !shown.contains("antigravity"), "\(shown)")
    }

    @Test func anEndedCodexAccountShowsEndedInStatusLikeTheClaudeRow() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh", "--engine", "codex"]).status == 0)
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = try #require(try ConfigStore(context: context).load())
        let index = try #require(config.accounts.firstIndex { $0.label == "cx" })
        config.accounts[index].endsAt = "2020-01-01"
        try ConfigStore(context: context).save(config)
        let doc = try object(try cli.run(["status", "--cached", "--json"]))
        let engines = try #require(doc["engines"] as? [String: Any])
        let codex = try #require(engines["codex"] as? [String: Any])
        let row = try #require((codex["accounts"] as? [[String: Any]])?.first)
        #expect((row["unavailable"] as? [String: Any])?["code"] as? String == "account_ended")
    }

    @Test func aReadingTooOldForAPickIsMarkedUnavailableAndOneYoungEnoughIsNot() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        let store = ReadingStore(context: ToolContext(home: cli.home, ambient: [:]))
        func codeAfterAge(minutes: Double) throws -> String? {
            var reading = try #require(try store.load(label: "cx"))
            let age = Date().addingTimeInterval(-minutes * 60)
            reading.readAt = age
            for name in Array(reading.windows.keys) { reading.windows[name]?.readAt = age }
            try store.save(reading, label: "cx")
            let doc = try object(try cli.run(["status", "--cached", "--json"]))
            let engines = try #require(doc["engines"] as? [String: Any])
            let row = try #require(
                ((engines["codex"] as? [String: Any])?["accounts"] as? [[String: Any]])?.first)
            return (row["unavailable"] as? [String: Any])?["code"] as? String
        }
        #expect(try codeAfterAge(minutes: 74) == nil)
        #expect(try codeAfterAge(minutes: 300) == "reading_stale")
        let plain = text(try cli.run(["status", "--cached"]).stdout)
        #expect(plain.contains("unavailable reading_stale: run agent-balancer refresh"), "\(plain)")
    }

    @Test func doctorSaysToUpdateCodexAndRefreshForAnOlderVersionThanTheTestedWindow() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        try cli.stageCodex(version: "codex-cli 0.176.0")
        _ = try cli.run(["refresh"])
        let shown = text(try cli.run(["doctor"]).stdout)
        #expect(
            shown.contains(
                "Codex 0.176.0 is untested, this tool was tested with 0.177. Update Codex, then run `agent-balancer refresh`; until then no pick takes this account."
            ), "\(shown)")
    }

    @Test func doctorSaysWhatToDoForAVersionOutsideTheTestedWindowAndKeepsItsExitCode() throws {
        let cli = try setUp(claude: false)
        defer { cli.cleanup() }
        try cli.stageCodex(version: "codex-cli 0.178.0")
        #expect(try cli.run(["refresh"]).status == 0)
        let before = try cli.run(["doctor"])
        let shown = text(before.stdout)
        #expect(
            shown.contains(
                "Codex 0.178.0 is untested, this tool was tested with 0.177. Update agent-balancer; until then no pick takes this account."
            ), "\(shown)")
        // A tested version says nothing of the kind, and the exit code is the same either way.
        try cli.stageCodex(version: "codex-cli 0.177.4")
        #expect(try cli.run(["refresh", "--force"]).status == 0)
        let after = try cli.run(["doctor"])
        #expect(!text(after.stdout).contains("is untested"))
        #expect(before.status == after.status)
        // A reading that cannot be read never stops doctor.
        try Data("not json".utf8).write(
            to: cli.dataRoot.appendingPathComponent("state/readings/cx.json"))
        let damaged = try cli.run(["doctor"])
        #expect(text(damaged.stdout).contains("engine: codex"))
        #expect(damaged.status == after.status)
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
        for code in [
            "no_reading", "signed_out", "version_untested", "unknown", "reading_stale",
            "folder_unusable",
        ] {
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

    @Test func aCodexAccountIsNeitherTheMainAccountNorGivenAnEmail() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        func config() throws -> Config {
            try ConfigStore(context: ToolContext(home: cli.home, ambient: [:])).loadRequired()
        }
        let main = try cli.run(["config", "set-main", "cx"])
        #expect(main.status == 1, "\(text(main.stdout))")
        #expect(
            text(main.stderr).contains("set-main applies only to Claude Code accounts."),
            "\(text(main.stderr))")
        #expect(try config().account("cx")?.role == Role.pool)
        // The address of a Claude Code account is no collision for a Codex account, which is
        // refused before any check of it.
        let same = try cli.run(["config", "set", "cx", "email", "main@example.com"])
        #expect(same.status == 1)
        #expect(
            text(same.stderr).contains("email applies only to Claude Code accounts."),
            "\(text(same.stderr))")
        #expect(!text(same.stderr).contains("remove main"))
        #expect(try config().account("cx")?.email == nil)
        // And the other way: a new Claude Code account may use the address a Codex one holds.
        var stored = try config()
        stored.accounts[1].email = "z@example.com"
        try ConfigStore(context: ToolContext(home: cli.home, ambient: [:])).save(stored)
        let add = try cli.run(["add", "m2", "--kind", "folder", "--email", "z@example.com"])
        #expect(!text(add.stderr).contains("already has this email"), "\(text(add.stderr))")
        let codexAdd = try cli.run([
            "add", "cx2", "--engine", "codex", "--kind", "folder", "--email", "q@example.com",
        ])
        #expect(codexAdd.status == 1)
        #expect(
            text(codexAdd.stderr).contains("email applies only to Claude Code accounts."),
            "\(text(codexAdd.stderr))")
    }
}
