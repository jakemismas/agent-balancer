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

/// Passes Ctrl-C and Ctrl-\ on to a session that holds no terminal. The session runs in a group of
/// its own, which the keys never reach, so with input from a pipe or a file they would end the tool
/// and leave the session running. While the session runs, the tool takes each key and sends it to
/// the session's group instead, and keeps waiting for the session's status.
final class SessionKeys: @unchecked Sendable {
    /// The signals the terminal sends for Ctrl-C and Ctrl-\.
    static let keys: [Int32] = [SIGINT, SIGQUIT]

    private let sources: [DispatchSourceSignal]
    private let restored: [Int32]

    private init(sources: [DispatchSourceSignal], restored: [Int32]) {
        self.sources = sources
        self.restored = restored
    }

    /// Starts passing the keys on to the group of the session started as `pid`. Nil when the
    /// session is in the tool's own group, which gets the keys already, and for a key the tool was
    /// started ignoring, as under `nohup`, which stays ignored.
    static func begin(session pid: pid_t) -> SessionKeys? {
        let group = getpgid(pid)
        guard pid > 0, group > 0, group != getpgrp() else { return nil }
        var sources: [DispatchSourceSignal] = []
        var restored: [Int32] = []
        for key in keys {
            var current = sigaction()
            guard sigaction(key, nil, &current) == 0, current.__sigaction_u.__sa_handler == nil
            else { continue }
            // A handler, unlike an ignored signal, goes back to the default in each child.
            signal(key) { _ in }
            let source = DispatchSource.makeSignalSource(
                signal: key, queue: DispatchQueue(label: "agent-balancer.session-keys"))
            source.setEventHandler { _ = kill(-group, key) }
            source.resume()
            sources.append(source)
            restored.append(key)
        }
        return sources.isEmpty ? nil : SessionKeys(sources: sources, restored: restored)
    }

    /// Stops passing the keys on and puts each back to its default action.
    func end() {
        for source in sources { source.cancel() }
        for key in restored { signal(key, SIG_DFL) }
    }
}

/// Passes a stop of the session that holds the terminal on to the shell above the tool, and the
/// continue back. Ctrl-Z stops the session alone, and the tool, which only waits for the session
/// to end, would keep the terminal for good. On a stop the tool takes the terminal back and stops
/// its own group, so a shell that controls jobs gives its prompt back; when the shell continues the
/// tool in the foreground, the session gets the terminal again and is continued. With no such shell
/// the tool's group is the shell's own, nobody could continue the session, and the tool continues
/// it at once.
final class SessionStops: @unchecked Sendable {
    private let session: pid_t
    private let own: pid_t
    private let controlsJobs: Bool
    private let lock = NSLock()
    private var parked = false
    private var sources: [DispatchSourceSignal] = []

    private init(session: pid_t, own: pid_t, controlsJobs: Bool) {
        self.session = session
        self.own = own
        self.controlsJobs = controlsJobs
    }

    /// Starts watching the session whose terminal `terminal` holds.
    static func begin(_ terminal: TerminalForeground) -> SessionStops {
        let own = terminal.own
        // A shell that controls jobs puts the tool in a group other than its own.
        let stops = SessionStops(
            session: terminal.session, own: own, controlsJobs: getpgid(getppid()) != own)
        let queue = DispatchQueue(label: "agent-balancer.session-stops")
        for (sig, handler) in [
            (SIGCHLD, { stops.childChanged() }), (SIGCONT, { stops.toolContinued() }),
        ] {
            let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
            source.setEventHandler(handler: handler)
            source.resume()
            stops.sources.append(source)
        }
        return stops
    }

    func end() {
        for source in sources { source.cancel() }
    }

    /// Looks for a stop of the session. Only stops are asked for, so the end of the session is
    /// left to the wait that collects its status.
    private func childChanged() {
        var info = siginfo_t()
        guard waitid(P_PID, id_t(session), &info, WSTOPPED | WNOHANG) == 0,
            info.si_pid == session
        else { return }
        guard controlsJobs else {
            kill(-session, SIGCONT)
            return
        }
        lock.lock()
        parked = true
        lock.unlock()
        _ = TerminalForeground.setForeground(own)
        kill(-own, SIGTSTP)
    }

    /// The tool runs again after a stop: the session gets the terminal back when the tool is the
    /// foreground job, as after `fg`, and is continued either way.
    private func toolContinued() {
        lock.lock()
        let was = parked
        parked = false
        lock.unlock()
        guard was else { return }
        if tcgetpgrp(STDIN_FILENO) == own { _ = TerminalForeground.setForeground(session) }
        kill(-session, SIGCONT)
    }
}
