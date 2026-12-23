import Foundation

extension TokenAccounts {
    /// How many of the temporary files the writer left in `tokens/` and the launch folders hold at
    /// least one byte, so may hold a token, and can be deleted, for `doctor`'s warning that
    /// `refresh` deletes them. An empty one, such as one the check before a `login` sign-in could
    /// not delete, holds none; one `lstat` cannot size counts. One a delete would fail on is named
    /// by `stuckTemporaries` instead. Nothing is opened.
    public static func writerLeftoversWithData(context: ToolContext) -> Int {
        let writer = NoFollowWriter(root: context.dataRoot)
        let labels = ((try? writer.listNames(folders: [LaunchFiles.folder])) ?? []).filter(
            ConfigValidator.isValidLabel)
        let folders = [TokenPaths.folders] + labels.map { LaunchFiles.folders(label: $0) }
        return folders.reduce(0) { sum, folder in sum + deletableWithData(writer, folder).count }
    }

    /// The writer's temporary files directly in `folder` that `writerLeftoversWithData` counts,
    /// by name: those with a byte in them, or that `lstat` cannot size, that a delete would not
    /// fail on.
    private static func deletableWithData(_ writer: NoFollowWriter, _ folder: [String]) -> [String]
    {
        let names = (try? writer.leftoverTemporaries(folders: folder)) ?? []
        let stuck = Set(writer.undeletableTemporaries(folders: folder))
        return names.filter { name in
            !stuck.contains(name)
                && ((try? writer.info(folders: folder, name: name))?.size ?? 1) > 0
        }
    }

    /// What `refresh` says when its upkeep did not run, read as `doctor` reads them and with
    /// nothing deleted: the texts of `stuckTemporaries`, then one text for `tokens/` and for each
    /// label's launch folder that holds another of the writer's temporary files that may hold a
    /// token, which names each by its path. Names and `lstat` only.
    static func temporariesKept(context: ToolContext) -> [String] {
        let writer = NoFollowWriter(root: context.dataRoot)
        var texts = stuckTemporaries(context: context)
        // A name `lstat` cannot check may hold a token and no delete is promised for it, so it
        // is named as stuck, as `doctor` names it.
        func unchecked(_ folder: [String], _ place: String) {
            let names = writer.uncheckedNames(folders: folder, of: NoFollowWriter.isTemporaryName)
            if !names.isEmpty {
                texts.append(Messages.temporariesStuck(place: place, names: names))
            }
        }
        let tokens = deletableWithData(writer, TokenPaths.folders)
        if !tokens.isEmpty {
            texts.append(Messages.temporariesKept(place: TokenStore.typedFolder, names: tokens))
        }
        unchecked(TokenPaths.folders, TokenStore.typedFolder)
        for label in LaunchFiles.labels(context: context) {
            let folder = LaunchFiles.folders(label: label)
            let place = LaunchFiles.typedFolder(label: label)
            let names = deletableWithData(writer, folder)
            if !names.isEmpty { texts.append(Messages.temporariesKept(place: place, names: names)) }
            unchecked(folder, place)
        }
        return texts
    }

    /// What `doctor` says about the writer's temporary files in `tokens/` and the launch folders
    /// that may hold a token and that the upkeep `refresh` runs cannot delete, such as in a folder
    /// with an append-only flag: one text for each folder that holds one, which names each by its
    /// path and the commands that let the upkeep delete it. Names and `lstat` only.
    public static func stuckTemporaries(context: ToolContext) -> [String] {
        let writer = NoFollowWriter(root: context.dataRoot)
        let tokens = writer.undeletableTemporaries(folders: TokenPaths.folders)
        var texts =
            tokens.isEmpty
            ? [] : [Messages.temporariesStuck(place: TokenStore.typedFolder, names: tokens)]
        for label in LaunchFiles.labels(context: context) {
            let names = writer.undeletableTemporaries(folders: LaunchFiles.folders(label: label))
            if names.isEmpty { continue }
            texts.append(
                Messages.temporariesStuck(
                    place: LaunchFiles.typedFolder(label: label), names: names))
        }
        return texts
    }

