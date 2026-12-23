import Core
import Foundation
import Testing

/// `run` under a real terminal: `/usr/bin/script` makes a pseudo-terminal the controlling terminal
/// of a shell, which runs the built tool as its foreground job. The session is the home's fake
/// `claude`, whose interactive launch runs the staged `during-sign-in.sh`; nothing shows on a
/// screen and no vendor program starts.
@Suite struct RunTerminalCLITests {
    /// The longest a terminal test waits for one step. A session the terminal stops never gets
    /// there, so a start that keeps the terminal ends the test at this bound.
    static let bound: TimeInterval = 60

    /// The shell under the terminal: the tool as its foreground job, the tool's status, then a mode
    /// change from the tool's group, which fails or stops while the terminal is not that group's.
    static let wrapper = """
        "$1" run main
        echo "EXIT=$?"
        stty -echo && stty echo && echo AFTER-OK
        """

    /// The same tool started as a background job, with the terminal as its input.
    static let background = """
        set -m
        "$1" run main &
        wait $!
        echo "EXIT=$?"
        """

    /// The session's part: it records its group, turns on raw mode as an interactive program does
    /// at start, reads one key, puts the mode back and ends.
    static let rawKey = """
        ps -o pgid= -p $$ | tr -d ' ' > "$HOME/.ab-fake/session-group"
        stty raw -echo
        printf 'RAW-ON\\r\\n'
        key=$(dd bs=1 count=1 2>/dev/null)
        stty -raw echo
        printf 'KEY-%s\\n' "$key"
        """

    /// A session that counts each interrupt it gets and ends on the first, within 60 seconds.
    static let countsInterrupts = """
        ps -o pgid= -p $$ | tr -d ' ' > "$HOME/.ab-fake/session-group"
        trap 'echo INT >> "$HOME/.ab-fake/ints.log"; exit 0' INT
        printf 'READY\\n'
        i=0
        while [ $i -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
        """

    /// A session that sends the signal named in `ends-tool` to the tool, its parent's parent, and
    /// keeps the terminal two seconds more.
    static let signalsTheTool = """
        ps -o pgid= -p $$ | tr -d ' ' > "$HOME/.ab-fake/session-group"
        tool=$(ps -o ppid= -p $PPID | tr -d ' ')
        kill -s "$(cat "$HOME/.ab-fake/ends-tool")" "$tool"
        sleep 2
        """

    /// A session that waits, at most 60 seconds, for the test to say go, and ends.
    static let waitsForGo = """
        ps -o pgid= -p $$ | tr -d ' ' > "$HOME/.ab-fake/session-group"
        printf 'READY\\n'
        i=0
        while [ ! -f "$HOME/.ab-fake/go" ] && [ $i -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
        printf 'CONTINUED\\n'
        """

    /// A session that records its group and the terminal's foreground group, and ends.
    static let groups = """
        ps -o pgid=,tpgid= -p $$ > "$HOME/.ab-fake/groups"
        """

    struct Seen {
        var printed: String
        var ended: Bool
    }

    func setUp(session: String, exit: Int = 0) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.fakeFixture("logged_in")
        try cli.fake("default.exit", "\(exit)")
        try cli.fake("during-sign-in.sh", session)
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

