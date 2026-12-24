import Foundation

/// A lenient reader of `state/status.json` for the menu app (docs/ARCHITECTURE.md section 10.1).
/// It decodes only the fields the menu shows and tolerates added fields.
public struct SnapshotIssue: Decodable, Equatable, Sendable {
    public var code: String
    public var text: String

    public init(code: String, text: String) {
        self.code = code
        self.text = text
    }
}

/// A percent from the status file. One that is not finite or lies outside 0 to 100 reads as
/// missing, so no rewritten file can feed the menu a number it cannot show.
enum SnapshotPercent {
    static func read<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) throws -> Double? {
        guard let value = try c.decodeIfPresent(Double.self, forKey: key), value.isFinite,
            (0...100).contains(value)
        else { return nil }
        return value
    }
}

public struct SnapshotWindow: Decodable, Equatable, Sendable {
    public var usedPercent: Double?
    public var resetsAt: Date?
    public var source: String?

    private enum CodingKeys: String, CodingKey {
        case usedPercent, resetsAt, source
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        usedPercent = try SnapshotPercent.read(c, .usedPercent)
        resetsAt = try c.decodeIfPresent(Date.self, forKey: .resetsAt)
        source = try c.decodeIfPresent(String.self, forKey: .source)
    }
}

public struct SnapshotFable: Decodable, Equatable, Sendable {
    public var usedPercent: Double?
    public var guaranteedLeftPercentOfCap: Double?
    public var possibleLeftPercentOfCap: Double?
    public var resetsAt: Date?
    public var source: String?

    private enum CodingKeys: String, CodingKey {
        case usedPercent, guaranteedLeftPercentOfCap, possibleLeftPercentOfCap, resetsAt, source
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        usedPercent = try SnapshotPercent.read(c, .usedPercent)
        guaranteedLeftPercentOfCap = try SnapshotPercent.read(c, .guaranteedLeftPercentOfCap)
        possibleLeftPercentOfCap = try SnapshotPercent.read(c, .possibleLeftPercentOfCap)
        resetsAt = try c.decodeIfPresent(Date.self, forKey: .resetsAt)
        source = try c.decodeIfPresent(String.self, forKey: .source)
    }
}

/// One stored usage window of a row's `windows` list.
public struct SnapshotStoredWindow: Decodable, Equatable, Sendable {
    public var name: String
    public var usedPercent: Double?
    public var resetsAt: Date?
    public var readAt: Date?
    public var source: String?

    private enum CodingKeys: String, CodingKey {
        case name, usedPercent, resetsAt, readAt, source
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        usedPercent = try SnapshotPercent.read(c, .usedPercent)
        resetsAt = try c.decodeIfPresent(Date.self, forKey: .resetsAt)
        readAt = try c.decodeIfPresent(Date.self, forKey: .readAt)
        source = try c.decodeIfPresent(String.self, forKey: .source)
    }
}

/// A row's `signIn` object: when the sign-in ends and how near that is. A sign-in rejected or
/// signed out before its end was read has no end, and keeps its level and command.
public struct SnapshotSignIn: Decodable, Equatable, Sendable {
    public var endsAt: Date?
    public var latestEndsAt: Date?
    public var endsSource: String?
    public var level: String
    public var command: String?
    /// The end the last notice was given for; nil when none, or when the field is malformed.
    public var notifiedEndsAt: Date?

    private enum CodingKeys: String, CodingKey {
        case endsAt, latestEndsAt, endsSource, level, command, notifiedEndsAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        endsAt = try c.decodeIfPresent(Date.self, forKey: .endsAt)
        latestEndsAt = try c.decodeIfPresent(Date.self, forKey: .latestEndsAt)
        endsSource = try c.decodeIfPresent(String.self, forKey: .endsSource)
        level = try c.decode(String.self, forKey: .level)
        command = try c.decodeIfPresent(String.self, forKey: .command)
        notifiedEndsAt = (try? c.decodeIfPresent(Date.self, forKey: .notifiedEndsAt)) ?? nil
    }
}

/// A row's `fiveHourSuggestion` object.
public struct SnapshotFiveHourSuggestion: Decodable, Equatable, Sendable {
    public var since: Date
    public var command: String
}

/// The top-level `settings` object. A missing or odd `showFable` reads as false, so Fable stays
/// hidden unless the file says otherwise. A missing or odd `limitedAtPercent`, or one outside 1
/// to 100, reads as 95, the setting's default, so an older tool's status changes no bar. A missing
/// or odd `maxReadingAgeMinutes`, or one outside 1 to 10080, reads as 15.
public struct SnapshotSettings: Decodable, Equatable, Sendable {
    public static let defaultLimitedAtPercent = 95.0
    public static let defaultMaxReadingAgeMinutes = PickerSettings().maxReadingAgeMinutes

