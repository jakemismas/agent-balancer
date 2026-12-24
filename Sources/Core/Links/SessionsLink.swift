import Foundation

/// The link that lets a folder account share the default folder's `sessions` folder, where Claude
/// Code keeps one record for each running session, so chats on both list each other and exchange
/// messages. It is not one of `SharedItems`: an account without it, or with a broken one, is still
/// linked and stays in every pick.
///
/// `links.json` lists the link before anything in the account's folder changes, and forgets it
/// after everything there is back. So a stop part way always leaves a listed link that is not in
/// place: it reads as broken, `turnOn` finishes it and `turnOff` puts the account's folder back.
public struct SessionsLink: Sendable {
    /// The name of the folder and of the link, in the default folder and in the account's.
    public static let folderName = "sessions"

    /// What the account's own `sessions` folder is called while the link has its place.
    static let asideName = "sessions-before-sharing"

    public enum State: Equatable, Sendable {
        /// No link is listed. The account shares all the same when `hasOtherLink` is true.
        case off
        /// The listed link is in place and points to the default folder's sessions.
        case shared
        /// A link is listed, and it is gone or changed, or its target is.
        case broken
    }

    /// What turning sharing on or off did.
    public enum Change: Equatable, Sendable {
        /// Nothing: it was already as asked.
        case unchanged
        /// The account's `sessions` is a link that is not listed. It stays, so the account still
        /// shares the sessions it leads to.
        case unlisted
        /// The link is made. `kept` is the new name of the account's own folder, if it had one.
        case on(kept: String?)
        /// The link is out, and the account's own folder is back if one was set aside.
        case off
        /// The list forgot a link that was gone. A folder or a file in its place stays.
        case offLeavingEntry
        /// The list forgot the link, which stays in a folder that the folder checks refuse.
        case forgotten
    }

    private let context: ToolContext
    private let hooks: HookRecord
    private let writer: NoFollowWriter

    public init(context: ToolContext) {
        self.context = context
        hooks = HookRecord(context: context)
        writer = NoFollowWriter(root: context.dataRoot)
    }

    /// The link `links.json` lists for the account's `sessions` folder, or nil.
    public func entry(for label: String) -> LinkEntry? {
        hooks.listedSessionsLinks().first { owner(of: $0) == label }
    }

    /// The account a listed sessions link belongs to, or nil when it is not a `sessions` entry
    /// directly in an account's folder.
    private func owner(of entry: LinkEntry) -> String? {
        guard let spot = hooks.location(of: entry), spot.name == Self.folderName else { return nil }
        return spot.folders[1]
    }

    public func state(_ label: String) -> State {
        guard let entry = entry(for: label) else { return .off }
        // The verdict passes a default folder item that is gone, so the target is checked too.
        let target = Linker.resolve(URL(fileURLWithPath: entry.target), isFolder: true).target
        let inPlace =
            hooks.isIntact(entry) && target == entry.target
            && hooks.defaultItemVerdict(entry, isFolder: true) == nil
        return inPlace ? .shared : .broken
    }

    public func isShared(_ label: String) -> Bool { state(label) == .shared }

    /// Whether an account other than `label` shares its sessions.
    public func anotherShares(than label: String) -> Bool {
        hooks.listedSessionsLinks().compactMap(owner).contains { $0 != label && isShared($0) }
    }

    // MARK: Turning it on

    /// What `turnOn` works from, once every check passed.
    private struct Ready {
        /// The real path of the default folder's `sessions`.
        var target: String
        var found: Found
    }

    /// What is at the account's `sessions` before the link is made.
    private enum Found {
        case nothing
        case ownFolder
        /// The listed link, which leads somewhere else than the default folder's `sessions` now.
        case oldLink(LinkEntry)
    }

    /// Shares the account's sessions, or makes a broken link again. The checks run first without a
    /// lock, so a refusal comes before a person is asked, and again under the locks right before
    /// the change. `sessions` reads the live sessions, and `confirm` asks the person.
    public func turnOn(
        _ label: String, sessions: (() -> SessionsSnapshot)? = nil,
        confirm: () throws -> Void = {}
    ) throws -> Change {
        let read = sessions ?? { SessionsReader.read(context: context) }
        guard try ready(label, read) != nil else { return .unchanged }
        try confirm()
        // `remove` and `uninstall` hold this lock, so neither drops the account meanwhile.
        let pick = try TokenAccounts.takeLock(context)
        defer { pick.release() }
        return try hooks.locked {
            guard let ready = try ready(label, read) else { return .unchanged }
            return try makeLink(label, ready, read)
        }
    }

