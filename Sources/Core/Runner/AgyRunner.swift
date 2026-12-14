import Foundation

/// Starts `agy` for a read and for nothing else: `--version`, then `usage --json`, each with the
/// engine table's arguments and the allowlist environment of a probe, which sets no profile
/// variable, so the vendor's default profile is read. The program is found only in its fixed
/// folders, after the tests of a binary that `claude` gets.
public struct AgyRunner: Sendable {
    public let context: ToolContext
    private let locator: ClaudeRunner

    /// What a person does when `agy` is not where this tool looks.
    static let installHint =
        "Install the agy command with its install script at antigravity.google/cli/install.sh or with `brew install --cask antigravity-cli`, so it lands in a folder this tool checks. A copy in a custom install folder is not found."

    /// The most output a read keeps; a reply over it is out of shape.
    static let outputCap = 262_144

    public init(context: ToolContext) {
        self.init(context: context, candidates: nil)
    }

    /// `candidates` exists for tests that must never reach a folder outside their temporary
    /// home. Production code always uses the fixed list.
    init(context: ToolContext, candidates: [URL]?) {
        self.context = context
        self.locator = ClaudeRunner.locating(.agy, context: context, candidates: candidates)
    }

    /// The program paths this lookup walks, in order.
    var searched: [URL] { locator.searched }

    /// The first fixed folder that holds an `agy` passing the tests, or the refusal with a fix.
    public func locate() throws -> URL {
        do {
            return try locator.locate()
        } catch let error as ToolError
            where error.message.hasPrefix("The agy program was not found")
        {
            throw ToolError(error.message + " " + Self.installHint, code: error.code)
        }
    }

    /// `agy` with the arguments of `command`, which must be the table's version or usage list;
    /// any other command is refused before anything starts.
    func run(_ command: ChildCommand, passProxyEnv: Bool, timeout: TimeInterval) throws
        -> RunOutput
    {
        guard case .run(let program, let arguments) = command, program == .agy,
            arguments == EngineTable.AgyCommands.version
                || arguments == EngineTable.AgyCommands.usage
        else { throw ToolError("This command is not an agy read.", code: .checkFailed) }
        let exe = try locate()
        return try ChildProcess.run(
            executable: exe, program: "agy", arguments: arguments,
            environment: ChildEnvironment.probe(
                spec: EngineTable.antigravity, context: context,
                programFolder: exe.deletingLastPathComponent(), configDir: nil,
                passProxyEnv: passProxyEnv),
            workingDirectory: context.home, timeout: timeout, outputCap: Self.outputCap,
            inheritInput: false, rawOutput: nil)
    }
}
