import Foundation

/// Starts `codex` for a read (`--version` and one `app-server` exchange), for a folder account's
/// `login` and `logout`, each with arguments from the engine table, and for a person's launch,
/// which takes no argument. The program is found only in its fixed folders, after the tests of a
/// binary that `claude` gets.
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
            // The generic sentence stays out: the engine's own hint is the one install step.
            let searchedIn =
                error.message.components(separatedBy: " Install").first ?? error.message
            throw ToolError(
                searchedIn + " " + Self.installHint + " Then run `agent-balancer refresh`.",
                code: error.code)
        }
    }

    /// Why no child starts for a folder whose `CODEX_HOME` would be left unset or name the
    /// vendor's default folder: either sends the program to the default sign-in.
    static let defaultHomeRefusal =
        "The folder of this account is Codex's own default folder, so Codex was not started: this tool never points CODEX_HOME there."

    /// Refuses `home` unless `CODEX_HOME` set to it names that folder and not the default one.
    static func requireOwnHome(_ home: URL, context: ToolContext) throws {
        guard ChildEnvironment.home(of: EngineTable.codex, folder: home, context: context) != nil
        else { throw ToolError(defaultHomeRefusal, code: .checkFailed) }
    }

    /// Starts `codex` for a person with the terminal attached: no argument and the person's
    /// environment minus what `ChildEnvironment.person` strips for Codex. A folder account's
    /// folder goes in as `CODEX_HOME`; with no folder, Codex uses its own default folder. Returns
    /// the exit status, or 128 plus the signal number.
    public func launchAttached(home: URL? = nil) throws -> Int32 {
        if let home { try Self.requireOwnHome(home, context: context) }
        return try locator.launchAttached(spec: EngineTable.codex, arguments: [], configDir: home)
    }

    /// `codex login` for a folder account, with the terminal attached and `CODEX_HOME` set to the
    /// account's folder. Returns the exit status, or 128 plus the signal number.
    public func loginAttached(home: URL) throws -> Int32 {
        try Self.requireOwnHome(home, context: context)
        return try locator.launchAttached(
            spec: EngineTable.codex, arguments: EngineTable.CodexCommands.login, configDir: home)
    }

    /// `codex logout` for a folder account, with `CODEX_HOME` set to the account's folder and no
    /// terminal input. Its output is captured for the exit status alone.
    public func logout(home: URL, timeout: TimeInterval = 30) throws -> RunOutput {
        try Self.requireOwnHome(home, context: context)
        let exe = try locate()
        return try ChildProcess.run(
            executable: exe, program: "codex", arguments: EngineTable.CodexCommands.logout,
            environment: ChildEnvironment.person(
                spec: EngineTable.codex, context: context, configDir: home),
            workingDirectory: context.home, timeout: timeout, outputCap: 65_536,
            inheritInput: false, rawOutput: nil)
    }

    private func environment(for exe: URL, home: URL?, passProxyEnv: Bool) throws
        -> [String: String]
    {
        if let home { try Self.requireOwnHome(home, context: context) }
        return ChildEnvironment.probe(
            spec: EngineTable.codex, context: context,
            programFolder: exe.deletingLastPathComponent(), configDir: home,
            passProxyEnv: passProxyEnv)
    }

    /// The longest `codex --version` may run.
    static let versionSeconds: TimeInterval = 20

    /// `codex --version`, in a folder account's own folder when `home` names one.
    func version(home: URL? = nil, timeout: TimeInterval = versionSeconds) throws -> RunOutput {
        let exe = try locate()
        return try ChildProcess.run(
            executable: exe, program: "codex", arguments: EngineTable.CodexCommands.version,
            environment: environment(for: exe, home: home, passProxyEnv: false),
            workingDirectory: context.home, timeout: timeout, outputCap: 65_536,
            inheritInput: false, rawOutput: nil)
    }

    /// One exchange with `codex app-server`, in a folder account's own folder when `home` names
    /// one. `command` must be the engine table's app-server list with the tool's own requests and
    /// answer; any other command is refused before anything starts.
    func exchange(
        _ command: ChildCommand, home: URL? = nil, passProxyEnv: Bool, timeout: TimeInterval
    ) throws -> RunOutput {
        guard case .exchange(let program, let arguments, let requests, let responseID) = command,
            program == .codex, arguments == EngineTable.CodexCommands.appServer,
            requests == CodexWire.requests, responseID == CodexWire.rateLimitsID
        else { throw ToolError("This command is not a Codex exchange.", code: .checkFailed) }
        let exe = try locate()
        return try ChildExchange.run(
            executable: exe, program: "codex", arguments: arguments,
            environment: environment(for: exe, home: home, passProxyEnv: passProxyEnv),
            workingDirectory: context.home, requests: requests, responseID: .number(responseID),
            timeout: timeout, outputCap: 1_048_576)
    }
}
