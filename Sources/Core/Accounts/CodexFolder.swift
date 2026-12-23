import Foundation

/// A Codex account whose home is a folder the tool makes: `engines/codex/<label>/` under the data
/// folder. `CODEX_HOME` names it for every child of the account and is never left unset for it.
/// The tool writes one file there, `config.toml`, which tells Codex to keep the sign-in in that
/// folder. Every other file in it is Codex's own: the tool never opens, reads, copies or deletes
/// one, the sign-in included. The one exception is a temporary file that a stopped write of
/// `config.toml` left, which upkeep reads and deletes once it is stale (`Upkeep.sweep`).
public enum CodexFolder {
    static let enginesFolderName = "engines"

    /// The one file the tool makes in the folder.
    public static let configName = "config.toml"

    /// All the file holds: where Codex keeps the sign-in. No credential.
    public static let configText = "cli_auth_credentials_store = \"file\"\n"

    /// The folder that holds each account's folder: `engines/codex`.
    static let parentFolders = [enginesFolderName, Engine.codex]

    /// Folders under the data folder: `engines/codex/<label>`.
    public static func folders(label: String) -> [String] {
        parentFolders + [label]
    }

    /// The labels of the Codex folder accounts in `config`, each the name of a folder they use.
    static func labels(in config: Config?) -> Set<String> {
        Set(
            (config?.accounts ?? []).filter {
                $0.resolvedEngine == Engine.codex && $0.kind == Kind.folder
            }.map(\.label))
    }

    /// The folder as a person types it, with the home folder as `~`.
    public static func place(label: String) -> String {
        NoFollowWriter.place(folders(label: Display.safe(label, limit: 32)))
    }

    /// The absolute folder of one Codex folder account. A label that is not valid, or a path that
    /// fails the folder pattern, is refused. Nothing is created or opened.
    public static func home(context: ToolContext, label: String) throws -> URL {
        guard ConfigValidator.isValidLabel(label) else { throw ToolError("Label is not valid.") }
        var url = context.dataRoot
        for part in folders(label: label) { url.appendPathComponent(part, isDirectory: true) }
        guard FolderPaths.isValidPath(url.path) else {
            throw ToolError(
                "The account folder path cannot be written safely into a command line. Move your home data to a path of letters, digits, dots, hyphens and underscores."
            )
        }
        return url
    }

    /// What opening the folder says, with no link followed at any level from the data folder
    /// down: a link in `engines`, `engines/codex` or on the folder itself is refused.
    public static func state(context: ToolContext, label: String) -> FolderPaths.FolderState {
        do {
            let fd = try NoFollowWriter.openFolder(
                root: context.dataRoot, folders: folders(label: label), create: false,
                ownerId: context.ownerId)
            guard fd >= 0 else { return .missing }
            close(fd)
            return .ready
        } catch {
            return .refused
        }
    }

    /// Why a child of the account may not start in its folder.
    public enum Problem: Equatable, Sendable {
        case missing
        /// A link, a file, another user's folder, or one the folder checks refuse.
        case refused
        /// The folder holds no config file of the tool's as a regular file of the user's, so
        /// Codex could keep the sign-in somewhere else.
        case noConfig
    }

    /// Why the account's folder cannot be used now, or nil when it can. The config file is judged
    /// by `lstat` alone and never opened.
    public static func problem(context: ToolContext, label: String) -> Problem? {
        switch state(context: context, label: label) {
        case .missing: return .missing
        case .refused: return .refused
        case .ready:
            let writer = NoFollowWriter(root: context.dataRoot)
            guard
                let facts = try? writer.checkedInfo(
                    folders: folders(label: label), name: configName),
                facts.isRegularFile, facts.ownedByUser
            else { return .noConfig }
            return nil
        }
    }

    /// The folder a child of the account starts in. A missing or refused folder, or one without
    /// the tool's config file, throws its fix, so no program ever runs where its sign-in could go
    /// elsewhere.
    public static func usableHome(context: ToolContext, label: String) throws -> URL {
        let url = try home(context: context, label: label)
        switch problem(context: context, label: label) {
        case nil: return url
        case .missing: throw ToolError(FolderPaths.missingText(label), code: .checkFailed)
        case .refused:
            throw ToolError(refusalText(context: context, label: label), code: .checkFailed)
        case .noConfig: throw ToolError(configMissingText(label), code: .checkFailed)
        }
    }

    /// What a refused folder's text says, with the fix for what is there.
    public static func refusalText(context: ToolContext, label: String, orRemove: Bool = true)
        -> String
    {
        FolderPaths.refusalText(
            context: context, label: label, path: folders(label: label), orRemove: orRemove)
    }

