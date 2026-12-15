import Foundation

/// A child process a test starts and exchanges bytes with. Both output pipes are read as they fill
/// and the input is written as the child takes it, so the child never waits on a pipe the test is
/// not serving: a pipe holds at most 64 KiB, and only 512 bytes once the machine's pipe memory runs
/// short under load. Every wait has an end, past which the child is ended.
final class TestChild {
    /// The longest a test waits on one child unless it sets its own: longer than the longest bound
    /// the tool sets on a command (300 seconds, a sign-in). The slowest exchange seen, 60 picks in
    /// one session, took 405.5 seconds in a full run at a load near 46 on 18 cores, so that test
    /// sets 900.
    static let deadline: TimeInterval = 600

    /// The most of each output a test keeps, far more than any test prints, so a child that prints
    /// without end cannot fill the test's memory. Past it the rest is read and dropped, after `cut`.
    static let kept = 64 << 20
    static let cut = Data("\n[output past 64 MiB not kept]\n".utf8)

    /// What the child reads: these bytes, through a pipe that closes once they are written, or a
    /// handle the test holds, such as a terminal or the null device.
    enum Input {
        case bytes(Data)
        case handle(FileHandle)
    }

    /// The child did not end, or its output stayed open, within its deadline, and it was ended.
    struct TimedOut: Error, CustomStringConvertible {
        var command: String
        /// Seconds from the child's start.
        var deadline: TimeInterval
        var running: Bool
        var stdout: Data
        var stderr: Data

        var description: String {
            let at = "\(Int(deadline)) seconds after it started"
            let what =
                running
                ? "was still running \(at), so the test stopped it"
                : "had ended but left its output open \(at), so the test stopped waiting"
            return "`\(command)` \(what). "
                + "It printed \(stdout.count) bytes to standard output, ending: \(Self.tail(stdout))"
                + "\nand \(stderr.count) bytes to standard error, ending: \(Self.tail(stderr))"
        }

        /// The last 2,000 bytes, so a flood stays readable.
        static func tail(_ data: Data) -> String {
            String(decoding: data.suffix(2_000), as: UTF8.self)
        }
    }

    let command: String
    private(set) var stdout = Data()
    private(set) var stderr = Data()
    private(set) var stdoutOpen = true
    private var stderrOpen = true
    private var inputOpen: Bool
    private let input: Data
    private var written = 0
    private let task = Process()
    // A monotonic clock, so a step of the wall clock neither ends a wait early nor stretches it.
    private let started = ContinuousClock.now
    private let ended = DispatchSemaphore(value: 0)
    private let outPipe = Pipe()
    private let errPipe = Pipe()
    private let inPipe: Pipe?
    // Read once while open: a closed handle raises when asked for its descriptor.
    private let outFD: Int32
    private let errFD: Int32
    private let inFD: Int32

    init(
        _ exe: URL, _ args: [String], env: [String: String], in folder: URL? = nil,
        input: Input
    ) throws {
        command = String(([exe.lastPathComponent] + args).joined(separator: " ").prefix(200))
        outFD = outPipe.fileHandleForReading.fileDescriptor
        errFD = errPipe.fileHandleForReading.fileDescriptor
        task.executableURL = exe
        task.arguments = args
        task.environment = env
        if let folder { task.currentDirectoryURL = folder }
        task.standardOutput = outPipe
        task.standardError = errPipe
        switch input {
        case .bytes(let data):
            let pipe = Pipe()
            task.standardInput = pipe
            inPipe = pipe
            inFD = pipe.fileHandleForWriting.fileDescriptor
            self.input = data
        case .handle(let handle):
            task.standardInput = handle
            inPipe = nil
            inFD = -1
            self.input = Data()
        }
        inputOpen = inPipe != nil
        let ended = self.ended
        task.terminationHandler = { _ in ended.signal() }
        try task.run()
        Self.nonBlocking(outFD)
        Self.nonBlocking(errFD)
        if inputOpen {
            Self.nonBlocking(inFD)
            // A child that ends before it reads everything makes the next write fail, rather
            // than raise the broken-pipe signal that would end the whole test process.
            _ = fcntl(inFD, F_SETNOSIGPIPE, Int32(1))
            if self.input.isEmpty { closeInput() }
        }
    }

