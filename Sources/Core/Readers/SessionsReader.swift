import Foundation

/// A running session: its id, its name and the launch files its records name.
public struct LiveSession: Equatable, Sendable {
    public var id: String
    public var name: String?
    public var refs: [LaunchRef]
    /// The folder account this session counts toward: the one whose own folder lists it, or, in a
    /// `sessions` folder that accounts share, the one `SessionFolder.holder` names. Nil for the
    /// default folder, and for an unplaced session.
    public var folderLabel: String?
    /// True for a session Claude Code runs as a job, which no window shows.
    public var background: Bool
    /// True in a `sessions` folder that accounts share when nothing shows which of them has this
    /// session.
    public var unplaced: Bool
    /// Every folder account that may run this session, the one it counts toward included.
    var possibleLabels: Set<String>

    public init(
        id: String, name: String? = nil, refs: [LaunchRef] = [], folderLabel: String? = nil,
        background: Bool = false, unplaced: Bool = false, possibleLabels: Set<String> = []
    ) {
        self.id = id
        self.name = name
        self.refs = refs
        self.folderLabel = folderLabel
        self.background = background
        self.unplaced = unplaced
        self.possibleLabels = possibleLabels
    }

    /// True when the session runs on the folder account `label`, or may: a change to that
    /// account's `sessions` folder waits for it.
    public func mayRun(on label: String) -> Bool {
        folderLabel == label || possibleLabels.contains(label)
    }
}

/// What one pass over the session records found (docs/ARCHITECTURE.md sections 4A.6 and 8).
public struct SessionsSnapshot: Equatable, Sendable {
    /// False when a record could not be opened or read, is not a regular file, or is too large.
    public var clean: Bool
    /// Sessions whose process is alive, one per session id, without those in `ended`.
    public var live: [LiveSession]
    /// Every launch file any record names, live or not.
    public var named: Set<LaunchRef>
    /// Background sessions whose job has ended while their process still runs. No account counts
    /// them, but a new message goes on in that process, so a change to a `sessions` folder waits
    /// for them too. `folderLabel` is the first account whose `jobs/` has that job.
    public var ended: [LiveSession]
    /// What made the pass unclean, each place once and as `doctor` names it.
    public var unread: [String]
    /// Whose sessions the places in `unread` may hold. `clean` joins all of them, as launch file
    /// upkeep needs, while a count and a change to one account look only at what concerns it.
    var unreadScopes: [UnreadScope]
    /// Where a record with no usable session id or pid is named for a process that runs. It makes
    /// no session live and does not make the pass unclean, but a change to a `sessions` folder
    /// cannot tell whether it is a chat and refuses.
    var unjudged: [UnreadScope] = []

    /// The accounts that read one `sessions` folder and the jobs beside it. `everyone` is for a
    /// place whose accounts are not known.
    struct UnreadScope: Equatable, Sendable {
        var labels: Set<String>
        var defaultFolder: Bool
        var everyone = false

        func covers(_ label: String?) -> Bool {
            everyone || (label.map(labels.contains) ?? defaultFolder)
        }
    }

    public init(
        clean: Bool, live: [LiveSession] = [], named: Set<LaunchRef> = [],
        ended: [LiveSession] = [], unread: [String] = []
    ) {
        self.init(
            clean: clean, live: live, named: named, ended: ended, unread: unread, scopes: [])
    }

    init(
        clean: Bool, live: [LiveSession], named: Set<LaunchRef>, ended: [LiveSession],
        unread: [String], scopes: [UnreadScope]
    ) {
        unreadScopes = scopes
        self.clean = clean
        self.live = live
        self.named = named
        self.ended = ended
        self.unread = unread
    }

    /// True when nothing unread may hold a session of the account `label`, nil for the default
    /// folder and the accounts that use it. A snapshot that says nothing of whose it is counts
    /// for all, so a doubt never reads as clean.
    public func isClean(for label: String?) -> Bool {
        if clean { return true }
        guard !unreadScopes.isEmpty else { return false }
        return !unreadScopes.contains { $0.covers(label) }
    }

