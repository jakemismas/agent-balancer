import Foundation

public enum MeterTone: Equatable, Sendable {
    case normal, warn, crit
}

public struct MeterModel: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A solid fill: fraction of the cap used, 0 to 1.
        case solid(Double)
        /// With no Fable reading: the span that may be used, and the part that is free.
        case estimate(free: Double, possible: Double)
    }

    public var name: String
    public var kind: Kind
    public var tone: MeterTone
    public var valueText: String
    public var accessibilityLabel: String
    public var accessibilityValue: String
}

public struct RowNote: Equatable, Sendable {
    public enum Style: Equatable, Sendable { case info, warning, limit }
    public var text: String
    public var style: Style
}

public struct StepsModel: Equatable, Sendable {
    public var steps: [String]
    public var command: String?
}

public struct ErrorModel: Equatable, Sendable {
    public var title: String
    public var text: String
    public var steps: StepsModel
    /// True when the Manage accounts window can fix it: its fix action opens the window on the account.
    public var manageable: Bool = false
}

/// How a sign-in warning on a row looks: no mark for a notice, the triangle for a warning and the
/// octagon for an error.
public enum SignInShown: Equatable, Sendable {
    case notice, warning, error

    /// The level the status gives. Any other word, `ok` included, reads as a notice, since the
    /// row only shows a sign-in note when the status carries its warning.
    public init(level: String?) {
        switch level {
        case "warning": self = .warning
        case "error": self = .error
        default: self = .notice
        }
    }
}

/// A row's sign-in warning: its words, its level and the steps with the command to run.
public struct SignInNoteModel: Equatable, Sendable {
    public var level: SignInShown
    public var text: String
    /// No steps and no command when the status carried no command this app accepts.
    public var steps: StepsModel
}

/// The advice to set no-limit for five hours, from the status's `fiveHourSuggestion`.
public struct FiveHourHintModel: Equatable, Sendable {
    /// The short sentence behind the row's Copy button, as its help tag and VoiceOver hint.
    public var rowText: String
    /// The sentence the CLI prints before the command, for the Manage accounts window.
    public var text: String
    public var command: String

    /// The whole sentence the CLI prints.
    public var sentence: String { text + " " + command }

    /// The sentence over the button that runs the command in the Manage accounts window.
    public var buttonText: String { rowText + ". If this plan has none, set it here:" }
}

/// The meters of a row, in the order they draw: five hours, all models, Fable.
public struct MetersModel: Equatable, Sendable {
    public var fiveHour: MeterModel? = nil
    /// The words in the five-hour meter's place when a Claude row draws none.
    public var noFiveHour: String? = nil
    public var all: MeterModel
    public var fable: MeterModel?
    /// The reset line under the meters: the weekly reset alone, or each reset named with its
    /// meter when the five-hour meter shows.
    public var resetText: String?

    /// The meters in the order they draw.
    public var ordered: [MeterModel] { [fiveHour, all, fable].compactMap { $0 } }
}

public enum RowBody: Equatable, Sendable {
    case meters(MetersModel)
    case error(ErrorModel)
    case note(String)
}

public struct RowModel: Equatable, Sendable, Identifiable {
    public var id: String { label }
    public var label: String
    public var email: String?
    public var roleBadge: String
    public var isMain: Bool
    public var endBadge: String?
    /// True when the end badge carries the warning mark (`MenuFormat.endWarns`).
    public var endWarns: Bool = false
    public var inUseText: String?
    public var body: RowBody
    public var notes: [RowNote]
    /// True when the reading is older than twice the refresh interval.
    public var dimmed: Bool
    public var signIn: SignInNoteModel? = nil
    public var fiveHourHint: FiveHourHintModel? = nil
}

/// One row of the Next launch section: the picked account's label with what it is next for at
/// the trailing edge, or the no-room line.
public struct NextRow: Equatable, Sendable {
    public var title: String
    public var detail: String

    public init(title: String, detail: String) {
        self.title = title
        self.detail = detail
    }
}

/// The Next launch section: one row per pick, one row when one account is next for both, and one
/// "No account has room" row with nothing trailing when neither pick has an account.
public struct NextModel: Equatable, Sendable {
    public var rows: [NextRow]

    public init(rows: [NextRow]) { self.rows = rows }

