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
    /// How the folder that holds the real target is looked at; tests swap it to hand the check
    /// the facts of a folder they cannot make.
    private let lookAtFolder: @Sendable (URL) -> FileFacts.Lookup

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
    init(
        context: ToolContext, candidates: [URL]?, program: Program = .claude,
        lookAtFolder: @escaping @Sendable (URL) -> FileFacts.Lookup = { FileFacts.look($0) }
    ) {
        self.context = context
        self.program = program
        self.lookAtFolder = lookAtFolder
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
                "The \(program.rawValue) program was not found in ~/.local/bin, /opt/homebrew/bin or /usr/local/bin. Install \(program == .claude ? "Claude Code" : program.rawValue), or link it into ~/.local/bin, then run this command again.",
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
        switch lookAtFolder(URL(fileURLWithPath: folder)) {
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
        func modeRefusal(_ fix: String?) -> ToolError {
            ToolError(Messages.programFolderRefused(shown, fix: fix), code: .checkFailed)
        }
        switch FileFacts.look(folder) {
        case .missing:
            throw modeRefusal(nil)
        case .unchecked(let stop):
            throw ToolError(uncheckedText(shown, stop, ofFolder: true), code: .checkFailed)
        case .found(let facts):
            guard facts.ownerIsUserOrRoot, !facts.writableByOthers else {
                throw modeRefusal(facts.writableByOthers ? modeFix(facts) : nil)
            }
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

    var homeIdentity: FileFacts.Identity? { programCheck.homeIdentity }

    func typed(_ path: String) -> String { programCheck.typed(path) }

    /// Runs `claude` with `arguments`. A launch failure or a missing binary throws `check_failed`.
    /// A timeout is reported in the output, with the child ended. Every call but the version
    /// check may be renewing the sign-in, so it gets `ChildProcess.signInGrace` to end after the
    /// terminate signal.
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
            environment: environment, inheritInput: false, rawOutput: nil,
            grace: arguments == EngineTable.ClaudeCommands.version
                ? ChildProcess.terminateGrace : ChildProcess.signInGrace)
    }

    /// Runs `claude setup-token` in the person's own environment with the terminal's input, and
    /// hands the child's raw output, standard output then standard error, to `rawOutput` once,
    /// before any scrubbing. Only the `Tokens` module calls it, so its unscrubbed
    /// buffer stays there. What comes back has both scrub passes applied.
    func runSetupToken(timeout: TimeInterval, rawOutput: @escaping (Data) -> Void) throws
        -> RunOutput
    {
        try execute(
            arguments: EngineTable.ClaudeCommands.setupToken, configDir: nil, timeout: timeout,
            outputCap: 1_048_576,
            passProxyEnv: false, workingDirectory: nil, environment: .person, inheritInput: true,
            rawOutput: { rawOutput($0 + $1) })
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
            try PersonsMask.around { try proc.run() }
        } catch {
            throw ToolError(
                Messages.couldNotStart(
                    spec.program.rawValue, path: exe.path, reason: error.localizedDescription),
                code: .checkFailed)
        }
        // The session runs in a group of its own, so it needs the terminal to set its mode.
        let terminal = TerminalForeground.begin(session: proc.processIdentifier)
        defer { terminal?.end() }
        let stops = terminal.map { SessionStops.begin($0) }
        defer { stops?.end() }
        // With no terminal to hand over, the keys of the person's terminal are passed on instead.
        let keys = terminal == nil ? SessionKeys.begin(session: proc.processIdentifier) : nil
        defer { keys?.end() }
        proc.waitUntilExit()
        if proc.terminationReason == .uncaughtSignal { return 128 + proc.terminationStatus }
        return proc.terminationStatus
    }

    /// What Claude Code says about `folder` for the account of `configDir` (nil is the default
    /// folder), or nil when it gives no report or `folder` no longer names the same folder after it.
    /// It starts in `folder`, loads user settings only and changes nothing.
    func trustReport(
        of folder: URL, configDir: URL?, passProxyEnv: Bool = false,
        timeout: TimeInterval = TrustForm.reportSeconds
    ) throws -> TrustReport? {
        guard let place = TrustReport.Place(folder.path) else {
            throw ToolError(
                "The folder was not found, so its trust was not read.", code: .checkFailed)
        }
        let real = URL(fileURLWithPath: place.path)
        var raw = Data()
        let output = try execute(
            arguments: EngineTable.ClaudeCommands.trustReport, configDir: configDir,
            timeout: timeout, outputCap: TrustForm.outputCap, passProxyEnv: passProxyEnv,
            workingDirectory: real, environment: .probe, inheritInput: false,
            rawOutput: { out, _ in raw = out })
        guard let found = TrustForm.report(output, raw: raw),
            TrustReport.Place(folder.path) == place
        else { return nil }
        return TrustReport(
            trusted: found.trusted, folder: real, root: found.root ?? real, place: place,
            accountHome: accountHome(configDir))
    }

    /// Has Claude Code record in the account of `configDir` the trust `report` shows in another
    /// account. A report that does not say trusted, that comes from the same account, or whose
    /// folder is no longer the one it was about, starts nothing. True means that Claude Code says it
    /// recorded the trust; only a second report for this account confirms it.
    func recordTrust(
        from report: TrustReport, configDir: URL?, passProxyEnv: Bool = false,
        timeout: TimeInterval = TrustForm.exchangeSeconds
    ) throws -> Bool {
        guard report.trusted, report.accountHome != accountHome(configDir) else {
            throw ToolError(
                "No other account reports that it trusts this folder, so no trust was recorded.",
                code: .checkFailed)
        }
        let exe = try locateToStart()
        try Self.refuseNested(exe)
        let request = try TrustForm.request(folder: report.folder)
        guard TrustReport.Place(report.place.path) == report.place else {
            throw ToolError(
                "This folder was replaced while its trust was copied, so nothing was recorded. Try again.",
                code: .checkFailed)
        }
        let output = try ChildExchange.run(
            executable: exe, program: "claude",
            arguments: EngineTable.ClaudeCommands.trustExchange,
            environment: ChildEnvironment.probe(
                context: context, programFolder: exe.deletingLastPathComponent(),
                configDir: configDir, passProxyEnv: passProxyEnv),
            workingDirectory: report.folder, requests: [request],
            responseID: .control(TrustForm.requestID), timeout: timeout,
            outputCap: TrustForm.outputCap, lineCap: TrustForm.outputCap,
            closeGrace: TrustForm.graceLeft(), graceUnanswered: true)
        return TrustForm.recorded(output)
    }

    /// The folder a child is pointed at for `configDir`; nil for the default folder, however it is
    /// written, so two names of one account compare as equal.
    private func accountHome(_ configDir: URL?) -> String? {
        ChildEnvironment.home(of: EngineTable.claude, folder: configDir, context: context)?.path
    }

    /// Eight copies of the tool above this one is far beyond any real nesting, so a check that
    /// would start `exe` below that many is a `claude` that starts the tool again.
    static let nestingLimit = 8

    /// Fails a check of the tool's own before it starts `exe` when `above` copies of the tool are
    /// already above it. The chat that `run` starts never passes here.
    static func refuseNested(
        _ exe: URL, above: Int = ConsentCaller.agentBalancersAbove()
    ) throws {
        guard above >= nestingLimit else { return }
        throw ToolError(Messages.startsAgentBalancerAgain(exe.path), code: .checkFailed)
    }

    private func execute(
        arguments: [String], configDir: URL?, timeout: TimeInterval, outputCap: Int,
        passProxyEnv: Bool, workingDirectory: URL?, environment: LaunchEnvironment,
        inheritInput: Bool, rawOutput: ((_ stdout: Data, _ stderr: Data) -> Void)?,
        grace: TimeInterval = ChildProcess.terminateGrace
    ) throws -> RunOutput {
        let exe = try locateToStart()
        try Self.refuseNested(exe)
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
            outputCap: outputCap, inheritInput: inheritInput, rawOutput: rawOutput, grace: grace)
    }
}

