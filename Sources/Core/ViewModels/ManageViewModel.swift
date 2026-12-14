import Foundation
import Observation

/// How a Sign in button behaves. `run` starts the command. `showCommand` starts nothing and shows
/// the command with a Copy button.
public enum SignInMode: Equatable, Sendable {
    case run
    case showCommand
}

/// The sign-in mode per panel. A token account signs in with `claude setup-token`, which hung with
/// no terminal in the one run observed, so its button shows the command. A folder account signs in
/// with `claude auth login`, which does finish, so its button runs `login <label> --browser`.
public struct ManageSettings: Equatable, Sendable {
    public var tokenSignIn: SignInMode
    public var folderSignIn: SignInMode

    public init(tokenSignIn: SignInMode = .showCommand, folderSignIn: SignInMode = .run) {
        self.tokenSignIn = tokenSignIn
        self.folderSignIn = folderSignIn
    }
}

public enum EndChoice: Equatable, Sendable {
    case never
    case soon
    /// A day written `YYYY-MM-DD`.
    case on(String)
}

/// The eight command shapes the window runs, and no others. `arguments` is nil when an input
/// fails the same rules the tool applies, so nothing odd reaches the tool as an argument. No case
/// holds a token, and none can build `link`, `unlink`, `config clear-main`, a change of email or
/// label, or `--paste`. `config set-main` is here because it only gives an account the main role
/// and its reserve and takes protection from no account; whatever shares hooks or moves
/// protection keeps its typed consent in a terminal.
public enum ManageCommand: Equatable, Sendable {
    case add(label: String, email: String?, kind: String, end: EndChoice)
    case removeAccount(label: String)
    case setEnds(label: String, date: String?)
    case setEndingSoon(label: String, on: Bool)
    case login(label: String)
    case loginBrowser(label: String)
    case setShowFable(Bool)
    case setMain(label: String)

    public static let toolName = "agent-balancer"

    /// The argument array after the tool's name, or nil when an input is not acceptable.
    public func arguments(now: Date = Date()) -> [String]? {
        switch self {
        case .add(let label, let email, let kind, let end):
            guard ConfigValidator.isValidLabel(label), Kind.addable.contains(kind)
            else { return nil }
            var args = ["add", label]
            if kind == Kind.folder { args += ["--kind", Kind.folder] }
            if let email, !email.isEmpty {
                guard ConfigValidator.isPlainEmail(email) else { return nil }
                args += ["--email", email]
            }
            switch end {
            case .never: break
            case .soon: args.append("--ending-soon")
            case .on(let date):
                guard ConfigValidator.isTodayOrLater(date, now: now) else { return nil }
                args += ["--ends", date]
            }
            return args
        case .removeAccount(let label):
            return ConfigValidator.isValidLabel(label) ? ["remove", label] : nil
        case .setEnds(let label, let date):
            guard ConfigValidator.isValidLabel(label) else { return nil }
            guard let date else { return ["config", "set", label, "ends", "none"] }
            guard ConfigValidator.isTodayOrLater(date, now: now) else { return nil }
            return ["config", "set", label, "ends", date]
        case .setEndingSoon(let label, let on):
            guard ConfigValidator.isValidLabel(label) else { return nil }
            return ["config", "set", label, "ending-soon", on ? "true" : "false"]
        case .login(let label):
            return ConfigValidator.isValidLabel(label) ? ["login", label] : nil
        case .loginBrowser(let label):
            return ConfigValidator.isValidLabel(label) ? ["login", label, "--browser"] : nil
        case .setShowFable(let on):
            return ["config", "set", MenuSettings.showFableKey, on ? "true" : "false"]
        case .setMain(let label):
            return ConfigValidator.isValidLabel(label) ? ["config", "set-main", label] : nil
        }
    }

    /// The command as a person would type it, for the bottom bar and for Copy.
    public func display(now: Date = Date()) -> String? {
        arguments(now: now).map { ([Self.toolName] + $0).joined(separator: " ") }
    }
}

/// Every tip text the window shows. A test lists them and sees none longer than two sentences.
public enum ManageTips {
    public static let tokenEmail =
        "Typed when you added it. A token cannot report its email, so this is not checked."
    public static let tokenFile =
        "Its token, once saved, sits in a file under ~/.agent-balancer. The tool uses it only while no other user can read that file."
    public static let endingSoon =
        "Used up first unless it has no 5-hour reading. Treated as ended once its plan drops."
    public static let endsOn = "Set only a date you know, because launches stop after that day."
    public static let addFolder =
        "Full sign-in in its own folder. Needed for connectors and Remote Control."
    public static let addTokenRun =
        "Opens your browser. The token goes straight to its file and is never shown, then one short check reads its use."
    public static let addTokenCommand =
        "Adds the account, then shows the command that signs it in. The token goes straight to its file and is never shown."
    /// Add main role's tip: `config set-main` adds the role and moves it from no other account.
    public static let addMainRole =
        "Gives this account the main role and its reserve. Other main accounts keep theirs."

    public static func tokenSignIn(mode: SignInMode, email: String?) -> String {
        let who = email.map { " Sign in as \($0)." } ?? ""
        switch mode {
        case .run: return "Opens your browser for a new one-year token." + who
        case .showCommand: return "Shows the command that gets a new one-year token." + who
        }
    }

    public static func folderSignIn(email: String?) -> String {
        "Opens your browser." + (email.map { " Sign in as \($0)." } ?? "")
    }

    public static func sharedSettings(label: String) -> String {
        "Approve linking in Terminal: agent-balancer link \(label)"
    }

    /// Samples of every tip, with the longest dynamic parts, for the length test.
    public static func all(email: String = "spare-b@example.com", label: String = "spare-b")
        -> [String]
    {
        [
            tokenEmail, tokenFile, endingSoon, endsOn, addFolder, addTokenRun, addTokenCommand,
            addMainRole,
            tokenSignIn(mode: .run, email: email), tokenSignIn(mode: .showCommand, email: email),
            folderSignIn(email: email), sharedSettings(label: label),
        ]
    }
}

/// One line of the account list.
public struct ManageListRow: Equatable, Sendable, Identifiable {
    public var id: String { label }
    public var label: String
    public var subtitle: String
    public var signedIn: Bool
    public var isMain: Bool
    public var accessibilityLabel: String
}

/// The sign-in control of a panel. In `showCommand` mode the view shows `command` with a Copy
/// button and starts nothing.
public struct SignInControl: Equatable, Sendable {
    public var title: String
    public var mode: SignInMode
    public var command: String
    public var enabled: Bool
}

public struct RemoveControl: Equatable, Sendable {
    public var enabled: Bool
    /// Set for a main account: the command to run in Terminal instead.
    public var terminalCommand: String?
}

/// Add main role, on a pool account's Role row: it runs `config set-main <label>`, which adds the
/// main role and takes it from no other account.
public struct AddMainRoleControl: Equatable, Sendable {
    public var enabled: Bool
}

/// One line of a group in an account's details: its name and its value in words, never blank.
/// VoiceOver reads it as one element, name first.
public struct DetailRow: Equatable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }

    public var spoken: String { "\(name), \(value)" }
}

/// The Account group of an account's details.
public struct AccountRows: Equatable, Sendable {
    public var label: DetailRow
    public var kind: DetailRow
    public var role: DetailRow
    public var email: DetailRow
    public var plan: DetailRow

    public var all: [DetailRow] { [label, kind, role, email, plan] }
}

/// One usage window in an account's details: its bar as the menu draws it, its percentage used
/// and its reset, or words for a window the status holds no reading for.
public struct UsageRow: Equatable, Sendable, Identifiable {
    /// The window's name as the reading stores it.
    public var id: String
    public var name: String
    /// Nil when the status holds no reading for the window.
    public var meter: MeterModel?
    /// The percentage used, or why there is none.
    public var value: String
    /// "Resets Mon 9:00 AM", or nil when the reading holds no reset.
    public var reset: String?
    /// The row as one element: "Weekly all models, 42 percent used, resets Monday 9 AM".
    public var spoken: String
}

