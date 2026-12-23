import Foundation
import Testing

@testable import Core

/// The panel's problem block and the Remove sheet's account check.
extension ManageViewModelTests {
    // MARK: The reason behind "Sign-in not confirmed" and "Account ended"

    static let problemJson = """
        { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
          "accounts": [
            { "label": "tok-hook", "role": "pool", "kind": "token", "state": "error",
              "error": { "code": "settings_changed",
                         "text": "Settings changed.\\u202e Run `agent-balancer link --accept-source-change`\\u0007 in Terminal." } },
            { "label": "tok-end", "role": "pool", "kind": "token", "state": "ended",
              "endsAt": "2026-11-01", "error": { "code": "account_ended", "text": "Account ended." } },
            { "label": "main", "role": "main", "kind": "login", "fullLogin": true,
              "state": "error", "error": { "code": "check_failed", "text": "Check failed: probe timed out." } },
            { "label": "fol-far", "role": "pool", "kind": "folder", "fullLogin": true,
              "linked": true, "state": "error", "signInCheck": "not_confirmed",
              "error": { "code": "check_failed",
                         "text": "Check failed: the sign-in is not in this account's own folder." } },
            { "label": "fol-doubt", "role": "pool", "kind": "folder", "fullLogin": true,
              "linked": true, "state": "ended", "endsAt": "2026-11-01", "signInCheck": "signed_in",
              "error": { "code": "account_ended", "text": "Account ended." } },
            { "label": "fol-long", "role": "pool", "kind": "folder", "fullLogin": true,
              "linked": true, "state": "error", "signInCheck": "signed_in",
              "error": { "code": "check_failed", "text": "\(String(repeating: "x", count: 900))" } },
            { "label": "fol-ok", "role": "pool", "kind": "folder", "fullLogin": true,
              "linked": true, "state": "ok", "planTier": "max_20x", "signInCheck": "signed_in" },
            { "label": "fol-out", "role": "pool", "kind": "folder", "fullLogin": true,
              "linked": true, "state": "error", "signInCheck": "signed_out",
              "error": { "code": "login_rejected", "text": "Logged out." } },
            { "label": "fol-new", "role": "pool", "kind": "folder", "fullLogin": true,
              "linked": true, "state": "ok" }
          ] }
        """

    @Test @MainActor func theNotConfirmedAndEndedPanelsGiveTheRowsOwnErrorDisplaySafe() throws {
        let fake = try Fake(statusJson: Self.problemJson)
        let vm = Self.model(fake)
        func panel(_ label: String) throws -> ManagePanel {
            vm.selection = label
            return try #require(vm.panel)
        }
        let cases: [(String, String, String, String)] = [
            ("tok-hook", "Sign-in not confirmed", "Settings changed", "settings_changed"),
            ("tok-end", "Account ended", "Account ended", "account_ended"),
            ("main", "Sign-in not confirmed", "Check failed", "check_failed"),
            ("fol-far", "Sign-in not confirmed", "Check failed", "check_failed"),
            ("fol-doubt", "Sign-in not confirmed", "Account ended", "account_ended"),
        ]
        let account = { (label: String) in vm.accounts.first { $0.label == label } }
        for (label, line, title, code) in cases {
            let shown = try panel(label)
            #expect(shown.signInText == line, "\(label)")
            let problem = try #require(shown.problem, "\(label)")
            #expect(problem.title == title, "\(label)")
            let text = try #require(account(label)?.error?.text)
            // A folder whose last check could not place its sign-in says that, not the row's text.
            let placed = account(label)?.signInCheck != SignInSeen.notConfirmed.rawValue
            // An ended folder placed and doubted since also names a rejected sign-in as a
            // possible cause, with the command that signs it in again.
            let doubted = label == "fol-doubt"
            let own =
                MenuBuilder.plain(text) + (doubted ? " " + ManageBuilder.possiblyRejectedText : "")
            // The title is not said twice: a text that opens with it loses that opening.
            let reason = MenuBuilder.text(placed ? own : ManageBuilder.notPlacedText, under: title)
            #expect(problem.text == reason, "\(label)")
            #expect(account(label)?.error?.code == code)
            if doubted {
                #expect(problem.steps.command == "agent-balancer login fol-doubt --browser")
            } else {
                #expect(problem.steps.steps.isEmpty && problem.steps.command == nil, "\(label)")
            }
        }
        #expect(try panel("main").problem?.text == "Probe timed out.")
        // Control and bidi characters never reach the panel as they are.
        let hook = try #require(try panel("tok-hook").problem?.text)
        #expect(!hook.unicodeScalars.contains { $0.value == 0x202E || $0.value == 0x07 })
        #expect(!hook.contains("`"))
        // An over-long text is cut.
        let long = try #require(try panel("fol-long").problem?.text)
        #expect(long.count == 403 && long.hasSuffix("..."))
        // Signed in, signed out and not signed in have no problem block.
        for label in ["fol-ok", "fol-out", "fol-new"] {
            #expect(try panel(label).problem == nil, "\(label)")
        }
    }

