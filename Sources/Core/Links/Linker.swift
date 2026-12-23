import Foundation

/// What `link` would do for one folder account, worked out without changing anything.
public struct LinkPlan: Sendable {
    public enum Action: Equatable, Sendable {
        /// Make the link.
        case create
        /// Already the exact intended link.
        case present
        /// A link the tool made points at an older target: remove it and make the new one.
        case replace
        /// The source is gone and its recorded link is still ours: remove it.
        case drop
        /// The source does not exist and nothing is recorded: skipped with a note.
        case skipMissing
        /// Something stands in the way. The whole run is refused.
        case conflict(String)
    }

    public struct Item: Sendable {
        public var name: String
        public var isFolder: Bool
        /// The resolved real target, or nil when the source is missing or refused.
        public var target: String?
        /// Whether the source is itself a link that was resolved, for the dry run.
        public var sourceIsLink: Bool
        public var action: Action
        /// What `lstat` shows at the destination now, in words.
        public var destination: String
        /// Whether the account's list holds a link for this item.
        public var listed = false
        /// Whether `lstat` could not check the source, as when an access list hides it. Only the
        /// rules item sets it, and such a link is left as it is.
        public var sourceUnchecked = false

        /// Whether the item is the rules link and the account keeps its own `rules`, so none is made.
        public var keptOwnRules: Bool {
            action == .skipMissing && target != nil && !sourceUnchecked
        }

        /// Whether the source is there and cannot be used, as a file where a folder belongs, or a
        /// link that goes nowhere. Only the rules item sets it, and such a link is left as it is.
        public var sourceUnusable = false
    }

    public var label: String
    public var folder: URL
    public var items: [Item]
    /// The link to the default folder's personal rules, an extra that no check rests on. Nil when
    /// the default folder has none and the account has no link of its own for it.
    public var rules: Item?
    /// The record of this account the plan was built from. `apply` writes only while it still holds.
    public var state: HookRecord.LinkState
    /// The default folder's settings verdict when the plan was built. `apply` goes ahead only
    /// while the verdict passes and is still this one.
    public var verdict: HookRecord.SeenSettings

    public var conflicts: [String] {
        items.compactMap { item in
            if case .conflict(let text) = item.action { return "\(item.name): \(text)" }
            return nil
        }
    }

    /// Items the list names whose source is gone. Only `--repair` takes them out of the list.
    public var skippedListed: [String] {
        items.filter { $0.listed && $0.action == .skipMissing }.map(\.name)
    }

    /// How many items `apply` counts as skipped: no source, or an own `rules` kept.
    public var skippedCount: Int {
        items.filter { $0.action == .skipMissing }.count + (rules?.keptOwnRules == true ? 1 : 0)
    }

    /// True when applying would change the folder or the manifest. A link that stands right and
    /// that the list does not name counts: applying lists it, and `verify` keeps the account out
    /// of every pick until then.
    public var changesAnything: Bool {
        (items + (rules.map { [$0] } ?? [])).contains { item in
            switch item.action {
            case .present: return !item.listed && item.target != nil
            case .skipMissing: return false
            default: return true
            }
        }
    }
}

