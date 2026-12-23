import Foundation

/// Starts the agent-balancer command line tool for the menu app and nothing else. The app never
/// runs `claude`. The tool is found only at two fixed paths, after the test of a binary of
/// docs/ARCHITECTURE.md section 6.2, and no path comes from config or any file.
public struct CLIRunner: Sendable {
    public static let fixedPaths = [
        "/opt/homebrew/bin/agent-balancer", "/usr/local/bin/agent-balancer",
    ]

    /// How long the check waits for `--version`, which a working tool answers at once. A tool
    /// that does not answer in time is not judged, so its calls run as before. Ending a tool that
    /// ignores the stop signal takes up to 2 seconds more, and output held open by a process it
    /// left behind up to 2 more, so one check takes up to 6 seconds.
    static let versionTimeout: TimeInterval = 2

    public let context: ToolContext
    private let candidates: [URL]
    private let checks = ToolCheckStore()
    /// Called on the thread of each check, so a test can see that none runs on the main thread.
    private let checking: (@Sendable () -> Void)?
    /// How long this runner's checks wait for `--version`; `versionTimeout` in the app.
    private let versionWait: TimeInterval

    public init(context: ToolContext) {
        self.init(context: context, candidates: nil)
    }

    /// `candidates`, `checking` and `versionWait` exist for tests that run a fake tool from a
    /// temporary folder, `versionWait` for a machine too busy to answer within `versionTimeout`.
    /// Production code always uses the fixed list, no observer and `versionTimeout`.
    init(
        context: ToolContext, candidates: [URL]?, checking: (@Sendable () -> Void)? = nil,
        versionWait: TimeInterval = CLIRunner.versionTimeout
    ) {
        self.context = context
        self.candidates = candidates ?? Self.fixedPaths.map { URL(fileURLWithPath: $0) }
        self.checking = checking
        self.versionWait = versionWait
    }

    /// The paths the lookup tries, for the "not found" card.
    public var triedPaths: [String] { candidates.map { context.display($0) } }

    /// The first candidate that exists, used by the path found there, after the test of a
    /// binary: a candidate whose real target is not owned by the user or root, is writable by
    /// group or others, has an access list that lets another user or group change it or that
    /// cannot be read, or cannot be checked at all, is refused. No folder is judged.
    public func locate() throws -> URL {
        guard let found = try firstTrusted() else {
            throw ToolError("agent-balancer was not found.", code: .checkFailed)
        }
        return found
    }

    /// What a lookup of the tool finds: the path to start, or the refusal, with its fix, of a
    /// tool that is there and fails the test; both are nil when none is at the fixed paths.
    public func lookup() -> (found: URL?, refusal: String?) {
        do {
            return (try firstTrusted(), nil)
        } catch {
            return (nil, (error as? ToolError)?.message ?? "\(error)")
        }
    }

    /// The first candidate that exists and passes the test, nil when none exists; the first one
    /// that exists and fails throws its refusal.
    private func firstTrusted() throws -> URL? {
        let check = ProgramCheck(context: context)
        for candidate in candidates {
            let shown = context.display(candidate)
            if try check.lookUpProgram(candidate, shown: shown) != nil { return candidate }
        }
        return nil
    }

    /// The first candidate that passes the test, passing over one that is missing or refused;
    /// nil when none passes. The setup lines of `mcp --print-config` name it; nothing runs it.
    func firstPassing() -> URL? {
        let check = ProgramCheck(context: context)
        return candidates.first { candidate in
            (try? check.lookUpProgram(candidate, shown: context.display(candidate))) != nil
        }
    }

    /// Runs the tool with `arguments` in the allowlisted child environment of section 6.2. A
    /// missing or refused tool throws. A timeout is reported in the output, with the child ended.
    /// First it checks the tool's version, asked once for each file: a call that needs a later
    /// interface than the tool speaks throws `ToolMismatch` without running. So does a failed run
    /// whose answer is this tool's own usage text, or `ToolRejection` when the tool is known to
    /// speak this app's interface, so no screen shows that text and no current tool is told to
    /// update. Its other errors stand as it printed them.
    public func run(_ arguments: [String], timeout: TimeInterval = 300) throws -> RunOutput {
        let exe = try locate()
        let tool = check(exe)
        if let tool, tool.speaks < ToolInterface.needed(arguments) {
            throw ToolMismatch(tool: tool)
        }
        let output = try start(exe, arguments, timeout: timeout)
        if Self.isUsageAnswer(output) {
            // A tool at this interface or later lacks no call, so it refused this one itself.
            if let tool, tool.isCurrent { throw ToolRejection(tool: tool) }
            throw ToolMismatch(tool: tool)
        }
        return output
    }

    /// Asks the tool found for its version and interface, keeps the answer for `version(at:)`
    /// and returns it. Nil when no tool is found, one is refused, or no answer from this file
    /// named a release.
    @discardableResult
    public func checkTool() -> ToolVersion? {
        guard let exe = try? locate() else { return nil }
        return check(exe)
    }

    /// The answer the last check kept, when it was for the tool at `exe`.
    public func version(at exe: URL) -> ToolVersion? {
        checks.version(at: exe.path)
    }

    /// The mismatch a screen shows while the last check found the tool at `exe` too old for this
    /// app, else nil. A tool at this app's interface or a later one is never shown one.
    public func olderTool(at exe: URL?) -> ToolMismatch? {
        guard let exe, let tool = version(at: exe), !tool.isCurrent else { return nil }
        return ToolMismatch(tool: tool)
    }

    /// Asks the tool at `exe` for `--version`, once while the same file is at that path: the
    /// answer that judged something stands until the file changes. An answer that judges nothing,
    /// late or failed, is never kept as current, so the next call asks again.
    private func check(_ exe: URL) -> ToolVersion? {
        checking?()
        let file = ToolFile.at(exe.path)
        if let kept = checks.kept(at: exe.path, file: file) { return kept }
        let output = try? start(exe, ["--version"], timeout: versionWait)
        return checks.record(output.flatMap { ToolVersion.parse($0) }, at: exe.path, file: file)
    }

    private func start(_ exe: URL, _ arguments: [String], timeout: TimeInterval) throws
        -> RunOutput
    {
        let env = ChildEnvironment.probe(
            context: context, programFolder: exe.deletingLastPathComponent(), configDir: nil,
            passProxyEnv: false)
        return try ChildProcess.run(
            executable: exe, program: "agent-balancer", arguments: arguments, environment: env,
            workingDirectory: context.home, timeout: timeout, outputCap: 1_048_576,
            inheritInput: false, rawOutput: nil)
    }

    /// True when a failed run answered with this tool's own usage text instead of doing the
    /// call: a line that is its argument parser's `Usage: agent-balancer` line, or that starts
    /// `Error: Usage:` as its own usage errors do. The rule reads these forms wherever the line
    /// came from; `claude`'s own `Usage: claude` line never counts, nor does the exit status alone.
    static func isUsageAnswer(_ output: RunOutput) -> Bool {
        guard output.status != 0, !output.timedOut else { return false }
        for text in [output.stderr, output.stdout] {
            for line in text.split(whereSeparator: \.isNewline) {
                let shown = line.trimmingCharacters(in: .whitespaces)
                if shown == "Usage: agent-balancer" || shown.hasPrefix("Usage: agent-balancer ")
                    || shown.hasPrefix("Error: Usage:")
                {
                    return true
                }
            }
        }
        return false
    }
}
