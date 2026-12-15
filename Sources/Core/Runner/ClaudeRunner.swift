import Foundation

public enum LaunchEnvironment: Sendable {
    case probe
    case person
}

/// Starts `claude` and nothing else. A `Process` with an argument array, never a shell.
public struct ClaudeRunner: Sendable {
    public let context: ToolContext
    private let candidates: [URL]
    /// The program whose fixed folders the lookup walks; `claude` unless a reader of another
    /// engine asks for its own.
    private let program: Program

    public init(context: ToolContext) {
        self.init(context: context, candidates: nil)
    }

    /// The same lookup and the same tests of a binary, for the program of another engine.
    init(context: ToolContext, program: Program) {
        self.init(context: context, candidates: nil, program: program)
    }

    /// The lookup of `program`, for a reader of another engine.
    static func locating(
        _ program: Program, context: ToolContext, candidates: [URL]? = nil
    ) -> ClaudeRunner {
        Self(context: context, candidates: candidates, program: program)
    }

    /// `candidates` exists for tests that need a tree with no `claude` in it. Production code
    /// always uses the fixed list.
    init(context: ToolContext, candidates: [URL]?, program: Program = .claude) {
        self.context = context
        self.program = program
        self.candidates = candidates ?? ProgramCheck(context: context, program: program).searchPaths
    }

    /// The program paths this lookup walks, in order.
    var searched: [URL] { candidates }

    /// The first candidate that exists. It is used by the path found there, not by its real
    /// target. A candidate whose real target is not owned by the user or root, is writable by
    /// group or others, has an access list that lets another user or group change it or that
    /// cannot be read, or cannot be checked at all, is refused. The parent folder gets the same
    /// tests only for `~/.local/bin`, and the folder that holds the real target gets them unless
    /// it is one of Homebrew's bin folders.
    public func locate() throws -> URL {
        guard let found = try firstTrusted() else {
            throw ToolError(
                "The \(program.rawValue) program was not found in ~/.local/bin, /opt/homebrew/bin or /usr/local/bin.",
                code: .checkFailed)
        }
        return found
    }

    /// The binary a start runs. Only `claude` and `codex` start here: `agy` starts only through its
    /// own runner, with the table's reads, so a lookup of it here never starts it.
    private func locateToStart() throws -> URL {
        guard program == .claude || program == .codex else {
            throw ToolError("This runner does not start \(program.rawValue).", code: .checkFailed)
        }
        return try locate()
    }

    /// Throws the refusal `locate` gives the binary it finds, so a command that only hands out a
    /// line that starts `claude`, as `pick` does, refuses what every command that starts it
    /// refuses. When no binary is found it throws nothing, since no binary is refused.
    public func checkFound() throws {
        _ = try firstTrusted()
    }

    /// The first candidate that exists and passes the tests, nil when none exists; the first one
    /// that exists and fails throws its refusal.
    private func firstTrusted() throws -> URL? {
        let localBin = context.home.appendingPathComponent(".local/bin").standardizedFileURL.path
        for candidate in candidates {
            let shown = context.display(candidate)
            let folder = candidate.deletingLastPathComponent()
            let inLocalBin = folder.standardizedFileURL.path == localBin
            // A folder that cannot be checked also keeps what it holds from being checked.
            let found = try lookUpProgram(candidate, shown: shown) {
                if inLocalBin { try checkLocalBin(folder, shown: shown) }
            }
            guard let facts = found else { continue }
            if inLocalBin { try checkLocalBin(folder, shown: shown) }
            try checkTargetFolder(facts, shown: shown)
            return candidate
        }
        return nil
    }

    /// What a look at the program at `candidate` finds, by the test every program lookup shares.
    func lookUpProgram(_ candidate: URL, shown: String, first: () throws -> Void = {}) throws
        -> FileFacts?
    {
        try programCheck.lookUpProgram(candidate, shown: shown, first: first)
    }

    /// Refuses the binary found at `shown`, whose real target `target` describes, when the folder
    /// that holds that file is not owned by the user or root, is writable by group or others, or
    /// has an access list that lets another user or group change it or that cannot be read or
    /// checked: whoever can change that folder can put another program in the real target's
    /// place. A real target that sits in one of Homebrew's bin folders leaves that folder unjudged.
    private func checkTargetFolder(_ target: FileFacts, shown: String) throws {
        let folder = (target.realPath as NSString).deletingLastPathComponent
        guard !homebrewFolders.contains(folder) else { return }
        let what = "its real target's folder `\(typed(folder))`"
        switch FileFacts.look(URL(fileURLWithPath: folder)) {
        case .missing:
            throw ToolError(
                uncheckedText(shown, .unknown(path: folder), what: what), code: .checkFailed)
        case .unchecked(let stop):
            throw ToolError(uncheckedText(shown, stop, what: what), code: .checkFailed)
        case .found(let facts):
            guard facts.ownerIsUserOrRoot, !facts.writableByOthers else {
                throw ToolError(
                    Messages.programTargetFolderRefused(
                        shown, typed(facts.realPath), fix: modeFix(facts)),
                    code: .checkFailed)
            }
            guard !facts.listLetsOthersChange else {
                throw ToolError(
                    Messages.programTargetFolderSharedByAccessList(
                        shown, typed(facts.realPath), fix: clearFix(facts)),
                    code: .checkFailed)
            }
        }
    }

