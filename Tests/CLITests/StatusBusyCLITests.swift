import Foundation
import Testing

@testable import Core

/// `status` and `signin-check` exit 1 with a plain busy line while another command holds the
/// history lock past the 30 second wait.
@Suite struct StatusBusyCLITests {
    static let busyLine = "status busy: another command is updating the status. Try again."

    func setUp() throws -> CLIHome {
        let cli = try CLIHome()
        try cli.fakeFixture("logged_in")
        let context = SignInState.context(cli)
        let config = Config(accounts: [
            Account(
                label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                expectedPlanTier: "max_20x")
        ])
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        return cli
    }

    @Test func statusExitsOneWithTheBusyLineWhileTheHistoryLockIsHeld() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let writer = NoFollowWriter(root: cli.dataRoot)
        let lock = try #require(
            try writer.acquireLock(
                folders: Layout.locksFolders, name: StatusBuilder.lockName, wait: 5))
        defer { lock.release() }
        let out = try cli.run(["status", "--json", "--cached"])
        #expect(out.status == 1)
        #expect(String(decoding: out.stderr, as: UTF8.self).contains(Self.busyLine))
        #expect(out.stdout.isEmpty)
        lock.release()
        let later = try cli.run(["status", "--json", "--cached"])
        #expect(later.status == 0)
    }
}