    public static let noRoom = "No account has room"

    public static func picks(all: String?, fable: String?) -> NextModel {
        switch (all, fable) {
        case (nil, nil):
            return NextModel(rows: [NextRow(title: noRoom, detail: "")])
        case (let a?, let f?) where a == f:
            return NextModel(rows: [
                NextRow(
                    title: MenuBuilder.shownLabel(a),
                    detail: "\(WindowName.allModelsTitle) and \(WindowName.fableTitle)")
            ])
        default:
            return NextModel(rows: [
                row(all, WindowName.allModelsTitle), row(fable, WindowName.fableTitle),
            ])
        }
    }

    private static func row(_ label: String?, _ detail: String) -> NextRow {
        guard let label else { return NextRow(title: noRoom, detail: detail) }
        return NextRow(title: MenuBuilder.shownLabel(label), detail: detail)
    }
}

public struct BannerModel: Equatable, Sendable {
    public var text: String
    public var command: String?
    /// A small line under the command, such as the versions an out-of-date tool's notice names.
    public var detail: String? = nil
}

public struct AccountsScreen: Equatable, Sendable {
    public var updatedText: String?
    public var next: NextModel?
    public var banner: BannerModel?
    public var rows: [RowModel]
    /// The notice of an older command line tool, shown under the title.
    public var notice: BannerModel?
    /// The setup above Next launch. The builder leaves it nil: rows mean an account is
    /// registered, and then no setup shows.
    public var setup: SetupChecklist?
    /// One section per engine with an account, Claude's first, whose rows are `rows`. Empty while
    /// only Claude has accounts, so that menu looks as it always did.
    public var sections: [EngineSectionModel] = []
    /// The Expiring soon lines, at most two, shown only beside `sections`.
    public var expiring: [String] = []
}

public struct CardModel: Equatable, Sendable {
    public var title: String
    public var text: String
    public var command: String?
    public var lines: [String]
    /// The notice of an older command line tool, shown under the title.
    public var notice: BannerModel?
}

public enum MenuScreen: Equatable, Sendable {
    case accounts(AccountsScreen)
    case card(CardModel)
    /// The setup alone, in place of the accounts while no account is registered.
    case setup(SetupChecklist, notice: BannerModel? = nil)

    /// The notice of an older command line tool, on any kind of screen.
    public var notice: BannerModel? {
        get {
            switch self {
            case .accounts(let a): a.notice
            case .card(let c): c.notice
            case .setup(_, let notice): notice
            }
        }
        set {
            switch self {
            case .accounts(var a):
                a.notice = newValue
                self = .accounts(a)
            case .card(var c):
                c.notice = newValue
                self = .card(c)
            case .setup(let checklist, _):
                self = .setup(checklist, notice: newValue)
            }
        }
    }

    /// The setup the screen shows, or nil.
    public var checklist: SetupChecklist? {
        switch self {
        case .accounts(let a): a.setup
        case .card: nil
        case .setup(let checklist, _): checklist
        }
    }
}

public enum RefreshState: Equatable, Sendable {
    case idle
    case running
    case failed(String)
    /// A tool at this app's interface or later did not accept the refresh: the screen shows the
    /// rejection's lines, never the tool's usage text.
    case rejected(ToolRejection)
}

/// Every tip text the menu shows. A test lists them and sees none longer than two sentences.
public enum MenuTips {
    public static let fableMeter =
        "Weekly use of the Fable model, read about once a day. With no reading, the dashed span is the most that may be used."
    public static let all = [fableMeter]
}

public struct MenuInputs: Sendable {
    public var configExists: Bool
    /// The number of accounts in `config.json` when it reads as a valid config, else nil.
    public var configAccounts: Int?
    public var cliFound: Bool
    public var cliTried: [String]
    public var status: StatusLoad
    public var now: Date
    public var backgroundMinutes: Int
    /// The refusal, with its fix, of a tool that is there and fails the test, or nil.
    public var cliRefusal: String?
    /// What the last check found when the tool is older than this app, or nil.
    public var olderTool: ToolMismatch?
    /// When the refresh whose failed line shows ended, or nil while no such line shows.
    public var refreshFailedAt: Date?

