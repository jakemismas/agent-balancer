import Foundation

/// What the link manifest says about one folder account.
public enum FolderVerdict: Equatable, Sendable {
    /// Linked, and every listed link and target is as recorded.
    case ok
    /// No `link` run ever finished for this folder.
    case notLinked
    /// A listed link or its target is gone or changed.
    case broken(String)
    /// A listed link still points at its recorded target, but the default folder's item now
    /// resolves elsewhere. It names the item.
    case olderTarget(String)
    /// A listed link still points at its recorded target, but the default folder's item no
    /// longer resolves: a link to nothing, or an item that is not yours or not a plain file or
    /// folder. It names the item.
    case unresolved(String)
    /// The default folder's item of a listed link cannot be checked; the text names the item and
    /// the commands that let the tool check it.
    case unchecked(String)
    /// The folder checks refuse the account's folder; the text names it and its fix.
    case refused(String)
}

public struct FolderFacts: Equatable, Sendable {
    public var verdict: FolderVerdict
    /// True when the account's list holds the shared settings link, so hook changes reach it.
    public var sharesSettings: Bool

    public init(verdict: FolderVerdict, sharesSettings: Bool) {
        self.verdict = verdict
        self.sharesSettings = sharesSettings
    }
}

/// The drift checks of docs/ARCHITECTURE.md section 5.7 for a folder account. Links and targets are
/// checked by metadata only: nothing inside a linked folder is listed or read, no inode or whole
/// file hash is compared, and no content is printed.
public enum Verifier {
    public struct Failure: Equatable, Sendable {
        public var code: StateCode
        /// The short reason `pick` shows for the skipped account.
        public var reason: String
        /// The text `verify` and `status` show.
        public var text: String
    }

    /// Checks 1 and 2: every shared source that exists is listed, and each listed link is still a symlink to its recorded target, and each target
    /// still exists, is owned by the user, and is a file (the two files) or a folder (the three
    /// folders), and is still where the default folder's item resolves. No process runs and no
    /// settings file is read.
    public static func linkFacts(context: ToolContext, label: String) -> FolderFacts {
        let hooks = HookRecord(context: context)
        // A folder the checks refuse is named with its fix, never as a broken or missing link.
        if let text = FolderPaths.refusalIfAny(context: context, label: label) {
            return FolderFacts(verdict: .refused(text), sharesSettings: hooks.sharesSettings(label))
        }
        guard hooks.isLinked(label) else {
            return FolderFacts(verdict: .notLinked, sharesSettings: false)
        }
        // A moved account folder takes its links along, so `link --repair` cannot help.
        if FolderPaths.state(context: context, label: label) == .missing {
            return FolderFacts(
                verdict: .refused(FolderPaths.missingText(label)),
                sharesSettings: hooks.sharesSettings(label))
        }
        let entries = hooks.entries(for: label)
        let shares = hooks.sharesSettings(label)
        for entry in entries {
            let name = URL(fileURLWithPath: entry.path).lastPathComponent
            guard let item = SharedItems.all.first(where: { $0.name == name }) else {
                return FolderFacts(
                    verdict: .broken("a listed link is not one the tool makes"),
                    sharesSettings: shares)
            }
            guard hooks.isIntact(entry) else {
                return FolderFacts(
                    verdict: .broken("\(name) is no longer the recorded link"),
                    sharesSettings: shares)
            }
            var st = stat()
            guard stat(entry.target, &st) == 0 else {
                // A default folder that cannot be searched hides the target; no repair helps.
                if errno == EACCES {
                    return FolderFacts(
                        verdict: .refused(hooks.defaultFolderNotSearchedText()),
                        sharesSettings: shares)
                }
                return FolderFacts(
                    verdict: .broken("the target of \(name) is missing"), sharesSettings: shares)
            }
            let kind = st.st_mode & S_IFMT
            let typeOk = item.isFolder ? kind == S_IFDIR : kind == S_IFREG
            guard typeOk, st.st_uid == context.ownerId else {
                return FolderFacts(
                    verdict: .broken("the target of \(name) is not yours or has changed type"),
                    sharesSettings: shares)
            }
            // A default folder item pointed elsewhere leaves this account on the old target.
            if let verdict = hooks.defaultItemVerdict(entry, isFolder: item.isFolder) {
                return FolderFacts(verdict: verdict, sharesSettings: shares)
            }
        }
        if let name = hooks.firstUnlinkedSource(for: label) {
            return FolderFacts(
                verdict: .broken("\(name) exists in the default folder and is not linked"),
                sharesSettings: shares)
        }
        return FolderFacts(verdict: .ok, sharesSettings: shares)
    }

