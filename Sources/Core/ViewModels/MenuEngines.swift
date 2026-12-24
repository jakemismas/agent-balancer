import Foundation

/// One engine's section of the menu: its name, how old the oldest reading behind its meters is,
/// and its rows. Drawn only while the status lists an account of an engine other than Claude.
public struct EngineSectionModel: Equatable, Sendable, Identifiable {
    public var id: String { engine }
    public var engine: String
    public var title: String
    /// "Read 5 min ago" for the oldest reading among the rows that draw meters; nil when none does.
    public var ageText: String?
    public var rows: [RowModel]
    /// True for an engine read only on a person's click: its header carries its own Refresh,
    /// which runs `refresh --engine <engine>`, and nothing else reads it.
    public var refreshesOnClick: Bool

    public init(
        engine: String, title: String, ageText: String?, rows: [RowModel],
        refreshesOnClick: Bool = false
    ) {
        self.engine = engine
        self.title = title
        self.ageText = ageText
        self.rows = rows
        self.refreshesOnClick = refreshesOnClick
    }
}

extension MenuBuilder {
    /// The engines the menu draws, in this order, by the names it shows. An engine the status
    /// names that is not here is left out, and so is a `claude` key in `engines`.
    static let engineTitles: [(engine: String, title: String)] = [
        (Engine.claude, "Claude"), (Engine.codex, "Codex"), (Engine.antigravity, "Antigravity"),
    ]

    /// How the menu names another engine's weekly meter; Claude's is "All models".
    static let weeklyTitle = "Weekly"

    /// The header of the lines that name the accounts whose week resets soon with room left.
    public static let expiringTitle = "Expiring soon"

    /// The commands an unreadable account's row may show: those `status` names to mend it
    /// (docs/CONTRACT.md, Codex and Antigravity accounts), and `agent-balancer login` with the
    /// row's own label. Any other command in a rewritten file shows none.
    static let engineFixCommands: Set<String> = [
        "agent-balancer refresh", "agent-balancer doctor", "codex login", "agy login",
        "agent-balancer refresh --engine \(Engine.antigravity)",
    ]

    /// The command an unreadable row of `label` shows, when it is one this app shows.
    static func fixCommand(_ u: SnapshotUnavailable, label: String) -> String? {
        guard let command = u.command else { return nil }
        if engineFixCommands.contains(command) { return command }
        guard ConfigValidator.isValidLabel(label) else { return nil }
        let own = [
            "agent-balancer login \(label)",
            "agent-balancer config set \(label) model-group none",
        ]
        return own.contains(command) ? command : nil
    }

    /// Whether the table reads `engine` only on a person's click.
    static func refreshesOnClick(_ engine: String) -> Bool {
        EngineTable.spec(for: engine)?.readPolicy == .personOnly
    }

    /// The last step of an unreadable row: the menu's Refresh now, or the section's own refresh
    /// for an engine read only on a click.
    static func refreshStep(_ engine: String, title: String) -> String {
        refreshesOnClick(engine)
            ? "Choose the refresh button beside \(title)." : "Choose Refresh now."
    }

    /// A weekly window that resets within this many seconds counts as expiring soon.
    static let expiringWithin: TimeInterval = 86_400
    /// The least percent of its week an account must have left to count as expiring soon.
    static let expiringLeast: Double = 20
    /// The most accounts the Expiring soon lines name.
    static let expiringMost = 2

    /// One other engine's accounts as the status lists them, under the name the menu shows.
    struct EngineEntry: Equatable {
        var engine: String
        var title: String
        var accounts: [EngineAccountSnapshot]
    }

    /// The engines other than Claude that the status lists with at least one account, in the
    /// menu's order.
    static func engineEntries(_ snapshot: StatusSnapshot) -> [EngineEntry] {
        guard let engines = snapshot.engines else { return [] }
        return engineTitles.compactMap { item in
            guard item.engine != Engine.claude, let accounts = engines[item.engine]?.accounts,
                !accounts.isEmpty
            else { return nil }
            return EngineEntry(engine: item.engine, title: item.title, accounts: accounts)
        }
    }

