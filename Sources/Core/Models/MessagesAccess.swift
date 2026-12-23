import Foundation

extension Messages {
    /// What every command that opens a folder of the tool's says when the folder's access list
    /// lets another user or group in, or cannot be read. The folder opened as a real folder, so
    /// plain `chmod -N` acts on it. It names the fix and no next command, since after a saved
    /// token the next one is not the one that ran.
    public static func folderSharedByAccessList(_ place: String) -> String {
        "Refused `\(place)`: its access list lets another user or group in, or cannot be read. "
            + unlockingFirst(place, then: "`chmod -N \(place)` in Terminal.")
    }

    /// The last sentence of a text for an entry `lstat` cannot check, which may be a link:
    /// `chmod -h -N` opens the entry, so it fails when the entry's mode denies its owner `read`,
    /// which `chmod -h 600` or `chmod -h 700` clears, and when its own access list does. Plain
    /// `chmod -N` acts on what a link points to, so it is named only for an entry that `readlink`
    /// shows is no link.
    public static let ownListBlocksOne =
        "If `chmod -h -N` says Permission denied, a mode that denies you read is cleared by `chmod -h 600` (file) or `chmod -h 700` (folder), a list by plain `chmod -N` if `readlink` prints nothing; else move it aside."

    /// The same for a text that names a count or a list of entries, any of which may be one.
    public static let ownListBlocksEach =
        "Where `chmod -h -N` says Permission denied, a mode that denies you read is cleared by `chmod -h 600` (file) or `chmod -h 700` (folder), a list by plain `chmod -N` where `readlink` prints nothing; else move it aside."

    static func ownListBlocks(one: Bool) -> String { one ? ownListBlocksOne : ownListBlocksEach }

    /// The start of a fix for a folder of the tool's whose commands a lock or an append-only
    /// flag on it would refuse with Operation not permitted: the `chflags` that clears both,
    /// then `rest`.
    static func unlockingFirst(_ place: String, then rest: String) -> String {
        "Run `chflags nouchg,nouappnd \(place)` first if it is locked, then " + rest
    }

    /// The skip reason of a folder account whose shared links are not made: what `run` and a pick
    /// row say, with the command that makes them.
    public static func notLinkedReason(_ label: String) -> String {
        "not linked. Run `agent-balancer link \(Display.safe(label, limit: 32))` in Terminal."
    }

    /// What every command that would start `claude`, and the menu app's lookup of the command
    /// line tool, says when the access list of the binary's real target, the file that the path
    /// at `shown` resolves to, lets another user or group change it or cannot be read. `fix` is
    /// the sentence that clears that list.
    public static func programSharedByAccessList(_ shown: String, fix: String) -> String {
        "Refused \(shown): its real target's access list lets another user or group change it, or cannot be read. \(fix)"
    }

    /// What every command that would start `claude` says when the binary at `shown` is not an
    /// executable owned by the user or root, or can be written by group or others. `fix` is the
    /// sentence that takes that write off, when one is known to.
    public static func programRefused(_ shown: String, fix: String?) -> String {
        "Refused \(shown): it must be an executable owned by you or root and not writable by group or others."
            + (fix.map { " " + $0 } ?? "")
    }

    /// The same for `~/.local/bin` when the folder is the one refused.
    public static func programFolderRefused(_ shown: String, fix: String?) -> String {
        "Refused \(shown): its folder must be owned by you or root and not writable by group or others."
            + (fix.map { " " + $0 } ?? "")
    }

    /// The same for `~/.local/bin` when the binary sits there.
    public static func programFolderSharedByAccessList(_ shown: String, fix: String) -> String {
        "Refused \(shown): its folder's access list lets another user or group change it, or cannot be read. \(fix)"
    }

    /// What every command that would start `claude` says when the folder that holds the binary's
    /// real target, `place` as a person types it, is not owned by the user or root or is writable
    /// by group or others. `fix` is the sentence that clears that mode, when one is known to.
    public static func programTargetFolderRefused(_ shown: String, _ place: String, fix: String?)
        -> String
    {
        "Refused \(shown): its real target's folder `\(place)` must be owned by you or root and not writable by others."
            + (fix.map { " " + $0 } ?? "")
    }

    /// The same when the access list of that folder lets another user or group change it, or
    /// cannot be read. `fix` is the sentence that clears that list.
    public static func programTargetFolderSharedByAccessList(
        _ shown: String, _ place: String, fix: String
    ) -> String {
        "Refused \(shown): the access list of its real target's folder `\(place)` lets another user or group change it, or cannot be read. \(fix)"
    }