    static func configMissingText(_ label: String) -> String {
        let safe = Display.safe(label, limit: 32)
        return
            "The folder of '\(safe)' lacks the \(configName) this tool wrote, which keeps the Codex sign-in in that folder. Run `agent-balancer remove \(safe)`, delete the folder `\(place(label: label))`, then add it again and sign it in. A Codex sign-in left in that folder goes with it."
    }

    /// What `remove` says once Codex signed the account out and its folder stays, by what became of
    /// the config file. Each names the folder, and a file of the tool's that stays by its path.
    public static func signedOutFolderText(label: String, config: NoFollowWriter.OwnFileRemoval)
        -> String
    {
        let shown = place(label: label)
        let file = "`\(shown)/\(configName)`"
        let deleteAll = "To delete them, delete that folder yourself."
        switch config {
        case .kept:
            return
                "Codex signed it out. \(file) is not the file this tool wrote, so it stays, with its folder `\(shown)`. \(deleteAll)"
        case .failed:
            return
                "Codex signed it out. \(file) could not be deleted, so it stays, with its folder `\(shown)`. \(deleteAll)"
        case .keptAs(let aside):
            return
                "Codex signed it out. The file this tool checked at \(file) stays as `\(shown)/\(Display.safe(aside, limit: 64))`, since another file took its name while it was checked. Both stay with the folder `\(shown)`. \(deleteAll)"
        case .stuckAs(let aside):
            return
                "Codex signed it out. The file this tool checked at \(file) was not deleted and could not be moved back, so it stays as `\(shown)/\(Display.safe(aside, limit: 64))`, with its folder `\(shown)`. \(deleteAll)"
        case .deleted, .missing:
            return
                "Codex signed it out. Its folder `\(shown)` stays with files Codex made in it, which this tool never opens or deletes. \(deleteAll)"
        }
    }

    /// The folder rules of a Codex folder account's registry entry: the path matches the folder
    /// pattern, and a folder that is there passes the folder checks. A missing folder passes.
    static func requireValid(context: ToolContext, label: String) throws {
        _ = try home(context: context, label: label)
        if state(context: context, label: label) == .refused {
            throw ToolError(refusalText(context: context, label: label))
        }
    }

    /// The checks `make` needs, run before `add` changes anything: a refused folder is refused,
    /// and so is one that is already there and holds anything, which may be an earlier account's
    /// sign-in that the tool never takes over.
    public static func requireMakeable(context: ToolContext, label: String) throws {
        _ = try home(context: context, label: label)
        switch state(context: context, label: label) {
        case .missing: return
        case .refused:
            throw ToolError(refusalText(context: context, label: label, orRemove: false))
        case .ready:
            let names = try NoFollowWriter(root: context.dataRoot).listNames(
                folders: folders(label: label))
            guard names.isEmpty else {
                let safe = Display.safe(label, limit: 32)
                throw ToolError(
                    "Account '\(safe)': its folder `\(place(label: label))` already holds files, such as a sign-in an earlier account left there, which this tool never takes over or deletes. Delete that folder yourself, or add the account under another label."
                )
            }
        }
    }

    /// For `add`, after `requireMakeable` under the same lock: makes the folder and each missing
    /// folder above it at 0700, and the config file at 0600, all through the no-follow writer.
    public static func make(context: ToolContext, label: String) throws {
        try NoFollowWriter(root: context.dataRoot).put(
            Data(configText.utf8), folders: folders(label: label), name: configName)
    }

    /// What `removeOwnFiles` did: with the config file, and whether the folder is gone.
    public struct Removal: Equatable, Sendable {
        public var config: NoFollowWriter.OwnFileRemoval
        public var folderGone: Bool
    }

    /// Deletes the config file only while it is the one the tool wrote, a regular file of the
    /// user's that holds exactly `configText`, byte for byte (`NoFollowWriter.removeOwnFile`),
    /// then the folder and each folder above it up to `engines` while it is empty, leaving the
    /// first `keeping` folders of `folders(label:)`, counted from `engines`. Anything else in the
    /// folder, a link or a changed or foreign config file included, stays and keeps the folder.
    @discardableResult
    public static func removeOwnFiles(context: ToolContext, label: String, keeping: Int = 0)
        -> Removal
    {
        let writer = NoFollowWriter(root: context.dataRoot)
        let path = folders(label: label)
        let config: NoFollowWriter.OwnFileRemoval
        do {
            config = try writer.removeOwnFile(
                folders: path, name: configName, holding: Data(configText.utf8))
        } catch {
            config = .failed
        }
        for depth in stride(from: path.count, to: max(0, keeping), by: -1) {
            _ = try? writer.removeEmptyFolder(
                parent: Array(path.prefix(depth - 1)), name: path[depth - 1])
        }
        return Removal(
            config: config, folderGone: state(context: context, label: label) == .missing)
    }