    public init(
        configExists: Bool, configAccounts: Int? = nil, cliFound: Bool, cliTried: [String],
        status: StatusLoad, now: Date, backgroundMinutes: Int, cliRefusal: String? = nil,
        olderTool: ToolMismatch? = nil, refreshFailedAt: Date? = nil
    ) {
        self.configExists = configExists
        self.configAccounts = configAccounts
        self.cliFound = cliFound
        self.cliTried = cliTried
        self.status = status
        self.now = now
        self.backgroundMinutes = backgroundMinutes
        self.cliRefusal = cliRefusal
        self.olderTool = olderTool
        self.refreshFailedAt = refreshFailedAt
    }
}

public enum MenuBuilder {
    public static let initCommand = "agent-balancer init"
    static let hiddenWarnings: Set<String> = ["key_in_settings", "launch_file_missing"]
    /// The error codes the Manage accounts window fixes.
    static let manageableCodes: Set<String> = ["login_rejected", "token_missing", "not_linked"]

    /// Chooses what the window shows. It is never empty: every path ends in rows, a card or the
    /// setup. A tool older than this app adds one notice with the fix and its own Copy button; the
    /// rows stay as the status file has them.
    public static func screen(_ inputs: MenuInputs) -> MenuScreen {
        var shown = content(inputs)
        // Only a tool that is found can be older; a missing or refused one has its own card.
        if inputs.cliFound, let older = inputs.olderTool { shown.notice = toolNotice(older) }
        return shown
    }

    /// The notice of an out-of-date tool, the same in Manage accounts: what to do, the command
    /// that updates it to copy, then both versions when the tool named its own.
    public static func toolNotice(_ older: ToolMismatch) -> BannerModel {
        BannerModel(text: older.lead, command: older.command, detail: older.detail)
    }

    static func content(_ inputs: MenuInputs) -> MenuScreen {
        // A config.json that reads with no account outweighs a status file that lists some.
        let noAccount = SetupChecklist.noAccountRegistered(
            configExists: inputs.configExists, configAccounts: inputs.configAccounts,
            status: inputs.status)
        if !noAccount, case .newerSchema = inputs.status {
            return .card(
                CardModel(
                    title: "Update agent-balancer",
                    text:
                        "The status file is newer than this app reads. Update agent-balancer and this app.",
                    command: nil, lines: []))
        }
        if !noAccount, case .loaded(let snapshot) = inputs.status,
            !snapshot.accounts.isEmpty || !engineEntries(snapshot).isEmpty
        {
            return .accounts(accounts(snapshot, inputs))
        }
        if !inputs.cliFound, let refusal = inputs.cliRefusal {
            return .card(
                CardModel(
                    title: "agent-balancer refused", text: refusalText(refusal), command: nil,
                    lines: []))
        }
        if !inputs.cliFound {
            return .card(
                CardModel(
                    title: "agent-balancer not found",
                    text: "The app looks only in these places.", command: nil,
                    lines: inputs.cliTried))
        }
        // Only while no account is registered does the setup stand where the set-up card was.
        if noAccount { return .setup(SetupChecklist.first) }
        if case .unreadable(let text) = inputs.status {
            return .card(
                CardModel(title: "Status unavailable", text: text, command: nil, lines: []))
        }
        return .card(
            CardModel(
                title: "Reading accounts", text: "The first reading takes a minute.", command: nil,
                lines: []))
    }

    /// Seconds after which a row's reading is stale: two refresh intervals, worked out in `Double`
    /// so no interval can overflow.
    static func staleAfterSeconds(backgroundMinutes: Int) -> Double {
        Double(backgroundMinutes) * 120
    }