    /// Runs `shell` under a pseudo-terminal. Once the terminal shows `waitFor`, `typing` is typed
    /// on it. Returns what the terminal showed, and whether it all ended within the bound.
    func underTerminal(_ cli: CLIHome, shell: String = wrapper, waitFor: String?, typing: String)
        throws -> Seen
    {
        let keys = Pipe()
        defer {
            try? keys.fileHandleForWriting.close()
            try? keys.fileHandleForReading.close()
        }
        let child = try TestChild(
            URL(fileURLWithPath: "/usr/bin/script"),
            ["-q", "/dev/null", "/bin/sh", "-c", shell, "sh", cli.exe.path],
            env: ["HOME": cli.home.path, "PATH": "/usr/bin:/bin"],
            input: .handle(keys.fileHandleForReading))
        if let waitFor {
            let wanted = Data(waitFor.utf8)
            child.pump(until: .now.advanced(by: .seconds(Self.bound))) {
                child.stdout.range(of: wanted) != nil || !child.stdoutOpen
            }
            if child.stdout.range(of: wanted) == nil {
                let printed = text(child.stdout)
                child.stop()
                stopSession(cli)
                return Seen(printed: printed, ended: false)
            }
        }
        _ = Support.feed(Data(typing.utf8), to: keys.fileHandleForWriting.fileDescriptor)
        do {
            let out = try child.finish(within: 2 * Self.bound)
            return Seen(printed: text(out.stdout), ended: true)
        } catch let timedOut as TestChild.TimedOut {
            stopSession(cli)
            return Seen(printed: text(timedOut.stdout), ended: false)
        }
    }

    /// Ends the session's group, which this test started, when the terminal stopped it.
    func stopSession(_ cli: CLIHome) {
        let recorded = cli.fakeRecord("session-group").trimmingCharacters(
            in: .whitespacesAndNewlines)
        if let group = pid_t(recorded), group > 1 { kill(-group, SIGKILL) }
    }

    @Test func aSessionThatTurnsOnRawModeGetsTheTerminalReadsAKeyAndEnds() throws {
        let cli = try setUp(session: Self.rawKey)
        defer { cli.cleanup() }
        let seen = try underTerminal(cli, waitFor: "RAW-ON", typing: "x")
        #expect(seen.ended, "\(seen.printed)")
        #expect(seen.printed.contains("KEY-x"), "\(seen.printed)")
        #expect(seen.printed.contains("EXIT=0"), "\(seen.printed)")
    }

    @Test func theTerminalComesBackToTheToolsGroupWhenTheSessionEnds() throws {
        let cli = try setUp(session: Self.rawKey)
        defer { cli.cleanup() }
        let seen = try underTerminal(cli, waitFor: "RAW-ON", typing: "y")
        #expect(seen.ended, "\(seen.printed)")
        // The shell's own mode change after the run works: the terminal is its group's again.
        #expect(seen.printed.contains("KEY-y"), "\(seen.printed)")
        #expect(seen.printed.contains("AFTER-OK"), "\(seen.printed)")
    }

    @Test func ctrlCReachesTheSessionOnceAndTheToolKeepsItsStatus() throws {
        let cli = try setUp(session: Self.countsInterrupts, exit: 5)
        defer { cli.cleanup() }
        let seen = try underTerminal(cli, waitFor: "READY", typing: "\u{3}")
        #expect(seen.ended, "\(seen.printed)")
        #expect(cli.fakeRecord("ints.log") == "INT\n")
        // The tool got no interrupt of its own: it returned the session's status.
        #expect(seen.printed.contains("EXIT=5"), "\(seen.printed)")
        #expect(seen.printed.contains("AFTER-OK"), "\(seen.printed)")
    }

    /// A session that counts each interrupt it gets, goes on after the first, and ends on the
    /// second, within 60 seconds. The trap counts, since an interrupt ends each program that the
    /// loop runs, and a count read from one would then be empty.
    static let endsOnTheSecondInterrupt = """
        ps -o pgid= -p $$ | tr -d ' ' > "$HOME/.ab-fake/session-group"
        : > "$HOME/.ab-fake/ints.log"
        ints=0
        trap 'ints=$((ints + 1)); echo INT >> "$HOME/.ab-fake/ints.log"' INT
        printf 'READY\\n'
        i=0
        while [ $i -lt 600 ] && [ $ints -lt 2 ]; do sleep 0.1; i=$((i + 1)); done
        """

