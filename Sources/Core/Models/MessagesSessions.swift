import Foundation

/// The texts about sharing a folder account's sessions (`SessionsLink`).
extension Messages {
    public static let nothingChanged = "Nothing was changed."

    private static func quoted(_ label: String) -> String {
        "'\(Display.typed(label, limit: 32))'"
    }

    /// What a command for Claude Code folder accounts says of an account that is not one: its
    /// engine or kind, since a login or token account does exist.
    public static func claudeFolderOnly(_ account: Account) -> String {
        let what =
            account.resolvedEngine == Engine.codex
            ? "Codex" : account.kind == Kind.folder ? "folder" : account.kind
        return
            "\(quoted(account.label)) is a \(what) account. This command is for a Claude Code folder account only."
    }

    // MARK: Who may ask

    public static let startedByChat =
        "A chat program started this command or the app that ran it. Run it in your own terminal, or quit the app and open it from Finder. \(nothingChanged)"

    public static let callerUnknown =
        "The tool could not see which program started it. Quit and reopen the app, or use a new Terminal window outside tmux or screen. \(nothingChanged)"

    public static let needsPersonOrApp =
        "This needs a person: run it in your own terminal, or use Manage accounts in the menu app. \(nothingChanged)"

    // MARK: What sharing lets chats do

    /// Before a person agrees to sharing, and once it is on.
    public enum SharingTime: String, Sendable { case then, now }

    /// What a person agrees to when `account` shares its sessions, wherever the tool says it. The
    /// login account and the token accounts use the default folder's sessions with no switch of
    /// their own, so their chats come into reach too.
    public static func sharingReach(_ account: String, _ when: SharingTime) -> String {
        "Any chat on \(Display.safe(account, limit: 32)), on your login account, on a token account and on any other account that shares can \(when.rawValue) send instructions to any of the others. This includes a chat that skips permission prompts."
    }

    /// What the end of an account's sharing adds, said only while another account still shares.
    public static let sharingStays =
        "Chats on your login account, your token accounts and any other account that shares still reach each other."

    // MARK: What `share-sessions` did

    /// `kept` is the new name of the account's own `sessions` folder, when one was set aside.
    public static func sharingOn(_ label: String, kept: String?) -> String {
        var lines = [
            "\(quoted(label)) now shares its sessions.",
            sharingReach(label, .now),
        ]
        if let kept {
            lines.append("Its earlier sessions folder is kept as `\(kept)` in the account folder.")
        }
        return lines.joined(separator: "\n")
    }

    public static func sharingAlreadyOn(_ label: String) -> String {
        "\(quoted(label)) already shares its sessions. \(nothingChanged)"
    }

    public static func sharingOff(_ label: String) -> String {
        "\(quoted(label)) no longer shares its sessions."
    }

    public static func sharingOffLeavingEntry(_ label: String) -> String {
        sharingOff(label) + " What is at its `sessions` now was left as it is."
    }

    /// The folders set aside that stay under those names once sharing ended, or nil for none.
    public static func sessionsFoldersKept(_ names: [String]) -> String? {
        let all = names.map { "`\($0)`" }.joined(separator: ", ")
        switch names.count {
        case 0: return nil
        case 1: return "An earlier sessions folder is still kept as \(all) in the account folder."
        default: return "Earlier sessions folders are still kept in the account folder: \(all)."
        }
    }

    // MARK: What `uninstall` says

    /// What the listing adds when `count` accounts get their own folder back, before the sentence
    /// that everything else in an account folder stays.
    public static func uninstallPutsFoldersBack(_ count: Int) -> String {
        "Accounts whose own sessions folder goes back to its place, since their sharing ends: \(count)."
    }

    public static func uninstallFoldersKept(_ paths: [String]) -> String {
        "These earlier sessions folders of accounts stay under the name they were kept under: "
            + paths.map { "`\($0)`" }.joined(separator: ", ") + "."
    }

    /// What a sessions link that `uninstall` leaves in an account folder still does.
    private static let leadsUntilDeleted =
        "leads into the default folder's sessions until you end the account's chats and then delete it"

