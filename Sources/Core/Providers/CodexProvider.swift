import Foundation

/// Codex on the provider layer: usage comes from `codex app-server` over standard input and output,
/// for the login account in the vendor's default home and for a folder account in the folder the
/// tool made for it. The tool never writes the vendor's home and never asks the program to refresh
/// a sign-in.
public struct CodexProvider: Provider {
    /// The data folder that holds a folder account's own folder; nil for a provider that only
    /// reads, which can make a recipe for the login account alone.
    public let context: ToolContext?

    public init(context: ToolContext? = nil) {
        self.context = context
    }

    public var spec: EngineSpec { EngineTable.codex }

    public func bound(to context: ToolContext) -> any Provider { CodexProvider(context: context) }

    /// One exchange with the app server, for a login or a folder account; the runner sets a folder
    /// account's own folder as `CODEX_HOME`. A token account has no read.
    public func readCommand(for account: Account) -> ChildCommand? {
        guard account.kind == Kind.login || account.kind == Kind.folder else { return nil }
        return .exchange(
            spec.program, arguments: EngineTable.CodexCommands.appServer,
            requests: CodexWire.requests, responseID: CodexWire.rateLimitsID)
    }

    public func parse(_ output: RunOutput, for account: Account, now: Date) -> ReadOutcome {
        let outcome = CodexContract.read(output, now: now)
        // A program that ends with an error before it answers gets its exit status and a step. Its
        // own output is never repeated.
        if case .unavailable(.vendorChanged(field: "initialize")) = outcome, !output.timedOut,
            output.status != 0
        {
            return .unavailable(
                .vendorChanged(
                    field:
                        "initialize (codex ended with exit status \(output.status) before it answered; run `codex` in your own terminal to see why)"
                ))
        }
        return outcome
    }

    public func health(from outcome: ReadOutcome) -> SignInHealth {
        switch outcome {
        case .reading: return .ok
        case .unavailable(.signedOut): return .signedOut
        case .unavailable: return .unknown
        }
    }

    /// The program with no arguments and no credential. A login account uses the vendor's default
    /// home, so no home variable is set. A folder account gets `CODEX_HOME` set to its own folder,
    /// which must be usable now; a recipe for it never leaves the variable out, since the program
    /// would then use the default home.
    public func recipe(for account: Account, caller: CallerSettings?) throws -> LaunchRecipe {
        var environment: [String: String] = [:]
        switch account.kind {
        case Kind.login:
            break
        case Kind.folder:
            guard let context else {
                throw ToolError("A recipe for a Codex folder account needs its data folder.")
            }
            let folder = try CodexFolder.usableHome(context: context, label: account.label)
            guard let home = ChildEnvironment.home(of: spec, folder: folder, context: context)
            else { throw ToolError(CodexRunner.defaultHomeRefusal, code: .checkFailed) }
            environment[home.name] = home.path
        default:
            throw ToolError("A Codex account must be a login or folder account.")
        }
        return LaunchRecipe(
            program: spec.program, arguments: [], environment: environment,
            unsetNames: EnginePick.unsetNames(spec: spec, environment: environment))
    }
}
