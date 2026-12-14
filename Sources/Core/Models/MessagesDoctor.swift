import Foundation

extension Messages {
    /// What `doctor` says about a folder of the tool's whose access list lets another user or
    /// group in, or cannot be read. What is in it is checked in the same run.
    public static func doctorFolderShared(_ place: String) -> String {
        "`\(place)` has an access list that lets another user or group in, or that cannot be read, so the tool refuses it. Run `chmod -N \(place)` in Terminal, then run `agent-balancer doctor` again."
    }

    /// What `doctor` says about a folder of the tool's that the folder checks refuse for its mode
    /// or its access list, both when both apply, or that cannot be opened, searched or checked,
    /// with the commands that clear it. What is in a folder it can open is checked in the same
    /// run; in one it cannot, once its commands have run.
    public static func doctorFolderProblem(
        _ place: String, _ problem: NoFollowWriter.FolderProblem, alsoShared: Bool = false
    ) -> String {
        switch problem {
        case .widerThanPrivate where alsoShared:
            return
                "`\(place)` is wider than 0700 and has an access list that lets another user or group in, or that cannot be read, so the tool refuses it. Run `chmod 700 \(place)` and `chmod -N \(place)` in Terminal, then run `agent-balancer doctor` again."
        case .widerThanPrivate:
            return
                "`\(place)` is wider than 0700, so the tool refuses it. Run `chmod 700 \(place)` in Terminal, then run `agent-balancer doctor` again."
        case .sharedByAccessList:
            return doctorFolderShared(place)
        case .cannotOpen:
            return
                "`\(place)` cannot be opened or searched, so the tool refuses it, and what is in it is checked once it opens. Run `chmod -N \(place)`, then `chmod 700 \(place)`, then run `agent-balancer doctor` again."
        case .cannotCheck:
            return
                "`\(place)` cannot be checked, so the tool cannot tell what it is, and what is in it is checked once it can. Run `chmod -h -N \(place)`, then `chmod -h 700 \(place)`, then run `agent-balancer doctor` again. \(ownListBlocksOne)"
        }
    }

    /// What `doctor` says about an entry where a folder of the tool's belongs that every command
    /// refuses without opening it: a link, which is never followed and never given a `chmod`, a
    /// file, or another user's folder, each with its fix. Nil for anything else.
    public static func doctorFolderNotUsed(_ place: String, _ entry: NoFollowWriter.PlaceEntry)
        -> String?
    {
        switch entry {
        case .link:
            return
                "`\(place)` is a link, which the tool never follows, so it refuses it. Move the folder the link points to back in its place, then run `agent-balancer doctor` again."
        case .notFolder:
            return
                "`\(place)` is not a folder, so the tool refuses it. Move it out of the way, then run `agent-balancer doctor` again."
        case .notYours:
            return
                "`\(place)` belongs to another user, so the tool refuses it. Move it out of the way, then run `agent-balancer doctor` again."
        default:
            return nil
        }
    }

    /// What `doctor` says about a folder of the user's where a Codex folder account's folder
    /// belongs that no account uses. It may still hold a sign-in, which only Codex signs out, and
    /// Codex keeps one there only while the folder's config file says so.
    public static func doctorFolderWithoutAccount(_ place: String) -> String {
        "`\(place)` belongs to no account and may still hold a Codex sign-in, which this tool never opens or deletes. To sign it out, run `CODEX_HOME=\(place) codex logout` in Terminal, but only while that folder's `config.toml` holds `cli_auth_credentials_store = \"file\"`: without it, Codex may sign out a sign-in kept elsewhere. Or delete the folder yourself."
    }

    /// What `doctor` says about a link, a file, another user's folder or an entry `lstat` cannot
    /// check where such a folder belongs, which the tool never opens or follows.
    public static func doctorEntryWithoutAccount(_ place: String) -> String {
        "`\(place)` belongs to no account and is not a folder this tool can check, so it never opens or follows it. Delete it yourself once you no longer need it; deleting a link leaves what it points to as it is."
    }

    /// What `doctor` says about the probe folder when it holds something that is not a probe's
    /// folder, which every probe refuses.
    public static func doctorHoldsForeignEntry(_ place: String) -> String {
        "`\(place)` holds something that is not a probe folder, so every probe refuses it. Move what the tool did not make out of it, then run `agent-balancer doctor` again."
    }

    /// What `doctor` says about a file of the tool's whose access list may let another user or
    /// group in. A file `lstat` showed is a regular file, so plain `chmod -N` acts on it; one
    /// `lstat` cannot check may be a link, so `-h` keeps `chmod` on the entry itself.
    public static func doctorFileProblem(
        _ place: String, _ problem: NoFollowWriter.FileListProblem
    ) -> String {
        switch problem {
        case .shared:
            return
                "`\(place)` has an access list that lets another user or group in, or that cannot be read. Run `chmod -N \(place)` in Terminal."
        case .unchecked:
            return
                "`\(place)` cannot be checked, so the tool cannot tell who can read it. Run `chmod -h -N \(place)`. \(ownListBlocksOne)"
        }
    }

    /// What `doctor` says about a token file whose access list lets another user or group in, or
    /// cannot be read. `lstat` showed a regular file, so plain `chmod -N` acts on it.
    public static func doctorTokenFileShared(_ place: String, label: String) -> String {
        "`\(place)` has an access list that lets another user or group in, or that cannot be read, so its token is not used, and another user may have read it. Run `chmod -N \(place)` in Terminal to use it again, or `agent-balancer login \(Display.safe(label, limit: 32))` to replace it."
    }

    /// What `doctor` says about a token file's name that `lstat` cannot check in a token folder
    /// the user can search, such as a file whose list denies the user `readsecurity`. A `login`
    /// refuses to replace such a file, so only the commands that clear its list are named.
    public static func doctorTokenFileUnchecked(_ place: String, label: String) -> String {
        "`\(place)` cannot be checked, so its token is not used, and another user may have read it. Run `chmod -h -N \(place)` to use it again. \(ownListBlocksOne)"
    }

    /// What a status row, `pick` and `run` say about a token account whose token file has an
    /// access list that lets another user or group in, or cannot be read or checked.
    public static func tokenFileShared(_ label: String) -> String {
        "The token file of '\(Display.safe(label, limit: 32))' may be readable by others, so its token is not used. Run `agent-balancer doctor` in Terminal."
    }

    /// What `doctor` says about a label's launch folder that holds a launch file whose access
    /// list lets another user or group in, or cannot be read or checked. Names only the folder,
    /// never a file, by a glob that may match a link, so `-h` keeps `chmod` on each entry itself.
    public static func doctorLaunchFilesShared(_ place: String) -> String {
        "Launch files in `\(place)` have an access list that lets another user or group in, or that cannot be read. Run `chmod -h -N \(place)/l-*.json` in Terminal. \(ownListBlocksEach)"
    }
}
