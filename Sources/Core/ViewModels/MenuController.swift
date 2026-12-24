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
    /// The longest the refresh loop sleeps before it asks again whether a refresh is due.
    public var refreshWakeSeconds: Double = 60
    /// The wait before each of the two retries of a failed refresh.
    public var refreshRetrySeconds: Double = 300
    public var statusTimeoutSeconds: Double = 60
    /// Seconds between the daily sign-in checks.
    public var signInCheckSeconds: Double = 86_400
    /// Seconds between looks at whether a sign-in check is due.
    public var signInPollSeconds: Double = 300
    public var signInTimeoutSeconds: Double = 120

    public init() {}
}

/// When the sign-in check runs: once a day, a failed one again after an hour, and never twice
/// within an hour. The refresh loop uses the same test with no floor.
public enum SignInSchedule {
    /// The least gap between two checks, whatever the timing says.
    public static let floorSeconds = 3_600.0

    /// True when no check has run, when a gap of at least `intervalSeconds` has passed, or when the
    /// clock stepped back by more than that, so a clock set far back cannot hold the check off.
    public static func due(
        now: Date, lastRun: Date?, intervalSeconds: Double, floor: Double = floorSeconds
    ) -> Bool {
        guard let lastRun else { return true }
        let gap = max(intervalSeconds, floor)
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
    /// True when the last refresh was one engine's click that worked while the failure of the full
    /// refresh stays shown, so the state returned to the failure and did not become one.
    public private(set) var refreshKeptFailure = false
    /// True while the failure shown is that of a full refresh, the only one an engine's success
    /// leaves standing.
    @ObservationIgnored private var failureFromFull = false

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
    /// When set, replaces the sleep before each pass of the file loop and gets the seconds it
    /// asks for, so a test can step it.
    @ObservationIgnored var fileWait: (@MainActor (Double) async -> Void)?
    /// When set, replaces the sleep of the refresh loop and gets the seconds it asks for.
    @ObservationIgnored var refreshWait: (@MainActor (Double) async -> Void)?
    /// The same for the sign-in loop.
    @ObservationIgnored var signInWait: (@MainActor () async -> Void)?
    /// The first error line of the last `status --cached` run that failed, else nil.
    @ObservationIgnored private var pollError: String?
    @ObservationIgnored private var lastSignInCheck: Date?
    /// True when the last check failed, so the next one is due after the floor, not a day.
    @ObservationIgnored private var lastSignInCheckFailed = false
    @ObservationIgnored private var signInCheckRunning = false
    /// Refreshes asked while a check runs; each continues when the check ends.
    @ObservationIgnored private var waitingForCheck: [CheckedContinuation<Void, Never>] = []
    /// Engine clicks asked while a refresh runs, one for each engine; each continues when it ends.
    @ObservationIgnored private var pendingEngines: Set<String> = []
    /// True while the running refresh reads one engine, so it is not the timer's full refresh.
    @ObservationIgnored private var engineOnlyRunning = false
    @ObservationIgnored private var waitingForRefresh: [CheckedContinuation<Void, Never>] = []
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
        // A refresh that runs, an engine click too, is not ended by a clear of an older failure.
        if failedBeforeSetup && config != nil && refreshState != .running {
            failedBeforeSetup = false
            refreshKeptFailure = false
            refreshState = .idle
            refreshFailedAt = nil
        }
        let inputs = MenuInputs(
            configExists: reader.configExists(), configAccounts: config?.accounts.count,
            cliFound: tool.found != nil, cliTried: runner.triedPaths, status: reader.load(),
            now: clock(),
            backgroundMinutes: StatusReader.backgroundMinutes(config), cliRefusal: tool.refusal,
            olderTool: runner.olderTool(at: tool.found), refreshFailedAt: refreshFailedAt,
            configError: config == nil ? pollError : nil)
        let next = MenuBuilder.screen(inputs)
        if next != screen { screen = next }
        if case .loaded(let snapshot) = inputs.status, let center = signInNotices {
            let now = clock()
            // The task waits for macOS's answer, so a refresh never does.
            Task { [weak self] in
                let given = await center.process(snapshot, now: now)
                if !given.isEmpty { await self?.recordNotices(given) }
            }
        }
    }

