import Foundation
import Testing

@testable import Core

/// The pick log and the tool log each keep one older copy: a line that would take a log past
/// 1 MiB first moves it to `<name>.1`, replacing the copy there, under the lock that orders that
/// log's writers. A link at either name is never followed, moved or replaced, an append outside
/// the lock never moves a log, and a writer or a crash during a move loses no earlier line.
@Suite struct LogRotationTests {
    static let time = ISO8601DateFormatter().date(from: "2026-11-09T21:10:00Z") ?? Date()
    static let cap = NoFollowWriter.logCap

    /// One of the two logs, written by its own writer under its own lock.
    enum Log: String, CaseIterable, Sendable {
        case picks, tool

        var folders: [String] { self == .picks ? Layout.stateFolders : Layout.logsFolders }
        var name: String { self == .picks ? Layout.picksLogName : Layout.logName }
        var copy: String { NoFollowWriter.olderCopy(of: name) }

        /// How many bytes `write` adds for `text`: a pick line at `time`, or a stamped log line.
        func size(_ text: String) -> Int {
            switch self {
            case .picks:
                return "2026-11-09T21:10:00Z default pool-a l-0a0b0c0d \(text)\n".utf8.count
            case .tool: return "2026-11-09T21:10:00Z \(text)\n".utf8.count
            }
        }

