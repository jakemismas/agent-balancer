import Foundation

extension Messages {
    /// What `doctor` and `status` say of an unreadable `token-rejections.json`. With no token
    /// account it keeps nothing out, and a refresh would not write it again.
    public static func tokenRejectionsUnreadable(for config: Config) -> String {
        guard !config.accounts.contains(where: { $0.kind == Kind.token }) else {
            return tokenRejectionsUnreadable
        }
        return
            "`\(tokenRejectionsPlace)` cannot be read. No account of yours is a token account, so it keeps nothing out of a pick. Move it out of `~/.agent-balancer`. If a newer version of the tool wrote it, moving it out drops that version's records."
    }

    /// What `verify` and `doctor` say when the default folder has a `rules` folder and a linked
    /// folder account has none. Claude Code reads rules from the account's own folder only.
    public static func rulesNotShared(_ label: String) -> String {
        let shown = Display.safe(label, limit: 32)
        return
            "Your rules in the default folder do not load on '\(shown)', because it has no `rules` folder of its own. Run `agent-balancer link \(shown)` to link them. The account works without them."
    }

    /// What `verify` and `doctor` say of a `rules` link into the default folder that `links.json`
    /// does not list, so `unlink` and `uninstall` would leave it. It keeps nothing out of a pick.
    public static func rulesLinkNotListed(_ label: String) -> String {
        let shown = Display.safe(label, limit: 32)
        return
            "The `rules` link of '\(shown)' is not in its list of links, so `unlink` and `uninstall` leave it. Run `agent-balancer link \(shown)` to list it. The account works as it is."
    }

    /// What `doctor` says about hook entries that the settings gained after the record was taken.
    /// Taking one out later cannot be seen until the record holds it.
    public static func hooksAddedNotGuarded(_ count: Int) -> String {
        let what = count == 1 ? "1 hook was" : "\(count) hooks were"
        let it = count == 1 ? "it" : "them"
        return
            "\(what) added since and \(count == 1 ? "is" : "are") not guarded yet. Run `agent-balancer link --accept-source-change` to record \(it)."
    }

    /// The fix for a Claude Code that is too old to take the options of a probe.
    public static let claudeTooOld =
        "Your Claude Code is too old. Run `claude update`, or `brew upgrade` for its cask, then `agent-balancer refresh`."

    /// What a folder account's check adds when its sign-in names no folder, which an old Claude
    /// Code does not report.
    public static let folderNotReportedMaybeOld =
        "If your Claude Code is too old, run `claude update`, or `brew upgrade` for its cask, then `agent-balancer refresh`. A folder account needs Claude Code \(ClaudeAge.oldestFolderText) or later."

    /// What `doctor` says about a Claude Code whose version it can read and finds below the oldest
    /// that works for the accounts in the config.
    public static func doctorClaudeTooOld(version: String, oldest: String) -> String {
        "Your Claude Code is too old: it is \(version) and the oldest that works here is \(oldest). Run `claude update`, or `brew upgrade` for its cask, then run `agent-balancer doctor` again."
    }

    /// What `doctor` says about an engine's account whose stored reading holds a program version
    /// outside the window the tool was tested with, which no pick takes. `tested` is the window
    /// as a person reads it, such as `0.177`.
    public static func doctorEngineVersionUntested(
        engine: String, version: String, tested: String
    ) -> String {
        "\(engine.prefix(1).uppercased() + engine.dropFirst()) \(Display.safe(version, limit: 40)) is untested, this tool was tested with \(tested). Update agent-balancer; until then no pick takes this account."
    }

    /// What `status` and `doctor` say when the registry holds no account.
    public static let noAccountsSetUp =
        "No accounts are set up. Run `agent-balancer init`, or `agent-balancer add <label>`."

    /// What `doctor` says about an engine's account whose stored reading holds a program version
    /// below the window the tool was tested with. The reading may come from before an update of
    /// the program, so a read after the update is the step. `refresh` is the command that reads it.
    public static func doctorEngineVersionOlder(
        engine: String, version: String, tested: String, refresh: String
    ) -> String {
        let name = engine.prefix(1).uppercased() + engine.dropFirst()
        return
            "\(name) \(Display.safe(version, limit: 40)) is untested, this tool was tested with \(tested). Update \(name), then run `\(refresh)`; until then no pick takes this account."
    }

