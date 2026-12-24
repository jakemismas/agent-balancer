import Foundation

/// What a read of the Antigravity account came to.
public enum AntigravityStatus: Equatable, Sendable {
    /// A new reading was stored.
    case read(Reading)
    /// No reading: the account cannot be picked. `note` is the fix when the program was refused.
    case unavailable(Unavailable, note: String?)
}

public struct AntigravityRefresh: Equatable, Sendable {
    public var label: String
    public var status: AntigravityStatus

    public var failed: Bool {
        if case .unavailable = status { return true }
        return false
    }

    /// The line `refresh --engine antigravity` prints for the account: each model group's windows,
    /// or the reason there is none. It names a field of the shape and never vendor text.
    public var line: String {
        switch status {
        case .read(let reading):
            let groups = (reading.groups ?? [:]).sorted { $0.key < $1.key }.map { name, windows in
                func percent(_ window: WindowReading?) -> String {
                    window.map { Display.percent1($0.usedPercent) } ?? "n/a"
                }
                return "\(Display.safe(name, limit: 64)): week "
                    + "\(percent(windows[WindowName.sevenDay])), 5 hour "
                    + percent(windows[WindowName.fiveHour])
            }
            return "read (" + groups.joined(separator: "; ") + ")"
        case .unavailable(.noTestedVersion, _):
            return Messages.antigravityWaits
        case .unavailable(.vendorChanged(field: "folder"), let note?)
        where note == Messages.refreshNotChecked:
            return note
        case .unavailable(.vendorChanged(field: "files"), let note?)
        where note.hasPrefix("Could not write "):
            // The reply was fine; the write failed, and its text says why.
            return "unavailable (" + note + ")"
        case .unavailable(let reason, let note):
            return "unavailable (\(Self.text(reason)))" + (note.map { " " + $0 } ?? "")
        }
    }

    static func text(_ reason: Unavailable) -> String {
        switch reason {
        case .notInstalled: return "agy is not installed"
        case .signedOut:
            return
                "signed out, or signed in with a Gemini API key: sign in with your Google account in your own terminal (agy login)"
        case .timeout: return "agy did not answer in time"
        case .personOnly: return "read only on your refresh"
        case .versionUntested(let version):
            return "agy \(Display.safe(version, limit: 40)) is untested"
        case .noTestedVersion: return "no agy version is tested yet"
        case .vendorChanged(let field):
            return "the reply did not match what this tool reads: \(field)"
        }
    }
}

/// Reads the Antigravity account's usage through `agy usage --json` and stores the reading. Only
/// `refresh --engine antigravity`, which a person runs or the menu runs on a person's click, calls
/// it: no timer, no background refresh and no pick reaches it. The vendor's profile is never
/// opened or written; the program reads its own. Until the engine table records a tested `agy`
/// version window, every read refuses before anything starts.
public struct AntigravityReader: Sendable {
    /// The longest one read may take, both children together, before they are ended.
    public static let killSeconds: TimeInterval = 30
    /// Seconds to wait for another read of the same account.
    static let lockWaitSeconds: TimeInterval = 40
    #if DEBUG
        /// A test's stand-in for the window a recorded reply will give the table, as `low...high`.
        /// A release build reads no variable.
        static let testWindowName = "AGENT_BALANCER_TEST_AGY_WINDOW"
    #endif

    public let context: ToolContext
    public let config: Config
    public var store: ReadingStore
    public var clock: @Sendable () -> Date = { Date() }
    /// The bound of one read; tests shorten it.
    var kill: TimeInterval = AntigravityReader.killSeconds
    /// Runs just before the lock is taken, so a test can end the data folder at that moment.
    var beforeLock: @Sendable () -> Void = {}
    /// The `agy` versions a read may ask for its usage: the engine table's tested window. While
    /// there is none, a read starts nothing.
    let window: ClosedRange<VendorVersion>?
    private let runner: AgyRunner
    private let provider = AntigravityProvider()
    private let writer: NoFollowWriter
    /// Whether setup had run when this reader was made. Once an uninstall took it, no check starts
    /// and none saves what it found.
    private let wasSetUp: Bool

    /// Throws while Antigravity is off, so no reader exists then and `agy` cannot start.
    public init(context: ToolContext, config: Config, store: ReadingStore? = nil) throws {
        try self.init(
            context: context, config: config, store: store, candidates: nil,
            window: Self.testedWindow(context))
    }

    /// `candidates` and `window` are for tests that must stay inside their temporary home.
    init(
        context: ToolContext, config: Config, store: ReadingStore?, candidates: [URL]?,
        window: ClosedRange<VendorVersion>?
    ) throws {
        guard config.antigravity.enabled else { throw ToolError(Messages.antigravityOff) }
        self.context = context
        self.config = config
        self.store = store ?? ReadingStore(context: context)
        self.window = window
        self.runner = AgyRunner(context: context, candidates: candidates)
        self.writer = NoFollowWriter(root: context.dataRoot)
        self.wasSetUp = ConfigStore(context: context).isSetUp
    }