    /// Two interrupts one after the other while the program runs, then the program ends: with the
    /// option the one line of the report is on the terminal, without it none; the status is the
    /// program's either way, and the terminal is the shell's again.
    @Test(arguments: [" --report-limit", ""])
    func twoInterruptsReachTheProgramAndTheTerminalComesBack(option: String) throws {
        let cli = try LimitReportCLITests().setUp(
            exit: 5, session: Self.endsOnTheSecondInterrupt)
        defer { cli.cleanup() }
        let keys = Pipe()
        defer {
            try? keys.fileHandleForWriting.close()
            try? keys.fileHandleForReading.close()
        }
        let shell = """
            "$1" run main\(option)
            echo "EXIT=$?"
            stty -echo && stty echo && echo AFTER-OK
            """
        guard let (child, _) = try startedSession(cli, shell: shell, keys: keys) else { return }
        let fd = keys.fileHandleForWriting.fileDescriptor
        for count in 1...2 {
            _ = Support.feed(Data("\u{3}".utf8), to: fd)
            let seen = child.pump(until: .now.advanced(by: .seconds(Self.bound))) {
                cli.fakeRecord("ints.log").split(separator: "\n").count >= count
            }
            #expect(seen, "interrupt \(count) never reached the program")
        }
        do {
            let out = try child.finish(within: 2 * Self.bound)
            let shown = text(out.stdout)
            #expect(cli.fakeRecord("ints.log") == "INT\nINT\n", "\(shown)")
            #expect(shown.contains("EXIT=5"), "\(option): \(shown)")
            #expect(shown.contains("AFTER-OK"), "\(option): \(shown)")
            let reports = shown.components(separatedBy: "limit:").count - 1
            #expect(reports == (option.isEmpty ? 0 : 1), "\(option): \(shown)")
            if !option.isEmpty { #expect(shown.contains("limit: none main (program exit 5)")) }
            #expect((LimitReportCLITests().probes(cli) > 0) == !option.isEmpty)
        } catch let timedOut as TestChild.TimedOut {
            stopSession(cli)
            Issue.record("\(timedOut)")
        }
    }

    /// With input from a pipe or a file the session gets no terminal, but Ctrl-C still reaches it
    /// once and the tool keeps its status. The shell above ignores the interrupt, so it outlives it.
    @Test(arguments: ["printf x | \"$1\" run main", "\"$1\" run main < /dev/null"])
    func ctrlCReachesASessionWithPipedInput(line: String) throws {
        let cli = try setUp(session: Self.countsInterrupts, exit: 5)
        defer { cli.cleanup() }
        let seen = try underTerminal(
            cli, shell: "trap : INT\n\(line)\necho \"EXIT=$?\"\necho DONE", waitFor: "READY",
            typing: "\u{3}")
        #expect(seen.ended, "\(line): \(seen.printed)")
        #expect(cli.fakeRecord("ints.log") == "INT\n", "\(line)")
        #expect(seen.printed.contains("EXIT=5"), "\(line): \(seen.printed)")
        let group =
            pid_t(cli.fakeRecord("session-group").trimmingCharacters(in: .whitespacesAndNewlines))
            ?? 0
        #expect(group > 1 && kill(-group, 0) == -1 && errno == ESRCH, "\(line): the group lives")
    }

    @Test(arguments: [("TERM", 143), ("INT", 130), ("HUP", 129)])
    func theToolsOwnSignalTakesTheTerminalBackThenEndsTheTool(name: String, status: Int) throws {
        let cli = try setUp(session: Self.signalsTheTool)
        defer { cli.cleanup() }
        try cli.fake("ends-tool", name)
        let seen = try underTerminal(cli, waitFor: nil, typing: "")
        #expect(seen.ended, "\(name): \(seen.printed)")
        // The signal ended the tool as before, and the shell has the terminal back at once.
        #expect(seen.printed.contains("EXIT=\(status)"), "\(name): \(seen.printed)")
        #expect(seen.printed.contains("AFTER-OK"), "\(name): \(seen.printed)")
    }

    /// The script of an interactive shell, which controls jobs: it stops at the tool's stop and
    /// takes the tool back with `fg`. A non-interactive shell does not return from a stopped job.
    static let jobControl = """
        "$1" run main
        echo "STOPPED=$?"
        : > "$HOME/.ab-fake/go"
        fg
        echo "EXIT=$?"
        """

    /// Starts `shell` under a terminal and waits until the session shows READY. Nil, after the
    /// test recorded why, when it never did.
    func startedSession(
        _ cli: CLIHome, shell: String, interactive: Bool = false, keys: Pipe
    ) throws -> (child: TestChild, group: pid_t)? {
        let program = interactive ? ["/bin/bash", "-i"] : ["/bin/sh"]
        let child = try TestChild(
            URL(fileURLWithPath: "/usr/bin/script"),
            ["-q", "/dev/null"] + program + ["-c", shell, "sh", cli.exe.path],
            env: ["HOME": cli.home.path, "PATH": "/usr/bin:/bin"],
            input: .handle(keys.fileHandleForReading))
        let ready = Data("READY".utf8)
        child.pump(until: .now.advanced(by: .seconds(Self.bound))) {
            child.stdout.range(of: ready) != nil || !child.stdoutOpen
        }
        let group =
            pid_t(
                cli.fakeRecord("session-group").trimmingCharacters(in: .whitespacesAndNewlines))
            ?? 0
        guard child.stdout.range(of: ready) != nil, group > 1 else {
            child.stop()
            stopSession(cli)
            Issue.record("The session never showed READY: \(text(child.stdout))")
            return nil
        }
        return (child, group)
    }

    /// With a shell that controls jobs, Ctrl-Z gives the prompt back with the tool stopped, and `fg`
    /// goes on with the session and ends with its status.
    @Test func ctrlZGivesThePromptBackAndFgGoesOn() throws {
        let cli = try setUp(session: Self.waitsForGo, exit: 3)
        defer { cli.cleanup() }
        let keys = Pipe()
        defer {
            try? keys.fileHandleForWriting.close()
            try? keys.fileHandleForReading.close()
        }
        guard
            let (child, _) = try startedSession(
                cli, shell: Self.jobControl, interactive: true, keys: keys)
        else {
            return
        }
        _ = Support.feed(Data("\u{1A}".utf8), to: keys.fileHandleForWriting.fileDescriptor)
        let stopped = Data("STOPPED=146".utf8)
        child.pump(until: .now.advanced(by: .seconds(Self.bound))) {
            child.stdout.range(of: stopped) != nil || !child.stdoutOpen
        }
        #expect(child.stdout.range(of: stopped) != nil, "\(text(child.stdout))")
        do {
            let out = try child.finish(within: 3 * Self.bound)
            let shown = text(out.stdout)
            #expect(shown.contains("CONTINUED") && shown.contains("EXIT=3"), "\(shown)")
        } catch let timedOut as TestChild.TimedOut {
            stopSession(cli)
            Issue.record("\(timedOut)")
        }
    }

    /// With no shell above that controls jobs, nobody could continue a stopped session, so the tool
    /// continues it at once: Ctrl-Z changes nothing, and `run` ends with the session's status.
    @Test func ctrlZWithoutJobControlLeavesTheSessionRunning() throws {
        let cli = try setUp(session: Self.waitsForGo)
        defer { cli.cleanup() }
        let keys = Pipe()
        defer {
            try? keys.fileHandleForWriting.close()
            try? keys.fileHandleForReading.close()
        }
        guard let (child, group) = try startedSession(cli, shell: Self.wrapper, keys: keys) else {
            return
        }
        _ = Support.feed(Data("\u{1A}".utf8), to: keys.fileHandleForWriting.fileDescriptor)
        child.pump(until: .now.advanced(by: .seconds(2)))
        #expect(!Self.isStopped(group), "the session stayed stopped")
        #expect(!text(child.stdout).contains("EXIT="), "\(text(child.stdout))")
        try cli.fake("go", "")
        do {
            let out = try child.finish(within: 3 * Self.bound)
            let shown = text(out.stdout)
            #expect(shown.contains("CONTINUED") && shown.contains("EXIT=0"), "\(shown)")
            #expect(shown.contains("AFTER-OK"), "\(shown)")
        } catch let timedOut as TestChild.TimedOut {
            stopSession(cli)
            Issue.record("\(timedOut)")
        }
    }

    /// True when the leader of `group` shows as stopped now.
    static func isStopped(_ group: pid_t) -> Bool {
        let ps = try? TestChild(
            URL(fileURLWithPath: "/bin/ps"), ["-o", "stat=", "-p", "\(group)"], env: [:],
            input: .bytes(Data()))
        guard let out = try? ps?.finish(within: 10) else { return false }
        return String(decoding: out.stdout, as: UTF8.self).contains("T")
    }

    /// A session writes its own file mask.
    static let writesItsMask = """
        umask > "$HOME/.ab-fake/umask"
        """

    @Test func aSessionKeepsThePersonsFileMask() throws {
        let cli = try setUp(session: Self.writesItsMask)
        defer { cli.cleanup() }
        let seen = try underTerminal(
            cli, shell: "umask 022\n\"$1\" run main\necho \"EXIT=$?\"", waitFor: nil, typing: "")
        #expect(seen.ended && seen.printed.contains("EXIT=0"), "\(seen.printed)")
        #expect(cli.fakeRecord("umask") == "0022\n")
    }

    @Test func theDocsSayHowRunHandsOverTheTerminalAndWhatCtrlZDoes() throws {
        func doc(_ name: String) throws -> String {
            try String(
                contentsOf: Support.root.appendingPathComponent("docs/\(name)"), encoding: .utf8
            )
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let contract = try doc("CONTRACT.md")
        for phrase in [
            "the program's process group becomes the terminal's foreground group as soon as it starts",
            "When the program ends, `agent-balancer` takes the terminal back before it prints or exits;",
            "With input from a pipe or a file, or with `agent-balancer` in the background, the start is as before, except that a Ctrl-C or Ctrl-\\ that reaches `agent-balancer` is sent on to the program,",
            "Ctrl-Z stops the program, and `agent-balancer` stops with it when a shell that controls jobs is above it, so the shell gets the terminal back and typing fg goes on with the program.",
        ] {
            #expect(contract.contains(phrase), "\(phrase)")
        }
        #expect(
            try doc("GUIDE.md").contains(
                "and `agent-balancer run` takes the terminal back when the session ends. Ctrl-Z gives you the prompt back, and typing fg goes on with the session"
            ))
        #expect(
            try doc("ARCHITECTURE.md").contains(
                "`TerminalForeground` gives that start the terminal: when standard input is a terminal and the tool's group is its foreground job,"
            ))
    }