    /// What `doctor` says about an engine's account whose stored reading holds no program version
    /// the tool can parse, which no pick takes. `tested` is the window as a person reads it.
    public static func doctorEngineVersionUnknown(
        engine: String, program: String, tested: String
    ) -> String {
        "\(engine.prefix(1).uppercased() + engine.dropFirst()) did not report a version this tool can read, this tool was tested with \(tested). Run `\(program) --version` in Terminal to see what it prints; until then no pick takes this account."
    }

    /// What `doctor` says about a token account whose token the service rejected.
    public static func doctorTokenRejected(_ label: String) -> String {
        let shown = Display.safe(label, limit: 32)
        return
            "The service rejected the token of '\(shown)'. Run `agent-balancer login \(shown)` in Terminal to save a new token, then run `agent-balancer refresh`."
    }

    /// What `doctor` says while the lease file cannot be read, which stops every pick and `run`.
    public static let leasesUnreadable =
        "`~/.agent-balancer/state/leases.json` cannot be read, so every pick stops. Move it out of `~/.agent-balancer`, then run `agent-balancer doctor` again."

    /// What `doctor` says about a folder of the tool's whose access list lets another user or
    /// group in, or cannot be read. What is in it is checked in the same run.
    public static func doctorFolderShared(_ place: String, locked: Bool = false) -> String {
        "`\(place)` has an access list that lets another user or group in, or that cannot be read, so the tool refuses it. Run \(lockedFirst(place, locked))`chmod -N \(place)` in Terminal, then run `agent-balancer doctor` again."
    }

    /// The start of a fix for a folder that a lock or an append-only flag holds, which `chmod`
    /// refuses with Operation not permitted: the `chflags` that clears both goes first.
    static func lockedFirst(_ place: String, _ locked: Bool) -> String {
        locked ? "`chflags nouchg,nouappnd \(place)` first, then " : ""
    }

