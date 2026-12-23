import Foundation

/// Where a reading came from.
public enum ReadingSource {
    public static let probe = "probe"
    /// The Fable fallback of section 7.4: only a Fable reading's source, never a whole reading's.
    public static let estimate = "estimate"
    /// A reading from an engine's own long-running program, such as `codex app-server`.
    public static let appServer = "app_server"
    /// A reading from an engine's usage command, such as `agy usage --json`.
    public static let usageCommand = "usage_command"
    /// The sources a reader writes, the only ones a stored reading may name; any other, `estimate`
    /// included, reads as no reading. A new reader's source joins this set.
    public static let known: Set<String> = [probe, appServer, usageCommand]
}

/// Window names the tool knows. Others a probe reports are kept under their own name.
public enum WindowName {
    public static let fiveHour = "five_hour"
    public static let sevenDay = "seven_day"
    /// The Fable weekly meter (docs/ARCHITECTURE.md section 4A.6).
    public static let fable = "seven_day_overage_included"
    /// How the menu and Manage name the five-hour window.
    public static let fiveHourTitle = "5 hours"
    /// How Manage names the weekly window; the menu names its weekly meter `allModelsTitle`.
    public static let sevenDayTitle = "Weekly all models"
    /// How the menu's weekly meter is named.
    public static let allModelsTitle = "All models"
    /// How the menu and Manage name the Fable meter.
    public static let fableTitle = "Fable"
    /// The windows the picker reads from `Reading.windows`.
    public static let picker: Set<String> = [fiveHour, sevenDay]
    /// The windows a plan may lack, which an account's `noLimit` may name.
    public static let mayHaveNoLimit: Set<String> = [fiveHour]
    /// The start of every weekly window's name: the weekly window, the Fable meter and others.
    public static let weeklyPrefix = sevenDay
    /// How long the `five_hour` window is.
    public static let fiveHourLength: TimeInterval = 5 * 3600
    /// How long a window whose name starts with `weeklyPrefix` is.
    public static let weeklyLength: TimeInterval = 7 * 86_400
    /// How long any other window is taken to be, the longest a reset time may span.
    public static let otherLength: TimeInterval = 31 * 86_400
    /// The most window names a reading keeps besides the picker's two.
    public static let maxOthers = 14

    /// The length of the window `name`: five hours, a week for a weekly name, else 31 days.
    public static func length(of name: String) -> TimeInterval {
        if name == fiveHour { return fiveHourLength }
        if name.hasPrefix(weeklyPrefix) { return weeklyLength }
        return otherLength
    }

    /// The shape a window name must have to be kept, from a probe reply or a stored reading.
    public static func isValid(_ name: String) -> Bool {
        name.range(of: #"\A[a-z0-9_]{1,40}\z"#, options: .regularExpression) != nil
    }
}

/// One usage window: percent used (0 to 100, one decimal), when it resets and when a reading last
/// showed the stored value.
public struct WindowReading: Codable, Equatable, Sendable {
    public var usedPercent: Double
    public var resetsAt: Date?
    public var readAt: Date
    /// The time of the first low reading, one with less use than the stored value, when every
    /// reading after it was low too; nil otherwise. Only the merge reads it (docs/ARCHITECTURE.md
    /// section 6.3).
    public var lowerSince: Date? = nil

    public init(usedPercent: Double, resetsAt: Date?, readAt: Date) {
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.readAt = readAt
    }

    enum CodingKeys: String, CodingKey { case usedPercent, resetsAt, readAt, lowerSince }

    /// A stored reset time or `lowerSince` that does not decode reads as unknown, so one bad value
    /// does not make the whole file unreadable.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        usedPercent = try c.decode(Double.self, forKey: .usedPercent)
        resetsAt = (try? c.decodeIfPresent(Date.self, forKey: .resetsAt)) ?? nil
        readAt = try c.decode(Date.self, forKey: .readAt)
        lowerSince = (try? c.decodeIfPresent(Date.self, forKey: .lowerSince)) ?? nil
    }
}