    public var showFable: Bool
    /// The `picker.limitedAtPercent` setting the status was written with, from 1 to 100.
    public var limitedAtPercent: Double
    /// The `picker.maxReadingAgeMinutes` setting the status was written with, from 1 to 10080.
    public var maxReadingAgeMinutes: Int

    public init(
        showFable: Bool = false,
        limitedAtPercent: Double = SnapshotSettings.defaultLimitedAtPercent,
        maxReadingAgeMinutes: Int = SnapshotSettings.defaultMaxReadingAgeMinutes
    ) {
        self.showFable = showFable
        self.limitedAtPercent = Self.limitedAt(limitedAtPercent)
        self.maxReadingAgeMinutes = Self.readingMaxMinutes(maxReadingAgeMinutes)
    }

    private enum CodingKeys: String, CodingKey {
        case showFable, limitedAtPercent, maxReadingAgeMinutes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showFable = ((try? c.decodeIfPresent(Bool.self, forKey: .showFable)) ?? nil) ?? false
        limitedAtPercent = Self.limitedAt(
            (try? c.decodeIfPresent(Double.self, forKey: .limitedAtPercent)) ?? nil)
        maxReadingAgeMinutes = Self.readingMaxMinutes(
            (try? c.decodeIfPresent(Int.self, forKey: .maxReadingAgeMinutes)) ?? nil)
    }

    static func readingMaxMinutes(_ value: Int?) -> Int {
        guard let value, (1...ConfigLimits.spanMinutes).contains(value) else {
            return defaultMaxReadingAgeMinutes
        }
        return value
    }

    static func limitedAt(_ value: Double?) -> Double {
        guard let value, value.isFinite, value >= 1, value <= 100 else {
            return defaultLimitedAtPercent
        }
        return value
    }
}

public struct SnapshotInUse: Decodable, Equatable, Sendable {
    public var count: Int?
    /// The live sessions, each by the start of its id and its scrubbed name. Nil in a status
    /// written without them, or when the list is malformed.
    public var sessions: [SnapshotSession]?
    /// True when the tool could not count the sessions cleanly.
    public var unknown: Bool

    private enum CodingKeys: String, CodingKey { case count, sessions, unknown }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = try c.decodeIfPresent(Int.self, forKey: .count)
        // Fields added later read as missing when malformed, so the rest of the row loads.
        sessions = (try? c.decodeIfPresent([SnapshotSession].self, forKey: .sessions)) ?? nil
        unknown = ((try? c.decodeIfPresent(Bool.self, forKey: .unknown)) ?? nil) ?? false
    }
}

/// One live session of a row's `inUse`.
public struct SnapshotSession: Decodable, Equatable, Sendable {
    public var id: String
    public var name: String?
}

public struct SnapshotLimited: Decodable, Equatable, Sendable {
    public var window: String?
    public var until: Date?
}

/// The main account's `reserve`: the line its weekly use must stay under, with the margin, and
/// whether that line lets a launch go to it now. Values that are not finite read as missing.
public struct SnapshotReserve: Decodable, Equatable, Sendable {
    public var linePercent: Double?
    public var marginPercent: Double?
    public var launchAllowed: Bool?
    public var daysLeft: Double?

    private enum CodingKeys: String, CodingKey {
        case linePercent, marginPercent, launchAllowed, daysLeft
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys) -> Double? {
            ((try? c.decodeIfPresent(Double.self, forKey: key)) ?? nil).flatMap {
                $0.isFinite ? $0 : nil
            }
        }
        linePercent = number(.linePercent)
        marginPercent = number(.marginPercent)
        launchAllowed = (try? c.decodeIfPresent(Bool.self, forKey: .launchAllowed)) ?? nil
        daysLeft = number(.daysLeft)
    }
}