    /// What `doctor` says about a folder of the tool's that the folder checks refuse for its mode
    /// or its access list, both when both apply, or that cannot be opened, searched or checked,
    /// with the commands that clear it. What is in a folder it can open is checked in the same
    /// run; in one it cannot, once its commands have run.
    public static func doctorFolderProblem(
        _ place: String, _ problem: NoFollowWriter.FolderProblem, alsoShared: Bool = false,
        locked: Bool = false
    ) -> String {
        let first = lockedFirst(place, locked)
        switch problem {
        case .widerThanPrivate where alsoShared:
            return
                "`\(place)` is wider than 0700 and has an access list that lets another user or group in, or that cannot be read, so the tool refuses it. Run \(first)`chmod 700 \(place)` and `chmod -N \(place)` in Terminal, then run `agent-balancer doctor` again."
        case .widerThanPrivate:
            return
                "`\(place)` is wider than 0700, so the tool refuses it. Run \(first)`chmod 700 \(place)` in Terminal, then run `agent-balancer doctor` again."
        case .sharedByAccessList:
            return doctorFolderShared(place, locked: locked)
        case .cannotOpen:
            return
                "`\(place)` cannot be opened or searched, so the tool refuses it, and what is in it is checked once it opens. Run `chflags nouchg,nouappnd \(place)` first if it is locked, then `chmod -N \(place)`, then `chmod 700 \(place)`, then run `agent-balancer doctor` again."
        case .cannotCheck:
            return
                "`\(place)` cannot be checked, so the tool cannot tell what it is, and what is in it is checked once it can. Run `chflags -h nouchg,nouappnd \(place)` first if it is locked, then `chmod -h -N \(place)`, then `chmod -h 700 \(place)`, then run `agent-balancer doctor` again. \(ownListBlocksOne)"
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

    /// What `doctor` says about a folder below `accounts/` that no account names. `remove` and
    /// `uninstall` leave one on purpose, and so does a label changed by hand in config.json, so the line says that
    /// this is normal and names the way back for the second case.
    public static func doctorAccountsFolderWithoutAccount(_ place: String) -> String {
        "`\(place)` belongs to no account. `agent-balancer remove` and `agent-balancer uninstall` leave a folder like this on purpose, with its chats and login. If you changed an account's label in config.json, change it back: the folder is named for the label. Delete the folder yourself once you no longer need it."
    }

    /// What `doctor` says about a link, a file, another user's folder or an entry `lstat` cannot
    /// check where such a folder belongs, which the tool never opens or follows.
    public static func doctorEntryWithoutAccount(_ place: String) -> String {
        "`\(place)` belongs to no account and is not a folder this tool can check, so it never opens or follows it. Delete it yourself once you no longer need it; deleting a link leaves what it points to as it is."
    }

    /// What `doctor` says about the probe folder when it holds something that is not a probe's
    /// folder, which every probe refuses.
    public static func doctorHoldsForeignEntry(_ place: String, _ entry: String) -> String {
        "`\(place)` holds `\(Display.safe(entry, limit: 48))`, which is not a probe folder, so every probe refuses it. Move what the tool did not make out of it, then run `agent-balancer doctor` again."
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

    /// The reason `next` names no account while the default folder's settings choose the sign-in.
    public static let keyInSettingsSkip = "settings carry an API key or key helper"

    /// The warning of `status`, `init` and `verify` while the default folder's settings carry a
    /// key, a key helper, an address or a credential name, which Claude Code reads before a sign-in.
    public static let keyInSettings =
        "The default folder's settings choose the sign-in or the address, so every account is skipped. Run `agent-balancer doctor` in Terminal to see which setting to remove."

    /// What `doctor` says of those settings: the settings file and the names it holds, never a value.
    public static func keyInSettingsFound(file: String, helper: Bool, names: [String]) -> String {
        let found = (helper ? ["apiKeyHelper"] : []) + names.map(ProtectedEnv.displayName)
        let shown = listed(found.map { "`" + $0 + "`" })
        let each = found.count == 1 ? "it" : "each"
        return
            "`\(Display.safe(file, limit: 200))` sets \(shown), so every account is skipped. Remove \(each) from that file."
    }

    /// The status banner while those settings skip every account; `doctor` names the setting.
    public static let keyInSettingsBanner =
        "Every account is skipped: the default folder's settings choose the sign-in or the address. Run `agent-balancer doctor` in Terminal to see which setting to remove."

    /// The default folder's settings file cannot be read as Claude Code reads it, so the hooks in
    /// it may not be in effect. Recording the hooks again cannot clear it, so `link` is not named.
    public static func settingsUnreadable(file: String) -> String {
        "`\(Display.safe(file, limit: 200))` cannot be read: it is not valid JSON, or it repeats a key that Claude Code reads differently. Its hooks may not be in effect. Fix that file, then run `agent-balancer doctor` in Terminal."
    }

    /// The default folder's settings file exists and cannot be opened, so its hooks cannot be seen.
    public static func settingsNotOpened(file: String) -> String {
        let shown = Display.safe(file, limit: 200)
        let folder = (shown as NSString).deletingLastPathComponent
        return
            "`\(shown)` cannot be opened, so its hooks cannot be checked. Give yourself read rights with `chmod u+r \(shown)`. If that does not help, run `chmod -N \(shown)` and `chmod u+x \(folder)`, and `chflags nouchg \(shown)` first if it is locked. Then run `agent-balancer doctor` in Terminal."
    }

    /// The folder that holds the default settings file cannot be searched, so the file in it cannot
    /// be seen at all.
    public static func settingsFolderNotSearched(file: String, folder: String) -> String {
        "`\(folder)` cannot be searched, so `\(Display.safe(file, limit: 200))` cannot be checked. Give yourself access with `chmod u+rx \(folder)`, then run `agent-balancer doctor` in Terminal."
    }

    /// A linked item of a folder account cannot be checked because the default folder, where it
    /// points, cannot be searched.
    public static func defaultFolderNotSearched(_ folder: String) -> String {
        "`\(Display.safe(folder, limit: 200))` cannot be searched, so the links that point into it cannot be checked. Give yourself access with `chmod u+rx \(Display.safe(folder, limit: 200))`, then run the command again."
    }

    /// The default folder's settings file is over the size the tool reads.
    public static func settingsTooLarge(file: String) -> String {
        "`\(Display.safe(file, limit: 200))` cannot be read: it is larger than 1 MiB, which is more than the tool reads. Make that file smaller, then run `agent-balancer doctor` in Terminal."
    }

    /// The default folder's settings file has a `hooks` key that is not an object of event lists.
    public static func settingsHooksShape(file: String) -> String {
        "`\(Display.safe(file, limit: 200))` cannot be read: `hooks` must be an object of event lists. Fix that key, then run `agent-balancer doctor` in Terminal."
    }

    /// What `doctor` says when the check of the default folder's settings could not be saved. Only
    /// `run` and `link` judge by that check, so only they are held up, and `pick` is not.
    public static func settingsCheckNotSaved(_ cause: String) -> String {
        "The check of the settings could not be saved, so `run` and `link` go on refusing with \"Settings changed since the last check\" while `pick` works. \(cause)"
    }
}
