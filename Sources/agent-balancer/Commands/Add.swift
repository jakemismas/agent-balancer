import ArgumentParser
import Core
import Foundation

struct AddCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "add",
        abstract:
            "Add an account to the pool. It writes the registry entry and deletes a reading another account left under the label.",
        discussion:
            "A token account gets its token from `agent-balancer login <label>`. A folder account (--kind folder) gets its own config folder, which you link and sign in to yourself. With --engine codex the account is a login account in Codex's own folder: you sign in with Codex in your own terminal, and `agent-balancer refresh` reads its usage. With --engine codex --kind folder it gets a folder of its own instead, which `agent-balancer login <label>` signs in through Codex's own login. With --engine antigravity, which is not verified with a real account yet and is off unless you turn it on with `agent-balancer config set antigravity.enabled true`, the one account is a login account in Antigravity's own profile; add it in your own terminal with --free-personal, and it is read only when you ask."
    )

    @Argument(help: "The label for the account: lowercase letters, digits and hyphens.")
    var label: String

    @Option(
        name: .long,
        help:
            "The engine of the account: claude (the default), codex, or antigravity once it is on."
    )
    var engine: String = Engine.claude

    @Flag(
        name: .customLong("free-personal"),
        help:
            "Antigravity only: you confirm the account is your own free personal Google account. It cannot be added without this."
    )
    var freePersonal = false

    @Option(
        name: .long,
        help:
            "The account kind: token (the default) or folder. A codex account is a login account, or a folder account with its own folder."
    )
    var kind: String?

    @Option(
        name: .long,
        help:
            "The email of the account: a note for a token account, and the email a folder account must sign in with. Another account cannot have the same one."
    )
    var email: String?

    @Option(name: .long, help: "The last day of the account, as YYYY-MM-DD.")
    var ends: String?

    @Flag(
        name: .customLong("ending-soon"),
        help:
            "Spend this account first, once its 5-hour use is known or `no-limit five_hour` is set or detected. Use it or --ends, not both."
    )
    var endingSoon = false

    /// An email has no white space and nothing `Display.safe` would change, and no other account
    /// has it: the picks skip every account whose email is shared.
    static func requireUsableEmail(
        _ email: String, in config: Config, forLabel label: String?, engine: String
    ) throws {
        // Another engine's sign-in is its own program's, so no address of it is stored.
        guard engine == Engine.claude else {
            throw ToolError(Messages.appliesOnlyToClaude("email"))
        }
        guard email.contains("@"), email.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
            Display.safe(email, limit: .max) == email
        else { throw ToolError("That is not an email address.") }
        let lower = email.lowercased()
        if let other = config.accounts.first(where: {
            $0.label != label && $0.resolvedEngine == Engine.claude
                && $0.email?.lowercased() == lower
        }) {
            throw ToolError(Messages.emailTaken(by: other.label))
        }
    }

    /// A folder left by an account that was removed may hold its chats and its sign-in. Another
    /// email than the one signed in there is refused. Any other answer, a failed check included,
    /// adds the account and returns the sentence that says the old folder is used again.
    static func checkEarlierFolder(context: ToolContext, label: String, email: String?) throws
        -> String?
    {
        guard ConfigValidator.isValidLabel(label),
            (try? ConfigStore(context: context).loadRequired())?.account(label) == nil,
            FolderPaths.state(context: context, label: label) == .ready,
            let folder = try? FolderPaths.configDir(context: context, label: label),
            FolderPaths.mayHoldChats(folder)
        else { return nil }
        let safe = Display.safe(label, limit: 32)
        var st = stat()
        if lstat(folder.appendingPathComponent("sessions").path, &st) == 0,
            (st.st_mode & S_IFMT) == S_IFLNK
        {
            throw ToolError(
                "The folder of an earlier account '\(safe)' holds chats and a `sessions` link to shared sessions. Use another label, or delete that link yourself. Nothing was added."
            )
        }
        if case .status(let status) = AuthStatusReader.read(
            runner: ProviderSeam.make(context: context).runner, configDir: folder, timeout: 10),
            status.loggedIn, let email, let actual = status.email,
            email.lowercased() != actual.lowercased()
        {
            throw ToolError(
                "The folder of an earlier account '\(safe)' holds the chats and the sign-in of another account. Use another label. Nothing was added."
            )
        }
        return "An earlier account's folder and its chats are used again for '\(safe)'."
    }

    func run() throws {
        let context = try ToolContext.current()
        guard registryKnows(engine) else {
            throw ToolError("The engine must be claude, codex or antigravity.")
        }
        guard engine == Engine.antigravity || !freePersonal else {
            throw ToolError("--free-personal is for an Antigravity account.")
        }
        if engine == Engine.antigravity {
            // On before anything else, so while it is off nothing of it is checked or written.
            guard try ConfigStore(context: context).loadRequired().antigravity.enabled else {
                throw ToolError(Messages.antigravityOff)
            }
            // The confirmation is the person's own, typed outside a chat session.
            try Shared.requireOwnTerminal(context)
            guard freePersonal else {
                throw ToolError(
                    "Add an Antigravity account only for your own free personal Google account, never a work one, and confirm it with --free-personal. Nothing was added."
                )
            }
        }
        let kind = try resolvedKind()
        let codexFolder = engine == Engine.codex && kind == Kind.folder
        // Before the pick lock, since the check starts `claude`.
        let earlierFolder =
            kind == Kind.folder && !codexFolder && engine == Engine.claude
            ? try Self.checkEarlierFolder(context: context, label: label, email: email) : nil
        var probeLocks: [FileLock] = []
        defer { for lock in probeLocks { lock.release() } }
        var madeFolder = false
        // The folders that were there before, which taking back what `add` made leaves.
        var foldersThere = 0
        // Checked and saved under the pick lock, so a concurrent remove cannot drop this entry.
        try TokenAccounts.updateConfig(context: context, backup: true) { config in
            guard ConfigValidator.isValidLabel(label) else {
                throw ToolError(
                    "Label '\(Display.typed(label))' is not valid. Use 1 to 32 lowercase letters, digits or hyphens, starting with a letter or digit."
                )
            }
            guard config.account(label) == nil else {
                // An end option typed for a label that exists is meant for that account.
                let end =
                    ends != nil || endingSoon
                    ? " To change its end, run `agent-balancer config set \(label) ends <date>` or `agent-balancer config set \(label) ending-soon true`."
                    : ""
                throw ToolError("Label '\(Display.typed(label))' is already used.\(end)")
            }
            guard Kind.addable.contains(kind) || engine != Engine.claude else {
                throw ToolError(
                    kind == Kind.login
                        ? "A login account comes from `agent-balancer init`."
                        : "The kind must be token or folder.")
            }
            // Antigravity's own profile holds one sign-in, so one account stands for it.
            if engine == Engine.antigravity,
                config.accounts.contains(where: { $0.resolvedEngine == Engine.antigravity })
            {
                throw ToolError(
                    "An Antigravity account already exists: Antigravity keeps one sign-in in its own profile, so one account stands for it."
                )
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
                // `remove` cannot clear a link or another entry that is no token file.
                if TokenStore.holdsNoTokenFileButAnEntry(context: context, label: label) {
                    throw ToolError(TokenStore.notAFileText(label: label))
                }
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
            if let email {
                try Self.requireUsableEmail(email, in: config, forLabel: nil, engine: engine)
            }
            if let ends, !ConfigValidator.isTodayOrLater(ends) {
                throw ToolError("ends must be YYYY-MM-DD, today or later.")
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
            if engine == Engine.antigravity { added.freePersonal = true }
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
        } else if engine == Engine.antigravity {
            print(
                "Added '\(Display.safe(label))' as an Antigravity account in the pool, which you confirmed is your own free personal Google account."
            )
            print(
                "Next, sign in with Antigravity in your own terminal (`agy login`). Antigravity waits for a tested agy version; once one is recorded, the refresh button beside Antigravity in the menu, or `agent-balancer refresh --engine antigravity`, reads it. Nothing reads it before you ask."
            )
        } else if engine == Engine.codex {
            print("Added '\(Display.safe(label))' as a Codex account in the pool.")
            print(
                "Next, sign in with Codex in your own terminal (`codex login`), then run `agent-balancer refresh` to read its usage."
            )
        } else if kind == Kind.folder {
            let dir = try FolderPaths.configDir(context: context, label: label)
            if let earlierFolder { print(earlierFolder) }
            print("Added '\(Display.safe(label))' as a folder account in the pool.")
            print("Its folder is \(context.display(dir)). Next:")
            // With no email its sign-in can never be confirmed, so setting it comes first.
            var step = 1
            if email == nil {
                print("  1. agent-balancer config set \(label) email <address>")
                step += 1
            }
            print("  \(step). agent-balancer link \(label)")
            print("  \(step + 1). agent-balancer login \(label)")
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
        [Engine.claude, Engine.codex, Engine.antigravity].contains(name)
    }

    /// The kind of the new account: a Codex account is a login account in Codex's own folder
    /// unless it asks for a folder of its own; a Claude Code account is a token account unless it
    /// says otherwise.
    private func resolvedKind() throws -> String {
        if engine == Engine.antigravity {
            guard kind == nil || kind == Kind.login else {
                throw ToolError(
                    "An Antigravity account is a login account in Antigravity's own profile: leave out --kind."
                )
            }
            return Kind.login
        }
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
