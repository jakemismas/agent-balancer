import Foundation
import Testing

@testable import Core

/// A pick that finds no registry saved, because `uninstall` removed the data folder while the pick
/// ran, stops with the setup text and makes no file or folder again.
@Suite struct PickNoRegistryTests {
    /// Removes the whole data folder the first time the pick asks the clock while it holds the
    /// pick lock, which is the moment its end-of-pick rebuild is registered.
    final class Uninstall: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        let root: URL

        init(root: URL) { self.root = root }

        func run() {
            lock.lock()
            defer { lock.unlock() }
            let held = root.appendingPathComponent("locks/pick.lock").path
            guard !done, FileManager.default.fileExists(atPath: held) else { return }
            done = true
            try? FileManager.default.removeItem(at: root)
        }

        var removed: Bool { lock.withLock { done } }
    }

    @Test func aPickWhoseDataFolderGoesWhileItHoldsTheLockStopsAndLeavesNoFolder() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_in")
        try t.fakeProbe("ok.jsonl")
        let context = t.context
        var config = Config(accounts: [
            Account(
                label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                expectedPlanTier: "max_20x")
        ])
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)

        let uninstall = Uninstall(root: context.dataRoot)
        var service = PickService(context: context)
        service.clock = {
            uninstall.run()
            return Date()
        }
        #expect(throws: ToolError.self) { _ = try service.answer(PickRequest()) }
        #expect(uninstall.removed)
        #expect(!FileManager.default.fileExists(atPath: context.dataRoot.path))
    }
}
