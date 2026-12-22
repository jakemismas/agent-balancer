import Foundation
import Testing

@testable import Core

/// A pick or a run on a thread of its own, so the test can act while it waits for the pick lock.
private final class BackgroundCall<Answer: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private let ended = DispatchSemaphore(value: 0)
    private var outcome: Result<Answer, Error>?

    init(_ call: @escaping @Sendable () throws -> Answer) {
        let thread = Thread { [self] in
            let result = Result { try call() }
            lock.lock()
            outcome = result
            lock.unlock()
            ended.signal()
        }
        thread.stackSize = 1 << 20
        thread.start()
    }

    /// The call's outcome once it has ended, or nil when it still runs after five minutes.
    func wait() -> Result<Answer, Error>? {
        guard ended.wait(timeout: .now() + 300) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return outcome
    }
}

/// The second read under the pick lock: an edit of the default folder's settings or of a folder
/// account's links, made while the pick's probes run or while it waits for the lock, keeps an
/// account out with the reason it would have had before the probes. `run` refuses the same way.
extension PickServiceTests {
    static let sharedHook =
        #""hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo one"}]}]}"#

    /// A home with linked folder accounts `folders`, each signed in in its own folder under its
    /// own email, and with `others` also the login account `main` and the token account `tok`.
    /// No account has a reading, so a pick probes each one before it comes to its lock.
    func recheckHome(folders: [String], others: Bool) throws -> TestHome {
        let base = FolderAccountsTests()
        let (t, context) = try base.setUp(
            folders: folders, extra: others ? [login(), token("tok")] : [])
        let store = ConfigStore(context: context)
        var config = try store.loadRequired()
        for index in config.accounts.indices where config.accounts[index].kind == Kind.folder {
            config.accounts[index].email = "\(config.accounts[index].label)@example.com"
        }
        try store.save(config)
        if others { _ = try t.makeTokenFile(label: "tok", secret: Canaries.oauthRealShape()) }
        for label in folders {
            _ = try base.link(context, label)
            let dir = try FolderPaths.configDir(context: context, label: label).path
            try t.fake(
                "auth-folder-\(label).json",
                #"{"loggedIn":true,"email":"\#(label)@example.com","planTier":"max_20x","configDirectory":"\#(dir)"}"#
            )
        }
        return t
    }

    func settingsFile(_ t: TestHome) -> URL {
        t.home.appendingPathComponent(".claude/settings.json")
    }

    /// The change time of the file of the lock `name`; a command that comes to the lock sets its
    /// mode.
    func lockStamp(_ t: TestHome, _ name: String) -> timespec? {
        let path = (Layout.locksFolders + [name]).reduce(t.context.dataRoot) {
            $0.appendingPathComponent($1)
        }.path
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return info.st_ctimespec
    }

    /// Polls `condition` for at most five minutes.
    func waitUntil(_ condition: () -> Bool) -> Bool {
        for _ in 0..<6000 {
            if condition() { return true }
            usleep(50_000)
        }
        return condition()
    }

