import Foundation

/// What `run <label> --report-limit` tells after the program ends: one line on standard error and
/// an exit status. The only inputs are the program's exit status and one fresh read of the
/// account's usage through the source its engine's table entry names; the program's output, its
/// session and its log files are never looked at.
public struct LimitReport: Equatable, Sendable {
    /// Why no verdict was made. The words are fixed so a script can match them.
    public enum Reason: String, CaseIterable, Sendable {
        case readFailed = "the read failed"
        case readTimedOut = "the read timed out"
        case readInterrupted = "the read was interrupted"
        case notRead = "no reading was made"
    }

    public enum Verdict: Equatable, Sendable {
        /// `window` is nil when the vendor says use is closed without naming a window.
        case hit(window: String?, resetsAt: Date?)
        case notHit
        case unknown(Reason)
    }

    /// The exit status of `run` when a limit is hit, whatever the program's own status was: the
    /// "temporary failure, try again" status of sysexits.
    public static let hitExit: Int32 = 75

    public let label: String
    public let verdict: Verdict
    /// The program's exit status, or 128 plus the signal number when a signal ended it.
    public let programStatus: Int32

    public init(label: String, verdict: Verdict, programStatus: Int32) {
        self.label = label
        self.verdict = verdict
        self.programStatus = programStatus
    }

    /// The word every line begins with, before its colon.
    static let prefix = "limit"

    /// The window word of a hit that names none.
    static let anyWindow = "usage"

    /// The one line: label, window name, time in UTC and exit status only.
    public var line: String {
        let name = Display.safe(label, limit: 32)
        let status = "(program exit \(programStatus))"
        switch verdict {
        case .hit(let window, let resetsAt):
            let when = resetsAt.map(Self.utc) ?? "unknown"
            return
                "\(Self.prefix): hit \(name) \(window ?? Self.anyWindow) resets \(when) \(status)"
        case .notHit:
            return "\(Self.prefix): none \(name) \(status)"
        case .unknown(let reason):
            return "\(Self.prefix): unknown \(name) \(status): \(reason.rawValue)"
        }
    }

    /// 75 when a limit is hit; otherwise the program's own status. `unknown` keeps that status.
    public var exitStatus: Int32 {
        if case .hit = verdict { return Self.hitExit }
        return programStatus
    }

    static func utc(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// Seconds the read after the program may take: one probe's time and the wait for the
    /// account's lock that a refresh allows, never more than that.
    static func readSeconds(_ config: Config) -> TimeInterval {
        Double(config.probe.timeoutSeconds) + 5
    }

    /// Seconds the wait around the read lasts past the read's own deadline, so the read's cut-off
    /// settles first and the line always gives the same reason. The probe's `claude` may be
    /// renewing the sign-in at the deadline, so it gets its end signal grace and the kill wait
    /// first. The tool does not leave early, because the child's pipes belong to this process.
    static let outerWaitSeconds: TimeInterval =
        ChildProcess.signInGrace + ChildProcess.killWait + 1

    /// Seconds before the deadline from which a failed read counts as cut off by it.
    static let deadlineSlack: TimeInterval = 0.5

    /// A read that returned no verdict at its deadline was cut off by it, whatever its own
    /// failure was, so it reads as timed out.
    static func outcome(of verdict: Verdict, end: Date, now: Date) -> LimitRead.Outcome {
        if case .unknown = verdict, now.addingTimeInterval(deadlineSlack) >= end {
            return .timedOut
        }
        return .read(verdict)
    }

    public static let refusedWithPrintCommand =
        "--report-limit waits for the program to end and reads the account after it, and --print-command starts nothing, so use one of them."

    public static func refusedForClickOnlyEngine(_ label: String) -> String {
        "The account '\(Display.safe(label, limit: 32))' is read only when you ask, so --report-limit has no read to make after a run."
    }

    /// The status's rule for `limited` decides a hit, for every engine. A reading that holds no
    /// usage window and no word from the vendor says nothing, so it is never `notHit`.
    public static func verdict(of reading: Reading, limitedAtPercent: Int) -> Verdict {
        if let limit = CodexLimit.judge(reading, limitedAtPercent: limitedAtPercent) {
            return .hit(window: limit.window, resetsAt: limit.resetsAt)
        }
        let said =
            reading.windows[WindowName.fiveHour] != nil
            || reading.windows[WindowName.sevenDay] != nil || reading.allowed != nil
        return said ? .notHit : .unknown(.notRead)
    }

    /// Writes the line to standard error with the libc warning call, whose prefix is the program
    /// name: set to `limit`, it makes the line begin `limit: `.
    public func emit() {
        setprogname(strdup(Self.prefix))
        let rest = String(line.dropFirst(Self.prefix.count + 2))
        rest.withCString { text in withVaList([text]) { vwarnx("%s", $0) } }
        // The tool's own name is put back for any later message.
        setprogname(strdup("agent-balancer"))
    }
}

extension PickService {
    /// Refuses `--report-limit` for an account whose engine is read only on a click.
    public func checkReportable(label: String) throws {
        guard let config = try? ConfigStore(context: context).loadRequired(),
            let account = config.account(label),
            let spec = EngineTable.spec(for: account.resolvedEngine), spec.readPolicy == .personOnly
        else { return }
        throw ToolError(LimitReport.refusedForClickOnlyEngine(label))
    }

