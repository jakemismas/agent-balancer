import Foundation
import Testing

@testable import Core

private func shown(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

/// Every file under the data folder with its bytes. A difference prints byte counts only.
private func dataFiles(_ cli: CLIHome) -> [String: Data] {
    var out: [String: Data] = [:]
    for url in cli.dataEntries() {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if isDir.boolValue {
            out[url.path] = Data()
        } else {
            out[url.path] = (try? Data(contentsOf: url)) ?? Data("unreadable".utf8)
        }
    }
    return out
}

/// A `remove` run on a thread of its own, so the test can act while the command waits on the pick
/// lock. A test ends it before it cleans up, so no command outlives a test whose wait ran out.
private final class WaitingRemove: @unchecked Sendable {
    private let child: TestChild
    private let lock = NSLock()
    private let done = DispatchSemaphore(value: 0)
    private var stored: Support.Output?
    private var finished = false
    private var stopping = false

    init(_ cli: CLIHome, _ label: String = "lab") throws {
        child = try TestChild(
            cli.exe, ["remove", label], env: ["HOME": cli.home.path, "PATH": "/usr/bin:/bin"],
            input: .bytes(Data()))
        let thread = Thread { [self] in
            child.pump(until: .now.advanced(by: .seconds(TestChild.deadline))) { isStopping }
            var out: Support.Output?
            if isStopping { child.stop() } else { out = try? child.finish() }
            lock.lock()
            stored = out
            finished = true
            lock.unlock()
            done.signal()
        }
        thread.stackSize = 1 << 20
        thread.start()
    }

    private var isStopping: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopping
    }

    /// What the command printed, or nil while it runs and when it did not end by itself.
    var value: Support.Output? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    /// True once the command has ended.
    var hasEnded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    /// The command's output once it has ended, or nil when it still runs after a minute.
    func wait() -> Support.Output? {
        guard done.wait(timeout: .now() + 60) == .success else { return nil }
        done.signal()
        return value
    }

    /// Ends the command when it still runs, and returns once it is gone.
    func end() {
        lock.lock()
        stopping = true
        lock.unlock()
        done.wait()
        done.signal()
    }
}

private func holdPickLock(_ cli: CLIHome) throws -> FileLock {
    let writer = NoFollowWriter(root: ToolContext(home: cli.home, ambient: [:]).dataRoot)
    return try #require(
        try writer.acquireLock(folders: Layout.locksFolders, name: Layout.pickLockName, wait: 5))
}

/// The change time of the pick lock's file. Opening the lock to wait on it sets the file's mode,
/// which stamps that time.
private func pickLockChanged(_ cli: CLIHome) -> timespec? {
    let path = (Layout.locksFolders + [Layout.pickLockName])
        .reduce(cli.dataRoot) { $0.appendingPathComponent($1) }.path
    var info = stat()
    guard stat(path, &info) == 0 else { return nil }
    return info.st_ctimespec
}

/// Waits at most two minutes for a `remove` run on its own thread to come to the pick lock the
/// test holds, which it does once it has read the account: its open of the lock changes the
/// lock's change time from `since`. Returns the new time, or nil when the two minutes pass or the
/// command ends first.
private func cameToPickLock(_ cli: CLIHome, since: timespec, _ remove: WaitingRemove) -> timespec? {
    let end = Date().addingTimeInterval(120)
    while true {
        if let now = pickLockChanged(cli),
            now.tv_sec != since.tv_sec || now.tv_nsec != since.tv_nsec
        {
            return now
        }
        if remove.hasEnded || Date() >= end { return nil }
        usleep(20_000)
    }
}

/// What a failed wait for `remove` to come to the pick lock says.
private func noArrival(_ remove: WaitingRemove) -> String {
    let state =
        !remove.hasEnded
        ? "it still ran after two minutes"
        : remove.value.map { "it ended with exit \($0.status): \(shown($0.stderr))" }
            ?? "it did not end by itself"
    return "The wait for remove to read the account and wait on the pick lock failed: \(state)."
}

private func labels(_ cli: CLIHome) throws -> [String] {
    let data = Data(cli.read("config.json").utf8)
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let accounts = try #require(object["accounts"] as? [[String: Any]])
    return accounts.compactMap { $0["label"] as? String }
}

/// `remove` of a main account keeps its typed consent in a terminal: with no terminal it refuses
/// and changes nothing, from any caller, the menu app included.
extension TokenAccountsCLITests {
    /// A signed-in token account with a launch file from a pick.
    func signedInLab(_ cli: CLIHome, _ label: String = "lab") throws {
        try addLab(cli, label)
        try cli.fake("setup-token.out", Canary.realShapeToken() + "\n")
        let login = try cli.run(["login", label])
        #expect(login.status == 0, "\(shown(login.stderr))")
        let pick = try cli.run(["pick", "--json", "--exclude", "main"])
        #expect(pick.status == 0, "\(shown(pick.stderr))")
    }