/// `link`, `unlink` and `link --repair` for folder accounts (docs/ARCHITECTURE.md sections 5.1 and
/// 5.7). Every link is a one-hop symlink made through the no-follow writer, and a link is removed
/// only while it is still a symlink with the recorded target.
public enum Linker {
    public static func plan(context: ToolContext, config: Config, label: String, repair: Bool)
        throws -> LinkPlan
    {
        guard ConfigValidator.isValidLabel(label), let account = config.account(label) else {
            throw ToolError(Messages.noAccountLabelled(label))
        }
        guard account.kind == Kind.folder else {
            throw ToolError("'\(Display.safe(label, limit: 32))' is not a folder account.")
        }
        // Links share Claude Code's settings, so another engine's folder never gets one.
        guard account.resolvedEngine == Engine.claude else {
            throw ToolError(
                "'\(Display.safe(label, limit: 32))' is a Codex account. Only a Claude Code folder account takes links."
            )
        }
        let folder = try FolderPaths.configDir(context: context, label: label)
        try requireFolder(context: context, label: label)
        let source = try HookRecord.sharedSource(config: config, context: context)
        let writer = NoFollowWriter(root: context.dataRoot)
        let hooks = HookRecord(context: context)
        let state = hooks.linkState(for: label)
        let verdict = hooks.seenVerdict()
        let recorded = state.entries
        let folders = FolderPaths.folders(label: label)
        let again = "agent-balancer link\(repair ? " --repair" : "") \(label)"
        // One cause for every item: a default folder that cannot be searched hides all of them.
        if repair, access(source.path, X_OK) != 0, errno == EACCES {
            throw ToolError(Messages.defaultFolderNotSearched(context.display(source)))
        }

        var items: [LinkPlan.Item] = []
        for shared in SharedItems.all {
            let sourceURL = source.appendingPathComponent(shared.name)
            var item = LinkPlan.Item(
                name: shared.name, isFolder: shared.isFolder, target: nil, sourceIsLink: false,
                action: .skipMissing, destination: "absent")
            let entry = recorded.first {
                URL(fileURLWithPath: $0.path).lastPathComponent == shared.name
            }

            var sourceStatus = stat()
            let sourceExists = lstat(sourceURL.path, &sourceStatus) == 0
            // Only a missing item is gone; an access list that denies `readattr` hides one.
            let lookError = errno
            let sourceUnchecked = !sourceExists && lookError != ENOENT && lookError != ENOTDIR
            var resolvedTarget: String?
            if sourceUnchecked {
                item.action = .conflict(
                    Messages.uncheckedItem(shared.name, context.display(sourceURL)))
            }
            if sourceExists {
                item.sourceIsLink = (sourceStatus.st_mode & S_IFMT) == S_IFLNK
                let resolution = Self.resolve(sourceURL, isFolder: shared.isFolder)
                resolvedTarget = resolution.target
                if resolution.target == nil {
                    item.action = .conflict(
                        resolution.problem
                            + " Fix \(context.display(sourceURL)) in the default folder, then run `\(again)` again."
                    )
                }
            }
            item.target = resolvedTarget
            item.listed = entry != nil

            // The destination as it is now.
            var destinationNote = "absent"
            var intact = false
            var recordedIntact = false
            if let target = resolvedTarget {
                intact = try writer.hasLink(folders: folders, name: shared.name, target: target)
            }
            if let entry {
                recordedIntact = try writer.hasLink(
                    folders: folders, name: shared.name, target: entry.target)
            }
            if let info = try writer.info(folders: folders, name: shared.name) {
                destinationNote =
                    intact || recordedIntact
                    ? "a link made by this tool"
                    : (info.isRegularFile
                        ? "a file that is not a link" : "something that is not the intended link")
            }
            item.destination = destinationNote

            if case .conflict = item.action {
                items.append(item)
                continue
            }
            if !sourceExists {
                // Under repair the list stops naming an item whose source is gone, its link
                // standing or not.
                if repair, entry != nil {
                    item.action = .drop
                } else {
                    item.action = .skipMissing
                }
            } else if intact {
                item.action = .present
            } else if destinationNote == "absent" {
                item.action = .create
            } else if repair, recordedIntact {
                item.action = .replace
            } else if recordedIntact {
                item.action = .conflict(
                    "the link points to an older target. Run `agent-balancer link --repair \(label)`."
                )
            } else {
                item.action = .conflict(
                    "the destination exists and is not the intended link. Move or remove \(context.display(folder.appendingPathComponent(shared.name))) in the account folder, then run `\(again)` again."
                )
            }
            items.append(item)
        }
        return LinkPlan(
            label: label, folder: folder, items: items,
            rules: try rulesItem(
                context: context, source: source, writer: writer, folders: folders,
                recorded: state.rules, repair: repair),
            state: state, verdict: verdict)
    }

    /// The extra link to the default folder's `rules` folder. It never refuses: a `rules` of the
    /// account's own, or a source that cannot be used, is left alone, since the account works
    /// without it.
    private static func rulesItem(
        context: ToolContext, source: URL, writer: NoFollowWriter, folders: [String],
        recorded: LinkEntry?, repair: Bool
    ) throws -> LinkPlan.Item? {
        let name = SharedItems.rulesName
        let sourceURL = source.appendingPathComponent(name)
        var item = LinkPlan.Item(
            name: name, isFolder: true, target: nil, sourceIsLink: false, action: .skipMissing,
            destination: "absent")
        var status = stat()
        let exists = lstat(sourceURL.path, &status) == 0
        // Only a missing source is gone; an access list that denies `readattr` hides one.
        let lookError = errno
        item.sourceUnchecked = !exists && lookError != ENOENT && lookError != ENOTDIR
        if exists {
            item.sourceIsLink = (status.st_mode & S_IFMT) == S_IFLNK
            item.target = Self.resolve(sourceURL, isFolder: true).target
            item.sourceUnusable = item.target == nil
        }
        item.listed = recorded != nil
        let intact =
            try item.target.map { try writer.hasLink(folders: folders, name: name, target: $0) }
            ?? false
        let recordedIntact =
            try recorded.map { try writer.hasLink(folders: folders, name: name, target: $0.target) }
            ?? false
        if let info = try writer.info(folders: folders, name: name) {
            item.destination =
                intact || recordedIntact
                ? "a link made by this tool"
                : (info.isRegularFile ? "a file that is not a link" : "a folder of its own")
        }
        if item.target == nil {
            // Nothing to show unless a link is listed. It is dropped only under repair.
            guard recorded != nil else { return nil }
            if repair && !item.sourceUnchecked && !item.sourceUnusable { item.action = .drop }
        } else if intact {
            item.action = .present
        } else if item.destination == "absent" {
            item.action = .create
        } else if recordedIntact {
            item.action = .replace
        }
        return item
    }

