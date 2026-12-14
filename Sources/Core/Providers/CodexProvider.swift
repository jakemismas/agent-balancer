import Foundation

/// Codex on the provider layer: usage comes from `codex app-server` over standard input and output,
/// for the login account in the vendor's default home. The tool never writes that home and never
/// asks the program to refresh a sign-in.
public struct CodexProvider: Provider {
    public init() {}

    public var spec: EngineSpec { EngineTable.codex }

    /// One exchange with the app server. A kind other than a login has no read in this version.
    public func readCommand(for account: Account) -> ChildCommand? {
        guard account.kind == Kind.login else { return nil }
        return .exchange(
            spec.program, arguments: EngineTable.CodexCommands.appServer,
            requests: CodexWire.requests, responseID: CodexWire.rateLimitsID)
    }

    public func parse(_ output: RunOutput, for account: Account, now: Date) -> ReadOutcome {
        CodexContract.read(output, now: now)
    }

    public func health(from outcome: ReadOutcome) -> SignInHealth {
        switch outcome {
        case .reading: return .ok
        case .unavailable(.signedOut): return .signedOut
        case .unavailable: return .unknown
        }
    }

    /// The program with no arguments and no environment of its own: a login account uses the
    /// vendor's default home, so no home variable is set, and no credential travels.
    public func recipe(for account: Account, caller: CallerSettings?) throws -> LaunchRecipe {
        guard account.kind == Kind.login else {
            throw ToolError("A Codex account must be a login account in this version.")
        }
        return LaunchRecipe(
            program: spec.program, arguments: [], environment: [:],
            unsetNames: EnginePick.unsetNames(spec: spec, environment: [:]))
    }
}
