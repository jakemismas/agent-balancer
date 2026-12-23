import Foundation

/// Copies the trust the person gave the current folder on one of their Claude Code accounts to
/// another (docs/ARCHITECTURE.md section 5.8). Claude Code reports and records the trust itself, so
/// its configuration file is never opened here. Nothing is recorded without a report of another
/// account, in the same run, that it trusts the folder, and only a second report of the account
/// itself says that it worked.
public struct TrustCarry: Sendable {
    /// How an account that trusts the folder came to.
    public enum Outcome: Equatable, Sendable {
        case already
        case copied(from: String)

        public func text(for label: String) -> String {
            switch self {
            case .already: return Messages.trustedAlready(label)
            case .copied(let other): return Messages.trustCopied(label, from: other)
            }
        }
    }

    /// A folder whose trust is never copied, whatever any account trusts.
    public struct NeverCopied: Error, LocalizedError {
        let message: String
        public var errorDescription: String? { message }
    }

    /// Nothing was copied, or nothing confirms that it was.
    struct NotCopied: Error, LocalizedError {
        let reason: String
        /// What the person can do about it.
        let step: String
        /// What `run` says in place of the step. It starts Claude Code in the folder next, so only a
        /// step that no session settles stays in it.
        var next = Messages.trustAskedIfNeeded
        /// Whether trust landed on another repository, so nothing should start in the folder yet.
        var landed = false

        var errorDescription: String? {
            (landed ? Messages.trustStartNothing + " " : "") + reason + " " + step
        }
    }

    private let context: ToolContext
    private let config: Config
    private let runner: ClaudeRunner

    public init(context: ToolContext, config: Config) {
        self.context = context
        self.config = config
        runner = ProviderSeam.make(context: context).runner
    }

    /// Whether another account keeps a trust list of its own that could be asked for `label`.
    func hasOthers(than label: String) throws -> Bool {
        try !others(than: home(of: account(label))).lists.isEmpty
    }

    /// Makes the account `label` trust the current folder, or throws why it does not. Every step,
    /// the wait for another call included, ends within `TrustForm.carrySeconds`.
    public func ensure(_ label: String) throws -> Outcome {
        let end = CommandDeadline.end(
            context: context, started: Date(), seconds: TrustForm.carrySeconds)
        return try ChildDeadline.within(until: end) { try carry(to: label) }
    }

    private func carry(to label: String) throws -> Outcome {
        let target = try account(label)
        guard let current = FileFacts.resolve(FileManager.default.currentDirectoryPath) else {
            throw ToolError(Messages.trustFolderGone)
        }
        try refuse(
            current, covers: Messages.trustHomeFolder,
            unknown: ToolError(Messages.trustFolderGone))
        let folder = URL(fileURLWithPath: current)
        let home = try self.home(of: target)
        let accept = Messages.acceptTrust(on: label)
        let untested = try untestedVersion()
        let passProxy = config.probe.passProxyEnv

        /// The report of the account in `configDir` about the folder.
        func ask(_ configDir: URL?) throws -> TrustReport? {
            try runner.trustReport(of: folder, configDir: configDir, passProxyEnv: passProxy)
        }
        // A version that is not tested may have dropped the report, so the text names it too.
        let unanswered = NotCopied(
            reason: Messages.trustUnanswered(label) + (untested.map { " " + $0 } ?? ""),
            step: accept)
        guard let first = try ask(home) else { throw unanswered }
        if first.trusted { return .already }
        if let untested { throw NotCopied(reason: untested, step: accept) }
        // Trust is kept for the whole repository, which can reach further than the folder.
        guard let root = FileFacts.resolve(first.root.path) else { throw unanswered }
        try refuse(root, covers: Messages.trustHomeRepository, unknown: unanswered)

        guard
            let lock = try NoFollowWriter(root: context.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: Self.lockName(target, root: root),
                wait: ChildDeadline.allowed(TrustForm.carrySeconds))
        else {
            throw NotCopied(reason: Messages.trustBusy(label), step: Messages.trustTryAgain)
        }
        defer { lock.release() }

        /// Whether `report` says that the same folder or repository is trusted.
        func trusts(_ report: TrustReport?) -> Bool {
            report?.trusted == true && report?.root.path == first.root.path
        }
        // The call that held the lock may have recorded it meanwhile.
        if trusts(try ask(home)) { return .already }
        let (lists, refused) = others(than: home)
        var unknown = refused
        for (name, other) in lists {
            guard let report = try ask(other) else {
                unknown =
                    unknown ?? NotCopied(reason: Messages.trustUnanswered(name), step: accept)
                continue
            }
            guard trusts(report) else { continue }
            guard
                ChildDeadline.allowed(TrustForm.carrySeconds) >= TrustForm.leastExchangeSeconds
            else {
                throw NotCopied(
                    reason: Messages.trustOutOfTime(label), step: Messages.trustTryAgain)
            }
            // What the answer says decides nothing: an account can say yes and save nothing.
            _ = try runner.recordTrust(from: report, configDir: home, passProxyEnv: passProxy)
            let last = try ask(home)
            if trusts(last) { return .copied(from: name) }
            // Trusted, but for another checkout: a repository appeared above the folder meanwhile.
            if last?.trusted == true {
                throw NotCopied(
                    reason: Messages.trustMoved(label), step: Messages.trustTakeBack,
                    next: Messages.trustEndSession, landed: true)
            }
            throw NotCopied(reason: Messages.trustUnconfirmed(label), step: accept)
        }
        // That no account trusts the folder is known only once each of them has answered.
        throw unknown
            ?? NotCopied(
                reason: Messages.trustedNowhere(label), step: Messages.acceptTrust(on: nil))
    }

