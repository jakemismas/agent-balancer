import Foundation

/// Starts `codex` for a read (`--version` and one `app-server` exchange, each with arguments from
/// the engine table) and for a person's launch, which takes no argument. The program is found only
/// in its fixed folders, after the tests of a binary that `claude` gets.
public struct CodexRunner: Sendable {
    public let context: ToolContext
    private let locator: ClaudeRunner

    /// What a person does when `codex` is not where this tool looks.
    static let installHint =
        "Install Codex with its official install script at chatgpt.com/codex/install.sh or with `brew install --cask codex`, so it lands in a folder this tool checks. A copy from npm, a loose download or a custom install folder is not found."

    public init(context: ToolContext) {
        self.init(context: context, candidates: nil)
    }

    /// `candidates` exists for tests that must never reach a folder outside their temporary
    /// home. Production code always uses the fixed list.
    init(context: ToolContext, candidates: [URL]?) {
        self.context = context
        self.locator = ClaudeRunner.locating(.codex, context: context, candidates: candidates)
    }

    /// The program paths this lookup walks, in order.
    var searched: [URL] { locator.searched }

    /// The first fixed folder that holds a `codex` passing the tests, or the refusal with a fix.
    /// A program that is not there says where to get it.
    public func locate() throws -> URL {
        do {
            return try locator.locate()
        } catch let error as ToolError
            where error.message.hasPrefix("The codex program was not found")
        {
            throw ToolError(error.message + " " + Self.installHint, code: error.code)
        }
    }

    /// Starts `codex` for a person with the terminal attached: no argument, the person's
    /// environment minus what `ChildEnvironment.person` strips for Codex, and no home variable, so
    /// Codex uses its own default folder. Returns the exit status, or 128 plus the signal number.
    public func launchAttached() throws -> Int32 {
        try locator.launchAttached(spec: EngineTable.codex, arguments: [], configDir: nil)
    }

    private func environment(for exe: URL, passProxyEnv: Bool) -> [String: String] {
        ChildEnvironment.probe(
            spec: EngineTable.codex, context: context,
            programFolder: exe.deletingLastPathComponent(), configDir: nil,
            passProxyEnv: passProxyEnv)
    }

    /// `codex --version`.
    func version(timeout: TimeInterval = 20) throws -> RunOutput {
        let exe = try locate()
        return try ChildProcess.run(
            executable: exe, program: "codex", arguments: EngineTable.CodexCommands.version,
            environment: environment(for: exe, passProxyEnv: false),
            workingDirectory: context.home, timeout: timeout, outputCap: 65_536,
            inheritInput: false, rawOutput: nil)
    }

    /// One exchange with `codex app-server`, as `command` names it. Any other command is refused.
    func exchange(_ command: ChildCommand, passProxyEnv: Bool, timeout: TimeInterval) throws
        -> RunOutput
    {
        guard case .exchange(let program, let arguments, let requests, let responseID) = command,
            program == .codex
        else { throw ToolError("This command is not a Codex exchange.", code: .checkFailed) }
        let exe = try locate()
        return try ChildExchange.run(
            executable: exe, program: "codex", arguments: arguments,
            environment: environment(for: exe, passProxyEnv: passProxyEnv),
            workingDirectory: context.home, requests: requests, responseID: responseID,
            timeout: timeout, outputCap: 1_048_576)
    }
}