public struct ManagePanel: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case token, folder, login }

    public var label: String
    public var kind: Kind
    public var roleBadge: String
    public var isMain: Bool
    public var emailTip: String?
    public var signInText: String
    public var signedIn: Bool
    public var signInTip: String?
    public var signIn: SignInControl?
    /// A problem to show under Sign-in, such as `wrong_account`, with its steps.
    public var problem: ErrorModel?
    public var tokenTip: String?
    public var folderPath: String?
    public var sharedText: String?
    public var sharedOK: Bool
    public var sharedTip: String?
    public var linkCommand: String?
    public var ends: EndChoice
    public var canChangeEnds: Bool
    public var endingSoonTip: String
    public var endsOnTip: String
    public var remove: RemoveControl?
    /// Why a folder that is not signed in offers no Sign in, shown in the button's place.
    public var signInNote: String? = nil
    /// The Terminal command that fixes what `signInNote` says, shown with a Copy button.
    public var signInNoteCommand: String? = nil
    /// The sign-in's end warning, with the command that signs in again.
    public var expiring: SignInNoteModel? = nil
    /// The advice to set no-limit for five hours, with its command.
    public var fiveHour: FiveHourHintModel? = nil
    /// Label, kind, role, email and plan.
    public var account = AccountRows(
        label: DetailRow(name: "Label", value: ""), kind: DetailRow(name: "Kind", value: ""),
        role: DetailRow(name: "Role", value: ""), email: DetailRow(name: "Email", value: ""),
        plan: DetailRow(name: "Plan", value: ""))
    /// Five hours, weekly all models and Fable, then every other window the status holds.
    public var usage: [UsageRow] = []
    /// When the usage was last read.
    public var lastChecked = DetailRow(name: "Last checked", value: ManageBuilder.notYet)
    /// The earliest end Claude Code documents for the sign-in.
    public var expires = DetailRow(name: "Expires", value: ManageBuilder.notKnown)
    /// How near that end is, with the warning's words when the row has one.
    public var warning = DetailRow(name: "Warning level", value: ManageBuilder.noWarning)
    /// The level the warning's mark shows, nil for none.
    public var warningLevel: SignInShown? = nil
    /// The command that signs the account in again, when one applies and no other line shows it.
    public var fixCommand: String? = nil
    /// The five-hour no-limit setting.
    public var noLimit = DetailRow(name: "No 5-hour limit", value: "Off")
    /// Add main role, on a pool account only.
    public var addMainRole: AddMainRoleControl? = nil
    /// On a main account, the Terminal command that takes its main role off, which the window
    /// shows with a Copy button and never runs.
    public var clearMainCommand: String? = nil
    /// The main account's reserve line, nil on any other account.
    public var reserve: DetailRow? = nil
    /// The live sessions on the account.
    public var inUse = DetailRow(name: "In use", value: ManageBuilder.notKnown)
    /// Whether a window's limit holds the account, and until when.
    public var limited = DetailRow(name: "Limited", value: ManageBuilder.notLimited)
    /// The later end Claude Code documents for the sign-in, when it gives a range.
    public var latestEnd = DetailRow(name: "Latest end", value: ManageBuilder.notKnown)
    /// The end marker in words, which a login account's panel shows in place of the choices.
    public var endsText = DetailRow(name: "Ends", value: "Never")
    /// Every warning the row carries, by its kind with its own words, or one row for none.
    public var warnings = [DetailRow(name: "Warnings", value: ManageBuilder.noWarning)]
}

public struct ManageBar: Equatable, Sendable {
    public var command: String
    public var ok: Bool
    /// The tool's first output line on success, or its scrubbed error text.
    public var text: String
    public var at: Date
    /// Set when a current tool did not accept the command: the bar shows its lines, and `text`
    /// holds them as one line.
    public var rejection: ToolRejection?

    public init(
        command: String, ok: Bool, text: String, at: Date, rejection: ToolRejection? = nil
    ) {
        self.command = command
        self.ok = ok
        self.text = text
        self.at = at
        self.rejection = rejection
    }
}

/// The line under the Add form: a run's error in red, or why Add is off.
public struct AddNote: Equatable, Sendable {
    public var text: String
    public var isError: Bool

    public init(text: String, isError: Bool) {
        self.text = text
        self.isError = isError
    }
}

/// An end date the panel's date picker is part way through editing. Nothing runs until the edit
/// ends.
public struct EndDateEdit: Equatable, Sendable {
    public var label: String
    public var date: String

    public init(label: String, date: String) {
        self.label = label
        self.date = date
    }
}

public struct AddDraft: Equatable, Sendable {
    public enum Stage: Equatable, Sendable { case form, added }

    public var label = ""
    public var email = ""
    public var kind = Kind.token
    public var end: EndChoice = .never
    public var endDate = ""
    public var stage = Stage.form
    public var error: String?

    public init(endDate: String = "") { self.endDate = endDate }
}

public struct AddStep: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable { case done, todo }

    public var id: Int
    public var title: String
    public var command: String?
    public var state: State
    /// A button that runs the step: nil when the step shows a command to copy or has no action.
    public var action: ManageCommand?
    public var actionTitle: String?
    public var actionEnabled: Bool
    /// Why the step's button is off when the panel says why too.
    public var note: String?

    public init(
        id: Int, title: String, command: String?, state: State, action: ManageCommand?,
        actionTitle: String?, actionEnabled: Bool, note: String? = nil
    ) {
        self.id = id
        self.title = title
        self.command = command
        self.state = state
        self.action = action
        self.actionTitle = actionTitle
        self.actionEnabled = actionEnabled
        self.note = note
    }
}

public struct RemoveDraft: Equatable, Sendable {
    public var label: String
    public var typed = ""
    public var text: String
    /// The kind and email of the account the sheet was opened for, so the consent text and the
    /// account removed stay the same one.
    public var kind: String?
    public var email: String?

    public init(label: String, text: String, kind: String? = nil, email: String? = nil) {
        self.label = label
        self.text = text
        self.kind = kind
        self.email = email
    }
}

/// The state behind the Manage accounts window. It reads `status.json` and whether `config.json`
/// is there, runs one agent-balancer command per change, and writes no file itself. It is off,
/// with a one-line reason, when the app's own environment carries the chat-shell variable.
@MainActor @Observable
public final class ManageViewModel {
    public private(set) var accounts: [AccountSnapshot] = []
    public private(set) var notice: String?
    public private(set) var generatedAt: Date?
    public private(set) var busy = false
    public private(set) var bar: ManageBar?
    /// The "Show Fable meter" setting as the status file holds it.
    public private(set) var showFable = false
    /// The first line of the error of the last attempt to change that setting, if it failed.
    public private(set) var fableError: String?
    /// Set when that attempt failed because a current tool did not accept it: the window shows
    /// its lines beside the setting.
    public private(set) var fableRejection: ToolRejection?
    /// The value the failed change asked for; a later reading at that value clears the error.
    private var fableFailedTarget: Bool?
    /// True when the tool's mismatch failed that change, so the error goes once a check finds
    /// the tool current.
    private var fableFailedOnMismatch = false
    /// True when the last command failed on the tool's mismatch.
    @ObservationIgnored private var lastRunMismatch = false
    /// What the last check found when the tool is older than this app: the window shows it once,
    /// with its fix, and turns off only the settings that need the newer tool.
    public private(set) var olderTool: ToolMismatch?
    /// The setup while no account is registered, or nil once one is.
    public private(set) var setup: SetupChecklist?
    /// The account whose Sign-in group the panel brings into view, with VoiceOver's focus, when
    /// the menu's fix opens the window on it; nil once the panel has done so.
    public private(set) var revealSignIn: String?
    /// Whether `config.json` was there at the last read: `add` fails until `init` has made it.
    private var hasConfig = false
    public var selection: String?
    public var add: AddDraft?
    public var removeSheet: RemoveDraft?
    /// The date the "On" end choice holds before the person picks one.
    public var endsDate: String
    /// The end date the panel's picker is part way through editing, if any.
    public private(set) var endDateEdit: EndDateEdit?
    /// An end of that edit came while another command ran, so it is saved once that one is done.
    @ObservationIgnored private var endWaits = false

    @ObservationIgnored public let settings: ManageSettings
    @ObservationIgnored private let reader: StatusReader
    @ObservationIgnored private let runner: CLIRunner
    @ObservationIgnored private let context: ToolContext
    @ObservationIgnored private let clock: @Sendable () -> Date
    @ObservationIgnored let timeoutSeconds: Double
    /// A sign-in waits on the person in the browser, so it gets far longer than a change.
    @ObservationIgnored let loginTimeoutSeconds: Double
    /// Counts the Add sheets opened, so a command that finishes after its sheet closed knows it.
    @ObservationIgnored private var addSheetCount = 0
    /// Shows the app in the Dock and the app switcher (true) or takes it out (false). The app
    /// sets its activation policy here; a test records the calls.
    @ObservationIgnored private let dock: @MainActor (Bool) -> Void

    public init(
        context: ToolContext, runner: CLIRunner? = nil, settings: ManageSettings = ManageSettings(),
        clock: @escaping @Sendable () -> Date = { Date() }, timeoutSeconds: Double = 60,
        loginTimeoutSeconds: Double = 600, dock: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.context = context
        self.reader = StatusReader(context: context)
        self.runner = runner ?? CLIRunner(context: context)
        self.settings = settings
        self.clock = clock
        self.timeoutSeconds = timeoutSeconds
        self.loginTimeoutSeconds = loginTimeoutSeconds
        self.dock = dock
        self.endsDate = ManageFormat.isoDay(clock())
        reload()
    }

    // MARK: Off state

    /// One line saying why every action is disabled, or nil when management is on.
    public var offReason: String? {
        if context.inChatShell { return "Management is off: this app was started from a chat." }
        let tool = runner.lookup()
        if let refusal = tool.refusal {
            return "Management is off: " + MenuBuilder.refusalText(refusal)
        }
        if tool.found == nil { return "Management is off: agent-balancer was not found." }
        return nil
    }

    public var isOn: Bool { offReason == nil }
    public var canAct: Bool { isOn && !busy }

    /// False until `init` has made `config.json`, since `add` fails before it.
    var registered: Bool { hasConfig }

    /// The plus button: on while a command could run and `add` would not fail for want of setup.
    public var canAdd: Bool { canAct && registered }

    /// True while the last check found a tool too old for `config set menu.showFable`.
    public var fableNeedsNewerTool: Bool {
        guard let tool = olderTool?.tool,
            let arguments = ManageCommand.setShowFable(!showFable).arguments()
        else { return false }
        return tool.speaks < ToolInterface.needed(arguments)
    }

    // MARK: Reading