    /// What `refresh` says once its upkeep ran, under the pick lock: one text for `tokens/` and
    /// for each label's launch folder that still holds a writer's temporary file that may hold a
    /// token, a name of that shape `lstat` cannot check included, which names each by its path
    /// with the commands that let the upkeep delete it. An empty one holds no token. Names and
    /// `lstat` only.
    static func temporariesLeft(context: ToolContext) -> [String] {
        let writer = NoFollowWriter(root: context.dataRoot)
        func holding(_ folders: [String], _ names: [String]) -> [String] {
            names.filter { ((try? writer.info(folders: folders, name: $0))?.size ?? 1) > 0 }
        }
        let tokens = holding(TokenPaths.folders, TokenStore.temporariesLeft(context: context))
        var texts = tokens.isEmpty ? [] : [TokenStore.temporariesNotDeletedText(names: tokens)]
        for label in LaunchFiles.labels(context: context) {
            let names = holding(
                LaunchFiles.folders(label: label),
                LaunchFiles.temporariesLeft(context: context, label: label))
            if names.isEmpty { continue }
            texts.append(LaunchFiles.temporariesNotDeletedText(label: label, names: names))
        }
        return texts
    }

    /// The temporary files `uninstall` counts as may hold a token, each by its path as a person
    /// types it: the writer's temporary files in `tokens/` and in each label's launch folder that
    /// is not a link, with each name of their shape there that `lstat` cannot check, such as in a
    /// folder the user cannot search.
    static func temporariesForUninstall(context: ToolContext) -> [String] {
        let tokens = TokenStore.temporariesLeft(context: context).map {
            NoFollowWriter.place(TokenPaths.folders + [$0])
        }
        return tokens
            + LaunchFiles.labels(context: context).flatMap { label in
                LaunchFiles.temporariesLeft(context: context, label: label).map {
                    NoFollowWriter.place(LaunchFiles.folders(label: label) + [$0])
                }
            }
    }

    /// Whether anything `removeFiles` deletes is still there for `label`: the token file or a
    /// launch file that may hold a token, one it cannot check included, a writer's leftover
    /// temporary file, a lease or a stored reading. A rerun of `remove` for a label that has no
    /// registry entry goes ahead only then, and stops on a file or folder it cannot check.
    public static func hasLeftovers(context: ToolContext, label: String) throws -> Bool {
        do {
            try TokenStore.requireCheckedForRemove(
                context: context, label: label, kept: .nothingDeleted)
        } catch {
            return true
        }
        // A link or another entry there is not the tool's to delete, so it is no leftover.
        let facts = try TokenPaths.facts(context: context, label: label)
        if facts.exists && facts.isRegularFile && facts.ownedByUser { return true }
        if try LaunchFiles.hasLeftovers(context: context, label: label) { return true }
        let leases = try LeaseStore(context: context).current(now: Date(), leaseMinutes: 525_600)
        if leases.contains(where: { $0.label == label }) { return true }
        return (try? ReadingStore(context: context).load(label: label)) != nil
    }

    /// Whether a stored reading or a lease of its own is still there for `label`.
    public static func holdsReadingOrLease(context: ToolContext, label: String) -> Bool {
        if (try? ReadingStore(context: context).load(label: label)) != nil { return true }
        let leases = (try? LeaseStore(context: context).current(now: Date(), leaseMinutes: 525_600))
        return (leases ?? []).contains { $0.label == label }
    }