    /// True unless a record that names no session may be a chat of the account `label`, nil for
    /// the default folder (`unjudged`).
    public func isJudged(for label: String?) -> Bool {
        !unjudged.contains { $0.covers(label) }
    }

    public static let unreadable = SessionsSnapshot(clean: false)
    public static let empty = SessionsSnapshot(clean: true)
}

/// Reads `sessions/*.json` and `jobs/*/state.json` of the default folder and of each folder account
/// for ids, names, state, launch file names and the start time of a process only. Prompts, paths
/// and every other value are dropped as they are read.
public enum SessionsReader {
    static let recordLimit = 1_048_576
    static let endedStates: Set<String> = [
        "finished", "done", "stopped", "failed", "completed", "cancelled", "canceled", "error",
    ]

    private struct Entry {
        var pid: Int
        var sessionId: String
        var jobId: String?
        var name: String?
        var refs: [LaunchRef]
        /// The start time the record says its process had, and when the record was last written.
        var procStart: Date?
        var written: Date?
    }

    private struct Job {
        var folder: String
        var sessionIds: [String]
        var name: String?
        var state: String?
        var refs: [LaunchRef]

        var ended: Bool { state.map(endedStates.contains) ?? false }
    }

    /// A configuration folder and the folder account it belongs to, nil for the default folder.
    struct Home {
        var label: String?
        var folder: URL
        /// False for the folder of an account the config no longer lists. Its jobs are still read,
        /// but it holds no chat, even while a link there leads into a shared `sessions` folder.
        var listed = true
    }

    /// The labels the config lists, or nil when it cannot be read, so every folder counts as listed.
    static func configuredLabels(_ context: ToolContext) -> Set<String>? {
        guard let config = (try? ConfigStore(context: context).load()) ?? nil else { return nil }
        return Set(config.accounts.map(\.label))
    }

    /// The default folder and the folder of every folder account. Accounts that share one
    /// `sessions` folder are read together, so each session counts once.
    public static func read(
        context: ToolContext, isAlive: (Int) -> Bool = SessionsReader.processIsAlive
    ) -> SessionsSnapshot {
        var snapshot = SessionsSnapshot.empty
        let everyone = SessionsSnapshot.UnreadScope(
            labels: [], defaultFolder: true, everyone: true)
        var groups = [[Home(label: nil, folder: context.defaultClaudeFolder)]]
        let configured = configuredLabels(context)
        do {
            for label in try accountLabels(context) {
                guard let dir = try? FolderPaths.configDir(context: context, label: label) else {
                    snapshot.unread.append(place(FolderPaths.innerFolderName, of: label))
                    snapshot.unreadScopes.append(everyone)
                    continue
                }
                let home = Home(
                    label: label, folder: dir, listed: configured?.contains(label) ?? true)
                if let index = groups.firstIndex(where: { shareSessions($0[0].folder, dir) }) {
                    groups[index].append(home)
                } else {
                    groups.append([home])
                }
            }
        } catch {
            snapshot.unread.append("`\(NoFollowWriter.place([FolderPaths.accountsFolderName]))`")
            snapshot.unreadScopes.append(everyone)
        }
        for group in groups {
            let more = readFolder(
                group[0].folder, owner: group[0].label, sharedWith: Array(group.dropFirst()),
                isAlive: isAlive)
            snapshot.live += more.live
            snapshot.named.formUnion(more.named)
            snapshot.ended += more.ended
            snapshot.unread += more.unread
            snapshot.unreadScopes += more.unreadScopes
            snapshot.unjudged += more.unjudged
        }
        snapshot.clean = snapshot.unread.isEmpty
        return snapshot
    }

    /// How `doctor` names a record or a folder of records: by its name in the configuration folder
    /// of the account `label`, nil for the default folder.
    private static func place(_ name: String, of label: String?) -> String {
        "`\(Display.safe(Scrubber.scrubText(name)))` of "
            + (label.map { "'\($0)'" } ?? "the default folder")
    }

    /// True when two configuration folders list one and the same `sessions` folder, as they do
    /// once one links to the other's. Whether the tool recorded that link does not matter here:
    /// each would list the other's sessions as its own.
    static func shareSessions(_ a: URL, _ b: URL) -> Bool {
        func stamp(_ folder: URL) -> FileStamp? {
            let path = folder.appendingPathComponent(SessionsLink.folderName).path
            return try? FileStamp.take(path, followLinks: true)
        }
        guard let one = stamp(a), let two = stamp(b), one.present, two.present else { return false }
        return one.device == two.device && one.inode == two.inode
    }