    public func start() {
        guard tasks.isEmpty else { return }
        // Main-actor tasks start in the order they are made, which a test of the loops relies on.
        tasks = [
            Task { @MainActor [weak self] in await self?.checkTool() },
            Task { @MainActor [weak self] in await self?.refreshLoop() },
            Task { @MainActor [weak self] in await self?.statusLoop() },
            Task { @MainActor [weak self] in await self?.fileLoop() },
            Task { @MainActor [weak self] in await self?.signInLoop() },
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

    /// True at launch when `status.json` is missing, cannot be read, or is older than the
    /// interval, or when a reading of an account that has not ended is.
    private func needsLaunchRefresh() -> Bool {
        switch reader.load() {
        case .loaded(let snapshot):
            guard let at = snapshot.generatedAt else { return true }
            let now = clock()
            let interval = refreshIntervalSeconds()
            if now.timeIntervalSince(at) > interval { return true }
            return snapshot.accounts.contains { account in
                guard account.state != "ended" else { return false }
                let age = MenuBuilder.trueAge(
                    stored: account.readingsAge, now: now, generatedAt: at)
                return age.map { Double($0) > interval } ?? false
            }
        case .newerSchema: return false
        case .missing, .unreadable: return true
        }
    }

    /// The accounts that can be read and show no weekly use yet.
    private func unreadAccounts() -> Set<String> {
        guard case .loaded(let snapshot) = reader.load() else { return [] }
        return Set(
            snapshot.accounts.filter { $0.state == "ok" && $0.weekly?.usedPercent == nil }
                .map(\.label))
    }

    /// Wakes at least once a minute and runs a refresh when one is due: at launch for a missing or
    /// old status or an old reading; when the interval that config.json holds now has passed;
    /// twice, after a failed one, once the retry wait has passed; and when an account has become
    /// readable and shows no use that the last refresh did not already leave unread.
    func refreshLoop() async {
        var lastEnd = clock()
        var failures = 0
        var unread: Set<String> = []
        var launch = true
        func delay() -> Double {
            let interval = refreshIntervalSeconds()
            return (1...2).contains(failures) ? min(interval, timing.refreshRetrySeconds) : interval
        }
        while !Task.isCancelled {
            let now = clock()
            let due =
                (launch && needsLaunchRefresh())
                || SignInSchedule.due(
                    now: now, lastRun: lastEnd, intervalSeconds: delay(), floor: 0)
                || !unreadAccounts().subtracting(unread).isEmpty
            launch = false
            let engineRuns = due && refreshState == .running && engineOnlyRunning
            if due && refreshState == .running {
                // A full refresh that runs now counts as this interval's, so none follows it. One
                // engine's click reads no other engine, so the full one still follows it.
                if !engineOnlyRunning {
                    lastEnd = now
                    unread = unreadAccounts()
                }
            } else if due {
                if failures > 2 { failures = 0 }
                await refreshNow()
                switch refreshState {
                case .failed: failures += 1
                case .idle, .rejected: failures = 0
                case .running: break
                }
                lastEnd = clock()
                unread = unreadAccounts()
            }
            let remaining = delay() - clock().timeIntervalSince(lastEnd)
            let seconds =
                engineRuns
                ? timing.refreshWakeSeconds : min(timing.refreshWakeSeconds, max(remaining, 0.05))
            if let refreshWait {
                await refreshWait(seconds)
            } else {
                try? await Task.sleep(for: .seconds(seconds))
            }
        }
    }

    private func statusLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(timing.statusPollSeconds))
            if Task.isCancelled { return }
            let runner = self.runner
            let timeout = timing.statusTimeoutSeconds
            let result = await Self.runOffMain {
                try runner.run(["status", "--cached"], timeout: timeout)
            }
            if case .success(let output) = result, !output.timedOut, output.status != 0 {
                pollError = Display.firstLine(output.stderr)
            } else {
                pollError = nil
            }
            reload()
        }
    }

    private func fileLoop() async {
        while !Task.isCancelled {
            if let fileWait {
                await fileWait(timing.fileReadSeconds)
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
    /// --engine <engine>`, for an engine the table reads only on a click. Nothing else runs it. A
    /// click during a refresh waits for it, and clicks on one engine that pile up make one run.
    public func refreshEngine(_ engine: String) async {
        guard MenuBuilder.refreshesOnClick(engine) else { return }
        if refreshState == .running {
            guard pendingEngines.insert(engine).inserted else { return }
            while refreshState == .running {
                await withCheckedContinuation { waitingForRefresh.append($0) }
            }
            pendingEngines.remove(engine)
        }
        await refresh(engineOnly: true) { runner, timeout in
            try runner.run(["refresh", "--engine", engine], timeout: timeout)
        }
    }

    /// `engineOnly` marks a call that reads one engine: its success never clears the failure of
    /// the last full refresh, since the other engines were not read.
    private func refresh(
        engineOnly: Bool = false,
        _ call: @escaping @Sendable (CLIRunner, TimeInterval) throws -> RunOutput
    ) async {
        if refreshState == .running { return }
        let before = refreshState
        let setupFailed = failedBeforeSetup
        // Running from the ask on, so the arrow turns, a second click starts nothing and the
        // clear of a setup failure cannot end this refresh while it waits for the check.
        refreshState = .running
        refreshKeptFailure = false
        engineOnlyRunning = engineOnly
        if !engineOnly { failedBeforeSetup = false }
        defer {
            engineOnlyRunning = false
            let waiting = waitingForRefresh
            waitingForRefresh = []
            for next in waiting { next.resume() }
        }
        if signInCheckRunning {
            await withCheckedContinuation { waitingForCheck.append($0) }
        }
        let beforeSetup = !reader.configExists()
        if !engineOnly { refreshFailedAt = nil }
        let runner = self.runner
        let timeout = timing.refreshTimeoutSeconds
        let result = await Self.runOffMain { try call(runner, timeout) }
        var kept = false
        // An engine click that ends in its own failure replaces the setup failure, so the next
        // read must not clear it.
        switch result {
        case .failure(let error as ToolRejection):
            failedBeforeSetup = false
            refreshState = .rejected(error)
        case .failure(let error):
            failedBeforeSetup = false
            refreshState = .failed(Display.firstLine(error.localizedDescription))
        case .success(let output):
            if output.timedOut {
                failedBeforeSetup = false
                refreshState = .failed("Refresh timed out.")
            } else if output.status != 0 {
                let shown = Self.failedLine(output)
                refreshState = .failed(
                    shown.isEmpty ? "Refresh failed (exit \(output.status))." : shown)
                // The shown line decides, so a clear never hides another error's text.
                failedBeforeSetup = beforeSetup && shown.contains(Messages.notSetUp)
            } else if engineOnly, !(setupFailed && !failedBeforeSetup), Self.isFailure(before),
                failureFromFull
            {
                refreshKeptFailure = true
                refreshState = before
                kept = true
            } else {
                refreshState = .idle
            }
        }
        if !kept {
            failureFromFull = !engineOnly && Self.isFailure(refreshState)
            switch refreshState {
            case .failed, .rejected: refreshFailedAt = clock()
            case .idle, .running: refreshFailedAt = nil
            }
        }
        reload()
    }

    private static func isFailure(_ state: RefreshState) -> Bool {
        switch state {
        case .failed, .rejected: true
        case .idle, .running: false
        }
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