public struct AccountSnapshot: Decodable, Equatable, Sendable {
    public var label: String
    public var email: String?
    public var role: String
    public var endingSoon: Bool
    public var state: String
    public var limited: SnapshotLimited?
    public var error: SnapshotIssue?
    public var warnings: [SnapshotIssue]
    public var weekly: SnapshotWindow?
    public var fable: SnapshotFable?
    /// The five-hour window, same shape as `weekly`. Nil in a status written without it.
    public var fiveHour: SnapshotWindow?
    /// The window names the account is set to have no limit on, such as `five_hour`.
    public var noLimit: [String]?
    /// The window names the tool decided from the readings the plan has no limit on, and since
    /// when. Only a row where the decision holds has them.
    public var noLimitDetected: [String]?
    public var noLimitDetectedSince: Date?
    public var signIn: SnapshotSignIn?
    public var windows: [SnapshotStoredWindow]?
    public var fiveHourSuggestion: SnapshotFiveHourSuggestion?
    public var readingsAge: Int?
    public var inUse: SnapshotInUse?
    public var endsAt: String?
    /// The main account's reserve line. Nil on a pool account, in a status written without it,
    /// or when it is malformed.
    public var reserve: SnapshotReserve?
    /// The fields below are only read by the Manage accounts window. All are optional so an older
    /// status file still decodes.
    public var kind: String?
    public var fullLogin: Bool?
    public var configDir: String?
    public var linked: Bool?
    /// Whether a folder account shares its sessions. Nil on another kind, in a status written
    /// without the field, when the value is not a boolean, and when the tool cannot say.
    public var sessionsShared: Bool?
    public var loginExpiresAt: Date?
    public var loginExpiresSource: String?
    /// When the tool first saw the current state. A value that is not a date reads as none, since
    /// the window only shows it.
    public var stateSince: Date?
    /// The plan tier the last check that saw the account signed in reported. A value that is not
    /// a plain tier reads as none, so it never counts as a sign-in.
    public var planTier: String?
    /// A folder account's last sign-in check result, as written. Nil in a status written before
    /// the field, before the first check, or when the value is not a string; the window fails
    /// closed on a value it does not know.
    public var signInCheck: String?
    /// Whether the row carries the `signInCheck` key as a string or null. A folder row written
    /// before the field has none, and its plan tier may outlive a check that doubted the sign-in.
    public var hasSignInCheck: Bool

    private enum CodingKeys: String, CodingKey {
        case label, email, role, endingSoon, state, limited, error, warnings, weekly, fable,
            fiveHour, noLimit, noLimitDetected, noLimitDetectedSince, signIn, windows,
            fiveHourSuggestion,
            readingsAge, inUse, endsAt, reserve, kind, fullLogin, configDir, linked,
            sessionsShared, loginExpiresAt, loginExpiresSource, stateSince, planTier, signInCheck
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try c.decode(String.self, forKey: .label)
        email = try c.decodeIfPresent(String.self, forKey: .email)
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? ""
        endingSoon = try c.decodeIfPresent(Bool.self, forKey: .endingSoon) ?? false
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? "ok"
        limited = try c.decodeIfPresent(SnapshotLimited.self, forKey: .limited)
        error = try c.decodeIfPresent(SnapshotIssue.self, forKey: .error)
        warnings = try c.decodeIfPresent([SnapshotIssue].self, forKey: .warnings) ?? []
        weekly = try c.decodeIfPresent(SnapshotWindow.self, forKey: .weekly)
        fable = try c.decodeIfPresent(SnapshotFable.self, forKey: .fable)
        // A field added later that is malformed reads as missing, so the rest of the row loads.
        fiveHour = (try? c.decodeIfPresent(SnapshotWindow.self, forKey: .fiveHour)) ?? nil
        noLimit = (try? c.decodeIfPresent([String].self, forKey: .noLimit)) ?? nil
        noLimitDetected = (try? c.decodeIfPresent([String].self, forKey: .noLimitDetected)) ?? nil
        noLimitDetectedSince =
            (try? c.decodeIfPresent(Date.self, forKey: .noLimitDetectedSince)) ?? nil
        signIn = (try? c.decodeIfPresent(SnapshotSignIn.self, forKey: .signIn)) ?? nil
        windows = (try? c.decodeIfPresent([SnapshotStoredWindow].self, forKey: .windows)) ?? nil
        fiveHourSuggestion =
            (try? c.decodeIfPresent(SnapshotFiveHourSuggestion.self, forKey: .fiveHourSuggestion))
            ?? nil
        readingsAge = try c.decodeIfPresent(Int.self, forKey: .readingsAge)
        inUse = try c.decodeIfPresent(SnapshotInUse.self, forKey: .inUse)
        endsAt = try c.decodeIfPresent(String.self, forKey: .endsAt)
        reserve = (try? c.decodeIfPresent(SnapshotReserve.self, forKey: .reserve)) ?? nil
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        fullLogin = try c.decodeIfPresent(Bool.self, forKey: .fullLogin)
        configDir = try c.decodeIfPresent(String.self, forKey: .configDir)
        linked = try c.decodeIfPresent(Bool.self, forKey: .linked)
        sessionsShared = (try? c.decodeIfPresent(Bool.self, forKey: .sessionsShared)) ?? nil
        loginExpiresAt = try c.decodeIfPresent(Date.self, forKey: .loginExpiresAt)
        loginExpiresSource = try c.decodeIfPresent(String.self, forKey: .loginExpiresSource)
        stateSince = (try? c.decodeIfPresent(Date.self, forKey: .stateSince)) ?? nil
        planTier = ((try? c.decodeIfPresent(String.self, forKey: .planTier)) ?? nil)
            .flatMap { AuthStatusReader.isPlainTier($0) ? $0 : nil }
        do {
            signInCheck = try c.decodeIfPresent(String.self, forKey: .signInCheck)
            hasSignInCheck = c.contains(.signInCheck)
        } catch {
            // A value of another type is no check, read as strictly as a row with no key, and
            // the rest of the status still loads.
            signInCheck = nil
            hasSignInCheck = false
        }
    }
}

