import Foundation

/// The pick across engines (docs/ARCHITECTURE.md section 4A.5). Each engine is judged by today's
/// `Picker` rules over its own accounts; the engines' best accounts are then ordered by what
/// every vendor reports the same way, the time of the weekly reset. A percent of one vendor's
/// week says nothing about another's, so no percent is compared across engines. The functions
/// here read no file, start no process and ask no clock.
public enum EnginePick {
    /// The seven names of the child-environment rule. `ChildEnvironment` says which of them each
    /// engine's child loses; with its switch set, every child loses all seven.
    public static let protectedNames = [
        "CLAUDE_CONFIG_DIR", "CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY", "GEMINI_API_KEY",
        "GOOGLE_API_KEY", "XAI_API_KEY",
    ]

    /// The best account of one engine and what ranks it against the others.
    public struct Contender: Equatable, Sendable {
        public var engine: String
        public var label: String
        public var rank: PickRank
        public var reason: String

        public init(engine: String, label: String, rank: PickRank, reason: String) {
            self.engine = engine
            self.label = label
            self.rank = rank
            self.reason = reason
        }
    }

    /// One engine's verdict on its accounts.
    public struct Evaluation: Equatable, Sendable {
        public var contender: Contender?
        /// One entry per account, in config order, each carrying its engine.
        public var candidates: [CandidateResult]
    }

    // MARK: One engine

    /// The accounts of `spec`'s engine judged by the picker's rules. `readings` holds each
    /// account's stored reading; nothing here refreshes one. `health` is the engine's own word on
    /// an account's sign-in. A reading `config.picker` calls stale, one past a reset, one without
    /// a weekly window and one that came from a vendor version outside the tested window leave
    /// the account out. `folderRefusals` holds, by label, why a folder account's folder cannot be
    /// used now, as its caller found it.
    public static func evaluate(
        spec: EngineSpec, accounts: [Account], readings: [String: Reading], config: Config,
        exclude: [String] = [], ambient: [String: String] = [:], caller: PickCaller = .typed,
        hasProvider: Bool = true, programRefusal: String? = nil,
        folderRefusals: [String: String] = [:],
        health: (Account, Reading?) -> SignInHealth,
        openLeases: [String: Int], now: Date
    ) -> Evaluation {
        // A pick starts no program for these accounts, so a reading may be as old as the engine's
        // own read interval allows. An engine read only on a click keeps the picker's limit.
        let maxAge: Int? =
            spec.readPolicy == .personOnly
            ? nil : spec.pickAgeMinutes(readingMaxMinutes: config.picker.maxReadingAgeMinutes)
        let inputs = accounts.map { account -> PickInput in
            let reading = readings[account.label]
            let skip = skipReason(
                spec: spec, account: account, reading: reading, exclude: exclude,
                ambient: ambient, caller: caller, hasProvider: hasProvider,
                programRefusal: programRefusal, folderRefusal: folderRefusals[account.label],
                health: hasProvider ? health(account, reading) : .unknown, now: now)
            return PickInput(
                account: account, reading: reading, skip: skip, maxAgeMinutes: maxAge)
        }
        let decision = Picker.decide(
            inputs: inputs, config: config, model: .other, openLeases: openLeases, now: now)
        let candidates = decision.candidates.map {
            CandidateResult(
                label: $0.label, eligible: $0.eligible, reason: $0.reason, engine: spec.engine)
        }
        guard let index = decision.chosen, let rank = decision.rank else {
            return Evaluation(contender: nil, candidates: candidates)
        }
        return Evaluation(
            contender: Contender(
                engine: spec.engine, label: accounts[index].label, rank: rank,
                reason: decision.reason),
            candidates: candidates)
    }