    /// The checks of `turnOn`, or nil when the account already shares.
    private func ready(_ label: String, _ sessions: () -> SessionsSnapshot) throws -> Ready? {
        let config = try ConfigStore(context: context).loadRequired()
        guard let account = config.account(label) else {
            throw ToolError(Messages.noAccountLabelled(label))
        }
        guard account.kind == Kind.folder, account.resolvedEngine == Engine.claude else {
            throw ToolError(Messages.claudeFolderOnly(account))
        }
        if try isListed(label), isShared(label) { return nil }
        let target = try sharedFolder(config, for: label)
        let folders = FolderPaths.folders(label: label)
        let found: Found
        switch try writer.folderEntry(parent: folders, name: Self.folderName) {
        case .missing:
            found = .nothing
        case .folder:
            found = .ownFolder
        case .other:
            guard let entry = entry(for: label), hooks.isIntact(entry) else {
                throw ToolError(
                    hasOtherLink(label)
                        ? Messages.sessionsLinkInTheWay(label, replaced: entry(for: label) != nil)
                        : Messages.sessionsInTheWay(label))
            }
            found = .oldLink(entry)
        }
        try requireIdle(label, sessions(), moving: found)
        return Ready(target: target, found: found)
    }

    /// The real path of the default folder's `sessions`, which the tool never makes.
    private func sharedFolder(_ config: Config, for label: String) throws -> String {
        let source = try HookRecord.sharedSource(config: config, context: context)
            .appendingPathComponent(Self.folderName)
        var st = stat()
        if lstat(source.path, &st) != 0 && errno == ENOENT {
            throw ToolError(Messages.noSessionsToShare)
        }
        let (target, problem) = Linker.resolve(source, isFolder: true)
        guard let target else { throw ToolError(Messages.sessionsNotShareable(problem)) }
        // Set aside, that folder would take the link's own target with it.
        let folder = try FolderPaths.configDir(context: context, label: label)
        if let own = Linker.resolve(folder, isFolder: true).target, target.hasPrefix(own + "/") {
            throw ToolError(Messages.sessionsLeadIntoAccount(label))
        }
        return target
    }

    /// Makes the link. The caller holds the links lock.
    private func makeLink(
        _ label: String, _ ready: Ready, _ sessions: () -> SessionsSnapshot
    ) throws -> Change {
        let folders = FolderPaths.folders(label: label)
        let path = try FolderPaths.configDir(context: context, label: label)
            .appendingPathComponent(Self.folderName).path
        let wasListed = entry(for: label) != nil
        // Out before the new target is listed, or a stop between leaves a link no list knows.
        if case .oldLink(let entry) = ready.found, !hooks.removeLink(entry) {
            throw ToolError(Messages.sessionsLinkStays(label))
        }
        do {
            try hooks.saveSessionsLinkHeld(
                label: label, entry: LinkEntry(path: path, target: ready.target))
        } catch let error where wasListed {
            throw ToolError.adding(Messages.sharingUnfinished(label, kept: nil), to: error)
        }
        var kept: String?
        do {
            if case .ownFolder = ready.found {
                // The save took time, and the record of a chat that started since would move too.
                try requireIdle(label, sessions(), moving: ready.found)
                kept = try setAside(label)
            }
            try writer.makeLink(folders: folders, name: Self.folderName, target: ready.target)
        } catch {
            if let name = kept,
                (try? writer.moveFolder(folders: folders, name: name, to: Self.folderName)) == true
            {
                kept = nil
            }
            // An entry from before this run stays, since it says what is still broken.
            if kept == nil, !wasListed,
                (try? hooks.saveSessionsLinkHeld(label: label, entry: nil)) != nil
            {
                // The refusal over a live session ends with these words already.
                throw ToolError.text(of: error).hasSuffix(Messages.nothingChanged)
                    ? error : ToolError.adding(Messages.nothingChanged, to: error)
            }
            throw ToolError.adding(Messages.sharingUnfinished(label, kept: kept), to: error)
        }
        return .on(kept: kept)
    }

    // MARK: Turning it off

