import ArgumentParser
import Core
import Foundation

struct UnlinkCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "unlink",
        abstract: "Remove the links the tool made in a folder account.",
        discussion:
            "A path goes only while it is still a symlink with the recorded target. A file or folder stays. The account then counts as not linked. The link that shares its sessions goes too, so a live session on such an account stops the command."
    )

    @Argument(help: "The label of a folder account.") var label: String

    func run() throws {
        let context = try ToolContext.current()
        try Shared.requireOwnTerminal(context)
        try Shared.requireTerminal()
        let config = try ConfigStore(context: context).loadRequired()
        _ = try Shared.claudeFolderAccount(label, in: config)
        let hooks = HookRecord(context: context)
        let shown = hooks.linkState(for: label)
        let link = SessionsLink(context: context)
        let sharing = link.entry(for: label)
        if sharing != nil { try link.requireIdle(label) }
        let listed = shown.entries + (shown.rules.map { [$0] } ?? []) + (sharing.map { [$0] } ?? [])
        print("Links listed for '\(Display.safe(label, limit: 32))': \(listed.count)")
        for entry in listed {
            let name = Display.safe(
                URL(fileURLWithPath: entry.path).lastPathComponent, limit: 64)
            print(
                "  \(name): \(hooks.isIntact(entry) ? "a link made by this tool" : "not the recorded link, it stays")"
            )
        }
        if listed.contains(where: hooks.isIntact),
            let line = SessionsLink.chatsLoseLinks(
                [label], SessionsReader.read(context: context), named: true)
        {
            print(line)
        }
        guard Shared.ask("Type the label (\(label)) to remove them: ") == label else {
            throw ToolError("Not confirmed. Nothing was changed.")
        }
        let result: (removed: Int, kept: Int)
        do {
            result = try Linker.removeLinks(
                context: context, label: label, expecting: shown, sharing: sharing)
        } catch {
            // The links may be gone though their record was not saved, so the status must say so.
            Shared.rebuildStatus(context)
            throw error
        }
        print(
            "Removed \(result.removed) links. Left \(result.kept) paths that are not the recorded link."
        )
        if sharing != nil {
            for line in Shared.sharingEndedLines(context, label) { print(line) }
        }
        print("The account now counts as not linked.")
        Shared.rebuildStatus(context)
    }
}