    /// The window's problem box says its title once, and nothing at all where Core's text is only
    /// the title. A rejected login never reaches this box (it reads as signed out), so the texts
    /// here are the check's own.
    @Test @MainActor func theProblemBoxSaysItsTitleOnceAndAnEmptyTextDrawsNothing() throws {
        let texts: [(String, String, Bool)] = [
            ("chk-mail", Messages.signInEmailMissing, false),
            ("chk-bare", "Check failed.", true),
        ]
        let accounts = texts.map { label, text, _ in
            """
            { "label": "\(label)", "role": "pool", "kind": "folder", "fullLogin": true,
              "linked": true, "state": "error", "signInCheck": "signed_in",
              "error": { "code": "check_failed", "text": "\(text)" } }
            """
        }
        let json = """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
              "accounts": [ \(accounts.joined(separator: ",")) ] }
            """
        let vm = Self.model(try Fake(statusJson: json))
        for (label, _, bare) in texts {
            vm.selection = label
            let problem = try #require(vm.panel?.problem, "\(label)")
            #expect(problem.title == "Check failed", "\(label)")
            #expect(!problem.text.lowercased().hasPrefix("check failed"), "\(label)")
            if bare { #expect(problem.text == "", "\(label)") }
        }
    }

    @Test @MainActor func aFolderSignInThatReportedNoEmailSaysSoInsteadOfTheFolderText() throws {
        // The status writes the check's text as it is, so the panel can tell this cause apart.
        #expect(Transitions.clean(Messages.signInEmailMissing) == Messages.signInEmailMissing)
        let json = """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
              "accounts": [
                { "label": "fol-mail", "role": "pool", "kind": "folder", "fullLogin": true,
                  "linked": true, "state": "error", "signInCheck": "not_confirmed",
                  "error": { "code": "check_failed", "text": "\(Messages.signInEmailMissing)" } },
                { "label": "fol-over", "role": "pool", "kind": "folder", "fullLogin": true,
                  "linked": true, "state": "error", "signInCheck": "not_confirmed",
                  "error": { "code": "settings_changed", "text": "Settings changed." } }
              ] }
            """
        let vm = Self.model(try Fake(statusJson: json))
        vm.selection = "fol-mail"
        let mail = try #require(vm.panel?.problem)
        #expect(mail.title == "Check failed")
        #expect(mail.text == MenuBuilder.text(ManageBuilder.noEmailText, under: "Check failed"))
        #expect(mail.text.hasPrefix("The sign-in reported no email"))
        // Another code over the doubt hides its cause, so the folder text stays.
        vm.selection = "fol-over"
        #expect(try #require(vm.panel?.problem).text == ManageBuilder.notPlacedText)
    }

    /// A folder account with no email can never be confirmed, so the panel names the command that
    /// sets it where the account would otherwise offer Sign in or a bare problem.
    @Test @MainActor func aFolderWithNoEmailNamesTheCommandThatSetsIt() throws {
        let command = "agent-balancer config set fol-none email <address>"
        let json = """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
              "accounts": [
                { "label": "fol-none", "role": "pool", "kind": "folder", "fullLogin": true,
                  "linked": true, "state": "error", "signInCheck": "not_confirmed",
                  "error": { "code": "check_failed", "text": "\(Messages.emailNotRecorded)" } },
                { "label": "fol-out", "role": "pool", "kind": "folder", "fullLogin": true,
                  "linked": true, "state": "error", "signInCheck": "signed_out",
                  "error": { "code": "login_rejected", "text": "Logged out." } }
              ] }
            """
        let fake = try Fake(statusJson: json)
        let vm = Self.model(fake)
        vm.selection = "fol-none"
        let problem = try #require(vm.panel?.problem)
        #expect(problem.steps.command == command)
        vm.selection = "fol-out"
        let signedOut = try #require(vm.panel)
        #expect(signedOut.signIn == nil && signedOut.signInNote != nil)
        #expect(signedOut.signInNoteCommand == "agent-balancer config set fol-out email <address>")
    }

    // MARK: An email the sign-in cannot be passed

    @Test @MainActor func aSpaceAfterTheEmailOfAnotherAccountsFolderNamesTheEmailAsTheFix() throws {
        let fake = try Fake()
        func panel(_ fields: [String: Any]) throws -> ManagePanel {
            try fake.status(changing: "fol-wrong", fields)
            let vm = Self.model(fake)
            vm.selection = "fol-wrong"
            return try #require(vm.panel)
        }
        let spaced = try panel(["email": "fol-wrong@example.com "])
        #expect(spaced.signInNote == MenuBuilder.plain(Messages.emailNotPlain("fol-wrong")))
        #expect(spaced.signInNoteCommand == "agent-balancer config set fol-wrong email <address>")
        // The steps for another account stay beside it.
        #expect(spaced.problem?.title == "Wrong account")
        #expect(spaced.problem?.steps.command == "agent-balancer login fol-wrong --browser")
        // A plain email gives no such note.
        let plain = try panel(["email": "fol-wrong@example.com"])
        #expect(plain.signInNote == nil && plain.signInNoteCommand == nil)
    }

    // MARK: The wrong_account steps

    @Test @MainActor func theWrongAccountStepsAreTheToolsOwnAndTheWindowShowsNoMenuAction() throws {
        let menu = MenuBuilder.steps(code: "wrong_account", label: "fol-wrong", kind: Kind.folder)
        #expect(menu.steps == [Messages.signExpectedBackIn, "Choose Refresh now."])
        #expect(menu.command == "agent-balancer login fol-wrong --browser")
        let fake = try Fake()
        let vm = Self.model(fake)
        let wrong = try #require(vm.accounts.first { $0.label == "fol-wrong" })
        let row = MenuBuilder.row(wrong, staleAfter: 3600)
        guard case .error(let shown) = row.body else {
            Issue.record("the menu row is not an error row")
            return
        }
        #expect(shown.steps == menu)
        vm.selection = "fol-wrong"
        let problem = try #require(vm.panel?.problem)
        #expect(problem.title == "Wrong account")
        #expect(problem.steps.steps == [Messages.signExpectedBackIn])
        #expect(problem.steps.command == "agent-balancer login fol-wrong --browser")

        // No step the window shows names an action only the menu has, for any row it reads.
        let rows = Self.folderRows + Self.otherRows
        let all = try Fake(statusJson: try Self.statusJson(rows))
        let model = Self.model(all)
        for index in rows.indices {
            model.selection = "r\(index + 1)"
            let steps = model.panel?.problem?.steps.steps ?? []
            #expect(MenuBuilder.menuOnlySteps.isDisjoint(with: steps), "r\(index + 1)")
        }
        #expect(fake.calls().isEmpty && all.calls().isEmpty)
    }

    // MARK: Remove names one account

    @Test @MainActor func removeRunsNothingWhenTheLabelNowNamesAnotherAccount() async throws {
        // The sheet opened for a folder account, then the label names a token account.
        let fake = try Fake()
        let vm = Self.model(fake)
        try Self.typedRemoveSheet(vm, "fol-ok")
        let draft = try #require(vm.removeSheet)
        #expect(draft.text == "No new chat starts on it. Its folder, login and chats stay.")
        #expect(draft.kind == Kind.folder && draft.email == "fol-ok@example.com")
        try fake.status(changing: "fol-ok", ["kind": "token"])
        await vm.confirmRemove()
        #expect(fake.calls().isEmpty)
        #expect(vm.removeSheet == nil)
        #expect(vm.bar?.ok == false)
        #expect(
            vm.bar?.text == "Nothing was removed: fol-ok is another account now. Open Remove again."
        )

        // The same kind with another email, or with none, is another account too.
        for fields in [["email": "new@example.com"], ["email": NSNull()]] as [[String: Any]] {
            let other = try Fake()
            let model = Self.model(other)
            try Self.typedRemoveSheet(model, "tok-ok")
            try other.status(changing: "tok-ok", fields)
            await model.confirmRemove()
            #expect(other.calls().isEmpty, "\(fields)")
            #expect(model.removeSheet == nil, "\(fields)")
            #expect(model.bar?.text.contains("another account now") == true, "\(fields)")
        }

        // The same account, read again, is removed once.
        let same = try Fake()
        let model = Self.model(same)
        try Self.typedRemoveSheet(model, "fol-ok")
        try same.status(changing: "fol-ok", ["email": "fol-ok@example.com", "kind": "folder"])
        await model.confirmRemove()
        #expect(same.calls() == ["remove fol-ok"])
    }
}

