import Foundation

/// What a command may ask of the token store and the launch files of one label: install a token,
/// replace one, remove an account's files. Every call takes the pick lock, so a pick never writes
/// a launch file between the steps (docs/ARCHITECTURE.md section 4A.4). Nothing here returns a
/// token or a path.
public enum TokenAccounts {
    /// What an install did.
    public struct Installed: Equatable, Sendable {
        /// True when a token file was already there, or a name `lstat` could not check, so this
        /// was a replace.
        public let replaced: Bool
        /// The launch files of the label that now carry the new token.
        public let launchFilesRewritten: Int
        /// Each step after the token file was saved that could not be finished, with what it
        /// leaves. Empty when every step finished.
        public var unfinished: [String] = []
    }

    /// What a removal did.
    public struct Removed: Equatable, Sendable {
        public let tokenFile: Bool
        public let launchFiles: Int
        /// Launch files kept as tombstones: a session record names them, their lease is open, or
        /// the records could not be read cleanly. They hold no token and go once nothing needs
        /// them.
        public let launchFilesKept: Int
        /// Launch files of another label's open pick, such as a renamed account's, left as they
        /// are: byte for byte what a pick under the label writes, so with no credential name.
        public let otherPicksLeft: Int
        /// Entries among the label's launch files that the tool did not make, left alone.
        public let launchEntriesSkipped: Int
        /// Names of the writer's temporary shape still in `tokens/` or the label's launch folder
        /// after the remove deleted the writer's leftovers there: entries it could not delete.
        public let temporariesLeft: Int

        public init(
            tokenFile: Bool, launchFiles: Int, launchFilesKept: Int = 0, otherPicksLeft: Int = 0,
            launchEntriesSkipped: Int = 0, temporariesLeft: Int = 0
        ) {
            self.tokenFile = tokenFile
            self.launchFiles = launchFiles
            self.launchFilesKept = launchFilesKept
            self.otherPicksLeft = otherPicksLeft
            self.launchEntriesSkipped = launchEntriesSkipped
            self.temporariesLeft = temporariesLeft
        }
    }

    /// What a stop of `remove` says it kept: before anything is deleted, that nothing was; after
    /// that, only what is still there of the label, its token file and its registry entry.
    enum Kept: Equatable, Sendable {
        case nothingDeleted
        case after(tokenFile: Bool, account: Bool)

        /// The sentence a stop text carries after its first, with a space before it, or nothing
        /// when neither is there.
        var sentence: String {
            switch self {
            case .nothingDeleted: return " Nothing was deleted."
            case .after(tokenFile: true, account: true):
                return " The token file and the account were kept."
            case .after(tokenFile: true, account: false): return " The token file was kept."
            case .after(tokenFile: false, account: true): return " The account was kept."
            case .after(tokenFile: false, account: false): return ""
            }
        }
    }

    static let lockWaitSeconds: TimeInterval = 30

