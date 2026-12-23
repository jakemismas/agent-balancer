import Foundation

/// The name a request and its answer share. Each program names them in its own way, and the request
/// the tool sends decides which way an exchange waits for.
enum ExchangeID: Hashable, Sendable, ExpressibleByIntegerLiteral {
    /// A numeric top-level `id`, as `codex app-server` uses.
    case number(Int)
    /// The `request_id` of a `control_request`, as Claude Code uses. Its `control_response` holds the
    /// same text inside `response`.
    case control(String)

    init(integerLiteral value: Int) { self = .number(value) }

    /// The name of a request, or nil for one that gets no answer.
    static func asked(by request: [String: Any]) -> ExchangeID? {
        if request["type"] as? String == "control_request" {
            return (request["request_id"] as? String).map(ExchangeID.control)
        }
        return number(request["id"])
    }

    /// Every name `line` answers. A request that Claude Code sends back carries a `request_id` too
    /// and answers nothing.
    static func answered(by line: [String: Any]) -> [ExchangeID] {
        var names = [number(line["id"])]
        if line["type"] as? String == "control_response",
            let response = line["response"] as? [String: Any]
        {
            names.append((response["request_id"] as? String).map(ExchangeID.control))
        }
        return names.compactMap { $0 }
    }

    private static func number(_ value: Any?) -> ExchangeID? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        return Int(exactly: number.doubleValue).map(ExchangeID.number)
    }
}

/// Reads a child's output as lines and keeps only the answers to the requests the tool sent. Every
/// byte is looked at once, so the work grows with the size of the output and never faster. The
/// output has a total cap and each line has a cap of its own; past either, the exchange fails.
final class ExchangeLines: @unchecked Sendable {
    private let condition = NSCondition()
    private let totalCap: Int
    private let lineCap: Int
    private let wanted: Set<ExchangeID>
    private var pending: [UInt8] = []
    private var seen = 0
    private var answers: [ExchangeID: Data] = [:]
    private var broken = false
    private var ended = false

    init(wanted: Set<ExchangeID>, totalCap: Int, lineCap: Int) {
        self.wanted = wanted
        self.totalCap = totalCap
        self.lineCap = lineCap
    }

    func feed(_ chunk: Data) {
        condition.lock()
        defer { condition.unlock() }
        guard !broken else { return }
        seen += chunk.count
        guard seen <= totalCap else { return fail() }
        for byte in chunk {
            if byte == 10 {
                take(pending)
                pending.removeAll(keepingCapacity: true)
            } else {
                pending.append(byte)
                if pending.count > lineCap { return fail() }
            }
        }
    }

    /// The answer a line gives when it is a JSON object that names a request the tool is waiting
    /// for. Every other line, a notification included, is dropped.
    private func take(_ line: [UInt8]) {
        guard !line.isEmpty else { return }
        let data = Data(line)
        guard let object = (try? BoundedJSON.object(data)) as? [String: Any],
            let id = ExchangeID.answered(by: object).first(where: { wanted.contains($0) }),
            answers[id] == nil
        else { return }
        answers[id] = data
        condition.broadcast()
    }

    private func fail() {
        broken = true
        pending = []
        condition.broadcast()
    }

    func childEnded() {
        condition.lock()
        ended = true
        condition.broadcast()
        condition.unlock()
    }

    /// Waits until the answer to `id` has come, the child has ended, the output has failed or
    /// `end` has passed; true only when the answer is here.
    func wait(for id: ExchangeID, until end: Date) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        while answers[id] == nil && !broken && !ended {
            if !condition.wait(until: end) { break }
        }
        return answers[id] != nil
    }

    /// The answers in the order of `ids`, and whether the output broke its caps.
    func collected(order ids: [ExchangeID]) -> (lines: [Data], over: Bool) {
        condition.lock()
        defer { condition.unlock() }
        return (ids.compactMap { answers[$0] }, broken)
    }
}