    /// The names under `accounts/` that are valid labels. A missing folder is an empty list.
    static func accountLabels(_ context: ToolContext) throws -> [String] {
        let folder = context.dataRoot.appendingPathComponent(
            FolderPaths.accountsFolderName, isDirectory: true)
        return (try NoFollowReader.listOutside(folder) ?? []).filter(ConfigValidator.isValidLabel)
    }

    /// Reads the `sessions` folder of `base` once, and the jobs of `base` and of each account that
    /// shares that folder. A folder only one account lists counts for that account, whatever else
    /// its records say. In a shared one, `SessionFolder.holder` places each live session.
    static func readFolder(
        _ base: URL, owner: String?, sharedWith others: [Home] = [], isAlive: (Int) -> Bool,
        afterListing: (() -> Void)? = nil
    ) -> SessionsSnapshot {
        let homes = [Home(label: owner, folder: base)] + others
        let records = readEntries(base, afterListing: afterListing)
        let found = homes.map { readJobs($0.folder) }
        let jobs = homes.indices.flatMap { home in found[home].jobs.map { (home: home, job: $0) } }
        var unread = records.unread.map { place($0, of: owner) }
        for (home, read) in zip(homes, found) {
            unread += read.unread.map { place($0, of: home.label) }
        }

        var named = Set<LaunchRef>(records.anonymousRefs)
        for entry in records.entries { named.formUnion(entry.refs) }
        for item in jobs { named.formUnion(item.job.refs) }

        var live: [LiveSession] = []
        var ended: [LiveSession] = []
        var seen: [String: Int] = [:]
        for entry in records.entries where isAlive(entry.pid) && !numberIsReused(entry) {
            // Only the jobs of its own id say where a background session runs and whether it ended.
            // A session that moves keeps that id and leaves the old job behind, so several accounts
            // can have one. A chat opened again from a job has no job id, and is live beside it.
            let own = jobs.filter { $0.job.folder == entry.jobId }
            let running = own.filter { !$0.job.ended }
            if !own.isEmpty, running.isEmpty {
                let labels = own.compactMap { homes[$0.home].label }
                ended.append(
                    LiveSession(
                        id: entry.sessionId, folderLabel: labels.first, background: true,
                        possibleLabels: Set(labels)))
                continue
            }
            let holder =
                others.isEmpty
                ? SessionFolder.Holder(index: 0, possible: [0])
                : SessionFolder.holder(
                    of: entry.sessionId, runningIn: Set(running.map(\.home)), among: homes)
            unread += holder.unchecked.map {
                place(SessionFolder.heldFolderName, of: homes[$0].label)
            }
            let possible = Set(holder.possible.compactMap { homes[$0].label })
            if let index = seen[entry.sessionId] {
                live[index].possibleLabels.formUnion(possible)
                continue
            }
            seen[entry.sessionId] = live.count
            // Without a job of its own id, one that names the session still gives its name.
            let known =
                own.isEmpty ? jobs.filter { $0.job.sessionIds.contains(entry.sessionId) } : own
            let job = (known.filter { !$0.job.ended } + known)
                .first { holder.index == nil || $0.home == holder.index }?.job
            // The launch file of an ended job is not the one this chat runs with.
            var refs = entry.refs
            if let job, !job.ended {
                for ref in job.refs where !refs.contains(ref) { refs.append(ref) }
            }
            live.append(
                LiveSession(
                    id: entry.sessionId, name: entry.name ?? job?.name, refs: refs,
                    folderLabel: holder.index.flatMap { homes[$0].label },
                    background: entry.jobId != nil, unplaced: holder.index == nil,
                    possibleLabels: possible))
        }
        var said = Set<String>()
        let scope = SessionsSnapshot.UnreadScope(
            labels: Set(homes.compactMap(\.label)),
            defaultFolder: homes.contains { $0.label == nil })
        var result = SessionsSnapshot(
            clean: unread.isEmpty, live: live, named: named, ended: ended,
            unread: unread.filter { said.insert($0).inserted },
            scopes: unread.isEmpty ? [] : [scope])
        if records.unjudged.contains(where: isAlive) { result.unjudged = [scope] }
        return result
    }

