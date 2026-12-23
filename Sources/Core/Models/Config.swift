import Foundation

public struct ProbeSettings: Codable, Equatable, Sendable {
    public var safeMode: Bool
    public var timeoutSeconds: Int
    public var passProxyEnv: Bool

    public init(safeMode: Bool = true, timeoutSeconds: Int = 60, passProxyEnv: Bool = false) {
        self.safeMode = safeMode
        self.timeoutSeconds = timeoutSeconds
        self.passProxyEnv = passProxyEnv
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ProbeSettings()
        safeMode = try c.decodeIfPresent(Bool.self, forKey: .safeMode) ?? d.safeMode
        timeoutSeconds =
            try c.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? d.timeoutSeconds
        passProxyEnv = try c.decodeIfPresent(Bool.self, forKey: .passProxyEnv) ?? d.passProxyEnv
    }
}

public struct RefreshSettings: Codable, Equatable, Sendable {
    public var backgroundMinutes: Int

    public init(backgroundMinutes: Int = 60) {
        self.backgroundMinutes = backgroundMinutes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        backgroundMinutes =
            try c.decodeIfPresent(Int.self, forKey: .backgroundMinutes)
            ?? RefreshSettings().backgroundMinutes
    }
}

/// The Fable weekly meter and its probe (docs/ARCHITECTURE.md sections 4A.6 and 7.4).
public struct FableSettings: Codable, Equatable, Sendable {
    public var capPercentOfWeekly: Int
    public var probe: Bool
    public var probeBudgetUsd: Double
    public var probeTimeoutSeconds: Int
    public var minRoomPercentOfCap: Int
    public var recheckAfterWeeklyRisePercent: Int

    public init(
        capPercentOfWeekly: Int = 50, probe: Bool = true, probeBudgetUsd: Double = 0.50,
        probeTimeoutSeconds: Int = 20, minRoomPercentOfCap: Int = 10,
        recheckAfterWeeklyRisePercent: Int = 5
    ) {
        self.capPercentOfWeekly = capPercentOfWeekly
        self.probe = probe
        self.probeBudgetUsd = probeBudgetUsd
        self.probeTimeoutSeconds = probeTimeoutSeconds
        self.minRoomPercentOfCap = minRoomPercentOfCap
        self.recheckAfterWeeklyRisePercent = recheckAfterWeeklyRisePercent
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FableSettings()
        capPercentOfWeekly =
            try c.decodeIfPresent(Int.self, forKey: .capPercentOfWeekly) ?? d.capPercentOfWeekly
        probe = try c.decodeIfPresent(Bool.self, forKey: .probe) ?? d.probe
        probeBudgetUsd =
            try c.decodeIfPresent(Double.self, forKey: .probeBudgetUsd) ?? d.probeBudgetUsd
        probeTimeoutSeconds =
            try c.decodeIfPresent(Int.self, forKey: .probeTimeoutSeconds) ?? d.probeTimeoutSeconds
        minRoomPercentOfCap =
            try c.decodeIfPresent(Int.self, forKey: .minRoomPercentOfCap) ?? d.minRoomPercentOfCap
        recheckAfterWeeklyRisePercent =
            try c.decodeIfPresent(Int.self, forKey: .recheckAfterWeeklyRisePercent)
            ?? d.recheckAfterWeeklyRisePercent
    }
}

/// The picker keys of docs/ARCHITECTURE.md section 7.1.
public struct PickerSettings: Codable, Equatable, Sendable {
    public var limitedAtPercent: Int
    public var minRoomPercent: Int
    public var maxReadingAgeMinutes: Int
    public var deadlineSeconds: Int
    public var leaseMinutes: Int
    public var expectedRunPercent: Int
    public var endingSoonAssumeDays: Int

