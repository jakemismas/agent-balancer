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
    /// The short sentence that names since when no window was seen.
    public var rowText: String
    /// The sentence the CLI prints before the command, for the Manage accounts window.
    public var text: String
    public var command: String

    /// The whole sentence the CLI prints.
    public var sentence: String { text + " " + command }

    /// The help tag of the menu row's words: when no window was seen, and where to set the limit.
    public var rowHelp: String { rowText + ". If the plan has none, set that in Manage accounts." }

}

/// The meters of a row, in the order they draw: five hours, all models, Fable.
public struct MetersModel: Equatable, Sendable {
    public var fiveHour: MeterModel? = nil
    /// The words in the five-hour meter's place when a Claude row draws none.
    public var noFiveHour: String? = nil
    /// The help tag of those words, set where the tool detected the missing limit.
    public var noFiveHourHelp: String? = nil
    public var all: MeterModel
    public var fable: MeterModel?
    /// The reset line under the meters: the weekly reset alone, or each reset named with its
    /// meter when the five-hour meter shows.
    public var resetText: String?
    /// The instants that line names, five-hour first and weekly second, so a line whose words
    /// change only because the day turned reads as the same reset.
    public var resetMoments: [Date?] = []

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
    /// True when the reading is stale: older than twice the refresh interval for a Claude row, and
    /// older than a pick accepts for a row of another engine.
    public var dimmed: Bool
    public var signIn: SignInNoteModel? = nil
    public var fiveHourHint: FiveHourHintModel? = nil
}

/// One row of the Next launch section: the model that the pick is for, then the account it
/// names. An account of nil means no account has room for that model. The model is empty on the
/// one line for no account at all.
public struct NextRow: Equatable, Sendable {
    public var model: String
    public var account: String?

    public init(model: String, account: String?) {
        self.model = model
        self.account = account
    }

    /// What VoiceOver reads for the row: the model, the word before the name, then the name.
    public var spoken: String {
        let tail = account.map { "\(NextModel.accountPrefix) \($0)" } ?? NextModel.noRoom
        return model.isEmpty ? tail : "\(model) \(tail)"
    }
}

/// The Next launch section: one row per pick, one row when one account is next for both, and one
/// "No account has room" row with no model when neither pick has an account.
public struct NextModel: Equatable, Sendable {
    public var rows: [NextRow]

    public init(rows: [NextRow]) { self.rows = rows }

    public static let noRoom = "No account has room"

    /// The word that tells the account from the model, in the view and in what VoiceOver reads.
    public static let accountPrefix = "Account:"

    public static func picks(all: String?, fable: String?) -> NextModel {
        switch (all, fable) {
        case (nil, nil):
            return NextModel(rows: [NextRow(model: "", account: nil)])
        case (let a?, let f?) where a == f:
            return NextModel(rows: [
                NextRow(
                    model: "\(WindowName.allModelsTitle) and \(WindowName.fableTitle)",
                    account: MenuBuilder.shownLabel(a))
            ])
        default:
            return NextModel(rows: [
                row(all, WindowName.allModelsTitle), row(fable, WindowName.fableTitle),
            ])
        }
    }

    private static func row(_ label: String?, _ model: String) -> NextRow {
        NextRow(model: model, account: label.map(MenuBuilder.shownLabel))
    }
}

public struct BannerModel: Equatable, Sendable {
    public var text: String
    public var command: String?
    /// A small line under the command, such as the versions an out-of-date tool's notice names.
    public var detail: String? = nil
    /// True when the text names the command that accepts changed hooks, which the window runs
    /// after it lists them. The tool never names it while a setting switches hooks off.
    public var reviewsHooks = false

    /// The command whose text shows the Review hooks button.
    static let acceptCommand = "agent-balancer link --accept-source-change"

    /// A banner for the tool's own text, with the button that only the accept text earns.
    init(settingsText text: String) {
        self.text = MenuBuilder.plain(text)
        command = MenuBuilder.command(in: text)
        reviewsHooks = text.contains(Self.acceptCommand)
    }

    init(text: String, command: String?, detail: String? = nil) {
        self.text = text
        self.command = command
        self.detail = detail
    }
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
    /// The first error line of the last status poll while `config.json` cannot be read, or nil.
    public var configError: String?