    /// The labels that have a token file but no account in `config`, such as after a `remove`
    /// that stopped before its end. Reads names only, never a file.
    public static func labelsWithoutAccount(context: ToolContext, config: Config) -> [String] {
        let writer = NoFollowWriter(root: context.dataRoot)
        guard let names = try? writer.listNames(folders: TokenPaths.folders) else { return [] }
        return names.compactMap { name -> String? in
            guard name.hasSuffix(".json") else { return nil }
            let label = String(name.dropLast(5))
            guard ConfigValidator.isValidLabel(label), config.account(label) == nil else {
                return nil
            }
            return label
        }
    }

    /// What `doctor` says about the token folder when the folder checks refuse it for its mode or
    /// its access list or it cannot be opened, searched or checked, and about each token file and
    /// writer's temporary file in it whose access list lets another user or group in, cannot be
    /// read, or keeps `lstat` out, each with the commands that clear it. The files are checked in
    /// the same run inside a token folder refused for its mode or its list, and once it opens
    /// inside one that cannot be opened or checked. Names and access lists only; no file is
    /// opened.
    public static func accessListProblems(context: ToolContext) -> [String] {
        let writer = NoFollowWriter.forDoctor(root: context.dataRoot)
        let place = NoFollowWriter.dataFolderPlace + "/" + TokenPaths.folderName
        let verdict = writer.doctorVerdict(parent: [], name: TokenPaths.folderName)
        let folderLine = verdict.line.map { [$0] } ?? []
        guard verdict.readable else { return folderLine }
        let names = (try? writer.listNames(folders: TokenPaths.folders)) ?? []
        return folderLine
            + names.compactMap { name in
                let path = place + "/" + name
                if NoFollowWriter.isTemporaryName(name) {
                    return writer.fileListProblem(folders: TokenPaths.folders, name: name).map {
                        Messages.doctorFileProblem(path, $0)
                    }
                }
                guard TokenStore.isTokenFileName(name) else { return nil }
                let label = String(name.dropLast(5))
                switch writer.fileListProblem(folders: TokenPaths.folders, name: name) {
                case .unchecked: return Messages.doctorTokenFileUnchecked(path, label: label)
                case .shared: return Messages.doctorTokenFileShared(path, label: label)
                case nil: return nil
                }
            }
    }

    /// What `uninstall` lists before it asks: counts only, no name and no path.
    public struct Inventory: Equatable, Sendable {
        public var tokenFiles: Int
        public var launchFiles: Int
        /// Launch files a session record still names. With records that could not all be read,
        /// at least this many.
        public var launchFilesNamed: Int
        /// False when the session records could not be read cleanly, so every launch file is kept
        /// as a tombstone.
        public var recordsReadable: Bool
        /// False when the lease file is there but cannot be read or decoded, so every launch file
        /// is kept as a tombstone.
        public var leasesReadable: Bool
        /// Age in seconds of the oldest launch file, or nil with none.
        public var oldestLaunchAge: TimeInterval?
        public var openLeases: Int
    }

    public static func inventory(
        context: ToolContext, leaseMinutes: Int = PickerSettings().leaseMinutes,
        snapshot: SessionsSnapshot? = nil, now: Date = Date()
    ) -> Inventory {
        let records = snapshot ?? SessionsReader.read(context: context)
        let launch = LaunchFiles.inventory(context: context, snapshot: records, now: now)
        let leases = LeaseStore(context: context).currentIfReadable(
            now: now, leaseMinutes: leaseMinutes)
        // A launch file's name that cannot be checked may hold a token, so it is listed too.
        let launchFiles = launch.files + LaunchFiles.uncheckedFileCount(context: context)
        return Inventory(
            tokenFiles: TokenStore.fileCount(context: context), launchFiles: launchFiles,
            launchFilesNamed: launch.named, recordsReadable: records.clean,
            leasesReadable: leases != nil, oldestLaunchAge: launch.oldestAge,
            openLeases: openLeaseCount(context: context, leaseMinutes: leaseMinutes, now: now))
    }