    /// The records of a configuration folder's `sessions` folder, the launch files named by
    /// records that name no session, and what could not be read, by its name in `base`.
    private static func readEntries(_ base: URL, afterListing: (() -> Void)? = nil) -> (
        entries: [Entry], anonymousRefs: [LaunchRef], unread: [String], unjudged: [Int]
    ) {
        var unread: [String] = []
        var entries: [Entry] = []
        var anonymousRefs: [LaunchRef] = []
        var unjudged: [Int] = []
        let sessionsFolder = base.appendingPathComponent(
            SessionsLink.folderName, isDirectory: true)
        let sessionNames = list(sessionsFolder)
        if !sessionNames.ok { unread.append(SessionsLink.folderName) }
        afterListing?()
        for name in sessionNames.names where name.hasSuffix(".json") {
            let read = readRecord(folder: sessionsFolder, name: name)
            // A record that ended between the listing and the read is gone, not damaged.
            if case .missing = read { continue }
            guard case .object(let object) = read else {
                unread.append("\(SessionsLink.folderName)/\(name)")
                continue
            }
            // A record without a session id or pid still protects the files it names.
            guard let id = object["sessionId"] as? String, !id.isEmpty,
                let pid = wholeNumber(object["pid"])
            else {
                anonymousRefs += refs(in: object)
                // Claude Code names a record for its process.
                if name.dropLast(5).allSatisfy({ $0.isASCII && $0.isNumber }),
                    let number = Int(name.dropLast(5))
                {
                    unjudged.append(number)
                }
                continue
            }
            // An id that is not plain is never printed or stored, and the pass is unclean so
            // nothing it names is deleted on a clean read.
            let jobId = object["jobId"] as? String
            guard isValidId(id), jobId.map(isValidId) ?? true else {
                unread.append("\(SessionsLink.folderName)/\(name)")
                anonymousRefs += refs(in: object)
                continue
            }
            entries.append(
                Entry(
                    pid: pid, sessionId: id, jobId: jobId,
                    name: cleanName(object["name"]), refs: refs(in: object),
                    procStart: startTime(in: object["procStart"]),
                    written: object["procStart"] == nil
                        ? nil : writtenAt(folder: sessionsFolder, name: name)))
        }
        return (entries, anonymousRefs, unread, unjudged)
    }

    /// True only when both signs say that another process has the number now: the record's start
    /// time differs from the kernel's by more than 2 seconds, and that process started after the
    /// record was last written. One sign alone, or a value that cannot be read, leaves the session
    /// live, so a chat is never taken for gone on a guess.
    private static func numberIsReused(_ entry: Entry) -> Bool {
        guard let recorded = entry.procStart, let written = entry.written,
            let kernel = startTime(ofProcess: entry.pid)
        else { return false }
        return abs(kernel.timeIntervalSince(recorded)) > 2 && kernel > written
    }

    /// The start time a record holds: a date as text, either ISO 8601 or the 24 characters a
    /// session record writes, in UTC, as `Mon Dec 21 13:45:02 2026`, or a count of seconds or of
    /// milliseconds since 1970. Anything else is nil.
    static func startTime(in value: Any?) -> Date? {
        if let text = value as? String {
            let formatter = ISO8601DateFormatter()
            for options: ISO8601DateFormatter.Options in [
                [.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime],
            ] {
                formatter.formatOptions = options
                if let date = formatter.date(from: text) { return date }
            }
            // The day has one digit and a padding space on days 1 to 9.
            let words = text.split(separator: " ", omittingEmptySubsequences: true)
            let plain = DateFormatter()
            plain.locale = Locale(identifier: "en_US_POSIX")
            plain.timeZone = TimeZone(identifier: "UTC")
            plain.dateFormat = "EEE MMM d HH:mm:ss yyyy"
            return plain.date(from: words.joined(separator: " "))
        }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        let count = number.doubleValue
        guard count.isFinite, count > 0 else { return nil }
        return Date(timeIntervalSince1970: count > 1e11 ? count / 1000 : count)
    }