    public func reload() {
        let found = runner.lookup().found
        let older = runner.olderTool(at: found)
        if older != olderTool { olderTool = older }
        if fableFailedOnMismatch, let found, runner.version(at: found)?.isCurrent == true {
            clearFableError()
        }
        let configExists = reader.configExists()
        let configAccounts = reader.validConfig()?.accounts.count
        let load = reader.load()
        hasConfig = configExists
        // The files the menu reads, by the menu's own rule, so both show the setup together.
        setup = SetupChecklist.make(
            configExists: configExists, configAccounts: configAccounts, status: load)
        switch load {
        case .loaded(let snapshot):
            accounts = snapshot.accounts.filter { ConfigValidator.isValidLabel($0.label) }
            generatedAt = snapshot.generatedAt
            showFable = snapshot.showFable
            if fableError != nil, fableFailedTarget == showFable { clearFableError() }
            notice = accounts.isEmpty ? Self.noAccounts : nil
        case .missing:
            accounts = []
            showFable = false
            notice = Self.noAccounts
        case .unreadable(let text):
            accounts = []
            showFable = false
            notice = text
        case .newerSchema:
            accounts = []
            showFable = false
            notice = "Update agent-balancer."
        }
        // A config.json that registers no account leaves the rows of an older status behind,
        // and one that registers some is still being read while the status lists none.
        if configAccounts == 0 { accounts = [] }
        var listsNone = false
        switch load {
        case .missing: listsNone = true
        case .loaded(let snapshot): listsNone = snapshot.accounts.isEmpty
        case .unreadable, .newerSchema: break
        }
        if let count = configAccounts, count > 0, listsNone { notice = Self.reading }
        // The setup says how to register the first account, and before `init` the plus is off.
        if setup != nil, notice == Self.noAccounts { notice = nil }
        if let current = selection, !accounts.contains(where: { $0.label == current }) {
            selection = nil
        }
        if selection == nil { selection = accounts.first?.label }
        // An earlier run's error no longer says why nothing can run once management is off.
        if !isOn, add?.error != nil { add?.error = nil }
    }

    static let noAccounts = "No accounts yet. Use the plus button."
    static let reading = "Reading accounts. The first reading takes a minute."

    /// Opens the window on one account, as the menu's fix action does. A row the window fixes
    /// by signing in or linking, as that action offers, opens on its Sign-in group.
    public func select(_ label: String) {
        refreshEndsDate()
        reload()
        guard let account = accounts.first(where: { $0.label == label }) else { return }
        selection = label
        revealSignIn = ManageBuilder.fixedInSignIn(account) ? label : nil
    }

    /// The panel has brought the Sign-in group into view.
    public func signInRevealed() {
        revealSignIn = nil
    }

    /// True while the window is on screen.
    public private(set) var isOpen = false

    public func windowOpened() {
        isOpen = true
        dock(true)
        refreshEndsDate()
        reload()
    }

    public func windowClosed() {
        isOpen = false
        revealSignIn = nil
        dock(false)
    }

    /// Called when the window becomes key and on each pass of the menu's file loop. While the
    /// window is open it reads the status again, so a sheet follows a `link` run in Terminal.
    public func statusMayHaveChanged() {
        guard isOpen else { return }
        reload()
    }

    public var rows: [ManageListRow] {
        accounts.map { ManageBuilder.listRow($0, now: clock()) }
    }

    public var selected: AccountSnapshot? { accounts.first { $0.label == selection } }

    public var panel: ManagePanel? {
        guard let account = selected else { return nil }
        var panel = ManageBuilder.panel(
            account, settings: settings, now: clock(), checked: generatedAt, canAct: canAct,
            folderPath: ManageBuilder.folderPath(account.label, context: context))
        // While its date is edited, the panel shows the date the edit would save.
        if let edit = endDateEdit, edit.label == account.label, panel.canChangeEnds {
            panel.ends = .on(Display.safe(edit.date, limit: 32))
        }
        return panel
    }

    // MARK: Running commands

    /// Runs one command and shows it with its result in the bottom bar. Returns true on success.
    @discardableResult
    public func run(_ command: ManageCommand) async -> Bool {
        let now = clock()
        lastRunMismatch = false
        guard isOn else { return false }
        guard !busy else { return false }
        guard let arguments = command.arguments(now: now), let shown = command.display(now: now)
        else {
            bar = ManageBar(
                command: "", ok: false, text: "That input is not valid.", at: now)
            return false
        }
        if case .removeAccount(let label) = command {
            let check = removeCheck(label)
            guard check == .ok else {
                bar = ManageBar(
                    command: "", ok: false, text: Self.removeRefusal(check, label: label), at: now)
                return false
            }
        }
        busy = true
        let runner = self.runner
        let timeout: Double
        switch command {
        case .login, .loginBrowser: timeout = loginTimeoutSeconds
        default: timeout = timeoutSeconds
        }
        let result = await Task.detached { Result { try runner.run(arguments, timeout: timeout) } }
            .value
        var ok = false
        var text = ""
        var rejection: ToolRejection?
        switch result {
        case .failure(let error):
            text = ManageViewModel.firstLine(error.localizedDescription)
            lastRunMismatch = error is ToolMismatch
            rejection = error as? ToolRejection
        case .success(let output):
            if output.timedOut {
                text = "The command timed out."
            } else if output.status != 0 {
                let raw = output.stderr.isEmpty ? output.stdout : output.stderr
                var whole = false
                // A remove stop names each command its rerun needs, so the bar keeps all of it.
                if case .removeAccount = command { whole = true }
                let line = ManageViewModel.firstLine(raw, whole: whole)
                text = line.isEmpty ? "Failed (exit \(output.status))." : line
            } else {
                ok = true
                let line = ManageViewModel.firstLine(output.stdout)
                text = line.isEmpty ? "Done." : line
            }
            // A sign-in prints its advice or its opening line first, so the bar picks the line
            // that answers.
            if !output.timedOut {
                var answer: String?
                switch command {
                case .loginBrowser: answer = Self.signInAnswer(output, ok: ok)
                case .login: answer = Self.tokenSignInAnswer(output, ok: ok)
                default: break
                }
                if let answer { text = answer }
            }
        }
        bar = ManageBar(command: shown, ok: ok, text: text, at: clock(), rejection: rejection)
        busy = false
        reload()
        if endWaits {
            endWaits = false
            Task { await finishEndDate() }
        }
        return ok
    }

    /// Sets the Fable meter setting through `config set menu.showFable`. The toggle follows the
    /// file, so a failed run leaves it at the file's value and shows the run's first line.
    public func setShowFable(_ on: Bool) async {
        // Off while the tool is too old for the setting; the window says why and how to fix it.
        guard !fableNeedsNewerTool else { return }
        clearFableError()
        let before = bar
        let ok = await run(.setShowFable(on))
        guard !ok else { return }
        let failure = bar != before ? bar : nil
        let text = failure?.text
        // A reading already at the asked value makes the failure moot.
        guard showFable != on else { return }
        fableError = (text?.isEmpty == false ? text : nil) ?? "Could not change the setting."
        fableRejection = failure?.rejection
        fableFailedTarget = on
        fableFailedOnMismatch = lastRunMismatch
    }

    private func clearFableError() {
        fableError = nil
        fableRejection = nil
        fableFailedTarget = nil
        fableFailedOnMismatch = false
    }

    /// The first line of `text` that is not empty, cut at 240 characters unless `whole`.
    static func firstLine(_ text: String, whole: Bool = false) -> String {
        let line =
            text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        // A second guard: ChildProcess.run already cuts tokens, so no run's text reaches it whole.
        return Display.safe(Scrubber.tokenPass(line), limit: whole ? Int.max : 240)
    }

    /// For `login <label> --browser`: on failure the first line, stdout then stderr, that starts
    /// with "Error " (the tool's error line); on success the "Signed in." line. Nil when there is
    /// none, so the bar keeps the first line.
    static func signInAnswer(_ output: RunOutput, ok: Bool) -> String? {
        let prefix = ok ? "Signed in." : "Error "
        for text in ok ? [output.stdout] : [output.stdout, output.stderr] {
            let lines = text.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if let line = lines.first(where: { $0.hasPrefix(prefix) }) {
                return firstLine(line)
            }
        }
        return nil
    }

