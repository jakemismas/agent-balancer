import Foundation
import Observation

/// How often the menu app looks and runs the tool. Tests shorten these.
public struct MenuTiming: Sendable {
    /// Seconds between `status --cached` runs.
    public var statusPollSeconds: Double = 60
    /// Seconds between reads of `status.json`, which stand in for a file watcher.
    public var fileReadSeconds: Double = 5
    /// Overrides `refresh.backgroundMinutes` as a number of seconds when set.
    public var refreshSecondsOverride: Double?
    public var refreshTimeoutSeconds: Double = 300
    public var statusTimeoutSeconds: Double = 60
    /// Seconds between the daily sign-in checks.
    public var signInCheckSeconds: Double = 86_400
    /// Seconds between looks at whether a sign-in check is due.
    public var signInPollSeconds: Double = 300
    public var signInTimeoutSeconds: Double = 120

    public init() {}
}

/// When the sign-in check runs: once a day, a failed one again after an hour, and never twice
/// within an hour.
public enum SignInSchedule {
    /// The least gap between two checks, whatever the timing says.
    public static let floorSeconds = 3_600.0

    /// True when no check has run, when a gap of at least `intervalSeconds` has passed, or when the
    /// clock stepped back by more than that, so a clock set far back cannot hold the check off.
    public static func due(now: Date, lastRun: Date?, intervalSeconds: Double) -> Bool {
        guard let lastRun else { return true }
        let gap = max(intervalSeconds, floorSeconds)
        let elapsed = now.timeIntervalSince(lastRun)
        return elapsed >= gap || elapsed <= -gap
    }
}

/// The state behind the menu: it reads the status document, runs the tool's `refresh` at launch
/// when the document is missing or old and then on a timer, and runs `status --cached` every 60
/// seconds. It writes no file and runs only the agent-balancer tool.
@MainActor @Observable
public final class MenuController {
    public private(set) var screen: MenuScreen
    public private(set) var refreshState: RefreshState = .idle

    @ObservationIgnored private let reader: StatusReader
    @ObservationIgnored private let runner: CLIRunner
    @ObservationIgnored private let timing: MenuTiming
    @ObservationIgnored private let clock: @Sendable () -> Date
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    /// True after the setup error failed a refresh begun with no config, which setup makes stale.
    @ObservationIgnored private var failedBeforeSetup = false
    /// When the refresh whose failed line shows ended; nil while no failed line shows.
    @ObservationIgnored private var refreshFailedAt: Date?
    /// Runs after each pass of the file loop, so an open Manage accounts window reads the same
    /// file on the same beat.
    @ObservationIgnored public var afterFileRead: (@MainActor () -> Void)?
    /// When set, replaces the sleep before each pass of the file loop, so a test can step it.
    @ObservationIgnored var fileWait: (@MainActor () async -> Void)?
    /// The same for the sign-in loop.
    @ObservationIgnored var signInWait: (@MainActor () async -> Void)?
    @ObservationIgnored private var lastSignInCheck: Date?
    /// True when the last check failed, so the next one is due after the floor, not a day.
    @ObservationIgnored private var lastSignInCheckFailed = false
    @ObservationIgnored private var signInCheckRunning = false
    /// Refreshes asked while a check runs; each continues when the check ends.
    @ObservationIgnored private var waitingForCheck: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private let signInNotices: SignInNoticeCenter?

    public init(
        context: ToolContext, runner: CLIRunner? = nil, timing: MenuTiming = MenuTiming(),
        clock: @escaping @Sendable () -> Date = { Date() },
        signInNotices: SignInNoticeCenter? = nil
    ) {
        self.signInNotices = signInNotices
        self.reader = StatusReader(context: context)
        self.runner = runner ?? CLIRunner(context: context)
        self.timing = timing
        self.clock = clock
        self.screen = .card(
            CardModel(
                title: "Reading accounts", text: "The first reading takes a minute.", command: nil,
                lines: []))
        reload()
    }