    /// How many leases are open: a pick younger than `leaseMinutes`.
    public static func openLeaseCount(
        context: ToolContext, leaseMinutes: Int, now: Date = Date()
    ) -> Int {
        // A rename lists a pick under both labels until it drops the old entry: count it once.
        Set(
            ((try? LeaseStore(context: context).current(now: now, leaseMinutes: leaseMinutes))
                ?? []).map(\.id)
        ).count
    }

    /// Throws before `uninstall` lists or removes anything when the token folder or the launch
    /// folder is there but is not a real folder of the user's that passes the folder checks (a
    /// link, which is never followed, a file or another user's folder), or a label's folder in
    /// the launch folder is a real folder of the user's that fails them, since a token file or a
    /// launch file in it could be neither counted nor deleted.
    static func requireCheckableForUninstall(context: ToolContext) throws {
        let writer = NoFollowWriter(root: context.dataRoot)
        let entry = writer.placeEntry(parent: [], name: TokenPaths.folderName)
        if let refusal = Messages.uninstallRefusal(
            "The token folder", "~/.agent-balancer/tokens", entry)
        {
            throw ToolError(refusal)
        }
        try LaunchFiles.requireCheckableForUninstall(context: context)
    }

    /// How many entries in the token folder and the launch folder have the name of a token file
    /// or a label's launch folder only once their letter case is folded. Names only; nothing is
    /// opened.
    static func otherCaseEntryCount(context: ToolContext) -> Int {
        TokenStore.otherCaseEntryCount(context: context)
            + LaunchFiles.otherCaseEntryCount(context: context)
    }

    /// What `uninstall`'s launch file step did.
    public struct LaunchCleared: Equatable, Sendable {
        public let deleted: Int
        /// Launch files kept as tombstones: a session record names them, their lease is open, they
        /// are younger than `leaseMinutes`, or the records or the lease file could not be read
        /// cleanly. They hold no token.
        public let kept: Int
        /// Entries the tool did not make, left alone.
        public let left: Int
        /// Entries named like a label's launch folder only in other letter case, never opened.
        /// Each may hold a launch file with a token.
        public let otherCase: Int
        /// Entries where a label's launch folder belongs that are a link, a file or another
        /// user's folder, or that `lstat` cannot check, never followed. A launch file with a token
        /// may be behind each.
        public let notFollowed: Int
        /// How many of `notFollowed` `lstat` cannot check, such as a folder whose access list
        /// denies its owner.
        public let unchecked: Int
    }

    /// `uninstall`'s first step, under the pick lock the caller holds (`takeLock`): every launch
    /// file of every label is deleted, or overwritten with a token-free tombstone and kept when a
    /// session record names it, an open lease holds it, it is younger than `leaseMinutes`, or the
    /// records cannot be read cleanly; every one is kept when the lease file is there and cannot
    /// be read or decoded. Then a read-back that no launch file holds a token: when one does, it
    /// throws `LaunchFiles.notClearedText`, which names the fix, and no token file or anything
    /// after it goes.
    static func clearLaunchFilesForUninstall(
        context: ToolContext, leaseMinutes: Int, snapshot: SessionsSnapshot, now: Date
    ) throws -> LaunchCleared {
        let span = Double(max(1, leaseMinutes)) * 60
        let open = LeaseStore(context: context).currentIfReadable(
            now: now, leaseMinutes: leaseMinutes)
        let launch = try LaunchFiles.clearForUninstall(
            context: context, snapshot: snapshot, leased: Set((open ?? []).map(\.id)),
            keepModifiedAfter: now.addingTimeInterval(-span), keepAll: open == nil)
        guard try LaunchFiles.tokenHolderCount(context: context) == 0 else {
            throw ToolError(LaunchFiles.notClearedText)
        }
        return LaunchCleared(
            deleted: launch.deleted, kept: launch.tombstoned, left: launch.skipped,
            otherCase: launch.otherCase, notFollowed: launch.notFollowed,
            unchecked: launch.unchecked)
    }