    /// For a token account's `login`: how it ended, the saved token and its first check, or when
    /// it stopped before saving the first line, standard error then standard output, that starts
    /// with "Error". Nil when there is none, so the bar keeps the first line.
    static func tokenSignInAnswer(_ output: RunOutput, ok: Bool) -> String? {
        func lines(_ text: String) -> [String] {
            text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let printed = lines(output.stdout)
        let ending = [
            printed.first { $0.hasPrefix("Saved the token") },
            printed.last { $0.hasPrefix("First check") },
        ].compactMap { $0 }
        if !ending.isEmpty { return firstLine(ending.joined(separator: " ")) }
        guard !ok else { return nil }
        for text in [output.stderr, output.stdout] {
            if let line = lines(text).first(where: { $0.hasPrefix("Error") }) {
                return firstLine(line)
            }
        }
        return nil
    }

    /// The panel's Sign in button. In `showCommand` mode it starts nothing. The kind, link and
    /// sign-in state come from a fresh read, not from the panel as it was drawn.
    public func signIn(_ label: String) async {
        reload()
        guard let account = accounts.first(where: { $0.label == label }) else { return }
        switch ManageBuilder.panelKind(account) {
        case .token:
            guard settings.tokenSignIn == .run else { return }
            await run(.login(label: label))
        case .folder:
            guard settings.folderSignIn == .run, account.linked == true,
                ManageBuilder.offersSignIn(ManageBuilder.signInState(account)),
                ManageBuilder.signInBlocked(account) == nil
            else { return }
            await run(.loginBrowser(label: label))
        case .login:
            return
        }
    }

    /// Adds the main role to a pool account with `config set-main <label>`, once a fresh read
    /// still lists it in the pool. Other main accounts keep theirs. An account that is gone, or
    /// main already, runs nothing.
    public func addMainRole(_ label: String) async {
        reload()
        guard let account = accounts.first(where: { $0.label == label }),
            account.role == Role.pool
        else { return }
        await run(.setMain(label: label))
    }

    // MARK: End choice

    /// The one command a change of the end choice runs. The tool keeps one end marker per
    /// account: `ends <date>` clears the soon flag, `ending-soon true` clears the date and
    /// `ends none` clears both, so no change needs a second command.
    nonisolated public static func endCommand(label: String, to choice: EndChoice) -> ManageCommand
    {
        switch choice {
        case .never: return .setEnds(label: label, date: nil)
        case .soon: return .setEndingSoon(label: label, on: true)
        case .on(let date): return .setEnds(label: label, date: date)
        }
    }

    /// Runs the choice's one command after a fresh read still lists the account as one whose end
    /// the window may change. A choice made while that account's date is being edited replaces
    /// the edit.
    public func changeEnds(label: String, to choice: EndChoice) async {
        if endDateEdit?.label == label { endDateEdit = nil }
        let offered = endsDate
        refreshEndsDate()
        reload()
        guard let account = accounts.first(where: { $0.label == label }),
            ManageBuilder.panelKind(account) != .login
        else { return }
        var choice = choice
        // The default the panel offered went stale overnight; send today's instead.
        if case .on(offered) = choice, offered != endsDate, account.endsAt == nil {
            choice = .on(endsDate)
        }
        await run(Self.endCommand(label: label, to: choice))
    }

    /// The default the "On" choice offers never falls before today; a later date the person
    /// picked stays.
    private func refreshEndsDate() {
        let today = ManageFormat.isoDay(clock())
        if endsDate < today { endsDate = today }
    }

    /// One step the panel's date picker reports while its date is edited: the day the field
    /// shows, such as after each digit typed into the year. It runs nothing. A step with no day,
    /// which the field reports when the picker raised a date typed before today to its minimum,
    /// drops the edit, so nothing is saved and the panel shows the stored date again.
    public func stepEndDate(label: String, to date: String) {
        guard ConfigValidator.isValidDate(date) else {
            if endDateEdit?.label == label { endDateEdit = nil }
            return
        }
        endDateEdit = EndDateEdit(label: label, date: date)
    }

    /// The end of the edit: one `config set <label> ends <date>` for the day the field showed when
    /// the edit ended. A day before today, all a raised date can be once midnight has passed,
    /// and the stored day itself save nothing. An end that comes while another command runs is
    /// saved when that command is done.
    public func finishEndDate() async {
        guard let edit = endDateEdit else { return }
        guard !busy else {
            endWaits = true
            return
        }
        let stored = accounts.first { $0.label == edit.label }?.endsAt
        guard ConfigValidator.isTodayOrLater(edit.date, now: clock()), edit.date != stored else {
            endDateEdit = nil
            return
        }
        await changeEnds(label: edit.label, to: .on(edit.date))
    }

    // MARK: Add sheet

    /// Opens the Add sheet. Before `init` it does nothing, so the window shows the setup.
    public func openAdd() {
        guard isOn, registered else { return }
        addSheetCount += 1
        add = AddDraft(endDate: ManageFormat.isoDay(clock()))
    }

    /// Closing waits for a running command, as the sheet's Cancel and Esc do.
    public func closeAdd() {
        guard !busy else { return }
        add = nil
        reload()
    }

    /// Why the Add button is off, or nil when the form can go.
    public func addProblem(_ draft: AddDraft) -> String? {
        if !isOn { return offReason }
        if draft.label.isEmpty { return "Type a label." }
        if !ConfigValidator.isValidLabel(draft.label) {
            return "Use lowercase letters, digits or hyphens."
        }
        if accounts.contains(where: { $0.label == draft.label }) {
            return "That label is already used."
        }
        if !draft.email.isEmpty, !ConfigValidator.isPlainEmail(draft.email) {
            return "That is not an email address."
        }
        if case .on = draft.end, !ConfigValidator.isTodayOrLater(draft.endDate, now: clock()) {
            return "Pick today or a later day."
        }
        return nil
    }

    /// What the sheet shows under the form. Once management is off its reason shows whatever
    /// the form holds, in place of an earlier run's error; otherwise that error, then the form's
    /// problem once a label is typed.
    public func addNote(_ draft: AddDraft) -> AddNote? {
        if let offReason { return AddNote(text: offReason, isError: false) }
        if let error = draft.error { return AddNote(text: error, isError: true) }
        guard draft.stage == .form, !draft.label.isEmpty, let problem = addProblem(draft) else {
            return nil
        }
        return AddNote(text: problem, isError: false)
    }

    public func addCommand(_ draft: AddDraft) -> ManageCommand { ManageBuilder.addCommand(draft) }

    /// "Sign in and add" for a token account, "Create folder" for a folder account. A token
    /// account then signs in when its mode is `run`; in `showCommand` mode the sheet shows the
    /// command and starts nothing.
    public func submitAdd() async {
        guard var draft = add, draft.stage == .form, addProblem(draft) == nil, canAct else {
            return
        }
        let sheet = addSheetCount
        let ok = await run(addCommand(draft))
        // A sheet closed while the command ran stays closed, and no sign-in starts for it.
        guard add != nil, addSheetCount == sheet else { return }
        guard ok else {
            // A tool that went missing during the run leaves the sheet the off reason instead.
            draft.error = isOn ? bar?.text : nil
            add = draft
            return
        }
        draft.stage = .added
        draft.error = nil
        add = draft
        selection = draft.label
        if draft.kind == Kind.token, settings.tokenSignIn == .run {
            await run(.login(label: draft.label))
        }
    }

    /// The steps the sheet lists after the account is added, from the account as the status file
    /// shows it now.
    public func addSteps(_ draft: AddDraft) -> [AddStep] {
        ManageBuilder.addSteps(
            draft, account: accounts.first { $0.label == draft.label }, settings: settings,
            canAct: canAct, now: clock())
    }

    /// Runs a step's button only when a fresh read still offers that step, so a folder that lost
    /// its link or got signed in since the sheet was drawn starts nothing.
    public func runStep(_ step: AddStep) async {
        guard let draft = add, step.action != nil else { return }
        reload()
        guard let current = addSteps(draft).first(where: { $0.id == step.id }),
            current.actionEnabled, let action = current.action, action == step.action
        else { return }
        await run(action)
    }

    // MARK: Remove sheet

    public func openRemove() {
        guard isOn, let account = selected, ManageBuilder.panelKind(account) != .login,
            account.role == Role.pool
        else { return }
        let text: String
        if ManageBuilder.panelKind(account) == .folder {
            text = "It stops getting workers. Its folder, login and chats stay."
        } else {
            text = "It stops getting workers and its token file is deleted. Its chats stay."
        }
        removeSheet = RemoveDraft(
            label: account.label, text: text, kind: account.kind, email: account.email)
    }

    /// Closing waits for a running `remove`, as the sheet's Cancel and Esc do.
    public func closeRemove() {
        guard !busy else { return }
        removeSheet = nil
    }

    public func canConfirmRemove(_ draft: RemoveDraft) -> Bool {
        canAct && draft.typed == draft.label
    }

    /// Runs `remove <label>` only when a fresh read still lists the account as a pool account of
    /// a kind the window removes, with the kind and email the sheet was opened for. Otherwise
    /// nothing runs, the sheet closes, and the panel shows the Terminal command for a main
    /// account. A remove the tool refuses, such as one another remove got to first, closes the
    /// sheet too, and the bar shows the tool's text.
    public func confirmRemove() async {
        guard let draft = removeSheet, canConfirmRemove(draft) else { return }
        let check = removeCheck(draft.label, as: draft)
        guard check == .ok else {
            removeSheet = nil
            if check != .gone { selection = draft.label }
            bar = ManageBar(
                command: "", ok: false, text: Self.removeRefusal(check, label: draft.label),
                at: clock())
            return
        }
        let removed = await run(.removeAccount(label: draft.label))
        // The sheet asked about the account as it was read; after a refusal that may have changed.
        removeSheet = nil
        if removed, selection == draft.label { selection = accounts.first?.label }
    }

    /// What a remove depends on, read again from the status file right before it runs.
    enum RemoveCheck: Equatable {
        case ok, gone, main, other, changed
    }

    /// The role can change while the sheet is open (`config set-main` in Terminal, or a rewritten
    /// status file), so every remove reads the status again first. With the sheet's draft, a
    /// label that now names an account of another kind or email is another account.
    func removeCheck(_ label: String, as draft: RemoveDraft? = nil) -> RemoveCheck {
        reload()
        guard let account = accounts.first(where: { $0.label == label }) else { return .gone }
        if let draft, account.kind != draft.kind || account.email != draft.email {
            return .changed
        }
        if account.role == Role.main { return .main }
        guard account.role == Role.pool, ManageBuilder.panelKind(account) != .login else {
            return .other
        }
        return .ok
    }

    static func removeRefusal(_ check: RemoveCheck, label: String) -> String {
        let safe = Display.safe(label, limit: 32)
        switch check {
        case .gone: return "Nothing was removed: \(safe) is no longer listed."
        case .main:
            return "Nothing was removed: \(safe) is the main account now. Remove it in Terminal."
        case .changed:
            return "Nothing was removed: \(safe) is another account now. Open Remove again."
        case .other, .ok: return "Nothing was removed: \(safe) cannot be removed here."
        }
    }
}

enum ManageFormat {
    static func isoDay(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = LocalTime.zone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// "2026-11-16" becomes "Nov 16, 2026". Anything else goes through the display-safe pass.
    static func longDay(_ iso: String) -> String {
        guard let parts = MenuFormat.dateParts(iso), let short = MenuFormat.dayIfDate(iso) else {
            return Display.safe(iso, limit: 32)
        }
        return "\(short), \(parts.year)"
    }

    /// The calendar day of a moment in the zone the app shows times in.
    static func localDay(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = LocalTime.zone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func clockTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = LocalTime.zone
        f.dateFormat = "h:mm a"
        return f.string(from: date)
    }
}

public enum ManageBuilder {
    static let signedOutCodes: Set<String> = ["login_rejected", "token_missing"]

