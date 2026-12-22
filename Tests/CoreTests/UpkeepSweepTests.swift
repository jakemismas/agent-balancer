import Foundation
import Testing

@testable import Core

/// The data folder part of an upkeep pass (`Upkeep.sweep`, docs/ARCHITECTURE.md 4A.6): a stale
/// temporary file of the writer's goes from every folder a writer of the tool's owns, one whose
/// lock a write holds stays at any age, and so does a young one, only the newest damaged-event
/// copies and config backups stay, and nothing else is touched or followed.
@Suite struct UpkeepSweepTests {
    /// What a write in progress saw of its own temporary file before and after a pass ran.
    final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var value: (before: [String], after: [String])?

        func set(before: [String], after: [String]) {
            lock.lock()
            value = (before, after)
            lock.unlock()
        }

        var both: (before: [String], after: [String])? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    static let label = "cx"

    /// The folders the writer makes temporary files in besides the token and launch folders,
    /// listed apart from the pass's own list, so a folder the pass leaves out fails a test.
    static let swept: [[String]] = [
        [], Layout.stateFolders, Layout.readingsFolders, ReadingHistory.folders,
        Layout.backupsFolders, Layout.logsFolders, Layout.locksFolders,
        CodexFolder.folders(label: label),
    ]

    /// A home with a Codex folder account's folder and the config file the tool writes there.
    func home() throws -> TestHome {
        let t = try TestHome()
        try CodexFolder.make(context: t.context, label: Self.label)
        return t
    }

