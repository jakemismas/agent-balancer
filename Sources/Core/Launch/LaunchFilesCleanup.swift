import Foundation

/// Whole-tree calls for `doctor` and `uninstall`. They return counts, ages and the launch folders
/// the tool cannot check, never a name, a path or any content of a launch file.
extension LaunchFiles {
    /// What the launch folders hold right now.
    public struct Inventory: Equatable, Sendable {
        /// Launch files the tool made, across every label's launch folder it can list.
        public var files = 0
        /// Of those, the files a session record still names. Zero when the records cannot be read.
        public var named = 0
        /// Age in seconds of the oldest launch file, or nil with no file.
        public var oldestAge: TimeInterval?
        /// Launch files the tool cannot check, not counted in `files`: each name of a launch
        /// file's shape that `lstat` cannot check, each such name in a launch folder the folder
        /// checks refuse, and each launch file a session record names in a launch folder that
        /// cannot be listed. Each may hold a token.
        public var unchecked = 0
        /// The launch folders the folder checks refuse, as a person types them. Each launch file
        /// in one counts in `unchecked`.
        public var refusedFolders: [String] = []
        /// The launch folders that cannot be listed, or that `lstat` cannot check, as a person
        /// types them. A launch file in one counts in `unchecked` only when a session record
        /// names it.
        public var unlistedFolders: [String] = []
    }

    /// The labels that have a launch folder: real folders the user owns, never a link.
    static func labels(context: ToolContext) -> [String] {
        let writer = NoFollowWriter(root: context.dataRoot)
        return ((try? writer.listFolders(folders: [folder])) ?? []).filter(
            ConfigValidator.isValidLabel)
    }

    /// What the launch folders hold, from one listing of each folder. A launch folder the folder
    /// checks refuse is read as `doctor` reads it, so each launch file in it counts as one the
    /// tool cannot check; in one that cannot be listed, each launch file a session record names
    /// counts so.
    public static func inventory(
        context: ToolContext, snapshot: SessionsSnapshot, now: Date
    ) -> Inventory {
        let writer = NoFollowWriter(root: context.dataRoot)
        let reader = NoFollowWriter.forDoctor(root: context.dataRoot)
        var result = Inventory()
        let labelNames: [String]
        if let names = try? writer.listNames(folders: [folder]) {
            labelNames = names
        } else if let names = try? reader.listNames(folders: [folder]) {
            result.refusedFolders.append("~/.agent-balancer/" + folder)
            labelNames = names
        } else {
            result.unlistedFolders.append("~/.agent-balancer/" + folder)
            result.unchecked = snapshot.named.count
            return result
        }
        let rootRefused = !result.refusedFolders.isEmpty
        for label in labelNames where ConfigValidator.isValidLabel(label) {
            let dir = folders(label: label)
            if !rootRefused, let names = try? writer.listNames(folders: dir) {
                for name in names where isFileName(name) {
                    count(name, label: label, writer: writer, snapshot: snapshot, now: now, &result)
                }
            } else if let names = try? reader.listNames(folders: dir) {
                if !rootRefused { result.refusedFolders.append(typedFolder(label: label)) }
                result.unchecked += names.filter(isFileName).count
            } else {
                result.unlistedFolders.append(typedFolder(label: label))
                result.unchecked += snapshot.named.filter { $0.label == label }.count
            }
        }
        return result
    }

    /// Counts the launch file `name` of `label` into `result` from one `lstat`: a regular file of
    /// the user's as a file, a name `lstat` cannot check as unchecked, and anything else not.
    private static func count(
        _ name: String, label: String, writer: NoFollowWriter, snapshot: SessionsSnapshot,
        now: Date, _ result: inout Inventory
    ) {
        let info: OwnFileInfo?
        do {
            info = try writer.checkedInfo(folders: folders(label: label), name: name)
        } catch {
            result.unchecked += 1
            return
        }
        guard let info, info.isRegularFile, info.ownedByUser else { return }
        result.files += 1
        if snapshot.named.contains(LaunchRef(label: label, leaseId: String(name.dropLast(5)))) {
            result.named += 1
        }
        result.oldestAge = max(result.oldestAge ?? 0, max(0, now.timeIntervalSince(info.modified)))
    }