    /// What every command that would start `claude`, and the menu app's lookup of the command
    /// line tool, says when the lookup of what `what` names stops: the binary (`it`),
    /// `~/.local/bin` or the folder that holds the real target. `because` says where, when a step
    /// can be named, and `fix` is the command that lets the lookup through, when one is known to.
    public static func programUnchecked(
        _ shown: String, what: String, because: String?, fix: String?
    ) -> String {
        let why = because.map { ", because " + $0 } ?? ""
        return "Refused \(shown): \(what) cannot be checked\(why)." + (fix.map { " " + $0 } ?? "")
    }

    /// What every command that opens a folder of the tool's says when it refuses the folder, with
    /// its fix. A link is never given a `chmod`, which would act on what it points to.
    public static func folderRefused(_ place: String, _ why: NoFollowWriter.FolderRefusal)
        -> String
    {
        switch why {
        case .linkOrNotFolder:
            return
                "Refused `\(place)`: it is a link or not a folder, and the tool never follows a link. Move what is there out of the way, or move the folder a link points to back in its place."
        case .cannotOpen:
            return "Refused `\(place)`: it cannot be opened or searched. "
                + unlockingFirst(
                    place, then: "`chmod -N \(place)`, then `chmod 700 \(place)` in Terminal.")
        case .cannotMake:
            guard let cut = place.lastIndex(of: "/"), place != NoFollowWriter.dataFolderPlace
            else { return "Refused `\(place)`: it is missing and could not be made." }
            let above = String(place[..<cut])
            return "Refused `\(place)`: it is missing and could not be made in `\(above)`. "
                + unlockingFirst(
                    above, then: "`chmod -N \(above)`, then `chmod 700 \(above)` in Terminal.")
        case .notYours:
            return
                "Refused `\(place)`: it belongs to another user, so the tool does not use it. Move it out of the way."
        case .widerThanPrivate:
            return "Refused `\(place)`: it is wider than 0700. "
                + unlockingFirst(place, then: "`chmod 700 \(place)` in Terminal.")
        case .sharedByAccessList:
            return folderSharedByAccessList(place)
        }
    }

    /// What a check before a write says about a folder of the tool's in which the tool cannot make
    /// and delete what it writes there, as an entry that denies the user adding or deleting
    /// files makes.
    public static func folderNotWritable(_ place: String) -> String {
        "Refused `\(place)`: the tool cannot make and delete what it writes in it. "
            + unlockingFirst(
                place, then: "`chmod -N \(place)`, then `chmod 700 \(place)` in Terminal.")
    }

    /// What a command says about a folder of the tool's it cannot mark as excluded from backups,
    /// as an entry that denies the user writing its extended attributes makes.
    static func notExcludedFromBackup(_ place: String) -> String {
        "Refused `\(place)`: it cannot be marked as excluded from backups. "
            + unlockingFirst(place, then: "`chmod -N \(place)` in Terminal.")
    }

    /// What a probe says about its folder when it holds something the tool did not make there.
    static func holdsForeignEntry(_ place: String, _ entry: String) -> String {
        "Refused `\(place)`: it holds `\(Display.safe(entry, limit: 48))`, which is not a probe folder. Move what the tool did not make out of it."
    }

    /// What a check before a write says about a name the tool writes that is not a regular file
    /// of the user's, which the writer never replaces or follows.
    public static func notReplaceable(_ place: String) -> String {
        fileRefused("`\(place)`", place, .notRegular, "replace or delete it")
    }

    /// What the writer says about a file of the tool's that has another name, which a write
    /// through it would change too.
    public static func hardLinked(_ place: String) -> String {
        "Refused `\(place)`: it is also linked under another name. Run `mv \(place) \(place).old` in Terminal, then run the command again."
    }

    /// What a check before a write says about a file of the tool's that a later step replaces or
    /// deletes and could not, by the cause, with its fix. `subject` is what the text calls the
    /// file and `path` the path its commands take, which differ only for a launch file, named by
    /// its folder; `action` is what the tool could not do. A `glob` path, such as a launch
    /// file's `<folder>/l-*.json`, may match a link, so each command keeps `-h`, and a text that
    /// names `chmod -h -N` ends with `ownListBlocksEach`.
    public static func fileRefused(
        _ subject: String, _ path: String, _ why: NoFollowWriter.FileRefusal, _ action: String,
        glob: Bool = false
    ) -> String {
        switch why {
        case .notRegular:
            let use = action == "read it" ? "read" : "write"
            return
                "Refused \(subject): it is not a regular file of yours, so the tool does not \(use) it. Move it out of the way."
        case .flagged(let flags):
            return flagged(subject, path, flags, action, glob: glob)
        case .deleteDenied:
            return glob
                ? "Refused \(subject): its access list does not let the tool \(action). Run `chmod -h -N \(path)` in Terminal. \(ownListBlocksEach)"
                : "Refused \(subject): its access list does not let the tool \(action). Run `chmod -N \(path)` in Terminal."
        case .unchecked:
            return
                "Refused \(subject): it cannot be checked, so the tool cannot tell whether it can \(action). Run `chmod -h -N \(path)` in Terminal. \(ownListBlocksOne)"
        }
    }