    /// Makes `call` while the test holds the lock `name`, the pick lock by default: its checks before
    /// the lock finish, it comes to the lock, `edit` runs, and then the test lets the lock go.
    func aroundAnEdit<Answer: Sendable>(
        _ t: TestHome, at name: String = Layout.pickLockName, edit: () throws -> Void,
        call: @escaping @Sendable (PickService) throws -> Answer
    ) throws -> Answer {
        var service = PickService(context: t.context)
        service.lockWaitSeconds = 300
        let lock = try #require(
            try NoFollowWriter(root: t.context.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: name, wait: 0))
        var holding = true
        defer { if holding { lock.release() } }
        let taken = try #require(lockStamp(t, name))
        let waiting = BackgroundCall { [service] in try call(service) }
        try #require(
            waitUntil {
                guard let now = lockStamp(t, name) else { return false }
                return now.tv_sec != taken.tv_sec || now.tv_nsec != taken.tv_nsec
            })
        try edit()
        lock.release()
        holding = false
        return try #require(waiting.wait()).get()
    }

    func pickAroundAnEdit(
        _ t: TestHome, _ request: PickRequest = PickRequest(), edit: () throws -> Void
    ) throws -> PickResult {
        try aroundAnEdit(t, edit: edit) { try $0.pick(request) }
    }

    /// The error `run <label>` ends with around `edit`, or nil when it gave a launch.
    func runErrorAroundAnEdit(
        _ t: TestHome, _ label: String, at name: String = Layout.pickLockName,
        edit: () throws -> Void
    ) throws -> ToolError? {
        do {
            _ = try aroundAnEdit(t, at: name, edit: edit) {
                try $0.prepareRun(label: label, arguments: [])
            }
            return nil
        } catch let error as ToolError {
            return error
        }
    }

    func reasons(_ result: PickResult) -> [String: String] {
        Dictionary(uniqueKeysWithValues: result.candidates.map { ($0.label, $0.reason) })
    }

    func savedSettings(_ t: TestHome) throws -> SettingsMemory? {
        let url = t.context.dataRoot.appendingPathComponent("state/current.json")
        return try EventLog.decoder().decode(CurrentFile.self, from: Data(contentsOf: url))
            .settings
    }

    func openLeases(_ t: TestHome) throws -> [Lease] {
        try LeaseStore(context: t.context).current(now: Date(), leaseMinutes: 60)
    }

    @Test func aKeyHelperAddedWhileThePickWaitsKeepsEveryClaudeAccountOut() throws {
        let t = try recheckHome(folders: ["spare"], others: true)
        let answer = try pickAroundAnEdit(t) {
            try #"{"apiKeyHelper":"/bin/echo",\#(Self.sharedHook)}"#.write(
                to: settingsFile(t), atomically: true, encoding: .utf8)
        }
        #expect(answer.label == nil)
        let key = "settings carry an API key or key helper"
        #expect(reasons(answer) == ["main": key, "tok": key, "spare": key])
        #expect(answer.env == nil && answer.args == nil)
        #expect(launchFiles(t).isEmpty)
        #expect(try openLeases(t).isEmpty)
        // The status the pick rebuilt holds the second read.
        #expect(try savedSettings(t)?.carriesKey == true)
    }

    @Test func aHookRemovedWhileThePickWaitsKeepsTheLoginAndTokenAccountsOut() throws {
        let t = try recheckHome(folders: ["spare"], others: true)
        let answer = try pickAroundAnEdit(t) {
            try #"{"hooks":{}}"#.write(to: settingsFile(t), atomically: true, encoding: .utf8)
        }
        #expect(answer.label == nil)
        #expect(
            reasons(answer) == [
                "main": Messages.settingsChanged, "tok": Messages.settingsChanged,
                "spare": Messages.settingsChangedAll,
            ])
        #expect(launchFiles(t).isEmpty)
        #expect(try openLeases(t).isEmpty)
        #expect(try savedSettings(t)?.issue == "changed")
    }

    @Test func aFolderLinkReplacedWhileThePickWaitsKeepsOnlyThatFolderOut() throws {
        let t = try recheckHome(folders: ["spare", "other"], others: false)
        // With nothing changed the pick would take `first`; its link is the one replaced.
        let before = try PickService(context: t.context).pick(PickRequest(dryRun: true))
        let first = try #require(before.label)
        let second = first == "spare" ? "other" : "spare"
        #expect(before.candidates.filter { !$0.eligible }.isEmpty)
        let link = try FolderPaths.configDir(context: t.context, label: first)
            .appendingPathComponent("CLAUDE.md")
        let answer = try pickAroundAnEdit(t) {
            try FileManager.default.removeItem(at: link)
            try FileManager.default.createSymbolicLink(
                at: link, withDestinationURL: t.home.appendingPathComponent("elsewhere"))
        }
        #expect(answer.label == second)
        #expect(reasons(answer)[first] == "link broken")
        #expect(answer.candidates.first { $0.label == second }?.eligible == true)
        #expect(try openLeases(t).map(\.label) == [second])
    }

    @Test func aDryRunRechecksTooAndASkipFoundBeforeTheProbesStands() throws {
        let t = try recheckHome(folders: ["spare"], others: true)
        let answer = try pickAroundAnEdit(t, PickRequest(exclude: ["tok"], dryRun: true)) {
            try #"{"hooks":{}}"#.write(to: settingsFile(t), atomically: true, encoding: .utf8)
        }
        #expect(answer.label == nil)
        #expect(
            reasons(answer) == [
                "main": Messages.settingsChanged, "tok": "excluded by caller",
                "spare": Messages.settingsChangedAll,
            ])
        #expect(try openLeases(t).isEmpty)
    }

    /// Settings that stop parsing while the pick waits refuse every Claude account, as they
    /// would before the probes.
    @Test func settingsThatNoLongerParseKeepEveryClaudeAccountOut() throws {
        let t = try recheckHome(folders: ["spare"], others: true)
        let answer = try pickAroundAnEdit(t) {
            try "{".write(to: settingsFile(t), atomically: true, encoding: .utf8)
        }
        #expect(answer.label == nil)
        let unreadable = HookRecord(context: t.context).currentState().issue
        #expect(unreadable == "settings.json could not be read or parsed.")
        #expect(reasons(answer) == ["main": unreadable, "tok": unreadable, "spare": unreadable])
        #expect(launchFiles(t).isEmpty)
        #expect(try openLeases(t).isEmpty)
    }

    /// An edit of the settings while `run` waits refuses each kind: on the old verdict while no
    /// reader has seen the edit, and on the new one once a reader has.
    @Test(arguments: ["main", "tok", "spare"])
    func aSettingsEditWhileARunWaitsStartsNothing(label: String) throws {
        let t = try recheckHome(folders: ["spare"], others: true)
        let helper = #"{"apiKeyHelper":"/bin/echo",\#(Self.sharedHook)}"#
        let unseen = try #require(
            try runErrorAroundAnEdit(t, label) {
                try helper.write(to: settingsFile(t), atomically: true, encoding: .utf8)
            })
        #expect(unseen.code == .settingsChanged)
        #expect(unseen.message == Messages.settingsNotChecked)

        let u = try recheckHome(folders: ["spare"], others: true)
        let key = try #require(
            try runErrorAroundAnEdit(u, label) {
                try helper.write(to: settingsFile(u), atomically: true, encoding: .utf8)
                _ = try HookRecord(context: u.context).readSettings()
            })
        #expect(key.code == .keyInSettings)
        #expect(key.message == "settings carry an API key or key helper")

        let v = try recheckHome(folders: ["spare"], others: true)
        let hooks = try #require(
            try runErrorAroundAnEdit(v, label) {
                try #"{"hooks":{}}"#.write(to: settingsFile(v), atomically: true, encoding: .utf8)
                _ = try HookRecord(context: v.context).readSettings()
            })
        #expect(hooks.code == .settingsChanged)
        #expect(
            hooks.message
                == (label == "spare" ? Messages.settingsChangedAll : Messages.settingsChanged))
        for home in [t, u, v] {
            #expect(launchFiles(home).isEmpty)
            #expect(try openLeases(home).isEmpty)
        }
    }

    /// A link of the account replaced while `run` waits refuses it; another account's link does
    /// not, and neither does a wait with no edit.
    @Test func aFolderLinkReplacedWhileARunWaitsStartsNothing() throws {
        let edits: [(label: String?, refused: Bool)] = [
            ("spare", true), ("other", false), (nil, false),
        ]
        for (edited, refused) in edits {
            let t = try recheckHome(folders: ["spare", "other"], others: false)
            let error = try runErrorAroundAnEdit(t, "spare") {
                guard let edited else { return }
                let link = try FolderPaths.configDir(context: t.context, label: edited)
                    .appendingPathComponent("CLAUDE.md")
                try FileManager.default.removeItem(at: link)
                try FileManager.default.createSymbolicLink(
                    at: link, withDestinationURL: t.home.appendingPathComponent("elsewhere"))
            }
            #expect(error?.message == (refused ? "link broken" : nil), "\(edited ?? "no edit")")
            #expect(launchFiles(t).count == (refused ? 0 : 1))
            #expect(try openLeases(t).map(\.label) == (refused ? [] : ["spare"]))
        }
    }

    /// `run` copies the folder's trust before it comes to the pick lock, and waits as long as another
    /// copy holds the trust lock. The checks under the pick lock follow both waits, so they see an
    /// edit made in this one too, and until then there is no launch file and no lease.
    @Test func anEditWhileARunCopiesTrustStartsNothing() throws {
        let here = try #require(FileFacts.resolve(FileManager.default.currentDirectoryPath))
        let edits: [(refusal: String?, make: (TestHome) throws -> Void)] = [
            (
                Messages.settingsNotChecked,
                {
                    try #"{"hooks":{}}"#.write(
                        to: self.settingsFile($0), atomically: true, encoding: .utf8)
                }
            ),
            (
                "link broken",
                {
                    let link = try FolderPaths.configDir(context: $0.context, label: "spare")
                        .appendingPathComponent("CLAUDE.md")
                    try FileManager.default.removeItem(at: link)
                    try FileManager.default.createSymbolicLink(
                        at: link, withDestinationURL: $0.home.appendingPathComponent("elsewhere"))
                }
            ), (nil, { _ in }),
        ]
        for (refusal, make) in edits {
            let t = try recheckHome(folders: ["spare"], others: true)
            try t.fake("version.txt", "2.1.354 (Claude Code)\n")
            let config = try ConfigStore(context: t.context).loadRequired()
            let lock = TrustCarry.lockName(try #require(config.account("spare")), root: here)
            let error = try runErrorAroundAnEdit(t, "spare", at: lock) {
                #expect(launchFiles(t).isEmpty)
                #expect(try openLeases(t).isEmpty)
                // No other command waits for the pick lock while this one copies.
                let pick = try NoFollowWriter(root: t.context.dataRoot).acquireLock(
                    folders: Layout.locksFolders, name: Layout.pickLockName, wait: 0)
                #expect(pick != nil)
                pick?.release()
                try make(t)
            }
            #expect(error?.message == refusal)
            #expect(launchFiles(t).count == (refusal == nil ? 1 : 0), "\(refusal ?? "no edit")")
            #expect(try openLeases(t).map(\.label) == (refusal == nil ? ["spare"] : []))
        }
    }

    @Test func unchangedSettingsGiveTheSameAnswerAndStartNoMoreChildren() throws {
        // One reset time for both homes, since the reason of the pick shows it to the minute.
        let probed = Date()
        let plain = try recheckHome(folders: ["spare"], others: true)
        try plain.fakeProbe("ok.jsonl", now: probed)
        let calls = plain.fakeLines("args.log").count
        let alone = try PickService(context: plain.context).pick(PickRequest(dryRun: true))
        let aloneCalls = plain.fakeLines("args.log").count - calls

        let held = try recheckHome(folders: ["spare"], others: true)
        try held.fakeProbe("ok.jsonl", now: probed)
        let heldBefore = held.fakeLines("args.log").count
        var atTheLock = 0
        let answer = try pickAroundAnEdit(held, PickRequest(dryRun: true)) {
            atTheLock = held.fakeLines("args.log").count
        }
        let after = held.fakeLines("args.log")
        #expect(answer.label == alone.label && answer.label != nil)
        #expect(answer.candidates.map(\.label) == alone.candidates.map(\.label))
        #expect(answer.candidates.map(\.eligible) == alone.candidates.map(\.eligible))
        #expect(reasons(answer) == reasons(alone))
        #expect(after.count - heldBefore == aloneCalls)
        // Under the lock only the sign-in checks of `main` (its JSON and text forms) and of
        // `spare` run again: the second read of the settings and the links starts no child.
        #expect(
            after.dropFirst(atTheLock).sorted()
                == ["auth status --json", "auth status --json", "auth status --text"])
        #expect(try savedSettings(held) == SettingsMemory())
    }
}