    /// The text about the default folder's personal rules when a linked folder account has no
    /// `rules` of its own or has a link to them that its list does not name, or nil. It is no
    /// failure and keeps nothing out of a pick: the account works, only without those rules. A
    /// folder the checks refuse gives none.
    public static func rulesWarning(context: ToolContext, label: String) -> String? {
        let hooks = HookRecord(context: context)
        guard hooks.isLinked(label), hooks.defaultHasRules,
            FolderPaths.refusalIfAny(context: context, label: label) == nil
        else { return nil }
        let writer = NoFollowWriter(root: context.dataRoot)
        let folders = FolderPaths.folders(label: label)
        let own: OwnFileInfo?
        do {
            own = try writer.checkedInfo(folders: folders, name: SharedItems.rulesName)
        } catch {
            // An entry that cannot be checked is said nothing about.
            return nil
        }
        guard own == nil else {
            // A link into the default folder that no list names stays behind at `unlink`.
            guard hooks.rulesEntry(for: label) == nil,
                let target = hooks.defaultRulesTarget,
                (try? writer.hasLink(folders: folders, name: SharedItems.rulesName, target: target))
                    == true
            else { return nil }
            return Messages.rulesLinkNotListed(label)
        }
        return Messages.rulesNotShared(label)
    }

    /// The warning about a sessions link that is not in place, or nil. It is no failure: the
    /// account keeps its settings and stays in every pick. A folder the checks refuse gives none,
    /// since its own error names the fix.
    public static func sessionsWarning(context: ToolContext, label: String) -> Issue? {
        guard SessionsLink(context: context).state(label) == .broken,
            FolderPaths.refusalIfAny(context: context, label: label) == nil
        else { return nil }
        return Issue(.sessionsLinkBroken, .warning, Messages.sessionsLinkBroken(label))
    }

    /// The hook refusal text for a folder: it names `--all` because the folder is affected.
    static func folderSettingsText(_ issue: String) -> String {
        switch issue {
        case Messages.hookRecordMissing: return Messages.hookRecordMissingAll
        case Messages.settingsChanged: return Messages.settingsChangedAll
        default: return issue
        }
    }

    /// Checks 1 to 4 for one folder account. `settingsIssue` is what a reader already found in the
    /// default folder's settings against the record (nil when they match); it counts only when the
    /// folder shares the settings link. With `stopAtFirst` the first failure ends the check, so a
    /// pick never starts `claude` for an account that already failed.
    public static func failures(
        context: ToolContext, account: Account, runner: ClaudeRunner, settingsIssue: String?,
        now: Date, stopAtFirst: Bool
    ) -> (failures: [Failure], check: AccountCheck?) {
        var found = linkFailures(
            context: context, account: account, settingsIssue: settingsIssue,
            stopAtFirst: stopAtFirst)
        if stopAtFirst, !found.isEmpty { return (found, nil) }
        let check = FolderKind().check(account: account, runner: runner, now: now)
        // The folder check names a refused folder again; each text is shown once.
        for issue in check.issues
        where issue.severity == .error && !found.contains(where: { $0.text == issue.text }) {
            found.append(
                Failure(
                    code: issue.code, reason: Display.safe(issue.text, limit: 200),
                    text: issue.text))
        }
        return (found, check)
    }

    /// Checks 1 to 3 for one folder account, in the order and with the texts of `failures`: the
    /// link facts, then `settingsIssue` when the folder shares the settings link. It reads the
    /// link record and checks files by metadata, and starts no process.
    public static func linkFailures(
        context: ToolContext, account: Account, settingsIssue: String?, stopAtFirst: Bool
    ) -> [Failure] {
        var found: [Failure] = []
        let facts = linkFacts(context: context, label: account.label)
        switch facts.verdict {
        case .notLinked:
            found.append(
                Failure(
                    code: .notLinked, reason: Messages.notLinkedReason(account.label),
                    text: Messages.notLinked(account.label))
            )
        case .broken(let detail):
            // A repair cannot fix a settings file that cannot be seen, so only its own text is given.
            if facts.sharesSettings, HookRecord.isPathProblem(text: settingsIssue) { break }
            found.append(
                Failure(
                    code: .settingsChanged, reason: "link broken",
                    text: Messages.linkBroken(account.label) + " "
                        + Display.safe(detail, limit: 120)))
        case .olderTarget(let name):
            found.append(
                Failure(
                    code: .settingsChanged, reason: Messages.olderTarget(account.label, name),
                    text: Messages.linkBroken(account.label) + " "
                        + Messages.olderTargetDetail(name)))
        case .unresolved(let name):
            let text = Messages.unresolvedItem(account.label, name)
            found.append(Failure(code: .settingsChanged, reason: text, text: text))
        case .refused(let text), .unchecked(let text):
            found.append(Failure(code: .checkFailed, reason: text, text: text))
        case .ok: break
        }
        if stopAtFirst, !found.isEmpty { return found }
        if facts.verdict != .notLinked, facts.sharesSettings, let issue = settingsIssue {
            let text = folderSettingsText(issue)
            found.append(Failure(code: .settingsChanged, reason: text, text: text))
        }
        return found
    }
}