    /// Reads the files and rebuilds the screen. Once `config.json` loads as a valid config, it also
    /// clears a refresh that failed because setup had not run. Cheap, and safe to call often.
    public func reload() {
        let config = reader.validConfig()
        let tool = runner.lookup()
        if failedBeforeSetup && config != nil {
            failedBeforeSetup = false
            refreshState = .idle
            refreshFailedAt = nil
        }
        let inputs = MenuInputs(
            configExists: reader.configExists(), configAccounts: config?.accounts.count,
            cliFound: tool.found != nil, cliTried: runner.triedPaths, status: reader.load(),
            now: clock(),
            backgroundMinutes: StatusReader.backgroundMinutes(config), cliRefusal: tool.refusal,
            olderTool: runner.olderTool(at: tool.found), refreshFailedAt: refreshFailedAt)
        let next = MenuBuilder.screen(inputs)
        if next != screen { screen = next }
        if case .loaded(let snapshot) = inputs.status, let center = signInNotices {
            let fresh = center.process(snapshot)
            if !fresh.isEmpty { Task { [weak self] in await self?.recordNotices(fresh) } }
        }
    }

    public func start() {
        guard tasks.isEmpty else { return }
        tasks = [
            Task { [weak self] in await self?.checkTool() },
            Task { [weak self] in await self?.refreshLoop() },
            Task { [weak self] in await self?.statusLoop() },
            Task { [weak self] in await self?.fileLoop() },
            Task { [weak self] in await self?.signInLoop() },
        ]
    }

    public func stop() {
        for t in tasks { t.cancel() }
        tasks = []
    }

    /// Asks the tool its version and interface at launch, as the runner does again before each
    /// command, and shows an older tool's notice at once. Only the notice changes, so the next
    /// read of the files still decides the rest.
    func checkTool() async {
        let runner = self.runner
        _ = await Task.detached { runner.checkTool() }.value
        var next = screen
        next.notice = runner.olderTool(at: runner.lookup().found).map { MenuBuilder.toolNotice($0) }
        if next != screen { screen = next }
    }

    private func refreshIntervalSeconds() -> Double {
        timing.refreshSecondsOverride
            ?? Self.refreshSeconds(backgroundMinutes: reader.backgroundMinutes())
    }

    /// The refresh interval in seconds, worked out in `Double` so no interval can overflow.
    nonisolated static func refreshSeconds(backgroundMinutes: Int) -> Double {
        Double(backgroundMinutes) * 60
    }

    /// True when `status.json` is missing, cannot be read, or is older than the interval.
    private func needsLaunchRefresh() -> Bool {
        switch reader.load() {
        case .loaded(let snapshot):
            guard let at = snapshot.generatedAt else { return true }
            return clock().timeIntervalSince(at) > refreshIntervalSeconds()
        case .newerSchema: return false
        case .missing, .unreadable: return true
        }
    }

