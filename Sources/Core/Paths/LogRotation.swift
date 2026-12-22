import Foundation

/// A log the tool appends to keeps one older copy: before a line that would take the log past
/// `logCap` bytes, the log moves to `<name>.1`, replacing the copy there. The rename of that move
/// is the one write call the safety scan lets through in this file, on its own line only.
extension NoFollowWriter {
    /// The most bytes a log holds: 1 MiB.
    static let logCap = 1_048_576

    /// The name of a log's one older copy.
    static func olderCopy(of name: String) -> String { name + ".1" }

    /// Runs before a full log moves to its copy, once every check passed, so a test can append
    /// to the log there as a writer that does not hold the lock would.
    static let beforeLogMove = WriteHook()

    /// Runs after a full log's first check and before it gets the mode an append gives and is
    /// checked again with its copy, so a test can swap either name there.
    static let beforeLogRecheck = WriteHook()

    /// Runs after a full log moved to its copy and before the line lands, so a test can stop
    /// there as a crash would.
    static let afterLogMove = WriteHook()

    /// Appends `data` to `<root>/<folders...>/<name>` as `append` does, after moving the file to
    /// its older copy when `data` would take it past `cap` bytes. Only a caller that holds the
    /// lock that orders the file's writers calls it, so no two moves race; a writer that only
    /// appends may run at any time, and its line lands whole in the file or in the copy.
    func appendRotating(_ data: Data, folders: [String], name: String, cap: Int = logCap) throws {
        try rotate(folders: folders, name: name, adding: data.count, cap: cap)
        try append(data, folders: folders, name: name)
    }

    /// Moves `<root>/<folders...>/<name>` to its older copy through the folder's no-follow handle
    /// when adding `count` bytes would take it past `cap`: only while it is a regular file of the
    /// user's with one link that holds something, and the copy is missing or is such a file too.
    /// First the file gets the mode and access list every append gives it, since the copy keeps
    /// them; then the name must still be that file, and the copy is checked, right before the
    /// move. On any doubt, or when the move fails, nothing moves. Returns whether it moved. What
    /// stays open, as for a whole-file write: an entry put at either name between that last check
    /// and the move is moved or replaced, never followed.
    @discardableResult
    func rotate(folders: [String], name: String, adding count: Int, cap: Int) throws -> Bool {
        try Paths.checkName(name)
        let copy = Self.olderCopy(of: name)
        guard let dir = try? Self.openFolder(root: root, folders: folders, create: false),
            dir >= 0
        else { return false }
        defer { close(dir) }
        var live = stat()
        guard fstatat(dir, name, &live, AT_SYMLINK_NOFOLLOW) == 0, Self.isLoneOwnFile(live),
            live.st_size > 0, Int(live.st_size) + count > cap
        else { return false }
        try Self.beforeLogRecheck.run(name)
        guard (try? append(Data(), folders: folders, name: name)) != nil else { return false }
        var checked = stat()
        guard fstatat(dir, name, &checked, AT_SYMLINK_NOFOLLOW) == 0, Self.isLoneOwnFile(checked),
            checked.st_dev == live.st_dev, checked.st_ino == live.st_ino
        else { return false }
        // The copy is checked last, so an entry put there has only the few calls before the move.
        var old = stat()
        let existed = fstatat(dir, copy, &old, AT_SYMLINK_NOFOLLOW) == 0
        guard existed ? Self.isLoneOwnFile(old) : errno == ENOENT else { return false }
        try Self.beforeLogMove.run(name)
        Self.trace.note(root, .changed(Self.joined(folders)))
        Self.trace.note(root, .file(Self.joined(folders + [copy]), existed ? .replace : .create))
        guard renameat(dir, name, dir, copy) == 0 else { return false }
        // The move survives a power cut only once its folder is synced.
        _ = Self.folderSync.call(name, dir)
        try Self.afterLogMove.run(name)
        return true
    }
}