/// The Fable reading of one account. With `source` `probe`, `usedPercent` is a share of the Fable
/// cap. With `source` `estimate` only the bounds of section 7.4 are known.
public struct FableReading: Codable, Equatable, Sendable {
    public var source: String
    public var usedPercent: Double?
    public var resetsAt: Date?
    public var readAt: Date?
    /// All-models weekly use when the probe was read, for the recheck rule.
    public var weeklyUsedPercentAtRead: Double?
    /// As in `WindowReading`; only Fable replies count for it.
    public var lowerSince: Date? = nil
    /// Estimate only: the most Fable can have used, in percent of the week.
    public var upToPercentOfWeekly: Double?
    /// Estimate only: Fable room that is guaranteed, in percent of the Fable cap.
    public var guaranteedRoomPercentOfCap: Double?

    public init(
        source: String, usedPercent: Double? = nil, resetsAt: Date? = nil, readAt: Date? = nil,
        weeklyUsedPercentAtRead: Double? = nil, upToPercentOfWeekly: Double? = nil,
        guaranteedRoomPercentOfCap: Double? = nil
    ) {
        self.source = source
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.readAt = readAt
        self.weeklyUsedPercentAtRead = weeklyUsedPercentAtRead
        self.upToPercentOfWeekly = upToPercentOfWeekly
        self.guaranteedRoomPercentOfCap = guaranteedRoomPercentOfCap
    }

    enum CodingKeys: String, CodingKey {
        case source, usedPercent, resetsAt, readAt, weeklyUsedPercentAtRead, lowerSince,
            upToPercentOfWeekly, guaranteedRoomPercentOfCap
    }

    /// A stored reset time or `lowerSince` that does not decode reads as unknown.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decode(String.self, forKey: .source)
        usedPercent = try c.decodeIfPresent(Double.self, forKey: .usedPercent)
        resetsAt = (try? c.decodeIfPresent(Date.self, forKey: .resetsAt)) ?? nil
        readAt = try c.decodeIfPresent(Date.self, forKey: .readAt)
        weeklyUsedPercentAtRead = try c.decodeIfPresent(
            Double.self, forKey: .weeklyUsedPercentAtRead)
        lowerSince = (try? c.decodeIfPresent(Date.self, forKey: .lowerSince)) ?? nil
        upToPercentOfWeekly = try c.decodeIfPresent(Double.self, forKey: .upToPercentOfWeekly)
        guaranteedRoomPercentOfCap = try c.decodeIfPresent(
            Double.self, forKey: .guaranteedRoomPercentOfCap)
    }

    /// The fallback of section 7.4 for an account with no Fable probe reading. With `T` percent of
    /// the week used and a Fable cap of `cap` percent of the week, Fable used sits between 0 and
    /// `min(T, cap)`, and only `max(0, cap - T)` percent of the week is guaranteed.
    public static func estimate(weeklyUsedPercent t: Double, capPercentOfWeekly cap: Int)
        -> FableReading
    {
        let cap = Double(cap)
        let guaranteedWeek = max(0, cap - t)
        return FableReading(
            source: ReadingSource.estimate, upToPercentOfWeekly: Reading.round1(min(t, cap)),
            guaranteedRoomPercentOfCap: Reading.round1(guaranteedWeek / cap * 100))
    }
}

/// How the last Fable probe of an account ended, kept in its reading (`Reading.fableCheck`).
public enum FableCheck {
    /// The probe gave a reply. It may have named no Fable window.
    public static let worked = "worked"
    /// The probe failed for a reason that says nothing about the plan, such as no network.
    public static let failed = "failed"
    /// The probe failed because the plan gives Fable only with usage credits, or the plan was
    /// refused.
    public static let refused = "refused"
}

