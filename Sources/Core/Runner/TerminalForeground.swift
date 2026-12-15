import Foundation

/// Gives the terminal to a session started with it attached, and takes it back. The session runs in
/// a process group of its own, which the terminal treats as a background job: a program there that
/// sets the terminal's mode, as an interactive program does at start, is stopped until something
/// continues it. This happens only when standard input is a terminal and the tool's group
/// is its foreground job; when a call fails, the start stays as it was.
struct TerminalForeground {
    /// The terminal and signal calls, so a test can stand in for a terminal.
    struct Calls: Sendable {
        var isTerminal: @Sendable () -> Bool
        var foreground: @Sendable () -> pid_t
        var ownGroup: @Sendable () -> pid_t
        var groupOf: @Sendable (pid_t) -> pid_t
        var alive: @Sendable (pid_t) -> Bool
        var setForeground: @Sendable (pid_t) -> Bool
        var resume: @Sendable (pid_t) -> Void
        var holdSignals: @Sendable () -> [Int32]
        var releaseSignals: @Sendable ([Int32]) -> Void
    }

    /// The tool's own signals that take the terminal back before they end the tool.
    static let endingSignals: [Int32] = [SIGINT, SIGTERM, SIGHUP]

    let calls: Calls
    /// The session's process group, whose id is the session's process id.
    let session: pid_t
    /// The tool's process group, the terminal's foreground job before the session's.
    let own: pid_t
    /// The signals `holdSignals` changed, put back by `end`.
    let held: [Int32]

    /// Makes the group of the session started as `pid` the terminal's foreground group, then
    /// continues that group in case it stopped before. Nil, with nothing changed, without a
    /// terminal, when the tool is not its foreground job, or when a call fails.
    static func begin(session pid: pid_t, calls: Calls = .live) -> TerminalForeground? {
        guard calls.isTerminal() else { return nil }
        let own = calls.ownGroup()
        guard pid > 0, pid != own, calls.foreground() == own, calls.groupOf(pid) == pid else {
            return nil
        }
        let held = calls.holdSignals()
        guard calls.setForeground(pid) else {
            calls.releaseSignals(held)
            return nil
        }
        // A session that set the terminal's mode before it had the terminal was stopped for it.
        calls.resume(pid)
        return TerminalForeground(calls: calls, session: pid, own: own, held: held)
    }

    /// Takes the terminal back for the tool's group, unless a live group other than the session's
    /// holds it now, then puts the tool's signals back as they were.
    func end() {
        let now = calls.foreground()
        if now != own, now == session || !calls.alive(now) { _ = calls.setForeground(own) }
        calls.releaseSignals(held)
    }
}

extension TerminalForeground.Calls {
    /// The real calls, on standard input.
    static let live = TerminalForeground.Calls(
        isTerminal: { isatty(STDIN_FILENO) != 0 },
        foreground: { tcgetpgrp(STDIN_FILENO) },
        ownGroup: { getpgrp() },
        groupOf: { getpgid($0) },
        alive: { $0 > 0 && (kill(-$0, 0) == 0 || errno == EPERM) },
        setForeground: { TerminalForeground.setForeground($0) },
        resume: { _ = kill(-$0, SIGCONT) },
        holdSignals: { TerminalForeground.holdSignals() },
        releaseSignals: { TerminalForeground.releaseSignals($0) })
}

extension TerminalForeground {
    /// Makes `group` the foreground group of standard input's terminal. The terminal-output stop
    /// signal is ignored around the call, which from a background group would stop the tool.
    static func setForeground(_ group: pid_t) -> Bool {
        var ignore = sigaction()
        ignore.__sigaction_u.__sa_handler = SIG_IGN
        var before = sigaction()
        guard sigaction(SIGTTOU, &ignore, &before) == 0 else { return false }
        let done = tcsetpgrp(STDIN_FILENO, group) == 0
        _ = sigaction(SIGTTOU, &before, nil)
        return done
    }

    /// Makes each of `endingSignals` that has its default action take the terminal back for the
    /// tool's group, then end the tool as before. A signal ignored or handled already stays as it
    /// is. Returns the signals it changed.
    static func holdSignals() -> [Int32] {
        var held: [Int32] = []
        for sig in endingSignals {
            var current = sigaction()
            guard sigaction(sig, nil, &current) == 0, current.__sigaction_u.__sa_handler == nil
            else { continue }
            var action = sigaction()
            action.__sigaction_u.__sa_handler = { sig in
                // Only calls that are safe in a signal handler; the process ends on the way out.
                signal(SIGTTOU, SIG_IGN)
                tcsetpgrp(STDIN_FILENO, getpgrp())
                signal(sig, SIG_DFL)
                raise(sig)
            }
            if sigaction(sig, &action, nil) == 0 { held.append(sig) }
        }
        return held
    }

    /// Puts each of `held` back to its default action.
    static func releaseSignals(_ held: [Int32]) {
        for sig in held { signal(sig, SIG_DFL) }
    }
}