    private static func writtenAt(folder: URL, name: String) -> Date? {
        var st = stat()
        guard lstat(folder.appendingPathComponent(name).path, &st) == 0 else { return nil }
        return Date(
            timeIntervalSince1970: Double(st.st_mtimespec.tv_sec)
                + Double(st.st_mtimespec.tv_nsec) / 1e9)
    }

    private static func readJobs(_ base: URL) -> (jobs: [Job], unread: [String]) {
        var unread: [String] = []
        var jobs: [Job] = []
        let jobsFolder = base.appendingPathComponent("jobs", isDirectory: true)
        let jobNames = list(jobsFolder)
        if !jobNames.ok { unread.append("jobs") }
        for folder in jobNames.names where hasIdCharacters(folder) {
            let record = "jobs/\(folder)"
            let dir = jobsFolder.appendingPathComponent(folder, isDirectory: true)
            let data: Data?
            do {
                data = try NoFollowReader.readEntryOutside(
                    folder: dir, name: "state.json", limit: recordLimit)
            } catch {
                unread.append(record)
                continue
            }
            guard let data else { continue }
            guard let object = (try? BoundedJSON.object(data)) as? [String: Any]
            else {
                unread.append(record)
                continue
            }
            let rawIds = ["sessionId", "resumeSessionId", "jobId"].compactMap {
                object[$0] as? String
            }
            if !rawIds.allSatisfy(isValidId) { unread.append(record) }
            jobs.append(
                Job(
                    folder: folder,
                    sessionIds: ["sessionId", "resumeSessionId"].compactMap {
                        object[$0] as? String
                    }.filter(isValidId),
                    name: cleanName(object["name"]),
                    state: (object["state"] as? String)?.lowercased(),
                    refs: refs(in: object)))
        }
        return (jobs, unread)
    }

    /// The session id in one chat's record of a configuration folder's `sessions` folder, or nil
    /// when the record cannot be read, its id is not plain or it is a background session's.
    static func chatId(inRecord name: String, of base: URL) -> String? {
        let folder = base.appendingPathComponent(SessionsLink.folderName, isDirectory: true)
        guard let record = readObject(folder: folder, name: name),
            record["jobId"] as? String == nil,
            let id = record["sessionId"] as? String, isValidId(id)
        else { return nil }
        return id
    }

    /// The names in a folder. A missing folder is an empty, clean read; one that cannot be listed
    /// is not clean.
    private static func list(_ url: URL) -> (names: [String], ok: Bool) {
        do {
            return (try NoFollowReader.listOutside(url) ?? [], true)
        } catch {
            return ([], false)
        }
    }

    /// A whole JSON number that a `Double` holds inside `Int`'s range. A boolean, which reads as a
    /// number too, and a fraction such as `123.9` are none, so neither names a process.
    static func wholeNumber(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
            Int(exactly: number.doubleValue) != nil
        else { return nil }
        return number.intValue
    }

