import ArgumentParser
import Core
import Foundation

struct ShareSessionsCommand: ParsableCommand {
    enum Setting: String, ExpressibleByArgument, CaseIterable {
        case on, off
    }

    static let configuration = CommandConfiguration(
        commandName: "share-sessions",
        abstract:
            "Share a folder account's sessions with the default folder, so chats on both reach each other.",
        discussion:
            "With `on`, the account uses the default folder's sessions folder. \(Messages.sharingReach("the account", .then)) The account's own sessions folder is kept under another name, and `off` puts it back. A live session on the account stops the command. Run it in your own terminal, where `on` asks for the label, or use Manage accounts in the menu app."
    )

    @Argument(help: "The label of a folder account.") var label: String
    @Argument(help: "Turn sharing on or off.") var setting: Setting

    func run() throws {
        let context = try ToolContext.current()
        let asker = try Shared.requirePerson(context)
        let config = try ConfigStore(context: context).loadRequired()
        _ = try Shared.claudeFolderAccount(label, in: config)
        try Linker.requireFolder(context: context, label: label)
        let link = SessionsLink(context: context)
        do {
            let change =
                try setting == .on
                ? link.turnOn(label, confirm: { if asker == .terminal { try Self.confirm(label) } })
                : link.turnOff(label)
            print(try Self.text(change, link, label, setting))
            if change == .off || change == .offLeavingEntry {
                for line in Shared.sharingEndedLines(context, label) { print(line) }
            }
        } catch {
            // A change that stopped part way shows as broken sharing.
            Shared.rebuildStatus(context)
            throw error
        }
        Shared.rebuildStatus(context)
    }

    /// Says what sharing lets chats do and asks for the label back.
    private static func confirm(_ label: String) throws {
        print(Messages.sharingReach(label, .then))
        guard Shared.ask("Type the label (\(label)) to share its sessions: ") == label else {
            throw ToolError("Not confirmed. \(Messages.nothingChanged)")
        }
    }

    /// What the command answers. It throws when the account still shares after `off`.
    static func text(
        _ change: SessionsLink.Change, _ link: SessionsLink, _ label: String, _ setting: Setting
    ) throws -> String {
        switch change {
        case .unchanged:
            return setting == .on
                ? Messages.sharingAlreadyOn(label) : Messages.sharingAlreadyOff(label)
        case .on(let kept): return Messages.sharingOn(label, kept: kept)
        case .off: return Messages.sharingOff(label)
        case .unlisted:
            // The tool's own link stays listed when another one took its place.
            throw ToolError(
                Messages.sessionsLinkUnlisted(label, replaced: link.entry(for: label) != nil))
        case .offLeavingEntry, .forgotten: return Messages.sharingOffLeavingEntry(label)
        }
    }
}