    /// The clock to the whole second, as `lstat` gives the time a file was last written.
    func second() -> Date { Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970)) }

    func url(_ t: TestHome, _ folders: [String], _ name: String) -> URL {
        folders.reduce(t.context.dataRoot) { $0.appendingPathComponent($1) }
            .appendingPathComponent(name)
    }

    /// Makes a file as a writer that is gone left it, its folders at 0700, and dates it
    /// `written`. It holds no lock at any time: a lock let go of stays held while a child that
    /// another test is starting keeps a copy of its handle. With no `body`, a file in a Codex
    /// account's folder holds the start of the tool's config text, as a cut write of it does, and
    /// any other is empty.
    @discardableResult
    func plant(
        _ t: TestHome, _ folders: [String], _ name: String, _ body: String? = nil, written: Date
    ) throws -> URL {
        try NoFollowWriter(root: t.context.dataRoot).prepare(folders: folders)
        let file = url(t, folders, name)
        let fd = open(file.path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o600)
        let opened = errno
        try #require(fd >= 0, "\(file.path): errno \(opened)")
        let codex = folders == CodexFolder.folders(label: Self.label)
        let bytes = Array((body ?? (codex ? String(CodexFolder.configText.prefix(9)) : "")).utf8)
        let wrote = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        let failed = errno
        close(fd)
        try #require(wrote == bytes.count, "\(file.path): errno \(failed)")
        date(file, written)
        return file
    }

    /// Sets the times of the entry at `url`, a link's own rather than its target's, to the second
    /// of `written`.
    func date(_ url: URL, _ written: Date) {
        let second = Int(written.timeIntervalSince1970)
        let times = [timeval(tv_sec: second, tv_usec: 0), timeval(tv_sec: second, tv_usec: 0)]
        #expect(lutimes(url.path, times) == 0, "\(url.lastPathComponent)")
    }

    func exists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    func text(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

    /// Takes the lock of the file at `url` as a write holds it, retrying for up to 10 seconds
    /// while it is held: a child another test is starting keeps a copy of a closed handle until
    /// its program starts. Returns the handle, or -1 and the errno of the last try.
    func takeLock(_ url: URL) -> (fd: Int32, error: Int32) {
        let deadline = Date().addingTimeInterval(10)
        while true {
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_EXLOCK | O_NONBLOCK)
            let error = fd >= 0 ? 0 : errno
            if fd >= 0 || error != EWOULDBLOCK || Date() >= deadline { return (fd, error) }
            usleep(10_000)
        }
    }

    /// Waits up to 10 seconds until the lock of the file at `url` can be taken, then lets it go,
    /// unlocking before the close so that no copy of the handle keeps it. Returns 0, or the
    /// errno of the last try.
    func awaitFreeLock(_ url: URL) -> Int32 {
        let (fd, error) = takeLock(url)
        if fd >= 0 {
            flock(fd, LOCK_UN)
            close(fd)
        }
        return error
    }

    /// One upkeep pass with clean session records and no lease, judged as `Upkeep.run` judges.
    @discardableResult
    static func pass(_ context: ToolContext, at now: Date, recorded: Date? = nil) -> Int {
        Upkeep.run(
            context: context, snapshot: .empty, openLeases: [], leaseMinutes: 10, keepDays: 35,
            now: now, recorded: recorded)
    }

    /// The names of the writer's temporary shape directly in `folders`.
    static func temporaries(_ context: ToolContext, _ folders: [String]) -> [String] {
        ((try? NoFollowWriter(root: context.dataRoot).listNames(folders: folders)) ?? [])
            .filter(NoFollowWriter.isTemporaryName)
    }

    /// Every entry under `root` by its path below it: a file's bytes and time, a link's target
    /// and a folder's mark. No link is followed.
    static func entries(_ root: URL) -> [String: String] {
        var found: [String: String] = [:]
        func walk(_ url: URL, _ path: String) {
            var st = stat()
            guard lstat(url.path, &st) == 0 else { return }
            switch st.st_mode & S_IFMT {
            case S_IFLNK:
                let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
                found[path] = "link \(target ?? "?")"
            case S_IFDIR:
                found[path] = "folder"
                for name in (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [] {
                    walk(url.appendingPathComponent(name), path + "/" + name)
                }
            default:
                let bytes = (try? Data(contentsOf: url)) ?? Data()
                found[path] = "file \(st.st_mtimespec.tv_sec) \(bytes.base64EncodedString())"
            }
        }
        walk(root, "")
        return found
    }

    // MARK: Stale temporary files

    @Test func aStaleTemporaryFileGoesFromEveryFolderAWriterOwns() throws {
        let t = try home()
        let now = second()
        // The token and launch folders keep their own rule and are swept by the same pass.
        let folders = Self.swept + [TokenPaths.folders, LaunchFiles.folders(label: "pool-a")]
        let codex = CodexFolder.folders(label: Self.label)
        let planted = try folders.map {
            // A write cut short, in a Codex account's folder one of the tool's config file.
            let cut = $0 == codex ? String(CodexFolder.configText.prefix(9)) : "{\"cut"
            return try plant(
                t, $0, ".tmp-0123456789abcdef", cut, written: now.addingTimeInterval(-3_600))
        }
        #expect(Self.pass(t.context, at: now) == 0)
        for file in planted { #expect(!exists(file), "\(file.path)") }
        #expect(exists(url(t, CodexFolder.folders(label: Self.label), CodexFolder.configName)))
    }

    @Test func aTemporaryFileGoesOnceItIsAMinuteOldAtTheTimeThePassJudgesBy() throws {
        #expect(Upkeep.temporaryInUseSeconds == 60)
        let limit = Upkeep.temporaryInUseSeconds
        let t = try home()
        let now = second()
        var young: [URL] = []
        var old: [URL] = []
        for folders in Self.swept {
            // One second short of the limit, at it, and one second past it.
            young.append(
                try plant(
                    t, folders, ".tmp-00000000000000a1", written: now.addingTimeInterval(1 - limit))
            )
            old.append(
                try plant(
                    t, folders, ".tmp-00000000000000a2", written: now.addingTimeInterval(-limit))
            )
            old.append(
                try plant(
                    t, folders, ".tmp-00000000000000a3", written: now.addingTimeInterval(-1 - limit)
                )
            )
        }
        #expect(Self.pass(t.context, at: now) == 0)
        for file in young { #expect(exists(file), "\(file.path)") }
        for file in old { #expect(!exists(file), "\(file.path)") }
        // Each pass reads the folders and its time again, so a second later the young ones go.
        Self.pass(t.context, at: now.addingTimeInterval(1))
        for file in young { #expect(!exists(file), "\(file.path)") }
    }

    @Test func theTemporaryFileOfAWriteInProgressStaysAndTheWriteFinishes() throws {
        let t = try home()
        let context = t.context
        for folders in Self.swept {
            // A name only this write gives: the hook is keyed by file name across the whole run.
            let name = "upkeep-\(UUID().uuidString.lowercased()).json"
            let seen = Seen()
            NoFollowWriter.beforeRename.set(name) {
                let before = Self.temporaries(context, folders)
                Self.pass(context, at: Date())
                seen.set(before: before, after: Self.temporaries(context, folders))
            }
            defer { NoFollowWriter.beforeRename.set(name, nil) }
            try NoFollowWriter(root: context.dataRoot).put(
                Data("{}".utf8), folders: folders, name: name)
            let both = try #require(seen.both, "\(folders)")
            #expect(both.before.count == 1 && both.after == both.before, "\(folders)")
            #expect(text(url(t, folders, name)) == "{}", "\(folders)")
            #expect(Self.temporaries(context, folders).isEmpty, "\(folders)")
        }
    }

    /// Runs passes whose clocks are an hour and 40 days on, by which the temporary files in
    /// `folders` are stale by age alone, and notes what was there before and after. The passes
    /// run on their own thread, and one that waits on a lock leaves nothing noted.
    static func passFarOn(_ context: ToolContext, _ folders: [String], _ seen: Seen) {
        let before = temporaries(context, folders)
        let ended = DispatchSemaphore(value: 0)
        onOwnThread {
            for ahead: TimeInterval in [3_600, 40 * 86_400] {
                pass(context, at: Date().addingTimeInterval(ahead))
            }
            ended.signal()
        }
        guard ended.wait(timeout: .now() + 20) == .success else { return }
        seen.set(before: before, after: temporaries(context, folders))
    }

    @Test func aWriteHeldFarPastAMinuteKeepsItsTemporaryFileAndThenFinishes() throws {
        let t = try home()
        let context = t.context
        let writer = NoFollowWriter(root: context.dataRoot)
        // The tool's config text, so in a Codex account's folder too only the lock keeps it.
        let body = Data(CodexFolder.configText.utf8)
        for folders in Self.swept {
            let name = "upkeep-\(UUID().uuidString.lowercased()).json"
            try writer.put(Data("old".utf8), folders: folders, name: name)
            // The write stalls at its first byte and again before its rename.
            let (atWrite, atRename) = (Seen(), Seen())
            NoFollowWriter.writeCall.seam.set(name) { fd, bytes, count in
                Self.passFarOn(context, folders, atWrite)
                return Darwin.write(fd, bytes, count)
            }
            NoFollowWriter.beforeRename.set(name) { Self.passFarOn(context, folders, atRename) }
            defer {
                NoFollowWriter.writeCall.seam.set(name, nil)
                NoFollowWriter.beforeRename.set(name, nil)
            }
            try writer.put(body, folders: folders, name: name)
            for seen in [atWrite, atRename] {
                let both = try #require(seen.both, "\(folders)")
                #expect(both.before.count == 1 && both.after == both.before, "\(folders)")
            }
            #expect(text(url(t, folders, name)) == CodexFolder.configText, "\(folders)")
            #expect(Self.temporaries(context, folders).isEmpty, "\(folders)")
        }
    }

    @Test func aTemporaryFileWhoseLockIsHeldStaysAtAnyAgeAndGoesOnceTheLockIsGone() throws {
        let t = try home()
        let now = second()
        var held: [(file: URL, fd: Int32)] = []
        for folders in Self.swept {
            let file = try plant(
                t, folders, ".tmp-00000000000000f1", written: now.addingTimeInterval(-40 * 86_400))
            // A handle of the test's holds the lock, as another process's write would.
            let (fd, error) = takeLock(file)
            #expect(fd >= 0, "\(folders): errno \(error)")
            held.append((file, fd))
        }
        // The pass waits on no lock, so it ends while the locks are still held.
        let context = t.context
        let ended = DispatchSemaphore(value: 0)
        onOwnThread {
            Self.pass(context, at: now)
            ended.signal()
        }
        let endedInTime = ended.wait(timeout: .now() + 20) == .success
        #expect(endedInTime)
        for (file, _) in held { #expect(exists(file), "\(file.path)") }
        // A process that ends drops its locks, as closing its handle does.
        for (_, fd) in held { close(fd) }
        if !endedInTime { _ = ended.wait(timeout: .now() + 20) }
        // A child another test is starting can hold a closed handle's lock for a moment.
        for (file, _) in held {
            let error = awaitFreeLock(file)
            #expect(error == 0, "\(file.path): errno \(error)")
        }
        Self.pass(context, at: now)
        for (file, _) in held { #expect(!exists(file), "\(file.path)") }
    }

    @Test func onAVolumeThatRefusesLocksAWriteStillFinishesAndLeavesNoFile() throws {
        let t = try home()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        for refusal in [ENOTSUP, EOPNOTSUPP] {
            let name = "upkeep-\(UUID().uuidString.lowercased()).json"
            // As such a volume does: the file is made, then the open fails on the lock.
            NoFollowWriter.lockedCreate.seam.set(name) { dir, temp, flags in
                let fd = openat(dir, temp, flags & ~O_EXLOCK, 0o600)
                if fd >= 0 { close(fd) }
                errno = refusal
                return -1
            }
            defer { NoFollowWriter.lockedCreate.seam.set(name, nil) }
            try writer.put(Data("new".utf8), folders: Layout.stateFolders, name: name)
            #expect(text(url(t, Layout.stateFolders, name)) == "new", "\(refusal)")
            #expect(Self.temporaries(t.context, Layout.stateFolders).isEmpty, "\(refusal)")
        }
    }

    @Test func inACodexFolderOnlyATemporaryFileHoldingTheStartOfTheToolsConfigGoes() throws {
        let t = try home()
        let now = second()
        let old = now.addingTimeInterval(-3_600)
        let codex = CodexFolder.folders(label: Self.label)
        let config = CodexFolder.configText
        let size = config.utf8.count
        // Its first byte, all but its last byte, and the whole of the config file the tool writes
        // there.
        let starts = [String(config.prefix(1)), String(config.dropLast()), config]
        // Nothing yet, which no byte shows to be the tool's, another program's file of the same
        // size, one that differs only in its last byte, one byte more, and a short one that is not
        // its start.
        let others = [
            "", String(repeating: "x", count: size), String(config.dropLast()) + "x",
            config + "x", "{\"cut",
        ]
        let cut = try starts.enumerated().map {
            try plant(t, codex, ".tmp-00000000000000b\($0.offset)", $0.element, written: old)
        }
        let kept = try others.enumerated().map {
            try plant(t, codex, ".tmp-00000000000000c\($0.offset)", $0.element, written: old)
        }
        // In a folder only the tool writes in, the bytes do not matter.
        let elsewhere = try others.enumerated().map {
            try plant(
                t, Layout.stateFolders, ".tmp-00000000000000c\($0.offset)", $0.element,
                written: old)
        }
        Self.pass(t.context, at: now)
        for file in cut + elsewhere { #expect(!exists(file), "\(file.path)") }
        for (file, body) in zip(kept, others) {
            #expect(exists(file) && text(file) == body, "\(file.path)")
        }
    }

    /// An empty file of the temporary name shape in a Codex account's folder stays: no byte shows
    /// it to be the tool's, so one that a write of the tool's left before its first byte stays
    /// for the person to delete. In a folder only the tool writes in, the same file goes.
    @Test func anEmptyTemporaryFileStaysWhereItsBytesMustBeTheTools() throws {
        let t = try home()
        let now = second()
        let old = now.addingTimeInterval(-120)
        let name = ".tmp-0123456789abcdef"
        let codex = CodexFolder.folders(label: Self.label)
        let kept = try plant(t, codex, name, "", written: old)
        let gone = try plant(t, Layout.stateFolders, name, "", written: old)
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let config = Data(CodexFolder.configText.utf8)
        #expect(
            try !writer.removeStaleTemporary(
                folders: codex, name: name, staleAt: now, startOf: config))
        Self.pass(t.context, at: now)
        #expect(exists(kept) && text(kept) == "")
        #expect(!exists(gone))
    }

    // MARK: The clock

    @Test func aClockThatMovedForwardAgesNoTemporaryFileAndOneThatMovedBackKeepsALaterOne() throws {
        let t = try home()
        let now = second()
        let moved = now.addingTimeInterval(40 * 86_400)
        // Written at the newest time the tool recorded, so only the clock that moved ages them.
        let fresh = try Self.swept.map { try plant(t, $0, ".tmp-00000000000000c1", written: now) }
        Self.pass(t.context, at: moved, recorded: now)
        for file in fresh { #expect(exists(file), "\(file.path)") }
        // Once the tool records a time a minute after they were written, a pass takes them.
        Self.pass(t.context, at: moved, recorded: now.addingTimeInterval(60))
        for file in fresh { #expect(!exists(file), "\(file.path)") }
        // A clock that moved back is used as it is: one dated ahead of it stays until a minute
        // past its own time.
        let ahead = now.addingTimeInterval(3_600)
        let later = try Self.swept.map { try plant(t, $0, ".tmp-00000000000000c2", written: ahead) }
        Self.pass(t.context, at: now)
        Self.pass(t.context, at: ahead.addingTimeInterval(59))
        for file in later { #expect(exists(file), "\(file.path)") }
        Self.pass(t.context, at: ahead.addingTimeInterval(60))
        for file in later { #expect(!exists(file), "\(file.path)") }
    }

    @Test func theAgeCountsSecondsAcrossMidnightAndADaylightChangeInAnyZone() throws {
        // Half a minute before each turn of a wall clock: daylight time ending (the clock goes
        // back an hour) and starting (it skips one), and midnight in zones east of UTC, one of
        // them 45 minutes off the hour. No zone of the process changes.
        let turns: [(zone: String, year: Int, month: Int, day: Int, hour: Int)] = [
            ("America/Los_Angeles", 2026, 11, 1, 1), ("America/Los_Angeles", 2026, 3, 8, 1),
            ("Asia/Kolkata", 2026, 12, 14, 23), ("Pacific/Chatham", 2026, 12, 31, 23),
        ]
        for turn in turns {
            let zone = try #require(TimeZone(identifier: turn.zone))
            let written = try #require(
                Calendar(identifier: .gregorian).date(
                    from: DateComponents(
                        timeZone: zone, year: turn.year, month: turn.month, day: turn.day,
                        hour: turn.hour, minute: 59, second: 30)))
            for (after, gone) in [(59.0, false), (60.0, true)] {
                let t = try home()
                let file = try plant(
                    t, Layout.stateFolders, ".tmp-00000000000000e1", written: written)
                Self.pass(t.context, at: written.addingTimeInterval(after))
                #expect(exists(file) == !gone, "\(turn.zone) \(turn.month)/\(turn.day) +\(after)")
            }
        }
    }

    @Test func theAgeCountsTheFractionOfASecondTheFileTimeKeeps() throws {
        let limit = Upkeep.temporaryInUseSeconds
        let t = try home()
        let now = second()
        // Half a second short of the limit, at it, and half a second past it: read to the whole
        // second, the first would count as a minute old.
        let ages = [
            (".tmp-00000000000000a5", limit - 0.5), (".tmp-00000000000000a6", limit),
            (".tmp-00000000000000a7", limit + 0.5),
        ]
        var planted: [(file: URL, gone: Bool)] = []
        for folders in Self.swept {
            for (name, age) in ages {
                let file = try plant(t, folders, name, written: now)
                let written = now.timeIntervalSince1970 - age
                let whole = Int(written.rounded(.down))
                let micro = Int32(((written - Double(whole)) * 1_000_000).rounded())
                let times = [
                    timeval(tv_sec: whole, tv_usec: micro), timeval(tv_sec: whole, tv_usec: micro),
                ]
                #expect(lutimes(file.path, times) == 0, "\(file.path)")
                planted.append((file, age >= limit))
            }
        }
        Self.pass(t.context, at: now)
        for (file, gone) in planted { #expect(exists(file) == !gone, "\(file.path)") }
    }

    // MARK: Damaged-event copies and config backups

    @Test func aPassKeepsTheNewestCopiesAndBackupsAndDeletesTheRest() throws {
        #expect(Upkeep.copiesKept == 5)
        let keep = Upkeep.copiesKept
        // One fewer than it keeps, as many, one more and three more.
        for count in [keep - 1, keep, keep + 1, keep + 3] {
            let t = try TestHome()
            let now = second()
            var damaged: [URL] = []
            var backups: [URL] = []
            // Oldest first, a minute apart, named as their writers name them.
            for index in 0..<count {
                let written = now.addingTimeInterval(Double(index - count) * 60)
                let copy = EventLog.setAsideName(
                    stamp: Int(written.timeIntervalSince1970), tag: [0x0d, UInt8(index)])
                damaged.append(try plant(t, Layout.stateFolders, copy, "x", written: written))
                let backup =
                    index == 0 ? "config-2026-11-13.json" : "config-2026-11-13-\(index + 1).json"
                backups.append(try plant(t, Layout.backupsFolders, backup, "{}", written: written))
            }
            #expect(Self.pass(t.context, at: now) == 0)
            let gone = max(0, count - keep)
            for file in damaged.prefix(gone) + backups.prefix(gone) {
                #expect(!exists(file), "\(count): \(file.lastPathComponent)")
            }
            for file in damaged.dropFirst(gone) + backups.dropFirst(gone) {
                #expect(exists(file), "\(count): \(file.lastPathComponent)")
            }
        }
    }

    @Test func newestIsByTheTimeEachWasWrittenWhateverItsNameSays() throws {
        let t = try TestHome()
        let now = second()
        // A backup's day is the local one where it was made, so a person who moves between UTC+14
        // and UTC-11 gets a later backup with an earlier day; the writer numbers a day's second
        // backup and on. An hour apart, oldest first.
        let zones = ["Pacific/Kiritimati", "Pacific/Pago_Pago"]
        let start = now.addingTimeInterval(-7 * 3_600)
        var perDay: [String: Int] = [:]
        var backups: [URL] = []
        for index in 0..<7 {
            let written = start.addingTimeInterval(Double(index) * 3_600)
            let zone: TimeZone = try #require(TimeZone(identifier: zones[index % 2]))
            let formatter = ConfigStore.backupDayFormatter()
            formatter.timeZone = zone
            let day = formatter.string(from: written)
            let number = (perDay[day] ?? 0) + 1
            perDay[day] = number
            let name = ConfigStore.backupName(written, number: number, formatter: formatter)
            backups.append(try plant(t, Layout.backupsFolders, name, "{}", written: written))
        }
        // Copies set aside while the clock was off carry seconds that fall as they are written.
        var damaged: [URL] = []
        for index in 0..<7 {
            let name = EventLog.setAsideName(
                stamp: 1_800_000_000 - index * 1_000, tag: [0x0c, UInt8(index)])
            let written = start.addingTimeInterval(Double(index) * 3_600)
            damaged.append(try plant(t, Layout.stateFolders, name, "x", written: written))
        }
        Self.pass(t.context, at: now)
        for file in backups.prefix(2) + damaged.prefix(2) {
            #expect(!exists(file), "\(file.lastPathComponent)")
        }
        for file in backups.dropFirst(2) + damaged.dropFirst(2) {
            #expect(exists(file), "\(file.lastPathComponent)")
        }
    }

    @Test func withinOneSecondTheNameItsWriterGivesLaterIsTheNewer() throws {
        let t = try TestHome()
        let now = second()
        // Eleven backups of one day in one second: the first has no number, then 2 to 11.
        let backups = try
            (["config-2026-11-13.json"] + (2...11).map { "config-2026-11-13-\($0).json" })
            .map { try plant(t, Layout.backupsFolders, $0, "{}", written: now) }
        // Eleven copies whose seconds cross from two digits to three.
        let damaged = try (95...105).map {
            try plant(
                t, Layout.stateFolders, EventLog.setAsideName(stamp: $0, tag: [0x0b, 0x00]), "x",
                written: now)
        }
        Self.pass(t.context, at: now)
        for file in backups.prefix(6) + damaged.prefix(6) {
            #expect(!exists(file), "\(file.lastPathComponent)")
        }
        for file in backups.suffix(5) + damaged.suffix(5) {
            #expect(exists(file), "\(file.lastPathComponent)")
        }
    }

    @Test func theCopiesTheRealWritersMakeArePrunedToTheNewest() throws {
        let t = try TestHome()
        let keep = Upkeep.copiesKept
        let account = Account(label: "pool-a", kind: Kind.token, role: Role.pool)
        let store = ConfigStore(context: t.context)
        try store.save(Config(accounts: [account]))
        let day = ConfigStore.backupDayFormatter().string(from: Date())
        for _ in 0..<(keep + 2) { try store.save(Config(accounts: [account]), backup: true) }
        let log = EventLog(context: t.context)
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let draft = EventDraft(
            label: "pool-a", accountKey: "k-pool-a", type: EventType.limited, code: nil,
            window: "weekly", resetsAt: nil, notBefore: nil, text: "Limited.")
        let base = Int(Date().timeIntervalSince1970)
        for index in 0..<(keep + 2) {
            // A line in the middle that does not parse sets the record aside.
            try writer.put(
                Data("garbage\n{}\n".utf8), folders: Layout.stateFolders, name: EventLog.fileName)
            try log.append([draft], now: Date(timeIntervalSince1970: Double(base + index)))
        }
        Self.pass(t.context, at: Date())
        let backups = try writer.listNames(folders: Layout.backupsFolders)
        let damaged = try writer.listNames(folders: Layout.stateFolders).filter(
            EventLog.isSetAsideName)
        #expect(backups.count == keep && backups.allSatisfy(ConfigStore.isBackupName))
        // The ones written last stay.
        #expect(
            Set(damaged.map { $0.split(separator: "-")[2] })
                == Set((2..<(keep + 2)).map { Substring(String(base + $0)) }))
        if ConfigStore.backupDayFormatter().string(from: Date()) == day {
            #expect(Set(backups) == Set((3...(keep + 2)).map { "config-\(day)-\($0).json" }))
        }
    }

    // MARK: Nothing else

    @Test func aPassTouchesNothingButTheWritersOwnNamesAndFollowsNoLink() throws {
        let t = try home()
        let now = second()
        let old = now.addingTimeInterval(-86_400)
        let outside = t.home.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let target = outside.appendingPathComponent("target.json")
        try Data("{}".utf8).write(to: target)
        date(target, old)
        // Names without the writer's exact shape, a vendor's own names, and a name as long as a
        // name can be.
        let names = [
            ".tmp-0123456789ABCDEF", ".tmp-0123456789abcde", ".tmp-0123456789abcdef0",
            "tmp-0123456789abcdef", ".tmp_0123456789abcdef", ".tmpA1b2C3",
            ".tmp-0123456789abcdef.json", ".tmp-" + String(repeating: "a", count: 250),
            CredentialDenylist.codexSignIn, CredentialDenylist.claudeSignIn, "history.jsonl",
        ]
        for folders in Self.swept + [TokenPaths.folders, LaunchFiles.folders(label: "pool-a")] {
            for name in names { try plant(t, folders, name, "kept", written: old) }
            // A link and a folder named like the writer's temporary file.
            let link = url(t, folders, ".tmp-00000000000000d1")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
            date(link, old)
            try plant(t, folders + [".tmp-00000000000000d2"], "inner.json", "kept", written: old)
            date(url(t, folders, ".tmp-00000000000000d2"), old)
        }
        // As many copies and backups as a pass keeps, then links and a folder under their names,
        // dated later, which would push them out if they counted.
        for index in 0..<Upkeep.copiesKept {
            let copy = EventLog.setAsideName(stamp: 1_800_000_000 + index, tag: [0x0e, 0x00])
            try plant(t, Layout.stateFolders, copy, "kept", written: old)
            try plant(
                t, Layout.backupsFolders, "config-2026-11-1\(index).json", "kept", written: old)
        }
        for index in 0..<3 {
            let copy = url(
                t, Layout.stateFolders,
                EventLog.setAsideName(stamp: 1_900_000_000 + index, tag: [0x0e, 0x01]))
            let backup = url(t, Layout.backupsFolders, "config-2026-12-0\(index + 1).json")
            for link in [copy, backup] {
                try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
                date(link, now)
            }
        }
        let copyFolder = EventLog.setAsideName(stamp: 1_900_000_009, tag: [0x0e, 0x02])
        try plant(t, Layout.stateFolders + [copyFolder], "inner.json", "kept", written: now)
        try plant(t, Layout.backupsFolders + ["config-2026-12-09.json"], "x", "kept", written: now)
        // More copies and backups than a pass keeps, in folders their writers never use.
        for index in 0..<(Upkeep.copiesKept + 2) {
            try plant(t, Layout.readingsFolders, "config-2026-11-1\(index).json", written: old)
            let copy = EventLog.setAsideName(stamp: 1_800_000_100 + index, tag: [0x0e, 0x03])
            try plant(t, Layout.logsFolders, copy, written: old)
        }
        // A stale temporary file of the writer's shape where the pass never looks: the vendors'
        // own folders, a folder account's, a probe's, a folder inside a Codex account's, one whose
        // name is not a label, and the folders above the label folders.
        let stale = ".tmp-0123456789abcdef"
        for vendor in [".codex", ".claude", ".gemini"] {
            let folder = t.home.appendingPathComponent(vendor)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appendingPathComponent(stale))
            date(folder.appendingPathComponent(stale), old)
        }
        let engines = [CodexFolder.enginesFolderName, Engine.codex]
        for folders in [
            FolderPaths.folders(label: "spare"), Layout.probeFolders + ["p-0123456789abcdef"],
            CodexFolder.folders(label: Self.label) + ["sessions"], engines + ["Not_A_Label"],
            [CodexFolder.enginesFolderName], engines, [LaunchFiles.folder],
        ] {
            try plant(t, folders, stale, written: old)
        }
        let before = Self.entries(t.home)
        #expect(Self.pass(t.context, at: now) == 0)
        #expect(Self.entries(t.home) == before)
    }

    @Test func aNameWithAnotherHardLinkIsNeitherCountedNorDeleted() throws {
        let t = try home()
        let now = second()
        let old = now.addingTimeInterval(-86_400)
        let outside = t.home.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        // Makes `name` in `folders` a second name of a new file outside, dated `written`.
        func linked(_ folders: [String], _ name: String, _ body: String, written: Date) throws {
            let target = outside.appendingPathComponent(UUID().uuidString)
            try Data(body.utf8).write(to: target)
            try NoFollowWriter(root: t.context.dataRoot).prepare(folders: folders)
            try FileManager.default.linkItem(at: target, to: url(t, folders, name))
            date(target, written)
        }
        // A stale temporary file in every folder of the pass, holding the start of the tool's
        // config, so only its other name keeps it.
        let start = String(CodexFolder.configText.prefix(4))
        for folders in Self.swept {
            try linked(folders, ".tmp-00000000000000a8", start, written: old)
        }
        // As many copies and backups as a pass keeps, then a second name of each kind dated before
        // them, which would go if it counted, and one dated after, which would push one out.
        for index in 0..<Upkeep.copiesKept {
            let written = old.addingTimeInterval(Double(index) * 60)
            let copy = EventLog.setAsideName(stamp: 1_800_000_000 + index, tag: [0x0a, 0x00])
            try plant(t, Layout.stateFolders, copy, "kept", written: written)
            try plant(
                t, Layout.backupsFolders, "config-2026-11-1\(index).json", "kept", written: written)
        }
        for (index, written) in [old.addingTimeInterval(-3_600), now].enumerated() {
            let copy = EventLog.setAsideName(stamp: 1_900_000_000 + index, tag: [0x0a, 0x01])
            try linked(Layout.stateFolders, copy, "kept", written: written)
            try linked(
                Layout.backupsFolders, "config-2026-12-0\(index + 1).json", "kept", written: written
            )
        }
        let before = Self.entries(t.home)
        Self.pass(t.context, at: now)
        #expect(Self.entries(t.home) == before)
    }

    @Test func aFolderOfThePassThatIsALinkIsNeitherOpenedNorFollowed() throws {
        let engines = [CodexFolder.enginesFolderName]
        let places = Self.swept.filter { !$0.isEmpty } + [engines, engines + [Engine.codex]]
        for folders in places {
            let t = try TestHome()
            let now = second()
            // Elsewhere, what a pass deletes in a folder of the tool's: a stale temporary file and
            // more copies and backups than it keeps, also where the Codex account's folder would
            // be through a link in place of `engines` or `engines/codex`.
            let outside = t.home.appendingPathComponent("outside")
            var made = [".tmp-0123456789abcdef"]
            for index in 0..<(Upkeep.copiesKept + 2) {
                made.append("config-2026-11-1\(index).json")
                made.append(EventLog.setAsideName(stamp: 1_800_000_000 + index, tag: [0x0f, 0x00]))
            }
            let below = [Engine.codex + "/" + Self.label, Self.label]
            for inner in [outside] + below.map({ outside.appendingPathComponent($0) }) {
                try FileManager.default.createDirectory(
                    at: inner, withIntermediateDirectories: true)
                for name in made {
                    try Data().write(to: inner.appendingPathComponent(name))
                    date(inner.appendingPathComponent(name), now.addingTimeInterval(-86_400))
                }
            }
            let parent = Array(folders.dropLast())
            try NoFollowWriter(root: t.context.dataRoot).prepare(folders: parent)
            try FileManager.default.createSymbolicLink(
                at: url(t, parent, try #require(folders.last)), withDestinationURL: outside)
            let before = Self.entries(t.home)
            Self.pass(t.context, at: now)
            #expect(Self.entries(t.home) == before, "\(folders)")
        }
    }

    // MARK: Bounds

    @Test func onePassOverThousandsOfEntriesEndsWithinItsBound() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.prepare(folders: Layout.stateFolders)
        try writer.prepare(folders: Layout.backupsFolders)
        // A folder no pass looks at, for the unit below.
        let other = ["other"]
        try writer.prepare(folders: other)
        let state = url(t, [], Layout.stateFolders[0])
        let backups = url(t, [], Layout.backupsFolders[0])
        // Six thousand names, about 170,000 characters in all.
        let count = 2_000
        for index in 0..<count {
            let temporary = ".tmp-" + String(format: "%016x", index)
            let copy = EventLog.setAsideName(
                stamp: 1_800_000_000 + index, tag: [UInt8(index & 0xff), UInt8(index >> 8)])
            try Data().write(to: state.appendingPathComponent(temporary))
            try Data().write(to: state.appendingPathComponent(copy))
            try Data().write(
                to: backups.appendingPathComponent("config-2026-11-13-\(index + 2).json"))
            try Data().write(to: url(t, other, temporary))
        }
        // The unit, a hundred listings of a folder on this thread just before and after, scales
        // the bound to the speed of the Mac. A pass takes under four units, and one that lists
        // the folder again for each temporary file more than thirty.
        func listings() -> Double {
            MenuEnginesTests.threadSeconds {
                for _ in 0..<100 { _ = try? writer.listNames(folders: other) }
            }
        }
        let before = listings()
        // An hour on, every temporary file is stale.
        let took = MenuEnginesTests.threadSeconds {
            Self.pass(t.context, at: Date().addingTimeInterval(3_600))
        }
        let unit = max(before, listings())
        #expect(took < min(10, 10 * unit), "\(took) s against \(unit) s for 100 listings")
        #expect(Self.temporaries(t.context, Layout.stateFolders).isEmpty)
        let copies = try writer.listNames(folders: Layout.stateFolders).filter(
            EventLog.isSetAsideName)
        #expect(copies.count == Upkeep.copiesKept)
        #expect(try writer.listNames(folders: Layout.backupsFolders).count == Upkeep.copiesKept)
    }
}
