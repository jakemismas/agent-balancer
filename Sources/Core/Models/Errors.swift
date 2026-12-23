import Foundation

/// Error and warning codes of the states table (docs/ARCHITECTURE.md section 9).
public enum StateCode: String, Codable, Sendable, CaseIterable {
    case loginRejected = "login_rejected"
    case wrongAccount = "wrong_account"
    case duplicateLogin = "duplicate_login"
    case settingsChanged = "settings_changed"
    case planChanged = "plan_changed"
    case accountEnded = "account_ended"
    case checkFailed = "check_failed"
    case limited
    case fableLimited = "fable_limited"
    case loginExpiring = "login_expiring"
    case tokenMissing = "token_missing"
    case notLinked = "not_linked"
    case possibleDuplicate = "possible_duplicate"
    case keyInSettings = "key_in_settings"
    case stale
    /// A live session names a launch file that is gone. A count only: no event, no path.
    case launchFileMissing = "launch_file_missing"
    /// A live session names a launch file that `lstat` cannot check, so it may hold a token. A
    /// count only: no event, no path.
    case launchFileUnchecked = "launch_file_unchecked"
    /// A folder account's sessions link is gone or changed. A warning only: no event, and the
    /// account stays in every pick.
    case sessionsLinkBroken = "sessions_link_broken"
    /// The default folder has a `rules` folder and a linked folder account has none. A warning
    /// only: no event, and the account stays in every pick.
    case rulesNotShared = "rules_not_shared"
}

public enum Severity: String, Sendable {
    case error
    case warning
}

/// One error or warning on an account or on the setup, with scrubbed text.
public struct Issue: Equatable, Sendable {
    public let code: StateCode
    public let severity: Severity
    public let text: String

    public init(_ code: StateCode, _ severity: Severity, _ text: String) {
        self.code = code
        self.severity = severity
        self.text = text
    }
}

/// A failure with a message that is safe to print as is.
public struct ToolError: Error, LocalizedError, Equatable, Sendable {
    public let code: StateCode?
    public let message: String

    public init(_ message: String, code: StateCode? = nil) {
        self.message = message
        self.code = code
    }

    public var errorDescription: String? { message }

    /// The text of `error`: a `ToolError`'s own message, else the system's description.
    public static func text(of error: Error) -> String {
        (error as? ToolError)?.message ?? error.localizedDescription
    }

    /// `error` with `more` after its text and with its code, for a step that failed and left
    /// something with a fix of its own.
    public static func adding(_ more: String, to error: Error) -> ToolError {
        let tool = error as? ToolError
        return ToolError(
            text(of: error) + " " + more, code: tool?.code)
    }
}

public enum Messages {
    /// A consent command asked for a typed answer where no person can type one.
    public static let terminalRequired =
        "Applying needs an interactive terminal. Run this command in your own terminal and type or paste what it asks for: the label (or `accept`), the word `uninstall` or the token. Nothing was changed."
    public static let chatShellRefusal =
        "Run this in your own terminal, outside a Claude Code session."
    /// What `add` and a read of Antigravity say while it is off: the one command that turns it on.
    public static let antigravityOff =
        "Antigravity is off. Turn it on with `agent-balancer config set antigravity.enabled true` in your own terminal."
    /// What a read of Antigravity says while no `agy` version is tested: nothing starts until then.
    public static let antigravityWaits = "Antigravity waits for a tested agy version."

    /// `remove` of the main account where no person is at a terminal, such as from the menu app.
    public static func removeMainNeedsTerminal(_ label: String) -> String {
        let safe = Display.safe(label, limit: 32)
        return
            "'\(safe)' is the main account. Removing it needs your own terminal: run `agent-balancer remove \(safe)` in Terminal. Nothing was changed."
    }
    public static let hookRecordMissing =
        "Hook record missing. Run `agent-balancer link --accept-source-change` in Terminal."
    public static let settingsChanged =
        "Settings changed. Run `agent-balancer link --accept-source-change` in Terminal."
    /// The same two texts when a folder account is affected too: `--all` covers every linked folder.
    public static let hookRecordMissingAll =
        "Hook record missing. Run `agent-balancer link --accept-source-change --all` in Terminal."
    public static let settingsChangedAll =
        "Settings changed. Run `agent-balancer link --accept-source-change --all` in Terminal."

