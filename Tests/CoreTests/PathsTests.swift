import Foundation
import Testing

@testable import Core

@Suite struct PathsTests {
    func mode(_ url: URL) throws -> Int {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs[.posixPermissions] as! NSNumber).intValue
    }

    @Test func writesFilesAt0600AndFoldersAt0700() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.put(Data("x".utf8), folders: ["state", "readings"], name: "a.json")
        #expect(try mode(t.context.dataRoot) == 0o700)
        #expect(try mode(t.context.dataRoot.appendingPathComponent("state")) == 0o700)
        #expect(
            try mode(t.context.dataRoot.appendingPathComponent("state/readings/a.json")) == 0o600)
    }

    @Test func replacingAFileLeavesNoTemporaryName() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.put(Data("one".utf8), folders: [], name: "a.json")
        try writer.put(Data("two".utf8), folders: [], name: "a.json")
        let names = try FileManager.default.contentsOfDirectory(atPath: t.context.dataRoot.path)
        #expect(names == ["a.json"])
        let read = try NoFollowReader(root: t.context.dataRoot).read(folders: [], name: "a.json")
        #expect(read == Data("two".utf8))
    }

    @Test func aSymlinkedSubfolderIsRefused() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.prepare(folders: [])
        let outside = t.home.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: t.context.dataRoot.appendingPathComponent("state"), withDestinationURL: outside)
        #expect(throws: ToolError.self) {
            try writer.put(Data("x".utf8), folders: ["state"], name: "a.json")
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
    }

    @Test func aSymlinkedFinalNameIsRefused() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.prepare(folders: [])
        let target = t.home.appendingPathComponent("victim.txt")
        try "keep".write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: t.context.dataRoot.appendingPathComponent("links.json"), withDestinationURL: target)
        #expect(throws: ToolError.self) {
            try writer.put(Data("x".utf8), folders: [], name: "links.json")
        }
        #expect(try String(contentsOf: target, encoding: .utf8) == "keep")
    }

    @Test func aSymlinkedDataRootIsRefused() throws {
        let t = try TestHome()
        let outside = t.home.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: t.context.dataRoot, withDestinationURL: outside)
        #expect(throws: ToolError.self) {
            try NoFollowWriter(root: t.context.dataRoot).put(
                Data("x".utf8), folders: [], name: "a.json")
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
    }

    @Test func aWideFolderIsRefused() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.prepare(folders: ["state"])
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: t.context.dataRoot.appendingPathComponent("state").path)
        #expect(throws: ToolError.self) {
            try writer.put(Data("x".utf8), folders: ["state"], name: "a.json")
        }
    }

    @Test func readRefusesALinkedFileAndReturnsNilForAMissingOne() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.prepare(folders: [])
        let reader = NoFollowReader(root: t.context.dataRoot)
        #expect(try reader.read(folders: [], name: "nope.json") == nil)
        #expect(try reader.read(folders: ["nofolder"], name: "nope.json") == nil)
        let target = t.home.appendingPathComponent("t.txt")
        try "x".write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: t.context.dataRoot.appendingPathComponent("l.json"), withDestinationURL: target)
        #expect(throws: ToolError.self) { try reader.read(folders: [], name: "l.json") }
    }

    @Test func unsafeNamesAreRefused() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        for bad in ["", ".", "..", "a/b"] {
            #expect(throws: ToolError.self) { try writer.put(Data(), folders: [], name: bad) }
        }
        #expect(throws: ToolError.self) { try writer.put(Data(), folders: [".."], name: "a") }
    }

    @Test func appendAddsLinesAt0600AndRefusesALink() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.append(Data("one\n".utf8), folders: ["state"], name: "log")
        try writer.append(Data("two\n".utf8), folders: ["state"], name: "log")
        let url = t.context.dataRoot.appendingPathComponent("state/log")
        #expect(try String(contentsOf: url, encoding: .utf8) == "one\ntwo\n")
        #expect(try mode(url) == 0o600)
        let target = t.home.appendingPathComponent("target")
        try "keep".write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: t.context.dataRoot.appendingPathComponent("state/linked"),
            withDestinationURL: target)
        #expect(throws: ToolError.self) {
            try writer.append(Data("x".utf8), folders: ["state"], name: "linked")
        }
        #expect(try String(contentsOf: target, encoding: .utf8) == "keep")
    }

    @Test func removeOwnRegularFileSkipsLinksAndFolders() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.put(Data("x".utf8), folders: ["d"], name: "a")
        let target = t.home.appendingPathComponent("target")
        try "keep".write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: t.context.dataRoot.appendingPathComponent("d/link"), withDestinationURL: target)
        #expect(try writer.removeOwnRegularFile(folders: ["d"], name: "link") == false)
        #expect(FileManager.default.fileExists(atPath: target.path))
        #expect(try writer.removeOwnRegularFile(folders: ["d"], name: "a") == true)
        #expect(try writer.removeOwnRegularFile(folders: ["d"], name: "a") == false)
        #expect(try writer.removeOwnRegularFile(folders: ["nope"], name: "a") == false)
        #expect(try writer.listNames(folders: ["d"]) == ["link"])
        #expect(try writer.listNames(folders: ["nope"]).isEmpty)
    }
}

