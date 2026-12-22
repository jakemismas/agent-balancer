import Foundation

/// The one lock that serializes picks, runs and token changes.
enum PickLock {
    /// Takes the pick lock, waiting up to `wait` seconds. Throws `Messages.pickBusy` when another
    /// holder keeps it past the wait, so every taker gives callers the same text.
    static func take(context: ToolContext, wait: TimeInterval) throws -> FileLock {
        let writer = NoFollowWriter(root: context.dataRoot)
        guard
            let lock = try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.pickLockName, wait: wait)
        else { throw ToolError(Messages.pickBusy) }
        return lock
    }
}
