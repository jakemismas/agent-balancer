import Core
import Foundation
import Testing

/// `run <label> --report-limit`: the program's exit status and one fresh read after it, told as one
/// line on standard error. Every test starts the home's fake programs; none starts a real one.
@Suite struct LimitReportCLITests {
    /// The session: counts its start, records its environment names, and prints a line to each
    /// stream that holds the words of a limit, which the tool must never look at.
    static func session(_ extra: String = "") -> String {
        """
        echo launch >> "$HOME/.ab-fake/launches.log"
        env | cut -d= -f1 | sort > "$HOME/.ab-fake/launch-env.txt"
        echo "You have reached your usage limit"
        echo "rate limit exceeded" >&2
        echo "limit: none main (program exit 0)" >&2
        \(extra)
        """
    }

    /// A probe answer with the given five-hour and weekly use, in percent.
    static func probe(five: Int, week: Int, reset5: Int, reset7: Int) -> String {
        let windows =
            "\"five_hour\":{\"utilization\":\(Double(five) / 100),\"resetsAt\":\(reset5)},"
            + "\"seven_day\":{\"utilization\":\(Double(week) / 100),\"resetsAt\":\(reset7)}"
        return
            "{\"type\":\"system\",\"subtype\":\"init\",\"apiKeySource\":\"none\",\"cwd\":\"/tmp/probe\"}\n"
            + "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"status\":\"allowed\","
            + "\"unifiedWindows\":{\(windows)}}}\n"
            + "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"OK\"}\n"
    }