    /// The window a read keeps to: the engine table's, nil until a reply from a real account is
    /// recorded.
    static func testedWindow(_ context: ToolContext) -> ClosedRange<VendorVersion>? {
        #if DEBUG
            if let text = context.ambient[testWindowName] {
                let ends = text.components(separatedBy: "...")
                guard ends.count == 2, let low = VendorVersion(ends[0]),
                    let high = VendorVersion(ends[1]), low <= high
                else { return nil }
                return low...high
            }
        #endif
        return EngineTable.antigravity.testedVersions
    }

    /// Reads each Antigravity account of `accounts`, and leaves the rest alone.
    public func refresh(accounts: [Account]) -> [AntigravityRefresh] {
        accounts.filter { $0.resolvedEngine == Engine.antigravity }.map { refresh(account: $0) }
    }

    func refresh(account: Account) -> AntigravityRefresh {
        func result(_ status: AntigravityStatus) -> AntigravityRefresh {
            AntigravityRefresh(label: account.label, status: status)
        }
        guard account.resolvedEngine == Engine.antigravity else {
            return result(.unavailable(.vendorChanged(field: "engine"), note: nil))
        }
        let plan = NoFollowWriter.Plan(
            step: "check",
            targets: [
                .file([], ConfigStore.fileName, [.read]),
                .file(Layout.locksFolders, Layout.lockName(account.label), [.lock]),
                .file(
                    Layout.readingsFolders, Layout.readingName(account.label),
                    [.read, .replace, .delete]),
                .file(Layout.logsFolders, Layout.logName, [.append]),
            ])
        return NoFollowWriter.run(context.dataRoot, plan) {
            do {
                // The wait ends with the command's children; past that end the read is a timeout.
                let wait = ChildDeadline.allowed(Self.lockWaitSeconds)
                beforeLock()
                // The lock makes its folder when it is missing, so an uninstall that removed the
                // setup meanwhile must stop the check first.
                guard Refresher.setupHolds(wasSetUp: wasSetUp, context: context) else {
                    return result(
                        .unavailable(
                            .vendorChanged(field: "folder"), note: Messages.refreshNotChecked))
                }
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
                    .unavailable(
                        .vendorChanged(field: "files"),
                        note: Display.safe(error.message, limit: 400)))
            } catch {
                return result(.unavailable(.vendorChanged(field: "files"), note: nil))
            }
        }
    }

    /// One read under the account's lock, both children within `kill` seconds. A read with no
    /// reading removes the stored one, so an account that cannot be read now is never picked on
    /// what it held before.
    private func read(_ account: Account) throws -> AntigravityStatus {
        // With no tested version, nothing starts, not even `agy --version`.
        guard let window else { return try fail(account, .noTestedVersion, note: nil) }
        guard let command = provider.readCommand(for: account) else {
            return try fail(account, .vendorChanged(field: "kind"), note: nil)
        }
        let passProxy = config.probe.passProxyEnv
        let bound = kill
        let outcome: Result<AgyAnswer, ToolError> = ChildDeadline.within(
            until: Date().addingTimeInterval(bound)
        ) {
            do {
                let answer = try runner.run(
                    .run(.agy, arguments: EngineTable.AgyCommands.version),
                    passProxyEnv: passProxy, timeout: bound)
                // Only a version inside the tested window is asked for its usage.
                guard let version = CodexReader.version(of: answer) else {
                    return .success(
                        .refused(answer.timedOut ? .timeout : .vendorChanged(field: "version")))
                }
                guard let parsed = VendorVersion(version), window.contains(parsed) else {
                    return .success(.refused(.versionUntested(version)))
                }
                let output = try runner.run(command, passProxyEnv: passProxy, timeout: bound)
                return .success(.answered(version, output))
            } catch let error as ToolError {
                return .failure(error)
            } catch {
                return .failure(ToolError("Could not start agy.", code: .checkFailed))
            }
        }
        switch outcome {
        case .failure(let error):
            return try fail(
                account, .notInstalled, note: Display.safe(error.message, limit: 400))
        case .success(.refused(let reason)):
            return try fail(account, reason, note: nil)
        case .success(.answered(let version, let output)):
            switch provider.parse(output, for: account, now: clock()) {
            case .unavailable(let reason):
                return try fail(account, reason, note: nil)
            case .reading(var reading):
                guard Refresher.maySave(account, wasSetUp: wasSetUp, context: context) else {
                    return Self.goneMeanwhile
                }
                reading.vendorVersion = version
                try store.saveFromReader(reading, label: account.label)
                return .read(reading)
            }
        }
    }

    /// What a read says when the setup or the account went while the program ran: a save
    /// would bring it back.
    private static let goneMeanwhile = AntigravityStatus.unavailable(
        .vendorChanged(field: "folder"), note: Messages.refreshNotChecked)

    private func fail(
        _ account: Account, _ reason: Unavailable, note: String?
    ) throws -> AntigravityStatus {
        guard Refresher.maySave(account, wasSetUp: wasSetUp, context: context) else {
            return Self.goneMeanwhile
        }
        try store.delete(label: account.label)
        return .unavailable(reason, note: note)
    }
}

/// What the children of one read gave: the usage reply with the version that gave it, or why the
/// usage was not asked for.
private enum AgyAnswer {
    case answered(String, RunOutput)
    case refused(Unavailable)
}