    /// When the kernel started the process `pid`, or nil when it cannot say.
    static func startTime(ofProcess pid: Int) -> Date? {
        guard pid > 0, pid <= Int(Int32.max) else { return nil }
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, Int32(pid)]
        var info = kinfo_proc()
        let whole = MemoryLayout<kinfo_proc>.size
        var size = whole
        guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0, size == whole else {
            return nil
        }
        let started = info.kp_proc.p_starttime
        guard started.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(started.tv_sec) + Double(started.tv_usec) / 1e6)
    }

    public static func processIsAlive(_ pid: Int) -> Bool {
        guard pid > 0, pid <= Int(Int32.max) else { return false }
        return kill(pid_t(pid), 0) == 0 || errno == EPERM
    }

    private enum RecordRead {
        case missing
        case unreadable
        case object([String: Any])
    }

    private static func readRecord(folder: URL, name: String) -> RecordRead {
        let data: Data?
        do {
            data = try NoFollowReader.readEntryOutside(
                folder: folder, name: name, limit: recordLimit)
        } catch {
            return .unreadable
        }
        guard let data else { return .missing }
        guard let object = (try? BoundedJSON.object(data)) as? [String: Any] else {
            return .unreadable
        }
        return .object(object)
    }

    private static func readObject(folder: URL, name: String) -> [String: Any]? {
        if case .object(let object) = readRecord(folder: folder, name: name) { return object }
        return nil
    }

    /// The shape of a session id, a job id and a job folder name, which is the job id: 1 to 128
    /// letters, digits, dots, underscores or hyphens, starting with a letter or digit.
    static func isValidId(_ id: String) -> Bool {
        id.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._-]{0,127}\z"#, options: .regularExpression) != nil
    }

    /// The characters of an id at any length, so a job folder is read whatever its length.
    static func hasIdCharacters(_ name: String) -> Bool {
        name.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._-]*\z"#, options: .regularExpression) != nil
    }

    private static func cleanName(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return Display.safe(Scrubber.scrubText(text), limit: 80)
    }

    /// Every launch file named by any string anywhere in a record, whatever its shape.
    private static func refs(in value: Any, depth: Int = 0) -> [LaunchRef] {
        guard depth < 12 else { return [] }
        if let text = value as? String { return LaunchFiles.references(in: text) }
        if let list = value as? [Any] { return list.flatMap { refs(in: $0, depth: depth + 1) } }
        if let object = value as? [String: Any] {
            return object.values.flatMap { refs(in: $0, depth: depth + 1) }
        }
        return []
    }
}

