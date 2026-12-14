import ArgumentParser
import Core
import Foundation

struct AddCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "add",
        abstract:
            "Add an account to the pool. It writes the registry entry and deletes a reading another account left under the label.",
        discussion:
            "A token account gets its token from `agent-balancer login <label>`. A folder account (--kind folder) gets its own config folder, which you link and sign in to yourself. With --engine codex the account is a login account in Codex's own folder: you sign in with Codex in your own terminal, and `agent-balancer refresh` reads its usage. With --engine codex --kind folder it gets a folder of its own instead, which `agent-balancer login <label>` signs in through Codex's own login."
    )

    @Argument(help: "The label for the account: lowercase letters, digits and hyphens.")
    var label: String

    @Option(name: .long, help: "The engine of the account: claude (the default) or codex.")
    var engine: String = Engine.claude

    @Option(
        name: .long,
        help:
            "The account kind: token (the default) or folder. A codex account is a login account, or a folder account with its own folder."
    )
    var kind: String?

    @Option(name: .long, help: "A note for you: the email of the account. It is never checked.")
    var email: String?

    @Option(name: .long, help: "The last day of the account, like 2026-12-31.")
    var ends: String?

    @Flag(
        name: .customLong("ending-soon"),
        help:
            "Spend this account first, unless it has no 5-hour reading. Use it or --ends, not both."
    )
    var endingSoon = false

    func run() throws {
        let context = try ToolContext.current()
        guard registryKnows(engine) else {
            throw ToolError("The engine must be claude or codex.")
        }
        let kind = try resolvedKind()
        let codexFolder = engine == Engine.codex && kind == Kind.folder
        var probeLocks: [FileLock] = []
        defer { for lock in probeLocks { lock.release() } }
        var madeFolder = false
        // The folders that were there before, which taking back what `add` made leaves.
        var foldersThere = 0
        // Checked and saved under the pick lock, so a concurrent remove cannot drop this entry.
        try TokenAccounts.updateConfig(context: context, backup: true) { config in
            guard ConfigValidator.isValidLabel(label) else {
                throw ToolError(
                    "Label '\(Display.safe(label))' is not valid. Use 1 to 32 lowercase letters, digits or hyphens, starting with a letter or digit."
                )
            }
            guard config.account(label) == nil else {
                throw ToolError("Label '\(Display.safe(label))' is already used.")
            }
            guard Kind.addable.contains(kind) || engine == Engine.codex else {
                throw ToolError(
                    kind == Kind.login
                        ? "A login account comes from `agent-balancer init`."
                        : "The kind must be token or folder.")
            }
            // Codex's own folder holds one sign-in; a folder account has a folder of its own.
            if engine == Engine.codex, kind == Kind.login,
                config.accounts.contains(where: {
                    $0.resolvedEngine == engine && $0.kind == Kind.login
                })
            {
                throw ToolError(
                    "A Codex account already exists: Codex keeps one sign-in in its own folder, so one account stands for it. A folder account (--kind folder) gets a folder of its own."
                )
            }
            // A token file left by an earlier account of this label is never taken over, and one
            // the tool cannot check may be such a file; one check decides both.
            if try TokenStore.requireCheckedForAdd(context: context, label: label) {
                throw ToolError(
                    "A token file from an earlier account '\(Display.safe(label))' is still saved. Run `agent-balancer remove \(label)` in Terminal first, then add it again."
                )
            }
            if codexFolder {
                // A folder that holds anything may hold another account's sign-in.
                try CodexFolder.requireMakeable(context: context, label: label)
            } else if kind == Kind.folder {
                // The path rules of section 5.2 are checked before anything is created.
                _ = try FolderPaths.configDir(context: context, label: label)
                if FolderPaths.state(context: context, label: label) == .refused {
                    throw ToolError(
                        FolderPaths.refusalText(context: context, label: label, orRemove: false))
                }
            }
            if let email, !email.contains("@") || email.contains(" ") {
                throw ToolError("That is not an email address.")
            }
            if let ends, !ConfigValidator.isTodayOrLater(ends) {
                throw ToolError("ends must be today or a later date, like 2026-12-31.")
            }
            if ends != nil, endingSoon {
                throw ToolError(
                    "Use --ends or --ending-soon, not both: an account keeps one end marker.")
            }
            // A reading another account left under this label never starts this one.
            probeLocks = try TokenAccounts.takeProbeLocks(
                context: context, labels: [label], config: config)
            try ReadingStore(context: context).deleteBeforeChange(label: label)
            if codexFolder {
                // What a stopped write made goes again, still under the lock.
                foldersThere = CodexFolder.foldersThere(context: context, label: label)
                do {
                    try CodexFolder.make(context: context, label: label)
                } catch {
                    CodexFolder.removeOwnFiles(
                        context: context, label: label, keeping: foldersThere)
                    throw error
                }
                madeFolder = true
            } else if kind == Kind.folder {
                // An empty folder, private to you. An older one with this name is kept as it is.
                try NoFollowWriter(root: context.dataRoot).prepare(
                    folders: FolderPaths.folders(label: label))
            }
            var added = Account(
                label: label, kind: kind, role: Role.pool, email: email, endsAt: ends,
                endingSoon: endingSoon ? true : nil)
            if engine != Engine.claude { added.engine = engine }
            config.accounts.append(added)
        } notSaved: {
            // A refused save keeps no folder it made for an account the registry does not hold.
            if madeFolder {
                CodexFolder.removeOwnFiles(context: context, label: label, keeping: foldersThere)
            }
        }
        for lock in probeLocks { lock.release() }
        if codexFolder {
            let dir = try CodexFolder.home(context: context, label: label)
            print("Added '\(Display.safe(label))' as a Codex folder account in the pool.")
            print("Its folder is \(context.display(dir)). Next:")
            print("  1. agent-balancer login \(label)")
            print("  2. agent-balancer refresh")
        } else if engine == Engine.codex {
            print("Added '\(Display.safe(label))' as a Codex account in the pool.")
            print(
                "Next, sign in with Codex in your own terminal (`codex login`), then run `agent-balancer refresh` to read its usage."
            )
        } else if kind == Kind.folder {
            let dir = try FolderPaths.configDir(context: context, label: label)
            print("Added '\(Display.safe(label))' as a folder account in the pool.")
            print("Its folder is \(context.display(dir)). Next:")
            print("  1. agent-balancer link \(label)")
            print("  2. agent-balancer login \(label)")
            print("  3. \(Messages.trustStep)")
            print("Note: \(Messages.notCarriedOver)")
            print(Messages.oneAccountPerFolder)
        } else {
            print("Added '\(Display.safe(label))' as a token account in the pool.")
            print("Next, run `agent-balancer login \(label)` in Terminal to sign it in.")
        }
        Shared.rebuildStatus(context)
    }

    /// The engines `add` makes accounts for.
    private func registryKnows(_ name: String) -> Bool {
        [Engine.claude, Engine.codex].contains(name)
    }

    /// The kind of the new account: a Codex account is a login account in Codex's own folder
    /// unless it asks for a folder of its own; a Claude Code account is a token account unless it
    /// says otherwise.
    private func resolvedKind() throws -> String {
        if engine == Engine.codex {
            guard kind == nil || kind == Kind.login || kind == Kind.folder else {
                throw ToolError(
                    "A Codex account is a login account or a folder account: leave out --kind, or give --kind folder."
                )
            }
            return kind ?? Kind.login
        }
        return kind ?? Kind.token
    }
}