    public init(
        limitedAtPercent: Int = 95, minRoomPercent: Int = 5, maxReadingAgeMinutes: Int = 15,
        deadlineSeconds: Int = 45, leaseMinutes: Int = 10, expectedRunPercent: Int = 5,
        endingSoonAssumeDays: Int = 2
    ) {
        self.limitedAtPercent = limitedAtPercent
        self.minRoomPercent = minRoomPercent
        self.maxReadingAgeMinutes = maxReadingAgeMinutes
        self.deadlineSeconds = deadlineSeconds
        self.leaseMinutes = leaseMinutes
        self.expectedRunPercent = expectedRunPercent
        self.endingSoonAssumeDays = endingSoonAssumeDays
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PickerSettings()
        limitedAtPercent =
            try c.decodeIfPresent(Int.self, forKey: .limitedAtPercent) ?? d.limitedAtPercent
        minRoomPercent =
            try c.decodeIfPresent(Int.self, forKey: .minRoomPercent) ?? d.minRoomPercent
        maxReadingAgeMinutes =
            try c.decodeIfPresent(Int.self, forKey: .maxReadingAgeMinutes) ?? d.maxReadingAgeMinutes
        deadlineSeconds =
            try c.decodeIfPresent(Int.self, forKey: .deadlineSeconds) ?? d.deadlineSeconds
        leaseMinutes = try c.decodeIfPresent(Int.self, forKey: .leaseMinutes) ?? d.leaseMinutes
        expectedRunPercent =
            try c.decodeIfPresent(Int.self, forKey: .expectedRunPercent) ?? d.expectedRunPercent
        endingSoonAssumeDays =
            try c.decodeIfPresent(Int.self, forKey: .endingSoonAssumeDays)
            ?? d.endingSoonAssumeDays
    }
}

/// What a caller's own settings may carry into a launch file (docs/ARCHITECTURE.md section 4A.2).
public struct LaunchSettings: Codable, Equatable, Sendable {
    /// Top-level keys a caller's settings may use.
    public var settingsKeys: [String]
    /// Names a caller's `env` may use. Empty until the user lists some.
    public var envNames: [String]
    /// Days a launch file is kept when session entries cannot be read (section 4A.6).
    public var keepDays: Int

    public init(settingsKeys: [String] = ["env"], envNames: [String] = [], keepDays: Int = 35) {
        self.settingsKeys = settingsKeys
        self.envNames = envNames
        self.keepDays = keepDays
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = LaunchSettings()
        settingsKeys = try c.decodeIfPresent([String].self, forKey: .settingsKeys) ?? d.settingsKeys
        envNames = try c.decodeIfPresent([String].self, forKey: .envNames) ?? d.envNames
        keepDays = try c.decodeIfPresent(Int.self, forKey: .keepDays) ?? d.keepDays
    }
}

/// How long the readings history and the events record keep lines (docs/ARCHITECTURE.md
/// section 10.4). With 0 no history line is kept.
public struct HistorySettings: Codable, Equatable, Sendable {
    public var retentionDays: Int

    public init(retentionDays: Int = 35) {
        self.retentionDays = retentionDays
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        retentionDays =
            try c.decodeIfPresent(Int.self, forKey: .retentionDays)
            ?? HistorySettings().retentionDays
    }
}

/// What the menu and the Manage accounts window show. Fable stays hidden until this is on.
public struct MenuSettings: Codable, Equatable, Sendable {
    public static let showFableKey = "menu.showFable"
    public var showFable: Bool

    public init(showFable: Bool = false) {
        self.showFable = showFable
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showFable =
            try c.decodeIfPresent(Bool.self, forKey: .showFable) ?? MenuSettings().showFable
    }
}

/// Antigravity, which is off until the person turns it on (`config set antigravity.enabled true`).
/// While it is off, no account of it is added, read, shown or picked, and `agy` never starts.
public struct AntigravitySettings: Codable, Equatable, Sendable {
    public static let enabledKey = "antigravity.enabled"
    public var enabled: Bool

    public init(enabled: Bool = false) {
        self.enabled = enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled =
            try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? AntigravitySettings().enabled
    }
}

/// `config.json`: labels, kinds, emails and rules. It holds no token, no launch template and no
/// executable path.
public struct Config: Codable, Equatable, Sendable {
    public static let currentSchema = 1
    /// Claude Code's default config folder as a person types it, the shared source by default.
    public static let defaultSharedSource = "~/.claude"

    public var schemaVersion: Int
    public var sharedSource: String
    public var accounts: [Account]
    public var probe: ProbeSettings
    public var refresh: RefreshSettings
    public var fable: FableSettings
    public var picker: PickerSettings
    public var launch: LaunchSettings
    public var history: HistorySettings
    public var menu: MenuSettings
    /// The engines a task may use, in the person's order, by task name (`config set task.<name>`).
    /// Absent from the file while empty.
    public var tasks: [String: [String]]
    /// Absent from the file while Antigravity is off.
    public var antigravity: AntigravitySettings

    /// Whether account rows show the Fable meter. The app and status read this.
    public var showFable: Bool { menu.showFable }

