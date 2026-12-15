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

    /// Ctrl-Z stops the session, not the tool, as the docs say; once the session continues, `run`
    /// ends with its status and the shell has the terminal back.
    @Test func ctrlZStopsTheSessionNotTheToolUntilTheSessionContinues() throws {
        let cli = try setUp(session: Self.waitsForGo)
        defer { cli.cleanup() }
        let keys = Pipe()
        defer {
            try? keys.fileHandleForWriting.close()
            try? keys.fileHandleForReading.close()
        }
        let child = try TestChild(
            URL(fileURLWithPath: "/usr/bin/script"),
            ["-q", "/dev/null", "/bin/sh", "-c", Self.wrapper, "sh", cli.exe.path],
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
            return
        }
        _ = Support.feed(Data("\u{1A}".utf8), to: keys.fileHandleForWriting.fileDescriptor)
        let stopped = Self.waitUntilStopped(group)
        // The tool keeps waiting: it neither stopped nor printed its status.
        child.pump(until: .now.advanced(by: .seconds(1)))
        #expect(stopped)
        #expect(!text(child.stdout).contains("EXIT="), "\(text(child.stdout))")
        try cli.fake("go", "")
        kill(-group, SIGCONT)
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

    /// True once the leader of `group` shows as stopped, within the bound.
    static func waitUntilStopped(_ group: pid_t) -> Bool {
        let end = ContinuousClock.now.advanced(by: .seconds(bound))
        while ContinuousClock.now < end {
            let ps = try? TestChild(
                URL(fileURLWithPath: "/bin/ps"), ["-o", "stat=", "-p", "\(group)"], env: [:],
                input: .bytes(Data()))
            if let out = try? ps?.finish(within: 10),
                String(decoding: out.stdout, as: UTF8.self).contains("T")
            {
                return true
            }
            usleep(100_000)
        }
        return false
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
            "With input from a pipe or a file, or with `agent-balancer` in the background, the start is as before.",
            "Ctrl-Z stops the program, not `agent-balancer`, so the shell does not get the terminal back until the program continues,",
        ] {
            #expect(contract.contains(phrase), "\(phrase)")
        }
        #expect(
            try doc("GUIDE.md").contains(
                "and `agent-balancer run` takes the terminal back when the session ends. Ctrl-Z stops the session alone"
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