    func launchFileCount(_ cli: CLIHome) -> Int {
        let root = LaunchFiles.rootURL(context: ToolContext(home: cli.home, ambient: [:]))
            .resolvingSymlinksInPath().path
        return cli.dataEntries().filter { url in
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            return url.resolvingSymlinksInPath().path.hasPrefix(root + "/") && !isDir.boolValue
        }.count
    }

    @Test func removingTheMainAccountWithNoTerminalRefusesAndChangesNothing() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try signedInLab(cli)
        #expect(try cli.run(["config", "set-main", "lab"]).status == 0)
        let token = try tokenFile(cli, "lab")
        #expect(FileManager.default.fileExists(atPath: token.path))
        #expect(launchFileCount(cli) > 0)
        let before = dataFiles(cli)

        // A pipe is not a person at a terminal, and the menu app runs the tool the same way.
        let piped = try cli.run(["remove", "lab"], stdin: "lab\n")
        #expect(piped.status == 1)
        #expect(shown(piped.stderr).contains(Messages.removeMainNeedsTerminal("lab")))
        #expect(shown(piped.stderr).contains("`agent-balancer remove lab` in Terminal"))
        #expect(dataFiles(cli) == before)
        #expect(try labels(cli).contains("lab"))
        #expect(FileManager.default.fileExists(atPath: token.path))

        // The same command on a terminal removes it as before.
        let typed = try cli.runOnTerminal(["remove", "lab"])
        #expect(typed.status == 0, "\(shown(typed.stderr))")
        #expect(shown(typed.stdout).contains("Removed 'lab'."))
        #expect(try !labels(cli).contains("lab"))
        #expect(!FileManager.default.fileExists(atPath: token.path))
    }

    @Test func removingTheMainAccountRefusesAtOnceWhileAPickHoldsTheLock() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try signedInLab(cli)
        #expect(try cli.run(["config", "set-main", "lab"]).status == 0)
        let lock = try holdPickLock(cli)
        defer { lock.release() }
        let taken = try #require(pickLockChanged(cli))
        let out = try cli.run(["remove", "lab"])
        #expect(out.status == 1)
        #expect(shown(out.stderr).contains(Messages.removeMainNeedsTerminal("lab")))
        // A remove that came to wait on the lock would have changed this time.
        let after = try #require(pickLockChanged(cli))
        #expect(
            after.tv_sec == taken.tv_sec && after.tv_nsec == taken.tv_nsec,
            "remove came to the held pick lock before it refused")
    }

    @Test func aRoleChangeSavedWhileRemoveWaitsForTheLockIsSeenAndNothingIsDeleted() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try signedInLab(cli)
        let context = ToolContext(home: cli.home, ambient: [:])
        let token = try tokenFile(cli, "lab")
        let lock = try holdPickLock(cli)
        defer { lock.release() }
        let taken = try #require(pickLockChanged(cli))
        let remove = try WaitingRemove(cli)
        defer { remove.end() }
        // The remove passes its first check, a pool account then, and waits for the lock.
        _ = try #require(cameToPickLock(cli, since: taken, remove), "\(noArrival(remove))")
        // What `config set-main lab` saves, under the same lock.
        let store = ConfigStore(context: context)
        var config = try store.loadRequired()
        let index = try #require(config.accounts.firstIndex { $0.label == "lab" })
        config.accounts[index].role = Role.main
        config.accounts[index].reserve = .standard
        try store.save(config, backup: true)
        lock.release()
        let out = try #require(remove.wait())
        #expect(out.status == 1)
        #expect(shown(out.stderr).contains(Messages.removeMainNeedsTerminal("lab")))
        #expect(try labels(cli).contains("lab"))
        #expect(FileManager.default.fileExists(atPath: token.path))
    }

    /// The label is in no other command line, so the search finds this test's command alone.
    @Test func aRemoveStillWaitingWhenItsTestEndsIsEndedAndNoneIsLeft() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let label = "lab-" + UUID().uuidString.prefix(8).lowercased()
        try addLab(cli, label)
        let lock = try holdPickLock(cli)
        defer { lock.release() }
        let taken = try #require(pickLockChanged(cli))
        let remove = try WaitingRemove(cli, label)
        defer { remove.end() }
        _ = try #require(cameToPickLock(cli, since: taken, remove), "\(noArrival(remove))")
        func running() throws -> Bool {
            let pgrep = URL(fileURLWithPath: "/usr/bin/pgrep")
            let found = try Support.run(pgrep, ["-f", "remove \(label)$"], env: [:])
            return found.status == 0
        }
        #expect(try running())
        remove.end()
        #expect(try !running())
        #expect(remove.value == nil)
        #expect(try labels(cli).contains(label))
    }

    @Test func aPoolAccountIsRemovedWithNoTerminalAsBefore() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try signedInLab(cli)
        let token = try tokenFile(cli, "lab")
        let out = try cli.run(["remove", "lab"])
        #expect(out.status == 0, "\(shown(out.stderr))")
        #expect(shown(out.stdout).contains("Removed 'lab'."))
        #expect(try !labels(cli).contains("lab"))
        #expect(!FileManager.default.fileExists(atPath: token.path))
    }

    @Test func anAccountMadeMainAfterARefusalIsStillRefusedAndClearMainLetsItGo() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try signedInLab(cli)
        #expect(try cli.run(["config", "set-main", "lab"]).status == 0)
        #expect(try cli.run(["remove", "lab"]).status == 1)
        #expect(try cli.run(["config", "clear-main", "lab"]).status == 0)
        let out = try cli.run(["remove", "lab"])
        #expect(out.status == 0, "\(shown(out.stderr))")
        #expect(try !labels(cli).contains("lab"))
    }
}