    /// Homebrew's bin folders, the folders of the candidates other than `~/.local/bin`, as
    /// written and as their real paths. They are group-writable on a standard install, so
    /// judging them would refuse every Homebrew binary.
    private var homebrewFolders: Set<String> {
        let localBin = context.home.appendingPathComponent(".local/bin").standardizedFileURL.path
        var folders = Set<String>()
        for candidate in candidates {
            let folder = candidate.deletingLastPathComponent().standardizedFileURL.path
            guard folder != localBin else { continue }
            folders.insert(folder)
            if let resolved = realpath(folder, nil) {
                folders.insert(String(cString: resolved))
                free(resolved)
            }
        }
        return folders
    }

    /// Refuses `~/.local/bin`, which holds the binary found at `shown`, when its real folder is
    /// not owned by the user or root, is writable by group or others, or has an access list that
    /// lets another user or group change it or that cannot be read or checked.
    private func checkLocalBin(_ folder: URL, shown: String) throws {
        let modeRefusal = ToolError(
            "Refused \(shown): its folder must be owned by you or root and not writable by others.",
            code: .checkFailed)
        switch FileFacts.look(folder) {
        case .missing:
            throw modeRefusal
        case .unchecked(let stop):
            throw ToolError(uncheckedText(shown, stop, ofFolder: true), code: .checkFailed)
        case .found(let facts):
            guard facts.ownerIsUserOrRoot, !facts.writableByOthers else { throw modeRefusal }
            guard !facts.listLetsOthersChange else {
                throw ToolError(
                    Messages.programFolderSharedByAccessList(shown, fix: clearFix(facts)),
                    code: .checkFailed)
            }
        }
    }

    /// The test of a binary and its fix sentences, which the runner's own names below forward to.
    var programCheck: ProgramCheck { ProgramCheck(context: context, program: program) }

    func clearFix(_ facts: FileFacts) -> String { programCheck.clearFix(facts) }

    func modeFix(_ facts: FileFacts) -> String? { programCheck.modeFix(facts) }

    func clearSentence(
        _ path: String, _ identity: FileFacts.Identity?, ownerIsUser: Bool, unlocking: [String]
    ) -> String {
        programCheck.clearSentence(path, identity, ownerIsUser: ownerIsUser, unlocking: unlocking)
    }

    func uncheckedText(_ shown: String, _ stop: FileFacts.Stop, ofFolder: Bool) -> String {
        programCheck.uncheckedText(shown, stop, ofFolder: ofFolder)
    }

    func uncheckedText(_ shown: String, _ stop: FileFacts.Stop, what: String) -> String {
        programCheck.uncheckedText(shown, stop, what: what)
    }

    func clearCommand(_ path: String, ownerIsUser: Bool) -> String {
        programCheck.clearCommand(path, ownerIsUser: ownerIsUser)
    }

    var homeIdentity: FileFacts.Identity? { programCheck.homeIdentity }

    func typed(_ path: String) -> String { programCheck.typed(path) }

    /// Runs `claude` with `arguments`. A launch failure or a missing binary throws `check_failed`.
    /// A timeout is reported in the output, with the child ended.
    public func run(
        arguments: [String],
        configDir: URL? = nil,
        timeout: TimeInterval = 60,
        outputCap: Int = 1_048_576,
        passProxyEnv: Bool = false,
        workingDirectory: URL? = nil,
        environment: LaunchEnvironment = .probe
    ) throws -> RunOutput {
        try execute(
            arguments: arguments, configDir: configDir, timeout: timeout, outputCap: outputCap,
            passProxyEnv: passProxyEnv, workingDirectory: workingDirectory,
            environment: environment, inheritInput: false, rawOutput: nil)
    }

    /// Runs `claude setup-token` in the person's own environment with the terminal's input, and
    /// hands the child's raw output, standard output then standard error, to `rawOutput` once,
    /// before any scrubbing. Only the `Tokens` module calls it, so the one unscrubbed
    /// buffer stays there. What comes back has both scrub passes applied.
    func runSetupToken(timeout: TimeInterval, rawOutput: @escaping (Data) -> Void) throws
        -> RunOutput
    {
        try execute(
            arguments: EngineTable.ClaudeCommands.setupToken, configDir: nil, timeout: timeout,
            outputCap: 1_048_576,
            passProxyEnv: false, workingDirectory: nil, environment: .person, inheritInput: true,
            rawOutput: rawOutput)
    }