/// Which sign-in states show a problem block, with and without a row error, in one table.
extension ManageViewModelTests {
    /// One cell of the panel's problem rule: the sign-in state a row reads as, the problem's
    /// title (nil when the panel shows none), and the row's fields.
    struct ProblemCell {
        var reads: ManageBuilder.SignIn
        var problem: String?
        var kind = Kind.folder
        var state = "ok"
        var code: String? = nil
        var linked = true
        var tier = false
        var check: String? = nil
        var ended = false
        /// False only for a pair no row reaches, so the rule alone is checked for it.
        var reachable = true
        /// A folder row as an earlier writer left it, with no `signInCheck` key.
        var earlier = false

        var errorText: String? { code.map { "The reason for \($0)." } }

        /// An ended folder, whose problem also says that it has ended.
        var endedFolder: Bool { kind == Kind.folder && state == "ended" }

        /// An ended folder the last check placed and something doubted since.
        var doubtedUnderEnd: Bool {
            endedFolder && check == SignInSeen.signedIn.rawValue && reads == .notConfirmed
        }

        /// `text`, then the row's own end for an ended folder.
        func withEnd(_ text: String) -> String {
            endedFolder ? text + " " + MenuBuilder.plain(errorText ?? "Account ended.") : text
        }

        /// The problem text the panel should show: the row's own, or the not-placed text for a
        /// folder whose last check could not place the sign-in, which an ended folder follows with
        /// its end. An ended folder placed and doubted since adds a possibly rejected sign-in.
        var problemText: String {
            if kind == Kind.folder, check == SignInSeen.notConfirmed.rawValue {
                return withEnd(ManageBuilder.notPlacedText)
            }
            if doubtedUnderEnd {
                return MenuBuilder.plain(errorText ?? "") + " " + ManageBuilder.possiblyRejectedText
            }
            return MenuBuilder.plain(errorText ?? "")
        }
    }