    /// The `settings_changed` text when hooks are off in the settings file `file`: what switches
    /// them off, by its key, that you remove it, and then `doctor`, whose read clears the text.
    /// Recording the hooks again cannot clear it, so `link --accept-source-change` is never named.
    /// At most three names are listed, so the fix is never cut. A name alone may switch hooks off.
    public static func hooksOff(_ cause: HooksOff, file: String) -> String {
        let flag = "`\(CallerSettings.hooksKey)`"
        let names = cause.envNames
        let shown = names.prefix(3).map { "`\(ProtectedEnv.displayName($0))`" }
        let list =
            names.count > 3
            ? shown.joined(separator: ", ") + ", and \(names.count - 3) more" : serialList(shown)
        let place = "`\(Display.safe(file, limit: 200))`"
        let check = "then run `agent-balancer doctor` in Terminal."
        if names.isEmpty {
            return "Hooks are off: \(flag) is set in \(place). Remove it from that file, \(check)"
        }
        if cause.flag {
            return
                "Hooks are off: \(flag) is set in \(place), and \(list) in its `env` key. Remove them from that file, \(check)"
        }
        let verb = names.count == 1 ? "is" : "are"
        let them = names.count == 1 ? "it" : "them"
        return
            "Hooks may be off: \(list) \(verb) set in the `env` key of \(place). Remove \(them) from that key, \(check)"
    }

    /// `items` as a sentence lists them, with a comma before the last of three: "A", "A and B",
    /// "A, B, and C".
    static func serialList(_ items: [String]) -> String {
        guard items.count > 2 else { return items.joined(separator: " and ") }
        return items.dropLast().joined(separator: ", ") + ", and " + (items.last ?? "")
    }
    /// `run` found no verdict that matches the settings file as it is now.
    public static let settingsNotChecked =
        "Settings changed since the last check. Run `agent-balancer doctor` in Terminal."
    /// The default folder's settings path is a link to nothing, which no reader can clear.
    public static let settingsLinkGoesNowhere =
        "The default folder's settings file is a link that goes nowhere. Repair the link or remove it, then run `agent-balancer doctor` in Terminal."
    /// The default folder's settings path is a folder or another entry that is not a file.
    public static let settingsNotAFile =
        "The default folder's settings file is not a file. Replace it with a file or remove it, then run `agent-balancer doctor` in Terminal."
    /// A link change whose settings verdict failed or changed after the typed approval.
    public static let settingsMovedAfterApproval =
        "The default folder's settings changed after you approved, so nothing was changed."
    public static let keyInSettings =
        "Settings carry an API key or key helper. Every account is skipped."
    public static let notSetUp = "Setup has not run. Run `agent-balancer init`."

    public static func notLinked(_ label: String) -> String {
        "Settings not shared. Press Share settings in Manage accounts, or run `agent-balancer link \(Display.safe(label, limit: 32))` in Terminal."
    }

    public static func linkBroken(_ label: String) -> String {
        "A shared link is broken. Press Repair in Manage accounts, or run `agent-balancer link --repair \(Display.safe(label, limit: 32))` in Terminal. If repair refuses, fix the item it names, in the default folder or in the account folder, then run it again."
    }

    /// The account still works; only the chats of other accounts are out of its sight.
    public static func sessionsLinkBroken(_ label: String) -> String {
        let command = "`agent-balancer share-sessions \(Display.safe(label, limit: 32))"
        return
            "Session sharing is broken. To share again, press Share sessions in Manage accounts, or run \(command) on` in Terminal. To stop sharing and put the account's own sessions folder back, press Stop sharing, or run \(command) off`."
    }