    /// Reads the account once after its program ended and builds the report. The read keeps its
    /// reading, its event and the status as after any read. It never starts another program.
    public func limitReport(for launch: RunLaunch, programStatus: Int32) -> LimitReport {
        LimitReport(
            label: launch.label, verdict: limitVerdict(launch: launch),
            programStatus: programStatus)
    }

    private func limitVerdict(launch: RunLaunch) -> LimitReport.Verdict {
        guard let config = try? ConfigStore(context: context).loadRequired(),
            let account = config.account(launch.label)
        else { return .unknown(.notRead) }
        let end = CommandDeadline.end(
            context: context, started: Date(), seconds: LimitReport.readSeconds(config))
        let box = LimitRead()
        // Ctrl-C ends the read at once; the program has ended, so only the read is cut short.
        let interrupt = ReadInterrupt.begin { box.settle(.interrupted) }
        defer { interrupt.end() }
        // A terminate signal ends the probe's child before the tool.
        TerminateGate.shared.install()
        Thread {
            let verdict = ChildDeadline.within(until: end) {
                account.resolvedEngine == Engine.codex
                    ? codexVerdict(label: account.label)
                    : claudeVerdict(account: account, config: config)
            }
            box.settle(LimitReport.outcome(of: verdict, end: end, now: Date()))
        }.start()
        // The read decides at `end`; this wait is only the way out of a read that never returns.
        let outerEnd = end.addingTimeInterval(LimitReport.outerWaitSeconds)
        if box.done.wait(timeout: .now() + max(0, outerEnd.timeIntervalSinceNow)) == .timedOut {
            box.settle(.timedOut)
        }
        switch box.outcome {
        case .read(let verdict): return verdict
        case .interrupted:
            ChildRegistry.shared.stopAll(grace: 1.5)
            return .unknown(.readInterrupted)
        default:
            ChildRegistry.shared.stopAll(grace: 1.5)
            return .unknown(.readTimedOut)
        }
    }

    /// The plain probe of the Refresher, forced, for this one account and without the Fable probe.
    private func claudeVerdict(account: Account, config: Config) -> LimitReport.Verdict {
        var refresher = Refresher(context: context, config: config)
        refresher.clock = clock
        refresher.keepsRejections = true
        let result = refresher.refresh(account: account, force: true, fable: .none)
        var observations = StatusObservations()
        observations.add([result])
        StatusBuilder.rebuildQuietly(context: context, observations: observations)
        switch result.status {
        case .probed(let reading):
            return LimitReport.verdict(
                of: reading, limitedAtPercent: config.picker.limitedAtPercent)
        case .failed: return .unknown(.readFailed)
        default: return .unknown(.notRead)
        }
    }

    /// What `afterCodexRun` reads, recorded the same way.
    private func codexVerdict(label: String) -> LimitReport.Verdict {
        let (read, status) = codexReading(label: label)
        guard let read else {
            // The vendor's own time limit is shorter than the deadline, so it ends the read first.
            if case .unavailable(.timeout, _)? = status { return .unknown(.readTimedOut) }
            return .unknown(.readFailed)
        }
        _ = recordCodexRead(read)
        return LimitReport.verdict(
            of: read.reading, limitedAtPercent: read.config.picker.limitedAtPercent)
    }
}

/// The result of the one read, settled by whichever comes first: the read, its deadline or Ctrl-C.
final class LimitRead: @unchecked Sendable {
    enum Outcome {
        case read(LimitReport.Verdict)
        case timedOut
        case interrupted
    }

    let done = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var settled: Outcome?

    var outcome: Outcome? {
        lock.lock()
        defer { lock.unlock() }
        return settled
    }

    func settle(_ outcome: Outcome) {
        lock.lock()
        defer { lock.unlock() }
        guard settled == nil else { return }
        settled = outcome
        done.signal()
    }
}

/// Takes Ctrl-C while the read runs, so it ends the read and not the tool, which still has the
/// line to tell. An interrupt the tool was started ignoring stays ignored.
private final class ReadInterrupt: @unchecked Sendable {
    private let source: DispatchSourceSignal?