    /// Moves bytes until the child has closed both outputs and taken its input, `done` holds, or
    /// `end` passes. False only when `end` passed first.
    @discardableResult
    func pump(until end: ContinuousClock.Instant, done: () -> Bool = { false }) -> Bool {
        while stdoutOpen || stderrOpen || inputOpen {
            if done() { return true }
            let left = Self.seconds(until: end)
            if left <= 0 { return false }
            var watched: [pollfd] = []
            if stdoutOpen { watched.append(pollfd(fd: outFD, events: Int16(POLLIN), revents: 0)) }
            if stderrOpen { watched.append(pollfd(fd: errFD, events: Int16(POLLIN), revents: 0)) }
            if inputOpen { watched.append(pollfd(fd: inFD, events: Int16(POLLOUT), revents: 0)) }
            let wait = Int32(min(left, 1) * 1000) + 1
            guard poll(&watched, nfds_t(watched.count), wait) > 0 else { continue }
            for item in watched where item.revents != 0 {
                if item.fd == outFD {
                    stdoutOpen = Self.take(from: outFD, into: &stdout)
                } else if item.fd == errFD {
                    stderrOpen = Self.take(from: errFD, into: &stderr)
                } else {
                    feed()
                }
            }
        }
        return true
    }

    /// Serves the child until it has ended and closed both outputs, and returns what it printed.
    /// Past `seconds` from its start the child is ended, and the call throws `TimedOut`.
    func finish(within seconds: TimeInterval = deadline) throws -> Support.Output {
        let end = started.advanced(by: .seconds(seconds))
        if pump(until: end),
            ended.wait(timeout: .now() + max(0, Self.seconds(until: end))) == .success
        {
            closeAll()
            return Support.Output(status: task.terminationStatus, stdout: stdout, stderr: stderr)
        }
        let running = task.isRunning
        stop()
        throw TimedOut(
            command: command, deadline: seconds, running: running, stdout: stdout, stderr: stderr)
    }

    /// Ends the child, the terminate signal first and the kill signal after a grace, keeps what
    /// it printed meanwhile, and closes every end the test holds.
    func stop() {
        if task.isRunning { task.terminate() }
        if ended.wait(timeout: .now() + 5) == .timedOut, task.isRunning {
            kill(task.processIdentifier, SIGKILL)
            _ = ended.wait(timeout: .now() + 5)
        }
        pump(until: .now.advanced(by: .seconds(2)))
        closeAll()
    }

    /// Seconds from now until `end`, below zero once it has passed.
    static func seconds(until end: ContinuousClock.Instant) -> Double {
        let left = ContinuousClock.now.duration(to: end).components
        return Double(left.seconds) + Double(left.attoseconds) * 1e-18
    }

    /// One read into `data`, which keeps the first `kept` bytes and then `cut`; false once the
    /// pipe has closed.
    private static func take(from fd: Int32, into data: inout Data) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        let count = Darwin.read(fd, &buffer, buffer.count)
        if count > 0 {
            let room = kept - data.count
            if room >= count {
                data.append(contentsOf: buffer[0..<count])
            } else if room >= 0 {
                data.append(contentsOf: buffer[0..<room])
                data.append(cut)
            }
            return true
        }
        return count < 0 && (errno == EAGAIN || errno == EINTR)
    }

    /// Writes as much of the rest of the input as the pipe takes, and closes it once all of it is
    /// written or the child has stopped reading.
    private func feed() {
        let count = input.withUnsafeBytes { bytes in
            Darwin.write(inFD, bytes.baseAddress! + written, min(bytes.count - written, 65_536))
        }
        if count < 0 && (errno == EAGAIN || errno == EINTR) { return }
        if count > 0 { written += count }
        if count <= 0 || written == input.count { closeInput() }
    }

    private func closeInput() {
        try? inPipe?.fileHandleForWriting.close()
        inputOpen = false
    }

    /// Closes the test's ends through their handles, so no descriptor is closed twice.
    private func closeAll() {
        try? outPipe.fileHandleForReading.close()
        try? errPipe.fileHandleForReading.close()
        if inputOpen { closeInput() }
        stdoutOpen = false
        stderrOpen = false
    }

    private static func nonBlocking(_ fd: Int32) {
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
    }
}