        /// Adds `text` as the log's own writer does, holding the lock that orders its writers.
        func write(_ text: String, _ t: TestHome) throws {
            let writer = NoFollowWriter(root: t.context.dataRoot)
            let lockName = self == .picks ? Layout.pickLockName : StatusBuilder.lockName
            let lock = try #require(
                try writer.acquireLock(folders: Layout.locksFolders, name: lockName, wait: 5))
            defer { lock.release() }
            switch self {
            case .picks:
                PickService(context: t.context).logPick(
                    time: LogRotationTests.time, model: "default", label: "pool-a",
                    leaseId: "l-0a0b0c0d", reason: text, writer: writer)
            case .tool:
                StatusBuilder.log(t.context, text, held: lock)
            }
        }
    }

    /// What a planted entry is and where it sits.
    enum Planted: String, CaseIterable, Sendable {
        case linkAtCopy, hardLinkAtCopy, linkAtLog, hardLinkAtLog
    }

    /// Numbered lines of `size` bytes in all, the last one padded.
    static func filler(_ size: Int) -> Data {
        var text = ""
        var n = 0
        while size - text.utf8.count > 24 {
            n += 1
            let digits = String(n)
            text +=
                "fill " + String(repeating: "0", count: max(0, 6 - digits.count)) + digits
                + "\n"
        }
        var data = Data(text.utf8)
        let rest = size - data.count
        if rest > 0 { data += Data(repeating: 0x2E, count: rest - 1) + Data([0x0A]) }
        return data
    }

    func writer(_ t: TestHome) -> NoFollowWriter { NoFollowWriter(root: t.context.dataRoot) }

    func url(_ t: TestHome, _ folders: [String], _ name: String) -> URL {
        (folders + [name]).reduce(t.context.dataRoot) { $0.appendingPathComponent($1) }
    }

    func read(_ t: TestHome, _ folders: [String], _ name: String) throws -> Data {
        try Data(contentsOf: url(t, folders, name))
    }

    func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    func attribute(_ url: URL, _ key: FileAttributeKey) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[key] as? Int
    }

    func chmodRun(_ arguments: [String]) throws -> Int32 {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/chmod")
        task.arguments = arguments
        try task.run()
        task.waitUntilExit()
        return task.terminationStatus
    }

    /// A name no other test uses, so a seam set on it fires only here.
    func ownName() -> String { "t-\(Paths.randomHex(8)).log" }

    // MARK: Past the cap, one copy

    @Test(arguments: Log.allCases)
    func aLogMovesToItsCopyOnlyPastTheCapAndTheCopyKeepsTheEarlierLinesInOrder(_ log: Log)
        throws
    {
        #expect(Self.cap == 1_048_576)
        let t = try TestHome()
        let filler = Self.filler(Self.cap - log.size("first"))
        try writer(t).append(filler, folders: log.folders, name: log.name)
        // The line that brings the log to the cap exactly leaves it where it is.
        try log.write("first", t)
        #expect(try read(t, log.folders, log.name).count == Self.cap)
        #expect(!exists(url(t, log.folders, log.copy)))
        // The next one would take it past, so the log moves to its copy first.
        try log.write("second", t)
        let copy = try read(t, log.folders, log.copy)
        #expect(copy.count == Self.cap && copy.prefix(filler.count) == filler)
        #expect(
            String(decoding: copy.suffix(log.size("first")), as: UTF8.self).hasSuffix(" first\n"))
        let live = try read(t, log.folders, log.name)
        #expect(live.count == log.size("second") && live.count <= Self.cap)
        #expect(String(decoding: live, as: UTF8.self).hasSuffix(" second\n"))
        for name in [log.name, log.copy] {
            let file = url(t, log.folders, name)
            #expect(attribute(file, .posixPermissions) == 0o600, "\(name)")
            #expect(!AccessList.hasList(path: file.path), "\(name)")
        }
        // Full again, the log replaces the copy: one copy, holding the lines just before.
        try writer(t).append(
            Self.filler(Self.cap - live.count), folders: log.folders, name: log.name)
        let before = try read(t, log.folders, log.name)
        try log.write("third", t)
        #expect(try read(t, log.folders, log.copy) == before)
        #expect(try read(t, log.folders, log.name).count == log.size("third"))
        let names = try FileManager.default.contentsOfDirectory(
            atPath: url(t, log.folders, log.name).deletingLastPathComponent().path)
        #expect(names.filter { $0.hasPrefix(log.name) }.sorted() == [log.name, log.copy])
    }

    @Test(arguments: [(-1, false), (0, false), (1, true)])
    func aLineMovesTheLogOnlyWhenItWouldTakeItPastTheCap(over: Int, moves: Bool) throws {
        let t = try TestHome()
        let name = ownName()
        let line = Data("0123456789\n".utf8)
        let start = Self.filler(64 - line.count + over)
        try writer(t).append(start, folders: Layout.logsFolders, name: name)
        let moved = try writer(t).rotate(
            folders: Layout.logsFolders, name: name, adding: line.count, cap: 64)
        #expect(moved == moves)
        try writer(t).append(line, folders: Layout.logsFolders, name: name)
        let copy = url(t, Layout.logsFolders, NoFollowWriter.olderCopy(of: name))
        #expect(exists(copy) == moves)
        let live = try read(t, Layout.logsFolders, name)
        #expect(live == (moves ? line : start + line))
    }

    @Test func anEmptyLogNeverMovesEvenForALineLongerThanTheCap() throws {
        let t = try TestHome()
        let name = ownName()
        let line = Data(repeating: 0x2E, count: 80) + Data([0x0A])
        try writer(t).append(Data(), folders: Layout.logsFolders, name: name)
        try writer(t).appendRotating(line, folders: Layout.logsFolders, name: name, cap: 64)
        #expect(!exists(url(t, Layout.logsFolders, NoFollowWriter.olderCopy(of: name))))
        #expect(try read(t, Layout.logsFolders, name) == line)
    }

    // MARK: Links

    @Test(arguments: Log.allCases, Planted.allCases)
    func aLinkAtEitherNameIsNeverFollowedMovedOrReplaced(_ log: Log, _ planted: Planted) throws {
        let t = try TestHome()
        let full = Self.filler(Self.cap)
        // What a link at the log's own name reaches is full, so only the checks keep it in place.
        let outsideBytes =
            [.linkAtLog, .hardLinkAtLog].contains(planted) ? full : Data("outside\n".utf8)
        let outside = t.home.appendingPathComponent("outside.txt")
        try outsideBytes.write(to: outside)
        let live = url(t, log.folders, log.name)
        let copy = url(t, log.folders, log.copy)
        switch planted {
        case .linkAtCopy, .hardLinkAtCopy:
            try writer(t).append(full, folders: log.folders, name: log.name)
            if planted == .linkAtCopy {
                try FileManager.default.createSymbolicLink(at: copy, withDestinationURL: outside)
            } else {
                try FileManager.default.linkItem(at: outside, to: copy)
            }
        case .linkAtLog, .hardLinkAtLog:
            try writer(t).prepare(folders: log.folders)
            if planted == .linkAtLog {
                try FileManager.default.createSymbolicLink(at: live, withDestinationURL: outside)
            } else {
                try FileManager.default.linkItem(at: outside, to: live)
            }
        }
        let inode = attribute(outside, .systemFileNumber)
        try log.write("line", t)
        #expect(try Data(contentsOf: outside) == outsideBytes)
        #expect(attribute(outside, .systemFileNumber) == inode)
        switch planted {
        case .linkAtCopy, .hardLinkAtCopy:
            // The move is skipped and the line lands in the log.
            let text = try read(t, log.folders, log.name)
            #expect(text.count == full.count + log.size("line") && text.prefix(full.count) == full)
            if planted == .linkAtCopy {
                #expect(isLink(copy))
                #expect(
                    try FileManager.default.destinationOfSymbolicLink(atPath: copy.path)
                        == outside.path)
            } else {
                #expect(attribute(copy, .systemFileNumber) == inode)
                #expect(attribute(outside, .referenceCount) == 2)
            }
        case .linkAtLog, .hardLinkAtLog:
            // Nothing moves, and the append refuses the log as it always did.
            #expect(!exists(copy))
            #expect(
                planted == .linkAtLog ? isLink(live) : attribute(live, .systemFileNumber) == inode)
        }
    }

    @Test func aLinkAtTheLogsNameIsNeverMovedWhateverItsOwnSize() throws {
        // A link's own size is the length of the path it holds, past this cap.
        let t = try TestHome()
        let name = ownName()
        let outside = t.home.appendingPathComponent("outside.txt")
        try Data("outside\n".utf8).write(to: outside)
        try writer(t).prepare(folders: Layout.logsFolders)
        let live = url(t, Layout.logsFolders, name)
        try FileManager.default.createSymbolicLink(at: live, withDestinationURL: outside)
        let moved = try writer(t).rotate(
            folders: Layout.logsFolders, name: name, adding: 1, cap: 1)
        #expect(!moved && isLink(live))
        #expect(!exists(url(t, Layout.logsFolders, NoFollowWriter.olderCopy(of: name))))
        #expect(try Data(contentsOf: outside) == Data("outside\n".utf8))
    }

    @Test(arguments: Log.allCases)
    func theCopyGetsTheModeAndListEveryAppendGivesBeforeItMoves(_ log: Log) throws {
        let t = try TestHome()
        defer { _ = try? chmodRun(["-R", "-N", t.home.path]) }
        try writer(t).append(Self.filler(Self.cap), folders: log.folders, name: log.name)
        let live = url(t, log.folders, log.name)
        #expect(try chmodRun(["644", live.path]) == 0)
        #expect(try chmodRun(["+a", "everyone allow read", live.path]) == 0)
        try #require(AccessList.letsOthersIn(path: live.path))
        try log.write("line", t)
        for file in [live, url(t, log.folders, log.copy)] {
            #expect(attribute(file, .posixPermissions) == 0o600, "\(file.lastPathComponent)")
            #expect(!AccessList.hasList(path: file.path), "\(file.lastPathComponent)")
        }
    }

    // MARK: Only under the lock

    @Test func aToolLogLineOutsideTheHistoryLockNeverMovesTheLog() throws {
        let t = try TestHome()
        // A rebuild takes no lock and logs nothing before setup has run.
        try ConfigStore(context: t.context).save(Config(accounts: []))
        let folders = Layout.logsFolders
        let copy = url(t, folders, NoFollowWriter.olderCopy(of: Layout.logName))
        try writer(t).append(Self.filler(Self.cap), folders: folders, name: Layout.logName)
        // A plain line, as every writer that does not hold the lock adds one.
        StatusBuilder.log(t.context, "plain")
        // A rebuild that finds the history lock held logs that it skipped.
        let held = try #require(
            try writer(t).acquireLock(
                folders: Layout.locksFolders, name: StatusBuilder.lockName, wait: 5))
        #expect(try StatusBuilder.rebuild(context: t.context, lockWait: 0) == nil)
        held.release()
        // A rebuild that fails logs it once it let the lock go: the config cannot be read.
        try Data("{".utf8).write(
            to: t.context.dataRoot.appendingPathComponent(ConfigStore.fileName))
        #expect(StatusBuilder.rebuildOutcome(context: t.context) == .failed)
        #expect(!exists(copy))
        let text = String(decoding: try read(t, folders, Layout.logName), as: UTF8.self)
        #expect(text.utf8.count > Self.cap)
        for line in [" plain\n", "status rebuild skipped", "status rebuild failed"] {
            #expect(text.contains(line), "\(line)")
        }
        // A rebuild that holds the lock moves the full log before its first line.
        try ConfigStore(context: t.context).save(Config(accounts: []))
        try writer(t).put(
            Data("not json\n".utf8), folders: Layout.stateFolders, name: StatusBuilder.currentName)
        try StatusBuilder.rebuild(context: t.context)
        #expect(try read(t, folders, NoFollowWriter.olderCopy(of: Layout.logName)).count > Self.cap)
        let after = String(decoding: try read(t, folders, Layout.logName), as: UTF8.self)
        #expect(after.contains("state/current.json did not parse"))
        #expect(after.utf8.count <= Self.cap)
    }

    /// Lines written without the history lock can take the tool log past the cap; the next
    /// rebuild that loads the config moves it, though it logs no line, and one at the cap stays.
    @Test(arguments: [(-1, false), (0, false), (1, true)])
    func aRebuildMovesAToolLogThatLinesWithoutTheLockTookPastTheCap(over: Int, moves: Bool)
        throws
    {
        let t = try TestHome()
        let folders = Layout.logsFolders
        try ConfigStore(context: t.context).save(Config(accounts: []))
        let plain = Self.filler(Self.cap + over)
        try writer(t).append(plain, folders: folders, name: Layout.logName)
        #expect(try StatusBuilder.rebuild(context: t.context) != nil)
        let copy = url(t, folders, NoFollowWriter.olderCopy(of: Layout.logName))
        #expect(exists(copy) == moves)
        if moves {
            #expect(try Data(contentsOf: copy) == plain)
            #expect(!exists(url(t, folders, Layout.logName)))
        } else {
            #expect(try read(t, folders, Layout.logName) == plain)
        }
    }

    // MARK: A writer or a crash during the move

    @Test func aWriterThatAppendsWhileTheLogMovesLosesNoLine() throws {
        let t = try TestHome()
        let w = writer(t)
        let folders = Layout.logsFolders
        let name = ownName()
        let start = Data("one\ntwo\n".utf8)
        try w.append(start, folders: folders, name: name)
        // One writer opened the log before the move and writes after it.
        let opened = Box<FileHandle>()
        opened.value = try FileHandle(forWritingTo: url(t, folders, name))
        defer { try? opened.value?.close() }
        NoFollowWriter.beforeLogMove.set(name) {
            try w.append(Data("before\n".utf8), folders: folders, name: name)
        }
        NoFollowWriter.afterLogMove.set(name) {
            let handle = try #require(opened.value)
            _ = try handle.seekToEnd()
            try handle.write(contentsOf: Data("held\n".utf8))
            try w.append(Data("after\n".utf8), folders: folders, name: name)
        }
        defer {
            NoFollowWriter.beforeLogMove.set(name, nil)
            NoFollowWriter.afterLogMove.set(name, nil)
        }
        try w.appendRotating(Data("three\n".utf8), folders: folders, name: name, cap: start.count)
        let copy = try read(t, folders, NoFollowWriter.olderCopy(of: name))
        #expect(String(decoding: copy, as: UTF8.self) == "one\ntwo\nbefore\nheld\n")
        let live = try read(t, folders, name)
        #expect(String(decoding: live, as: UTF8.self) == "after\nthree\n")
    }

    /// Writers that append without the lock race one move in each round, at a small cap, as a
    /// rebuild's skip and failure lines race a line written under the lock: no append fails, and
    /// every line lands once, whole, in the log or its copy.
    @Test func appendersRacingAMoveInEachRoundLoseNoLine() throws {
        let rounds = 30
        let writers = 6
        let lines = 40
        let cap = 4096
        let t = try TestHome()
        let w = writer(t)
        let folders = Layout.logsFolders
        let found = Box<[String]>()
        found.value = []
        let foundLock = NSLock()
        @Sendable func note(_ text: String) {
            foundLock.lock()
            found.value?.append(text)
            foundLock.unlock()
        }
        var missingInAll = 0
        var roundsMissing = 0
        for round in 0..<rounds {
            let name = ownName()
            var start = ""
            var count = 0
            while start.utf8.count < cap - 40 {
                count += 1
                start += "start-\(count)\n"
            }
            try w.append(Data(start.utf8), folders: folders, name: name)
            // Longer than the room left, so this line moves the log once, whenever it comes.
            let moving = "moving-\(round)-" + String(repeating: "m", count: 64)
            let group = DispatchGroup()
            for i in 0..<writers {
                group.enter()
                onOwnThread {
                    for j in 0..<lines {
                        do {
                            try w.append(Data("w\(i)-\(j)\n".utf8), folders: folders, name: name)
                        } catch {
                            note("round \(round): w\(i)-\(j) threw")
                        }
                    }
                    group.leave()
                }
            }
            group.enter()
            onOwnThread {
                usleep(useconds_t((round * 131) % 1800))
                do {
                    try w.appendRotating(
                        Data((moving + "\n").utf8), folders: folders, name: name, cap: cap)
                } catch {
                    note("round \(round): the moving line threw")
                }
                group.leave()
            }
            #expect(group.wait(timeout: .now() + 60) == .success)
            let live = String(decoding: try read(t, folders, name), as: UTF8.self)
            let copy = String(
                decoding: try read(t, folders, NoFollowWriter.olderCopy(of: name)), as: UTF8.self)
            var expected = (1...count).map { "start-\($0)" } + [moving]
            for i in 0..<writers {
                for j in 0..<lines { expected.append("w\(i)-\(j)") }
            }
            var seen: [String: Int] = [:]
            for line in (copy + live).split(separator: "\n") { seen[String(line), default: 0] += 1 }
            let missing = expected.filter { seen[$0] == nil }
            let twice = seen.filter { $0.value > 1 }.count
            let unknown = Set(seen.keys).subtracting(expected).count
            missingInAll += missing.count
            roundsMissing += missing.isEmpty ? 0 : 1
            if !missing.isEmpty || twice > 0 || unknown > 0 || !copy.hasPrefix(start)
                || !copy.hasSuffix("\n") || !live.hasSuffix("\n")
            {
                note(
                    "round \(round): \(missing.count) missing \(missing.prefix(3)), \(twice) twice, \(unknown) unknown"
                )
            }
        }
        let problems = found.value ?? []
        #expect(
            problems.isEmpty,
            "\(missingInAll) lines lost in \(roundsMissing) of \(rounds) rounds; \(problems.count) problems: \(problems.prefix(8))"
        )
    }

    @Test(arguments: ["before the move", "after the move"])
    func aCrashDuringTheMoveLosesNoEarlierLine(_ point: String) throws {
        struct Crash: Error {}
        let t = try TestHome()
        let w = writer(t)
        let folders = Layout.logsFolders
        let name = ownName()
        let start = Data("one\ntwo\n".utf8)
        try w.append(start, folders: folders, name: name)
        let seam =
            point == "before the move" ? NoFollowWriter.beforeLogMove : NoFollowWriter.afterLogMove
        seam.set(name) { throw Crash() }
        #expect(throws: Crash.self) {
            try w.appendRotating(
                Data("three\n".utf8), folders: folders, name: name, cap: start.count)
        }
        seam.set(name, nil)
        let live = url(t, folders, name)
        let copy = url(t, folders, NoFollowWriter.olderCopy(of: name))
        // Every earlier line is in the log or in its copy; the line being added was never written.
        if point == "before the move" {
            #expect(try Data(contentsOf: live) == start && !exists(copy))
        } else {
            #expect(try Data(contentsOf: copy) == start && !exists(live))
        }
        // The next line lands, and the earlier lines stay.
        try w.appendRotating(Data("four\n".utf8), folders: folders, name: name, cap: start.count)
        #expect(try Data(contentsOf: copy) == start)
        #expect(try Data(contentsOf: live) == Data("four\n".utf8))
    }

    // MARK: Checked again right before the move

    /// A small file of the user's swapped in at the log's name after the first check is not the
    /// file checked, so nothing moves and the line lands in it.
    @Test func aFileSwappedInAtTheLogsNameAfterItsFirstCheckNeverMoves() throws {
        let t = try TestHome()
        let w = writer(t)
        let folders = Layout.logsFolders
        let name = ownName()
        let start = Data("one\ntwo\n".utf8)
        try w.append(start, folders: folders, name: name)
        let livePath = url(t, folders, name).path
        let asidePath = url(t, folders, "aside.log").path
        let small = Data("small\n".utf8)
        NoFollowWriter.beforeLogRecheck.set(name) {
            #expect(Darwin.rename(livePath, asidePath) == 0)
            try small.write(to: URL(fileURLWithPath: livePath))
        }
        defer { NoFollowWriter.beforeLogRecheck.set(name, nil) }
        try w.appendRotating(Data("three\n".utf8), folders: folders, name: name, cap: start.count)
        #expect(!exists(url(t, folders, NoFollowWriter.olderCopy(of: name))))
        #expect(try read(t, folders, name) == small + Data("three\n".utf8))
        #expect(try Data(contentsOf: URL(fileURLWithPath: asidePath)) == start)
    }

    /// A link put at the copy's name after the log's first check, where a copy was or not, meets
    /// the copy's check made right before the move: it is never followed or replaced, and the
    /// line lands in the log.
    @Test(arguments: [false, true])
    func aLinkPutAtTheCopysNameAfterTheFirstCheckIsNeverReplaced(copyThere: Bool) throws {
        let t = try TestHome()
        let w = writer(t)
        let folders = Layout.logsFolders
        let name = ownName()
        let start = Data("one\ntwo\n".utf8)
        try w.append(start, folders: folders, name: name)
        let copyURL = url(t, folders, NoFollowWriter.olderCopy(of: name))
        if copyThere { try Data("old\n".utf8).write(to: copyURL) }
        let outside = t.home.appendingPathComponent("outside.txt")
        try Data("outside\n".utf8).write(to: outside)
        let copyPath = copyURL.path
        let asidePath = url(t, folders, "aside.log").path
        let outsidePath = outside.path
        NoFollowWriter.beforeLogRecheck.set(name) {
            if copyThere { #expect(Darwin.rename(copyPath, asidePath) == 0) }
            #expect(Darwin.symlink(outsidePath, copyPath) == 0)
        }
        defer { NoFollowWriter.beforeLogRecheck.set(name, nil) }
        try w.appendRotating(Data("three\n".utf8), folders: folders, name: name, cap: start.count)
        #expect(isLink(copyURL))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: copyPath) == outsidePath)
        #expect(try Data(contentsOf: outside) == Data("outside\n".utf8))
        #expect(try read(t, folders, name) == start + Data("three\n".utf8))
    }

    // MARK: Checked before a sign-in and by doctor

    @Test func theCheckBeforeASignInNamesALinkAtTheToolLogsCopyWithItsFix() throws {
        let t = try TestHome()
        try ConfigStore(context: t.context).save(Config(accounts: []))
        let copyName = NoFollowWriter.olderCopy(of: Layout.logName)
        #expect(
            StatusBuilder.rebuildPlan(context: t.context).targets.contains(
                .file(Layout.logsFolders, copyName, [.replace])))
        try StatusBuilder.requireRebuildable(context: t.context)
        let outside = t.home.appendingPathComponent("outside.txt")
        try Data("outside\n".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: url(t, Layout.logsFolders, copyName), withDestinationURL: outside)
        let place = "~/.agent-balancer/logs/" + copyName
        #expect(
            throws: ToolError(
                Messages.fileRefused("`\(place)`", place, .notRegular, "replace or delete it"))
        ) {
            try StatusBuilder.requireRebuildable(context: t.context)
        }
        #expect(try Data(contentsOf: outside) == Data("outside\n".utf8))
    }

    @Test(arguments: Log.allCases)
    func doctorNamesAnOlderCopyWhoseListLetsOthersIn(_ log: Log) throws {
        let t = try TestHome()
        defer { _ = try? chmodRun(["-R", "-N", t.home.path]) }
        try writer(t).append(Self.filler(Self.cap), folders: log.folders, name: log.name)
        try log.write("line", t)
        let copy = url(t, log.folders, log.copy)
        #expect(DoctorChecks.accessListProblems(context: t.context).isEmpty)
        #expect(try chmodRun(["+a", "everyone allow read", copy.path]) == 0)
        let place = "~/.agent-balancer/" + (log.folders + [log.copy]).joined(separator: "/")
        #expect(
            DoctorChecks.accessListProblems(context: t.context)
                == [Messages.doctorFileProblem(place, .shared)])
    }
}