    /// Throws, so `uninstall` refuses before it removes anything, when the launch folder is there
    /// but is not a real folder of the user's that passes the folder checks (a link, a file or
    /// another user's folder), or a label's folder in it is a real folder of the user's that
    /// fails them. A link, a file or another user's folder where a label's folder belongs is not
    /// refused: `clearForUninstall` counts it.
    static func requireCheckableForUninstall(context: ToolContext) throws {
        let writer = NoFollowWriter(root: context.dataRoot)
        let place = "~/.agent-balancer/" + folder
        let entry = writer.placeEntry(parent: [], name: folder)
        if let refusal = Messages.uninstallRefusal("The launch folder", place, entry) {
            throw ToolError(refusal)
        }
        for label in labels(context: context) {
            if let problem = writer.folderProblem(parent: [folder], name: label) {
                throw ToolError(
                    Messages.uninstallFolderRefused(
                        "The launch folder", place + "/" + label, problem))
            }
        }
    }

    /// Throws the refusal of the launch folder or the label's folder in it when either is there
    /// and fails the folder checks. A missing one passes, since a token save only rewrites the
    /// launch files that are there.
    static func requireOpenable(context: ToolContext, label: String) throws {
        guard ConfigValidator.isValidLabel(label) else { throw ToolError("Label is not valid.") }
        let dir = try NoFollowWriter.openFolder(
            root: context.dataRoot, folders: folders(label: label), create: false)
        if dir >= 0 { close(dir) }
    }

    /// The launch folder and the label's folder in it, when they are there, which a token save
    /// opens before it deletes the stored reading (`requireOpenable`).
    static func openTargets(context: ToolContext, label: String) -> [NoFollowWriter.Target] {
        guard ConfigValidator.isValidLabel(label) else { return [] }
        let writer = NoFollowWriter(root: context.dataRoot)
        guard (try? writer.folderEntry(parent: [], name: folder)) != .missing else { return [] }
        let labelFolder = try? writer.folderEntry(parent: [folder], name: label)
        return [.folder([folder], [.open])]
            + (labelFolder == .missing ? [] : [.folder(folders(label: label), [.open])])
    }

    /// What a token save does in the label's launch folder (`rewriteToken` and
    /// `deleteWriterLeftovers`): each launch file of the tool's there now is replaced, or deleted
    /// when it does not parse, and each of the writer's leftover temporary files is deleted. A
    /// name of a launch file's shape that `lstat` cannot check is a target too, since its file
    /// may hold the old token and the rewrite cannot reach it. A refusal names the folder, never
    /// a launch file.
    static func rewriteTargets(context: ToolContext, label: String) -> [NoFollowWriter.Target] {
        guard ConfigValidator.isValidLabel(label) else { return [] }
        let writer = NoFollowWriter(root: context.dataRoot)
        let dir = folders(label: label)
        let names = (try? writer.listNames(folders: dir)) ?? []
        let place = NoFollowWriter.place(dir)
        let shown = NoFollowWriter.Shown(
            subject: "a launch file in `\(place)`", path: place + "/l-*.json")
        var targets: [NoFollowWriter.Target] = []
        for name in names where isFileName(name) {
            let own: Bool
            do {
                let info = try writer.checkedInfo(folders: dir, name: name)
                own = info.map { $0.isRegularFile && $0.ownedByUser } ?? false
            } catch {
                own = true
            }
            guard own else { continue }
            var target = NoFollowWriter.Target.file(
                dir, name, [.read, .replace, .delete], readLimit: launchFileLimit)
            target.shown = shown
            targets.append(target)
        }
        let leftovers = (try? writer.leftoverTemporaries(folders: dir)) ?? []
        return targets + leftovers.map { .file(dir, $0, [.delete]) }
    }

    /// What `doctor` says about the launch folder and each label's folder in it when the folder
    /// checks refuse it for its mode or its access list or it cannot be opened, searched or
    /// checked, and about each label's folder that holds a launch file whose access list lets
    /// another user or group in, cannot be read, or keeps `lstat` out, each with the commands
    /// that clear it, and about each writer's temporary file there with such a list, by its
    /// path, as in the token folder. What is in a folder refused for its mode or its list is
    /// checked in the same run; what is in one that cannot be opened or checked, once it can. It
    /// never names a launch file, whose name is a lease id.
    public static func accessListProblems(context: ToolContext) -> [String] {
        let writer = NoFollowWriter.forDoctor(root: context.dataRoot)
        let place = NoFollowWriter.dataFolderPlace + "/" + folder
        let top = writer.doctorVerdict(parent: [], name: folder)
        var found = top.line.map { [$0] } ?? []
        guard top.readable else { return found }
        let names = (try? writer.listNames(folders: [folder])) ?? []
        for label in names where ConfigValidator.isValidLabel(label) {
            let verdict = writer.doctorVerdict(parent: [folder], name: label)
            if let line = verdict.line { found.append(line) }
            guard verdict.readable else { continue }
            let inside = folders(label: label)
            let files = (try? writer.listNames(folders: inside)) ?? []
            let shared = files.contains { name in
                isFileName(name) && writer.fileListProblem(folders: inside, name: name) != nil
            }
            if shared { found.append(Messages.doctorLaunchFilesShared(place + "/" + label)) }
            for name in files where NoFollowWriter.isTemporaryName(name) {
                guard let problem = writer.fileListProblem(folders: inside, name: name) else {
                    continue
                }
                found.append(Messages.doctorFileProblem(place + "/" + label + "/" + name, problem))
            }
        }
        return found
    }

