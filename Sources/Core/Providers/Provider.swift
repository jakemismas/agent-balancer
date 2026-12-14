import Foundation

/// Why an engine gave no reading.
public enum Unavailable: Equatable, Sendable {
    case notInstalled, signedOut, timeout, personOnly
    case versionUntested(String)
    /// The engine has no tested version window yet, so nothing was started.
    case noTestedVersion
    /// A field was missing, mistyped or out of range; it is never read as 0.
    case vendorChanged(field: String)
}

public enum ReadOutcome: Equatable, Sendable {
    case reading(Reading)
    case unavailable(Unavailable)
}

/// What an engine's own check says of an account's sign-in. `unknown` never counts as `ok`.
public enum SignInHealth: Equatable, Sendable {
    case ok, signedOut, unknown
}

/// A child process the Runner starts for a read.
public enum ChildCommand: Equatable, Sendable {
    case run(Program, arguments: [String])
    case exchange(Program, arguments: [String], requests: [Data], responseID: Int)
}

/// What a launch needs: the program, its arguments and the environment it gets.
public struct LaunchRecipe: Equatable, Sendable {
    public var program: Program
    /// `claude`: exactly one `--settings <file>`; every other engine: none.
    public var arguments: [String]
    /// The allowlist plus at most this engine's home variable.
    public var environment: [String: String]
    public var unsetNames: [String]

    public init(
        program: Program, arguments: [String], environment: [String: String],
        unsetNames: [String]
    ) {
        self.program = program
        self.arguments = arguments
        self.environment = environment
        self.unsetNames = unsetNames
    }
}

/// One engine's reader and launcher. The pick and the status use it for an engine other than
/// `claude`, whose own flow does not go through it yet.
public protocol Provider: Sendable {
    var spec: EngineSpec { get }
    func readCommand(for account: Account) -> ChildCommand?
    /// Pure. Unknown vendor keys are ignored and every field outside the engine's contract is
    /// dropped.
    func parse(_ output: RunOutput, for account: Account, now: Date) -> ReadOutcome
    func health(from outcome: ReadOutcome) -> SignInHealth
    func recipe(for account: Account, caller: CallerSettings?) throws -> LaunchRecipe
    /// The same provider for the data folder of `context`, which holds the folder of an account
    /// kind that has its own. A provider that names no such folder returns itself.
    func bound(to context: ToolContext) -> any Provider
    /// The stored reading as a pick and a status judge it for `account`. An engine that reports
    /// its limits per model group puts the windows of one group in `windows`; the others return
    /// the reading as it is.
    func judged(_ reading: Reading, for account: Account) -> Reading
}

extension Provider {
    public func bound(to context: ToolContext) -> any Provider { self }

    public func judged(_ reading: Reading, for account: Account) -> Reading { reading }
}