    static func isSignedOut(_ a: AccountSnapshot) -> Bool {
        guard a.state == "error", let code = a.error?.code else { return false }
        return signedOutCodes.contains(code)
    }

    /// True for a row the menu offers to fix in this window, as its rule does: a token or folder
    /// account in error, signed out, with no token, or not linked.
    static func fixedInSignIn(_ a: AccountSnapshot) -> Bool {
        guard a.state == "error", let code = a.error?.code, a.kind != Kind.login else {
            return false
        }
        return MenuBuilder.manageableCodes.contains(code)
    }

    /// How the window reads an account's sign-in.
    enum SignIn: Equatable, Sendable {
        case signedIn
        /// A check saw it signed out: `login_rejected`, or `token_missing` for a token account.
        case signedOut
        /// A folder that is not linked, or with no evidence that it is signed in.
        case notSignedIn
        /// A check found it signed in to another account (`wrong_account`).
        case otherAccount
        /// A token or login account that has ended.
        case ended
        /// A token or login account whose row has a code that could hide a check that saw it
        /// signed out or could not confirm it, `check_failed` included. A folder whose last check
        /// saw a sign-in that it could not place, or could not confirm as the expected account
        /// because it reported no email, or saw it placed with a doubt since.
        case notConfirmed
    }

    /// A folder counts as signed in only with evidence: it is linked, and its row carries the
    /// plan tier, which the status shows only from a check that placed the expected sign-in in
    /// the folder while no check since says it is gone or unconfirmed. The row's own state and
    /// code must say nothing against the sign-in either; any other row fails closed. The row's
    /// one code can hide the last check's result, so a folder row's `signInCheck` comes first:
    /// another account reads as that whatever the code, and a sign-in the check saw but could not
    /// place offers no Sign in, which `login --browser` would refuse. A linked row with no
    /// `signInCheck` key comes from a writer that kept the tier through a doubt and wrote no
    /// check result, so it reads by the tier alone only while it shows no code that can hide a
    /// doubt or is one (`check_failed`, which such a check may have written over a sign-in it saw);
    /// one that is not linked shows its link step with Sign in off.
    /// A token row has no such evidence, and any code could hide one that says otherwise
    /// (`account_ended` hides them all), so it counts only when it has no code at all. A login row
    /// counts only by its tier, as a folder row does, which the status shows only from a check
    /// made for the account's current email: with no code, or under `plan_changed` or
    /// `duplicate_login`, which say nothing against the sign-in.
    static func signInState(_ a: AccountSnapshot) -> SignIn {
        let folder = panelKind(a) == .folder
        if folder, let seen = a.signInCheck {
            switch SignInSeen(rawValue: seen) {
            case .otherAccount?: return .otherAccount
            case .signedIn?, .signedOut?: break
            case .notConfirmed?, nil: return .notConfirmed
            }
        }
        if isSignedOut(a) { return .signedOut }
        if a.error?.code == StateCode.wrongAccount.rawValue { return .otherAccount }
        guard folder else {
            if a.state == "ended" { return .ended }
            let login = panelKind(a) == .login
            let tierCounts = login && a.planTier != nil
            switch (a.state, a.error?.code) {
            case ("ok", nil), ("limited", nil):
                return !login || tierCounts ? .signedIn : .notConfirmed
            case ("error", "plan_changed"?), ("error", "duplicate_login"?):
                return tierCounts ? .signedIn : .notConfirmed
            default: return .notConfirmed
            }
        }
        if !a.hasSignInCheck, a.linked == true, let code = a.error?.code,
            hidesADoubt.contains(code) || code == StateCode.checkFailed.rawValue
        {
            return .notConfirmed
        }
        let linked = a.linked == true
        if linked, a.planTier != nil, a.signInCheck != SignInSeen.signedOut.rawValue {
            switch (a.state, a.error?.code) {
            case ("ok", nil), ("limited", nil), ("ended", "account_ended"?),
                ("error", "settings_changed"?), ("error", "duplicate_login"?),
                ("error", "plan_changed"?):
                return .signedIn
            default:
                break
            }
        }
        // Placed by the last check and doubted since: still signed in as far as `auth status`
        // knows, so a Sign in would be refused.
        if linked, a.signInCheck == SignInSeen.signedIn.rawValue { return .notConfirmed }
        return .notSignedIn
    }

    /// Codes a row shows over a doubt from a sign-in check (`login_rejected`, `check_failed` or
    /// `wrong_account`): `account_ended`, and every other code the ranking puts above one.
    static let hidesADoubt: Set<String> = {
        let order = Transitions.errorOrder
        let doubts = Transitions.signInDoubted
        let lowest = order.lastIndex { doubts.contains($0.rawValue) } ?? 0
        let above = order[..<lowest].map(\.rawValue).filter { !doubts.contains($0) }
        return Set(above + [StateCode.accountEnded.rawValue])
    }()

    /// A folder offers Sign in only when it is signed out or not signed in; one signed in to
    /// another account needs that account signed out in Terminal first.
    static func offersSignIn(_ state: SignIn) -> Bool {
        state == .signedOut || state == .notSignedIn
    }

    /// Why `login --browser` would refuse a folder whatever its sign-in: an expected email it
    /// cannot pass to claude. Nil when nothing stops it.
    static func signInBlocked(_ a: AccountSnapshot) -> String? {
        guard let email = a.email, !ConfigValidator.isPlainEmail(email) else { return nil }
        return MenuBuilder.plain(Messages.emailNotPlain(a.label))
    }

    /// The text for a folder whose last sign-in check saw a sign-in it could not place.
    static let notPlacedText =
        "The last sign-in check could not confirm the sign-in in this folder."

    /// The text for a folder whose last sign-in check saw a sign-in that reported no email.
    static let noEmailText = MenuBuilder.plain(Messages.signInEmailMissing)

    /// What an ended folder placed by its last check, and doubted since, adds to its end: the
    /// end hides which doubt it was, and a rejected sign-in is one that signing in again fixes.
    static let possiblyRejectedText =
        "Its sign-in has not been confirmed since the last check and may have been rejected. If so, sign in again."

    /// The panel's problem block. Another account reads as `wrong_account` with its steps even
    /// when the row shows another code over it. A folder whose last check could not place its
    /// sign-in says so, whatever code the row shows, and names the missing email when the row's
    /// own error is that one. Otherwise "Sign-in not confirmed" and
    /// "Account ended" give the row's own error as the reason, and an ended folder, which keeps
    /// its sign-in line, gives its own `account_ended` error. An ended folder that reads as
    /// another account's or as not placed says it has ended after that problem, and one placed
    /// and doubted since names a rejected sign-in as a possible cause, with the command that signs
    /// it in again.
    static func problem(_ a: AccountSnapshot, state: SignIn) -> ErrorModel? {
        guard var found = rawProblem(a, state: state) else { return nil }
        found.text = MenuBuilder.text(found.text, under: found.title)
        return found
    }

    private static func rawProblem(_ a: AccountSnapshot, state: SignIn) -> ErrorModel? {
        let folder = panelKind(a) == .folder
        let ended = folder && a.state == "ended" ? endedNote(a) : nil
        func withEnd(_ text: String) -> String { ended.map { text + " " + $0 } ?? text }
        switch state {
        case .otherAccount:
            let code = StateCode.wrongAccount.rawValue
            let text = a.error?.code == code ? a.error?.text : nil
            return ErrorModel(
                title: MenuBuilder.title(for: code),
                text: withEnd(MenuBuilder.plain(text ?? Messages.wrongAccount)),
                steps: windowSteps(code: code, label: a.label, kind: a.kind))
        case .notConfirmed, .ended:
            if folder, a.signInCheck == SignInSeen.notConfirmed.rawValue {
                let noEmail = a.error?.text == Messages.signInEmailMissing
                return ErrorModel(
                    title: MenuBuilder.title(for: StateCode.checkFailed.rawValue),
                    text: withEnd(noEmail ? noEmailText : notPlacedText),
                    steps: StepsModel(steps: [], command: nil))
            }
            guard let e = a.error else { return nil }
            if let ended, a.signInCheck == SignInSeen.signedIn.rawValue {
                let command = terminalCommand("login", a.label).map { $0 + " --browser" }
                return ErrorModel(
                    title: MenuBuilder.title(for: e.code), text: ended + " " + possiblyRejectedText,
                    steps: StepsModel(
                        steps: ["Open Terminal.", "Run the command below and sign in."],
                        command: command))
            }
            return ErrorModel(
                title: MenuBuilder.title(for: e.code), text: MenuBuilder.plain(e.text),
                steps: StepsModel(steps: [], command: nil))
        case .signedIn, .signedOut, .notSignedIn:
            guard folder, a.state == "ended", let e = a.error else { return nil }
            return ErrorModel(
                title: MenuBuilder.title(for: e.code), text: MenuBuilder.plain(e.text),
                steps: StepsModel(steps: [], command: nil))
        }
    }

    /// An ended row's own `account_ended` text, display-safe.
    static func endedNote(_ a: AccountSnapshot) -> String {
        let own = a.error?.code == StateCode.accountEnded.rawValue ? a.error?.text : nil
        return MenuBuilder.plain(own ?? "Account ended.")
    }

    /// The menu's steps for a code and kind, less the ones that name an action only the menu has.
    static func windowSteps(code: String, label: String, kind: String?) -> StepsModel {
        var steps = MenuBuilder.steps(code: code, label: label, kind: kind)
        steps.steps.removeAll { MenuBuilder.menuOnlySteps.contains($0) }
        return steps
    }