    static func engineTitle(_ engine: String) -> String {
        engineTitles.first { $0.engine == engine }?.title ?? Display.safe(engine, limit: 32)
    }

    /// One section per engine with an account: Claude's rows as they are, then each other engine.
    static func sections(
        _ snapshot: StatusSnapshot, claudeRows: [RowModel], others: [EngineEntry],
        _ inputs: MenuInputs
    ) -> [EngineSectionModel] {
        var out: [EngineSectionModel] = []
        if !claudeRows.isEmpty {
            // The rows match the status's accounts one for one, as `accounts` builds them.
            let ages = meterAges(snapshot, claudeRows, now: inputs.now)
            out.append(
                EngineSectionModel(
                    engine: Engine.claude, title: engineTitle(Engine.claude),
                    ageText: ageText(ages.max()), rows: claudeRows))
        }
        for entry in others {
            let staleAfter = staleAfterSeconds(entry.engine, snapshot: snapshot, inputs)
            var rows: [RowModel] = []
            var ages: [Int] = []
            for account in entry.accounts {
                let age = engineAge(account, now: inputs.now, generatedAt: snapshot.generatedAt)
                let row = engineRow(
                    account, engine: entry.title, age: age, staleAfter: staleAfter, now: inputs.now,
                    limitedAt: snapshot.limitedAtPercent,
                    refreshStep: refreshStep(entry.engine, title: entry.title))
                if case .meters = row.body, let age { ages.append(age) }
                rows.append(row)
            }
            out.append(
                EngineSectionModel(
                    engine: entry.engine, title: entry.title, ageText: ageText(ages.max()),
                    rows: rows, refreshesOnClick: refreshesOnClick(entry.engine)))
        }
        return out
    }

    /// The ages of the readings behind the rows that draw meters. The rows match the status's
    /// accounts one for one, as `accounts` builds them.
    static func meterAges(_ snapshot: StatusSnapshot, _ rows: [RowModel], now: Date) -> [Int] {
        zip(snapshot.accounts, rows).compactMap { account, row -> Int? in
            guard case .meters = row.body else { return nil }
            return trueAge(stored: account.readingsAge, now: now, generatedAt: snapshot.generatedAt)
        }
    }

    static func ageText(_ seconds: Int?) -> String? {
        seconds.map { "Read " + MenuFormat.ago(seconds: $0) }
    }

    /// Seconds after which a row of another engine is stale: the age a pick of that engine refuses
    /// (`EngineSpec.pickAgeMinutes`), so a row never looks fresh that a pick leaves out. An engine
    /// the table does not know keeps the refresh-interval bound.
    static func staleAfterSeconds(_ engine: String, snapshot: StatusSnapshot, _ inputs: MenuInputs)
        -> Double
    {
        guard let spec = EngineTable.spec(for: engine) else {
            return staleAfterSeconds(backgroundMinutes: inputs.backgroundMinutes)
        }
        let minutes = spec.pickAgeMinutes(readingMaxMinutes: snapshot.maxReadingAgeMinutes)
        return Double(minutes) * 60
    }

    /// How old an account's reading of another engine is, from the newest read time of its
    /// windows: its age when the status was written plus the file's own age, as a Claude row's.
    static func engineAge(_ a: EngineAccountSnapshot, now: Date, generatedAt: Date?) -> Int? {
        guard let readAt = a.windows.compactMap(\.readAt).max() else { return nil }
        guard let generatedAt else {
            return Int(min(max(0, now.timeIntervalSince(readAt)), 1e12))
        }
        let stored = Int(min(max(0, generatedAt.timeIntervalSince(readAt)), 1e12))
        return trueAge(stored: stored, now: now, generatedAt: generatedAt)
    }