    /// What `uninstall`'s token file step did.
    struct TokenFilesCleared: Equatable {
        var deleted = 0
        /// Token files that could not be deleted, a token file's name that `lstat` cannot check
        /// included. Each may still hold its token.
        var undeleted = 0
        /// Entries the tool did not make, left alone.
        var left = 0
        /// Entries named like a token file only in other letter case, never opened. Each may
        /// hold a token.
        var otherCase = 0
    }

    /// `uninstall`'s token file step (`TokenStore.deleteFilesForUninstall`), under the pick lock
    /// the caller holds.
    static func deleteTokenFilesForUninstall(context: ToolContext) throws -> TokenFilesCleared {
        try TokenStore.deleteFilesForUninstall(context: context)
    }

    /// What `uninstall`'s writer leftovers step left in the token and launch folders.
    struct LeftoversLeft: Equatable {
        /// The writer's temporary files still there, by path. Each may hold a token.
        var temporaries: [String] = []
        /// Other names of that shape, such as a link, which the tool did not make.
        var others = 0
    }

    /// `uninstall`'s writer leftovers step, under the pick lock the caller holds: the writer's
    /// leftover temporary files in the token folder and in each launch folder go, then the
    /// folders left empty. It never throws.
    static func deleteWriterLeftoversForUninstall(context: ToolContext) -> LeftoversLeft {
        let shaped =
            TokenStore.tidyForUninstall(context: context)
            + LaunchFiles.tidyForUninstall(context: context)
        let temporaries = temporariesForUninstall(context: context)
        return LeftoversLeft(
            temporaries: temporaries, others: max(0, shaped - temporaries.count))
    }

    /// What `uninstall` says when token files could not be checked or deleted. An access list or
    /// a lock on a file or on its folder can stop either, and a writable folder does not change
    /// that. The token folder passed the folder checks, so `chmod -h -N` opens it; a file may be a
    /// link, so `-h` keeps `chmod` on the entry itself, and no command is named for a file whose
    /// access list denies its owner `read`, which `chmod -h -N` cannot open, since plain
    /// `chmod -N` acts on what a link points to.
    public static func undeletedTokenFilesText(_ count: Int) -> String {
        "\(count) token files could not be checked or deleted and may still hold a token. On `~/.agent-balancer/tokens`, run `chmod -h -N` and `chmod -h 700`, and run `chmod -h -N` on each token file in it. Run `chflags -h nouchg` first on any of them that is locked. Then run `agent-balancer uninstall` again. \(Messages.ownListBlocksEach)"
    }

    /// What `uninstall` says when the writer's temporary files in the token or launch folders
    /// could not be checked or deleted, for the same reasons as a token file. It names each by
    /// its path in a folder that is not a link, so no command acts outside the data folder, as a
    /// glob through a linked folder would.
    public static func undeletedTemporariesText(_ paths: [String]) -> String {
        let named = Messages.listed(paths.map { "`" + $0 + "`" })
        return
            "\(paths.count) temporary files could not be checked or deleted and may hold a token: \(named). On each folder that holds one, run `chmod -h -N` and `chmod -h 700`, and run `chmod -h -N` on each of these files. Run `chflags -h nouchg` first on any of them that is locked. Then run `agent-balancer uninstall` again. \(Messages.ownListBlocksEach)"
    }

    /// What `uninstall` says about entries named like a token file or a label's launch folder
    /// only in other letter case.
    public static func otherCaseEntriesText(_ count: Int) -> String {
        "\(count) entries in `~/.agent-balancer/tokens/` or the launch folder have the name of a token file or a launch folder in other letter case, such as `Pool-a.json`, so each may hold a token, and `uninstall` did not open them. Rename each to the tool's spelling, such as `pool-a.json`, or move it out of `~/.agent-balancer`, then run `agent-balancer uninstall` again."
    }
}