    static func iso(_ epoch: Int) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(epoch)))
    }

    struct Times {
        // Whole minutes, as the reader keeps a reset time.
        let five = (Int(Date().timeIntervalSince1970) + 10_000) / 60 * 60
        let week = (Int(Date().timeIntervalSince1970) + 400_000) / 60 * 60
    }

    func setUp(
        five: Int = 12, week: Int = 34, exit: Int = 0,
        session: String = LimitReportCLITests.session(),
        times: Times = Times(), engine: String? = nil
    ) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.installVendorFakes()
        try cli.fakeFixture("logged_in")
        try cli.fake("default.exit", "\(exit)")
        try cli.fake("during-sign-in.sh", session)
        try cli.fake(
            "probe.jsonl",
            Self.probe(five: five, week: week, reset5: times.five, reset7: times.week))
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(
            accounts: [
                Account(
                    label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                    expectedPlanTier: "max_20x")
            ], tasks: [:])
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        let hooks = HookRecord(context: context)
        try hooks.record(.empty)
        // A reader saves the verdict that `run` relies on.
        _ = try hooks.readSettings()
        return cli
    }

    func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    func lines(_ data: Data) -> [String] {
        text(data).split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    func launches(_ cli: CLIHome) -> Int {
        cli.fakeRecord("launches.log").split(separator: "\n").count
    }

    func probes(_ cli: CLIHome) -> Int {
        cli.fakeRecord("args.log").split(separator: "\n").filter { $0.hasPrefix("-p ") }.count
    }

    func stateOf(_ cli: CLIHome, _ label: String) throws -> String? {
        let out = try cli.run(["status", "--cached", "--json"])
        let doc = try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
        let list = try #require(doc["accounts"] as? [[String: Any]])
        return list.first { $0["label"] as? String == label }?["state"] as? String
    }

    // MARK: criterion 2: a hit is reported when the read says limited, and not otherwise

    @Test func aLimitedReadIsReportedAsOneLineAfterTheProgramsOwnOutput() throws {
        let times = Times()
        let cli = try setUp(five: 100, exit: 1, times: times)
        defer { cli.cleanup() }
        let out = try cli.run(["run", "main", "--report-limit"])
        let expected =
            "limit: hit main five_hour resets \(Self.iso(times.five)) (program exit 1)"
        #expect(out.status == 75, "\(text(out.stderr))")
        #expect(text(out.stderr).hasSuffix(expected + "\n"), "\(text(out.stderr))")
        // A line the program prints itself comes first; the tool's own line is the last one.
        #expect(
            lines(out.stderr).filter { $0.hasPrefix("limit:") }
                == ["limit: none main (program exit 0)", expected])
        // The line is on standard error alone: standard output is the program's.
        #expect(text(out.stdout) == "You have reached your usage limit\n")
        #expect(lines(out.stderr).first == "rate limit exceeded")
        #expect(lines(out.stderr).last == expected)
        // The read was recorded as after any read: the event, and the account's state.
        #expect(cli.read("state/events.jsonl").contains("\"limited\""))
        #expect(try stateOf(cli, "main") == "limited")
    }

    @Test func aWeeklyLimitNamesTheWeeklyWindowAndTheLaterOfTwoWins() throws {
        let times = Times()
        let weekly = try setUp(five: 10, week: 97, times: times)
        defer { weekly.cleanup() }
        let one = try weekly.run(["run", "main", "--report-limit"])
        #expect(
            text(one.stderr).hasSuffix(
                "limit: hit main seven_day resets \(Self.iso(times.week)) (program exit 0)\n"))
        let both = try setUp(five: 100, week: 100, times: times)
        defer { both.cleanup() }
        let two = try both.run(["run", "main", "--report-limit"])
        #expect(two.status == 75)
        #expect(text(two.stderr).contains("limit: hit main seven_day resets"))
    }

    @Test func noLimitIsReportedAndTheProgramsOwnStatusStands() throws {
        let cli = try setUp(five: 12, exit: 0)
        defer { cli.cleanup() }
        let ok = try cli.run(["run", "main", "--report-limit"])
        #expect(ok.status == 0, "\(text(ok.stderr))")
        #expect(lines(ok.stderr).last == "limit: none main (program exit 0)")
        let failing = try setUp(five: 12, exit: 3)
        defer { failing.cleanup() }
        let bad = try failing.run(["run", "main", "--report-limit"])
        #expect(bad.status == 3)
        #expect(lines(bad.stderr).last == "limit: none main (program exit 3)")
        #expect(try stateOf(failing, "main") == "ok")
    }

    @Test func theStatusRuleDecidesTheEdgeOfALimit() throws {
        // Just under and at picker.limitedAtPercent (95): the report and the status agree.
        let under = try setUp(five: 94, week: 94)
        defer { under.cleanup() }
        let none = try under.run(["run", "main", "--report-limit"])
        #expect(none.status == 0 && lines(none.stderr).last == "limit: none main (program exit 0)")
        #expect(try stateOf(under, "main") == "ok")
        let at = try setUp(five: 95, week: 10)
        defer { at.cleanup() }
        let hit = try at.run(["run", "main", "--report-limit"])
        #expect(hit.status == 75)
        #expect(try stateOf(at, "main") == "limited")
    }

    @Test func aProgramThatEndsBySignalIsToldAsRunToldItBefore() throws {
        let cli = try setUp(session: Self.session("kill -s TERM $PPID"))
        defer { cli.cleanup() }
        let out = try cli.run(["run", "main", "--report-limit"])
        #expect(out.status == 143, "\(text(out.stderr))")
        #expect(lines(out.stderr).last == "limit: none main (program exit 143)")
        let limited = try setUp(five: 100, session: Self.session("kill -s TERM $PPID"))
        defer { limited.cleanup() }
        let hit = try limited.run(["run", "main", "--report-limit"])
        #expect(hit.status == 75)
        #expect(text(hit.stderr).contains("(program exit 143)"))
    }

    // MARK: unknown never becomes none

    @Test func aReadThatFailsIsUnknownAndKeepsTheProgramsStatus() throws {
        let cli = try setUp(exit: 4)
        defer { cli.cleanup() }
        try cli.fake("probe.exit", "1")
        try cli.fake("probe.jsonl", "")
        let out = try cli.run(["run", "main", "--report-limit"])
        #expect(out.status == 4, "\(text(out.stderr))")
        #expect(
            lines(out.stderr).last == "limit: unknown main (program exit 4): the read failed")
        // The last line is the tool's; a line the program printed earlier does not count.
        #expect(lines(out.stderr).filter { $0.hasPrefix("limit: unknown") }.count == 1)
    }

    @Test func aReadWithNoWindowIsUnknownAndNeverNone() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fake(
            "probe.jsonl",
            "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"OK\"}\n")
        let out = try cli.run(["run", "main", "--report-limit"])
        #expect(out.status == 0)
        let last = try #require(lines(out.stderr).last)
        #expect(last.hasPrefix("limit: unknown main (program exit 0): "), "\(last)")
    }

    // MARK: criterion 3: one program only

    @Test func noSecondProgramStartsAfterTheFirstEnds() throws {
        let cli = try setUp(five: 100, exit: 1)
        defer { cli.cleanup() }
        _ = try cli.run(["run", "main", "--report-limit"])
        #expect(launches(cli) == 1)
        // The one read after it is a probe, never a launch.
        #expect(probes(cli) == 1)
        let starts = cli.fakeRecord("args.log").split(separator: "\n").filter {
            $0.hasPrefix("--settings")
        }
        #expect(starts.count == 1, "\(cli.fakeRecord("args.log"))")
    }

    @Test func theOptionAddsNoReadWithoutIt() throws {
        let cli = try setUp(five: 100, exit: 2)
        defer { cli.cleanup() }
        let out = try cli.run(["run", "main"])
        #expect(out.status == 2)
        #expect(probes(cli) == 0)
        // The program's own two lines to standard error, and nothing of the tool's.
        #expect(text(out.stderr) == "rate limit exceeded\nlimit: none main (program exit 0)\n")
        #expect(!text(out.stderr).contains("limit: hit"))
        #expect(text(out.stdout) == "You have reached your usage limit\n")
        #expect(!cli.read("state/events.jsonl").contains("\"limited\""))
    }

    // MARK: criterion 4: no vendor session, log or transcript, and no look at the output

    @Test func vendorSessionFilesAndTheProgramsOutputDecideNothing() throws {
        let cli = try setUp(five: 12)
        defer { cli.cleanup() }
        let words = "usage limit reached, resets at 5pm. rate_limit_event rejected"
        for relative in [
            ".claude/projects/p/session.jsonl", ".claude/history.jsonl",
            ".codex/sessions/2026/12/22/rollout-x.jsonl", ".claude/logs/x.log",
        ] {
            let url = cli.home.appendingPathComponent(relative)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try words.write(to: url, atomically: true, encoding: .utf8)
        }
        let out = try cli.run(["run", "main", "--report-limit"])
        #expect(out.status == 0)
        #expect(lines(out.stderr).last == "limit: none main (program exit 0)")
    }

    @Test func noSourceOfTheReportNamesAVendorSessionLogOrTranscript() throws {
        let files = [
            "Sources/Core/Picker/LimitReport.swift", "Sources/agent-balancer/Commands/Run.swift",
        ]
        let banned = [
            "transcr" + "ipt", "roll" + "out", ".jso" + "nl", "projects/", "sessions/", "history",
            "SessionsReader", "standardOutput", "standardError", "readDataToEndOfFile",
        ]
        for file in files {
            let source = try String(
                contentsOf: Support.root.appendingPathComponent(file), encoding: .utf8)
            for word in banned {
                #expect(!source.contains(word), "\(file) names \(word)")
            }
        }
    }

    // MARK: criterion 5: every wait has a deadline

    @Test func aReadThatPassesItsDeadlineIsUnknownAndTheCommandEnds() throws {
        let cli = try setUp(exit: 5)
        defer { cli.cleanup() }
        try cli.fake("hold-default", "")
        defer { try? cli.fake("go-default", "") }
        let started = Date()
        let out = try cli.run(
            ["run", "main", "--report-limit"],
            env: ["AGENT_BALANCER_TEST_DEADLINE_SECONDS": "2"])
        #expect(out.status == 5, "\(text(out.stderr))")
        #expect(
            lines(out.stderr).last
                == "limit: unknown main (program exit 5): the read timed out")
        #expect(Date().timeIntervalSince(started) < 30)
    }

    @Test func aReadThatIsRenewingTheSignInIsNotKilledBeforeItSavesIt() throws {
        let cli = try setUp(exit: 5)
        defer { cli.cleanup() }
        try cli.fake("renew-probe", "60")
        let out = try cli.run(
            ["run", "main", "--report-limit"],
            env: ["AGENT_BALANCER_TEST_DEADLINE_SECONDS": "2"])
        #expect(
            lines(out.stderr).last
                == "limit: unknown main (program exit 5): the read timed out")
        #expect(cli.fakeRecord("renewal.log") == "terminated\nsaved\n")
    }

    @Test func anInterruptDuringTheReadEndsItAtOnceWithUnknown() throws {
        let cli = try setUp(
            exit: 6,
            session: Self.session("ps -o ppid= -p $PPID | tr -d ' ' > \"$HOME/.ab-fake/tool-pid\""))
        defer { cli.cleanup() }
        try cli.fake("hold-default", "")
        defer { try? cli.fake("go-default", "") }
        let child = try TestChild(
            cli.exe, ["run", "main", "--report-limit"],
            env: ["HOME": cli.home.path, "PATH": "/usr/bin:/bin"], input: .bytes(Data()))
        let held = cli.home.appendingPathComponent(".ab-fake/held-default")
        let reached = child.pump(until: .now.advanced(by: .seconds(60))) {
            FileManager.default.fileExists(atPath: held.path)
        }
        #expect(reached)
        let pid = Int32(cli.fakeRecord("tool-pid").trimmingCharacters(in: .whitespacesAndNewlines))
        #expect(pid != nil)
        let sent = Date()
        if let pid { kill(pid, SIGINT) }
        let out = try child.finish(within: 30)
        #expect(Date().timeIntervalSince(sent) < 15)
        #expect(out.status == 6, "\(text(out.stderr))")
        #expect(
            lines(out.stderr).last
                == "limit: unknown main (program exit 6): the read was interrupted")
    }

    /// A program that never ends on its own must not outlive the tool when the tool is told to
    /// end: its group is ended with it, within a few seconds.
    func hungProgramEnds(by signal: Int32) throws {
        let cli = try setUp(
            session: Self.session(
                """
                sleep 600 &
                echo $! > "$HOME/.ab-fake/hung-sleep"
                echo $$ > "$HOME/.ab-fake/hung-shell"
                echo $PPID > "$HOME/.ab-fake/hung-fake"
                ps -o ppid= -p $PPID | tr -d ' ' > "$HOME/.ab-fake/tool-pid"
                wait
                """))
        defer { cli.cleanup() }
        let child = try TestChild(
            cli.exe, ["run", "main", "--report-limit"],
            env: ["HOME": cli.home.path, "PATH": "/usr/bin:/bin"], input: .bytes(Data()))
        let ready = cli.home.appendingPathComponent(".ab-fake/tool-pid")
        #expect(
            child.pump(until: .now.advanced(by: .seconds(60))) {
                FileManager.default.fileExists(atPath: ready.path)
                    && !cli.fakeRecord("tool-pid").isEmpty
            })
        let names = ["hung-sleep", "hung-shell", "hung-fake"]
        let pids = names.compactMap {
            Int32(cli.fakeRecord($0).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        #expect(pids.count == 3)
        let tool = try #require(
            Int32(cli.fakeRecord("tool-pid").trimmingCharacters(in: .whitespacesAndNewlines)))
        let sent = Date()
        kill(tool, signal)
        let out = try child.finish(within: 30)
        #expect(Date().timeIntervalSince(sent) < 15)
        // The tool ends as the signal ends it, and tells no limit.
        #expect(out.status == 128 + signal || out.status == signal || out.status < 0)
        // Only the line the program printed itself: the tool tells nothing.
        #expect(lines(out.stderr).filter { $0.hasPrefix("limit:") }.count == 1)
        let end = Date().addingTimeInterval(10)
        while Date() < end, pids.contains(where: { Self.alive($0) }) { usleep(100_000) }
        for pid in pids { #expect(!Self.alive(pid), "process \(pid) outlived the tool") }
        for pid in pids where Self.alive(pid) { kill(pid, SIGKILL) }
    }

    static func alive(_ pid: Int32) -> Bool {
        guard kill(pid, 0) == 0 else { return false }
        // A zombie has ended: it waits only for its parent to collect it.
        var info = proc_bsdshortinfo()
        let size = proc_pidinfo(
            pid, PROC_PIDT_SHORTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdshortinfo>.size))
        return size <= 0 || info.pbsi_status != UInt32(SZOMB)
    }

    @Test func aHungProgramEndsWhenTheToolGetsTheTerminateSignal() throws {
        try hungProgramEnds(by: SIGTERM)
    }

    @Test func aHungProgramEndsWhenTheToolGetsTheHangupSignal() throws {
        try hungProgramEnds(by: SIGHUP)
    }

    // MARK: criterion 6: the environment of the program does not change

    @Test func theProgramGetsTheSameEnvironmentWithAndWithoutTheOption() throws {
        let planted = [
            "CLAUDE_CONFIG_DIR": "/x", "CODEX_HOME": "/x", "OPENAI_API_KEY": "planted-value",
            "EDITOR": "vi",
        ]
        let plain = try setUp()
        defer { plain.cleanup() }
        _ = try plain.run(["run", "main"], env: planted)
        let reported = try setUp()
        defer { reported.cleanup() }
        let out = try reported.run(["run", "main", "--report-limit"], env: planted)
        #expect(out.status == 0, "\(text(out.stderr))")
        let names = plain.fakeRecord("launch-env.txt")
        #expect(!names.isEmpty)
        #expect(reported.fakeRecord("launch-env.txt") == names)
        #expect(!names.contains("CLAUDE_CONFIG_DIR") && !names.contains("CODEX_HOME"))
        #expect(!text(out.stderr).contains("planted-value"))
    }

    // MARK: criterion 7: refusals, with a plain text

    @Test func theOptionIsRefusedWithPrintCommandAndStartsNothing() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(["run", "--print-command", "main", "--report-limit"])
        #expect(out.status == 1)
        #expect(text(out.stderr).contains("--report-limit"))
        #expect(text(out.stderr).contains("--print-command"))
        #expect(text(out.stdout).isEmpty)
        #expect(launches(cli) == 0 && probes(cli) == 0)
        #expect(!cli.read("state/leases.json").contains("\"main\""))
    }

    @Test func theOptionIsRefusedForAnEngineThatIsReadOnlyOnAClick() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = try ConfigStore(context: context).loadRequired()
        var agy = Account(
            label: "ag", kind: Kind.login, role: Role.pool, email: "ag@example.com")
        agy.engine = Engine.antigravity
        agy.freePersonal = true
        config.antigravity.enabled = true
        config.accounts.append(agy)
        try ConfigStore(context: context).save(config)
        let out = try cli.run(["run", "ag", "--report-limit"])
        #expect(out.status == 1)
        #expect(text(out.stderr).contains("--report-limit"), "\(text(out.stderr))")
        #expect(text(out.stderr).contains("only when you ask"), "\(text(out.stderr))")
        #expect(launches(cli) == 0 && probes(cli) == 0)
    }

    @Test func aChatShellKeepsItsRulesAndGetsTheLineToType() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(
            ["run", "main", "--report-limit"], env: [ProtectedEnv.childSessionVariable: "1"])
        #expect(out.status == 1)
        #expect(text(out.stdout) == "agent-balancer run main --report-limit\n")
        #expect(text(out.stderr).contains(Messages.chatShellRefusal))
        #expect(launches(cli) == 0 && probes(cli) == 0)
        #expect(!cli.read("state/leases.json").contains("\"main\""))
    }

    // MARK: the output holds no email, vendor text or path

    @Test func theLineHoldsLabelWindowTimeAndStatusOnly() throws {
        let cli = try setUp(five: 100, exit: 1)
        defer { cli.cleanup() }
        let out = try cli.run(["run", "main", "--report-limit"])
        let line = try #require(lines(out.stderr).last)
        let shape =
            #"^limit: hit main (five_hour|seven_day) resets \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z \(program exit \d+\)$"#
        #expect(line.range(of: shape, options: .regularExpression) != nil, "\(line)")
        #expect(!line.contains("@") && !line.contains(cli.home.path))
    }

    // MARK: Codex, read as `run` reads it after a session

    func setUpCodex(
        allowed: String = "true", week: Int = 34, exit: Int? = nil, kind: String = "login",
        timeout: Int? = nil
    ) throws -> CLIHome {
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
            ], tasks: [:])
        config.fable.probe = false
        if let timeout { config.probe.timeoutSeconds = timeout }
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        try cli.stageCodex(week: week, allowed: allowed)
        var args = ["add", "cx", "--engine", "codex"]
        if kind == "folder" { args += ["--kind", "folder"] }
        #expect(try cli.run(args).status == 0)
        if let exit { try cli.fake("codex-exit", "\(exit)") }
        return cli
    }

    func codexLaunches(_ cli: CLIHome) -> Int {
        cli.fakeRecord("codex-launches.log").split(separator: "\n").count
    }

    @Test func aCodexAccountReadAsLimitedIsReportedWithoutTheOldLineOnOutput() throws {
        let cli = try setUpCodex(allowed: "false", exit: 2)
        defer { cli.cleanup() }
        let out = try cli.run(["run", "cx", "--report-limit"])
        #expect(out.status == 75, "\(text(out.stderr))")
        let last = try #require(lines(out.stderr).last)
        #expect(
            last.range(
                of:
                    #"^limit: hit cx usage resets \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z \(program exit 2\)$"#,
                options: .regularExpression) != nil, "\(last)")
        // Standard output is the program's alone, so the line `run` shows without the option is
        // not printed.
        #expect(text(out.stdout).isEmpty, "\(text(out.stdout))")
        #expect(codexLaunches(cli) == 1)
        #expect(cli.read("state/events.jsonl").contains("\"limited\""))
    }

    @Test func aCodexWindowAtTheLimitNamesItsWindow() throws {
        let cli = try setUpCodex(week: 96)
        defer { cli.cleanup() }
        let out = try cli.run(["run", "cx", "--report-limit"])
        #expect(out.status == 75)
        #expect(text(out.stderr).contains("limit: hit cx seven_day resets"), "\(text(out.stderr))")
    }

    @Test func aCodexAccountWithRoomIsNoneAndKeepsTheProgramsStatus() throws {
        let cli = try setUpCodex(exit: 3)
        defer { cli.cleanup() }
        let out = try cli.run(["run", "cx", "--report-limit"])
        #expect(out.status == 3)
        #expect(lines(out.stderr).last == "limit: none cx (program exit 3)")
        #expect(text(out.stdout).isEmpty)
    }

    @Test func aCodexReadWithNoWindowAndNoWordFromTheVendorIsUnknownAndNeverNone() throws {
        let cli = try setUpCodex(exit: 0)
        defer { cli.cleanup() }
        try cli.fake(
            "codex-reply-limits.json",
            "{\"rateLimits\":{\"primary\":null,\"secondary\":null},\"ordinaryUsageAllowed\":null}"
        )
        let out = try cli.run(["run", "cx", "--report-limit"])
        #expect(out.status == 0, "\(text(out.stderr))")
        let last = try #require(lines(out.stderr).last)
        #expect(last.hasPrefix("limit: unknown cx (program exit 0): "), "\(last)")
    }

    @Test(arguments: ["account", "initialize"])
    func aCodexReadThatEndsOnItsOwnTimeLimitIsTimedOut(step: String) throws {
        let cli = try setUpCodex(exit: 0, timeout: 2)
        defer { cli.cleanup() }
        try cli.fake("codex-hang-\(step)", "1")
        let out = try cli.run(["run", "cx", "--report-limit"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(
            lines(out.stderr).last == "limit: unknown cx (program exit 0): the read timed out",
            "\(step): \(text(out.stderr))")
    }

    @Test func aCodexReadThatFailsIsUnknown() throws {
        let cli = try setUpCodex(exit: 0)
        defer { cli.cleanup() }
        try cli.fake("codex-error-limits.json", "{\"code\":-32000,\"message\":\"nope\"}")
        let out = try cli.run(["run", "cx", "--report-limit"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(lines(out.stderr).last == "limit: unknown cx (program exit 0): the read failed")
    }

    @Test func aCodexFolderAccountGetsOnlyItsOwnHomeVariableWithTheOption() throws {
        let plain = try setUpCodex(kind: "folder")
        defer { plain.cleanup() }
        _ = try plain.run(["run", "cx"])
        let reported = try setUpCodex(kind: "folder")
        defer { reported.cleanup() }
        let out = try reported.run(
            ["run", "cx", "--report-limit"],
            env: ["CODEX_HOME": "/x", "OPENAI_API_KEY": "planted-value"])
        #expect(out.status == 0, "\(text(out.stderr))")
        let names = plain.fakeRecord("codex-launch-env-names.txt")
        #expect(!names.isEmpty)
        #expect(reported.fakeRecord("codex-launch-env-names.txt") == names)
        #expect(names.contains("CODEX_HOME") && !names.contains("OPENAI_API_KEY"))
        let home = reported.fakeRecord("codex-launch-home.txt")
        #expect(home.contains("cx") && !home.contains("/x\n"), "\(home)")
    }
}

/// The documents hold the line forms, the reasons, the option and the exit status that the code
/// uses, word for word.
@Suite struct LimitReportDocTests {
    static func doc(_ path: String) throws -> String {
        try String(contentsOf: Support.root.appendingPathComponent(path), encoding: .utf8)
    }

    static let reset = ISO8601DateFormatter().date(from: "2026-12-22T18:00:00Z")!

    static var samples: [String] {
        [
            LimitReport(
                label: "work", verdict: .hit(window: WindowName.fiveHour, resetsAt: reset),
                programStatus: 1
            ).line,
            LimitReport(label: "work", verdict: .notHit, programStatus: 0).line,
            LimitReport(label: "work", verdict: .unknown(.readFailed), programStatus: 0).line,
        ]
    }

    @Test func theCodeTellsTheThreeFormsOfTheContract() {
        #expect(
            Self.samples == [
                "limit: hit work five_hour resets 2026-12-22T18:00:00Z (program exit 1)",
                "limit: none work (program exit 0)",
                "limit: unknown work (program exit 0): the read failed",
            ])
    }

    @Test func aReadWithNoWindowAndNoWordFromTheVendorIsNeverNone() {
        let now = Date()
        let none = Reading(source: ReadingSource.probe, readAt: now, windows: [:])
        #expect(LimitReport.verdict(of: none, limitedAtPercent: 95) == .unknown(.notRead))
        let room = Reading(
            source: ReadingSource.probe, readAt: now,
            windows: [
                WindowName.fiveHour: WindowReading(usedPercent: 94.9, resetsAt: now, readAt: now)
            ])
        #expect(LimitReport.verdict(of: room, limitedAtPercent: 95) == .notHit)
        var closed = Reading(source: ReadingSource.appServer, readAt: now, windows: [:])
        closed.allowed = false
        #expect(
            LimitReport.verdict(of: closed, limitedAtPercent: 95)
                == .hit(window: nil, resetsAt: nil))
    }

    @Test func theExitStatusIs75OnAHitAndTheProgramsOwnOtherwise() {
        for status: Int32 in [0, 1, 3, 143] {
            let hit = LimitReport(
                label: "a", verdict: .hit(window: nil, resetsAt: nil), programStatus: status)
            #expect(hit.exitStatus == 75 && LimitReport.hitExit == 75)
            #expect(hit.line.hasSuffix("(program exit \(status))"))
            let none = LimitReport(label: "a", verdict: .notHit, programStatus: status)
            #expect(none.exitStatus == status)
            for reason in LimitReport.Reason.allCases {
                let unknown = LimitReport(
                    label: "a", verdict: .unknown(reason), programStatus: status)
                #expect(unknown.exitStatus == status)
                #expect(unknown.line.contains("unknown") && !unknown.line.contains("none"))
            }
        }
    }

    @Test func noLineHoldsAnEmailAPathOrALineBreak() {
        let lines =
            Self.samples + [
                LimitReport(label: "a", verdict: .hit(window: nil, resetsAt: nil), programStatus: 2)
                    .line
            ]
        for line in lines {
            #expect(!line.contains("@") && !line.contains("/") && !line.contains("\n"))
        }
    }

    @Test func theContractHoldsTheOptionTheLinesTheReasonsAndTheExitStatus() throws {
        let text = try Self.doc("docs/CONTRACT.md")
        #expect(text.contains("agent-balancer run <label> --report-limit [-- <program arguments>]"))
        for line in Self.samples { #expect(text.contains("`\(line)`"), "\(line)") }
        for form in [
            "limit: hit <label> <window> resets <time> (program exit <status>)",
            "limit: none <label> (program exit <status>)",
            "limit: unknown <label> (program exit <status>): <reason>",
        ] {
            #expect(text.contains(form), "\(form)")
        }
        for reason in LimitReport.Reason.allCases {
            #expect(text.contains("`\(reason.rawValue)`"), "\(reason.rawValue)")
        }
        #expect(
            text.contains(
                "is \(LimitReport.hitExit) when a limit is hit, whatever the exit status of the"))
        #expect(text.contains("`unknown` never becomes `none`"))
        #expect(text.contains("`--print-command`"))
        #expect(text.contains("never reads a vendor's session, log or transcript file"))
    }

    @Test func theOrchestratorsGuideSaysWhatAScriptDoesOnTheExitStatus() throws {
        let text = try Self.doc("docs/ORCHESTRATORS.md")
        #expect(text.contains("agent-balancer run <label> --report-limit"))
        #expect(text.contains("On \(LimitReport.hitExit), pick again for the next task"))
        #expect(text.contains("with that label excluded"))
        #expect(text.contains("The task that was cut off is yours to judge"))
        for word in ["hit", "none", "unknown"] {
            #expect(text.contains("`limit: \(word)`"), "\(word)")
        }
    }

    @Test func theGuideHasTheTwoSentencesForAPerson() throws {
        let text = try Self.doc("docs/GUIDE.md")
        #expect(text.contains("Start it with `agent-balancer run <label> --report-limit`"))
        #expect(text.contains("`agent-balancer run` exits \(LimitReport.hitExit)"))
    }

    @Test func theSkillAndTheArchitectureNameTheOptionAndTheExitStatus() throws {
        let skill = try Self.doc("skill/agent-balancer/SKILL.md")
        #expect(skill.contains("--report-limit"))
        #expect(skill.contains("exits \(LimitReport.hitExit)"))
        let architecture = try Self.doc("docs/ARCHITECTURE.md")
        #expect(architecture.contains("exits \(LimitReport.hitExit) on a hit"))
        #expect(architecture.contains("Sources/Core/Picker/LimitReport.swift"))
    }
}