    /// What `clearForUninstall` did, summed over every label.
    struct WipeCount: Equatable {
        var deleted = 0
        /// Files kept, as tombstones or, for a label with no token file, as a pick wrote them.
        var tombstoned = 0
        /// Entries the tool did not make, left alone: a name in the launch folder that is not a
        /// label, and anything among a label's launch files.
        var skipped = 0
        /// Entries named like a label only in other letter case, never opened.
        var otherCase = 0
        /// Entries where a label's folder belongs that are not a real folder of the user's (a
        /// link, a file or another user's folder) or that `lstat` cannot check, never followed or
        /// opened.
        var notFollowed = 0
        /// How many of `notFollowed` `lstat` cannot check.
        var unchecked = 0
    }

    /// How many entries in the launch folder have a label's name but are not a real folder of the
    /// user's: a link, which may lead to the label's launch files, a file, another user's folder,
    /// or one `lstat` cannot check, which `unchecked` counts again. `lstat` only; nothing is
    /// followed or opened.
    static func notFollowedEntryCount(context: ToolContext) -> (all: Int, unchecked: Int) {
        let writer = NoFollowWriter(root: context.dataRoot)
        guard let names = try? writer.listNames(folders: [folder]),
            let real = try? writer.listFolders(folders: [folder])
        else { return (0, 0) }
        let folders = Set(real)
        let entries = names.filter { ConfigValidator.isValidLabel($0) && !folders.contains($0) }
        return (entries.count, entries.filter { isUnchecked(writer, $0) }.count)
    }

    /// Whether `lstat` cannot check `name` in the launch folder, such as a folder whose access
    /// list denies its owner. Such an entry may be anything.
    static func isUnchecked(_ writer: NoFollowWriter, _ name: String) -> Bool {
        do {
            _ = try writer.checkedInfo(folders: [folder], name: name)
            return false
        } catch {
            return true
        }
    }

    /// What `uninstall` says about entries where a label's folder belongs that it did not follow.
    public static func notFollowedEntriesText(_ count: Int) -> String {
        "\(count) entries in `~/.agent-balancer/launch/` where a label's folder belongs are a link, a file or another user's folder, so a launch file with a token may be behind them, and `uninstall` did not follow them. Move the folder each link points to back in place of the link, delete a link that points nowhere, and move any other entry out of `~/.agent-balancer`, then run `agent-balancer uninstall` again."
    }

    /// What `uninstall` says about entries where a label's folder belongs that `lstat` could not
    /// check, so it could not tell what they are. One may be a link with an access list of its
    /// own, so `-h` keeps `chmod` off the folder it points to; `chmod -h -N` opens the entry, so
    /// no command is named for one whose access list also denies its owner `read`, since plain
    /// `chmod -N` acts on what a link points to.
    public static func uncheckedEntriesText(_ count: Int) -> String {
        "\(count) entries in `~/.agent-balancer/launch/` where a label's folder belongs could not be checked, so a launch file with a token may be in them, and `uninstall` did not open them. Run `chmod -h -N` on each entry there, then run `agent-balancer uninstall` again. \(Messages.ownListBlocksEach)"
    }

    /// What `uninstall` stops with when a launch file may still hold a token or could not be
    /// overwritten: a folder that is not writable, a lock, or an access list that denies the owner
    /// on a launch file or its folder, inherited or not, stops the step until the person clears
    /// it. It names only the label folders that are real folders, which passed the folder checks
    /// and so open for `chmod -h -N`; a link there is counted on its own.
    public static let notClearedText =
        "A launch file could not be cleared, so the token files were kept. On each label's folder in `~/.agent-balancer/launch/` that is not a link, run `chmod -h -N` and `chmod -h 700`, and run `chmod -h -N` on each file directly in it. Run `chflags -h nouchg` first on any of them that is locked. Then run `agent-balancer uninstall` again. \(Messages.ownListBlocksEach)"