    /// What `verify` adds to the broken-link text when a listed link's default folder item now
    /// resolves elsewhere.
    public static func olderTargetDetail(_ name: String) -> String {
        "the link of \(name) points to an older target than the default folder's \(name)"
    }

    /// The reason `pick` and `run` give for such a link.
    public static func olderTarget(_ label: String, _ name: String) -> String {
        "The link of \(name) points to an older target. Run `agent-balancer link --repair \(Display.safe(label, limit: 32))` in Terminal."
    }

    /// What a check says when a listed link's default folder item exists but no longer resolves:
    /// `link --repair` refuses such an item until it is fixed.
    public static func unresolvedItem(_ label: String, _ name: String) -> String {
        "The default folder's \(name) no longer resolves. Fix it there first, then run `agent-balancer link --repair \(Display.safe(label, limit: 32))` in Terminal."
    }

    /// What a check says when `lstat` cannot check a listed link's default folder item, as when
    /// its access list denies `readattr`. It may be a link, so the commands that carry `-h` keep
    /// to the item itself; plain `chmod -N` has no `-h` and acts on what a link points to, so the
    /// text names it only where `readlink` shows no link. `link --repair` is not named: `link`
    /// would read the item as gone and drop its link.
    public static func uncheckedItem(_ name: String, _ place: String) -> String {
        "The default folder's \(name) cannot be checked, so the tool cannot tell where it resolves. Its access list may deny you `readattr`, a folder above it may deny you search, or the disk may fail to read it; only the first is cleared by a command named here. Run `chmod -h -N \(place)` in Terminal. \(ownListBlocksOne)"
    }

    public static let oneAccountPerFolder =
        "Never sign a different account into a folder that already has chats. Add a new folder for the new account instead."

    /// `login` over a folder sign-in its last probe found rejected, when the run cannot show that
    /// it signed the folder in again.
    public static func signInNotRenewed(_ label: String) -> String {
        let safe = Display.safe(label, limit: 32)
        return
            "This run did not show a new sign-in, so the probe's rejection stands. Run `agent-balancer login \(safe) --browser`, or `agent-balancer refresh --label \(safe) --force` once it is signed in."
    }

    /// `login --browser` for a folder whose expected email fails `ConfigValidator.isPlainEmail`.
    public static func emailNotPlain(_ label: String) -> String {
        "The expected email of '\(Display.safe(label, limit: 32))' cannot be passed to claude safely. Fix it with `agent-balancer config set`."
    }

    /// The `plan_changed` text with no fix, for an account whose plan change ends it.
    /// `PlanChange.text` picks among the three. The plan names stay in the registry and the status
    /// fields.
    public static let planDiffers = "Plan differs from the expected tier."
    /// The text while a person can accept the plan. A pick shows 200 characters of it.
    public static let planChanged =
        planDiffers
        + " If the new plan is right, run in your own terminal, outside a chat: `agent-balancer config show --emails`, then `agent-balancer config set <label> plan <plan>`."
    /// The text for a check that read no plan, which leaves none to accept.
    public static let planNotRead =
        planDiffers
        + " The last check read no plan. If the account still has its plan, run in your own terminal, outside a chat: `agent-balancer config set <label> plan none`."
    /// The first sentence of the `wrong_account` text, for a command that has just failed and
    /// names its own next step.
    public static let wrongAccountHead = "Folder is logged in as another account."
    /// The `wrong_account` text and its next step. A folder account names the one command that its
    /// menu and window steps copy, which says itself whether the folder may be signed in again or
    /// must be signed out first.
    public static func wrongAccount(_ label: String, kind: String) -> String {
        let step =
            kind == Kind.login
            ? "Run `claude auth login` in Terminal and sign in as the expected account."
            : "Run `agent-balancer login \(Display.safe(label, limit: 32)) --browser` in Terminal; it says what to do next."
        return "\(wrongAccountHead) \(step)"
    }
    /// A sign-in that reports no email cannot be matched to the account's expected email.
    public static let signInEmailMissing =
        "Check failed: the sign-in reported no email, so it could not be confirmed as this account."
    /// A login or folder account that holds no email cannot be checked against its sign-in.
    public static let emailNotRecorded =
        "Check failed: no email is recorded for this account, so its sign-in cannot be confirmed."
    public static let signExpectedBackIn =
        "Sign the expected account back in to this folder. Do not relabel the folder."
    /// The same step for a login account, the default folder's own sign-in.
    public static let signExpectedBackInLogin =
        "Run the command below and sign the expected account back in."