    /// Stops sharing the account's sessions, with the same checks before the lock and under it.
    /// `leavingRefused` is for `remove`, the way out of a folder the folder checks refuse: such a
    /// folder is left as it is and its link only forgotten. It forgets a link too that another one
    /// took the place of.
    public func turnOff(
        _ label: String, leavingRefused: Bool = false, sessions: (() -> SessionsSnapshot)? = nil
    ) throws -> Change {
        /// The answer when there is no link of the tool's to take out, or nil.
        func nothingToEnd() throws -> Change? {
            let listed = try isListed(label)
            if hasOtherLink(label), !(listed && leavingRefused) { return .unlisted }
            return listed ? nil : .unchanged
        }
        if let answer = try nothingToEnd() { return answer }
        let read = sessions ?? { SessionsReader.read(context: context) }
        if leavingRefused, FolderPaths.state(context: context, label: label) == .refused {
            return try hooks.locked {
                try hooks.saveSessionsLinkHeld(label: label, entry: nil)
                return .forgotten
            }
        }
        try requireIdle(label, read())
        return try hooks.locked {
            if let answer = try nothingToEnd() { return answer }
            try requireIdle(label, read())
            return try takeOutHeld(label)
        }
    }

    /// Whether `links.json` lists a link for the account. While that file cannot be read it throws:
    /// the readers take such a file for an empty one, and the link may still be in place.
    private func isListed(_ label: String) throws -> Bool {
        try hooks.requireReadable()
        return entry(for: label) != nil
    }

    /// Whether the account's `sessions` is a link that `links.json` does not list. A person can
    /// make one, and an earlier version of the tool saves the file without this list.
    func hasOtherLink(_ label: String) -> Bool {
        guard let folder = try? FolderPaths.configDir(context: context, label: label),
            let target = try? FileManager.default.destinationOfSymbolicLink(
                atPath: folder.appendingPathComponent(Self.folderName).path)
        else { return false }
        return target != entry(for: label)?.target
    }

    /// What `verify` and `doctor` say of a link that no list names, or nil. A refused folder says
    /// so itself.
    public func unlistedNote(_ label: String) -> String? {
        guard hasOtherLink(label), FolderPaths.refusalIfAny(context: context, label: label) == nil
        else { return nil }
        return Messages.sessionsLinkNotListed(label, replaced: entry(for: label) != nil)
    }

    /// Takes the listed link out, puts the newest folder set aside back when nothing has its
    /// place, and forgets the entry last. The caller holds the links lock and made the check of
    /// the live sessions.
    func takeOutHeld(_ label: String) throws -> Change {
        guard let entry = entry(for: label) else { return .unchanged }
        let folders = FolderPaths.folders(label: label)
        let inPlace = hooks.isIntact(entry)
        if inPlace, !hooks.removeLink(entry) {
            throw ToolError(Messages.sessionsLinkStays(label))
        }
        var restored = false
        if let newest = try folderToPutBack(label) {
            restored = try writer.moveFolder(folders: folders, name: newest, to: Self.folderName)
            guard restored else { throw ToolError(Messages.sessionsNotPutBack(label, newest)) }
        }
        do {
            try hooks.saveSessionsLinkHeld(label: label, entry: nil)
        } catch let error where inPlace || restored {
            throw ToolError.adding(Messages.sharingOffStillListed(label), to: error)
        }
        if inPlace || restored { return .off }
        return hasOtherLink(label) ? .unlisted : .offLeavingEntry
    }

    /// The folder set aside that goes back to `sessions`: the newest one, while nothing else has
    /// that place. The listed link does not count, since `takeOutHeld` takes it out first.
    private func folderToPutBack(_ label: String) throws -> String? {
        let place = try writer.folderEntry(
            parent: FolderPaths.folders(label: label), name: Self.folderName)
        guard place == .missing || entry(for: label).map(hooks.isIntact) == true else { return nil }
        return try foldersSetAside(label).last
    }

    /// Takes every listed link out for `uninstall`, and counts those that were in place and those
    /// that were not. It never throws: `linksLeft` has each link that could not be taken out, and
    /// `foldersLeft` each folder of those accounts that stays set aside, as a person types its
    /// path.
    func turnAllOff() -> (removed: Int, kept: Int, linksLeft: [String], foldersLeft: [String]) {
        let listed = hooks.listedSessionsLinks()
        guard !listed.isEmpty else { return (0, 0, [], []) }
        let labels = Set(listed.compactMap(owner)).sorted()
        // By the link alone: it can be out while the folder set aside could not go back.
        func inPlace() -> Set<String> { Set(listed.filter(hooks.isIntact).compactMap(owner)) }
        let before = inPlace()
        _ = try? hooks.locked {
            for label in labels { _ = try? takeOutHeld(label) }
        }
        let left = inPlace()
        func place(_ label: String, _ name: String) -> String {
            NoFollowWriter.place(FolderPaths.folders(label: label) + [name])
        }
        return (
            before.count - left.count, listed.count - before.count,
            left.sorted().map { place($0, Self.folderName) },
            labels.flatMap { label in
                ((try? foldersSetAside(label)) ?? []).map { place(label, $0) }
            }
        )
    }