    /// Refuses an account whose folder is missing or that the folder checks refuse, with its fix.
    public static func requireFolder(context: ToolContext, label: String) throws {
        switch FolderPaths.state(context: context, label: label) {
        case .ready: break
        case .missing: throw ToolError(FolderPaths.missingText(label))
        case .refused:
            throw ToolError(FolderPaths.refusalText(context: context, label: label))
        }
    }

    /// The final target of a source that may itself be a link. It must be a regular file or a
    /// folder, as the item says, owned by the user.
    static func resolve(_ url: URL, isFolder: Bool) -> (target: String?, problem: String) {
        guard let real = realpath(url.path, nil) else {
            return (nil, "the source is a link that goes nowhere.")
        }
        defer { free(real) }
        let path = String(cString: real)
        var st = stat()
        guard stat(path, &st) == 0 else { return (nil, "the source cannot be read.") }
        let kind = st.st_mode & S_IFMT
        guard isFolder ? kind == S_IFDIR : kind == S_IFREG else {
            return (
                nil, isFolder ? "the source is not a folder." : "the source is not a regular file."
            )
        }
        guard st.st_uid == getuid() else { return (nil, "the source is not owned by you.") }
        guard FolderPaths.isLinkTargetText(path) else {
            return (nil, "the source path has a character the tool will not record.")
        }
        return (path, "")
    }

    public struct Applied: Equatable, Sendable {
        public var created = 0
        public var replaced = 0
        public var dropped = 0
        public var present = 0
        public var skipped = 0
    }

    /// Makes the planned changes and writes the folder's manifest entries. A plan with a conflict
    /// is refused before anything changes, and so is a plan whose record of this account changed
    /// since it was built (the typed approval was for that plan), or whose settings verdict
    /// fails now or differs from the one the plan was built with. The links lock is held from
    /// those checks to the save. If a link fails part way, the ones made so far are recorded and
    /// the folder is not marked linked. With `replanning`, the plan is worked out again under the
    /// lock and that one is applied, and `replanning` throws when it is not the plan that was
    /// approved. Then no record state is compared, since the new plan holds it.
    public static func apply(
        context: ToolContext, plan shown: LinkPlan, replanning: (() throws -> LinkPlan)? = nil
    ) throws -> Applied {
        guard shown.conflicts.isEmpty else {
            throw ToolError("Refused: " + shown.conflicts.joined(separator: " "))
        }
        let writer = NoFollowWriter(root: context.dataRoot)
        let hooks = HookRecord(context: context)
        let folders = FolderPaths.folders(label: shown.label)
        return try hooks.changeLinks(
            label: shown.label, expecting: replanning == nil ? shown.state : nil
        ) { save in
            let plan = try replanning?() ?? shown
            let before = plan.state.entries
            let verdict = hooks.seenVerdict()
            guard verdict.issue == nil, verdict == plan.verdict else {
                throw ToolError(
                    Messages.settingsMovedAfterApproval + " "
                        + (verdict.issue ?? "Run the command again."))
            }
            var result = Applied()
            var entries: [LinkEntry] = []

            func entryPath(_ name: String) -> String {
                plan.folder.appendingPathComponent(name).path
            }
            var reached = 0
            do {
                for item in plan.items {
                    reached += 1
                    let old = before.first {
                        URL(fileURLWithPath: $0.path).lastPathComponent == item.name
                    }
                    switch item.action {
                    case .present:
                        result.present += 1
                        if let target = item.target {
                            entries.append(LinkEntry(path: entryPath(item.name), target: target))
                        }
                    case .create:
                        guard let target = item.target else { continue }
                        try writer.makeLink(folders: folders, name: item.name, target: target)
                        entries.append(LinkEntry(path: entryPath(item.name), target: target))
                        result.created += 1
                    case .replace:
                        guard let target = item.target, let old else { continue }
                        _ = hooks.removeLink(old)
                        try writer.makeLink(folders: folders, name: item.name, target: target)
                        entries.append(LinkEntry(path: entryPath(item.name), target: target))
                        result.replaced += 1
                    case .drop:
                        if let old { _ = hooks.removeLink(old) }
                        result.dropped += 1
                    case .skipMissing:
                        result.skipped += 1
                        if let old { entries.append(old) }
                    case .conflict:
                        break
                    }
                }
            } catch {
                // Keep the prior entry of the failed item (if its link still stands) and of every
                // item not yet reached, so their links stay listed for unlink and verify.
                for (index, item) in plan.items.enumerated() where index >= reached - 1 {
                    let old = before.first {
                        URL(fileURLWithPath: $0.path).lastPathComponent == item.name
                    }
                    guard let old else { continue }
                    let stands =
                        (try? writer.hasLink(folders: folders, name: item.name, target: old.target))
                        ?? false
                    if stands { entries.append(old) }
                }
                try? save(entries, false)
                throw error
            }
            try save(entries, true)
            applyRules(plan, hooks: hooks, writer: writer, folders: folders, into: &result)
            return result
        }
    }