    /// `uninstall` with a data folder that is a link, which it never follows.
    public static let uninstallDataFolderIsALink = uninstallFolderIsALink(
        "The data folder", "~/.agent-balancer")
    /// `uninstall` with something other than a folder where the data folder belongs.
    public static let uninstallDataFolderIsNotAFolder = uninstallFolderIsNotAFolder(
        "~/.agent-balancer")
    /// `uninstall` with a data folder that another user owns.
    public static let uninstallDataFolderIsNotYours =
        "The data folder `~/.agent-balancer` belongs to another user, so `uninstall` cannot check what the tool made there. Nothing was removed. Run `agent-balancer uninstall` as that user."

    /// `uninstall` with a link where a folder of the tool belongs, which it never follows.
    /// `place` is the folder's path as the person types it.
    public static func uninstallFolderIsALink(_ subject: String, _ place: String) -> String {
        "\(subject) `\(place)` is a link, and `uninstall` never follows one, so it cannot check what the tool made. Nothing was removed. Move the folder it points to back in place of the link, or delete the link if that folder is gone, then run `agent-balancer uninstall` again."
    }

    /// `uninstall` with something other than a folder or a link where a folder of the tool
    /// belongs.
    public static func uninstallFolderIsNotAFolder(_ place: String) -> String {
        "`\(place)` is not a folder, and the tool only ever makes a folder there, so `uninstall` cannot check it. Nothing was removed. Check what it is and move it away, then run `agent-balancer uninstall` again."
    }

    /// Why `uninstall` refuses `entry` where the folder `place` in the data folder belongs, or nil
    /// when it is missing or a real folder of the user's that passes the folder checks.
    public static func uninstallRefusal(
        _ subject: String, _ place: String, _ entry: NoFollowWriter.PlaceEntry
    ) -> String? {
        switch entry {
        case .missing, .folder:
            return nil
        case .link:
            return uninstallFolderIsALink(subject, place)
        case .notFolder:
            return uninstallFolderIsNotAFolder(place)
        case .notYours:
            return
                "\(subject) `\(place)` belongs to another user, so `uninstall` cannot check what the tool made in it. Nothing was removed. Move it out of `~/.agent-balancer`, then run `agent-balancer uninstall` again."
        case .problem(let problem):
            return uninstallFolderRefused(subject, place, problem)
        }
    }