    /// The links that `uninstall` could not take out, as in an account folder that is locked.
    public static func uninstallSessionsLinksLeft(_ paths: [String]) -> String {
        "These `sessions` links could not be taken out, and each \(leadsUntilDeleted): "
            + paths.map { "`\($0)`" }.joined(separator: ", ") + "."
    }

    /// Said before the removal and after it, since a link that cannot be read is not removed.
    public static let uninstallLinksUnreadable =
        "links.json cannot be read in full, so a link it lists may stay in an account folder. A `sessions` link that stays \(leadsUntilDeleted)."

    public static func sharingAlreadyOff(_ label: String) -> String {
        "\(quoted(label)) does not share its sessions. \(nothingChanged)"
    }

    /// What a stop of `remove` adds once it took the sessions link out of an account it kept.
    public static func sharingOffBeforeStop(_ label: String) -> String {
        sharingOff(label)
            + " To share them again, run `agent-balancer share-sessions \(Display.safe(label, limit: 32)) on`."
    }

    /// What `remove` says of a sessions link it leaves in the account's folder, or nil when it
    /// leaves none.
    public static func sessionsLinkLeft(_ label: String, _ change: SessionsLink.Change) -> String? {
        let why: String
        switch change {
        case .forgotten: why = "the tool changes nothing in a folder it refuses"
        case .unlisted: why = "links.json does not list it"
        case .unchanged, .on, .off, .offLeavingEntry: return nil
        }
        return
            "The `sessions` link of \(quoted(label)) stays in its folder, because \(why). If you keep that folder, end its chats, then delete the link yourself, or chats there still share the sessions it leads to."
    }

    // MARK: Why nothing was changed

    /// Each live session by its kind and short id, never by its name, which only the status shows.
    /// One that counts for another account, or for none, only may run on this one.
    public static func sessionsLive(_ label: String, _ live: [LiveSession]) -> String {
        let items = live.map(sessionItem).joined(separator: ", ")
        // A usage check runs as a session that is not a background one, and ends by itself.
        let check =
            live.contains { !$0.background }
            ? " If you know of no such chat, a usage check may be running. Try again in a moment."
            : ""
        guard live.allSatisfy({ $0.folderLabel == label }) else {
            return
                "The tool cannot show that these sessions run on another account than \(quoted(label)): \(items). Accounts that share sessions are listed together. End them, then try again.\(check) \(nothingChanged)"
        }
        return live.count == 1
            ? "\(quoted(label)) has a live session: \(items). End it, then try again.\(check) \(nothingChanged)"
            : "\(quoted(label)) has \(live.count) live sessions: \(items). End them, then try again.\(check) \(nothingChanged)"
    }

    private static func sessionItem(_ session: LiveSession) -> String {
        (session.background ? "background session " : "chat ") + shortId(session)
    }

    /// A session's id as every text shows it.
    public static func shortId(_ session: LiveSession) -> String {
        Display.safe(String(session.id.prefix(8)), limit: 8)
    }

    static let sessionRecordsUnclean =
        "Some session records cannot be read, so the tool cannot tell which sessions are live. Run `agent-balancer doctor` in Terminal. \(nothingChanged)"

    static let noSessionsToShare =
        "The default folder has no `sessions` folder yet. Start Claude Code once in it, then try again. \(nothingChanged)"

    /// The default folder's `sessions` is there and cannot be a link's target; `problem` is the
    /// resolver's sentence about it.
    static func sessionsNotShareable(_ problem: String) -> String {
        "The default folder's `sessions` cannot be shared: \(problem) Fix it there, then try again. \(nothingChanged)"
    }

    static func sessionsLeadIntoAccount(_ label: String) -> String {
        "The default folder's `sessions` leads into the folder of \(quoted(label)), so that account cannot share it. Make it a folder of its own, then try again. \(nothingChanged)"
    }

    static func sessionsInTheWay(_ label: String) -> String {
        "The `sessions` of \(quoted(label)) is not a folder the tool can set aside. Move it away, then try again. \(nothingChanged)"
    }