    /// A row of another engine: its meters, an unreadable account's reason and fix, or the note
    /// a Claude row shows before its first reading. It carries no email and no role badge.
    static func engineRow(
        _ a: EngineAccountSnapshot, engine: String, age: Int?, staleAfter: Double, now: Date,
        limitedAt: Double, refreshStep: String = "Choose Refresh now."
    ) -> RowModel {
        var notes: [RowNote] = []
        var dimmed = false
        let body: RowBody
        if let unavailable = a.unavailable {
            body = .error(
                unavailableModel(
                    unavailable, engine: engine, label: a.label, refreshStep: refreshStep))
        } else if let weekly = a.window(WindowName.sevenDay), let used = weekly.usedPercent {
            body = .meters(
                engineMeters(a, weekly: weekly, used: used, now: now, limitedAt: limitedAt))
            if let group = a.modelGroup {
                notes.append(
                    RowNote(text: "Model group: \(Display.safe(group, limit: 64)).", style: .info))
            }
            if a.allowed == false {
                notes.append(
                    RowNote(text: "Limited: the vendor says ordinary use is closed.", style: .limit)
                )
            } else if a.isLimited(now: now) {
                let until = a.limited?.resetsAt.map { " until " + MenuFormat.when($0, now: now) }
                notes.append(RowNote(text: "Limited\(until ?? "").", style: .limit))
            }
            if let age, Double(age) > staleAfter {
                dimmed = true
                notes.append(
                    RowNote(text: "Last read \(MenuFormat.ago(seconds: age)).", style: .warning))
            }
        } else {
            body = .note("Reading accounts")
        }
        return RowModel(
            label: shownLabel(a.label), email: nil, roleBadge: "", isMain: false, endBadge: nil,
            inUseText: nil, body: body, notes: notes, dimmed: dimmed)
    }

    static func engineMeters(
        _ a: EngineAccountSnapshot, weekly: SnapshotStoredWindow, used: Double, now: Date,
        limitedAt: Double
    ) -> MetersModel {
        let label = shownLabel(a.label)
        let resetWords =
            weekly.resetsAt.map { ", " + MenuFormat.resetClause($0, now: now, short: false) } ?? ""
        let week = MeterModel(
            name: weeklyTitle, kind: .solid(clamp(used) / 100),
            tone: tone(used, limitedAt: limitedAt),
            valueText: MenuFormat.percent(used) + " used",
            accessibilityLabel: "\(label), weekly" + resetWords,
            accessibilityValue: MenuFormat.percent(used) + " used")
        var fiveHour: MeterModel?
        var fiveReset: Date?
        if let five = a.window(WindowName.fiveHour), let fu = five.usedPercent {
            fiveReset = five.resetsAt
            let words =
                five.resetsAt.map { ", " + MenuFormat.resetClause($0, now: now, short: true) } ?? ""
            fiveHour = MeterModel(
                name: WindowName.fiveHourTitle, kind: .solid(clamp(fu) / 100),
                tone: tone(fu, limitedAt: limitedAt),
                valueText: MenuFormat.percent(fu) + " used",
                accessibilityLabel: "\(label), \(WindowName.fiveHourTitle)" + words,
                accessibilityValue: MenuFormat.percent(fu) + " used")
        }
        return MetersModel(
            fiveHour: fiveHour, all: week, fable: nil,
            resetText: resetText(
                five: fiveReset, weekly: weekly.resetsAt, now: now, weeklyTitle: weeklyTitle),
            resetMoments: [fiveReset, weekly.resetsAt])
    }

