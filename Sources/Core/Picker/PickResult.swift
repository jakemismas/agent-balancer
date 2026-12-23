import Foundation

/// One account's line in a pick answer.
public struct CandidateResult: Codable, Equatable, Sendable {
    public var label: String
    public var eligible: Bool
    public var reason: String
    /// The account's engine. Only an answer of schema 2 carries it.
    public var engine: String?

    public init(label: String, eligible: Bool, reason: String, engine: String? = nil) {
        self.label = label
        self.eligible = eligible
        self.reason = reason
        self.engine = engine
    }
}

/// How a caller applies a recipe (docs/ARCHITECTURE.md section 4A.2).
public enum PickCaller: String, Sendable {
    case typed
    case launcher
}

/// The answer of `pick --json` (section 10.2). With no pick (`label` nil) the recipe fields are
/// null. The renderer for the typed strings is `Recipe`.
public struct PickResult: Encodable, Equatable, Sendable {
    public static let currentSchema = 1
    /// The schema of an answer to `pick --engine` or `pick --task`: every field of schema 1 plus
    /// `engine`, `program` and `candidates[].engine`.
    public static let engineSchema = 2

    /// The schema this answer is written in.
    public var schema = PickResult.currentSchema
    /// The engine of the chosen account. Schema 2 only; null with no pick.
    public var engine: String?
    /// The program to start. Schema 2 only; null with no pick and with `--dry-run`.
    public var program: String?
    public var pickedAt: Date
    public var model: String
    public var label: String?
    public var env: [String: String]?
    public var args: [String]?
    public var launchPrefix: String?
    public var launchArgs: String?
    public var unsetEnv: [String]?
    public var backgroundOnly: Bool
    public var reason: String
    public var candidates: [CandidateResult]
    /// True for `--dry-run`: no lease and no launch file were written, so there is no recipe.
    public var dryRun: Bool
    /// Warnings the pick found after it decided, such as a status rebuild that was skipped. The
    /// JSON holds them only when there are some.
    public var warnings: [String] = []

    public var picked: Bool { label != nil }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, pickedAt, model, label, env, args, launchPrefix, launchArgs, unsetEnv,
            backgroundOnly, reason, candidates, dryRun, warnings, engine, program
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schema, forKey: .schemaVersion)
        if schema >= Self.engineSchema {
            try encodeOrNull(&c, engine, .engine)
            try encodeOrNull(&c, program, .program)
        }
        try c.encode(pickedAt, forKey: .pickedAt)
        try c.encode(model, forKey: .model)
        try encodeOrNull(&c, label, .label)
        try encodeOrNull(&c, env, .env)
        try encodeOrNull(&c, args, .args)
        try encodeOrNull(&c, launchPrefix, .launchPrefix)
        try encodeOrNull(&c, launchArgs, .launchArgs)
        try encodeOrNull(&c, unsetEnv, .unsetEnv)
        try c.encode(backgroundOnly, forKey: .backgroundOnly)
        try c.encode(reason, forKey: .reason)
        try c.encode(candidates, forKey: .candidates)
        if dryRun { try c.encode(true, forKey: .dryRun) }
        if !warnings.isEmpty { try c.encode(warnings, forKey: .warnings) }
    }

    private func encodeOrNull<T: Encodable>(
        _ c: inout KeyedEncodingContainer<CodingKeys>, _ value: T?, _ key: CodingKeys
    ) throws {
        if let value { try c.encode(value, forKey: key) } else { try c.encodeNil(forKey: key) }
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    /// The answer as `pick --json` prints it, before the line break.
    public func jsonText() throws -> String {
        String(decoding: try Self.encoder().encode(self), as: UTF8.self)
    }
}

/// The one renderer of the typed strings. They are built only from values that passed the
/// validators: a folder and a launch file path that pass the path pattern of docs/ARCHITECTURE.md
/// section 5.2.
public enum Recipe {
    /// The names a launcher removes from the child's environment whatever any environment holds
    /// (section 4A.3): the fixed protected names, then each other name a Claude child loses by the
    /// table of `ChildEnvironment`, such as `CODEX_HOME`, then every other name the code lists by
    /// name and strips from a Claude child.
    public static let unsetNames = fixedNames()

    /// Every credential, sign-in and shell-file name the code lists by name, in name order. A
    /// Claude child loses each, and a name of a protected family the code does not list is the
    /// launcher's own to remove.
    static var namedNames: [String] {
        ProtectedEnv.credentialNames.union(ProtectedEnv.loginLocationNames)
            .union([ProtectedEnv.envFileVariable]).sorted()
    }

    /// The same list under the table's switch `stripAll`.
    static func fixedNames(stripAll: Bool = ChildEnvironment.stripsEveryListedName) -> [String] {
        var names = ProtectedEnv.baselineUnset
        for name in ChildEnvironment.strippedNames(for: EngineTable.claude, stripAll: stripAll)
            + namedNames
        where !names.contains(name) {
            names.append(name)
        }
        return names
    }

    /// The names a launcher removes, less any name the recipe's `env` sets: the fixed list, then
    /// every other protected name the environment of the pick holds but those a launcher can keep
    /// (`ProtectedEnv.launcherKeeps`). An MCP pick runs in the server's environment, not the
    /// launcher's, so no name of the fixed list depends on it.
    static func unsetNames(
        env: [String: String], ambient: [String: String] = [:],
        stripAll: Bool = ChildEnvironment.stripsEveryListedName
    ) -> [String] {
        var names = fixedNames(stripAll: stripAll)
        for (name, value) in ambient.sorted(by: { $0.key < $1.key })
        where (ProtectedEnv.isProtected(name) || ChildEnvironment.dropsForLaunch(name))
            && !ProtectedEnv.launcherKeeps(name, value: value) && !names.contains(name)
            && name.range(of: #"\A[A-Za-z_][A-Za-z0-9_]*\z"#, options: .regularExpression) != nil
        {
            names.append(name)
        }
        return names.filter { env[$0] == nil }
    }

    /// `CLAUDE_CONFIG_DIR='<folder>' `, written in front of `claude` for a folder account. The
    /// folder must pass the path pattern of docs/ARCHITECTURE.md section 5.2.
    public static func launchPrefix(configDir: String) throws -> String {
        guard FolderPaths.isValidPath(configDir) else {
            throw ToolError("The account folder path cannot be written safely into a command line.")
        }
        return "\(ProtectedEnv.configDirVariable)='\(configDir)' "
    }

    /// `--settings '<path>'`. The path must pass the same pattern as the folder in
    /// `launchPrefix`, because the string is typed into a shell line.
    public static func launchArgs(settingsPath: String) throws -> String {
        guard FolderPaths.isValidPath(settingsPath) else {
            throw ToolError(
                "The launch file path cannot be written safely into a command line. Run `agent-balancer run <label>` or `agent-balancer pick --caller launcher`, which do not type it. Typed picks, --print-command and folder accounts need a home path of letters, digits, dots, hyphens and underscores."
            )
        }
        return "--settings '\(settingsPath)'"
    }
}
