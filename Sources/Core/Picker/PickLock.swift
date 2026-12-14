import Foundation

/// The one lock that serializes picks, runs and token changes.
enum PickLock {
    /// Takes the pick lock, waiting up to `wait` seconds. Throws a `ToolError` with `busy` when
    /// another holder keeps it past the wait.
    static func take(context: ToolContext, wait: TimeInterval, busy: String) throws -> FileLock {
        let writer = NoFollowWriter(root: context.dataRoot)
        guard
            let lock = try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.pickLockName, wait: wait)
        else { throw ToolError(busy) }
        return lock
    }
}