    /// What a check says about a file or folder of the tool's that a flag locks: the user's own
    /// flags with the `chflags` that clears them, or a system flag, which only an administrator
    /// can clear. A `glob` path may match a link, so `chflags -h` keeps to each entry itself.
    public static func flagged(
        _ subject: String, _ path: String, _ flags: NoFollowWriter.FileFlags, _ action: String,
        glob: Bool = false
    ) -> String {
        guard !flags.user.isEmpty else {
            return
                "Refused \(subject): a system flag on it does not let the tool \(action), and only an administrator can clear that flag."
        }
        let names = flags.user.map { "`\($0)`" }.joined(separator: " and ")
        let noun = flags.user.count == 1 ? "flag" : "flags"
        let clear = flags.user.map { "no" + $0 }.joined(separator: ",")
        let also =
            flags.system
            ? " A system flag is also set, which only an administrator can clear." : ""
        let command = glob ? "chflags -h" : "chflags"
        return
            "Refused \(subject): it has the \(names) \(noun) set, so the tool cannot \(action). Run `\(command) \(clear) \(path)` in Terminal.\(also)"
    }

    /// What `doctor` says about a file or folder of the tool's that only a flag locks, so that
    /// every save over or in it fails, with the `chflags` that clears it.
    public static func doctorLocked(
        _ place: String, _ flags: NoFollowWriter.FileFlags, folder: Bool
    ) -> String {
        flagged(
            "`\(place)`", place, flags,
            folder ? "make and delete what it writes in it" : "replace or delete it")
    }

    /// What a check before a write says about a folder of the tool's whose new files and
    /// folders take an inherited access list entry that keeps the tool from reading, writing or
    /// checking them, as one that denies the user `read`, `write` or `readsecurity` does.
    /// `chmod -N` on the folder drops the inheritable entry.
    public static func folderGivesClosedFiles(_ place: String) -> String {
        "Refused `\(place)`: what the tool makes in it takes an access list that keeps the tool from reading, writing or checking it. Run `chmod -N \(place)` in Terminal."
    }

    /// What a write or a check says when the volume has no room left for what the tool makes.
    public static let diskFull =
        "The disk that holds `~/.agent-balancer` is full. Free some space, then run the command again."

    /// What `unlink` adds when the record of the links could not be saved after the links were
    /// taken out: the same command finishes it.
    static func linksGoneRunAgain(_ label: String) -> String {
        "The links of '\(Display.safe(label, limit: 32))' are already removed, only the record of them stays. Run `agent-balancer unlink \(label)` again to finish."
    }

    /// What a lock says when the volume refuses file locks altogether, as a network volume
    /// mounted without them does.
    public static let locksNotSupported =
        "The volume that holds `~/.agent-balancer` does not support file locks, which the tool needs."

    /// What a check says when another command's cleanup deleted its check file twice in a row.
    public static func checkFileVanished(_ place: String) -> String {
        "Another command's cleanup deleted the file this check made in `\(place)`. Run the command again."
    }

    /// What a check before a read says about a file of the tool's that the reader cannot open,
    /// by an access list entry or by its mode. A `glob` path is named as `fileRefused` names one.
    public static func fileNotReadable(_ subject: String, _ path: String, glob: Bool = false)
        -> String
    {
        glob
            ? "Refused \(subject): the tool cannot read it. Run `chmod -h -N \(path)`, then `chmod -h 600 \(path)` in Terminal. \(ownListBlocksEach)"
            : "Refused \(subject): the tool cannot read it. Run `chmod -N \(path)`, then `chmod 600 \(path)` in Terminal."
    }

    /// What a check before a read says about a file of the tool's larger than the tool reads.
    public static func fileTooLarge(_ subject: String) -> String {
        "Refused \(subject): it is larger than any file the tool writes there. Move it out of the way."
    }
}