/// The file mask the person had when the tool started. The tool works under 077, and a session it
/// starts gets the person's mask back, so the files that session makes are as they would be
/// without the tool.
public enum PersonsMask {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var recorded: mode_t?

    /// Keeps `mask`, the one `umask` returned when the tool set its own.
    public static func record(_ mask: mode_t) {
        lock.lock()
        recorded = mask
        lock.unlock()
    }

    /// Runs `body` under the person's mask, then puts the tool's own back. With no mask recorded,
    /// as in a test that calls the runner directly, `body` runs as it is.
    static func around<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        let persons = recorded
        lock.unlock()
        guard let persons else { return try body() }
        let tool = umask(persons)
        defer { umask(tool) }
        return try body()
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

    /// A probe that exits with an unknown-option complaint is `check_failed` with fixed words;
    /// the probe never falls back to normal mode silently.
    public static func failure(for output: RunOutput) -> Issue? {
        if output.timedOut {
            return Issue(.checkFailed, .error, "Check failed: probe timed out.")
        }
        let text = output.stderr.lowercased()
        if output.status != 0
            && (text.contains("unknown option") || text.contains("unknown argument"))
        {
            let age = text.contains("--safe-mode") ? " " + Messages.claudeTooOld : ""
            return Issue(
                .checkFailed, .error, "Check failed: claude reported an unknown option.\(age)")
        }
        return nil
    }
}

/// One account's answer about one folder, as Claude Code itself gave it. Only
/// `ClaudeRunner.trustReport` makes one and nothing stores it, so `recordTrust` always follows a
/// report of the same run.
struct TrustReport: Equatable, Sendable {
    let trusted: Bool
    /// The folder that was asked about, by its real path.
    let folder: URL
    /// The folder Claude Code keeps the trust for: the main checkout of the repository, or `folder`
    /// itself outside one.
    let root: URL
    /// What `folder` named before the report started.
    fileprivate let place: Place
    /// The account folder that was asked; nil for the default one. Being private to this file, it
    /// keeps any other file from making a report.
    fileprivate let accountHome: String?