    /// How many accounts get their own `sessions` folder back once `turnAllOff` ran.
    func accountsWithAFolderToPutBack() -> Int {
        Set(hooks.listedSessionsLinks().compactMap(owner)).filter {
            (try? folderToPutBack($0)) != nil
        }.count
    }

    // MARK: The live sessions

    /// Refuses while a session runs on the account, or may, and while that cannot be told. Claude
    /// Code keeps a session's record by its path, so a folder that changes under a session loses it.
    public func requireIdle(_ label: String, _ sessions: SessionsSnapshot? = nil) throws {
        let found = sessions ?? SessionsReader.read(context: context)
        // The account's own records and the default folder's, which it shares or is about to.
        guard found.isClean(for: label), found.isClean(for: nil), found.isJudged(for: label),
            found.isJudged(for: nil)
        else {
            throw ToolError(Messages.sessionRecordsUnclean)
        }
        try requireNoneLive(label, found)
    }

    /// `requireIdle` before the link is made. The account's own folder moves with every record in
    /// it, so a session of another account that leads there by a link made by hand stops it too.
    private func requireIdle(_ label: String, _ sessions: SessionsSnapshot, moving found: Found)
        throws
    {
        try requireIdle(label, sessions)
        guard case .ownFolder = found else { return }
        let folder = try FolderPaths.configDir(context: context, label: label)
        try requireIdle(
            label,
            SessionsReader.readFolder(
                folder, owner: label, isAlive: SessionsReader.processIsAlive))
    }

    private func requireNoneLive(_ label: String, _ sessions: SessionsSnapshot) throws {
        let live = (sessions.live + sessions.ended).filter { $0.mayRun(on: label) }
        guard live.isEmpty else { throw ToolError(Messages.sessionsLive(label, live)) }
    }

    /// The line for chats that run on the accounts `labels` while their links go, or nil. A chat
    /// that only may run there, or a record that cannot be read, says "may run". Nothing refuses.
    public static func chatsLoseLinks(
        _ labels: [String], _ sessions: SessionsSnapshot, named: Bool
    ) -> String? {
        let all = sessions.live + sessions.ended
        let running = Set(all.filter { $0.folderLabel.map(labels.contains) ?? false }.map(\.id))
        let unsure = all.contains { session in
            !running.contains(session.id) && labels.contains { session.mayRun(on: $0) }
        }
        let unreadable = labels.contains { !sessions.isClean(for: $0) }
        return Messages.chatsLoseLinks(
            place: named ? labels.first : nil, running: running.count, unsure: unsure,
            unreadable: unreadable)
    }

    /// `requireIdle` for each account with a link in place or a folder to put back, for
    /// `uninstall`, which a session record it cannot read does not stop.
    func requireNoneLive(_ sessions: SessionsSnapshot) throws {
        for entry in hooks.listedSessionsLinks() {
            guard let label = owner(of: entry),
                hooks.isIntact(entry) || (try? folderToPutBack(label)) != nil
            else { continue }
            try requireNoneLive(label, sessions)
        }
    }

    // MARK: The folder set aside

    /// Moves the account's own `sessions` folder to the next free name, and returns that name.
    /// Numbers only rise, so the newest folder set aside always has the highest one.
    private func setAside(_ label: String) throws -> String {
        let folders = FolderPaths.folders(label: label)
        let used = try writer.listNames(folders: folders).compactMap(Self.asideNumber).max() ?? 0
        let name = used == 0 ? Self.asideName : "\(Self.asideName)-\(used + 1)"
        guard try writer.moveFolder(folders: folders, name: Self.folderName, to: name) else {
            throw ToolError(Messages.sessionsNotSetAside(label))
        }
        return name
    }

    /// The folders of the user's that are set aside in the account's folder, the newest last. Only
    /// a name of that shape is checked, since the vendor's sign-in files are in the same folder.
    public func foldersSetAside(_ label: String) throws -> [String] {
        let folders = FolderPaths.folders(label: label)
        return try writer.listNames(folders: folders)
            .compactMap { name in Self.asideNumber(name).map { (number: $0, name: name) } }
            .sorted { $0.number < $1.number }.map(\.name)
            .filter { (try? writer.folderEntry(parent: folders, name: $0)) == .folder }
    }

    /// 1 for the plain name and 2 and up for a numbered one, or nil for any other name.
    static func asideNumber(_ name: String) -> Int? {
        if name == asideName { return 1 }
        guard
            name.range(
                of: "\\A" + asideName + "-([2-9]|[1-9][0-9]{1,5})\\z", options: .regularExpression)
                != nil
        else { return nil }
        return Int(name.dropFirst(asideName.count + 1))
    }
}