/// Which account holds a session, and where the caller's own runs. The second is judged from
/// variables and file names, and in a `sessions` folder that accounts share also from the ids in
/// the caller's own record; no other value of a file counts. A typed `pick` or `run
/// --print-command` writes a line with no folder prefix for a `login` or `token` account, and that
/// line is only right in the default folder.
public enum SessionFolder {
    /// True when `path` is exactly `<folder>/jobs/<one segment>`, judged by the text of the path
    /// alone: absolute, with no empty, `.` or `..` segment. No link is resolved and no file is
    /// read.
    static func isJobFolder(_ path: String, of folder: URL) -> Bool {
        guard path.hasPrefix("/") else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.dropFirst().contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            return false
        }
        let base = folder.path.split(separator: "/").map(String.init)
        guard parts.first == "", parts.count == base.count + 3 else { return false }
        let rest = Array(parts.dropFirst())
        return Array(rest.prefix(base.count)) == base && rest[base.count] == "jobs"
    }

    /// True when `path` is exactly `<default folder>/jobs/<one segment>` (`isJobFolder`).
    static func isDefaultJobFolder(_ path: String, context: ToolContext) -> Bool {
        isJobFolder(path, of: context.defaultClaudeFolder)
    }

    /// Where Claude Code keeps one folder for each session of a configuration folder, by its id.
    static let heldFolderName = "session-env"

    /// Whether the account whose configuration folder is `folder` holds the session `sessionId`:
    /// true when `<folder>/session-env/<sessionId>` is a folder. Nil when that cannot be checked,
    /// so a caller never takes it for a no. Nothing is opened.
    public static func holds(_ sessionId: String, _ folder: URL) -> Bool? {
        guard SessionsReader.isValidId(sessionId) else { return false }
        let path = folder.appendingPathComponent(heldFolderName, isDirectory: true)
            .appendingPathComponent(sessionId).path
        var st = stat()
        guard lstat(path, &st) == 0 else {
            return errno == ENOENT || errno == ENOTDIR ? false : nil
        }
        return st.st_mode & S_IFMT == S_IFDIR
    }

    /// Who holds a session of a `sessions` folder that several configuration folders share.
    struct Holder: Equatable {
        /// The folder the session counts for, or nil when nothing shows one.
        var index: Int?
        /// Every folder that may run it now.
        var possible: [Int]
        /// The folders that could not be checked.
        var unchecked: [Int] = []
    }

    /// The one rule for which account holds a session: the in-use counts and `prefixlessReason`,
    /// which `doctor` prints, both use it. The one account of `running`, where a background
    /// session's job has not ended, has it. Otherwise it may run on each account that holds its
    /// id, cannot be checked or is in `running`, and on any while none holds it. A chat that moved
    /// is held by each account it was on, and nothing the tool reads shows which has it now, so it
    /// counts for a folder account before the default folder, and for the first label of several.
    /// Its new account holds it from its first start hook or shell command there.
    static func holder(
        of sessionId: String, runningIn running: Set<Int> = [], among homes: [SessionsReader.Home]
    ) -> Holder {
        if running.count == 1, let only = running.first {
            return Holder(index: only, possible: [only])
        }
        let answers = homes.map { $0.listed ? holds(sessionId, $0.folder) : false }
        let known = homes.indices.filter { answers[$0] == true }
        return Holder(
            index: known.first { homes[$0].label != nil } ?? known.first,
            possible: homes.indices.filter {
                known.isEmpty || answers[$0] != false || running.contains($0)
            }, unchecked: homes.indices.filter { answers[$0] == nil })
    }

    private static func sessionNames(_ base: URL) -> [String]? {
        let folder = base.appendingPathComponent(SessionsLink.folderName, isDirectory: true)
        do { return try NoFollowReader.listOutside(folder) ?? [] } catch { return nil }
    }

    /// Why a prefix-less recipe is not offered, or nil when the caller's folder is shown to be the
    /// default one or no proof is asked for.
    public static func prefixlessReason(context: ToolContext) -> String? {
        let configDir = context.ambient[ProtectedEnv.configDirVariable]
        let jobDir = context.ambient[ProtectedEnv.jobDirVariable]
        if configDir != nil { return "ambient \(ProtectedEnv.configDirVariable) set" }
        if let jobDir {
            return isDefaultJobFolder(jobDir, context: context)
                ? nil : "ambient session folder not default"
        }
        guard context.inChatShell else { return nil }
        let notConfirmed = "chat folder not confirmed default"
        guard let pid = context.ambient[ProtectedEnv.pidVariable], !pid.isEmpty,
            pid.allSatisfy({ $0.isASCII && $0.isNumber })
        else { return notConfirmed }
        let name = pid + ".json"
        let own = context.defaultClaudeFolder
        guard let here = sessionNames(own), here.contains(name) else { return notConfirmed }
        guard let labels = try? SessionsReader.accountLabels(context) else { return notConfirmed }
        var homes = [SessionsReader.Home(label: nil, folder: own)]
        let configured = SessionsReader.configuredLabels(context)
        for label in labels {
            guard let dir = try? FolderPaths.configDir(context: context, label: label) else {
                return notConfirmed
            }
            if SessionsReader.shareSessions(own, dir) {
                homes.append(
                    SessionsReader.Home(
                        label: label, folder: dir, listed: configured?.contains(label) ?? true))
            } else if sessionNames(dir)?.contains(name) != false {
                return notConfirmed
            }
        }
        guard homes.count > 1 else { return nil }
        // The shared folder lists the chats of every account in it, so only a session that the
        // default folder alone holds shows a chat of that folder.
        guard let id = SessionsReader.chatId(inRecord: name, of: own) else { return notConfirmed }
        return holder(of: id, among: homes).possible == [0] ? nil : notConfirmed
    }

    /// For `doctor`: `default`, `folder <label>` or `not confirmed`. Labels only, no path. A job
    /// folder names a folder account only when it is exactly `<its folder>/jobs/<one segment>`.
    public static func describe(context: ToolContext, config: Config) -> String {
        if let dir = context.ambient[ProtectedEnv.configDirVariable] {
            for account in config.accounts where account.kind == Kind.folder {
                if let own = try? FolderPaths.configDir(context: context, label: account.label),
                    own.path == dir
                {
                    return "folder \(account.label)"
                }
            }
            return "not confirmed"
        }
        if let jobDir = context.ambient[ProtectedEnv.jobDirVariable] {
            if isDefaultJobFolder(jobDir, context: context) { return "default" }
            for account in config.accounts where account.kind == Kind.folder {
                if let own = try? FolderPaths.configDir(context: context, label: account.label),
                    isJobFolder(jobDir, of: own)
                {
                    return "folder \(account.label)"
                }
            }
            return "not confirmed"
        }
        return prefixlessReason(context: context) == nil ? "default" : "not confirmed"
    }
}