    static func panelKind(_ a: AccountSnapshot) -> ManagePanel.Kind {
        switch a.kind {
        case Kind.token: return .token
        case Kind.folder: return .folder
        default: return .login
        }
    }

    static func daysLeft(_ a: AccountSnapshot, now: Date) -> Int? {
        guard let at = a.loginExpiresAt else { return nil }
        return Int((at.timeIntervalSince(now) / 86400).rounded(.down))
    }

    /// A signed-in token's time left by its estimated end: "N days left", "1 day left" or "Less
    /// than a day left". Nil once the estimate has passed, since a token whose probe still works
    /// is signed in whatever the estimate says.
    static func tokenLeftText(_ a: AccountSnapshot, now: Date) -> String? {
        guard let at = a.loginExpiresAt, at > now, let days = daysLeft(a, now: now) else {
            return nil
        }
        switch days {
        case 0: return "Less than a day left"
        case 1: return "1 day left"
        default: return "\(days) days left"
        }
    }

    static func endText(_ a: AccountSnapshot, now: Date) -> String? {
        if let ends = a.endsAt, !ends.isEmpty { return "ends " + MenuFormat.endDay(ends, now: now) }
        if a.endingSoon { return "ending soon" }
        return nil
    }

    /// A folder keeps its sign-in words when its row has ended, so its end says it has.
    static func folderEnded(_ a: AccountSnapshot) -> Bool {
        panelKind(a) == .folder && a.state == "ended"
    }

    /// "ended Nov 1" once its end date has passed, by the rule the status writer ends it by, and
    /// "ended" for a plan that dropped, even with a date still ahead. Every kind's ended row ends
    /// with these words.
    static func endedText(_ a: AccountSnapshot, now: Date) -> String {
        if let ends = a.endsAt, let end = Picker.endsAtEnd(ends), now >= end {
            return "ended " + MenuFormat.endDay(ends, now: now)
        }
        return "ended"
    }

    /// "Signed out at 12:40 PM" on the token panel and "Signed out since today, 12:40 PM" on the
    /// others, from the time the tool first saw the account signed out, when the status has it.
    static func signedOutText(_ kind: ManagePanel.Kind, since: Date?, now: Date) -> String {
        guard let since else { return "Signed out" }
        let time = ManageFormat.clockTime(since)
        let day = ManageFormat.localDay(since)
        let today = day == ManageFormat.localDay(now)
        let shownDay = today ? "today" : MenuFormat.day(day)
        switch kind {
        case .token: return today ? "Signed out at \(time)" : "Signed out on \(shownDay) at \(time)"
        case .folder, .login: return "Signed out since \(shownDay), \(time)"
        }
    }

    /// A paste-ready Terminal command, or nil when the label is not a plain label.
    static func terminalCommand(_ verb: String, _ label: String) -> String? {
        ConfigValidator.isValidLabel(label) ? "agent-balancer \(verb) \(label)" : nil
    }

    /// The command that changes an account's email, which the window never runs: the person
    /// types the address in place of `<address>`.
    static func emailCommand(_ label: String) -> String? {
        terminalCommand("config set", label).map { $0 + " email <address>" }
    }

    /// The folder path a folder panel shows and copies. It is made from the plain label and the
    /// data folder, never taken from the status file, so the clipboard gets only a path the tool
    /// would make.
    public static func folderPath(_ label: String, context: ToolContext) -> String? {
        guard let url = try? FolderPaths.configDir(context: context, label: label) else {
            return nil
        }
        return context.display(url)
    }

    static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    public static func listRow(_ a: AccountSnapshot, now: Date) -> ManageListRow {
        let kind = panelKind(a)
        let state = signInState(a)
        let end = folderEnded(a) ? endedText(a, now: now) : endText(a, now: now)
        func withEnd(_ base: String) -> String { end.map { base + " \u{00B7} " + $0 } ?? base }
        let subtitle: String
        switch state {
        case .signedOut: subtitle = withEnd("Signed out")
        case .notSignedIn: subtitle = withEnd("Not signed in")
        case .otherAccount: subtitle = withEnd("Signed in as another account")
        // A token or login row that ended has nothing else to say, so its end is its line.
        case .ended: subtitle = capitalized(endedText(a, now: now))
        case .notConfirmed: subtitle = withEnd("Sign-in not confirmed")
        case .signedIn:
            switch kind {
            case .login: subtitle = withEnd("Your login")
            case .folder: subtitle = withEnd("Signed in")
            case .token:
                if let end {
                    subtitle = capitalized(end)
                } else {
                    subtitle = tokenLeftText(a, now: now) ?? "Signed in"
                }
            }
        }
        let kindWords: String
        switch kind {
        case .login: kindWords = "login account"
        case .token: kindWords = "token account"
        case .folder: kindWords = "folder account"
        }
        let stateWords: String
        switch state {
        case .signedIn: stateWords = "signed in"
        case .signedOut: stateWords = "signed out"
        case .notSignedIn: stateWords = "not signed in"
        case .otherAccount: stateWords = "signed in as another account"
        case .ended: stateWords = "account ended"
        case .notConfirmed: stateWords = "sign-in not confirmed"
        }
        let ended = folderEnded(a) ? ", ended" : ""
        let spoken = "\(Display.safe(a.label)), \(kindWords), \(stateWords)\(ended)"
        return ManageListRow(
            label: a.label, subtitle: subtitle, signedIn: state == .signedIn,
            isMain: a.role == Role.main, accessibilityLabel: spoken)
    }

    public static func panel(
        _ a: AccountSnapshot, settings: ManageSettings, now: Date, checked: Date?,
        canAct: Bool = true, folderPath: String? = nil
    ) -> ManagePanel {
        let kind = panelKind(a)
        let state = signInState(a)
        let isMain = a.role == Role.main
        let label = a.label

        var ends: EndChoice = .never
        if let date = a.endsAt, !date.isEmpty {
            ends = .on(Display.safe(date, limit: 32))
        } else if a.endingSoon {
            ends = .soon
        }

        let email = a.email.map { Display.safe($0) }
        var panel = ManagePanel(
            label: Display.safe(label), kind: kind, roleBadge: isMain ? "main" : "pool",
            isMain: isMain, emailTip: nil, signInText: "", signedIn: state == .signedIn,
            signInTip: nil, signIn: nil, problem: nil, tokenTip: nil,
            folderPath: nil, sharedText: nil, sharedOK: false, sharedTip: nil, linkCommand: nil,
            ends: ends, canChangeEnds: kind != .login && canAct,
            endingSoonTip: ManageTips.endingSoon, endsOnTip: ManageTips.endsOn, remove: nil)
        panel.account = accountRows(a, kind: kind)
        panel.addMainRole = a.role == Role.pool ? AddMainRoleControl(enabled: canAct) : nil
        panel.clearMainCommand = isMain ? terminalCommand("config clear-main", label) : nil
        panel.reserve = isMain ? reserveRow(a) : nil
        panel.usage = usage(a, now: now)
        panel.limited = limitedRow(a, now: now)
        panel.inUse = inUseRow(a)
        panel.lastChecked = lastChecked(a, checked: checked, now: now)
        panel.expires = expires(a)
        panel.latestEnd = latestEnd(a)
        (panel.warning, panel.warningLevel) = warning(a)
        panel.warnings = warningRows(a)
        panel.endsText = endsText(ends)
        panel.noLimit = DetailRow(
            name: "No 5-hour limit",
            value: a.noLimit?.contains(WindowName.fiveHour) == true ? "On" : "Off")

        let signedOut = signedOutText(kind, since: a.stateSince, now: now)
        switch state {
        case .signedOut: panel.signInText = signedOut
        case .notSignedIn: panel.signInText = "Not signed in"
        case .otherAccount: panel.signInText = "Signed in as another account"
        case .ended: panel.signInText = "Account ended"
        case .notConfirmed: panel.signInText = "Sign-in not confirmed"
        case .signedIn: panel.signInText = "Signed in"
        }
        panel.problem = problem(a, state: state)
        if let warning = a.warnings.first(where: { $0.code == "login_expiring" }) {
            panel.expiring = MenuBuilder.signIn(a, text: MenuBuilder.plain(warning.text))
        }
        panel.fiveHour = MenuBuilder.fiveHourHint(a)

        switch kind {
        case .login:
            if state == .signedIn { panel.signInText = "Signed in with your own login" }
        case .token:
            panel.emailTip = a.email == nil ? nil : ManageTips.tokenEmail
            panel.signInTip = ManageTips.tokenSignIn(mode: settings.tokenSignIn, email: email)
            let command = ManageCommand.login(label: label)
            panel.signIn = SignInControl(
                title: "Sign in again...", mode: settings.tokenSignIn,
                command: command.display() ?? "", enabled: canAct)
            panel.tokenTip = ManageTips.tokenFile
        case .folder:
            panel.folderPath = folderPath
            let linked = a.linked == true
            panel.sharedOK = linked
            panel.linkCommand = linked ? nil : terminalCommand("link", label)
            if panel.linkCommand != nil || linked {
                panel.sharedTip = ManageTips.sharedSettings(label: label)
            }
            if linked {
                let when = checked.map {
                    " \u{00B7} checked " + MenuFormat.ago(seconds: Int(now.timeIntervalSince($0)))
                }
                panel.sharedText = "Linked" + (when ?? "")
            } else {
                panel.sharedText = "Not linked"
            }
            if offersSignIn(state), let blocked = signInBlocked(a) {
                panel.signInNote = blocked
                panel.signInNoteCommand = emailCommand(label)
            } else if offersSignIn(state) {
                panel.signInTip = ManageTips.folderSignIn(email: email)
                let command = ManageCommand.loginBrowser(label: label)
                panel.signIn = SignInControl(
                    title: state == .signedOut ? "Sign in again..." : "Sign in...",
                    mode: settings.folderSignIn, command: command.display() ?? "",
                    enabled: canAct && linked)
            }
        }

        if kind != .login {
            let removable = a.role == Role.pool
            panel.remove = RemoveControl(
                enabled: removable && canAct,
                terminalCommand: removable ? nil : terminalCommand("remove", label))
        }
        panel.fixCommand = fixCommand(a, shown: panel)
        return panel
    }