    // MARK: Accounts

    private func account(_ label: String) throws -> Account {
        guard let account = config.account(label) else {
            throw ToolError(Messages.noAccountLabelled(label))
        }
        guard account.resolvedEngine == Engine.claude else {
            throw ToolError(Messages.trustOtherEngine(label, account.resolvedEngine))
        }
        return account
    }

    /// The account's own folder, or nil for the default folder, whose one trust list the login
    /// account and every token account share. A missing folder throws, so nothing makes it again.
    private func home(of account: Account) throws -> URL? {
        guard account.kind == Kind.folder else { return nil }
        return try AccountKinds.probeContext(for: account, context: context).configDir
    }

    /// False for a folder account that is not linked or whose links are broken. A folder the
    /// checks refuse stays in, so its own fix is named.
    private func asksFolder(_ account: Account) -> Bool {
        switch Verifier.linkFacts(context: context, label: account.label).verdict {
        case .ok, .refused: return true
        default: return false
        }
    }

    /// The other trust lists to ask for a target in `home`, in the order of the registry, each once
    /// and under the first label that uses it. `refused` says why the first account whose folder
    /// the checks refuse cannot be asked. One whose folder is missing has no list to ask.
    private func others(than home: URL?) -> (
        lists: [(label: String, home: URL?)], refused: NotCopied?
    ) {
        var asked: Set<String?> = [home?.path]
        var lists: [(label: String, home: URL?)] = []
        var refused: NotCopied?
        for account in config.claudeOnly.accounts {
            // Claude Code runs with its own defaults in a folder whose settings are not shared.
            if account.kind == Kind.folder, !asksFolder(account) { continue }
            do {
                let other = try self.home(of: account)
                if asked.insert(other?.path).inserted { lists.append((account.label, other)) }
            } catch {
                guard refused == nil,
                    FolderPaths.state(context: context, label: account.label) != .missing
                else { continue }
                let fix = ToolError.text(of: error)
                refused = NotCopied(
                    reason: Messages.trustNotAsked(account.label), step: fix,
                    next: fix + " " + Messages.trustAskedIfNeeded)
            }
        }
        return (lists, refused)
    }

    /// Nil for a tested version, else why no trust is copied with this one. Claude Code documents
    /// neither trust call, so an older version is asked nothing and throws here. A newer one is
    /// still asked for the account's own report, which only reads: Claude Code updates itself, and
    /// that must not stop every launch in a folder that the account trusts.
    private func untestedVersion() throws -> String? {
        let output = try runner.run(
            arguments: EngineTable.ClaudeCommands.version, timeout: TrustForm.reportSeconds)
        guard let text = CodexReader.version(of: output), let version = VendorVersion(text),
            let tested = EngineTable.claudeTrustTested
        else {
            throw NotCopied(
                reason: Messages.trustVersionUnread, step: Messages.trustCheckVersion)
        }
        if tested.contains(version) { return nil }
        let reason = Messages.trustVersionUntested(text, oldest: tested.lowerBound)
        guard version > tested.upperBound else {
            throw NotCopied(reason: reason, step: Messages.trustUpdate)
        }
        return reason
    }

    // MARK: Folders

    /// Refuses the folder at the real path `path` when it is the home folder or holds it, which
    /// `covers` says, or when it is the tool's own folder or lies in it. Folders are compared by
    /// device and inode, since a firmlink spells one in another way. One that cannot be compared
    /// throws `unknown`.
    private func refuse(_ path: String, covers: String, unknown: any Error) throws {
        guard let folder = FileIdentity.of(path: path),
            let own = FileIdentity.of(path: context.dataRoot.path),
            let home = FileFacts.resolve(context.home.path), let volume = Self.mountPoint(of: home)
        else { throw unknown }
        if (Self.withParents(home) + Self.withParents(volume)).contains(folder) {
            throw NeverCopied(message: covers)
        }
        if Self.withParents(path).contains(own) {
            throw NeverCopied(message: Messages.trustOwnFolder)
        }
    }

    /// The folder at the real path `path` and each folder above it.
    private static func withParents(_ path: String) -> [FileIdentity] {
        var paths = [path]
        while let last = paths.last, last.count > 1 {
            paths.append((last as NSString).deletingLastPathComponent)
        }
        return paths.compactMap(FileIdentity.of(path:))
    }

    /// Where the volume that holds `path` is mounted. The home folders are on one that macOS mounts at
    /// `/System/Volumes/Data`, a folder that holds them all and that no walk up from `/Users` meets.
    private static func mountPoint(of path: String) -> String? {
        var volume = statfs()
        guard statfs(path, &volume) == 0 else { return nil }
        return withUnsafePointer(to: &volume.f_mntonname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
    }

    /// The lock of one trust list and one folder in it. Two folders of a repository share a lock, as
    /// they share the trust, and so do the accounts of the default folder, which have no label here.
    static func lockName(_ account: Account, root: String) -> String {
        let list = account.kind == Kind.folder ? account.label : ""
        return Layout.trustLockName(HookRecord.sha256(list + "\u{0}" + root))
    }
}