/// `state/readings/<label>.json`: the last reading of one account.
public struct Reading: Codable, Equatable, Sendable {
    public static let currentSchema = 1

    public var schemaVersion: Int
    public var source: String
    /// When the last probe that fed this reading finished. The age rule reads this one.
    public var readAt: Date
    /// By window name. The Fable window is not here; it is in `fable`.
    public var windows: [String: WindowReading]
    public var fable: FableReading?
    /// When the last Fable probe was tried, whether or not it gave a reading. Nil makes one due.
    public var fableProbedAt: Date?
    /// How the last Fable probe ended (`FableCheck`); nil when none ran, or when an older tool
    /// wrote the reading.
    public var fableCheck: String? = nil
    /// When the last plain probe that ran failed. A reading stored after it supersedes it. Nil in
    /// a reading an older tool wrote.
    public var plainFailedAt: Date? = nil
    /// For a token account, the stamp of the token file the probe that fed this reading ran with
    /// (`TokenPaths.Facts.stamp`), so the reading shows which token worked; nil when not known.
    public var tokenStamp: String? = nil
    /// The engine that gave this reading; absent means `claude`.
    public var engine: String? = nil
    /// Whether the vendor says ordinary usage is allowed; nil when the engine does not report it.
    public var allowed: Bool? = nil
    /// The program version the reading came from, such as `0.120.0`; nil for `claude`.
    public var vendorVersion: String? = nil
    /// The windows of each model group, by the group's name, for an engine that reports its
    /// limits per group; nil for the others. `windows` stays empty then, and a pick or a status
    /// judges one group's windows (`Provider.judged`).
    public var groups: [String: [String: WindowReading]]? = nil

    public var resolvedEngine: String { Engine.resolved(engine) }

    public init(
        source: String = ReadingSource.probe, readAt: Date, windows: [String: WindowReading] = [:],
        fable: FableReading? = nil, fableProbedAt: Date? = nil
    ) {
        self.schemaVersion = Reading.currentSchema
        self.source = source
        self.readAt = readAt
        self.windows = windows
        self.fable = fable
        self.fableProbedAt = fableProbedAt
    }

    public var fiveHour: WindowReading? { windows[WindowName.fiveHour] }
    public var sevenDay: WindowReading? { windows[WindowName.sevenDay] }

    /// Percent on the scale of section 6.1: 0 to 100 with one decimal.
    public static func round1(_ value: Double) -> Double { (value * 10).rounded() / 10 }

    /// Younger than `maxAgeMinutes`, and not dated more than 60 seconds ahead.
    public func isFresh(now: Date, maxAgeMinutes: Int) -> Bool {
        let age = now.timeIntervalSince(readAt)
        return age >= -60 && age < Double(maxAgeMinutes) * 60
    }

    /// The reading without any stored use that is not a percent from 0 to 100, and without a
    /// window whose name a probe reply could not give. Such a value would hold a window at that
    /// use.
    func sanitized() -> Reading {
        func valid(_ p: Double?) -> Bool { p.map { $0.isFinite && $0 >= 0 && $0 <= 100 } ?? true }
        var out = self
        out.windows = windows.filter { WindowName.isValid($0.key) && valid($0.value.usedPercent) }
        out.groups = groups.map { stored in
            var kept: [String: [String: WindowReading]] = [:]
            let names = stored.keys.filter(AntigravityShape.isGroupName).sorted()
            for name in names.prefix(AntigravityShape.maxGroups) {
                kept[name] = stored[name]?.filter {
                    WindowName.picker.contains($0.key) && valid($0.value.usedPercent)
                }
            }
            return kept
        }
        if let f = fable,
            !(valid(f.usedPercent) && valid(f.weeklyUsedPercentAtRead)
                && valid(f.upToPercentOfWeekly) && valid(f.guaranteedRoomPercentOfCap))
        {
            out.fable = nil
        }
        return out
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
