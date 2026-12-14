import Foundation

/// Claude Code on the provider layer. It wraps `ProbeForm` and `ProbeReader`, which stay as they
/// are, so a probe's arguments, its reading and its refusals are the bytes they have always been.
public struct ClaudeProvider: Provider {
    public let context: ToolContext
    /// The settings the probe form needs; nil for a provider that only names its engine.
    public let config: Config?
    /// The launch file a recipe carries, set once the pick has made it.
    public let launchFile: URL?

    public init(context: ToolContext, config: Config? = nil, launchFile: URL? = nil) {
        self.context = context
        self.config = config
        self.launchFile = launchFile
    }

    public var spec: EngineSpec { EngineTable.claude }

    /// The same provider holding the launch file a pick made.
    public func with(launchFile: URL) -> ClaudeProvider {
        ClaudeProvider(context: context, config: config, launchFile: launchFile)
    }

    // MARK: Reading

    /// One probe's arguments, plain or Fable, with the kind's `extra` arguments last.
    public func probeArguments(fable: Bool, config: Config, extra: [String]) -> [String] {
        ProbeForm.arguments(fable: fable, config: config, extra: extra)
    }

    /// The plain probe of `account`; nil without a config or for a kind this version does not probe.
    public func readCommand(for account: Account) -> ChildCommand? {
        guard let config, let probe = try? probeContext(for: account) else { return nil }
        return .run(
            spec.program,
            arguments: probeArguments(fable: false, config: config, extra: probe.extraArguments))
    }

    /// How `account` is probed, by kind. A kind this version does not probe throws.
    public func probeContext(for account: Account) throws -> ProbeContext {
        try AccountKinds.probeContext(for: account, context: context)
    }

    /// What a probe's output says: a refusal of the probe form, else the reading or the first
    /// failure, with the child's own error text added to a plain failure of a non-zero exit.
    public func probeResult(_ output: RunOutput, readAt: Date) -> ProbeReadResult {
        if let issue = ProbeForm.failure(for: output) { return .failed(issue) }
        let parsed = ProbeReader.parse(
            output.stdout, readAt: Date(timeIntervalSince1970: floor(readAt.timeIntervalSince1970)))
        if case .failed(var issue) = parsed, output.status != 0, issue.code == .checkFailed {
            let shown = Display.safe(String(output.stderr.prefix(200)))
            if !shown.isEmpty {
                issue = Issue(.checkFailed, .error, issue.text + " " + shown)
                return .failed(issue)
            }
        }
        return parsed
    }

    public func parse(_ output: RunOutput, for account: Account, now: Date) -> ReadOutcome {
        switch probeResult(output, readAt: now) {
        case .reading(let reading):
            return .reading(reading)
        case .failed(let issue):
            if output.timedOut { return .unavailable(.timeout) }
            switch issue.code {
            case .loginRejected: return .unavailable(.signedOut)
            default: return .unavailable(.vendorChanged(field: "probe"))
            }
        }
    }

    public func health(from outcome: ReadOutcome) -> SignInHealth {
        switch outcome {
        case .reading: return .ok
        case .unavailable(.signedOut): return .signedOut
        case .unavailable: return .unknown
        }
    }

    // MARK: Launching

    /// The account's own folder: the one place `CLAUDE_CONFIG_DIR` points for a folder account.
    public func homeFolder(of account: Account) -> URL? {
        guard account.kind == Kind.folder else { return nil }
        return try? FolderPaths.configDir(context: context, label: account.label)
    }

    /// Exactly one `--settings <launch file>`, the account's folder as its only home variable,
    /// and the names a launcher removes.
    public func recipe(for account: Account, caller: CallerSettings?) throws -> LaunchRecipe {
        guard let launchFile else {
            throw ToolError("A launch file is needed to make a recipe.")
        }
        var environment: [String: String] = [:]
        if let name = spec.homeVariable, let dir = homeFolder(of: account) {
            environment[name] = dir.path
        }
        return LaunchRecipe(
            program: spec.program, arguments: ["--settings", launchFile.path],
            environment: environment,
            unsetNames: Recipe.unsetNames(env: environment, ambient: context.ambient))
    }
}