    /// Whether `name` in the launch folder is a label only once its letter case is folded, such
    /// as `Pool-a`. On a volume that ignores case, a launch file for that label is written into
    /// such a folder, so it may hold a token.
    static func isOtherCaseLabel(_ name: String) -> Bool {
        !ConfigValidator.isValidLabel(name) && ConfigValidator.isValidLabel(Paths.caseFolded(name))
    }

    /// How many entries in the launch folder are named like a label only in other letter case.
    /// Names only; nothing is opened.
    static func otherCaseEntryCount(context: ToolContext) -> Int {
        let names = (try? NoFollowWriter(root: context.dataRoot).listNames(folders: [folder])) ?? []
        return names.filter(isOtherCaseLabel).count
    }

    /// `uninstall`'s pass over the launch files of every label, as `removeAll` does for one: a
    /// file a session record names, an open lease holds, that is modified after
    /// `keepModifiedAfter`, any file when the records cannot be read cleanly, and every file
    /// with `keepAll`, becomes a tombstone and stays; every other file goes. An entry where the
    /// launch folder belongs that is not a real folder of the user's is counted and never
    /// followed. An entry where a label's folder belongs that is not one, and one named like a
    /// label only in other letter case, may lead to launch files that hold a token: each is
    /// counted on its own and never followed or opened. A folder of the user's that is not
    /// private stops the pass, before any token file goes, and so does a label's launch file that
    /// cannot be cleared, with `notClearedText`. The writer's leftovers and the folders stay for
    /// a later step. Callers hold the pick lock.
    static func clearForUninstall(
        context: ToolContext, snapshot: SessionsSnapshot, leased: Set<String>,
        keepModifiedAfter: Date, keepAll: Bool
    ) throws -> WipeCount {
        let writer = NoFollowWriter(root: context.dataRoot)
        var total = WipeCount()
        switch try writer.folderEntry(parent: [], name: folder) {
        case .missing: return total
        case .other:
            total.skipped += 1
            return total
        case .folder: break
        }
        let real = Set(try writer.listFolders(folders: [folder]))
        for name in try writer.listNames(folders: [folder]) {
            if isOtherCaseLabel(name) {
                total.otherCase += 1
                continue
            }
            guard ConfigValidator.isValidLabel(name) else {
                total.skipped += 1
                continue
            }
            guard real.contains(name) else {
                total.notFollowed += 1
                if isUnchecked(writer, name) { total.unchecked += 1 }
                continue
            }
            let one: RemovalCount
            do {
                one = try clearFiles(
                    context: context, label: name, snapshot: snapshot, leased: leased,
                    keepModifiedAfter: keepModifiedAfter, keepAll: keepAll)
            } catch is ToolError {
                // The writer's text names no fix, and the file may still hold its token.
                throw ToolError(notClearedText)
            }
            total.deleted += one.deleted
            total.tombstoned += one.tombstoned + one.keptAsWritten
            total.skipped += try strayCount(context: context, label: name)
        }
        return total
    }

    /// `uninstall`'s writer leftovers step for the launch folders: the writer's leftover
    /// temporary files in each label's folder go, then each folder left empty, then the launch
    /// folder when it is empty. It never throws. Returns how many names of the temporary shape
    /// are still there.
    static func tidyForUninstall(context: ToolContext) -> Int {
        let writer = NoFollowWriter(root: context.dataRoot)
        var left = 0
        for label in labels(context: context) {
            left += (try? deleteWriterLeftovers(context: context, label: label)) ?? 0
            _ = try? writer.removeEmptyFolder(parent: [folder], name: label)
        }
        _ = try? writer.removeEmptyFolder(parent: [], name: folder)
        return left
    }

    /// How many launch files across every label may still carry a token, with each launch file's
    /// name that `lstat` cannot check, such as in a label's folder the user cannot search.
    static func tokenHolderCount(context: ToolContext) throws -> Int {
        try labels(context: context).reduce(uncheckedFileCount(context: context)) {
            $0
                + (try filesHoldingAToken(
                    context: context, label: $1, picksOfATokenFreeLabelHoldNone: true))
        }
    }

    /// How many names of a launch file's shape in the labels' folders `lstat` cannot check. Each
    /// may hold a token. Nothing is opened.
    static func uncheckedFileCount(context: ToolContext) -> Int {
        labels(context: context).reduce(0) { $0 + uncheckedFileCount(context: context, label: $1) }
    }
}