    /// What `verify`, `doctor` and the refusals say of a `sessions` link that is not the one the
    /// tool listed: where it is and that its chats share what it leads to. With `replaced`,
    /// links.json still lists the tool's own link, whose place it took.
    public static func sessionsLinkNotListed(_ label: String, replaced: Bool) -> String {
        let place = NoFollowWriter.place(
            FolderPaths.folders(label: label) + [SessionsLink.folderName])
        let link =
            replaced
            ? "a link, but not the one the tool made" : "a link that links.json does not list"
        return
            "`\(place)` is \(link), so the tool left it. The chats of \(quoted(label)) share the sessions it leads to."
    }

    /// Why `off` cannot end the sharing of an account whose link no list names. With `replaced`,
    /// links.json still lists the tool's own link, whose place it took, so a second `off` can
    /// finish.
    public static func sessionsLinkUnlisted(_ label: String, replaced: Bool) -> String {
        let steps =
            replaced
            ? "delete the link yourself, then run `agent-balancer share-sessions \(Display.safe(label, limit: 32)) off` again to finish"
            : "then delete the link yourself"
        return
            "\(sessionsLinkNotListed(label, replaced: replaced)) End those chats, \(steps). \(nothingChanged)"
    }

    /// Why `on` cannot set aside a `sessions` that is a link the tool did not make.
    static func sessionsLinkInTheWay(_ label: String, replaced: Bool) -> String {
        "\(sessionsLinkNotListed(label, replaced: replaced)) Delete the link yourself, then try again. \(nothingChanged)"
    }

    static func sessionsLinkStays(_ label: String) -> String {
        "The `sessions` link of \(quoted(label)) could not be taken out. If the account folder is locked, unlock it, then try again. \(nothingChanged)"
    }

    /// What `unlink` and `uninstall` say before they ask, when a chat runs on an account whose
    /// links go: it loses the shared hooks, rules and instructions at once. `place` names the
    /// account, or is nil for `uninstall`, which covers every account that has links.
    public static func chatsLoseLinks(
        place: String?, running: Int, unsure: Bool, unreadable: Bool
    ) -> String? {
        guard running > 0 || unsure || unreadable else { return nil }
        let account =
            place.map(quoted)
            ?? (running > 1
                ? "accounts whose links this removes" : "an account whose links this removes")
        let loses = "your hooks, permission rules and instructions as soon as this runs"
        if running == 0 {
            let why = unreadable ? ", because some session records cannot be read" : ""
            return "A chat may run on \(account)\(why). It would lose \(loses). End it first."
        }
        let more = unsure || unreadable ? " Another chat may run too." : ""
        return running == 1
            ? "1 chat runs on \(account). It loses \(loses). End it first.\(more)"
            : "\(running) chats run on \(account). They lose \(loses). End them first.\(more)"
    }

    // MARK: A change that stopped part way

    static func sessionsNotSetAside(_ label: String) -> String {
        "The `sessions` folder of \(quoted(label)) could not be set aside. If the account folder is locked, unlock it, then try again."
    }

    /// `kept` is the name the account's own folder still has, when it could not be moved back.
    static func sharingUnfinished(_ label: String, kept: String?) -> String {
        let safe = Display.safe(label, limit: 32)
        let folder =
            kept.map {
                "The earlier sessions folder of \(quoted(label)) is kept as `\($0)` in the account folder. "
            } ?? ""
        return folder + "Run `agent-balancer share-sessions \(safe) on` again to finish."
    }

    /// The link is out, and the save that drops it from the list failed.
    static func sharingOffStillListed(_ label: String) -> String {
        "\(quoted(label)) no longer shares its sessions, but links.json still lists the link. Run `agent-balancer share-sessions \(Display.safe(label, limit: 32)) off` again to finish."
    }

    static func sessionsNotPutBack(_ label: String, _ kept: String) -> String {
        "The sessions link of \(quoted(label)) is out, but its earlier sessions folder could not be put back. It is kept as `\(kept)` in the account folder. Run `agent-balancer share-sessions \(Display.safe(label, limit: 32)) off` again."
    }

    // MARK: What `doctor` adds

    /// Live sessions of the shared folder that no account is known to hold.
    public static func sessionsUnplaced(_ live: [LiveSession]) -> String {
        "sessions: the tool cannot tell which account these live sessions run on, so they count for the default folder: "
            + live.map(sessionItem).joined(separator: ", ")
    }
}
