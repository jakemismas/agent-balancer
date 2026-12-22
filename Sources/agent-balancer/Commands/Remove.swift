import ArgumentParser
import Core
import Foundation

struct RemoveCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "remove",
        abstract: "Remove an account and the files the tool made for it.")

    @Argument(help: "The label of the account.") var label: String

    func run() throws {
        let context = try ToolContext.current()
        try Shared.requireOwnTerminal(context)
        let config = try ConfigStore(context: context).loadRequired()
        let index = config.accounts.firstIndex(where: { $0.label == label })
        if let index { try Self.requireConsent(config.accounts[index]) }
        // With no registry entry, a rerun still finishes a remove that stopped part way.
        let leftovers =
            try index == nil && ConfigValidator.isValidLabel(label)
            && TokenAccounts.hasLeftovers(context: context, label: label)
        guard index != nil || leftovers else {
            throw ToolError("No account is labelled '\(Display.safe(label))'.")
        }
        let kind = index.map { config.accounts[$0].kind }
        let key = index.map { config.accounts[$0].accountKey }
        // A Codex folder account's folder holds Codex's own files, so Codex signs it out first;
        // the tool deletes only its own file, and the folder only once it is empty.
        let codexAccount = index.map { config.accounts[$0] }.flatMap {
            $0.resolvedEngine == Engine.codex && $0.kind == Kind.folder ? $0 : nil
        }
        var problem: CodexFolder.Problem?
        var signedOut = false
        var readingLeft: String?
        var removal: CodexFolder.Removal?
        if let codexAccount {
            problem = CodexFolder.problem(context: context, label: label)
            if problem == nil {
                // Each check of the remove runs before the sign-out, so a remove they stop never
                // leaves the account signed out.
                try TokenAccounts.requireRemovable(
                    context: context, label: label, leaseMinutes: config.picker.leaseMinutes)
                let done = CodexSignIn.signOutForRemove(
                    context: context, account: codexAccount, runner: CodexRunner(context: context))
                readingLeft = done.readingLeft
                if case .notSignedOut(let why) = done.signOut {
                    Shared.rebuildStatus(context)
                    throw ToolError(
                        Self.notSignedOutText(label, why: why, readingLeft: readingLeft))
                }
                signedOut = true
            }
        }
        var forgot = false
        var sharing = SessionsLink.Change.unchanged
        let removed: TokenAccounts.Removed
        do {
            removed = try TokenAccounts.removeAccount(
                context: context, label: label, config: config,
                keepsRecentPicks: kind != Kind.folder
            ) { fresh in
                // Again under the pick lock, which every registry writer takes, before anything
                // is written.
                let account = fresh?.account(label)
                if let account { try Self.requireConsent(account) }
                // Only another account under the label stops it; a gone entry finishes as
                // leftovers.
                if let account, account.accountKey != key {
                    throw ToolError(
                        "'\(Display.safe(label))' changed while remove waited, so nothing was changed. Run `agent-balancer remove \(Display.safe(label))` again."
                    )
                }
                if codexAccount != nil {
                    // Only once Codex has signed it out, so a sign-in the folder may still hold
                    // keeps the file that tells Codex where it is.
                    if signedOut {
                        removal = CodexFolder.removeOwnFiles(context: context, label: label)
                    }
                } else if kind == Kind.folder {
                    // Before anything else goes, since a live session stops it. A folder left
                    // behind must not lead into the default folder's sessions.
                    sharing = try SessionsLink(context: context).turnOff(
                        label, leavingRefused: true)
                    // Forgotten first: a stop part way leaves a folder that counts as not linked,
                    // which fails closed, never one that looks linked after it is added again.
                    let had = try HookRecord(context: context).saveLinks(
                        label: label, entries: [], linked: false)
                    forgot = had.linked || !had.entries.isEmpty
                }
            }
        } catch let error as TokenAccounts.LeasesKept where codexAccount != nil {
            // The account is gone, so what stays of its folder is said with the stop.
            let stays = Self.codexFolderLines(
                context, label, problem: problem, signedOut: signedOut, removal: removal)
            guard !stays.isEmpty else { throw error }
            throw ToolError.adding(stays.joined(separator: " "), to: error)
        } catch let error where signedOut {
            // The account may stay, signed out and with no reading, so the stop says so.
            Shared.rebuildStatus(context)
            throw ToolError.adding(Self.signedOutBeforeStopText(readingLeft), to: error)
        } catch let error as TokenAccounts.LeasesKept where kind == Kind.folder {
            // The registry no longer holds the account, so its links cannot be recorded again.
            let said = [
                try? Self.folderStaysText(context, label),
                Messages.sessionsLinkLeft(label, sharing),
            ].compactMap { $0 }
            guard !said.isEmpty else { throw error }
            throw ToolError.adding(said.joined(separator: " "), to: error)
        } catch let error where forgot || sharing != .unchanged {
            // A stop before the registry save keeps the account, so it says how to record those
            // links again.
            let said = [
                forgot ? Self.linksForgottenText(label) : nil,
                sharing == .off ? Messages.sharingOffBeforeStop(label) : nil,
                Messages.sessionsLinkLeft(label, sharing),
            ].compactMap { $0 }
            guard !said.isEmpty else { throw error }
            throw ToolError.adding(said.joined(separator: " "), to: error)
        }
        if index != nil {
            print("Removed '\(Display.safe(label))'.")
        } else {
            print("Removed what was left of '\(Display.safe(label))'.")
        }
        if removed.launchFiles > 0 {
            print("Deleted \(removed.launchFiles) launch files.")
        }
        if removed.launchFilesKept > 0 {
            print(
                "Kept \(removed.launchFilesKept) launch files that a session still names or a recent pick returned. They hold no token and go once nothing needs them."
            )
        }
        if removed.otherPicksLeft > 0 {
            print(
                "Left \(removed.otherPicksLeft) launch files of other accounts' open picks as they are. They go once nothing needs them."
            )
        }
        if removed.launchEntriesSkipped > 0 {
            print(
                "Left \(removed.launchEntriesSkipped) entries among the launch files alone: the tool did not make them."
            )
        }
        if removed.temporariesLeft > 0 {
            print(
                "Left \(removed.temporariesLeft) temporary entries alone: they could not be deleted or the tool did not make them."
            )
        }
        if removed.tokenFile {
            print("Deleted the token file.")
        }
        if codexAccount != nil {
            for line in Self.codexFolderLines(
                context, label, problem: problem, signedOut: signedOut, removal: removal)
            {
                print(line)
            }
        } else if kind == Kind.folder {
            if sharing == .off { print(Messages.sharingOff(label)) }
            if sharing != .unchanged, sharing != .forgotten {
                for line in Shared.sharingEndedLines(context, label) { print(line) }
            }
            print(try Self.folderStaysText(context, label))
            if let left = Messages.sessionsLinkLeft(label, sharing) { print(left) }
        }
        if kind == Kind.token || removed.tokenFile {
            print(
                "The token itself may keep working until its year ends, because no way to cancel one is documented."
            )
        }
        Shared.rebuildStatus(context)
    }

    /// What stays of a folder account once its registry entry is gone: the folder, with the
    /// account's chats and links and its login, which the tool never deletes. Deleting it by hand
    /// deletes the chats.
    static func folderStaysText(_ context: ToolContext, _ label: String) throws -> String {
        let folder = try FolderPaths.configDir(context: context, label: label)
        return
            "The folder \(context.display(folder)) stays, with the account's chats and the links in it, and so does its login. Deleting that folder deletes those chats for good. What the links lead to stays."
    }

    /// What `remove` says of a Codex folder account's folder once the account is gone: what
    /// Codex's sign-out came to and what of the folder stays, by its path. Codex's own files stay,
    /// unopened.
    static func codexFolderLines(
        _ context: ToolContext, _ label: String, problem: CodexFolder.Problem?, signedOut: Bool,
        removal: CodexFolder.Removal?
    ) -> [String] {
        let place = "`\(CodexFolder.place(label: label))`"
        let delete = "To delete it, delete that folder yourself."
        switch problem {
        case .missing?:
            return []
        case .refused?:
            return [
                "Its folder \(place) was left as it is, since it is not a folder this tool can check, so Codex was not started to sign it out. \(delete)"
            ]
        case .noConfig?:
            return [
                "Its folder \(place) was left as it is, since the \(CodexFolder.configName) this tool wrote is gone, so Codex was not started to sign it out: it could sign out an account kept elsewhere. \(delete)"
            ]
        case nil:
            break
        }
        guard signedOut, let removal else {
            return ["Its folder \(place) stays as it was. \(delete)"]
        }
        if removal.folderGone { return ["Codex signed it out, and its folder was deleted."] }
        return [CodexFolder.signedOutFolderText(label: label, config: removal.config)]
    }

    /// What `remove` says when Codex did not sign a folder account out: the account and its
    /// folder stay, and how to run it again.
    static func notSignedOutText(_ label: String, why: String, readingLeft: String?) -> String {
        let safe = Display.safe(label, limit: 32)
        let reading =
            readingLeft.map { " Its stored reading could not be deleted: \($0)" }
            ?? " Its stored reading was deleted, so `pick` skips it until `agent-balancer refresh` reads it again."
        return
            "Codex did not sign it out (\(why)), so '\(safe)' and its folder `\(CodexFolder.place(label: label))` stay, with any sign-in in it.\(reading) Run `agent-balancer remove \(safe)` again once Codex can sign it out."
    }

    /// What a stop of `remove` adds once Codex signed the account out: the account it may keep is
    /// signed out and has no reading, so `pick` skips it.
    static func signedOutBeforeStopText(_ readingLeft: String?) -> String {
        readingLeft.map {
            "Codex signed it out, but its stored reading could not be deleted: \($0)"
        }
            ?? "Codex signed it out, and its stored reading was deleted, so `pick` skips it."
    }

    /// What a stop of `remove` adds once it forgot a folder account's links: the account it kept
    /// counts as not linked until `link` records them again.
    static func linksForgottenText(_ label: String) -> String {
        "The links of '\(Display.safe(label))' were forgotten, so the account counts as not linked until `agent-balancer link \(Display.safe(label))` records them again."
    }

    /// Removing the main account takes its reserve away, so it keeps its typed consent: only a
    /// person at a terminal may do it. A pool account needs no terminal.
    static func requireConsent(_ account: Account) throws {
        guard account.role != Role.pool else { return }
        try ConsentTerminal.require(message: Messages.removeMainNeedsTerminal(account.label))
    }
}