// MARK: A lock let go while another thread starts children

extension PathsTests {
    /// How long each test below takes a lock and lets it go, try after try.
    static let triesSeconds: TimeInterval = 2

    /// Starts `/usr/bin/true` again and again on a thread of its own until `stop()`, as the tool
    /// and other tests start their children. From its start until its program runs, a child holds
    /// a copy of every handle this process has open.
    final class ChildStarter: @unchecked Sendable {
        private let lock = NSLock()
        private var stopping = false
        private var count = 0
        private let ended = DispatchSemaphore(value: 0)

        /// A starter whose thread is starting children already.
        static func started() -> ChildStarter {
            let starter = ChildStarter()
            Thread {
                while !starter.isStopping {
                    if startTrue() { starter.added() }
                }
                starter.ended.signal()
            }.start()
            return starter
        }

        private var isStopping: Bool {
            lock.lock()
            defer { lock.unlock() }
            return stopping
        }

        private func added() {
            lock.lock()
            count += 1
            lock.unlock()
        }

        /// Stops the starts and returns how many children started. The first call waits up to 10
        /// seconds for the child being started to end; a later one returns at once.
        @discardableResult
        func stop() -> Int {
            lock.lock()
            let first = !stopping
            stopping = true
            lock.unlock()
            if first { _ = ended.wait(timeout: .now() + 10) }
            lock.lock()
            defer { lock.unlock() }
            return count
        }

        /// Starts `/usr/bin/true` with its input and output on `/dev/null` and no environment,
        /// then waits for it to end, which it does at once. Returns whether it started.
        static func startTrue() -> Bool {
            var actions: posix_spawn_file_actions_t?
            posix_spawn_file_actions_init(&actions)
            defer { posix_spawn_file_actions_destroy(&actions) }
            var attributes: posix_spawnattr_t?
            posix_spawnattr_init(&attributes)
            defer { posix_spawnattr_destroy(&attributes) }
            // Only the descriptors named here reach its program; other copies end when it runs.
            posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
            posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
            posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
            posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
            let path = "/usr/bin/true"
            let argv: [UnsafeMutablePointer<CChar>?] = [strdup(path), nil]
            defer { for pointer in argv { free(pointer) } }
            let envp: [UnsafeMutablePointer<CChar>?] = [nil]
            var pid = pid_t()
            guard posix_spawn(&pid, path, &actions, &attributes, argv, envp) == 0 else {
                return false
            }
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
            return true
        }
    }