    // MARK: Details

    /// The words for a value the status lacks, so no row is ever blank.
    public static let notKnown = "Not known"
    static let notSet = "Not set"
    static let notYet = "Not checked yet"
    static let noReading = "No reading yet"
    static let noWarning = "None"
    static let notLimited = "No"

    /// Label, kind, role, email and plan, as the status has them. A token reports no plan, so a
    /// token row's plan is never shown, as the menu never shows it.
    static func accountRows(_ a: AccountSnapshot, kind: ManagePanel.Kind) -> AccountRows {
        let kindWords: String
        switch kind {
        case .login: kindWords = "Login, the default folder's own sign-in"
        case .token: kindWords = "Token, a sign-in token that lasts a year"
        case .folder: kindWords = "Folder, a full sign-in in its own folder"
        }
        let plan: String
        if kind == .token {
            plan = "Not reported for a token"
        } else {
            plan = a.planTier.map { Display.safe($0, limit: 64) } ?? notKnown
        }
        return AccountRows(
            label: DetailRow(name: "Label", value: Display.safe(a.label)),
            kind: DetailRow(name: "Kind", value: kindWords),
            role: DetailRow(name: "Role", value: a.role == Role.main ? "Main" : "Pool"),
            email: DetailRow(name: "Email", value: a.email.map { Display.safe($0) } ?? notSet),
            plan: DetailRow(name: "Plan", value: plan))
    }

    /// The words a window's name reads as: the menu's three by their names there, and any other
    /// by its own words, a weekly one starting "Weekly".
    static func windowName(_ name: String) -> String {
        switch name {
        case WindowName.fiveHour: return WindowName.fiveHourTitle
        case WindowName.sevenDay: return WindowName.sevenDayTitle
        case WindowName.fable: return WindowName.fableTitle
        default: break
        }
        var words = name.split(separator: "_").map(String.init)
        if words.count > 2, words[0] == "seven", words[1] == "day" {
            words = ["Weekly"] + words.dropFirst(2)
        } else if words.count > 2, words[0] == "five", words[1] == "hour" {
            words = [WindowName.fiveHourTitle] + words.dropFirst(2)
        }
        return capitalized(Display.safe(words.joined(separator: " "), limit: 48))
    }

    /// Five hours, weekly all models and Fable, whatever the menu shows, then every other window
    /// the status holds in its order. A window with no reading says so in words.
    static func usage(_ a: AccountSnapshot, now: Date) -> [UsageRow] {
        let noLimit = a.noLimit?.contains(WindowName.fiveHour) == true
        var rows = [
            usageRow(
                WindowName.fiveHour,
                a.fiveHour?.usedPercent.map {
                    meter(name: windowName(WindowName.fiveHour), used: $0)
                },
                reset: a.fiveHour?.resetsAt, today: true, now: now,
                missing: noLimit ? "No limit, by your setting" : noReading),
            usageRow(
                WindowName.sevenDay,
                a.weekly?.usedPercent.map {
                    meter(name: windowName(WindowName.sevenDay), used: $0)
                },
                reset: a.weekly?.resetsAt, now: now),
            usageRow(
                WindowName.fable, fableMeter(a), reset: a.fable?.resetsAt ?? a.weekly?.resetsAt,
                now: now),
        ]
        let shown: Set = [WindowName.fiveHour, WindowName.sevenDay, WindowName.fable]
        for window in a.windows ?? [] where !shown.contains(window.name) {
            let name = windowName(window.name)
            rows.append(
                usageRow(
                    window.name, window.usedPercent.map { meter(name: name, used: $0) },
                    reset: window.resetsAt, now: now))
        }
        return rows
    }

    /// A solid meter as the menu draws one, with the menu's tones.
    static func meter(name: String, used: Double) -> MeterModel {
        let text = MenuFormat.percent(used) + " used"
        return MeterModel(
            name: name, kind: .solid(MenuBuilder.clamp(used) / 100), tone: MenuBuilder.tone(used),
            valueText: text, accessibilityLabel: name, accessibilityValue: text)
    }

    /// The Fable meter as the menu draws it with the setting on: its reading, or before one, the
    /// estimate of the most that may be used.
    static func fableMeter(_ a: AccountSnapshot) -> MeterModel? {
        guard let f = a.fable else { return nil }
        let name = windowName(WindowName.fable)
        if let used = f.usedPercent {
            var meter = meter(name: name, used: used)
            meter.tone = .normal
            return meter
        }
        guard f.source == "estimate" || f.guaranteedLeftPercentOfCap != nil else { return nil }
        let free = MenuBuilder.clamp(f.guaranteedLeftPercentOfCap ?? 0)
        let text = "up to " + MenuFormat.percent(100 - free) + " used (est.)"
        return MeterModel(
            name: name, kind: .estimate(free: free / 100, possible: (100 - free) / 100),
            tone: .normal, valueText: text, accessibilityLabel: name, accessibilityValue: text)
    }

    static func usageRow(
        _ id: String, _ meter: MeterModel?, reset: Date?, today: Bool = false, now: Date,
        missing: String = noReading
    ) -> UsageRow {
        let name = windowName(id)
        guard let meter else {
            return UsageRow(
                id: id, name: name, meter: nil, value: missing, reset: nil,
                spoken: "\(name), \(missing.lowercased())")
        }
        let shownReset = reset.map {
            "Resets " + (today ? MenuFormat.resetWhen($0, now: now) : MenuFormat.when($0))
        }
        var spoken = [name, spokenValue(meter.valueText)]
        if let mark = markWords(meter) { spoken.append(mark) }
        if let reset { spoken.append("resets " + spokenTime(reset, today: today, now: now)) }
        return UsageRow(
            id: id, name: name, meter: meter, value: meter.valueText, reset: shownReset,
            spoken: spoken.joined(separator: ", "))
    }

    /// "42% used" read as "42 percent used", and an estimate's "(est.)" as "estimated".
    static func spokenValue(_ text: String) -> String {
        text.replacingOccurrences(of: "%", with: " percent")
            .replacingOccurrences(of: " (est.)", with: ", estimated")
    }

    /// What the mark beside a bar's percentage means, by the menu's rule: a warning, or a limit
    /// near or, at 100 percent as shown, reached.
    static func markWords(_ meter: MeterModel) -> String? {
        switch meter.tone {
        case .normal: return nil
        case .warn: return "warning"
        case .crit:
            guard case .solid(let used) = meter.kind, (used * 1000).rounded() >= 1000 else {
                return "near limit"
            }
            return "limit reached"
        }
    }

    /// A reset as VoiceOver reads it: "Monday 9 AM", or for a five-hour reset that day "3 PM".
    static func spokenTime(_ date: Date, today: Bool, now: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = LocalTime.zone
        let sameDay = today && calendar.isDate(date, inSameDayAs: now)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = LocalTime.zone
        f.dateFormat = sameDay ? "h:mm a" : "EEEE h:mm a"
        return f.string(from: date).replacingOccurrences(of: ":00 ", with: " ")
    }