    public init(
        configExists: Bool, configAccounts: Int? = nil, cliFound: Bool, cliTried: [String],
        status: StatusLoad, now: Date, backgroundMinutes: Int, cliRefusal: String? = nil,
        olderTool: ToolMismatch? = nil, refreshFailedAt: Date? = nil, configError: String? = nil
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
        self.configError = configError
    }
}

public enum MenuBuilder {
    public static let initCommand = "agent-balancer init"
    static let hiddenWarnings: Set<String> = ["key_in_settings", "launch_file_missing"]
    /// The error codes the Manage accounts window fixes.
    static let manageableCodes: Set<String> = ["login_rejected", "token_missing", "not_linked"]

    /// True for an error the window has a fix for: a sign-in or link of a token or folder account,
    /// and the plan the tool says can be accepted, which any account kind has.
    static func opensManage(_ e: SnapshotIssue, kind: String?) -> Bool {
        if e.code == StateCode.planChanged.rawValue { return e.text == Messages.planChanged }
        return manageableCodes.contains(e.code) && kind != Kind.login
    }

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

    /// The install steps of the guide: Homebrew 7 refuses an untrusted tap's formula, so the tap
    /// and the trust come before the install.
    static let installCommands = [
        "brew tap jakemismas/tap",
        "brew trust --formula jakemismas/tap/agent-balancer",
        "brew install jakemismas/tap/agent-balancer",
    ]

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
                        "The command line tool is newer than this app. Replace the app from the new zip, then choose Refresh now.",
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
                    text:
                        "Install it in Terminal with the three commands below, then choose Refresh now. The app looks only in the places listed after them.",
                    command: installCommands.joined(separator: "\n"), lines: inputs.cliTried))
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

    /// Seconds after which a Claude row's reading is stale: two refresh intervals, worked out in
    /// `Double` so no interval can overflow.
    static func staleAfterSeconds(backgroundMinutes: Int) -> Double {
        Double(backgroundMinutes) * 120
    }

    /// A refresh keeps a reading younger than this, so a younger one never reads as stale.
    static let readAgainAfterSeconds = 900

    static func accounts(_ snapshot: StatusSnapshot, _ inputs: MenuInputs) -> AccountsScreen {
        let staleAfter = staleAfterSeconds(backgroundMinutes: inputs.backgroundMinutes)
        let rows = snapshot.accounts.map {
            row(
                $0, staleAfter: staleAfter, showFable: snapshot.showFable, now: inputs.now,
                generatedAt: snapshot.generatedAt, limitedAt: snapshot.limitedAtPercent,
                documentBanner: snapshot.banner != nil)
        }
        var banner: BannerModel?
        // No Copy button: for a missing file the tool's fix would register one account only.
        if let error = inputs.configError, !error.isEmpty {
            banner = BannerModel(text: plain(error), command: nil)
        } else if !inputs.cliFound {
            // The rows stay: a launcher can still run a tool that the app refuses, and the card
            // would hide numbers that are right.
            if let refusal = inputs.cliRefusal {
                banner = BannerModel(text: refusalText(refusal), command: command(in: refusal))
            } else {
                banner = BannerModel(
                    text: "agent-balancer not found.", command: nil,
                    detail: inputs.cliTried.joined(separator: ", "))
            }
        } else if let b = snapshot.banner {
            banner = BannerModel(settingsText: b.text)
        } else if let a = snapshot.accounts.first(where: { $0.error?.code == "settings_changed" }),
            let e = a.error
        {
            banner = BannerModel(settingsText: e.text)
        }
        var next: NextModel?
        // Next launch names Claude's picks, so a menu with no Claude account leaves it out.
        if let n = snapshot.next, !snapshot.accounts.isEmpty, inputs.configError == nil {
            next = NextModel.picks(all: n.all.label, fable: n.fable.label)
        }
        var updated: String?
        // The status poll rewrites the time after a failed refresh, so the title says when it failed.
        if let failed = inputs.refreshFailedAt {
            let age = Int(min(max(0, inputs.now.timeIntervalSince(failed)), 1e12))
            updated = "Refresh failed " + MenuFormat.ago(seconds: age)
        } else if let oldest = meterAges(snapshot, rows, now: inputs.now).max(),
            engineEntries(snapshot).isEmpty, oldest >= readAgainAfterSeconds
        {
            // The file is rewritten every minute and reads no account, so its age says nothing.
            updated = ageText(oldest)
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

    /// The first command inside a pair of backticks that this app accepts: a text can name a
    /// setting before it names the command.
    static func command(in text: String) -> String? {
        let pieces = text.split(separator: "`", omittingEmptySubsequences: false)
        guard pieces.count >= 3 else { return nil }
        // The odd pieces are the ones inside a pair of marks.
        return stride(from: 1, to: pieces.count - 1, by: 2).lazy
            .compactMap { allowedCommand(String(pieces[$0])) }.first
    }

    private static let fixedCommands: Set<String> = [
        "agent-balancer init", "agent-balancer doctor", "agent-balancer refresh",
        "agent-balancer link --accept-source-change",
        "agent-balancer link --accept-source-change --all",
    ]
    private static let labelVerbs: Set<String> = ["login"]

    /// Accepts only a fixed command or a login or link verb with one safe label.
    static func allowedCommand(_ candidate: String) -> String? {
        if fixedCommands.contains(candidate) { return candidate }
        let parts = candidate.split(separator: " ", omittingEmptySubsequences: false)
        if parts.count == 4, parts[0] == "agent-balancer", parts[1] == "link",
            parts[2] == "--repair", safeLabel(String(parts[3]))
        {
            return candidate
        }
        if parts.count == 4, parts[0] == "agent-balancer", parts[1] == "login",
            parts[3] == "--browser", safeLabel(String(parts[2]))
        {
            return candidate
        }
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
    /// in again." or "Login rejected: sign in again." under "Login rejected"), so the screen says
    /// it once. A leading sentence or clause goes, and the rest starts with a capital.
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
        // A bare `claude` goes through the launcher, which picks an account, so the sign-in
        // runs Claude Code's own command.
        case ("login_rejected", true):
            return StepsModel(
                steps: [
                    "Open Terminal.", "Run the command below and sign in.", "Choose Refresh now.",
                ], command: SignIn.command(kind: Kind.login, label: label))
        case ("wrong_account", true):
            return StepsModel(
                steps: ["Open Terminal.", Messages.signExpectedBackInLogin, "Choose Refresh now."],
                command: SignIn.command(kind: Kind.login, label: label))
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
                    "Press Open Manage accounts below.",
                    "Press Share settings there, read the list and confirm.",
                ], command: nil)
        case "wrong_account":
            // A folder account signs in through the browser form of `login`.
            return StepsModel(
                steps: [Messages.signExpectedBackIn, "Choose Refresh now."],
                command: kind == Kind.folder
                    ? allowedCommand("agent-balancer login \(label) --browser") : nil)
        default:
            return StepsModel(
                steps: ["Fix what the message says.", "Choose Refresh now."], command: nil)
        }
    }

    /// The steps for the reply that held no 5-hour use while one is stored. The condition stands
    /// in the step, since one odd reply is enough to show this text.
    static func noFiveHourSteps(_ e: SnapshotIssue, label: String) -> StepsModel? {
        guard e.code == "check_failed", e.text == ReadingStore.noFiveHourText,
            let command = allowedFiveHourCommand(
                FiveHourSuggestion.command(label: label), label: label)
        else { return nil }
        return StepsModel(
            steps: [
                "Open Terminal.", "If the plan has no 5-hour limit, run the command below.",
                "Choose Refresh now.",
            ], command: command)
    }

    static func row(
        _ a: AccountSnapshot, staleAfter: Double, showFable: Bool = false, now: Date? = nil,
        generatedAt: Date? = nil, limitedAt: Double = SnapshotSettings.defaultLimitedAtPercent,
        documentBanner: Bool = true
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
        // A settings change of every account is one banner. With no banner for the document, the
        // code is one account's own error, such as a broken link, and its row names the fix.
        if a.state == "error", let e = a.error, e.code != "settings_changed" || !documentBanner {
            // The window has nothing to change for a login account.
            let shownTitle = title(for: e.code)
            var shownSteps =
                noFiveHourSteps(e, label: a.label)
                ?? steps(code: e.code, label: a.label, kind: a.kind)
            if e.code == "settings_changed", let fix = command(in: e.text) {
                shownSteps = StepsModel(
                    steps: ["Open Terminal.", "Run the command below.", "Choose Refresh now."],
                    command: fix)
            }
            body = .error(
                ErrorModel(
                    title: shownTitle, text: text(plain(e.text), under: shownTitle),
                    steps: shownSteps,
                    manageable: opensManage(e, kind: a.kind)))
        } else if a.state == "ended" {
            body = .note(plain(a.error?.text ?? "Account ended."))
        } else if let weekly = a.weekly, let used = weekly.usedPercent {
            body = .meters(
                meters(
                    a, weekly: weekly, used: used, showFable: showFable, now: now,
                    limitedAt: limitedAt))
            if a.state == "limited" {
                if let end = a.limited?.until, MenuFormat.limitHasEnded(end, now: now) {
                    let words = MenuFormat.limitEnd(
                        MenuFormat.when(end, now: now), until: end, now: now)
                    notes.append(RowNote(text: "Limit \(words).", style: .info))
                } else {
                    let until =
                        a.limited?.until.map { " until " + MenuFormat.when($0, now: now) } ?? ""
                    notes.append(RowNote(text: "Limited\(until).", style: .limit))
                }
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
        guard a.role == Role.main, a.weekly?.usedPercent != nil, let s = a.fiveHourSuggestion,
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

    /// When the tool decided from the readings that a pool account's plan has no five-hour limit,
    /// and the person set nothing.
    static func noFiveHourLimitDetectedSince(_ a: AccountSnapshot) -> Date? {
        guard a.role != Role.main, a.noLimit == nil,
            a.noLimitDetected?.contains(WindowName.fiveHour) == true
        else { return nil }
        return a.noLimitDetectedSince
    }

    /// The help tag of the row's words when the tool detected the missing limit: since when, and
    /// how to correct it.
    static func noFiveHourDetectedHelp(_ a: AccountSnapshot, since: Date) -> String {
        let when = LoginKind.shortDate(since)
        let fix =
            safeLabel(a.label)
            ? "run in Terminal: " + ManageBuilder.noLimitOffCommand(a.label)
            : "set no-limit to none for this account in Terminal"
        return
            "The tool detected this from the readings since \(when). If the plan has the limit, \(fix)."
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
        let detectedSince = noFiveHourLimitDetectedSince(a)
        let reset = weekly.resetsAt
        let resetWords =
            reset.map { ", " + MenuFormat.resetClause($0, now: now, short: false) } ?? ""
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
            let words =
                five.resetsAt.map { ", " + MenuFormat.resetClause($0, now: now, short: true) } ?? ""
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
            let fableResetWords =
                fableReset.map { ", " + MenuFormat.resetClause($0, now: now, short: false) } ?? ""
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
                ? nil
                : noFiveHourLimitIsSet(a) || detectedSince != nil
                    ? noFiveHourLimit : noFiveHourUse,
            noFiveHourHelp: fiveHour == nil && !noFiveHourLimitIsSet(a)
                ? detectedSince.map { noFiveHourDetectedHelp(a, since: $0) } : nil,
            all: allModels, fable: fable,
            resetText: resetText(five: fiveHour == nil ? nil : fiveReset, weekly: reset, now: now),
            resetMoments: [fiveHour == nil ? nil : fiveReset, reset])
    }

    /// One "Resets <time>" for the weekly window alone, and "Reset at <time>" once that time has
    /// passed. With the five-hour meter, each reset is named with its meter, so two times never
    /// read as one.
    static func resetText(
        five: Date?, weekly: Date?, now: Date?, weeklyTitle: String = WindowName.allModelsTitle
    ) -> String? {
        func clause(_ date: Date, short: Bool) -> String {
            MenuFormat.resetClause(date, now: now, short: short)
        }
        switch (five, weekly) {
        case (nil, nil): return nil
        case (nil, let w?):
            let words = clause(w, short: false)
            return words.prefix(1).uppercased() + words.dropFirst()
        case (let f?, nil):
            return WindowName.fiveHourTitle + " " + clause(f, short: true)
        case (let f?, let w?):
            return WindowName.fiveHourTitle + " " + clause(f, short: true)
                + " \u{00B7} " + weeklyTitle + " " + clause(w, short: false)
        }
    }

    static func clamp(_ v: Double) -> Double { min(100, max(0, v)) }
}