    public init(
        schemaVersion: Int = Config.currentSchema,
        sharedSource: String = Config.defaultSharedSource,
        accounts: [Account] = [], probe: ProbeSettings = ProbeSettings(),
        refresh: RefreshSettings = RefreshSettings(), fable: FableSettings = FableSettings(),
        picker: PickerSettings = PickerSettings(), launch: LaunchSettings = LaunchSettings(),
        history: HistorySettings = HistorySettings(), menu: MenuSettings = MenuSettings(),
        tasks: [String: [String]] = [:], antigravity: AntigravitySettings = AntigravitySettings()
    ) {
        self.schemaVersion = schemaVersion
        self.sharedSource = sharedSource
        self.accounts = accounts
        self.probe = probe
        self.refresh = refresh
        self.fable = fable
        self.picker = picker
        self.launch = launch
        self.history = history
        self.menu = menu
        self.tasks = tasks
        self.antigravity = antigravity
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, sharedSource, accounts, probe, refresh, fable, picker, launch, history,
            menu, tasks, antigravity
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(sharedSource, forKey: .sharedSource)
        try c.encode(accounts, forKey: .accounts)
        try c.encode(probe, forKey: .probe)
        try c.encode(refresh, forKey: .refresh)
        try c.encode(fable, forKey: .fable)
        try c.encode(picker, forKey: .picker)
        try c.encode(launch, forKey: .launch)
        try c.encode(history, forKey: .history)
        try c.encode(menu, forKey: .menu)
        // Left out while empty, so a registry that names no task keeps the bytes it always had.
        if !tasks.isEmpty { try c.encode(tasks, forKey: .tasks) }
        // Left out while off, for the same reason.
        if antigravity.enabled { try c.encode(antigravity, forKey: .antigravity) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        sharedSource =
            try c.decodeIfPresent(String.self, forKey: .sharedSource) ?? Config.defaultSharedSource
        // An empty list says the same as no key, and the validator keeps refusing other values.
        accounts = (try c.decodeIfPresent([Account].self, forKey: .accounts) ?? []).map {
            var account = $0
            if account.noLimit?.isEmpty == true { account.noLimit = nil }
            return account
        }
        probe = try c.decodeIfPresent(ProbeSettings.self, forKey: .probe) ?? ProbeSettings()
        refresh = try c.decodeIfPresent(RefreshSettings.self, forKey: .refresh) ?? RefreshSettings()
        fable = try c.decodeIfPresent(FableSettings.self, forKey: .fable) ?? FableSettings()
        picker = try c.decodeIfPresent(PickerSettings.self, forKey: .picker) ?? PickerSettings()
        launch = try c.decodeIfPresent(LaunchSettings.self, forKey: .launch) ?? LaunchSettings()
        history = try c.decodeIfPresent(HistorySettings.self, forKey: .history) ?? HistorySettings()
        menu = try c.decodeIfPresent(MenuSettings.self, forKey: .menu) ?? MenuSettings()
        tasks = try c.decodeIfPresent([String: [String]].self, forKey: .tasks) ?? [:]
        antigravity =
            try c.decodeIfPresent(AntigravitySettings.self, forKey: .antigravity)
            ?? AntigravitySettings()
    }

    public func account(_ label: String) -> Account? {
        accounts.first { $0.label == label }
    }

    /// The login account of Claude Code; another engine's login account is not it.
    public var loginAccount: Account? {
        accounts.first { $0.kind == Kind.login && $0.resolvedEngine == Engine.claude }
    }

    /// The engines with at least one account. `claude` counts only when it has one.
    public var enabledEngines: Set<String> { Set(accounts.map(\.resolvedEngine)) }

    /// True when an account of an engine other than `claude` was added.
    public var hasOtherEngine: Bool { accounts.contains { $0.resolvedEngine != Engine.claude } }

    /// The registry as `status`, `pick` and every reader of them see it: while Antigravity is
    /// off, its accounts and its place in each task are left out, so nothing of it shows and no
    /// pick can choose it. A task that listed it alone then lists no engine.
    public var active: Config {
        guard !antigravity.enabled else { return self }
        var copy = self
        copy.accounts = accounts.filter { $0.resolvedEngine != Engine.antigravity }
        copy.tasks = tasks.mapValues { $0.filter { $0 != Engine.antigravity } }
        return copy
    }

    /// The registry as the Claude flow sees it: the accounts of `claude` only.
    public var claudeOnly: Config {
        var copy = self
        copy.accounts = accounts.filter { $0.resolvedEngine == Engine.claude }
        return copy
    }
}
