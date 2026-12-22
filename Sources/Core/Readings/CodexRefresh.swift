import Foundation

/// What a read of one Codex account came to.
public enum CodexStatus: Equatable, Sendable {
    /// A new reading was stored.
    case read(Reading)
    /// The stored reading is younger than `picker.maxReadingAgeMinutes`, so no program started.
    case fresh(Reading)
    /// No reading: the account cannot be picked. `note` is the fix when the program was refused.
    case unavailable(Unavailable, note: String?)
}

public struct CodexRefresh: Equatable, Sendable {
    public var label: String
    public var status: CodexStatus
    /// The account's kind, which says how it signs in again.
    public var kind: String = Kind.login

    public var failed: Bool {
        if case .unavailable = status { return true }
        return false
    }

    /// The line `refresh` prints for the account: the windows, or the reason there is none. It
    /// names a field of the contract and never vendor text.
    public var line: String {
        switch status {
        case .read(let reading): return Self.summary(reading, prefix: "read")
        case .fresh(let reading): return Self.summary(reading, prefix: "fresh")
        case .unavailable(.signedOut, let note) where kind == Kind.folder:
            // `codex login` would sign in Codex's own folder, not the account's.
            return
                "unavailable (signed out: sign in with agent-balancer login \(Display.safe(label, limit: 32)))"
                + (note.map { " " + $0 } ?? "")
        case .unavailable(let reason, let note):
            return "unavailable (\(Self.text(reason)))" + (note.map { " " + $0 } ?? "")
        }
    }

    static func summary(_ reading: Reading, prefix: String) -> String {
        func percent(_ window: WindowReading?) -> String {
            window.map { Display.percent1($0.usedPercent) } ?? "n/a"
        }
        let limited = reading.allowed == false ? ", limited" : ""
        return
            "\(prefix) (5 hour \(percent(reading.fiveHour)), week \(percent(reading.sevenDay))\(limited))"
    }

    static func text(_ reason: Unavailable) -> String {
        switch reason {
        case .notInstalled: return "codex is not installed"
        case .signedOut: return "signed out: sign in with codex in your own terminal"
        case .timeout: return "codex did not answer in time"
        case .personOnly: return "read only on your refresh"
        case .versionUntested(let version):
            return "codex \(Display.safe(version, limit: 40)) is untested"
        case .noTestedVersion: return "no codex version is tested yet"
        case .vendorChanged(let field):
            return "the reply did not match what this tool reads: \(field)"
        }
    }
}

/// Reads a Codex account's usage through `codex app-server` and stores the reading: the login
/// account's in the vendor's default folder, a folder account's in its own folder. No folder of
/// the vendor's is written and no sign-in file is opened: the program does its own.
public struct CodexReader: Sendable {
    public let context: ToolContext
    public let config: Config
    public var store: ReadingStore
    public var clock: @Sendable () -> Date = { Date() }
    private let runner: CodexRunner
    private let provider: CodexProvider
    private let writer: NoFollowWriter

    /// Seconds to wait for another read of the same account: the longest that read holds the
    /// account's lock, its `--version` child and its exchange with the graces after it, and 5
    /// more, as a Claude read waits for a probe.
    static func lockWait(_ config: Config) -> TimeInterval {
        CodexRunner.versionSeconds + Double(config.probe.timeoutSeconds)
            + ChildExchange.closeGrace + ChildExchange.killGrace + 5
    }

    public init(context: ToolContext, config: Config, store: ReadingStore? = nil) {
        self.init(context: context, config: config, store: store, candidates: nil)
    }

    /// `candidates` is for tests that must stay inside their temporary home.
    init(context: ToolContext, config: Config, store: ReadingStore?, candidates: [URL]?) {
        self.context = context
        self.config = config
        self.store = store ?? ReadingStore(context: context)
        self.runner = CodexRunner(context: context, candidates: candidates)
        self.provider = CodexProvider(context: context)
        self.writer = NoFollowWriter(root: context.dataRoot)
    }

    /// Reads each Codex account of `accounts`, one after another, and leaves the rest alone.
    public func refresh(accounts: [Account], force: Bool) -> [CodexRefresh] {
        accounts.filter { $0.resolvedEngine == Engine.codex }.map {
            refresh(account: $0, force: force)
        }
    }