    /// `uninstall` with a folder of the user's that fails the folder checks. `place` is the
    /// folder's path as the person types it. One wider than 0700, one whose access list lets
    /// another user or group in, or one that cannot be opened or searched, is a real folder whose
    /// mode `lstat` read, never a link, so its commands take no `-h`, `chmod -N` clears its
    /// access list without opening it, and a lock or an append-only flag, which keeps `chmod`
    /// from changing it, is cleared first. An entry `lstat` cannot check may be a link, so the
    /// commands that carry `-h` keep to the entry itself; plain `chmod -N` has no `-h` and acts on
    /// what a link points to. `chmod -h -N` opens the entry, so it fails where the entry's mode or
    /// its own access list denies its owner `read` (`ownListBlocksOne` names the fix for each),
    /// and `-N` goes first because `chmod -h 700` fails while `lstat` does.
    public static func uninstallFolderRefused(
        _ subject: String, _ place: String, _ problem: NoFollowWriter.FolderProblem
    ) -> String {
        let again = "then run `agent-balancer uninstall` again."
        switch problem {
        case .widerThanPrivate:
            return
                "\(subject) `\(place)` is wider than 0700, so `uninstall` cannot check what the tool made in it. Nothing was removed. "
                + unlockingFirst(place, then: "`chmod 700 \(place)`, \(again)")
        case .sharedByAccessList:
            return
                "\(subject) `\(place)` has an access list that lets another user or group in, or that cannot be read, so `uninstall` cannot check what the tool made in it. Nothing was removed. "
                + unlockingFirst(place, then: "`chmod -N \(place)`, \(again)")
        case .cannotOpen:
            return
                "\(subject) `\(place)` cannot be opened or searched, so `uninstall` cannot check what the tool made in it. Nothing was removed. "
                + unlockingFirst(
                    place, then: "`chmod -N \(place)`, then `chmod 700 \(place)`, \(again)")
        case .cannotCheck:
            return
                "\(subject) `\(place)` cannot be checked, so `uninstall` cannot tell what it is or what the tool made in it. Nothing was removed. Run `chmod -h -N \(place)`, then `chmod -h 700 \(place)`, then run `agent-balancer uninstall` again. \(ownListBlocksOne)"
        }
    }

    /// What `login` prints for a new token the service rejects at its first check: one more
    /// check first, since a rejection can pass, and a new sign-in only when the service rejects
    /// the token again.
    public static func newTokenRejected(_ label: String) -> String {
        let safe = Display.safe(label, limit: 32)
        return
            "The service rejected the new token for '\(safe)'. Run `agent-balancer refresh --label \(safe)` once; if the service rejects it again, run `agent-balancer login \(safe)` in Terminal."
    }

    /// What `login` prints when its first check could not use the token file it just saved, such
    /// as one changed or moved meanwhile: the token was saved, so `doctor` names what to fix.
    public static func savedTokenNotUsable(_ label: String) -> String {
        "The token file of '\(Display.safe(label, limit: 32))' could not be used for the first check. Run `agent-balancer doctor` in Terminal."
    }

    /// What `login` says when the account was removed while the person signed in.
    static func accountGoneTokenNotSaved(_ label: String) -> String {
        "No account is labelled '\(Display.safe(label))' any more, so the token was not saved."
    }

    /// What `login` adds when a step after the sign-in refuses before the new token is saved,
    /// as only a change made while the person signed in or a lock held that long can make it.
    public static func tokenNotSaved(_ label: String) -> String {
        let safe = Display.safe(label, limit: 32)
        return
            "The new token for '\(safe)' was not saved. Once the above is fixed, run `agent-balancer login \(safe)` again."
    }

    /// What a command says when the stored reading of `label` is still there after its delete,
    /// ahead of the refusal that names what keeps it. `place` is the readings folder.
    public static func readingNotDeleted(_ label: String, in place: String) -> String {
        "The stored reading of '\(Display.safe(label, limit: 32))' in `\(place)` could not be deleted."
    }

    /// What a rename adds when it saved the registry and could not then drop the old label's
    /// lease entries: the label changed, every open pick counts for the new label, and the old
    /// entries in `place`, the lease file, stay until their picks end.
    public static func renamedLeasesNotDropped(old: String, new: String, place: String) -> String {
        let from = Display.safe(old, limit: 32)
        let to = Display.safe(new, limit: 32)
        return
            "The label changed from '\(from)' to '\(to)', and its open picks count for '\(to)', but their old entries under '\(from)' in `\(place)` were not dropped. Until those picks end, an account labelled '\(from)' counts them too."
    }

