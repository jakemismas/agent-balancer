import Foundation

public struct RunOutput: Sendable {
    public let status: Int32
    /// Token pass applied to the whole captured buffer.
    public let stdout: String
    /// Both scrub passes applied to the whole captured buffer.
    public let stderr: String
    public let timedOut: Bool
    public let truncated: Bool
}

/// Collects a child's output up to a cap and discards the rest, so the child never blocks.
final class Capture: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let cap: Int
    private var over = false

    init(cap: Int) { self.cap = cap }

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        let room = cap - data.count
        if chunk.count <= room {
            data.append(chunk)
        } else {
            if room > 0 { data.append(chunk.prefix(room)) }
            over = true
        }
    }

    func snapshot() -> (Data, Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (data, over)
    }
}

/// A cut-off shared by every child started inside `within`: no child waits past it. Nested
/// scopes keep the earlier end, so an inner wait never outlasts an outer one.
public enum ChildDeadline {
    @TaskLocal private static var end: Date?

    /// Runs `body` with every child it starts cut off at `end`, or at the enclosing end when that
    /// is earlier.
    public static func within<T>(until end: Date, _ body: () throws -> T) rethrows -> T {
        let earliest = current.map { min($0, end) } ?? end
        return try $end.withValue(earliest, operation: body)
    }

    /// The end of the innermost enclosing scope, nil outside any.
    public static var current: Date? { end }

    /// The wait a child that asks for `timeout` seconds gets now: never more than what is left,
    /// and 0 once the end has passed.
    static func allowed(_ timeout: TimeInterval, now: Date = Date()) -> TimeInterval {
        guard let end else { return timeout }
        return max(0, min(timeout, end.timeIntervalSince(now)))
    }
}

/// The children the tool has started and not yet seen end, so the terminate signal can end them
/// before the tool does.
final class ChildRegistry: @unchecked Sendable {
    static let shared = ChildRegistry()

    private let lock = NSLock()
    private var live: [ObjectIdentifier: Process] = [:]
    private var closed = false

    /// Starts `proc` and keeps it listed. Throws, starting nothing, once `stopAll` has begun.
    func start(_ proc: Process) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { throw ToolError("The tool is ending.", code: .checkFailed) }
        try proc.run()
        live[ObjectIdentifier(proc)] = proc
    }

    /// Holds the calling thread for good once `stopAll` has begun, so the command cannot go on
    /// with the result of a child that was ended for the terminate signal and exit by itself
    /// first. The signal's handler ends the process.
    func holdIfStopping() {
        lock.lock()
        let stopping = closed
        lock.unlock()
        while stopping { sleep(1) }
    }

    func forget(_ proc: Process) {
        lock.lock()
        live[ObjectIdentifier(proc)] = nil
        lock.unlock()
    }

    /// Ends every listed child: the terminate signal, then the kill signal for any still running
    /// after `grace` seconds. No child starts after this. Takes at most `grace` plus a moment.
    func stopAll(grace: TimeInterval) {
        lock.lock()
        closed = true
        let children = Array(live.values)
        lock.unlock()
        for child in children where child.isRunning { child.terminate() }
        let end = Date().addingTimeInterval(grace)
        while Date() < end, children.contains(where: { $0.isRunning }) {
            usleep(10_000)
        }
        for child in children where child.isRunning { kill(child.processIdentifier, SIGKILL) }
    }
}

/// Runs one child with an argument array and no shell, captures both streams up to a cap and ends
/// the child at the timeout. Shared by the `claude` runner and the menu app's CLI runner. The safety
/// scan lets only the Runner folder name the process type or the spawn calls, in comments too.
enum ChildProcess {
    /// Seconds a child gets to end after the kill signal. One stuck in input or output the kernel
    /// cannot break off survives that signal, so it is left running and read as a timeout rather
    /// than hold the command, or the MCP server, for good.
    static let killWait: TimeInterval = 2
    /// Seconds a child gets between the terminate signal and the kill signal. Every program but
    /// `claude` ends within this.
    static let terminateGrace: TimeInterval = 2
    /// The same for a `claude` that answers a probe or a sign-in check: it can be renewing the
    /// sign-in, which takes up to 30 seconds and is saved only at the end, and one killed before
    /// that leaves the account signed out.
    static let signInGrace: TimeInterval = 20

    /// `grace` is the wait between the two end signals. `killSignal` is the kill signal; tests
    /// give one a child survives, as a stuck child does.
    static func run(
        executable exe: URL, program: String, arguments: [String],
        environment env: [String: String],
        workingDirectory: URL, timeout: TimeInterval, outputCap: Int, inheritInput: Bool,
        rawOutput: ((_ stdout: Data, _ stderr: Data) -> Void)?,
        grace: TimeInterval = terminateGrace, killSignal: Int32 = SIGKILL
    ) throws -> RunOutput {
        // Past the shared end, no child starts; the result reads as a timeout.
        let timeout = ChildDeadline.allowed(timeout)
        if timeout <= 0 {
            return RunOutput(
                status: -1, stdout: "", stderr: "", timedOut: true, truncated: false)
        }
        let proc = Process()
        proc.executableURL = exe
        proc.arguments = arguments
        proc.environment = env
        proc.currentDirectoryURL = workingDirectory
        let outPipe = Pipe()
        let errPipe = Pipe()
        let inPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        if !inheritInput { proc.standardInput = inPipe }

        let outCapture = Capture(cap: outputCap)
        let errCapture = Capture(cap: outputCap)
        let drained = DispatchGroup()
        func drain(_ pipe: Pipe, into capture: Capture) {
            drained.enter()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    drained.leave()
                } else {
                    capture.append(chunk)
                }
            }
        }
        drain(outPipe, into: outCapture)
        drain(errPipe, into: errCapture)

        let finished = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in finished.signal() }
        do {
            try ChildRegistry.shared.start(proc)
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            throw ToolError(
                Messages.couldNotStart(
                    program, path: exe.path, reason: error.localizedDescription),
                code: .checkFailed)
        }
        if !inheritInput { try? inPipe.fileHandleForWriting.close() }

        defer { ChildRegistry.shared.forget(proc) }
        var timedOut = false
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            proc.terminate()
            if finished.wait(timeout: .now() + grace) == .timedOut {
                kill(proc.processIdentifier, killSignal)
                _ = finished.wait(timeout: .now() + killWait)
            }
        }
        ChildRegistry.shared.holdIfStopping()
        if drained.wait(timeout: .now() + 2) == .timedOut {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
        }

        let (outData, outOver) = outCapture.snapshot()
        let (errData, errOver) = errCapture.snapshot()
        rawOutput?(outData, errData)
        return RunOutput(
            status: timedOut ? -1 : proc.terminationStatus,
            stdout: Scrubber.tokenPass(outData),
            stderr: Scrubber.scrubText(String(decoding: errData, as: UTF8.self)),
            timedOut: timedOut,
            truncated: outOver || errOver)
    }
}