/// A log file that refuses the user is named, not the folder that holds it.
extension LogRotationTests {
    @Test(arguments: ["mode", "flag"])
    func aLogFileThatRefusesTheAppendIsNamedAndTheFolderIsNot(how: String) throws {
        let t = try TestHome()
        try writer(t).append(
            Data("first\n".utf8), folders: Layout.logsFolders, name: Layout.logName)
        let live = url(t, Layout.logsFolders, Layout.logName)
        let command =
            how == "mode"
            ? ["/bin/chmod", "0400", live.path] : ["/usr/bin/chflags", "uchg", live.path]
        let undo =
            how == "mode"
            ? ["/bin/chmod", "0600", live.path] : ["/usr/bin/chflags", "nouchg", live.path]
        func run(_ words: [String]) throws {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: words[0])
            task.arguments = Array(words.dropFirst())
            try task.run()
            task.waitUntilExit()
            #expect(task.terminationStatus == 0)
        }
        try run(command)
        defer { try? run(undo) }
        var said = ""
        do {
            try writer(t).append(
                Data("second\n".utf8), folders: Layout.logsFolders, name: Layout.logName)
        } catch {
            said = (error as? ToolError)?.message ?? "\(error)"
        }
        #expect(said.contains("Could not write \(Layout.logName)."), "\(said)")
        #expect(said.contains("\(Layout.logName)`"), "\(said)")
        #expect(!said.contains("make and delete what it writes in it"), "\(said)")
        #expect(!said.contains("chmod 700"), "\(said)")
    }
}