/// Why an account of another engine shows no usage, and the command the status names to mend it.
public struct SnapshotUnavailable: Decodable, Equatable, Sendable {
    public var code: String
    public var command: String?

    private enum CodingKeys: String, CodingKey { case code, command }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        command = (try? c.decodeIfPresent(String.self, forKey: .command)) ?? nil
    }
}

/// The `limited` key of an engine account: the window at the limit and when it resets. A value of
/// another shape reads as missing.
public struct EngineLimitedSnapshot: Decodable, Equatable, Sendable {
    public var window: String
    public var resetsAt: Date?

    private enum CodingKeys: String, CodingKey { case window, resetsAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        window = try c.decode(String.self, forKey: .window)
        resetsAt = (try? c.decodeIfPresent(Date.self, forKey: .resetsAt)) ?? nil
    }
}

/// One account of an engine other than Claude (`engines.<engine>.accounts[]`). Only the fields the
/// menu shows are read; a malformed one reads as missing, so the rest of the row loads.
public struct EngineAccountSnapshot: Decodable, Equatable, Sendable {
    public var label: String
    public var windows: [SnapshotStoredWindow]
    public var allowed: Bool?
    public var unavailable: SnapshotUnavailable?
    /// Set while a window is at the limit the pick leaves the account out at.
    public var limited: EngineLimitedSnapshot?
    /// The model group whose windows `windows` holds, for an engine that reports per group.
    public var modelGroup: String?

    private enum CodingKeys: String, CodingKey {
        case label, windows, allowed, unavailable, limited, modelGroup
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try c.decode(String.self, forKey: .label)
        windows =
            ((try? c.decodeIfPresent([SnapshotStoredWindow].self, forKey: .windows)) ?? nil)
            ?? []
        allowed = (try? c.decodeIfPresent(Bool.self, forKey: .allowed)) ?? nil
        unavailable =
            (try? c.decodeIfPresent(SnapshotUnavailable.self, forKey: .unavailable)) ?? nil
        limited = (try? c.decodeIfPresent(EngineLimitedSnapshot.self, forKey: .limited)) ?? nil
        modelGroup = (try? c.decodeIfPresent(String.self, forKey: .modelGroup)) ?? nil
    }

    /// Whether the status marks the account limited at `now`: a limit whose reset has passed is over.
    public func isLimited(now: Date) -> Bool {
        guard let limited else { return false }
        return limited.resetsAt.map { $0 > now } ?? true
    }

    /// The stored window of this name, or nil.
    public func window(_ name: String) -> SnapshotStoredWindow? {
        windows.first { $0.name == name }
    }
}

/// One engine of the top-level `engines` object. A row without a label is left out.
public struct EngineEntrySnapshot: Decodable, Equatable, Sendable {
    public var accounts: [EngineAccountSnapshot]

    private enum CodingKeys: String, CodingKey { case accounts }

    private struct Lenient: Decodable {
        let row: EngineAccountSnapshot?
        init(from decoder: Decoder) throws { row = try? EngineAccountSnapshot(from: decoder) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accounts = try c.decode([Lenient].self, forKey: .accounts).compactMap(\.row)
    }
}

public struct NextChoiceSnapshot: Decodable, Equatable, Sendable {
    public var label: String?
    /// The menu does not show it, so a status without it still reads.
    public var reason: String?
}

public struct NextSnapshot: Decodable, Equatable, Sendable {
    public var all: NextChoiceSnapshot
    public var fable: NextChoiceSnapshot
}

public struct StatusSnapshot: Decodable, Equatable, Sendable {
    /// The status schema this app understands.
    public static let supportedSchema = 1