    static func accounts(_ snapshot: StatusSnapshot, _ inputs: MenuInputs) -> AccountsScreen {
        let staleAfter = staleAfterSeconds(backgroundMinutes: inputs.backgroundMinutes)
        let rows = snapshot.accounts.map {
            row(
                $0, staleAfter: staleAfter, showFable: snapshot.showFable, now: inputs.now,
                generatedAt: snapshot.generatedAt, limitedAt: snapshot.limitedAtPercent)
        }
        var banner: BannerModel?
        if let b = snapshot.banner {
            banner = BannerModel(text: plain(b.text), command: command(in: b.text))
        } else if let a = snapshot.accounts.first(where: { $0.error?.code == "settings_changed" }),
            let e = a.error
        {
            banner = BannerModel(text: plain(e.text), command: command(in: e.text))
        }
        var next: NextModel?
        // Next launch names Claude's picks, so a menu with no Claude account leaves it out.
        if let n = snapshot.next, !snapshot.accounts.isEmpty {
            next = NextModel.picks(all: n.all.label, fable: n.fable.label)
        }
        var updated: String?
        // The status poll rewrites the time after a failed refresh, so the title says when it failed.
        if let failed = inputs.refreshFailedAt {
            let age = Int(min(max(0, inputs.now.timeIntervalSince(failed)), 1e12))
            updated = "Refresh failed " + MenuFormat.ago(seconds: age)
        } else if let at = snapshot.generatedAt {
            let age = Int(inputs.now.timeIntervalSince(at))
            updated = "Updated " + MenuFormat.ago(seconds: age)
        }
        var screen = AccountsScreen(updatedText: updated, next: next, banner: banner, rows: rows)
        let others = engineEntries(snapshot)
        if !others.isEmpty {
            screen.sections = sections(snapshot, claudeRows: rows, others: others, inputs)
            screen.expiring = expiringLines(snapshot, others: others, inputs)
        }
        return screen
    }

    /// Texts carry commands in backticks; the screen shows them without the marks, through the
    /// display-safe pass because a status file can be rewritten.
    static func plain(_ text: String) -> String {
        Display.safe(text.replacingOccurrences(of: "`", with: ""), limit: 400)
    }

    /// The lookup's refusal of the tool as a screen shows it: whole, so its fix is never cut, and
    /// without the backticks around its commands.
    static func refusalText(_ text: String) -> String {
        Display.safe(text.replacingOccurrences(of: "`", with: ""), limit: 4096)
    }

    /// An account label from the status file, as the screen shows it.
    static func shownLabel(_ label: String) -> String {
        Display.safe(label, limit: 64)
    }

    /// The command inside the first pair of backticks, when it starts with the tool's name.
    static func command(in text: String) -> String? {
        let pieces = text.split(separator: "`", omittingEmptySubsequences: false)
        guard pieces.count >= 3 else { return nil }
        let candidate = String(pieces[1])
        return allowedCommand(candidate)
    }

    private static let fixedCommands: Set<String> = [
        "agent-balancer init", "agent-balancer doctor", "agent-balancer refresh",
        "agent-balancer link --accept-source-change",
    ]
    private static let labelVerbs: Set<String> = ["login", "link"]

    /// Accepts only a fixed command or a login or link verb with one safe label.
    static func allowedCommand(_ candidate: String) -> String? {
        if fixedCommands.contains(candidate) { return candidate }
        let parts = candidate.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "agent-balancer", labelVerbs.contains(String(parts[1])),
            safeLabel(String(parts[2]))
        else { return nil }
        return candidate
    }

    /// The status's sign-in command when it is exactly Claude Code's own `claude auth login` or
    /// `agent-balancer login` with the account's own safe label; anything else gives nil.
    public static func allowedSignInCommand(_ command: String?, label: String) -> String? {
        guard let command else { return nil }
        if command == "claude auth login" { return command }
        guard safeLabel(label), command == "agent-balancer login \(label)" else { return nil }
        return command
    }

    /// The status's five-hour command when it is exactly the one command that sets no-limit for
    /// this account's own safe label.
    static func allowedFiveHourCommand(_ command: String, label: String) -> String? {
        guard safeLabel(label), command == FiveHourSuggestion.command(label: label) else {
            return nil
        }
        return command
    }

    static func safeLabel(_ label: String) -> Bool {
        guard let first = label.unicodeScalars.first, label.count <= 64 else { return false }
        let alnum = CharacterSet.alphanumerics
        guard alnum.contains(first), first.isASCII else { return false }
        return label.unicodeScalars.allSatisfy {
            $0.isASCII && (alnum.contains($0) || $0 == "-" || $0 == "_" || $0 == ".")
        }
    }