    /// Whether the lock of the file at `path` is taken without waiting, as upkeep takes it, on a
    /// handle opened without following a link. The handle is unlocked before it is closed.
    static func takesLockAtOnce(_ path: String) -> Bool {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_EXLOCK | O_NONBLOCK)
        guard fd >= 0 else { return false }
        flock(fd, LOCK_UN)
        close(fd)
        return true
    }

    /// A lock let go while another thread keeps starting children is free at once: a take that
    /// does not wait gets it on every try, though a child may hold a copy of its handle.
    @Test func aLockLetGoWhileAnotherThreadStartsChildrenIsFreeAtOnce() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let children = ChildStarter.started()
        defer { children.stop() }
        var tries = 0
        var held = 0
        let end = Date().addingTimeInterval(Self.triesSeconds)
        while Date() < end {
            tries += 1
            guard
                let lock = try writer.acquireLock(
                    folders: Layout.locksFolders, name: "x.lock", wait: 0)
            else {
                held += 1
                continue
            }
            // Held for a moment, as a command holds its lock, so that children start meanwhile.
            usleep(300)
            lock.release()
        }
        let started = children.stop()
        #expect(held == 0, "held after its release on \(held) of \(tries) tries")
        #expect(started > 0)
    }

    @Test func aFolderMovesOnlyToAFreeNameAndOnlyWhileItIsTheUsersOwnFolder() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.prepare(folders: ["a", "own"])
        let folder = t.context.dataRoot.appendingPathComponent("a")
        let fm = FileManager.default
        func at(_ name: String) -> URL { folder.appendingPathComponent(name) }
        try "x".write(to: at("own/inner"), atomically: true, encoding: .utf8)
        try "file".write(to: at("file"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: at("link"), withDestinationURL: at("own"))
        for name in ["file", "link", "missing"] {
            #expect(try !writer.moveFolder(folders: ["a"], name: name, to: "new"), "\(name)")
        }
        #expect(try !writer.moveFolder(folders: ["none"], name: "own", to: "new"))
        // No entry is ever replaced, an empty folder and a link to nothing included.
        try fm.createDirectory(at: at("empty"), withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: at("dangling"), withDestinationURL: at("nowhere"))
        for name in ["file", "link", "empty", "dangling"] {
            #expect(try !writer.moveFolder(folders: ["a"], name: "own", to: name), "\(name)")
        }
        for name in ["", ".", "..", "x/y", "../x"] {
            #expect(throws: ToolError.self) {
                _ = try writer.moveFolder(folders: ["a"], name: "own", to: name)
            }
            #expect(throws: ToolError.self) {
                _ = try writer.moveFolder(folders: ["a"], name: name, to: "new")
            }
        }
        let inode = FileIdentity.of(path: at("own").path)
        #expect(try writer.moveFolder(folders: ["a"], name: "own", to: "new"))
        #expect(FileIdentity.of(path: at("new").path) == inode)
        #expect(try String(contentsOf: at("new/inner"), encoding: .utf8) == "x")
        #expect(!fm.fileExists(atPath: at("own").path))
        // A folder above it that is a link is never followed.
        try fm.createSymbolicLink(
            at: t.context.dataRoot.appendingPathComponent("b"), withDestinationURL: folder)
        #expect(throws: ToolError.self) {
            _ = try writer.moveFolder(folders: ["b"], name: "new", to: "own")
        }
        #expect(fm.fileExists(atPath: at("new").path))
    }

    /// The link record changes right after either step, so a power cut must bring neither back: the
    /// folder is synced once, after the folder has its new name and after the link is out.
    @Test func theFolderIsSyncedOnceAfterAFolderMovedAndAfterALinkIsOut() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        // Names of this test alone, since a seam is found by name.
        try writer.prepare(folders: ["a", "sync-moved"])
        try writer.makeLink(folders: ["a"], name: "sync-link", target: "/t")
        let folder = t.context.dataRoot.appendingPathComponent("a").path
        let seen = Box<[[String]]>()
        for name in ["sync-moved", "sync-link"] {
            NoFollowWriter.folderSync.seam.set(name) { _ in
                let names = try? FileManager.default.contentsOfDirectory(atPath: folder)
                seen.value = (seen.value ?? []) + [(names ?? []).sorted()]
                return 0
            }
        }
        defer {
            for name in ["sync-moved", "sync-link"] {
                NoFollowWriter.folderSync.seam.set(name, nil)
            }
        }
        #expect(try writer.moveFolder(folders: ["a"], name: "sync-moved", to: "new"))
        #expect(seen.value == [["new", "sync-link"]])
        #expect(try writer.removeLink(folders: ["a"], name: "sync-link", target: "/t"))
        #expect(seen.value == [["new", "sync-link"], ["new"]])
    }

    /// The lock a write holds on its file is free once the write ends, while another thread keeps
    /// starting children: a take that does not wait, as upkeep's, gets it on every try.
    @Test func aWritesLockIsFreeOnceItEndsWhileAnotherThreadStartsChildren() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let path = t.context.dataRoot.appendingPathComponent("state/a.json").path
        let children = ChildStarter.started()
        defer { children.stop() }
        var tries = 0
        var held = 0
        let end = Date().addingTimeInterval(Self.triesSeconds)
        while Date() < end {
            tries += 1
            try writer.put(Data("x".utf8), folders: Layout.stateFolders, name: "a.json")
            if !Self.takesLockAtOnce(path) { held += 1 }
        }
        let started = children.stop()
        #expect(held == 0, "held after its write on \(held) of \(tries) tries")
        #expect(started > 0)
    }

    /// The lock upkeep takes on a temporary file it keeps is free once it lets go, while another
    /// thread keeps starting children: a take that does not wait gets it on every try.
    @Test func aTemporaryFileUpkeepKeepsIsFreeOnceItLetsGoWhileAnotherThreadStartsChildren()
        throws
    {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.prepare(folders: Layout.stateFolders)
        let name = ".tmp-0123456789abcdef"
        let path = t.context.dataRoot.appendingPathComponent("state/" + name).path
        // Its bytes are not the start of the ones upkeep is given below, so upkeep keeps it.
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        try #require(fd >= 0)
        let bytes = Array("other".utf8)
        let wrote = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        close(fd)
        try #require(wrote == bytes.count)
        let children = ChildStarter.started()
        defer { children.stop() }
        var tries = 0
        var held = 0
        var removed = 0
        let end = Date().addingTimeInterval(Self.triesSeconds)
        while Date() < end {
            tries += 1
            if try writer.removeStaleTemporary(
                folders: Layout.stateFolders, name: name, staleAt: .distantFuture,
                startOf: Data("expected".utf8))
            {
                removed += 1
            }
            if !Self.takesLockAtOnce(path) { held += 1 }
        }
        let started = children.stop()
        #expect(removed == 0)
        #expect(held == 0, "held after upkeep let go on \(held) of \(tries) tries")
        #expect(started > 0)
    }
}