    /// Why `config set` changes nothing for an account whose `accountKey` other accounts share:
    /// the change finds the account again by that key, so it could land on another one.
    public static func accountKeyShared(_ labels: [String]) -> String {
        let list = serialList(labels.map { "'\(Display.safe($0, limit: 32))'" })
        let place = NoFollowWriter.place([ConfigStore.fileName])
        return
            "The accounts \(list) share one accountKey in `\(place)`, so nothing was changed. Give each its own accountKey there, then try again."
    }

    /// What a refused rename adds when its undo could not take back the copies of the open leases
    /// it wrote under `new` in `place`, the lease file: an account that takes `new` counts them
    /// until their picks end, which fails closed for it.
    static func renameLeaseCopiesLeft(new: String, place: String) -> String {
        let to = Display.safe(new, limit: 32)
        return
            "The copies of its open picks under '\(to)' in `\(place)` were not taken back. Until those picks end, an account labelled '\(to)' counts them too."
    }

    /// What a refused rename adds when its undo could not delete the copy of the reading it saved
    /// under `new` in `place`, the readings folder, which `add`, `init` and a rename onto `new`
    /// delete before an account starts on that label.
    static func renameReadingCopyLeft(new: String, place: String) -> String {
        let to = Display.safe(new, limit: 32)
        return
            "The copy of its reading under '\(to)' in `\(place)` was not deleted. An `add`, `init` or rename that takes '\(to)' deletes it first."
    }

    /// What a check before a write adds when the file or folder it made to test a folder stays
    /// there after the refusal, as an entry on the folder that denies deleting what is in it
    /// keeps it. It is empty, and its own access list is cleared unless that clear is what
    /// failed.
    public static func checkLeft(_ place: String, folder: Bool) -> String {
        "The check left the empty \(folder ? "folder" : "file") `\(place)` there; move it out of the way once that is done."
    }

    /// What `login` says once the new token is saved and a step after the save did not finish.
    /// It names the command that finishes the job, never a new sign-in.
    public static func tokenSavedNoSignIn(_ label: String) -> String {
        let safe = Display.safe(label, limit: 32)
        return
            "The new token for '\(safe)' is saved, so no new sign-in is needed. Once the above is fixed, run `agent-balancer refresh --label \(safe)` to check it."
    }

    /// What a folder account's `login` says when its sign-in worked and the plan it found could
    /// not be saved. The next `refresh` that checks the sign-in records it.
    public static func planNotRecorded(_ label: String, _ reason: String) -> String {
        let safe = Display.safe(label, limit: 32)
        return
            "'\(safe)' is signed in, but its plan could not be recorded: \(reason) Once that is fixed, run `agent-balancer refresh --label \(safe)`, which records it; no new sign-in is needed."
    }

    /// The save's own step after the token file: its time. The config keeps the time saved
    /// before, for the token the new one replaced, so the estimated end can show early, never
    /// late.
    static func tokenDateNotSaved(_ reason: String) -> String {
        "The time the new token was made could not be saved in `~/.agent-balancer/config.json`, so its estimated end still counts from the time saved before, or from the token file's last change when there is none, and may show early: \(reason)"
    }

    static func launchFilesNotRewritten(_ label: String, _ reason: String) -> String {
        "Launch files of '\(Display.safe(label, limit: 32))' could not all be rewritten with the new token, so a session that uses one keeps the old token until it ends: \(reason)"
    }

    /// `items` as a sentence lists them: `a`, `a and b`, `a, b and c`.
    static func listed(_ items: [String]) -> String {
        items.count > 1
            ? items.dropLast().joined(separator: ", ") + " and " + (items.last ?? "")
            : items.joined()
    }

    // MARK: Folder trust. No text names the folder, so none can carry its path.

    static func trustCopied(_ label: String, from other: String) -> String {
        "'\(Display.safe(label, limit: 32))' now trusts this folder, as '\(Display.safe(other, limit: 32))' does."
    }

    static func trustedAlready(_ label: String) -> String {
        "'\(Display.safe(label, limit: 32))' already trusts this folder."
    }

    static func trustedNowhere(_ label: String) -> String {
        "No other account of yours trusts this folder, so '\(Display.safe(label, limit: 32))' got no trust."
    }