    /// The time of the account's latest reading: the newest window's, or the status's age of
    /// the reading. "9:11 PM" that day, "Nov 3, 9:11 PM" before.
    static func lastChecked(_ a: AccountSnapshot, checked: Date?, now: Date) -> DetailRow {
        var read = (a.windows ?? []).compactMap(\.readAt).max()
        if read == nil, let checked, let age = a.readingsAge {
            read = checked.addingTimeInterval(-Double(age))
        }
        guard let read else { return DetailRow(name: "Last checked", value: notYet) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = LocalTime.zone
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = LocalTime.zone
        f.dateFormat = calendar.isDate(read, inSameDayAs: now) ? "h:mm a" : "MMM d, h:mm a"
        return DetailRow(name: "Last checked", value: f.string(from: read))
    }

    /// The earliest end Claude Code documents for the sign-in, by the status's `signIn`, or the
    /// one end a status written before it holds. A token's end is estimated from its creation.
    static func expires(_ a: AccountSnapshot) -> DetailRow {
        let end: Date?
        let estimated: Bool
        if let signIn = a.signIn, let ends = signIn.endsAt {
            end = ends
            estimated = signIn.endsSource == SignInEndsSource.tokenEstimate.rawValue
        } else {
            end = a.loginExpiresAt
            estimated = a.loginExpiresSource == "estimate"
        }
        guard let end else { return DetailRow(name: "Expires", value: notKnown) }
        let day = ManageFormat.longDay(ManageFormat.localDay(end))
        return DetailRow(name: "Expires", value: day + (estimated ? ", estimated" : ""))
    }

    /// The level of the sign-in's end, by the status's `signIn`: notice, warning or error. A row
    /// signed out or with no token is an error whatever its `signIn` says, which a status from
    /// before that object leaves out. Ok, none and a level this app does not know give nil.
    static func signInLevel(_ a: AccountSnapshot) -> SignInShown? {
        switch a.signIn?.level {
        case "notice": return .notice
        case "warning": return .warning
        case "error": return .error
        default: return isSignedOut(a) ? .error : nil
        }
    }

    /// The sign-in's warning level in words, with the row's own `login_expiring` words when it
    /// has them, and the level its mark shows. An ended account whose sign-in has no level reads
    /// as ended with the error mark, never as none; only a row with neither reads as none.
    static func warning(_ a: AccountSnapshot) -> (DetailRow, SignInShown?) {
        guard let level = signInLevel(a) else {
            if a.state == "ended" {
                return (DetailRow(name: "Warning level", value: "Account ended"), .error)
            }
            return (DetailRow(name: "Warning level", value: noWarning), nil)
        }
        let words: String
        switch level {
        case .notice: words = "Notice"
        case .warning: words = "Warning"
        case .error: words = "Error"
        }
        let text = a.warnings.first { $0.code == "login_expiring" }.map {
            MenuBuilder.plain($0.text)
        }
        return (
            DetailRow(name: "Warning level", value: words + (text.map { ": " + $0 } ?? "")), level
        )
    }

    /// The status's command that signs the account in again, while the sign-in has a level and
    /// the command is one this app accepts, unless the panel already shows that command. An end
    /// alone is no sign-in matter, so an ended row with no sign-in level has none. For a signed-out
    /// row whose `signIn` names no command, the command the status gives such a row.
    static func fixCommand(_ a: AccountSnapshot, shown panel: ManagePanel) -> String? {
        let given =
            a.signIn?.command
            ?? (isSignedOut(a)
                ? Core.SignIn.command(
                    kind: panelKind(a) == .login ? Kind.login : Kind.token, label: a.label) : nil)
        guard signInLevel(a) != nil,
            let command = MenuBuilder.allowedSignInCommand(given, label: a.label)
        else { return nil }
        let elsewhere = [
            panel.signIn?.mode == .showCommand ? panel.signIn?.command : nil,
            panel.problem?.steps.command, panel.signInNoteCommand,
        ]
        return elsewhere.contains(command) ? nil : command
    }

    /// The later end Claude Code documents for the sign-in, as a day: "Not documented" when it
    /// gives one end and no range, and "Not known" with no end at all.
    static func latestEnd(_ a: AccountSnapshot) -> DetailRow {
        guard let signIn = a.signIn, signIn.endsAt != nil else {
            return DetailRow(name: "Latest end", value: notKnown)
        }
        guard let end = signIn.latestEndsAt else {
            return DetailRow(name: "Latest end", value: "Not documented")
        }
        return DetailRow(
            name: "Latest end", value: ManageFormat.longDay(ManageFormat.localDay(end)))
    }

    /// Every warning the row carries, in the status's order, each named by its kind with its own
    /// words through the display-safe pass, or one row that says there is none.
    static func warningRows(_ a: AccountSnapshot) -> [DetailRow] {
        let rows = a.warnings.map { w -> DetailRow in
            let title = MenuBuilder.title(for: w.code)
            let text = MenuBuilder.plain(Scrubber.tokenPass(w.text))
            return DetailRow(
                name: title.isEmpty ? "Warning" : title, value: text.isEmpty ? notKnown : text)
        }
        return rows.isEmpty ? [DetailRow(name: "Warnings", value: noWarning)] : rows
    }

    /// Whether a window's limit holds the account, which window and until when its reset frees
    /// it; "No" for an account no limit holds.
    static func limitedRow(_ a: AccountSnapshot, now: Date) -> DetailRow {
        guard a.state == "limited" || a.limited != nil else {
            return DetailRow(name: "Limited", value: notLimited)
        }
        let window: String?
        var until = a.limited?.until.map { "until " + MenuFormat.when($0) }
        switch a.limited?.window {
        case "weekly"?: window = "Weekly"
        case "fiveHour"?:
            window = WindowName.fiveHourTitle
            until = a.limited?.until.map { "until " + MenuFormat.resetWhen($0, now: now) }
        case let other?: window = capitalized(Display.safe(other, limit: 32))
        case nil: window = nil
        }
        let shown = (window?.isEmpty == false ? window : nil) ?? "Yes"
        return DetailRow(name: "Limited", value: shown + ", " + (until ?? "until not known"))
    }

    /// The live sessions on the account: how many, each by its name and the start of its id,
    /// both through the token and display-safe passes; "Not known" when the tool could not count.
    static func inUseRow(_ a: AccountSnapshot) -> DetailRow {
        guard let use = a.inUse, !use.unknown, let count = use.count else {
            return DetailRow(name: "In use", value: notKnown)
        }
        guard count > 0 else { return DetailRow(name: "In use", value: "None") }
        let sessions = (use.sessions ?? []).map { session -> String in
            let id = Display.safe(Scrubber.tokenPass(session.id), limit: 8)
            let name = session.name.map { Display.safe(Scrubber.tokenPass($0), limit: 80) } ?? ""
            return name.isEmpty ? id : "\(name) (\(id))"
        }
        let lead = count == 1 ? "1 session" : "\(count) sessions"
        let value = sessions.isEmpty ? lead : lead + ": " + sessions.joined(separator: ", ")
        return DetailRow(name: "In use", value: value)
    }

    /// The main account's reserve in words: whether its line lets a launch go to it now, the line
    /// and margin of weekly use, and the days to the weekly reset that set the line.
    static func reserveRow(_ a: AccountSnapshot) -> DetailRow {
        guard let r = a.reserve else { return DetailRow(name: "Reserve", value: notKnown) }
        var parts: [String] = []
        if let line = r.linePercent { parts.append("line " + MenuFormat.percent(line)) }
        if let margin = r.marginPercent {
            parts.append("margin " + amount(margin, one: "point", many: "points"))
        }
        if let days = r.daysLeft {
            parts.append(amount(max(0, days), one: "day", many: "days") + " to the weekly reset")
        }
        let lead: String?
        switch r.launchAllowed {
        case true?: lead = "Launches allowed"
        case false?: lead = "Held for you"
        case nil: lead = nil
        }
        let rest = parts.joined(separator: ", ")
        let value: String
        switch (lead, rest.isEmpty) {
        case (let lead?, true): value = lead
        case (let lead?, false): value = lead + ": " + rest
        case (nil, false): value = capitalized(rest)
        case (nil, true): value = notKnown
        }
        return DetailRow(name: "Reserve", value: value)
    }

    /// "1 day", "4 days", "2.5 days": one decimal at most.
    static func amount(_ value: Double, one: String, many: String) -> String {
        let number = String(MenuFormat.percent(value).dropLast())
        return number == "1" ? "1 \(one)" : "\(number) \(many)"
    }

    /// The end marker in words, as the end choices name it.
    static func endsText(_ ends: EndChoice) -> DetailRow {
        switch ends {
        case .never: return DetailRow(name: "Ends", value: "Never")
        case .soon: return DetailRow(name: "Ends", value: "Soon, date unknown")
        case .on(let date):
            return DetailRow(name: "Ends", value: "On " + ManageFormat.longDay(date))
        }
    }

    static func addCommand(_ draft: AddDraft) -> ManageCommand {
        let end: EndChoice
        switch draft.end {
        case .never: end = .never
        case .soon: end = .soon
        case .on: end = .on(draft.endDate)
        }
        return .add(
            label: draft.label, email: draft.email.isEmpty ? nil : draft.email, kind: draft.kind,
            end: end)
    }

    /// The Add sheet's steps once `draft` is added, from `account` as the status file shows it
    /// now (nil before the status lists it). A folder's Sign in stays off until it is linked and
    /// reads done only once a check has seen it signed in.
    public static func addSteps(
        _ draft: AddDraft, account: AccountSnapshot?, settings: ManageSettings, canAct: Bool,
        now: Date
    ) -> [AddStep] {
        guard draft.stage == .added else { return [] }
        let label = draft.label
        let addDisplay = addCommand(draft).display(now: now)
        let state = account.map(signInState) ?? .notSignedIn
        if draft.kind == Kind.token {
            let loginCommand = ManageCommand.login(label: label)
            let done = state == .signedIn
            let byButton = settings.tokenSignIn == .run
            return [
                AddStep(
                    id: 1, title: "Add the account", command: addDisplay, state: .done,
                    action: nil, actionTitle: nil, actionEnabled: false),
                AddStep(
                    id: 2, title: byButton ? "Sign in" : "Sign in, in Terminal",
                    command: byButton ? nil : loginCommand.display(), state: done ? .done : .todo,
                    action: byButton ? loginCommand : nil,
                    actionTitle: byButton ? "Sign in..." : nil,
                    actionEnabled: canAct && !done),
            ]
        }
        let linked = account?.linked == true
        let done = linked && state == .signedIn
        let loginCommand = ManageCommand.loginBrowser(label: label)
        let byButton = settings.folderSignIn == .run
        // The panel's reason, where the panel gives one in the button's place.
        let blocked = offersSignIn(state) ? account.flatMap(signInBlocked) : nil
        return [
            AddStep(
                id: 1, title: "Create the folder", command: addDisplay, state: .done, action: nil,
                actionTitle: nil, actionEnabled: false),
            AddStep(
                id: 2, title: "Share settings, in Terminal",
                command: terminalCommand("link", label),
                state: linked ? .done : .todo, action: nil, actionTitle: nil,
                actionEnabled: false),
            AddStep(
                id: 3, title: byButton ? "Sign in" : "Sign in, in Terminal",
                command: byButton ? nil : loginCommand.display(),
                state: done ? .done : .todo, action: byButton ? loginCommand : nil,
                actionTitle: byButton ? "Sign in..." : nil,
                actionEnabled: canAct && linked && offersSignIn(state)
                    && account.flatMap(signInBlocked) == nil, note: blocked),
            AddStep(
                id: 4, title: "Trust each project once, in Terminal",
                command: terminalCommand("run", label), state: .todo, action: nil,
                actionTitle: nil, actionEnabled: false),
        ]
    }
}