    static func takeLock(_ context: ToolContext) throws -> FileLock {
        let writer = NoFollowWriter(root: context.dataRoot)
        guard
            let lock = try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.pickLockName, wait: lockWaitSeconds)
        else { throw ToolError("Another pick is running. Try again in a moment.") }
        return lock
    }

    /// How long a command waits for a label's probe lock: a refresh holds it through the plain
    /// probe, the Fable probe and the sign-in checks around them, and also through the status
    /// rebuilds that record them, which this wait does not count.
    static func probeLockWait(_ config: Config?) -> TimeInterval {
        let probe = config?.probe.timeoutSeconds ?? ProbeSettings().timeoutSeconds
        let fable = config?.fable.probeTimeoutSeconds ?? FableSettings().probeTimeoutSeconds
        return Double(probe + fable) + 60
    }

    /// The probe lock of each of `labels`, taken in name order, for a command that changes which
    /// sign-in a label stands for, while it holds the pick lock. A refresh holds a label's probe
    /// lock from its registry check to its saved reading, so with these held no probe of the old
    /// sign-in saves a reading after the change, and one that waited checks the registry anew.
    public static func takeProbeLocks(context: ToolContext, labels: [String], config: Config?)
        throws -> [FileLock]
    {
        let writer = NoFollowWriter(root: context.dataRoot)
        var held: [FileLock] = []
        for label in Set(labels).sorted() {
            guard
                let lock = try writer.acquireLock(
                    folders: Layout.locksFolders, name: Layout.lockName(label),
                    wait: probeLockWait(config))
            else {
                for lock in held { lock.release() }
                throw ToolError(
                    "A check of '\(Display.safe(label))' is still running, so nothing was changed. Try again in a moment."
                )
            }
            held.append(lock)
        }
        return held
    }

    /// Writes the token file and rewrites every live launch file of the label that carries a token
    /// with the new one. The label's launch files are listed again until a pass finds none it has
    /// not handled, so a file that appeared during the rewrite is not missed. A tombstone stays a
    /// tombstone. The writer's leftover temporary files in `tokens/` and the label's launch folder
    /// are deleted. Every save, a first one included, also takes the label's probe lock and then
    /// deletes the label's stored reading before it writes the token file, so the next probe
    /// stores a reading of the new token alone, also when the token file went missing while the
    /// reading stayed. A reading the delete leaves stops the save before the token file is
    /// written, and a token file write that fails after the delete runs the status rebuild with
    /// the reading marked as dropped, once the pick lock is let go, before it throws.
    ///
    /// With `requireAccount`, what `login` passes, the registry must still hold `label` as a token
    /// account when the lock is held, right before the write; otherwise nothing is written, so a
    /// `login` that a `remove` overtook never leaves a token file with no account. It then also
    /// records `tokenCreatedAt` in the registry it loaded under the lock, once the token file is
    /// saved. A step after that save that fails is listed in `unfinished` and the rest still run,
    /// so a saved token is never reported as not saved; so are the launch files of the label that
    /// the rewrite could not check, rewrite or delete, and the writer's temporary files in
    /// `tokens/` and the label's launch folder that it could not delete, since each may hold a
    /// token.
    static func install(
        context: ToolContext, label: String, token: String, snapshot: SessionsSnapshot? = nil,
        requireAccount: Bool = false
    ) throws -> Installed {
        try NoFollowWriter.run(context.dataRoot, savePlan(context: context, label: label)) {
            try installSteps(
                context: context, label: label, token: token, snapshot: snapshot,
                requireAccount: requireAccount)
        }
    }

    private static func installSteps(
        context: ToolContext, label: String, token: String, snapshot: SessionsSnapshot?,
        requireAccount: Bool
    ) throws -> Installed {
        guard TokenStore.isPlausible(token) else {
            throw ToolError("The token does not have a usable shape.")
        }
        let lock = try takeLock(context)
        defer { lock.release() }
        try TokenStore.deleteWriterLeftovers(context: context)
        // One the delete could not take may hold a token, so the save names it.
        let tokenTemporaries = TokenStore.temporariesLeft(context: context)
        // A file `lstat` cannot check may hold the old token, which the save replaces.
        let existed = (try TokenPaths.facts(context: context, label: label)).mayExist
        let config = requireAccount || existed ? try ConfigStore(context: context).load() : nil
        if requireAccount {
            guard config?.account(label)?.kind == Kind.token else {
                throw ToolError(Messages.accountGoneTokenNotSaved(label))
            }
        }
        let probeLocks = try takeProbeLocks(context: context, labels: [label], config: config)
        defer { for probeLock in probeLocks { probeLock.release() } }
        // A launch folder refused after the save would leave the old token in the launch files.
        try LaunchFiles.requireOpenable(context: context, label: label)
        // A reading taken under another token would judge this one.
        try ReadingStore(context: context).delete(label: label)
        do {
            try TokenStore.save(context: context, label: label, token: token)
        } catch {
            // The reading is gone with no token saved, so a limit it showed did not clear.
            lock.release()
            rebuildWithReadingDropped(context: context, label: label)
            throw error
        }
        var unfinished: [String] = []
        func reason(_ error: Error) -> String {
            (error as? ToolError)?.message ?? "a file could not be used."
        }
        if requireAccount, var saved = config,
            let index = saved.accounts.firstIndex(where: { $0.label == label })
        {
            saved.accounts[index].tokenCreatedAt = ISO8601DateFormatter().string(from: Date())
            do {
                try ConfigStore(context: context).save(saved)
            } catch {
                unfinished.append(Messages.tokenDateNotSaved(reason(error)))
            }
        }
        let records = snapshot ?? SessionsReader.read(context: context)
        var handled = Set<String>()
        var left = Set<String>()
        var rewritten = 0
        var passes = 0
        // The token just saved, so the rewrite never reads the file back and never meets a
        // refusal of it once the token exists.
        let saved = TokenSecret(value: token)
        do {
            while passes < 5 {
                passes += 1
                let pass = try LaunchFiles.rewriteToken(
                    context: context, label: label, token: saved, skipping: handled,
                    snapshot: records)
                if pass.handled.isEmpty { break }
                handled.formUnion(pass.handled)
                left.formUnion(pass.left)
                rewritten += pass.rewritten
            }
        } catch {
            unfinished.append(Messages.launchFilesNotRewritten(label, reason(error)))
        }
        // A file the rewrite could not check, rewrite or delete may keep the old token.
        left.formUnion(
            LaunchFiles.unhandledFileNames(context: context, label: label, handled: handled))
        if !left.isEmpty {
            unfinished.append(LaunchFiles.notRewrittenText(label: label, names: left.sorted()))
        }
        do {
            try LaunchFiles.deleteWriterLeftovers(context: context, label: label)
            let temporaries = LaunchFiles.temporariesLeft(context: context, label: label)
            if !temporaries.isEmpty {
                unfinished.append(
                    LaunchFiles.temporariesNotDeletedText(label: label, names: temporaries))
            }
        } catch {
            unfinished.append(Messages.launchLeftoversNotDeleted(label, reason(error)))
        }
        if !tokenTemporaries.isEmpty {
            unfinished.append(TokenStore.temporariesNotDeletedText(names: tokenTemporaries))
        }
        return Installed(
            replaced: existed, launchFilesRewritten: rewritten, unfinished: unfinished)
    }

    /// Throws, before `login` starts a sign-in or reads a pasted token, the refusal that a token
    /// save of `label` would meet after it, from the checks of its plan (`savePlan`), so no
    /// refusal drops a new token.
    public static func requireSaveable(context: ToolContext, label: String) throws {
        _ = try TokenPaths.fileName(label: label)
        try NoFollowWriter(root: context.dataRoot).require(savePlan(context: context, label: label))
    }

    /// What `install` does under the data folder for `label`, in its order: it opens the pick
    /// lock and the label's probe lock, deletes the writer's leftover temporary files in the
    /// token folder, opens the launch folder and the label's folder in it, deletes the stored
    /// reading, marks the token folder as excluded from backups, writes the token file, saves the
    /// config, whose rules open every folder account's folders, and in the label's launch folder
    /// replaces or deletes each launch file and deletes the writer's leftovers. The files it may
    /// delete are those there now; a launch file `lstat` cannot check is named too, so a save
    /// never leaves it on the old token unsaid. `config` gives the folder accounts; nil reads it.
    static func savePlan(context: ToolContext, label: String, config: Config? = nil)
        -> NoFollowWriter.Plan
    {
        typealias Target = NoFollowWriter.Target
        guard let name = try? TokenPaths.fileName(label: label) else {
            return NoFollowWriter.Plan(step: "token save", targets: [])
        }
        let writer = NoFollowWriter(root: context.dataRoot)
        let leftovers = (try? writer.leftoverTemporaries(folders: TokenPaths.folders)) ?? []
        let registry = config ?? ((try? ConfigStore(context: context).load()) ?? nil)
        let folderAccounts = (registry?.accounts ?? []).filter { $0.kind == Kind.folder }
        return NoFollowWriter.Plan(
            step: "token save",
            targets: [
                .file(Layout.locksFolders, Layout.pickLockName, [.lock]),
                .file(Layout.locksFolders, Layout.lockName(label), [.lock]),
            ]
                + leftovers.map { Target.file(TokenPaths.folders, $0, [.delete]) }
                + LaunchFiles.openTargets(context: context, label: label)
                + [
                    .file(Layout.readingsFolders, Layout.readingName(label), [.delete]),
                    .folder(TokenPaths.folders, [.mark]),
                    .file(TokenPaths.folders, name, [.replace]),
                    .file([], ConfigStore.fileName, [.read, .replace]),
                ]
                + folderAccounts.map {
                    Target.folder(FolderPaths.folders(label: $0.label), [.open])
                }
                + LaunchFiles.rewriteTargets(context: context, label: label))
    }

    /// What `updateConfig` does under the data folder: it opens the pick lock and writes the
    /// config, with a dated copy in `backups/` first when `backup` is set.
    static func configPlan(backup: Bool) -> NoFollowWriter.Plan {
        var targets: [NoFollowWriter.Target] = [
            .file(Layout.locksFolders, Layout.pickLockName, [.lock]),
            .file([], ConfigStore.fileName, [.replace]),
        ]
        if backup { targets.append(.folder(Layout.backupsFolders, [.create])) }
        return NoFollowWriter.Plan(step: "config save", targets: targets)
    }

    /// Throws the refusal `updateConfig` would meet saving `config`, from its rules, every folder
    /// account's folders among them, and the checks of its plan (`configPlan`), and writes
    /// nothing, so a folder account's `login` proves the plan save after its sign-in before
    /// `claude` starts.
    public static func requireConfigUpdatable(context: ToolContext, config: Config) throws {
        try ConfigValidator.validate(config, context: context)
        try NoFollowWriter(root: context.dataRoot).require(configPlan(backup: false))
    }

    /// Removes what the tool keeps for `label`, under the pick lock, in this order: the launch
    /// files (each kept as a tombstone when a session record names it, its lease is open or the
    /// records cannot be read cleanly, else deleted, listed again until no new file shows up) and
    /// the writer's leftover temporary files in the label's launch folder, a read-back that no
    /// launch file of the label holds a token, the writer's leftover temporary files in `tokens/`,
    /// the token file, the stored reading, `finish`, where the caller deletes the registry entry
    /// while the lock is still held, and last the label's leases. A launch file of another label's
    /// open pick, such as one a renamed `login` account's pick left under its old label, is never
    /// changed. A crash at any step leaves a state that a rerun finishes. Works for an account of
    /// any kind. First, before anything is written or deleted, the token file or a launch file of
    /// the label that the remove cannot check stops it, since it may hold the token, and so do a
    /// token folder or a launch folder the folder checks refuse, a lease file that cannot be
    /// read, and a launch file of another label's open pick that may hold a token: one whose
    /// bytes are not exactly a tombstone's or a pick's as the tool writes them, or that holds the
    /// label's token, or any while the token file gives no token to compare. Then, when the label
    /// has leases, a lease file the writer could not save stops it, and that check may leave an
    /// empty file in `state/` that its text names, and when a reading may be stored under the
    /// label, so does a readings folder or reading file in which the writer could not delete it.
    /// Then `before` runs, under the lock; when it throws, nothing is deleted. The launch files
    /// are checked again at the read-back, which stops while a file the writer refused to
    /// overwrite is there, whatever it holds, with that refusal first, on a file of another
    /// label's open pick that may hold a token by then, and on one it could not delete whose
    /// bytes are not exactly a tombstone's, and names the commands that let a rerun clear them,
    /// and a token file still there after its delete, such as a locked one, stops the remove
    /// before `finish`, so the account stays with it. A stored reading still there after its
    /// delete stops it the same way, so the registry entry stays until a rerun can delete the
    /// reading. Each of these stops keeps the leases, so a rerun still keeps a recent pick's file
    /// as a tombstone. A `finish` that throws keeps them too, and its text says what was deleted
    /// and kept and to run the remove again once the registry can be saved, or, when the entry
    /// is another account's by then, to check that account first. A lease save that fails after
    /// its check passed and after the registry save, such as on a full disk, throws `LeasesKept`,
    /// whose text says what was deleted, that the open picks stay until they end within the lease
    /// time, and that a rerun drops them sooner while no account has taken the label. Both stops
    /// run the status rebuild with the reading marked as dropped once the lock goes. `hasAccount`
    /// says, once `before` ran, whether the label has a registry entry, for the words of a stop.
    public static func removeFiles(
        context: ToolContext, label: String,
        leaseMinutes: Int = PickerSettings().leaseMinutes, snapshot: SessionsSnapshot? = nil,
        keepsRecentPicks: Bool = true, before: () throws -> Void = {},
        hasAccount: () -> Bool = { false }, finish: () throws -> Void = {}
    ) throws -> Removed {
        let lock = try takeLock(context)
        defer { lock.release() }
        try TokenStore.requireCheckedForRemove(
            context: context, label: label, kept: .nothingDeleted)
        try LaunchFiles.requireCheckedForRemove(
            context: context, label: label, kept: .nothingDeleted)
        // Before `before`, which may write, so these stops delete nothing.
        try LaunchFiles.requireOpenable(context: context, label: label)
        let now = Date()
        let leaseStore = LeaseStore(context: context)
        let leases = try leaseStore.current(now: now, leaseMinutes: 525_600)
        let minutes = max(1, leaseMinutes)
        let span = Double(minutes) * 60
        let recent = leases.filter { now.timeIntervalSince($0.at) < span }
        // Another label's open pick, such as a renamed account's, whose file stays as written.
        let own = Set(leases.filter { $0.label == label }.map(\.id))
        let others = Set(recent.filter { $0.label != label }.map(\.id)).subtracting(own)
        try LaunchFiles.requireOthersAsWritten(
            context: context, label: label, othersLeased: others, leaseMinutes: minutes,
            kept: .nothingDeleted)
        let dropsLeases = leases.contains(where: { $0.label == label })
        if dropsLeases { try leaseStore.requireSaveable() }
        let readings = ReadingStore(context: context)
        do {
            try readings.requireDeletable(label: label)
        } catch {
            throw ToolError.adding("Nothing was deleted.", to: error)
        }
        try before()
        // A recent pick's file is kept as a tombstone so its session can still start. A folder
        // account's files hold no token, so its remove drops them and the leases together.
        let open = keepsRecentPicks ? Set(recent.map(\.id)) : []
        let launch = try LaunchFiles.removeAll(
            context: context, label: label,
            snapshot: snapshot ?? SessionsReader.read(context: context), leased: open,
            othersLeased: others)
        let kept = Kept.after(
            tokenFile: TokenStore.isThere(context: context, label: label), account: hasAccount())
        // A tombstone written since may have taken an access list from its folder.
        try LaunchFiles.requireCheckedForRemove(context: context, label: label, kept: kept)
        // A file the tombstone write could not replace may hold a token, whatever it reads as.
        if let stop = LaunchFiles.notOverwrittenForRemove(
            context: context, label: label, refused: launch.refused, kept: kept)
        {
            throw stop
        }
        // The first check again, for a file another program changed since.
        try LaunchFiles.requireOthersAsWritten(
            context: context, label: label, othersLeased: others, leaseMinutes: minutes,
            kept: kept)
        guard
            try LaunchFiles.filesHoldingAToken(
                context: context, label: label, othersLeased: others) == 0
        else {
            throw ToolError(LaunchFiles.notClearedForRemoveText(label: label, kept: kept))
        }
        let temporaries = try TokenStore.deleteWriterLeftovers(context: context)
        let token = try TokenStore.delete(context: context, label: label)
        // A token file still there keeps the token, so the account stays with it.
        try TokenStore.requireDeletedForRemove(
            context: context, label: label, account: hasAccount())
        do {
            try readings.delete(label: label)
        } catch {
            // The leases and the registry entry stay, so a rerun finds the account and finishes.
            throw ToolError.adding(
                stoppedText(
                    label: label, tokenFile: token, account: hasAccount(),
                    once: "the reading can be deleted"), to: error)
        }
        do {
            do {
                try finish()
            } catch is EntryChanged {
                // Another account holds the label now, so a rerun would remove that one.
                throw ToolError(entryChangedText(label: label, tokenFile: token))
            } catch {
                // The leases stay, so an account the registry keeps still counts its open picks.
                throw ToolError.adding(
                    stoppedText(
                        label: label, tokenFile: token, account: hasAccount(),
                        once: "the registry can be saved"), to: error)
            }
            // A stale entry only repeats a notice, so a failed drop never stops the remove.
            try? SignInNoticeRecord(context: context).drop(label: label)
            // Only once the registry is saved, so an account it keeps never loses its picks, and
            // a stop above keeps a recent pick's file a tombstone on the rerun.
            if dropsLeases {
                do {
                    try runBeforeLeaseDrop(context)
                    try leaseStore.save(leases.filter { $0.label != label })
                } catch {
                    // The check above passed, so this comes after the registry save.
                    let text = leasesNotDroppedText(
                        label: label, tokenFile: token, account: hasAccount(),
                        leaseMinutes: leaseMinutes)
                    throw LeasesKept(message: ToolError.adding(text, to: error).message)
                }
            }
        } catch {
            // The account may stay without its reading, so a limit it showed did not clear.
            lock.release()
            rebuildWithReadingDropped(context: context, label: label)
            throw error
        }
        return Removed(
            tokenFile: token, launchFiles: launch.deleted, launchFilesKept: launch.tombstoned,
            otherPicksLeft: launch.othersKept, launchEntriesSkipped: launch.skipped,
            temporariesLeft: temporaries + launch.temporariesLeft)
    }

    /// The stop of `remove` once the registry no longer holds the label: the lease save that drops
    /// its open picks failed, so they stay. Its caller tells it from the stops that keep the
    /// account by this type.
    public struct LeasesKept: Error, LocalizedError, Equatable, Sendable {
        public let message: String
        public var errorDescription: String? { message }
    }

    /// What `finish` of `removeAccount` throws when the entry under the label is no longer the
    /// account the remove started with.
    struct EntryChanged: Error {}

    /// Test seam: runs once the registry save of a rename or a `remove` is done, before the lease
    /// save that drops the entries of the label the registry no longer holds, by the data
    /// folder's path.
    static let beforeLeaseDrop = NoFollowWriter.WriteHook()

    /// Runs `beforeLeaseDrop`. A debug build also fails there while the environment sets the test
    /// variable, so a test of the binary reaches that stop; a release build has no such variable.
    static func runBeforeLeaseDrop(_ context: ToolContext) throws {
        #if DEBUG
            if context.ambient["AGENT_BALANCER_TEST_FAIL_LEASE_DROP"] != nil {
                throw ToolError("Could not write \(Layout.leasesName).")
            }
        #endif
        try beforeLeaseDrop.run(context.dataRoot.path)
    }

    /// What `remove` adds to the error of a lease save that failed after its check passed and
    /// after the registry save: what it deleted by then, that the label's open picks stay in the
    /// lease file until they end on their own within `leaseMinutes`, and that a rerun once the
    /// file can be saved drops them sooner, which is safe only while no account took the label.
    /// `account` says whether the registry held the account, which the save removed.
    static func leasesNotDroppedText(
        label: String, tokenFile: Bool, account: Bool, leaseMinutes: Int
    ) -> String {
        let safe = Display.safe(label, limit: 32)
        let done: String
        switch (tokenFile, account) {
        case (true, true): done = "The token file was deleted and the account was removed. "
        case (true, false): done = "The token file was deleted. "
        case (false, true): done = "The account was removed. "
        case (false, false): done = ""
        }
        let place = NoFollowWriter.place(Layout.stateFolders + [Layout.leasesName])
        let span = leaseMinutes == 1 ? "1 minute" : "\(leaseMinutes) minutes"
        return done
            + "Its open picks stay in `\(place)`, where an account labelled '\(safe)' counts them until they end on their own within the lease time, \(span). While no account has taken the label, run `agent-balancer remove \(safe)` again once the lease file can be saved to drop them sooner."
    }

    /// What `remove` says when the entry under the label is no longer the account it started with:
    /// what it deleted, that the entry was kept, and to check it before a rerun removes it.
    static func entryChangedText(label: String, tokenFile: Bool) -> String {
        let safe = Display.safe(label)
        let deleted = tokenFile ? " The token file was deleted." : ""
        return
            "The account labelled '\(safe)' changed while it was being removed.\(deleted) The account now labelled '\(safe)' is not the one this remove started with, so its entry was kept. Check it with `agent-balancer status` before you run `agent-balancer remove \(safe)` again."
    }

    /// What `remove` adds to the error of a step after the token file's delete that failed: what
    /// it deleted and kept by then, and to run it again `once` its cause is gone.
    static func stoppedText(label: String, tokenFile: Bool, account: Bool, once: String)
        -> String
    {
        let done: String
        switch (tokenFile, account) {
        case (true, true): done = "The token file was deleted and the account was kept. "
        case (true, false): done = "The token file was deleted. "
        case (false, true): done = "The account was kept. "
        case (false, false): done = ""
        }
        return done
            + "Once \(once), run `agent-balancer remove \(label)` again to finish the remove."
    }

    /// `remove`: everything `removeFiles` deletes, with the registry entry of `label` deleted after
    /// the reading and before the label's leases, dropped from a config loaded and saved while
    /// the pick lock is still held, so a `login` waiting on the lock finds the entry gone and an
    /// entry another command saved after `config` was loaded is kept. `config` gives only the
    /// lease span. With no entry, it finishes a remove that stopped part way. `before` gets the
    /// config as it is once the lock is held, ahead of the first delete, so a check in it sees a
    /// role change that `config set-main` saved under the same lock; when it throws, nothing is
    /// deleted. The entry is deleted only while it is still the account `before` saw under that
    /// label (the same `accountKey`); otherwise the remove stops, keeps it and says to check it
    /// before a rerun. A refused registry save keeps the account with its leases; a lease save
    /// that fails after the save throws `LeasesKept`, with the account already removed.
    public static func removeAccount(
        context: ToolContext, label: String, config: Config, keepsRecentPicks: Bool = true,
        before: (Config?) throws -> Void = { _ in }
    ) throws -> Removed {
        var checkedKey: String?
        return try removeFiles(
            context: context, label: label, leaseMinutes: config.picker.leaseMinutes,
            keepsRecentPicks: keepsRecentPicks,
            before: {
                let fresh = try ConfigStore(context: context).load()
                try before(fresh)
                checkedKey = fresh?.account(label)?.accountKey
            },
            hasAccount: { checkedKey != nil },
            finish: {
                let store = ConfigStore(context: context)
                guard var fresh = try store.load(),
                    let index = fresh.accounts.firstIndex(where: { $0.label == label })
                else { return }
                // What was deleted and what to check are said where this is caught.
                guard fresh.accounts[index].accountKey == checkedKey else { throw EntryChanged() }
                fresh.accounts.remove(at: index)
                try store.save(fresh, backup: true)
            })
    }

    /// What a rename of a `login` account moves from its old label to its new one, under the pick
    /// lock and both labels' probe locks the caller holds, in the order of docs/ARCHITECTURE.md
    /// section 4A.4. `moveLabel` runs every step that comes before the registry save: it reads
    /// the reading and the leases, so a file that cannot be read stops the rename before anything
    /// changes; it runs every check that can refuse a later step; then it saves the reading under
    /// the new label, where it replaces a reading stored there before (or deletes that one when
    /// the account has none), writes each open lease of the old label again under the new label
    /// with the same id, the old entries staying, and deletes the old label's reading. A step
    /// that fails takes back what the rename wrote, as far as it can, and throws, naming what it
    /// could not take back, so the registry is not saved. A launch file stays where its pick
    /// wrote it.
    struct LabelMove {
        /// Whether the old label's reading was deleted.
        let droppedReading: Bool
        /// Takes back the new label's copies, for a registry save that was refused, and returns
        /// what it could not take back, as sentences.
        let undo: () -> [String]
        /// Drops the old label's lease entries, once the registry holds the new label.
        let finish: () throws -> Void
    }

    static func moveLabel(context: ToolContext, from old: String, to new: String) throws
        -> LabelMove
    {
        let store = ReadingStore(context: context)
        let reading = try store.load(label: old)
        let leases = LeaseStore(context: context)
        let all = try leases.current(now: Date(), leaseMinutes: 525_600)
        let copies = all.filter { $0.label == old }.map { lease -> Lease in
            var copy = lease
            copy.label = new
            return copy
        }
        var savedReading = false
        var savedCopies = false
        // What an undo cannot take back is a copy under a label no account holds.
        let undo = { () -> [String] in
            var left: [String] = []
            if savedCopies, (try? leases.save(all)) == nil {
                let place = NoFollowWriter.place(Layout.stateFolders + [Layout.leasesName])
                left.append(Messages.renameLeaseCopiesLeft(new: new, place: place))
            }
            if savedReading, (try? store.delete(label: new)) == nil {
                let place = NoFollowWriter.place(Layout.readingsFolders)
                left.append(Messages.renameReadingCopyLeft(new: new, place: place))
            }
            return left
        }
        do {
            if !copies.isEmpty { try leases.requireSaveable() }
            if reading != nil || (try? store.load(label: new)) != nil {
                try store.requireChangeable(labels: [old, new])
            }
            if let reading {
                try store.save(reading, label: new)
                savedReading = true
            } else {
                try store.delete(label: new)
            }
            if !copies.isEmpty {
                try leases.save(all + copies)
                savedCopies = true
            }
            try store.delete(label: old)
        } catch {
            let left = undo()
            throw ToolError.adding(
                (["The label was not changed."] + left).joined(separator: " "), to: error)
        }
        return LabelMove(
            droppedReading: reading != nil, undo: undo,
            finish: {
                guard !copies.isEmpty else { return }
                try runBeforeLeaseDrop(context)
                try leases.save(
                    all.map { lease in
                        var moved = lease
                        if moved.label == old { moved.label = new }
                        return moved
                    })
            })
    }

    /// Loads the config under the pick lock, applies `change`, saves the result and then runs
    /// `afterSave` before the lock goes, so two commands that edit the registry at once never
    /// save over each other. A save that is refused runs `notSaved`, still under the lock, before
    /// it throws. With no config it throws before taking the lock, so nothing is made before
    /// `init`. Returns the config as saved.
    @discardableResult
    public static func updateConfig(
        context: ToolContext, backup: Bool = false, _ change: (inout Config) throws -> Void,
        afterSave: () throws -> Void = {}, notSaved: () -> Void = {}
    ) throws -> Config {
        let store = ConfigStore(context: context)
        _ = try store.loadRequired()
        return try NoFollowWriter.run(context.dataRoot, configPlan(backup: backup)) {
            let lock = try takeLock(context)
            defer { lock.release() }
            var config = try store.loadRequired()
            try change(&config)
            do {
                try store.save(config, backup: backup)
            } catch {
                notSaved()
                throw error
            }
            try afterSave()
            return config
        }
    }

    /// What `config set` changed, for the steps that follow its registry save.
    public struct AccountChange {
        /// The registry as saved.
        public let config: Config
        /// The probe locks the change took, which the caller lets go once it is done with them.
        public let probeLocks: [FileLock]
        /// The label whose stored reading went because its sign-in changed, or nil.
        public let signInChanged: String?
        /// What a step after the save could not finish, with what it leaves, or nil.
        public let unfinished: String?
    }

    /// `config set`'s registry change, under the pick lock like every registry writer: `change`
    /// edits the registry as loaded under the lock, and `label` names the account it changes. An
    /// edit that gives a `login` or `folder` account an email its sign-in check reads as another
    /// one deletes the label's stored reading under its probe lock before the save, so no reading
    /// of the old sign-in stands under the new email, and a delete that fails saves nothing. An
    /// edit that renames a `login` account runs `moveLabel` under both labels' probe locks before
    /// the save and drops the old label's lease entries after it; a drop that fails leaves the
    /// rename saved and says so in `unfinished`. A save that is refused takes the rename's copies
    /// back and, once a reading was deleted, runs the status rebuild with that reading marked as
    /// dropped before it throws, so a limit it showed does not read as cleared (docs/ARCHITECTURE.md
    /// sections 4A.4 and 6.3).
    public static func changeAccount(
        context: ToolContext, label: String?, _ change: (inout Config) throws -> Void
    ) throws -> AccountChange {
        var probeLocks: [FileLock] = []
        var dropped: String?
        var signInChanged: String?
        var move: (step: LabelMove, old: String, new: String)?
        var relabeled: (old: String, new: String, sameSignIn: Bool)?
        var saved = false
        var unfinished: String?
        var notTakenBack: [String] = []
        do {
            let config = try updateConfig(context: context, backup: true) { config in
                let before = config.accounts.first { $0.label == label }
                if let before {
                    // The changed account is found again by its key, so a shared one could
                    // change another account.
                    let sharing = config.accounts.filter { $0.accountKey == before.accountKey }
                    if sharing.count > 1 {
                        throw ToolError(Messages.accountKeyShared(sharing.map(\.label)))
                    }
                }
                try change(&config)
                guard let before,
                    let after = config.accounts.first(where: { $0.accountKey == before.accountKey })
                else { return }
                if after.label != before.label || changesSignIn(from: before, to: after) {
                    relabeled = (
                        before.label, after.label, !changesSignIn(from: before, to: after)
                    )
                }
                if changesSignIn(from: before, to: after) {
                    probeLocks = try takeProbeLocks(
                        context: context, labels: [before.label], config: config)
                    // A reading taken for the old email would judge the new sign-in.
                    try ReadingStore(context: context).deleteBeforeChange(label: before.label)
                    dropped = before.label
                    signInChanged = before.label
                } else if after.label != before.label {
                    probeLocks = try takeProbeLocks(
                        context: context, labels: [before.label, after.label], config: config)
                    let step = try moveLabel(context: context, from: before.label, to: after.label)
                    move = (step, before.label, after.label)
                    if step.droppedReading { dropped = before.label }
                }
            } afterSave: {
                saved = true
                // A stale entry only repeats a notice, so a failed move never undoes the change.
                if let relabeled {
                    let notices = SignInNoticeRecord(context: context)
                    if relabeled.sameSignIn && relabeled.old != relabeled.new {
                        try? notices.move(from: relabeled.old, to: relabeled.new)
                    } else {
                        try? notices.drop(label: relabeled.old)
                    }
                }
                guard let move else { return }
                do {
                    try move.step.finish()
                } catch {
                    unfinished =
                        ((error as? ToolError)?.message ?? error.localizedDescription) + " "
                        + Messages.renamedLeasesNotDropped(
                            old: move.old, new: move.new,
                            place: NoFollowWriter.place(Layout.stateFolders + [Layout.leasesName]))
                }
            } notSaved: {
                notTakenBack = move?.step.undo() ?? []
            }
            return AccountChange(
                config: config, probeLocks: probeLocks, signInChanged: signInChanged,
                unfinished: unfinished)
        } catch {
            if !saved, let dropped { rebuildWithReadingDropped(context: context, label: dropped) }
            for lock in probeLocks { lock.release() }
            // What the undo could not take back follows the refusal, so the copies are named.
            guard !notTakenBack.isEmpty else { throw error }
            throw ToolError.adding(
                (["The label was not changed."] + notTakenBack).joined(separator: " "), to: error)
        }
    }

    /// Whether a change gives a `login` or `folder` account an email its sign-in check reads as
    /// another one: it compares emails without letter case.
    public static func changesSignIn(from before: Account, to after: Account) -> Bool {
        Kind.signInChecked.contains(before.kind)
            && before.email?.lowercased() != after.email?.lowercased()
    }

    /// The status rebuild of a change that stopped once it deleted the reading of `label`: the
    /// reading is marked as dropped, so a limit it showed does not read as cleared.
    static func rebuildWithReadingDropped(context: ToolContext, label: String) {
        var observations = StatusObservations()
        observations.readingDropped = [label]
        StatusBuilder.rebuildQuietly(context: context, observations: observations)
    }

    /// `init`'s save, under the pick lock like every other registry writer: `make` gets the
    /// config as it is once the lock is held, or nil when there is none yet, and what it returns
    /// is saved before the lock goes. A config that was there goes to `backups/` first.
    @discardableResult
    public static func setUpConfig(
        context: ToolContext, _ make: (Config?) throws -> Config
    ) throws -> Config {
        let store = ConfigStore(context: context)
        let lock = try takeLock(context)
        defer { lock.release() }
        let config = try make(try store.load())
        try store.save(config, backup: true)
        return config
    }

    /// How many temporary files the writer left in `tokens/` and the launch folders when a write
    /// stopped before its rename. Each may hold a token until the next remove, replace or upkeep
    /// deletes it. Names only; nothing is opened.
    public static func writerLeftovers(context: ToolContext) -> Int {
        TokenStore.writerLeftoverCount(context: context)
            + LaunchFiles.writerLeftoverCount(context: context)
    }

    /// How many of the temporary files `writerLeftovers` counts hold at least one byte, so may
    /// hold a token, and can be deleted, for `doctor`'s warning that `refresh` deletes them. An
    /// empty one, such as one the check before a `login` sign-in could not delete, holds none; one
    /// `lstat` cannot size counts. One a delete would fail on is named by `stuckTemporaries`
    /// instead. Nothing is opened.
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
        let tokens = deletableWithData(writer, TokenPaths.folders)
        if !tokens.isEmpty {
            texts.append(Messages.temporariesKept(place: TokenStore.typedFolder, names: tokens))
        }
        for label in LaunchFiles.labels(context: context) {
            let names = deletableWithData(writer, LaunchFiles.folders(label: label))
            if names.isEmpty { continue }
            let place = LaunchFiles.typedFolder(label: label)
            texts.append(Messages.temporariesKept(place: place, names: names))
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
        if try TokenPaths.facts(context: context, label: label).exists { return true }
        if try LaunchFiles.hasLeftovers(context: context, label: label) { return true }
        let leases = try LeaseStore(context: context).current(now: Date(), leaseMinutes: 525_600)
        if leases.contains(where: { $0.label == label }) { return true }
        return (try? ReadingStore(context: context).load(label: label)) != nil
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