    /// The folder a path names now, by its real path, device and file number, so a link or another
    /// folder put in its place is not taken for it. Nil when the path names nothing.
    fileprivate struct Place: Equatable {
        let path: String
        let file: FileIdentity

        init?(_ path: String) {
            guard let real = FileFacts.resolve(path), let file = FileIdentity.of(path: real) else {
                return nil
            }
            self.path = real
            self.file = file
        }
    }
}

/// The two trust calls to Claude Code: the command line and the one request of the exchange, and
/// the only fields the tool reads from the answers. Claude Code documents neither call, so an
/// answer of any other shape counts as not trusted and as not recorded. The request is private to
/// this file, so only `recordTrust` can send it.
enum TrustForm {
    /// User settings only, no MCP server, no saved session and, with safe mode, no hook, skill or
    /// plugin. The safety scan allows the safe-mode flag in this file, which is why the list is here
    /// and not in the engine table.
    static let arguments = [
        "-p", "--output-format", "stream-json", "--input-format", "stream-json", "--verbose",
        "--setting-sources", "user", "--strict-mcp-config", "--no-session-persistence",
        "--safe-mode",
    ]

    /// The longest one report may take. Claude Code answers in less than a second.
    static let reportSeconds: TimeInterval = 5
    /// The longest the exchange may wait for its answer, which comes within a second or two.
    static let exchangeSeconds: TimeInterval = 10
    /// The longest a whole carry may take, every report and the exchange together. The caller holds
    /// it to that with `ChildDeadline`.
    static let carrySeconds: TimeInterval = 20
    /// The least time Claude Code gets to end by itself once the exchange has closed its input.
    static let closeGrace: TimeInterval = 2
    /// The least time that has to be left for an exchange to start, so that one which starts late is
    /// not stopped while Claude Code saves a renewed sign-in.
    static let leastExchangeSeconds: TimeInterval = 5

    /// How long Claude Code may take to end by itself once its input is closed, whether it answered or
    /// not: all that is left of the carry. It can still be renewing the account's sign-in then, and
    /// one that is killed before it saved the new one can leave the account signed out.
    static func graceLeft(now: Date = Date()) -> TimeInterval {
        max(closeGrace, ChildDeadline.allowed(carrySeconds, now: now))
    }

    /// The answer is one line that also describes the account and its models, so a line may be as
    /// long as the whole output.
    static let outputCap = 1_048_576

    fileprivate static let requestID = "trust"

    /// The only line the exchange sends. It holds no prompt, so no model is called. It names the
    /// folder and never the main checkout: Claude Code finds the checkout itself, and records a
    /// repository that covers the home folder only when a request names that repository.
    fileprivate static func request(folder: URL) throws -> Data {
        try JSONSerialization.data(
            withJSONObject: [
                "type": "control_request", "request_id": requestID,
                "request": [
                    "subtype": "initialize",
                    "workspaceTrust": ["accepted": true, "directory": folder.path],
                ],
            ], options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private struct Report: Decodable {
        let trusted: Bool
        let root: String?
    }

    /// The trusted value and the repository's main checkout, nil outside a repository. The scrubber
    /// replaces a long folder name, so both come from `raw`, the standard output as it was captured.
    /// Only standard output counts, so a line on standard error is never a report, and a note there
    /// does not hide one. The scrubber keeps every line break. The last line that is a report
    /// counts, as it does for Claude Code's own editor extension. A run that says trusted and then
    /// fails contradicts itself, so it gives no report.
    static func report(_ output: RunOutput, raw: Data) -> (trusted: Bool, root: URL?)? {
        guard !output.timedOut, !output.truncated else { return nil }
        let reports = raw.split(separator: 10, omittingEmptySubsequences: false)
            .compactMap {
                try? BoundedJSON.decode(Report.self, from: Data($0), using: JSONDecoder())
            }
        guard let last = reports.last, output.status == 0 || !last.trusted else { return nil }
        if let root = last.root, !root.hasPrefix("/") { return nil }
        return (last.trusted, last.root.map { URL(fileURLWithPath: $0) })
    }

    private struct Answer: Decodable {
        struct Response: Decodable {
            let subtype: String
            let response: Payload?
        }
        struct Payload: Decodable {
            let recorded: Bool?
            enum CodingKeys: String, CodingKey { case recorded = "workspace_trust_recorded" }
        }
        let response: Response
    }

    /// Whether the answer the exchange kept says that the trust is recorded.
    fileprivate static func recorded(_ output: RunOutput) -> Bool {
        guard !output.timedOut,
            let answer = try? BoundedJSON.decode(
                Answer.self, from: Data(output.stdout.utf8), using: JSONDecoder())
        else { return false }
        return answer.response.subtype == "success" && answer.response.response?.recorded == true
    }
}