    /// Why an account cannot be read, in the menu's words, with the steps and the command the
    /// status names when it is one this app shows.
    static func unavailableModel(
        _ u: SnapshotUnavailable, engine: String, label: String = "",
        refreshStep: String = "Choose Refresh now."
    ) -> ErrorModel {
        let command = fixCommand(u, label: label)
        let title: String
        let text: String
        var step = "Run the command below and follow what it says."
        var last = [refreshStep]
        switch u.code {
        case "no_reading":
            title = "No reading"
            text = "Not read yet, or the last read failed."
            step = "Run the command below to see why."
        case "signed_out":
            title = "Signed out"
            text = "\(engine) is signed out."
            step = "Run the command below and sign in."
        case "version_untested":
            title = "Version untested"
            text = "This \(engine) version is outside the tested versions."
        case "model_group_missing":
            title = "Model group missing"
            text = "The model group named for this account is not in its last reading."
            step = "Run the command below to judge the most used group."
        case "unknown":
            title = "Sign-in unknown"
            text = "The last read could not tell the sign-in."
        case "account_ended":
            title = "Account ended"
            text = "The end date of this account has passed."
            // A refresh never reads an ended account, so no step leads there.
            last = []
        case "no_tested_version":
            title = "Not tested yet"
            text = "\(engine) waits for a tested version of its program."
            // Its refresh refuses until then, so no step leads there.
            last = []
        default:
            title = Self.title(for: u.code)
            text = ""
        }
        let steps = command == nil ? last : ["Open Terminal.", step] + last
        return ErrorModel(
            title: title, text: text, steps: StepsModel(steps: steps, command: command))
    }

    /// The Expiring soon lines: at most two accounts whose weekly window resets within a day with
    /// at least 20 percent of it left, soonest reset first and ties in menu order. Only an
    /// account the menu shows as usable counts: no error, limit or unreadable reason, and a
    /// reading of known age within the stale bound. Each line keeps its account's own terms, and
    /// no percent is summed, averaged or compared, across engines or within one.
    static func expiringLines(
        _ snapshot: StatusSnapshot, others: [EngineEntry], _ inputs: MenuInputs
    ) -> [String] {
        var found: [(resetsAt: Date, order: Int, text: String)] = []
        func consider(
            _ engine: String, _ label: String, _ window: (Double?, Date?), age: Int?,
            staleAfter: Double
        ) {
            guard let used = window.0, let resetsAt = window.1 else { return }
            // A reading of unknown age may be stale, so it does not count.
            guard let age, Double(age) <= staleAfter else { return }
            let until = resetsAt.timeIntervalSince(inputs.now)
            let left = 100 - used
            guard until > 0, until <= expiringWithin, left >= expiringLeast else { return }
            let text =
                "\(engine) \(shownLabel(label)): \(MenuFormat.percent(left)) of this week resets in "
                + MenuFormat.span(seconds: until)
            found.append((resetsAt, found.count, text))
        }
        let claude = engineTitle(Engine.claude)
        for a in snapshot.accounts
        where a.state == "ok" && a.error == nil
            && !a.warnings.contains(where: { $0.code == "stale" })
        {
            consider(
                claude, a.label, (a.weekly?.usedPercent, a.weekly?.resetsAt),
                age: trueAge(
                    stored: a.readingsAge, now: inputs.now, generatedAt: snapshot.generatedAt),
                staleAfter: staleAfterSeconds(backgroundMinutes: inputs.backgroundMinutes))
        }
        for entry in others {
            let staleAfter = staleAfterSeconds(entry.engine, snapshot: snapshot, inputs)
            for a in entry.accounts
            where a.unavailable == nil && a.allowed != false && !a.isLimited(now: inputs.now) {
                let weekly = a.window(WindowName.sevenDay)
                consider(
                    entry.title, a.label, (weekly?.usedPercent, weekly?.resetsAt),
                    age: engineAge(a, now: inputs.now, generatedAt: snapshot.generatedAt),
                    staleAfter: staleAfter)
            }
        }
        // The reset time alone orders them, then the place in the menu, so no percent decides.
        let ordered = found.sorted { ($0.resetsAt, $0.order) < ($1.resetsAt, $1.order) }
        return ordered.prefix(expiringMost).map(\.text)
    }
}