    @Test func aToolInTheBackgroundLeavesTheTerminalWithTheForegroundJob() throws {
        let cli = try setUp(session: Self.groups)
        defer { cli.cleanup() }
        let seen = try underTerminal(cli, shell: Self.background, waitFor: nil, typing: "")
        #expect(seen.ended, "\(seen.printed)")
        #expect(seen.printed.contains("EXIT=0"), "\(seen.printed)")
        let words = cli.fakeRecord("groups").split(separator: " ", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        #expect(words.count == 2, "\(words)")
        // The session's group never became the terminal's foreground group.
        #expect(words.count == 2 && words[0] != words[1], "\(words)")
    }

    @Test func withoutATerminalTheStartIsUnchanged() throws {
        let cli = try setUp(session: Self.groups, exit: 4)
        defer { cli.cleanup() }
        let out = try cli.run(["run", "main"])
        #expect(out.status == 4, "\(text(out.stderr))")
        // With input from a pipe the session has no controlling terminal to hand over.
        let words = cli.fakeRecord("groups").split(separator: " ", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        #expect(words.count == 2 && words[0] != words[1], "\(words)")
        // A pseudo-terminal that is input but not the controlling terminal changes nothing either.
        let typed = try cli.runOnTerminal(["run", "main"])
        #expect(typed.status == 4, "\(text(typed.stderr))")
    }
}