extension FolderAccountsCLITests {
    @Test func removingAMainFolderAccountWithNoTerminalRefusesAndChangesNothing() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try cli.run(["config", "set-main", "spare"]).status == 0)
        let before = try world(cli)
        let piped = try cli.run(["remove", "spare"], stdin: "spare\n")
        #expect(piped.status == 1)
        #expect(shown(piped.stderr).contains(Messages.removeMainNeedsTerminal("spare")))
        #expect(try world(cli) == before)
        #expect(cli.read("links.json").contains("spare"))

        let typed = try cli.runOnTerminal(["remove", "spare"])
        #expect(typed.status == 0, "\(shown(typed.stderr))")
        #expect(try !labels(cli).contains("spare"))
    }
}

/// A `remove` waiting on the pick lock finishes when another `remove` of the same label went
/// first, and stops with nothing deleted when the label names another account by then.
extension TokenAccountsCLITests {
    @Test func aRemoveThatLosesTheRaceToAnotherRemoveOfTheLabelStillFinishes() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try signedInLab(cli)
        let token = try tokenFile(cli, "lab")
        let lock = try holdPickLock(cli)
        defer { lock.release() }
        let taken = try #require(pickLockChanged(cli))
        // Both read `lab` and wait for the lock; the second starts once the first waits there.
        let first = try WaitingRemove(cli)
        defer { first.end() }
        let firstCame = try #require(
            cameToPickLock(cli, since: taken, first), "\(noArrival(first))")
        let second = try WaitingRemove(cli)
        defer { second.end() }
        _ = try #require(cameToPickLock(cli, since: firstCame, second), "\(noArrival(second))")
        // One removes it while the other still waits.
        lock.release()
        for remove in [first, second] {
            let out = try #require(remove.wait())
            #expect(out.status == 0, "\(shown(out.stderr))")
            #expect(shown(out.stdout).contains("Removed 'lab'."))
        }
        #expect(try !labels(cli).contains("lab"))
        #expect(!FileManager.default.fileExists(atPath: token.path))
    }

    @Test func aRemoveThatFindsAnotherAccountUnderTheLabelStopsAndDeletesNothing() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try signedInLab(cli)
        let token = try tokenFile(cli, "lab")
        let store = ConfigStore(context: ToolContext(home: cli.home, ambient: [:]))
        let key = try #require(try store.loadRequired().account("lab")?.accountKey)
        let lock = try holdPickLock(cli)
        defer { lock.release() }
        let taken = try #require(pickLockChanged(cli))
        let remove = try WaitingRemove(cli)
        defer { remove.end() }
        // The remove reads `lab` and waits for the lock.
        _ = try #require(cameToPickLock(cli, since: taken, remove), "\(noArrival(remove))")
        // Meanwhile `lab` was removed and added again: another account under the same label.
        var config = try store.loadRequired()
        let index = try #require(config.accounts.firstIndex { $0.label == "lab" })
        config.accounts[index] = Account(label: "lab", kind: Kind.token, role: Role.pool)
        try store.save(config, backup: true)
        #expect(try store.loadRequired().account("lab")?.accountKey != key)
        let before = dataFiles(cli)
        let launchFiles = launchFileCount(cli)
        #expect(launchFiles > 0)
        lock.release()
        let out = try #require(remove.wait())
        #expect(out.status == 1)
        #expect(shown(out.stderr).contains("changed while remove waited, so nothing was changed"))
        #expect(dataFiles(cli) == before)
        #expect(FileManager.default.fileExists(atPath: token.path))
        #expect(launchFileCount(cli) == launchFiles)
    }
}