    /// The text of an error row without its own title repeated at its start ("Login rejected. Sign
    /// in again." or "Login rejected, or the plan has ended." under "Login rejected"), so the
    /// screen says it once. A leading sentence or clause goes, and the rest starts with a capital.
    /// A text that is only the title becomes empty, and a screen shows no line for it.
    static func text(_ text: String, under title: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let bare = trimmed.hasSuffix(".") ? String(trimmed.dropLast()) : trimmed
        if bare.compare(title, options: [.caseInsensitive]) == .orderedSame { return "" }
        for separator in [". ", ": ", ", "] {
            let lead = title + separator
            guard trimmed.count > lead.count,
                trimmed.prefix(lead.count).compare(lead, options: [.caseInsensitive])
                    == .orderedSame
            else { continue }
            let rest = trimmed.dropFirst(lead.count).drop(while: { $0 == " " })
            guard let first = rest.first else { continue }
            return first.uppercased() + rest.dropFirst()
        }
        return text
    }

    static func title(for code: String) -> String {
        let words = Display.safe(code, limit: 64).replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// Steps that name an action only the menu has, so the Manage accounts window leaves them out.
    static let menuOnlySteps: Set<String> = ["Choose Refresh now."]

    /// The steps for a code. A login account is the default folder's own sign-in: it has no
    /// folder of its own to relabel, and `agent-balancer login` refuses it.
    static func steps(
        code: String, label: String, kind: String? = nil, signInCommand: String? = nil
    ) -> StepsModel {
        let ok = safeLabel(label)
        if code == "login_expiring" {
            return StepsModel(
                steps: [
                    "Open Terminal.", "Run the command below and sign in.", "Choose Refresh now.",
                ], command: allowedSignInCommand(signInCommand, label: label))
        }
        switch (code, kind == Kind.login) {
        case ("login_rejected", true):
            return StepsModel(
                steps: ["Open Terminal.", "Run claude and sign in again.", "Choose Refresh now."],
                command: nil)
        case ("wrong_account", true):
            return StepsModel(
                steps: [Messages.signExpectedBackInLogin, "Choose Refresh now."], command: nil)
        default: break
        }
        switch code {
        case "login_rejected", "token_missing":
            return StepsModel(
                steps: [
                    "Open Terminal.", "Run the command below and sign in.", "Choose Refresh now.",
                ],
                command: ok ? "agent-balancer login \(label)" : nil)
        case "not_linked":
            return StepsModel(
                steps: [
                    "Open Terminal.", "Run the command below and type the label when asked.",
                    "Choose Refresh now.",
                ], command: ok ? "agent-balancer link \(label)" : nil)
        case "wrong_account":
            return StepsModel(
                steps: [Messages.signExpectedBackIn, "Choose Refresh now."], command: nil)
        default:
            return StepsModel(
                steps: ["Fix what the message says.", "Choose Refresh now."], command: nil)
        }
    }

    static func row(
        _ a: AccountSnapshot, staleAfter: Double, showFable: Bool = false, now: Date? = nil,
        generatedAt: Date? = nil, limitedAt: Double = SnapshotSettings.defaultLimitedAtPercent
    ) -> RowModel {
        let isMain = a.role == "main"
        var endBadge: String?
        var endWarns = false
        if let ends = a.endsAt, !ends.isEmpty {
            endBadge = "ends " + MenuFormat.endDay(ends, now: now)
            endWarns = MenuFormat.endWarns(ends, now: now)
        } else if a.endingSoon {
            endBadge = "ending soon"
            // With no date the end may be weeks away, so the mark waits until the account ends.
            endWarns = a.state == "ended"
        }
        var inUse: String?
        if let n = a.inUse?.count, n > 0 { inUse = "\(n) in use" }

        var notes: [RowNote] = []
        var signInNote: SignInNoteModel?
        var hint: FiveHourHintModel?
        let readingAge = trueAge(stored: a.readingsAge, now: now, generatedAt: generatedAt)
        let ageStale = Double(readingAge ?? 0) > staleAfter
        var dimmed = false
        let body: RowBody
        if a.state == "error", let e = a.error, e.code != "settings_changed" {
            // The window has nothing to change for a login account.
            let shownTitle = title(for: e.code)
            body = .error(
                ErrorModel(
                    title: shownTitle, text: text(plain(e.text), under: shownTitle),
                    steps: steps(code: e.code, label: a.label, kind: a.kind),
                    manageable: manageableCodes.contains(e.code) && a.kind != Kind.login))
        } else if a.state == "ended" {
            body = .note(plain(a.error?.text ?? "Account ended."))
        } else if let weekly = a.weekly, let used = weekly.usedPercent {
            body = .meters(
                meters(
                    a, weekly: weekly, used: used, showFable: showFable, now: now,
                    limitedAt: limitedAt))
            if a.state == "limited" {
                let until = a.limited?.until.map { " until " + MenuFormat.when($0) } ?? ""
                notes.append(RowNote(text: "Limited\(until).", style: .limit))
            }
            var hasStaleWarning = false
            for w in a.warnings where !hiddenWarnings.contains(w.code) {
                if w.code == "login_expiring" {
                    if signInNote == nil { signInNote = signIn(a, text: plain(w.text)) }
                    continue
                }
                if w.code == "stale" { hasStaleWarning = true }
                notes.append(RowNote(text: plain(w.text), style: .warning))
            }
            hint = fiveHourHint(a)
            if ageStale {
                dimmed = true
                if !hasStaleWarning, let age = readingAge {
                    notes.append(
                        RowNote(text: "Last read \(MenuFormat.ago(seconds: age)).", style: .warning)
                    )
                }
            }
        } else if a.error?.code == "settings_changed" {
            body = .note("Paused until the settings fix above.")
        } else {
            body = .note("Reading accounts")
        }
        return RowModel(
            label: shownLabel(a.label), email: a.email.map { Display.safe($0) },
            roleBadge: isMain ? "main" : "pool", isMain: isMain, endBadge: endBadge,
            endWarns: endWarns, inUseText: inUse, body: body, notes: notes, dimmed: dimmed,
            signIn: signInNote, fiveHourHint: hint)
    }

    /// A reading's age as the status stored it plus the file's own age, so a stalled writer cannot
    /// keep a reading young. A file dated after `now` adds nothing, so a clock set back never
    /// makes a reading younger than the file says.
    static func trueAge(stored: Int?, now: Date?, generatedAt: Date?) -> Int? {
        guard let stored, let now, let generatedAt else { return stored }
        let sinceWritten = now.timeIntervalSince(generatedAt)
        guard sinceWritten > 0 else { return stored }
        let sum = stored.addingReportingOverflow(Int(min(sinceWritten, 1e12)))
        return sum.overflow ? Int.max : sum.partialValue
    }

    /// The sign-in warning of a row: the status's own words, its level, and the steps with the
    /// command only when the command is one this app accepts.
    static func signIn(_ a: AccountSnapshot, text: String) -> SignInNoteModel {
        let steps = steps(
            code: "login_expiring", label: a.label, kind: a.kind, signInCommand: a.signIn?.command)
        return SignInNoteModel(
            level: SignInShown(level: a.signIn?.level), text: text,
            steps: steps.command == nil ? StepsModel(steps: [], command: nil) : steps)
    }

    /// The five-hour advice of a row, or nil when there is none or its command is not the one
    /// command this app accepts. Nil too before the week is read: the advice comes from the
    /// account's history, which after a change of email is an earlier sign-in's.
    static func fiveHourHint(_ a: AccountSnapshot) -> FiveHourHintModel? {
        guard a.weekly?.usedPercent != nil, let s = a.fiveHourSuggestion,
            let command = allowedFiveHourCommand(s.command, label: a.label)
        else { return nil }
        let since = LoginKind.shortDate(s.since)
        return FiveHourHintModel(
            rowText: "No 5-hour limit seen since \(since)",
            text: "No five-hour window seen since \(since). If this plan has none, run:",
            command: command)
    }

    /// The words in the five-hour meter's place: the setting's, or a reading's without the window.
    static let noFiveHourLimit = "No 5-hour limit"
    static let noFiveHourUse = "No 5-hour use reported"

    /// Whether a person has set that the account's plan has no five-hour limit.
    static func noFiveHourLimitIsSet(_ a: AccountSnapshot) -> Bool {
        a.noLimit?.contains(WindowName.fiveHour) == true
    }

    /// A bar's tone: critical from the lower of 95 and `limitedAt`, where the tool counts the
    /// account as limited, and warning from 80 below that.
    static func tone(_ used: Double, limitedAt: Double) -> MeterTone {
        if used >= min(95, limitedAt) { return .crit }
        if used >= 80 { return .warn }
        return .normal
    }

    static func meters(
        _ a: AccountSnapshot, weekly: SnapshotWindow, used: Double, showFable: Bool = false,
        now: Date? = nil, limitedAt: Double = SnapshotSettings.defaultLimitedAtPercent
    ) -> MetersModel {
        let label = shownLabel(a.label)
        let reset = weekly.resetsAt
        let resetWords = reset.map { ", resets " + MenuFormat.when($0) } ?? ""
        let allModels = MeterModel(
            name: WindowName.allModelsTitle, kind: .solid(clamp(used) / 100),
            tone: tone(used, limitedAt: limitedAt),
            valueText: MenuFormat.percent(used) + " used",
            accessibilityLabel: "\(label), all models" + resetWords,
            accessibilityValue: MenuFormat.percent(used) + " used")
        var fiveHour: MeterModel?
        var fiveReset: Date?
        // Drawn with the setting on too, since the tool counts a window the reading holds.
        if let five = a.fiveHour, let fu = five.usedPercent {
            fiveReset = five.resetsAt
            let words = five.resetsAt.map { ", resets " + MenuFormat.resetWhen($0, now: now) } ?? ""
            fiveHour = MeterModel(
                name: WindowName.fiveHourTitle, kind: .solid(clamp(fu) / 100),
                tone: tone(fu, limitedAt: limitedAt),
                valueText: MenuFormat.percent(fu) + " used",
                accessibilityLabel: "\(label), \(WindowName.fiveHourTitle)" + words,
                accessibilityValue: MenuFormat.percent(fu) + " used")
        }
        var fable: MeterModel?
        if showFable, let f = a.fable {
            let fableReset = f.resetsAt ?? reset
            let fableResetWords = fableReset.map { ", resets " + MenuFormat.when($0) } ?? ""
            if let fu = f.usedPercent {
                fable = MeterModel(
                    name: WindowName.fableTitle, kind: .solid(clamp(fu) / 100), tone: .normal,
                    valueText: MenuFormat.percent(fu) + " used",
                    accessibilityLabel: "\(label), \(WindowName.fableTitle)" + fableResetWords,
                    accessibilityValue: MenuFormat.percent(fu) + " of the Fable cap used")
            } else if f.source == "estimate" || f.guaranteedLeftPercentOfCap != nil {
                let free = clamp(f.guaranteedLeftPercentOfCap ?? 0)
                let possible = 100 - free
                let text = "up to " + MenuFormat.percent(possible) + " used (est.)"
                fable = MeterModel(
                    name: WindowName.fableTitle,
                    kind: .estimate(free: free / 100, possible: possible / 100),
                    tone: .normal, valueText: text,
                    accessibilityLabel: "\(label), \(WindowName.fableTitle), estimate"
                        + fableResetWords,
                    accessibilityValue: text + " of the Fable cap")
            }
        }
        return MetersModel(
            fiveHour: fiveHour,
            noFiveHour: fiveHour != nil
                ? nil : noFiveHourLimitIsSet(a) ? noFiveHourLimit : noFiveHourUse,
            all: allModels, fable: fable,
            resetText: resetText(five: fiveHour == nil ? nil : fiveReset, weekly: reset, now: now))
    }

    /// One "Resets <time>" for the weekly window alone. With the five-hour meter, each reset is
    /// named with its meter, so two times never read as one.
    static func resetText(
        five: Date?, weekly: Date?, now: Date?, weeklyTitle: String = WindowName.allModelsTitle
    ) -> String? {
        switch (five, weekly) {
        case (nil, nil): return nil
        case (nil, let w?): return "Resets " + MenuFormat.when(w)
        case (let f?, nil):
            return WindowName.fiveHourTitle + " resets " + MenuFormat.resetWhen(f, now: now)
        case (let f?, let w?):
            return WindowName.fiveHourTitle + " resets " + MenuFormat.resetWhen(f, now: now)
                + " \u{00B7} " + weeklyTitle + " resets "
                + MenuFormat.when(w)
        }
    }

    static func clamp(_ v: Double) -> Double { min(100, max(0, v)) }
}