    public func refresh(account: Account, force: Bool) -> CodexRefresh {
        func result(_ status: CodexStatus) -> CodexRefresh {
            CodexRefresh(label: account.label, status: status, kind: account.kind)
        }
        // A folder account's read also opens its own folder, through the folder checks.
        let own: [NoFollowWriter.Target] =
            account.kind == Kind.folder
            ? [.folder(CodexFolder.folders(label: account.label), [.open])] : []
        let plan = NoFollowWriter.Plan(
            step: "check",
            targets: [
                .file([], ConfigStore.fileName, [.read]),
                .file(Layout.locksFolders, Layout.lockName(account.label), [.lock]),
                .file(
                    Layout.readingsFolders, Layout.readingName(account.label),
                    [.read, .replace, .delete]),
                .file(Layout.logsFolders, Layout.logName, [.append]),
            ] + own)
        return NoFollowWriter.run(context.dataRoot, plan) {
            do {
                let maxAge = config.picker.maxReadingAgeMinutes
                if !force, let early = try store.load(label: account.label),
                    early.isFresh(now: clock(), maxAgeMinutes: maxAge)
                {
                    return result(.fresh(early))
                }
                // The wait ends with the command's children; past that end the read is a timeout.
                let wait = ChildDeadline.allowed(Self.lockWait(config))
                guard wait > 0,
                    let lock = try writer.acquireLock(
                        folders: Layout.locksFolders, name: Layout.lockName(account.label),
                        wait: wait)
                else { return result(.unavailable(.timeout, note: nil)) }
                defer { lock.release() }
                guard Refresher.registryStillHolds(account, context: context) else {
                    return result(.unavailable(.vendorChanged(field: "account"), note: nil))
                }
                return result(try read(account))
            } catch let error as ToolError {
                return result(
                    .unavailable(.vendorChanged(field: "files"), note: Display.safe(error.message)))
            } catch {
                return result(.unavailable(.vendorChanged(field: "files"), note: nil))
            }
        }
    }

    /// One read under the account's lock. A read with no reading removes the stored one, so an
    /// account that cannot be read now is never picked on what it held before.
    private func read(_ account: Account) throws -> CodexStatus {
        guard let command = provider.readCommand(for: account) else {
            return try fail(account, .vendorChanged(field: "kind"), note: nil)
        }
        // A folder account is read only in its own folder, never with the variable unset.
        var home: URL?
        if account.kind == Kind.folder {
            do {
                let folder = try CodexFolder.usableHome(context: context, label: account.label)
                try CodexRunner.requireOwnHome(folder, context: context)
                home = folder
            } catch let error as ToolError {
                return try fail(
                    account, .vendorChanged(field: "folder"),
                    note: Display.safe(error.message, limit: 400))
            }
        }
        let version: String?
        do {
            version = Self.version(of: try runner.version(home: home))
        } catch let error as ToolError {
            return try fail(account, .notInstalled, note: Display.safe(error.message, limit: 400))
        }
        let output: RunOutput
        do {
            output = try runner.exchange(
                command, home: home, passProxyEnv: config.probe.passProxyEnv,
                timeout: Double(config.probe.timeoutSeconds))
        } catch let error as ToolError {
            return try fail(account, .notInstalled, note: Display.safe(error.message, limit: 400))
        }
        let stored = try store.load(label: account.label)
        switch provider.parse(output, for: account, now: clock()) {
        case .unavailable(let reason):
            return try fail(account, reason, note: nil)
        case .reading(var reading):
            reading.vendorVersion = version
            // A vendor's "no answer" never lifts a limit it reported before.
            if reading.allowed == nil, stored?.allowed == false { reading.allowed = false }
            try store.saveFromReader(reading, label: account.label)
            return .read(reading)
        }
    }

    private func fail(_ account: Account, _ reason: Unavailable, note: String?) throws
        -> CodexStatus
    {
        try store.delete(label: account.label)
        return .unavailable(reason, note: note)
    }

    /// The release number in the text `codex --version` printed, such as `0.177.4` in
    /// `codex-cli 0.177.4`; nil when there is none. The first three numbers joined by dots count.
    static func version(of output: RunOutput) -> String? {
        guard !output.timedOut, output.status == 0,
            let range = output.stdout.range(
                of: #"[0-9]+\.[0-9]+\.[0-9]+"#, options: .regularExpression)
        else { return nil }
        let text = String(output.stdout[range])
        return VendorVersion(text) == nil ? nil : text
    }
}