    public var schemaVersion: Int
    public var generatedAt: Date?
    public var banner: SnapshotIssue?
    public var accounts: [AccountSnapshot]
    public var next: NextSnapshot?
    /// Nil in a status written without it.
    public var settings: SnapshotSettings?
    /// The accounts of engines other than Claude, by engine. Nil in a status of Claude alone, or
    /// when the object is malformed, so the menu then looks as it does for Claude alone. A
    /// malformed engine's entry is left out and the other engines stay.
    public var engines: [String: EngineEntrySnapshot]?

    /// Whether the menu shows the Fable meter: false unless the status says true.
    public var showFable: Bool { settings?.showFable ?? false }

    /// The percent from which the tool counts an account as limited: 95 unless the status says.
    public var limitedAtPercent: Double {
        settings?.limitedAtPercent ?? SnapshotSettings.defaultLimitedAtPercent
    }

    /// The setting that, with an engine's read interval, bounds a pick's reading: 15 unless the
    /// status says.
    public var maxReadingAgeMinutes: Int {
        settings?.maxReadingAgeMinutes ?? SnapshotSettings.defaultMaxReadingAgeMinutes
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, generatedAt, banner, accounts, next, settings, engines
    }

    private struct LenientEngine: Decodable {
        let entry: EngineEntrySnapshot?
        init(from decoder: Decoder) throws { entry = try? EngineEntrySnapshot(from: decoder) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt)
        banner = try c.decodeIfPresent(SnapshotIssue.self, forKey: .banner)
        accounts = try c.decode([AccountSnapshot].self, forKey: .accounts)
        next = try c.decodeIfPresent(NextSnapshot.self, forKey: .next)
        settings = (try? c.decodeIfPresent(SnapshotSettings.self, forKey: .settings)) ?? nil
        // Each engine reads on its own, so one malformed entry cannot hide the others.
        engines = ((try? c.decodeIfPresent([String: LenientEngine].self, forKey: .engines)) ?? nil)?
            .compactMapValues(\.entry)
    }

    /// Reads a status document. A schema newer than this app reads is reported as such, before
    /// any other field is looked at. Anything else that does not decode is `unreadable`.
    public static func parse(_ data: Data) -> StatusLoad {
        guard let object = try? BoundedJSON.object(data) as? [String: Any],
            let version = object["schemaVersion"] as? Int
        else { return .unreadable("The status file is not a status document.") }
        if version > supportedSchema { return .newerSchema(version) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = SnapshotDates.parse(text) { return date }
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "bad date"))
        }
        do {
            return .loaded(try BoundedJSON.decode(StatusSnapshot.self, from: data, using: decoder))
        } catch {
            return .unreadable("The status file has a missing or wrong-typed field.")
        }
    }
}

enum SnapshotDates {
    /// ISO 8601 with whole or fractional seconds. Text after a valid prefix is ignored; text without one gives nil.
    static func parse(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}

public enum StatusLoad: Equatable, Sendable {
    case missing
    case unreadable(String)
    case newerSchema(Int)
    case loaded(StatusSnapshot)
}

/// What the menu app reads from the data folder: `state/status.json`, and `config.json`, which it
/// loads with the tool's own schema and value checks, for whether it is there and loads, its number
/// of accounts, the refresh interval and one account's role. The reads go through the no-follow
/// reader. The app writes no file.
public struct StatusReader: Sendable {
    public let context: ToolContext
    private let reader: NoFollowReader

    public init(context: ToolContext) {
        self.context = context
        self.reader = NoFollowReader(root: context.dataRoot)
    }

    public func load() -> StatusLoad {
        do {
            guard let data = try reader.read(folders: Layout.stateFolders, name: "status.json")
            else { return .missing }
            return StatusSnapshot.parse(data)
        } catch {
            return .unreadable("The status file could not be read.")
        }
    }

    /// True when `config.json` is there. A file that cannot be checked counts as there, so the
    /// "run init" card never hides a real setup.
    public func configExists() -> Bool {
        do {
            return try reader.read(folders: [], name: ConfigStore.fileName) != nil
        } catch {
            return true
        }
    }

    /// `config.json` when it loads as a valid config, else nil.
    func validConfig() -> Config? {
        try? ConfigStore(context: context).load()
    }

    /// `refresh.backgroundMinutes`, or the default of 60 when the config cannot be read.
    public func backgroundMinutes() -> Int {
        Self.backgroundMinutes(validConfig())
    }

    static func backgroundMinutes(_ config: Config?) -> Int {
        guard let config else { return RefreshSettings().backgroundMinutes }
        return min(max(1, config.refresh.backgroundMinutes), ConfigLimits.spanMinutes)
    }
}