    /// Starts `claude` for a person with the terminal attached: standard input, output and error
    /// are the caller's own, the environment is the person's minus the protected group, and the
    /// arguments are passed as an array. Returns the child's exit status, or 128 plus the signal
    /// number when a signal ended it. A folder account's folder goes in as `CLAUDE_CONFIG_DIR`.
    /// When standard input is a terminal and the tool is its foreground job, the session holds the
    /// terminal while it runs, and the tool takes it back before it returns (`TerminalForeground`).
    public func launchAttached(arguments: [String], configDir: URL? = nil) throws -> Int32 {
        try launchAttached(spec: EngineTable.claude, arguments: arguments, configDir: configDir)
    }

    /// The same start for the program of `spec`, found by this runner's own lookup.
    func launchAttached(spec: EngineSpec, arguments: [String], configDir: URL?) throws -> Int32 {
        let exe = try locateToStart()
        let proc = Process()
        proc.executableURL = exe
        proc.arguments = arguments
        proc.environment = ChildEnvironment.person(
            spec: spec, context: context, configDir: configDir)
        // Left unset, the three standard streams are the caller's own.
        do {
            try proc.run()
        } catch {
            throw ToolError("Could not start \(spec.program.rawValue).", code: .checkFailed)
        }
        // The session runs in a group of its own, so it needs the terminal to set its mode.
        let terminal = TerminalForeground.begin(session: proc.processIdentifier)
        defer { terminal?.end() }
        proc.waitUntilExit()
        if proc.terminationReason == .uncaughtSignal { return 128 + proc.terminationStatus }
        return proc.terminationStatus
    }

    private func execute(
        arguments: [String], configDir: URL?, timeout: TimeInterval, outputCap: Int,
        passProxyEnv: Bool, workingDirectory: URL?, environment: LaunchEnvironment,
        inheritInput: Bool, rawOutput: ((Data) -> Void)?
    ) throws -> RunOutput {
        let exe = try locateToStart()
        let env: [String: String]
        switch environment {
        case .probe:
            env = ChildEnvironment.probe(
                spec: EngineTable.claude, context: context,
                programFolder: exe.deletingLastPathComponent(), configDir: configDir,
                passProxyEnv: passProxyEnv)
        case .person:
            env = ChildEnvironment.person(
                spec: EngineTable.claude, context: context, configDir: configDir)
        }
        return try ChildProcess.run(
            executable: exe, program: "claude", arguments: arguments, environment: env,
            workingDirectory: workingDirectory ?? context.home, timeout: timeout,
            outputCap: outputCap, inheritInput: inheritInput, rawOutput: rawOutput)
    }
}

/// The probe command line of docs/ARCHITECTURE.md section 6.2, kept in one place so the safe-mode
/// rule has one home.
public enum ProbeForm {
    /// The model name a Fable probe passes to `--model`.
    public static let fableModel = "fable"

    /// One probe's arguments at `config`, plain or Fable, with the kind's `extra` arguments last.
    public static func arguments(fable: Bool, config: Config, extra: [String]) -> [String] {
        let safeMode = config.probe.safeMode
        guard fable else { return arguments(safeMode: safeMode) + extra }
        let budget = String(format: "%.2f", config.fable.probeBudgetUsd)
        return arguments(model: fableModel, budgetUsd: budget, safeMode: safeMode) + extra
    }

    public static func arguments(
        model: String = "haiku", budgetUsd: String = "0.05", safeMode: Bool
    )
        -> [String]
    {
        var args = [
            "-p", "Reply with the single word OK.", "--model", model, "--tools", "",
            "--disallowedTools", "mcp__*", "--strict-mcp-config", "--max-turns", "1",
            "--no-session-persistence", "--max-budget-usd", budgetUsd, "--output-format",
            "stream-json", "--verbose",
        ]
        if safeMode { args.append("--safe-mode") }
        return args
    }

    /// A probe that exits with an unknown-option complaint is `check_failed` with scrubbed text;
    /// the probe never falls back to normal mode silently.
    public static func failure(for output: RunOutput) -> Issue? {
        if output.timedOut {
            return Issue(.checkFailed, .error, "Check failed: probe timed out.")
        }
        let text = output.stderr.lowercased()
        if output.status != 0
            && (text.contains("unknown option") || text.contains("unknown argument"))
        {
            let shown = String(output.stderr.prefix(200)).trimmingCharacters(
                in: .whitespacesAndNewlines)
            return Issue(.checkFailed, .error, "Check failed: \(shown)")
        }
        return nil
    }
}