    private func refreshLoop() async {
        if needsLaunchRefresh() { await refreshNow() }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(refreshIntervalSeconds()))
            if Task.isCancelled { return }
            await refreshNow()
        }
    }

    private func statusLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(timing.statusPollSeconds))
            if Task.isCancelled { return }
            let runner = self.runner
            let timeout = timing.statusTimeoutSeconds
            _ = await Self.runOffMain { try runner.run(["status", "--cached"], timeout: timeout) }
            reload()
        }
    }

    private func fileLoop() async {
        while !Task.isCancelled {
            if let fileWait {
                await fileWait()
            } else {
                try? await Task.sleep(for: .seconds(timing.fileReadSeconds))
            }
            if Task.isCancelled { return }
            reload()
            afterFileRead?()
        }
    }

    func signInLoop() async {
        while !Task.isCancelled {
            if let signInWait {
                await signInWait()
            } else {
                try? await Task.sleep(for: .seconds(timing.signInPollSeconds))
            }
            if Task.isCancelled { return }
            await checkSignInsIfDue()
        }
    }

    /// Runs `agent-balancer signin-check` when a day has passed since the last one (an hour after
    /// a failed one), and never while the app's own refresh runs or another check does. A refresh
    /// asked during the check starts when it ends. The tool rebuilds the status itself, so the
    /// result only reloads the screen.
    func checkSignInsIfDue() async {
        guard refreshState != .running, !signInCheckRunning else { return }
        let now = clock()
        let interval =
            lastSignInCheckFailed ? SignInSchedule.floorSeconds : timing.signInCheckSeconds
        guard SignInSchedule.due(now: now, lastRun: lastSignInCheck, intervalSeconds: interval)
        else { return }
        lastSignInCheck = now
        signInCheckRunning = true
        defer {
            signInCheckRunning = false
            let waiting = waitingForCheck
            waitingForCheck = []
            for next in waiting { next.resume() }
        }
        let runner = self.runner
        let timeout = timing.signInTimeoutSeconds
        let result = await Self.runOffMain { try runner.run(["signin-check"], timeout: timeout) }
        if case .success(let output) = result, output.status == 0, !output.timedOut {
            lastSignInCheckFailed = false
        } else {
            lastSignInCheckFailed = true
        }
        reload()
        // A record that failed earlier is tried again here, once a day.
        if let pending = signInNotices?.pending.keys.sorted(), !pending.isEmpty {
            await recordNotices(pending)
        }
    }

    /// Tells the tool a notice was given, so it keeps the record. A failure leaves the account
    /// pending for the next daily check.
    func recordNotices(_ labels: [String]) async {
        let runner = self.runner
        let timeout = timing.signInTimeoutSeconds
        for label in labels where ConfigValidator.isValidLabel(label) {
            guard let end = signInNotices?.pending[label] else { continue }
            let instant = ISO8601DateFormatter().string(from: end)
            let result = await Self.runOffMain {
                try runner.run(["signin-noted", label, "--ends-at", instant], timeout: timeout)
            }
            if case .success(let output) = result, output.status == 0, !output.timedOut {
                signInNotices?.recorded(label, end: end)
            }
        }
        reload()
    }

    /// Runs `agent-balancer refresh`, shows progress, then the rebuilt status or the tool's own
    /// error text, or the rejection's lines when a current tool did not accept the call. The timer
    /// and Refresh now run this one; it never reads an engine read only on a click.
    public func refreshNow() async {
        await refresh { runner, timeout in try runner.run(["refresh"], timeout: timeout) }
    }

    /// A person's click on the refresh button of `engine`'s section: `agent-balancer refresh
    /// --engine <engine>`, for an engine the table reads only on a click. Nothing else runs it.
    public func refreshEngine(_ engine: String) async {
        guard MenuBuilder.refreshesOnClick(engine) else { return }
        await refresh { runner, timeout in
            try runner.run(["refresh", "--engine", engine], timeout: timeout)
        }
    }

    private func refresh(
        _ call: @escaping @Sendable (CLIRunner, TimeInterval) throws -> RunOutput
    ) async {
        if refreshState == .running { return }
        if signInCheckRunning {
            await withCheckedContinuation { waitingForCheck.append($0) }
            // Another refresh may have started while this one waited.
            if refreshState == .running { return }
        }
        let beforeSetup = !reader.configExists()
        refreshState = .running
        refreshFailedAt = nil
        failedBeforeSetup = false
        let runner = self.runner
        let timeout = timing.refreshTimeoutSeconds
        let result = await Self.runOffMain { try call(runner, timeout) }
        switch result {
        case .failure(let error as ToolRejection):
            refreshState = .rejected(error)
        case .failure(let error):
            refreshState = .failed(Display.firstLine(error.localizedDescription))
        case .success(let output):
            if output.timedOut {
                refreshState = .failed("Refresh timed out.")
            } else if output.status != 0 {
                let shown = Self.failedLine(output)
                refreshState = .failed(
                    shown.isEmpty ? "Refresh failed (exit \(output.status))." : shown)
                // The shown line decides, so a clear never hides another error's text.
                failedBeforeSetup = beforeSetup && shown.contains(Messages.notSetUp)
            } else {
                refreshState = .idle
            }
        }
        switch refreshState {
        case .failed, .rejected: refreshFailedAt = clock()
        case .idle, .running: refreshFailedAt = nil
        }
        reload()
    }

    /// The first line of a failed refresh's error text. With none, the first account line that says
    /// what failed, since `refresh` prints there the accounts it read too; else the first line.
    private static func failedLine(_ output: RunOutput) -> String {
        guard output.stderr.isEmpty else { return Display.firstLine(output.stderr) }
        let failed = output.stdout.split(whereSeparator: \.isNewline).first { line in
            guard let label = line.range(of: ": ") else { return false }
            let result = line[label.upperBound...]
            return ["Error ", "fable Error ", "unavailable ("].contains { result.hasPrefix($0) }
        }
        return Display.firstLine(failed.map(String.init) ?? output.stdout)
    }

    private static func runOffMain(
        _ work: @escaping @Sendable () throws -> RunOutput
    ) async -> Result<RunOutput, Error> {
        await Task.detached { Result { try work() } }.value
    }
}