    /// Makes, replaces or drops the rules link of a plan. The list is written before a link is
    /// made, so a stop between leaves no link that no list names, and nothing here fails the
    /// command: a link that cannot be made or listed leaves the account as it is.
    private static func applyRules(
        _ plan: LinkPlan, hooks: HookRecord, writer: NoFollowWriter, folders: [String],
        into result: inout Applied
    ) {
        guard let item = plan.rules else { return }
        let old = plan.state.rules
        let path = plan.folder.appendingPathComponent(item.name).path
        func list(_ entry: LinkEntry?) -> Bool {
            (try? hooks.saveRulesLinkHeld(label: plan.label, entry: entry)) != nil
        }
        func make(_ target: String) -> Bool {
            let entry = LinkEntry(path: path, target: target)
            guard list(entry) else { return false }
            guard (try? writer.makeLink(folders: folders, name: item.name, target: target)) != nil
            else {
                _ = list(nil)
                return false
            }
            return true
        }
        switch item.action {
        case .present:
            result.present += 1
            if let target = item.target, old != LinkEntry(path: path, target: target) {
                _ = list(LinkEntry(path: path, target: target))
            }
        case .create:
            guard let target = item.target, make(target) else { return }
            result.created += 1
        case .replace:
            guard let target = item.target, let old else { return }
            _ = hooks.removeLink(old)
            guard make(target) else {
                _ = list(nil)
                return
            }
            result.replaced += 1
        case .drop:
            guard list(nil) else { return }
            if let old { _ = hooks.removeLink(old) }
            result.dropped += 1
        case .skipMissing:
            if item.keptOwnRules { result.skipped += 1 }
        case .conflict:
            break
        }
    }

    /// Removes each listed link of one folder account that is still a symlink with the recorded
    /// target, then forgets the account's entries, so it counts as not linked. A path that is a
    /// regular file, a folder or a link elsewhere stays. The sessions link goes the way
    /// `SessionsLink.turnOff` takes it out, and before the others, since a live session stops it.
    /// `expecting` and `sharing` are the record the person was shown; if either changed since,
    /// nothing is removed.
    public static func removeLinks(
        context: ToolContext, label: String, expecting: HookRecord.LinkState,
        sharing: LinkEntry? = nil, sessions: (() -> SessionsSnapshot)? = nil
    ) throws -> (removed: Int, kept: Int) {
        guard ConfigValidator.isValidLabel(label) else { throw ToolError("Label is not valid.") }
        let hooks = HookRecord(context: context)
        let link = SessionsLink(context: context)
        return try hooks.changeLinks(label: label, expecting: expecting) { save in
            guard link.entry(for: label) == sharing else {
                throw ToolError(HookRecord.changedMeanwhileText(label))
            }
            var removed = 0
            var kept = 0
            if let sharing {
                try link.requireIdle(label, sessions?())
                let inPlace = hooks.isIntact(sharing)
                _ = try link.takeOutHeld(label)
                if inPlace { removed += 1 } else { kept += 1 }
            }
            for entry in expecting.entries + (expecting.rules.map { [$0] } ?? []) {
                if hooks.removeLink(entry) { removed += 1 } else { kept += 1 }
            }
            do {
                try hooks.saveRulesLinkHeld(label: label, entry: nil)
                try save([], false)
            } catch {
                guard removed > 0 else { throw error }
                // The order stays: a live session stops the sessions link first, so the links are gone here.
                throw ToolError.adding(Messages.linksGoneRunAgain(label), to: error)
            }
            return (removed, kept)
        }
    }
}