    /// Why an account of another engine is left out before the picker's own rules, or nil.
    static func skipReason(
        spec: EngineSpec, account: Account, reading: Reading?, exclude: [String],
        ambient: [String: String], caller: PickCaller, hasProvider: Bool,
        programRefusal: String? = nil, folderRefusal: String? = nil, health: SignInHealth,
        now: Date
    ) -> String? {
        if exclude.contains(account.label) { return "excluded by caller" }
        if account.role == Role.main {
            return
                "An account of this engine cannot be the main account. Run `agent-balancer config clear-main \(Display.safe(account.label))`."
        }
        guard hasProvider else { return "no reader for this engine in this version" }
        // A program that is missing or refused could not run the recipe.
        if let programRefusal { return programRefusal }
        guard spec.kinds.contains(account.kind) else {
            return "this account kind is not available for this engine"
        }
        // A folder that cannot be used now gives no recipe, as a Claude Code folder that fails
        // its checks gives none, so the account is left out and another may win.
        if let folderRefusal { return folderRefusal }
        if caller == .typed,
            let name = ChildEnvironment.typedRefusedNames(for: spec).first(where: {
                ambient[$0] != nil
            })
        {
            return
                "\(name) is set in this shell and changes what this engine reads, so no line is given."
        }
        // With no reading the picker says so itself, and nothing is trusted.
        guard let reading else { return nil }
        switch health {
        case .ok: break
        case .signedOut: return "signed out"
        case .unknown: return "sign-in not confirmed"
        }
        guard let window = spec.testedVersions else {
            return "no tested version window is recorded for this engine"
        }
        guard let text = reading.vendorVersion, let version = VendorVersion(text) else {
            return "the program version of the reading is unknown, run `agent-balancer doctor`"
        }
        guard window.contains(version) else {
            return "the program version is outside the tested window, run `agent-balancer doctor`"
        }
        // The vendor says ordinary use is closed, so the account counts as limited.
        if reading.allowed == false {
            return "Limited until \(Picker.shortTime(reading.sevenDay?.resetsAt, now: now))."
        }
        return nil
    }

    // MARK: Across engines

    /// True when `a` leads `b`: 5-hour use known first, then the sooner expiry to the minute,
    /// then the earlier place in the person's list for the task. Two contenders of one engine
    /// never reach here: the picker already ordered them by room and config order.
    public static func leads(_ a: Contender, _ b: Contender, order: [String]) -> Bool {
        if a.rank.fiveHourKnown != b.rank.fiveHourKnown { return a.rank.fiveHourKnown }
        if a.rank.expiryMinute != b.rank.expiryMinute {
            return a.rank.expiryMinute < b.rank.expiryMinute
        }
        return place(a.engine, in: order) < place(b.engine, in: order)
    }

    /// The contender that leads all the others, or nil for none.
    public static func choose(_ contenders: [Contender], order: [String]) -> Contender? {
        contenders.min { leads($0, $1, order: order) }
    }

    private static func place(_ engine: String, in order: [String]) -> Int {
        order.firstIndex(of: engine) ?? Int.max
    }

    // MARK: Recipe

    /// The names a launcher removes for `spec`'s program: the names its child loses by the table
    /// of `ChildEnvironment`, less the one the recipe sets.
    static func unsetNames(
        spec: EngineSpec, environment: [String: String],
        stripAll: Bool = ChildEnvironment.stripsEveryListedName
    ) -> [String] {
        ChildEnvironment.strippedNames(for: spec, stripAll: stripAll).filter {
            environment[$0] == nil
        }
    }

    /// What a typed line for a recipe of another engine sets before its program: the engine's
    /// home variable, as a Claude Code folder account's line sets its own, or nothing when the
    /// recipe sets none. A line without it would start the vendor's default account. The folder
    /// must pass the pattern a typed line allows.
    static func homeAssignment(recipe: LaunchRecipe, spec: EngineSpec) throws -> String {
        guard let name = spec.homeVariable, let path = recipe.environment[name] else { return "" }
        guard FolderPaths.isValidPath(path) else {
            throw ToolError("The account folder path cannot be written safely into a command line.")
        }
        return "\(name)='\(path)' "
    }

    /// A recipe for another engine carries no `--settings`, no credential, and at most this
    /// engine's own home variable. Anything else is refused, so nothing is written for it.
    public static func checkRecipe(_ recipe: LaunchRecipe, spec: EngineSpec) throws {
        guard recipe.program == spec.program else {
            throw ToolError("The recipe of this engine names another program.")
        }
        guard !recipe.arguments.contains("--settings") else {
            throw ToolError("A recipe for this engine cannot carry a settings file.")
        }
        let allowed = Set([spec.homeVariable].compactMap { $0 })
        guard Set(recipe.environment.keys).isSubset(of: allowed) else {
            throw ToolError("A recipe for this engine may set only its own home variable.")
        }
    }
}