/// A one-shot exchange with a child over its standard input and output, one JSON object per line.
/// The tool sends its requests in order, waits for the answer to each that has a name
/// (`ExchangeID`) before it sends the next, and stops at the answer to `responseID`. Then it closes
/// the child's input, waits `closeGrace` seconds for the child to end, and terminates it if it has
/// not. A child that gave no answer is terminated at once, unless the caller asks for the same wait.
/// No shell, no request from anywhere but the caller, and a bound on the time, on the output and on
/// each line.
enum ChildExchange {
    /// Seconds between closing the child's input and ending it.
    static let closeGrace: TimeInterval = 5
    /// Seconds between the terminate signal and the kill signal.
    static let killGrace: TimeInterval = 2
    /// The most bytes of one line of the child's output, unless the caller allows more.
    static let lineCap = 262_144

    /// A child that ended must not turn a write to its input into a signal for this tool; the
    /// setting is made once for the process.
    private static let ignoresBrokenPipe: Void = { signal(SIGPIPE, SIG_IGN) }()

    /// `closeGrace` is worked out once the child's input is closed, so it can depend on the time that
    /// is left then. With `graceUnanswered` a child that gave no answer gets it too. `killSignal` is
    /// the kill signal; tests give one a child survives, as a stuck child does.
    static func run(
        executable exe: URL, program: String, arguments: [String],
        environment env: [String: String], workingDirectory: URL, requests: [Data],
        responseID: ExchangeID, timeout: TimeInterval, outputCap: Int, lineCap: Int = lineCap,
        closeGrace: @autoclosure () -> TimeInterval = closeGrace, graceUnanswered: Bool = false,
        killSignal: Int32 = SIGKILL
    ) throws -> RunOutput {
        let timeout = ChildDeadline.allowed(timeout)
        if timeout <= 0 {
            return RunOutput(status: -1, stdout: "", stderr: "", timedOut: true, truncated: false)
        }
        let ids = requests.compactMap(requestID)
        let lines = ExchangeLines(wanted: Set(ids), totalCap: outputCap, lineCap: lineCap)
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
        proc.standardInput = inPipe

        let errCapture = Capture(cap: 65_536)
        let drained = DispatchGroup()
        drained.enter()
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                drained.leave()
            } else {
                lines.feed(chunk)
            }
        }
        drained.enter()
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                drained.leave()
            } else {
                errCapture.append(chunk)
            }
        }
        let finished = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in
            lines.childEnded()
            finished.signal()
        }
        _ = ignoresBrokenPipe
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
        defer { ChildRegistry.shared.forget(proc) }

        let end = Date().addingTimeInterval(timeout)
        var complete = true
        for request in requests {
            let line = request + Data([10])
            do {
                try inPipe.fileHandleForWriting.write(contentsOf: line)
            } catch {
                complete = false
                break
            }
            guard let id = requestID(request) else { continue }
            if !lines.wait(for: id, until: end) {
                complete = false
                break
            }
            if id == responseID { break }
        }
        let timedOut = !complete && Date() >= end
        try? inPipe.fileHandleForWriting.close()

        // A child that gave its answer is let go in its own time; another only when the caller says so.
        let grace = complete || graceUnanswered ? closeGrace() : 0
        var ended = finished.wait(timeout: .now() + grace) == .success
        if !ended {
            proc.terminate()
            ended = finished.wait(timeout: .now() + killGrace) == .success
            if !ended {
                kill(proc.processIdentifier, killSignal)
                ended = finished.wait(timeout: .now() + ChildProcess.killWait) == .success
            }
        }
        // One that outlives the kill signal is left running and read as a timeout.
        let abandoned = !ended
        ChildRegistry.shared.holdIfStopping()
        if drained.wait(timeout: .now() + 2) == .timedOut {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
        }
        let found = lines.collected(order: ids)
        let (errData, errOver) = errCapture.snapshot()
        let joined = found.lines.reduce(into: Data()) { all, line in
            if !all.isEmpty { all.append(10) }
            all.append(line)
        }
        return RunOutput(
            status: timedOut || abandoned ? -1 : proc.terminationStatus,
            stdout: Scrubber.tokenPass(joined),
            stderr: Scrubber.scrubText(String(decoding: errData, as: UTF8.self)),
            timedOut: timedOut || abandoned, truncated: found.over || errOver)
    }

    /// The name of a request, or nil for a notification, which has none.
    static func requestID(_ request: Data) -> ExchangeID? {
        ((try? BoundedJSON.object(request)) as? [String: Any]).flatMap(ExchangeID.asked)
    }
}
