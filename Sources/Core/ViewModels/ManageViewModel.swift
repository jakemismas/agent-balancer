import Foundation
import Observation

/// The state behind the Manage accounts window. It reads `status.json`, and of `config.json`
/// whether it is there, its number of accounts and the role of an account it sets no 5-hour limit
/// on. It runs one agent-balancer command per change, and writes no file itself. It is off,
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
    /// The status file's `limitedAtPercent`, from which the panel's bars turn critical.
    public private(set) var limitedAt = SnapshotSettings.defaultLimitedAtPercent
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
    /// The open question whether a folder account starts or stops sharing its sessions, if any.
    public private(set) var sharing: SharingDraft?
    /// The last such question, so a sheet that is closing keeps its own words.
    @ObservationIgnored private var askedSharing = SharingDraft(label: "", on: false)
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
    /// A change of sharing or a remove can wait 30 seconds for each of three locks, the last one
    /// after the change is made.
    @ObservationIgnored let waitingTimeoutSeconds: Double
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
        waitingTimeoutSeconds: Double = 120, loginTimeoutSeconds: Double = 600,
        dock: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.context = context
        self.reader = StatusReader(context: context)
        self.runner = runner ?? CLIRunner(context: context)
        self.settings = settings
        self.clock = clock
        self.timeoutSeconds = timeoutSeconds
        self.waitingTimeoutSeconds = waitingTimeoutSeconds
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
            limitedAt = snapshot.limitedAtPercent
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
            folderPath: ManageBuilder.folderPath(account.label, context: context),
            limitedAt: limitedAt)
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
        // A remove stop names each command its rerun needs, and a refusal to change sharing each
        // session to end. An answer of either says in its later lines what stays.
        let whole: Bool
        let timeout: Double
        switch command {
        case .login, .loginBrowser: (whole, timeout) = (false, loginTimeoutSeconds)
        case .removeAccount, .shareSessions: (whole, timeout) = (true, waitingTimeoutSeconds)
        default: (whole, timeout) = (false, timeoutSeconds)
        }
        let result = await Task.detached { Result { try runner.run(arguments, timeout: timeout) } }
            .value
        var ok = false
        var text = ""
        var rejection: ToolRejection?
        switch result {
        case .failure(let error):
            text = Display.firstLine(error.localizedDescription)
            lastRunMismatch = error is ToolMismatch
            rejection = error as? ToolRejection
        case .success(let output):
            if output.timedOut {
                switch command {
                case .shareSessions:
                    text =
                        "The command timed out, so sharing may have changed. Wait for the next check, then look at the Shared sessions row."
                case .removeAccount(let label): text = removeTimedOut(label)
                default: text = "The command timed out."
                }
            } else if output.status != 0 {
                let raw = output.stderr.isEmpty ? output.stdout : output.stderr
                let line = Display.firstLine(raw, whole: whole)
                text = line.isEmpty ? "Failed (exit \(output.status))." : line
            } else {
                ok = true
                let lines =
                    whole
                    ? output.stdout.split(whereSeparator: \.isNewline).map(String.init)
                    : [output.stdout]
                text = lines.map { Display.firstLine($0, whole: whole) }.filter { !$0.isEmpty }
                    .joined(separator: " ")
                if text.isEmpty { text = "Done." }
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
        bar = ManageBar(
            command: shown, ok: ok, text: text, at: clock(), rejection: rejection,
            showsAnswer: whole)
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

    /// For `login <label> --browser`: on failure the first line, stdout then stderr, that starts
    /// with "Error " (the tool's error line); on success the "Signed in." line. Nil when there is
    /// none, so the bar keeps the first line.
    static func signInAnswer(_ output: RunOutput, ok: Bool) -> String? {
        let prefix = ok ? "Signed in." : "Error "
        for text in ok ? [output.stdout] : [output.stdout, output.stderr] {
            let lines = text.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if let line = lines.first(where: { $0.hasPrefix(prefix) }) {
                return Display.firstLine(line)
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
        if !ending.isEmpty { return Display.firstLine(ending.joined(separator: " ")) }
        guard !ok else { return nil }
        for text in [output.stderr, output.stdout] {
            if let line = lines(text).first(where: { $0.hasPrefix("Error") }) {
                return Display.firstLine(line)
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

    /// Runs the no-limit setting the status advises, once a fresh read still lists the account in
    /// the pool with that advice. Any other account runs nothing. The role in `config.json` must
    /// be pool too: `config set-main` saves it there before the status is written again.
    public func setNoFiveHourLimit(_ label: String) async {
        reload()
        guard canAct, let account = accounts.first(where: { $0.label == label }),
            ManageBuilder.offersNoFiveHourLimit(account)
        else { return }
        guard reader.validConfig()?.account(label)?.role == Role.pool else {
            bar = ManageBar(
                command: "", ok: false,
                text:
                    "Nothing was changed: the saved settings do not show \(label) as a pool account.",
                at: clock())
            return
        }
        await run(.setNoFiveHourLimit(label: label))
    }

    // MARK: Shared sessions sheet

    /// Asks whether the selected folder account starts (`on`) or stops sharing its sessions.
    /// Nothing runs until `confirmSharing`.
    public func openSharing(_ on: Bool) {
        guard canAct, let account = selected, ManageBuilder.panelKind(account) == .folder else {
            return
        }
        askedSharing = SharingDraft(label: account.label, on: on, email: account.email)
        sharing = askedSharing
    }

    /// What the sheet says. It follows the status file while it is open.
    public var sharingSheet: SharingSheet {
        ManageBuilder.sharingSheet(sharing ?? askedSharing, accounts: accounts)
    }

    /// Closing waits for a running `share-sessions`, as the sheet's Cancel and Esc do.
    public func closeSharing() {
        guard !busy else { return }
        sharing = nil
    }

    /// The person's yes: one `share-sessions <label> on|off`, once a fresh read still lists the
    /// folder account the sheet was opened for. The tool decides whether a session still runs or a
    /// chat asked, so its answer, a refusal included, shows in the bar and the sheet closes.
    public func confirmSharing() async {
        guard let draft = sharing, canAct else { return }
        reload()
        guard
            let account = accounts.first(where: { $0.label == draft.label }),
            ManageBuilder.panelKind(account) == .folder, account.email == draft.email
        else {
            sharing = nil
            let label = Display.safe(draft.label, limit: 32)
            bar = ManageBar(
                command: "", ok: false,
                text:
                    "Nothing was changed: \(label) is no longer listed as the same folder account.",
                at: clock())
            return
        }
        await run(.shareSessions(label: draft.label, on: draft.on))
        sharing = nil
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

    /// Opens the Add sheet. Before `init` it does nothing, so the window shows the setup, and the
    /// menu's Add account opens no second sheet over the one that asks about sharing.
    public func openAdd() {
        guard isOn, registered, sharing == nil else { return }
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
            // `remove` takes the sessions link out of the folder too.
            let sharing = account.sessionsShared == true ? " and sharing its sessions" : ""
            text = "It stops getting workers\(sharing). Its folder, login and chats stay."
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

    /// What the bar says of a remove that ran out of time. One that stopped part way can leave a
    /// folder account that has lost its links, and only that kind has links to record again.
    private func removeTimedOut(_ label: String) -> String {
        let account = accounts.first { $0.label == label }
        let keep =
            account.map(ManageBuilder.panelKind) == .folder
            ? ", or run `agent-balancer link \(Display.safe(label, limit: 32))` in Terminal to keep it"
            : ""
        return
            "The command timed out, so a part of the account may be gone already. Wait for the next check. If the account is still there, remove it again\(keep)."
    }
}