    /// How many folders of `folders(label:)`, counted from `engines`, are real folders of the
    /// user's now, so `add` takes back only the folders it makes. Each name is judged by `lstat`,
    /// and no link is followed.
    public static func foldersThere(context: ToolContext, label: String) -> Int {
        let writer = NoFollowWriter(root: context.dataRoot)
        let path = folders(label: label)
        var count = 0
        while count < path.count,
            (try? writer.folderEntry(parent: Array(path.prefix(count)), name: path[count]))
                == .folder
        {
            count += 1
        }
        return count
    }

    /// Why no child of the account may start in its folder now, as a recipe for it would refuse:
    /// the folder checks, the tool's config file, and a folder that is Codex's default one. Nil
    /// when it may.
    public static func unusableReason(context: ToolContext, label: String) -> String? {
        do {
            let folder = try usableHome(context: context, label: label)
            try CodexRunner.requireOwnHome(folder, context: context)
            return nil
        } catch {
            return Display.safe(ToolError.text(of: error), limit: 300)
        }
    }
}

extension Account {
    /// A folder account's own folder, as names below the data folder: a Codex account's under
    /// `engines/codex`, a Claude Code account's under `accounts`.
    var ownFolders: [String] {
        resolvedEngine == Engine.codex
            ? CodexFolder.folders(label: label) : FolderPaths.folders(label: label)
    }
}

/// `login` and `logout` of a Codex folder account. Codex's own program, started in the account's
/// folder with arguments from the engine table, does the sign-in or the sign-out; the tool sees
/// neither and then drops the account's stored reading, which belongs to the sign-in before.
public enum CodexSignIn {
    /// What a `login` came to.
    public struct Login: Equatable, Sendable {
        /// Codex's exit status, or 128 plus the signal number.
        public let status: Int32
        /// Why the stored reading of the sign-in before could not be deleted, or nil.
        public let readingLeft: String?
    }

    /// Starts `codex login` in the account's folder with the terminal attached. Any window or
    /// browser it needs is Codex's own; the tool opens none.
    public static func login(context: ToolContext, account: Account, runner: CodexRunner) throws
        -> Login
    {
        let folder = try CodexFolder.usableHome(context: context, label: account.label)
        let status = try runner.loginAttached(home: folder)
        return Login(
            status: status, readingLeft: dropReading(context: context, label: account.label))
    }

    /// What the vendor's `logout` came to.
    public enum SignOut: Equatable, Sendable {
        case signedOut
        /// It could not start, ran out of time or exited with another status, in the tool's words.
        case notSignedOut(String)
    }

    /// Runs `codex logout` in the account's folder and keeps only its exit status: what it prints
    /// is Codex's own and is dropped. A folder that cannot be used starts nothing.
    public static func signOut(context: ToolContext, label: String, runner: CodexRunner) -> SignOut
    {
        do {
            let folder = try CodexFolder.usableHome(context: context, label: label)
            let output = try runner.logout(home: folder)
            if output.timedOut { return .notSignedOut("codex did not finish in time") }
            if output.status != 0 {
                return .notSignedOut("codex exited with status \(output.status)")
            }
            return .signedOut
        } catch {
            return .notSignedOut(Display.safe(ToolError.text(of: error), limit: 600))
        }
    }

    /// `logout`: the sign-out, then the stored reading goes, whatever the sign-out came to.
    public static func logout(context: ToolContext, account: Account, runner: CodexRunner)
        -> (signOut: SignOut, readingLeft: String?)
    {
        let result = signOut(context: context, label: account.label, runner: runner)
        return (result, dropReading(context: context, label: account.label))
    }

    /// `remove`'s sign-out, only while the registry still holds the account it read. Then the
    /// stored reading goes, whatever the sign-out came to, as `logout` drops it, so a remove that
    /// stops later never leaves an account that `pick` offers on the sign-in before.
    public static func signOutForRemove(context: ToolContext, account: Account, runner: CodexRunner)
        -> (signOut: SignOut, readingLeft: String?)
    {
        let result =
            Refresher.registryStillHolds(account, context: context)
            ? signOut(context: context, label: account.label, runner: runner)
            : .notSignedOut("the account changed while remove waited")
        return (result, dropReading(context: context, label: account.label))
    }

    /// Deletes the label's stored reading under its probe lock, so no read that ran beside the
    /// sign-in or sign-out saves one after it. Returns why it could not, or nil.
    static func dropReading(context: ToolContext, label: String) -> String? {
        do {
            let config = try? ConfigStore(context: context).load()
            let locks = try TokenAccounts.takeProbeLocks(
                context: context, labels: [label], config: config)
            defer { for lock in locks { lock.release() } }
            try ReadingStore(context: context).delete(label: label)
            return nil
        } catch {
            return Display.safe(ToolError.text(of: error), limit: 600)
        }
    }
}