    /// How the person gives the folder an answer of its own. Without a label, any account will do.
    /// The step names `run`, because a typed `claude` starts on the default folder.
    /// Claude Code asks nothing in a plain folder below a trusted one, so the text also says what to
    /// do when no question comes. That leaves the check to Claude Code, so no version older than the
    /// tested ones may get this text.
    static func acceptTrust(on label: String?) -> String {
        let step =
            label.map {
                "Run `agent-balancer run \(Display.safe($0, limit: 32))` in this folder once and accept Claude Code's question."
            }
            ?? "Run `agent-balancer run <label>` in this folder once, for any of your accounts, and accept Claude Code's question."
        return step
            + " If it asks nothing there, this folder or one above it is already trusted; then start an interactive or `claude --bg` session, and Claude Code decides."
    }

    /// What `run` says in place of that step. It never says that Claude Code asks: with `-p`, or
    /// below a trusted plain folder, it does not.
    static let trustAskedIfNeeded = "Claude Code asks you if it needs to."

    /// `asked` is the account whose folder the checks refuse.
    static func trustNotAsked(_ asked: String) -> String {
        "'\(Display.safe(asked, limit: 32))' was not asked whether it trusts this folder, so no trust was copied."
    }

    /// `oldest` is the first version whose trust calls were tested, such as 2.1.353. Later versions
    /// of its first two numbers count too.
    static func trustVersionUntested(_ version: String, oldest: VendorVersion) -> String {
        let parts = oldest.parts.map(String.init)
        let line = parts.prefix(2).joined(separator: ".")
        return
            "Trust is copied only with Claude Code \(parts.joined(separator: ".")) and later \(line) versions, and this is \(version)."
    }

    static let trustVersionUnread = "Claude Code did not say its version, so no trust was copied."

    /// The steps for a version that is asked nothing, where an answer in the folder changes nothing.
    static let trustUpdate = "Update Claude Code with `claude update`, then run this again."
    static let trustCheckVersion = "Check that `claude --version` shows one, then run this again."

    /// `asked` is the account that gave no answer.
    static func trustUnanswered(_ asked: String) -> String {
        "Claude Code gave no usable trust report for '\(Display.safe(asked, limit: 32))', so its trust could not be checked and none was copied."
    }

    /// It may have been recorded all the same, so the text does not say that nothing changed.
    static func trustUnconfirmed(_ label: String) -> String {
        "Claude Code did not confirm that '\(Display.safe(label, limit: 32))' trusts this folder now."
    }

    /// The last report says trusted, but for another repository than the one another account trusts.
    static func trustMoved(_ label: String) -> String {
        "This folder belongs to another repository now, and '\(Display.safe(label, limit: 32))' may trust that whole repository."
    }

    static let trustStartNothing = "Start nothing in this folder yet."
    static let trustTakeBack = "If you did not mean that, end any session here and " + takeBack
    static let trustEndSession = "End this session if you did not mean that, and " + takeBack

    /// Every account, because the next copy takes that trust for the person's own answer. The guide
    /// has no path here: an installed tool comes without it.
    private static let takeBack =
        "take the trust back on every account. The guide of agent-balancer says how, under \"Trust a folder once\"."

    static func trustBusy(_ label: String) -> String {
        "Another command is still copying this folder's trust to '\(Display.safe(label, limit: 32))'."
    }

    static func trustOutOfTime(_ label: String) -> String {
        "The time to copy this folder's trust to '\(Display.safe(label, limit: 32))' ran out, so nothing was recorded."
    }

    static let trustTryAgain = "Try again in a moment."

    static func trustOtherEngine(_ label: String, _ engine: String) -> String {
        "'\(Display.safe(label, limit: 32))' is a \(Display.safe(engine, limit: 32)) account. Trust is copied only between Claude Code accounts."
    }