    /// A status document with one account per cell, labelled `c1`, `c2` and on.
    static func problemStatusJson(_ cells: [ProblemCell]) throws -> String {
        var accounts: [[String: Any]] = []
        for (index, cell) in cells.enumerated() {
            let label = "c\(index + 1)"
            var fields: [String: Any] = [
                "label": label, "email": "\(label)@example.com", "role": "pool",
                "kind": cell.kind, "state": cell.state, "weekly": NSNull(),
            ]
            if cell.kind != Kind.token { fields["fullLogin"] = true }
            if cell.kind == Kind.folder { fields["linked"] = cell.linked }
            if cell.tier { fields["planTier"] = "max_20x" }
            if let code = cell.code, let text = cell.errorText {
                fields["error"] = ["code": code, "text": text]
            }
            if cell.kind == Kind.folder, !cell.earlier { fields["signInCheck"] = NSNull() }
            if let check = cell.check { fields["signInCheck"] = check }
            if cell.ended { fields["endsAt"] = "2026-11-01" }
            accounts.append(fields)
        }
        let document: [String: Any] = [
            "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": NSNull(),
            "accounts": accounts,
        ]
        let data = try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    @Test @MainActor func everySignInStateWithAndWithoutARowErrorShowsTheProblemItShould() throws {
        let wrong = "Wrong account"
        let cells: [ProblemCell] = [
            // Signed in: none, unless the row is in error, which says why no pick takes the
            // account, and an ended folder keeps its sign-in line and gives its own end as the
            // problem.
            ProblemCell(reads: .signedIn, problem: nil, tier: true),
            ProblemCell(reads: .signedIn, problem: nil, kind: Kind.token),
            ProblemCell(
                reads: .signedIn, problem: "Settings changed", state: "error",
                code: "settings_changed", tier: true),
            ProblemCell(
                reads: .signedIn, problem: "Plan changed", state: "error", code: "plan_changed",
                tier: true),
            ProblemCell(
                reads: .signedIn, problem: "Duplicate login", state: "error",
                code: "duplicate_login", tier: true),
            ProblemCell(
                reads: .signedIn, problem: "Account ended", state: "ended", code: "account_ended",
                tier: true, ended: true),
            ProblemCell(
                reads: .signedIn, problem: "Account ended", state: "ended", code: "account_ended",
                tier: true, check: "signed_in", ended: true),
            // Signed out: none. No row reads as signed out without a code.
            ProblemCell(reads: .signedOut, problem: nil, state: "error", code: "login_rejected"),
            ProblemCell(
                reads: .signedOut, problem: nil, kind: Kind.token, state: "error",
                code: "token_missing"),
            ProblemCell(reads: .signedOut, problem: nil, reachable: false),
            // Not signed in: none.
            ProblemCell(reads: .notSignedIn, problem: nil),
            ProblemCell(
                reads: .notSignedIn, problem: nil, state: "error", code: "not_linked",
                linked: false),
            ProblemCell(
                reads: .notSignedIn, problem: nil, state: "error", code: "check_failed",
                tier: true),
            ProblemCell(
                reads: .notSignedIn, problem: "Account ended", state: "ended",
                code: "account_ended", ended: true),
            // Another account: `wrong_account` with its steps, with or without a row error and
            // under any code.
            ProblemCell(
                reads: .otherAccount, problem: wrong, state: "error", code: "wrong_account"),
            ProblemCell(
                reads: .otherAccount, problem: wrong, state: "error", code: "settings_changed",
                check: "other_account"),
            ProblemCell(reads: .otherAccount, problem: wrong, check: "other_account"),
            ProblemCell(
                reads: .otherAccount, problem: wrong, kind: Kind.token, state: "error",
                code: "wrong_account"),
            ProblemCell(
                reads: .otherAccount, problem: wrong, kind: Kind.login, state: "error",
                code: "wrong_account"),
            // An ended folder that reads as another account's says both.
            ProblemCell(
                reads: .otherAccount, problem: wrong, state: "ended", code: "account_ended",
                check: "other_account", ended: true),
            // Ended: the row's own error, when it has one.
            ProblemCell(
                reads: .ended, problem: "Account ended", kind: Kind.token, state: "ended",
                code: "account_ended", ended: true),
            ProblemCell(
                reads: .ended, problem: "Account ended", kind: Kind.login, state: "ended",
                code: "account_ended", ended: true),
            ProblemCell(reads: .ended, problem: nil, kind: Kind.token, state: "ended"),
            // Not confirmed: the row's own error, when it has one, except a folder whose last
            // check could not place the sign-in, which says that whatever the row shows.
            ProblemCell(
                reads: .notConfirmed, problem: "Check failed", kind: Kind.token, state: "error",
                code: "check_failed"),
            ProblemCell(
                reads: .notConfirmed, problem: "Check failed", state: "error",
                code: "check_failed", check: "not_confirmed"),
            ProblemCell(
                reads: .notConfirmed, problem: "Check failed", state: "error",
                code: "settings_changed", tier: true, check: "not_confirmed"),
            ProblemCell(
                reads: .notConfirmed, problem: "Check failed", state: "ended",
                code: "account_ended", check: "not_confirmed", ended: true),
            ProblemCell(
                reads: .notConfirmed, problem: "Account ended", state: "ended",
                code: "account_ended", check: "signed_in", ended: true),
            ProblemCell(
                reads: .notConfirmed, problem: "Settings changed", kind: Kind.login,
                state: "error", code: "settings_changed"),
            ProblemCell(
                reads: .notConfirmed, problem: "Settings changed", state: "error",
                code: "settings_changed", tier: true, earlier: true),
            // An earlier writer's `check_failed` may cover a sign-in its check saw: no Sign in.
            // Not linked, it reads as a folder still to link, with Sign in off.
            ProblemCell(
                reads: .notConfirmed, problem: "Check failed", state: "error",
                code: "check_failed", tier: true, earlier: true),
            ProblemCell(
                reads: .notSignedIn, problem: nil, state: "error", code: "check_failed",
                linked: false, tier: true, earlier: true),
            ProblemCell(reads: .notConfirmed, problem: "Check failed", check: "not_confirmed"),
            ProblemCell(reads: .notConfirmed, problem: nil, kind: Kind.token, state: "error"),
        ]
        // Every state is in the table, with and without a row error.
        let states: [ManageBuilder.SignIn] = [
            .signedIn, .signedOut, .notSignedIn, .otherAccount, .ended, .notConfirmed,
        ]
        for state in states {
            for withError in [false, true] {
                #expect(
                    cells.contains { $0.reads == state && ($0.code != nil) == withError },
                    "\(state) \(withError ? "with" : "without") a row error")
            }
        }

        let fake = try Fake(statusJson: try Self.problemStatusJson(cells))
        let vm = Self.model(fake)
        #expect(vm.accounts.count == cells.count)
        for (index, cell) in cells.enumerated() {
            let label = "c\(index + 1)"
            let name = "\(label) \(cell.reads) \(cell.kind) \(cell.state) \(cell.code ?? "no code")"
            let account = try #require(vm.accounts.first { $0.label == label }, "\(name)")
            // The rule, from the state and the row.
            #expect(
                ManageBuilder.problem(account, state: cell.reads)?.title == cell.problem, "\(name)")
            let state = ManageBuilder.signInState(account)
            guard cell.reachable else {
                #expect(state != cell.reads, "\(name)")
                continue
            }
            // The panel reads the row as that state and shows what the rule says.
            #expect(state == cell.reads, "\(name): reads \(state)")
            vm.selection = label
            let panel = try #require(vm.panel, "\(name)")
            #expect(panel.problem?.title == cell.problem, "\(name)")
            guard let problem = panel.problem else { continue }
            if cell.reads == .otherAccount {
                let own = cell.code == "wrong_account" ? cell.errorText : nil
                #expect(
                    problem.text
                        == cell.withEnd(
                            MenuBuilder.plain(own ?? Messages.wrongAccount(label, kind: cell.kind))),
                    "\(name)")
                // A login account has no folder to relabel, and signs in with Claude Code's own
                // command.
                if cell.kind == Kind.login {
                    let steps = ["Open Terminal.", Messages.signExpectedBackInLogin]
                    #expect(problem.steps.steps == steps, "\(name)")
                    #expect(problem.steps.command == "claude auth login", "\(name)")
                } else {
                    #expect(problem.steps.steps == [Messages.signExpectedBackIn], "\(name)")
                }
            } else {
                #expect(problem.text == cell.problemText, "\(name)")
                if cell.doubtedUnderEnd {
                    #expect(
                        problem.steps.command == "agent-balancer login \(label) --browser",
                        "\(name)")
                } else {
                    #expect(problem.steps.steps.isEmpty && problem.steps.command == nil, "\(name)")
                }
            }
        }
        #expect(fake.calls().isEmpty)
    }

    /// The `wrong_account` problem a row's other code hides has no text of its own in the
    /// status, so the panel shows a fixed one: the text the tool writes for that code.
    @Test @MainActor func theHiddenWrongAccountTextIsTheTextTheToolWrites() throws {
        let folders = FolderAccountsTests()
        let (t, context) = try folders.setUp()
        defer { withExtendedLifetime(t) {} }
        _ = try folders.link(context)
        let account = try #require(
            try ConfigStore(context: context).loadRequired().account("spare"))
        let folder = try FolderPaths.configDir(context: context, label: "spare")
        let other = AuthObservation(
            FolderKind.evaluate(
                AuthStatus(
                    loggedIn: true, email: "other@example.com", planTier: "max_20x",
                    configDirectory: folder.path), account: account, folder: folder, now: Date()),
            now: Date())
        let shown = try Self.row(
            try StatusBuilder.rebuild(
                context: context, observations: StatusObservations(auth: ["spare": other])),
            "spare")
        let written = try #require(shown.error?.text)
        #expect(shown.error?.code == "wrong_account")
        // The same check under a hook change, which hides its code.
        let hidden = try Self.row(
            try StatusBuilder.rebuild(
                context: context,
                observations: StatusObservations(
                    settings: SettingsObservation(issue: "changed", carriesKey: false))), "spare")
        #expect(hidden.error?.code == "settings_changed")
        let tool = try Self.loggingTool(in: t.home)
        let vm = ManageViewModel(
            context: context, runner: CLIRunner(context: context, candidates: [tool.exe]),
            clock: { Self.now })
        vm.windowOpened()
        vm.selection = "spare"
        let problem = try #require(vm.panel?.problem)
        #expect(problem.title == "Wrong account")
        #expect(problem.text == MenuBuilder.plain(written))
    }
}
