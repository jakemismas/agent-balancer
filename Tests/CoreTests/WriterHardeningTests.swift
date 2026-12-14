import Foundation
import Testing

@testable import Core

private struct Crash: Error {}

private final class CallCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ item: String) {
        lock.lock()
        items.append(item)
        lock.unlock()
    }
    func all() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

private func text(_ url: URL) -> String {
    (try? String(contentsOf: url, encoding: .utf8)) ?? "<unreadable>"
}

private func message(_ body: () throws -> Void) -> String? {
    do {
        try body()
        return nil
    } catch {
        return (error as? ToolError)?.message ?? "\(error)"
    }
}

private func modeOf(_ url: URL) -> Int {
    var st = stat()
    return lstat(url.path, &st) == 0 ? Int(st.st_mode & 0o7777) : -1
}

/// The writer's checks on hard links, interrupted and short writes, folder syncing, folder modes
/// and names. Seams are set by unique file and folder names, so suites that run at once never meet them.
@Suite struct WriterHardeningTests {
    @Test func appendRefusesAFileWithAnotherHardLink() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.append(Data("one\n".utf8), folders: ["state"], name: "hl-append.log")
        let file = t.context.dataRoot.appendingPathComponent("state/hl-append.log")
        let other = t.context.dataRoot.appendingPathComponent("state/hl-other.log")
        try writer.append(Data("two\n".utf8), folders: ["state"], name: "hl-append.log")
        #expect(link(file.path, other.path) == 0)
        let said = message {
            try writer.append(Data("three\n".utf8), folders: ["state"], name: "hl-append.log")
        }
        #expect(
            said
                == Messages.hardLinked("~/.agent-balancer/state/hl-append.log"), "\(said ?? "nil")")
        #expect(text(file) == "one\ntwo\n" && text(other) == "one\ntwo\n")
    }

    @Test func theLockOpenRefusesAFileWithAnotherHardLink() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.requireLockable(folders: ["state"], name: "hl-lock.lock")
        let file = t.context.dataRoot.appendingPathComponent("state/hl-lock.lock")
        let other = t.context.dataRoot.appendingPathComponent("state/hl-lock-other")
        #expect(link(file.path, other.path) == 0)
        let said = message { try writer.requireLockable(folders: ["state"], name: "hl-lock.lock") }
        #expect(
            said == Messages.hardLinked("~/.agent-balancer/state/hl-lock.lock"), "\(said ?? "nil")")
        let acquired = message {
            _ = try writer.acquireLock(folders: ["state"], name: "hl-lock.lock", wait: 0)
        }
        #expect(acquired != nil)
    }

    @Test func putReplacesAFileThatHasAnotherHardLinkWithoutChangingTheOtherName() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.put(Data("old".utf8), folders: ["state"], name: "hl-put.json")
        let file = t.context.dataRoot.appendingPathComponent("state/hl-put.json")
        let other = t.context.dataRoot.appendingPathComponent("state/hl-put-other")
        #expect(link(file.path, other.path) == 0)
        try writer.put(Data("new".utf8), folders: ["state"], name: "hl-put.json")
        #expect(text(file) == "new" && text(other) == "old")
    }

    @Test func aWriteCutShortByAnInterruptIsRepeated() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        for name in ["eintr-put.json", "eintr-append.log"] {
            let calls = CallCount()
            NoFollowWriter.writeCall.seam.set(name) { fd, bytes, count in
                if calls.next() == 1 {
                    errno = EINTR
                    return -1
                }
                // One byte at a time makes the loop go round again after the interrupt.
                return Darwin.write(fd, bytes, 1)
            }
            defer { NoFollowWriter.writeCall.seam.set(name, nil) }
            if name.hasSuffix(".json") {
                try writer.put(Data("abc".utf8), folders: ["state"], name: name)
            } else {
                try writer.append(Data("abc".utf8), folders: ["state"], name: name)
            }
            #expect(text(t.context.dataRoot.appendingPathComponent("state/" + name)) == "abc")
            #expect(calls.next() == 5)
        }
    }

    @Test func aShortWriteAndAFullDiskFailCleanlyAndKeepTheOldFile() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let folder = t.context.dataRoot.appendingPathComponent("state")
        let causes: [(String, @Sendable (Int32, UnsafeRawPointer, Int) -> Int)] = [
            ("zero", { _, _, _ in 0 }),
            (
                "enospc",
                { _, _, _ in
                    errno = ENOSPC
                    return -1
                }
            ),
            ("partial", { fd, bytes, _ in Darwin.write(fd, bytes, 1) > 0 ? 1 : 0 }),
        ]
        for (cause, stand) in causes {
            let name = "short-\(cause).json"
            try writer.put(Data("old".utf8), folders: ["state"], name: name)
            let calls = CallCount()
            NoFollowWriter.writeCall.seam.set(name) { fd, bytes, count in
                // The partial cause writes one byte, then fails on the next call.
                if cause == "partial" && calls.next() > 1 { return 0 }
                return stand(fd, bytes, count)
            }
            defer { NoFollowWriter.writeCall.seam.set(name, nil) }
            let said = message {
                try writer.put(Data("new-data".utf8), folders: ["state"], name: name)
            }
            #expect(said == "Could not write \(name).", "\(cause): \(said ?? "nil")")
            NoFollowWriter.writeCall.seam.set(name, nil)
            #expect(text(folder.appendingPathComponent(name)) == "old", "\(cause)")
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            #expect(names.allSatisfy { !NoFollowWriter.isTemporaryName($0) }, "\(cause)")
        }
    }

    @Test func aStopBetweenTheTemporaryFileAndTheRenameNamesTheFileItCouldNotDelete() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.put(Data("old".utf8), folders: ["state", "crash-dir"], name: "crash.json")
        let folder = t.context.dataRoot.appendingPathComponent("state/crash-dir")
        // A folder at 0500 still opens and keeps the delete of the temporary file from working.
        NoFollowWriter.beforeRename.set("crash.json") {
            _ = chmod(folder.path, 0o500)
            throw Crash()
        }
        defer { NoFollowWriter.beforeRename.set("crash.json", nil) }
        let failure = #expect(throws: ToolError.self) {
            try writer.put(
                Data("new".utf8), folders: ["state", "crash-dir"], name: "crash.json")
        }
        NoFollowWriter.beforeRename.set("crash.json", nil)
        _ = chmod(folder.path, 0o700)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter(
            NoFollowWriter.isTemporaryName)
        #expect(left.count == 1)
        let said = failure?.message ?? "nil"
        #expect(
            said.contains("`~/.agent-balancer/state/crash-dir/\(left.first ?? "?")`"), "\(said)")
        #expect(text(folder.appendingPathComponent("crash.json")) == "old")
    }

    @Test func aNewFolderIsAt0700WhenTheUmaskNarrowsTheModeMkdirGets() throws {
        // The umask is process-wide, so the test narrows the mode through a seam by folder name.
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        for (name, narrowed) in [
            ("umask-a", mode_t(0o500)), ("umask-b", 0o400),
        ] {
            NoFollowWriter.folderMode.set(name, narrowed)
            defer { NoFollowWriter.folderMode.set(name, nil) }
            let result = message {
                try writer.put(Data("x".utf8), folders: ["state", name], name: "a.json")
            }
            #expect(result == nil, "\(name): \(result ?? "")")
            #expect(modeOf(t.context.dataRoot.appendingPathComponent("state/" + name)) == 0o700)
        }
    }

    @Test func putSyncsTheFolderOnceAfterTheRename() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let folder = t.context.dataRoot.appendingPathComponent("state/sync-dir")
        let seen = Seen()
        NoFollowWriter.folderSync.seam.set("sync.json") { dir in
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            let path =
                fcntl(dir, F_GETPATH, &buffer) == 0
                ? String(
                    decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self
                ) : ""
            let present = FileManager.default.contents(
                atPath: path + "/sync.json"
            ).map { String(decoding: $0, as: UTF8.self) }
            seen.add("\(URL(fileURLWithPath: path).standardizedFileURL.path)|\(present ?? "nil")")
            return fsync(dir)
        }
        defer { NoFollowWriter.folderSync.seam.set("sync.json", nil) }
        try writer.put(Data("new".utf8), folders: ["state", "sync-dir"], name: "sync.json")
        let calls = seen.all()
        #expect(calls.count == 1, "\(calls)")
        let want = folder.resolvingSymlinksInPath().path
        let got = calls.first.map { String($0.split(separator: "|").first ?? "") }
        #expect(got.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } == want)
        #expect(calls.first?.hasSuffix("|new") == true, "\(calls)")
    }

    @Test func putSucceedsWhenTheFolderSyncFails() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        NoFollowWriter.folderSync.seam.set("syncfail.json") { _ in -1 }
        defer { NoFollowWriter.folderSync.seam.set("syncfail.json", nil) }
        try writer.put(Data("kept".utf8), folders: ["state"], name: "syncfail.json")
        #expect(text(t.context.dataRoot.appendingPathComponent("state/syncfail.json")) == "kept")
    }

    @Test func theAppendPreflightRefusesAFileWithAnotherHardLink() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        try writer.append(Data("one\n".utf8), folders: ["state"], name: "hl-pre.log")
        try writer.requireAppendable(folders: ["state"], name: "hl-pre.log")
        let file = t.context.dataRoot.appendingPathComponent("state/hl-pre.log")
        let other = t.context.dataRoot.appendingPathComponent("state/hl-pre-other.log")
        #expect(link(file.path, other.path) == 0)
        let said = message { try writer.requireAppendable(folders: ["state"], name: "hl-pre.log") }
        #expect(
            said == Messages.hardLinked("~/.agent-balancer/state/hl-pre.log"), "\(said ?? "nil")")
    }

    @Test func aHeldOutputFolderIsAt0700WhenTheUmaskNarrowsTheModeMkdirGets() throws {
        let t = try TestHome()
        let base = t.context.dataRoot
        try FileManager.default.createDirectory(
            at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        NoFollowWriter.folderMode.set("held-out", 0o500)
        defer { NoFollowWriter.folderMode.set("held-out", nil) }
        let held = try NoFollowWriter.holdFolder(
            start: base.path, checked: base.path, names: ["held-out"], refused: [])
        _ = held
        #expect(modeOf(base.appendingPathComponent("held-out")) == 0o700)
    }

    @Test func aNameWithANulByteIsRefused() throws {
        let t = try TestHome()
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let bad = "a\u{0}b.json"
        #expect(message { try Paths.checkName(bad) } == "Refused an unsafe file name.")
        #expect(
            message { try writer.put(Data("x".utf8), folders: [], name: bad) }
                == "Refused an unsafe file name.")
        #expect(
            message { try writer.put(Data("x".utf8), folders: ["nul\u{0}dir"], name: "a.json") }
                == "Refused an unsafe file name.")
        #expect(message { try Paths.checkName("a.json") } == nil)
    }
}