    private init(source: DispatchSourceSignal?) { self.source = source }

    static func begin(_ interrupted: @escaping @Sendable () -> Void) -> ReadInterrupt {
        var current = sigaction()
        guard sigaction(SIGINT, nil, &current) == 0, current.__sigaction_u.__sa_handler == nil
        else { return ReadInterrupt(source: nil) }
        signal(SIGINT) { _ in }
        let source = DispatchSource.makeSignalSource(
            signal: SIGINT, queue: DispatchQueue(label: "agent-balancer.read-interrupt"))
        source.setEventHandler(handler: interrupted)
        source.resume()
        return ReadInterrupt(source: source)
    }

    func end() {
        guard let source else { return }
        source.cancel()
        signal(SIGINT, SIG_DFL)
    }
}

/// Keeps the program of a `run --report-limit` from outliving the tool: on the terminate or hangup
/// signal it ends the program and what the program started, then ends the tool as the signal does.
/// Without it, the signal ends the tool and leaves the program running.
/// `TerminalForeground.holdSignals` stays for every run: it only gives the terminal back and
/// never ends the program, and it skips a signal this class already handles.
public final class ProgramEnds: @unchecked Sendable {
    /// Seconds the program gets to end on the terminate signal before the kill signal.
    static let graceSeconds: TimeInterval = 1.5

    private let lock = NSLock()
    private var sources: [DispatchSourceSignal] = []
    private var restored: [Int32] = []
    private var ending = false
    private var finished = false

    private init() {}

    /// Starts watching. A signal the tool was started ignoring, as under `nohup`, stays ignored.
    public static func begin() -> ProgramEnds {
        let ends = ProgramEnds()
        for sig in [SIGTERM, SIGHUP] {
            var current = sigaction()
            guard sigaction(sig, nil, &current) == 0, current.__sigaction_u.__sa_handler == nil
            else { continue }
            // A handler, unlike an ignored signal, goes back to the default in each child.
            signal(sig) { _ in }
            let source = DispatchSource.makeSignalSource(
                signal: sig, queue: DispatchQueue(label: "agent-balancer.program-ends"))
            source.setEventHandler { ends.signalled(sig) }
            source.resume()
            ends.sources.append(source)
            ends.restored.append(sig)
        }
        return ends
    }

    /// The program has ended on its own. A signal that came meanwhile has ended its children and
    /// is ending the tool, so the caller waits for it and goes no further.
    public func finish() {
        lock.lock()
        if ending {
            lock.unlock()
            while true { sleep(1) }
        }
        finished = true
        let held = restored
        restored = []
        lock.unlock()
        for source in sources { source.cancel() }
        for sig in held { signal(sig, SIG_DFL) }
    }

    private func signalled(_ sig: Int32) {
        lock.lock()
        guard !finished, !ending else {
            lock.unlock()
            return
        }
        ending = true
        lock.unlock()
        var tree = Self.descendants(of: getpid())
        // A program in a group of its own may have started helpers that left the tree.
        for pid in tree where getpgid(pid) == pid && pid != getpgrp() { kill(-pid, SIGTERM) }
        for pid in tree { kill(pid, SIGTERM) }
        let end = Date().addingTimeInterval(Self.graceSeconds)
        while Date() < end, tree.contains(where: { Self.running($0) }) { usleep(20_000) }
        tree = Self.descendants(of: getpid()) + tree
        for pid in tree where Self.running(pid) { kill(pid, SIGKILL) }
        // The terminal goes back to the tool's group before it ends, as for any signal that ends it.
        if isatty(STDIN_FILENO) != 0, tcgetpgrp(STDIN_FILENO) != getpgrp() {
            _ = TerminalForeground.setForeground(getpgrp())
        }
        signal(sig, SIG_DFL)
        kill(getpid(), sig)
    }

    /// Every process below `pid`, children first.
    static func descendants(of pid: pid_t) -> [pid_t] {
        var found: [pid_t] = []
        var queue = [pid]
        while let next = queue.popLast() {
            var children = [pid_t](repeating: 0, count: 256)
            let count = proc_listchildpids(
                next, &children, Int32(MemoryLayout<pid_t>.size * children.count))
            for child in children.prefix(max(0, Int(count))) where child > 0 {
                found.append(child)
                queue.append(child)
            }
        }
        return found
    }

    /// True while the process exists and has not ended: a process that waits for its parent to
    /// collect it has ended.
    static func running(_ pid: pid_t) -> Bool {
        var info = proc_bsdshortinfo()
        let size = proc_pidinfo(
            pid, PROC_PIDT_SHORTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdshortinfo>.size))
        return size > 0 && info.pbsi_status != UInt32(SZOMB)
    }
}