    static let trustHomeFolder =
        "This is your home folder or a folder above it, so trust here would cover all your files and is never copied. Run this in a project folder."
    static let trustHomeRepository =
        "This folder belongs to a repository that holds your home folder, so its trust would cover all your files and is never copied. Run `agent-balancer run <label>` in this folder and answer Claude Code's question yourself."
    static let trustOwnFolder =
        "This folder belongs to agent-balancer, so its trust is never copied. Run this in a project folder."
    static let trustFolderGone = "This folder no longer exists. Run this in a project folder."

    public static let notCarriedOver =
        "MCP servers do not carry over to a folder account: add them in that folder. Your accounts share one settings file, so turning a plugin on or off in one account does it for all. Claude's notes, saved workflows, output styles and key bindings stay with each account, unless you linked them yourself. `link` shares your rules folder. What every chat must know belongs in CLAUDE.md, which is shared."

    /// The `token_missing` text for a token file that is absent, not private by its kind, owner or
    /// mode, or does not parse (docs/ARCHITECTURE.md section 9).
    public static func tokenMissing(_ label: String) -> String {
        "No token saved. Run `agent-balancer login \(Display.safe(label, limit: 32))` in Terminal."
    }

    /// The `login_rejected` text of a probe that got an auth error: what a token account's status
    /// row shows unless the account is marked ending soon, and what `run` refuses such an account
    /// with.
    public static let probeLoginRejected =
        "Login rejected. Sign in to this account again, then run `agent-balancer refresh`."

    /// The `login_rejected` text of an account that is ending: a rejected sign-in may also be the
    /// plan's end.
    public static let loginRejectedEnding =
        "Login rejected. Sign in again in Terminal; if it will not sign in, the plan has ended."

    /// The `login_rejected` text of a folder account's sign-in check.
    public static func folderLoginRejected(_ label: String) -> String {
        "Login rejected. Run `agent-balancer login \(Display.safe(label, limit: 32))` in Terminal."
    }

    /// The `login_rejected` text of the default login's sign-in check.
    public static let loginAccountRejected =
        "Login rejected. Run `claude auth login` and sign in again, then run `agent-balancer refresh`."

    /// The durable token rejections, as a person types the path.
    public static let tokenRejectionsPlace = "~/.agent-balancer/state/token-rejections.json"

    /// What `status`, `doctor` and a refused `run` say while the durable token rejections cannot
    /// be read, which keeps every token account out of `pick` and `run`: the file and its fix,
    /// never its content. The refresh goes first, so `state/current.json` holds each rejection it
    /// finds before the file goes.
    public static let tokenRejectionsUnreadable =
        "`\(tokenRejectionsPlace)` cannot be read, so `pick` and `run` keep every token account out. Run `agent-balancer refresh --force` in Terminal, and again until it checks every account, then move it out of `~/.agent-balancer`. If a newer version of the tool wrote it, moving it out drops that version's records."

    /// `status` exits 1 with this when another command held the history lock past the wait.
    public static let statusBusy =
        "status busy: another command is updating the status. Try again."

    /// Every command that takes the pick lock exits 1 with this when another command held it past
    /// the wait: `pick`, `run`, a Codex `run` and each command that changes an account.
    public static let pickBusy =
        "pick busy: another command is picking or changing accounts. Try again in a moment."

    /// Printed by `refresh` and `pick` when the status rebuild at their end saved nothing because
    /// another command held the status lock.
    public static let statusNotRebuilt =
        "The status was not rebuilt because another command held its lock. What this run found is not in the status yet. Run `agent-balancer refresh` again."

    /// Printed by `refresh` for sign-in checks it did not start, or cut off, because its deadline
    /// passed.
    public static func signInChecksCutOff(_ labels: [String]) -> String {
        let shown = labels.map { Display.safe($0, limit: 32) }.joined(separator: ", ")
        return
            "The sign-in check of \(shown) was not finished: the refresh ran out of time. The status keeps the last sign-in check it has."
    }
}
