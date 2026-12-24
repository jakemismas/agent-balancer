import Foundation

enum ManageFormat {
    static func isoDay(_ date: Date) -> String {
        TimeFormat.day(date, in: LocalTime.zone)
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
        TimeFormat.day(date, in: LocalTime.zone)
    }

    static func clockTime(_ date: Date) -> String {
        TimeFormat.clock(date, in: LocalTime.zone)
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
        // A check that placed the expected sign-in proves it as the plan does, and Claude Code
        // reports no plan for some sign-ins. A row with a code could hide a doubt since, so
        // only one with none counts.
        if linked, a.planTier == nil, a.signInCheck == SignInSeen.signedIn.rawValue,
            a.error == nil, a.state == "ok" || a.state == "limited"
        {
            return .signedIn
        }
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

    /// Why `login --browser` would never lead anywhere for a folder: no email to confirm the
    /// sign-in against, or an expected email it cannot pass to claude. Nil when nothing stops it.
    static func signInBlocked(_ a: AccountSnapshot) -> String? {
        guard let email = a.email else { return noEmailRecordedText }
        guard !ConfigValidator.isPlainEmail(email) else { return nil }
        return MenuBuilder.plain(Messages.emailNotPlain(a.label))
    }

    /// The check's text for a folder with no email, without its title.
    static let noEmailRecordedText = MenuBuilder.text(
        MenuBuilder.plain(Messages.emailNotRecorded), under: "Check failed")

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
                text: withEnd(
                    MenuBuilder.plain(
                        text ?? Messages.wrongAccount(a.label, kind: a.kind ?? Kind.login))),
                steps: windowSteps(code: code, label: a.label, kind: a.kind))
        case .notConfirmed, .ended:
            if folder, a.email == nil, let e = a.error, e.text == Messages.emailNotRecorded {
                return ErrorModel(
                    title: MenuBuilder.title(for: e.code), text: withEnd(noEmailRecordedText),
                    steps: StepsModel(steps: [], command: emailCommand(a.label)))
            }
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
            // A signed-in row in error says why no pick takes it, and the row's own text is the
            // only place the window has for that.
            guard let e = a.error,
                (folder && a.state == "ended") || (state == .signedIn && a.state == "error")
            else { return nil }
            // The button answers what the tool's text asks for in a terminal.
            let text = e.text == Messages.planChanged ? planChangedText : e.text
            return ErrorModel(
                title: MenuBuilder.title(for: e.code), text: MenuBuilder.plain(text),
                steps: StepsModel(steps: [], command: nil))
        }
    }

    static let planChangedText =
        Messages.planDiffers + " Press Accept new plan if the new plan is right."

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

    /// The command that takes no-limit back, which the window shows and never runs.
    static func noLimitOffCommand(_ label: String) -> String {
        "agent-balancer config set \(label) no-limit none"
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
        canAct: Bool = true, folderPath: String? = nil,
        limitedAt: Double = SnapshotSettings.defaultLimitedAtPercent, planOffer: PlanOffer? = nil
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
            folderPath: nil, sharedText: nil, sharedOK: false, sharedTip: nil, linkButton: nil,
            ends: ends, canChangeEnds: kind != .login && canAct,
            endingSoonTip: ManageTips.endingSoon, endsOnTip: ManageTips.endsOn, remove: nil)
        panel.account = accountRows(a, kind: kind)
        if let planOffer {
            panel.account.plan.value =
                Display.safe(planOffer.recorded, limit: 64) + ", now "
                + Display.safe(planOffer.seen, limit: 64)
            panel.acceptPlan = canAct
        }
        panel.addMainRole = a.role == Role.pool ? AddMainRoleControl(enabled: canAct) : nil
        let noLimit = MenuBuilder.noFiveHourLimitIsSet(a)
        let detected = MenuBuilder.noFiveHourLimitDetectedSince(a) != nil
        if panel.addMainRole != nil && ConfigValidator.isValidLabel(label) {
            if noLimit {
                panel.noGuardCommand = noLimitOffCommand(label)
            } else if detected {
                panel.noGuardCommand = FiveHourSuggestion.command(label: label)
                panel.noGuardDetected = true
            }
        }
        panel.clearMainCommand = isMain ? terminalCommand("config clear-main", label) : nil
        panel.reserve = isMain ? reserveRow(a) : nil
        panel.usage = usage(a, now: now, limitedAt: limitedAt)
        panel.limited = limitedRow(a, now: now, limitedAt: limitedAt)
        panel.inUse = inUseRow(a)
        panel.lastChecked = lastChecked(a, checked: checked, now: now)
        panel.expires = expires(a)
        panel.latestEnd = latestEnd(a)
        (panel.warning, panel.warningLevel) = warning(a)
        panel.warnings = warningRows(a)
        panel.endsText = endsText(ends)
        panel.noLimit = DetailRow(
            name: "No 5-hour limit",
            value: noLimit
                ? "On" : MenuBuilder.noFiveHourLimitDetectedSince(a) != nil ? "Detected" : "Off")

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
        // A red problem beside "None" would contradict itself, so the row says its state in red.
        if panel.problem != nil, panel.warningLevel == nil {
            panel.warning.value = panel.signInText
            panel.warningLevel = .error
        }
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
            // A link that broke is made good again only by `--repair`, which the button runs.
            let broken = !linked && a.error?.code == "settings_changed"
            if !linked {
                panel.linkButton = ConfirmSheet.linkButton(repair: broken)
                panel.linkButtonEnabled = canAct
                panel.sharedTip = ManageTips.sharedSettings(repair: broken)
            } else {
                panel.sharedTip = ManageTips.sharedLinked
            }
            if linked {
                let when = checked.map {
                    " \u{00B7} checked " + MenuFormat.ago(seconds: Int(now.timeIntervalSince($0)))
                }
                panel.sharedText = "Linked" + (when ?? "")
            } else {
                panel.sharedText = broken ? "Link broken" : "Not linked"
            }
            panel.sharedSessions = sharedSessions(a, canAct: canAct)
            // An email that cannot be passed also reads as another account's sign-in, so the note
            // shows beside the steps for another account.
            if offersSignIn(state) || state == .otherAccount, let blocked = signInBlocked(a) {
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
    /// the status holds in its order. A window with no reading says so in words, and five hours
    /// in the menu's own words once the week has a reading, whose reply left it out.
    static func usage(_ a: AccountSnapshot, now: Date, limitedAt: Double) -> [UsageRow] {
        let unread = a.weekly?.usedPercent == nil ? noReading : MenuBuilder.noFiveHourUse
        var rows = [
            usageRow(
                WindowName.fiveHour,
                a.fiveHour?.usedPercent.map {
                    meter(name: windowName(WindowName.fiveHour), used: $0, limitedAt: limitedAt)
                },
                reset: a.fiveHour?.resetsAt, today: true, now: now,
                missing: MenuBuilder.noFiveHourLimitIsSet(a)
                    ? "No limit, by your setting"
                    : MenuBuilder.noFiveHourLimitDetectedSince(a) != nil
                        ? "No limit, detected" : unread
            ),
            usageRow(
                WindowName.sevenDay,
                a.weekly?.usedPercent.map {
                    meter(name: windowName(WindowName.sevenDay), used: $0, limitedAt: limitedAt)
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
                    window.name,
                    window.usedPercent.map { meter(name: name, used: $0, limitedAt: limitedAt) },
                    reset: window.resetsAt, now: now))
        }
        return rows
    }

    /// A solid meter as the menu draws one, with the menu's tones.
    static func meter(
        name: String, used: Double, limitedAt: Double = SnapshotSettings.defaultLimitedAtPercent
    ) -> MeterModel {
        let text = MenuFormat.percent(used) + " used"
        return MeterModel(
            name: name, kind: .solid(MenuBuilder.clamp(used) / 100),
            tone: MenuBuilder.tone(used, limitedAt: limitedAt), valueText: text,
            accessibilityLabel: name, accessibilityValue: text)
    }

    /// The Fable meter as the menu draws it with the setting on: its reading, or with none, the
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
            let words = MenuFormat.resetClause($0, now: now, short: today)
            return words.prefix(1).uppercased() + words.dropFirst()
        }
        var spoken = [name, spokenValue(meter.valueText)]
        if let mark = markWords(meter) { spoken.append(mark) }
        if let reset {
            let ended = MenuFormat.limitHasEnded(reset, now: now)
            spoken.append(
                (ended ? "reset at " : "resets ")
                    + spokenTime(reset, today: today || ended, now: now))
        }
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
        let pattern =
            sameDay
            ? "h:mm a" : (MenuFormat.isSevenDaysOn(date, now: now) ? "MMMM d" : "EEEE h:mm a")
        let text = TimeFormat.string(date, pattern, in: LocalTime.zone)
        return text.replacingOccurrences(of: ":00 ", with: " ")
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
        let pattern = calendar.isDate(read, inSameDayAs: now) ? "h:mm a" : "MMM d, h:mm a"
        return DetailRow(
            name: "Last checked", value: TimeFormat.string(read, pattern, in: LocalTime.zone))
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
        let day = ManageFormat.longDay(
            TimeFormat.day(end, in: Core.SignIn.firstEndZone(a.signIn?.endsSource)))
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
    /// it; "No" for an account no limit holds. An error hides the `limited` object, so a row in
    /// error is judged by its own readings.
    static func limitedRow(
        _ a: AccountSnapshot, now: Date,
        limitedAt: Double = SnapshotSettings.defaultLimitedAtPercent
    ) -> DetailRow {
        guard a.state == "limited" || a.limited != nil else {
            if let held = reachedLimit(a, now: now, limitedAt: limitedAt) {
                return limitedValue(window: held.window, until: held.until, now: now)
            }
            return DetailRow(name: "Limited", value: notLimited)
        }
        return limitedValue(window: a.limited?.window, until: a.limited?.until, now: now)
    }

    /// The window of a row in error whose own use is at the limit with its reset still ahead. A
    /// window whose reset has passed counts for nothing, and an ended account has no limit to show.
    private static func reachedLimit(_ a: AccountSnapshot, now: Date, limitedAt: Double) -> (
        window: String, until: Date
    )? {
        guard a.state == "error" else { return nil }
        for (name, reading) in [("weekly", a.weekly), ("fiveHour", a.fiveHour)] {
            if let used = reading?.usedPercent, used >= limitedAt, let reset = reading?.resetsAt,
                reset > now
            {
                return (name, reset)
            }
        }
        return nil
    }

    private static func limitedValue(window key: String?, until end: Date?, now: Date)
        -> DetailRow
    {
        let window: String?
        var until = end.map {
            MenuFormat.limitEnd(MenuFormat.when($0, now: now), until: $0, now: now)
        }
        switch key {
        case "weekly"?: window = "Weekly"
        case "fiveHour"?:
            window = WindowName.fiveHourTitle
            until = end.map {
                MenuFormat.limitEnd(MenuFormat.resetWhen($0, now: now), until: $0, now: now)
            }
        case let other?: window = capitalized(Display.safe(other, limit: 32))
        case nil: window = nil
        }
        let shown = (window?.isEmpty == false ? window : nil) ?? "Yes"
        return DetailRow(name: "Limited", value: shown + ", " + (until ?? "until not known"))
    }

    /// The live sessions on the account: how many, and each by its name and the start of its id,
    /// both through the token and display-safe passes. Nil when the tool could not count.
    static func liveSessions(_ a: AccountSnapshot) -> (count: Int, names: [String])? {
        guard let use = a.inUse, !use.unknown, let count = use.count else { return nil }
        let names = (use.sessions ?? []).map { session -> String in
            let id = Display.safe(Scrubber.tokenPass(session.id), limit: 8)
            let name = session.name.map { Display.safe(Scrubber.tokenPass($0), limit: 80) } ?? ""
            return name.isEmpty ? id : "\(name) (\(id))"
        }
        return (count, names)
    }

    /// Those sessions in one row; "Not known" when the tool could not count.
    static func inUseRow(_ a: AccountSnapshot) -> DetailRow {
        guard let live = liveSessions(a) else { return DetailRow(name: "In use", value: notKnown) }
        guard live.count > 0 else { return DetailRow(name: "In use", value: "None") }
        let lead = live.count == 1 ? "1 session" : "\(live.count) sessions"
        let value = live.names.isEmpty ? lead : lead + ": " + live.names.joined(separator: ", ")
        return DetailRow(name: "In use", value: value)
    }

    /// A folder account's Shared sessions row: Off offers to share, On to stop, and a broken link
    /// both. Without a value the row offers to share: in a status written before the field, since
    /// the tool that wrote it could not have started it, and when the tool cannot say.
    static func sharedSessions(_ a: AccountSnapshot, canAct: Bool) -> SharedSessionsControl {
        let broken = a.warnings.contains { $0.code == StateCode.sessionsLinkBroken.rawValue }
        let value =
            broken ? "Broken" : a.sessionsShared.map { $0 ? "On" : "Off" } ?? notKnown
        return SharedSessionsControl(
            row: DetailRow(name: "Shared sessions", value: value),
            offersShare: broken || a.sessionsShared != true,
            offersStop: broken || a.sessionsShared == true, enabled: canAct)
    }

    /// The sheet that asks whether an account starts or stops sharing its sessions, from the rows
    /// the status holds now: its live sessions, which the person is asked to close first, and
    /// whether another account shares. The tool decides whether a session still runs, so the sheet
    /// never holds the answer back.
    public static func sharingSheet(_ draft: SharingDraft, accounts: [AccountSnapshot])
        -> ConfirmSheet
    {
        let label = Display.safe(draft.label, limit: 32)
        let live = accounts.first { $0.label == draft.label }.flatMap(liveSessions)
        let listTitle: String?
        switch live?.count {
        case nil:
            listTitle =
                "The last check could not count the sessions on \(label). Close any that run there first, because the tool changes nothing while one runs."
        case 1?:
            listTitle = "Close this session first, because the tool changes nothing while it runs."
        case let count? where count > 1:
            listTitle =
                "Close these \(count) sessions first, because the tool changes nothing while one runs."
        default: listTitle = nil
        }
        var text = Messages.sharingReach(draft.label, .then)
        if !draft.on {
            text = ManageTips.stopSharing
            if accounts.contains(where: { $0.label != draft.label && $0.sessionsShared == true }) {
                text += " " + Messages.sharingStays
            }
        }
        return ConfirmSheet(
            title: (draft.on ? "Share" : "Stop sharing") + " sessions of \"\(label)\"?",
            text: text, listTitle: listTitle,
            list: listTitle == nil ? [] : live?.names ?? [],
            button: ConfirmSheet.button(on: draft.on))
    }

    /// True when a folder account has links already or its link broke, so its sheet says Repair.
    static func repairs(_ a: AccountSnapshot) -> Bool {
        a.linked == true || a.error?.code == "settings_changed"
    }

    /// What the plan question adds about the 5-hour no-limit setting, which the tool leaves as it
    /// is: with it on, the new plan may have the limit, and a main account is skipped by a pick
    /// until it is set when the new plan has none.
    static func planNote(_ a: AccountSnapshot) -> String? {
        guard ConfigValidator.isValidLabel(a.label) else { return nil }
        if MenuBuilder.noFiveHourLimitIsSet(a) {
            return "No 5-hour limit stays on. If the new plan has that limit, run in Terminal: "
                + noLimitOffCommand(a.label)
        }
        guard a.role == Role.main else { return nil }
        return
            "If the new plan has no 5-hour limit, this main account also needs, in Terminal: "
            + FiveHourSuggestion.command(label: a.label)
    }

    /// The words of the three questions. They are consent words: what the tool will do is listed by
    /// the tool itself, and the sheet shows that list whole.
    public static func reviewSheet(_ draft: ReviewDraft) -> ConfirmSheet {
        let label = Display.safe(draft.label, limit: 32)
        switch draft.ask {
        case .share(let repair):
            return ConfirmSheet(
                title: repair
                    ? "Repair the shared settings of \"\(label)\"?"
                    : "Share your settings with \"\(label)\"?",
                text:
                    "This account then uses the settings, hooks, instructions, skills, agents and commands of your default Claude Code folder, and its rules when it has them, and follows later changes to them. "
                    + Messages.notCarriedOver,
                listTitle: "What the tool will do:", list: draft.lines,
                button: ConfirmSheet.linkButton(repair: repair))
        case .plan(let recorded, let seen, let note):
            let words =
                "The account was recorded with the plan \(Display.safe(recorded, limit: 64)), and its last sign-in check saw \(Display.safe(seen, limit: 64)). No pick uses it until you accept the change. Accept it only if you changed the plan. The use read on the old plan is deleted and read again."
            return ConfirmSheet(
                title: "Accept the new plan of \"\(label)\"?",
                text: note.map { words + " " + $0 } ?? words, listTitle: nil, list: [],
                button: ConfirmSheet.planButton)
        case .hooks:
            return ConfirmSheet(
                title: "Accept your hooks as they are now?",
                text:
                    "Claude Code runs hooks by itself, on every account that uses your default Claude Code folder or its settings. Accept them only if you know each hook below.",
                listTitle: "What the tool found:", list: draft.lines,
                button: ConfirmSheet.acceptButton)
        }
    }

    /// The main account's reserve in words: whether its weekly use is under the line by the margin,
    /// the line and margin, and the days to the weekly reset that set the line. It speaks of the
    /// line alone, because a pick refuses a main account for other reasons too.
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
        case true?: lead = "Weekly use under the line"
        case false?: lead = "Weekly use not under the line by the margin, held for you"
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
    /// reads done only once a check has seen it signed in. The setup is complete once every step
    /// reads done.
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
                    actionEnabled: canAct && account != nil && !done),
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
                id: 2, title: "Share settings", command: nil, state: linked ? .done : .todo,
                action: .shareSettings(label: label, digest: nil), actionTitle: "Share settings",
                actionEnabled: canAct && !linked),
            AddStep(
                id: 3, title: byButton ? "Sign in" : "Sign in, in Terminal",
                command: byButton ? nil : loginCommand.display(),
                state: done ? .done : .todo, action: byButton ? loginCommand : nil,
                actionTitle: byButton ? "Sign in..." : nil,
                actionEnabled: canAct && linked && offersSignIn(state)
                    && account.flatMap(signInBlocked) == nil, note: blocked),
        ]
    }
}
