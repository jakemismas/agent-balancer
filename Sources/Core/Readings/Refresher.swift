import Foundation

/// When a refresh runs the Fable probe (docs/ARCHITECTURE.md section 4A.6).
public enum FableMode: Equatable, Sendable {
    /// Once a day per account, counting only a probe whose result was taken, and again after an
    /// early reset of the week. What `refresh` does.
    case daily
    /// Never. A pick that is not for Fable.
    case none
    /// A pick for Fable: as `daily`, and also when all-models use has risen by
    /// `fable.recheckAfterWeeklyRisePercent` since the Fable reading, or the Fable window has reset.
    /// Never for an account that may take no Fable launch.
    case forPick
}

public enum RefreshStatus: Equatable, Sendable {
    /// A new reading was stored.
    case probed(Reading)
    /// The stored reading is younger than `picker.maxReadingAgeMinutes`, and neither its
    /// five-hour nor its weekly reset time has passed.
    case fresh(Reading)
    /// The account's lock stayed held until the deadline; the stored reading stands.
    case usedStored(Reading)
    case failed(Issue)
    /// A folder account whose settings are not shared: no check started, because Claude Code
    /// would run there with its own defaults. It is no failure, and the stored reading stands.
    case notShared(FolderVerdict)
    /// A pick's deadline passed before this account's probe began, so nothing was read and
    /// nothing is observed; the stored reading, if any, stands.
    case notStarted
}

public enum FableRefreshStatus: Equatable, Sendable {
    case notRun
    case probed
    case failed(Issue)
}

/// What the duplicate check of docs/ARCHITECTURE.md section 4A.4 found after the probes of one
/// refresh. It runs in the reading cache's `afterProbe` hook, so only a token account probe that
/// gave a reading runs it.
public enum DuplicateCheck: Equatable, Sendable {
    case notRun
    case clear
    /// Both reset times equal those of the account with this label.
    case sameAs(String)

    /// The `possible_duplicate` warning, or nil.
    public var issue: Issue? {
        guard case .sameAs(let other) = self else { return nil }
        return Issue(.possibleDuplicate, .warning, TokenKind.duplicateText(other))
    }
}

public struct AccountRefresh: Equatable, Sendable {
    public var label: String
    public var status: RefreshStatus
    public var fable: FableRefreshStatus
    public var duplicate: DuplicateCheck = .notRun
    /// `Account.accountKey` of the account refreshed, so the status binds the result to it.
    public var accountKey: String? = nil
    /// For a token account, the stamp of the token file its probes ran with
    /// (`TokenPaths.Facts.stamp`), taken under the probe lock; nil when not known.
    public var tokenStamp: String? = nil
    /// When a plain probe that ran and failed began, so the status can tell it from a reading
    /// stored after.
    public var failedAt: Date? = nil
    /// When a Fable probe that failed began, dated as `failedAt` is.
    public var fableFailedAt: Date? = nil

    public var failed: Bool {
        if case .failed = status { return true }
        if case .failed = fable { return true }
        return false
    }
}

/// Each account's result as its refresh ends, and the plain step before its Fable probe, for a
/// caller that goes on while probes still run: a pick that waits for its lock after its deadline,
/// or a `refresh` that records each result as it comes. Once closed it takes none, and a Fable
/// probe that ends after that is not counted as tried, so the next Fable pick or refresh runs it.
public final class RefreshWatch: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: [String: AccountRefresh] = [:]
    private var order: [String] = []
    private var closed = false
    private let onResult: (@Sendable (AccountRefresh) -> Bool)?

    /// `onResult` hears each result it takes, on the thread of that account's probe.
    public init(onResult: (@Sendable (AccountRefresh) -> Void)? = nil) {
        guard let onResult else {
            self.onResult = nil
            return
        }
        self.onResult = { result in
            onResult(result)
            return true
        }
    }

    /// `record` hears each result it takes, on the thread of that account's probe, and says
    /// whether it recorded it.
    public init(record: @escaping @Sendable (AccountRefresh) -> Bool) {
        self.onResult = record
    }

    /// Takes `result` unless closed, and says whether it did and its `record` recorded it.
    func take(_ result: AccountRefresh) -> Bool {
        lock.lock()
        guard !closed else {
            lock.unlock()
            return false
        }
        if latest[result.label] == nil { order.append(result.label) }
        latest[result.label] = result
        lock.unlock()
        return onResult?(result) ?? true
    }

    /// The latest result of each account taken so far.
    public func results() -> [AccountRefresh] {
        lock.lock()
        defer { lock.unlock() }
        return order.compactMap { latest[$0] }
    }

    /// The latest result of each account taken so far. It takes none after this.
    public func close() -> [AccountRefresh] {
        lock.lock()
        defer { lock.unlock() }
        closed = true
        return order.compactMap { latest[$0] }
    }
}

/// Runs the probes of `refresh`: one account lock per account, a fresh probe folder per probe,
/// readings only from the probe.
public struct Refresher: Sendable {
    public let context: ToolContext
    public let config: Config
    public var store: ReadingStore
    /// Seconds to wait for another probe of the same account. Defaults to the probe timeout plus
    /// a margin, the longest a held lock should last.
    public var lockWaitSeconds: TimeInterval
    /// The time source. Tests replace it.
    public var clock: @Sendable () -> Date = { Date() }
    /// Seconds the Mac has been awake. Unlike the clock it stands still in sleep. Tests replace it.
    public var awakeTime: @Sendable () -> TimeInterval = {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }
    /// The newest time the tool recorded before this refresher's probes began
    /// (`Upkeep.newestRecorded`), which the probe folder cleanup judges ages by.
    public var recorded: Date?
    /// When true, a token account's probe rejection is written to the durable record as the
    /// probe ends (`StatusBuilder.keepRejection`), before any status rebuild records it.
    public var keepsRejections = false
    private let runner: ClaudeRunner
    private let provider: ClaudeProvider
    private let writer: NoFollowWriter
    /// Whether setup had run when this reader was made. Once an uninstall took it, no check starts
    /// and none saves what it found.
    private let wasSetUp: Bool

    static let fableInterval: TimeInterval = 86_400

    /// The seconds a caller waits for an account's lock between two looks at its stored reading.
    static let lockWaitSlice: TimeInterval = 1

    /// The most probes one refresh runs at once (docs/ARCHITECTURE.md section 6.4). Each probe is
    /// a `claude` process, so a long account list must not start them all together.
    public static let maxProbesAtOnce = 8

    /// The index a refresh starts at. A new one each time, so with more slow accounts than probe
    /// threads the same accounts are not always the ones left waiting. Tests replace it.
    var firstAccount: @Sendable (_ count: Int) -> Int = { Int.random(in: 0..<$0) }

    public init(context: ToolContext, config: Config, store: ReadingStore? = nil) {
        self.context = context
        self.config = config
        self.store = store ?? ReadingStore(context: context)
        let seam = ProviderSeam.make(context: context, config: config)
        self.runner = seam.runner
        self.provider = seam.provider
        self.writer = NoFollowWriter(root: context.dataRoot)
        self.wasSetUp = ConfigStore(context: context).isSetUp
        self.lockWaitSeconds = Double(config.probe.timeoutSeconds) + 5
        self.recorded = Upkeep.newestRecorded(
            context: context, labels: config.accounts.map(\.label))
    }

    /// Refreshes the given accounts at the same time, at most `maxProbesAtOnce` of them at once;
    /// the rest wait for a free thread, in list order from `firstAccount`. Two probes of one
    /// account wait for each other. With a `deadline` (seconds) it returns when that has passed,
    /// and no probe, plain or Fable, begins after it: an account whose plain probe is running is
    /// reported `check_failed`; one whose probe has not begun, still waiting for a thread or for
    /// its lock, is `notStarted`; one whose Fable probe is running is reported by its plain step,
    /// a fresh reading or a finished plain probe. A running probe is left to end on its own, and
    /// `watch` takes its result when it ends. A young reading whose five-hour or weekly reset time
    /// has passed is probed again too. `reprobe` names labels where a probe's rejection of the
    /// sign-in stands, each with the time the status counts as the latest stored reading it saw
    /// (`StatusBuilder.probeRejection`): such an account is probed even when its reading is
    /// fresh, but not once a newer one is stored, which only a probe that worked can do.
    public func refresh(
        accounts: [Account], force: Bool, fable: FableMode = .daily,
        deadline: TimeInterval? = nil, reprobe: [String: Date] = [:], watch: RefreshWatch? = nil
    ) -> [AccountRefresh] {
        let results = Results()
        let begun = Begun()
        let queue = AccountQueue(
            count: accounts.count, first: accounts.isEmpty ? 0 : firstAccount(accounts.count))
        let done = DispatchGroup()
        // Threads of their own: concurrentPerform may run blocking probes one at a time.
        for _ in 0..<min(Self.maxProbesAtOnce, accounts.count) {
            done.enter()
            Thread {
                while let index = queue.next() {
                    let account = accounts[index]
                    results.set(
                        index,
                        refresh(
                            account: account, force: force,
                            fable: fable, rejectedAt: reprobe[account.label],
                            begin: { begun.begin(index) },
                            report: {
                                results.set(index, $0)
                                _ = watch?.take($0)
                            }, finish: { watch?.take($0) ?? true }))
                }
                done.leave()
            }.start()
        }
        if let deadline {
            if done.wait(timeout: .now() + max(0, deadline)) == .timedOut {
                queue.close()
                begun.close()
            }
        } else {
            done.wait()
        }
        let missed = Issue(.checkFailed, .error, "Check failed: the refresh missed the deadline.")
        return results.slots(count: accounts.count).enumerated().map { index, value in
            if let value { return value }
            // Only a probe that ran says anything about the account.
            return AccountRefresh(
                label: accounts[index].label,
                status: begun.contains(index) ? .failed(missed) : .notStarted, fable: .notRun,
                accountKey: accounts[index].accountKey)
        }
    }

    /// The reading cache with its `afterProbe` hook set to the duplicate check, which writes what
    /// it found into `box`. A hook the caller set still runs first.
    private func storeWithDuplicateCheck(into box: DuplicateBox) -> ReadingStore {
        var store = self.store
        let caller = store.afterProbe
        let base = self.store
        let accounts = config.accounts
        let clock = self.clock
        store.afterProbe = { label, reading in
            caller(label, reading)
            var readings = [label: reading]
            for other in accounts where other.label != label {
                if let stored = try? base.load(label: other.label) {
                    readings[other.label] = stored
                }
            }
            let other = TokenKind.possibleDuplicate(
                of: label, accounts: accounts, readings: readings, now: clock())
            box.value = other.map(DuplicateCheck.sameAs) ?? .clear
        }
        return store
    }

    /// `finish` hears the result as the account's refresh ends, before the account's lock is let go
    /// when a probe ran.
    public func refresh(
        account: Account, force: Bool, fable mode: FableMode = .daily,
        finish: (AccountRefresh) -> Void = { _ in }
    ) -> AccountRefresh {
        refresh(
            account: account, force: force, fable: mode, rejectedAt: nil, begin: { true },
            report: { _ in },
            finish: {
                finish($0)
                return true
            })
    }

    /// `finish` hears the account's result once, as it ends, and says whether a caller took it;
    /// only a Fable probe whose result was taken counts as tried.
    private func refresh(
        account: Account, force: Bool, fable mode: FableMode, rejectedAt: Date?,
        begin: () -> Bool, report: (AccountRefresh) -> Void,
        finish: (AccountRefresh) -> Bool
    ) -> AccountRefresh {
        func bound(_ result: AccountRefresh) -> AccountRefresh {
            var result = result
            result.accountKey = account.accountKey
            return result
        }
        var finished = false
        let result = bound(
            steps(
                account: account, force: force, fable: mode, rejectedAt: rejectedAt, begin: begin,
                report: { report(bound($0)) }
            ) {
                finished = true
                return finish(bound($0))
            })
        if !finished { _ = finish(result) }
        return result
    }

    /// `begin` runs just before each probe, plain or Fable; when it returns false that probe does
    /// not run. `report` hears the plain result before a Fable probe begins, and `finish` the
    /// result once the probes have ended, while the account's lock is still held. `rejectedAt` is
    /// the account's `reprobe` time, if any.
    private func steps(
        account: Account, force: Bool, fable mode: FableMode, rejectedAt: Date?,
        begin: () -> Bool, report: (AccountRefresh) -> Void,
        finish: (AccountRefresh) -> Bool
    ) -> AccountRefresh {
        NoFollowWriter.run(context.dataRoot, checkPlan(account: account)) {
            checkSteps(
                account: account, force: force, fable: mode, rejectedAt: rejectedAt, begin: begin,
                report: report, finish: finish)
        }
    }

    private func checkSteps(
        account: Account, force: Bool, fable mode: FableMode, rejectedAt: Date?,
        begin: () -> Bool, report: (AccountRefresh) -> Void,
        finish: (AccountRefresh) -> Bool
    ) -> AccountRefresh {
        // A Fable pick skips an account that may take no Fable launch, so its probe buys nothing.
        let mode = mode == .forPick && !account.fableLaunchesAllowed ? FableMode.none : mode
        // A stored reading newer than the time the status counts as the latest one it saw came
        // from a probe that worked since, so the freshness rule holds again.
        func probeAgain(_ stored: Reading) -> Bool {
            rejectedAt.map { stored.readAt <= $0 } ?? false
        }
        let maxAge = config.picker.maxReadingAgeMinutes
        // Asked again once the lock is held, so callers that waited share the first one's probe.
        func current(_ stored: Reading, at now: Date) -> Bool {
            !force && stored.isFresh(now: now, maxAgeMinutes: maxAge)
                && !PickService.windowReset(stored, now: now) && !probeAgain(stored)
        }
        let duplicate = DuplicateBox()
        let store = storeWithDuplicateCheck(into: duplicate)
        func failed(_ issue: Issue) -> AccountRefresh {
            AccountRefresh(
                label: account.label, status: .failed(issue), fable: .notRun,
                duplicate: duplicate.value)
        }
        let probe: ProbeContext
        do {
            probe = try provider.probeContext(for: account)
        } catch let error as ToolError {
            return failed(Issue(error.code ?? .checkFailed, .error, error.message))
        } catch {
            return failed(Issue(.checkFailed, .error, "Check failed: the account is not ready."))
        }
        // Claude Code in a folder without the shared settings runs with its own defaults, which
        // may delete old chats, so no check starts there.
        if account.kind == Kind.folder {
            let verdict = Verifier.linkFacts(context: context, label: account.label).verdict
            if verdict != .ok {
                return AccountRefresh(
                    label: account.label, status: .notShared(verdict), fable: .notRun)
            }
        }

        do {
            var now = clock()
            let early = try store.load(label: account.label)
            if let early, current(early, at: now), !fableDue(early, now: now, mode: mode) {
                return AccountRefresh(label: account.label, status: .fresh(early), fable: .notRun)
            }
            // The holder may save a reading while it goes on to a Fable probe, so the wait looks
            // at the stored one between slices.
            // Awake time, so a clock that is set or a sleep of the Mac never stretches or cuts it.
            let waitEnds = awakeTime() + max(0, lockWaitSeconds)
            var held: FileLock?
            while held == nil {
                // The lock makes its folder when it is missing, so an uninstall that removed the
                // setup meanwhile must stop the check first.
                guard Self.setupHolds(wasSetUp: wasSetUp, context: context) else {
                    return AccountRefresh(label: account.label, status: .notStarted, fable: .notRun)
                }
                let slice = min(Self.lockWaitSlice, max(0, waitEnds - awakeTime()))
                held = try writer.acquireLock(
                    folders: Layout.locksFolders, name: Layout.lockName(account.label),
                    wait: slice)
                if held != nil || awakeTime() >= waitEnds { break }
                let at = clock()
                if let newer = try store.load(label: account.label), current(newer, at: at),
                    !fableDue(newer, now: at, mode: mode),
                    Self.registryStillHolds(account, context: context)
                {
                    return AccountRefresh(
                        label: account.label, status: .fresh(newer), fable: .notRun)
                }
            }
            guard let lock = held else {
                if let early {
                    return AccountRefresh(
                        label: account.label, status: .usedStored(early), fable: .notRun)
                }
                return failed(
                    Issue(
                        .checkFailed, .error,
                        "Check failed: another probe of this account is still running."))
            }
            defer { lock.release() }
            // A command that changes the sign-in a label stands for holds this lock while it does.
            guard Self.registryStillHolds(account, context: context) else {
                return AccountRefresh(label: account.label, status: .notStarted, fable: .notRun)
            }
            // A token save waits for this lock, so the probes below read the file so stamped.
            let stamp =
                account.kind == Kind.token
                ? (try? TokenPaths.facts(context: context, label: account.label))?.stamp : nil

            // Another caller may have finished a probe while this one waited for the lock.
            now = clock()
            var stored = try store.load(label: account.label)
            var status: RefreshStatus
            var plainFailedAt: Date?
            if let stored, current(stored, at: now) {
                status = .fresh(stored)
            } else if let stored, !force, mode != .daily,
                stored.plainFailedAt != early?.plainFailedAt,
                PickService.failedRecently(stored, now: now)
            {
                // A probe that failed while this pick waited is not repeated by every waiter, an
                // early probe asked for or not.
                return AccountRefresh(
                    label: account.label, status: .usedStored(stored), fable: .notRun,
                    duplicate: duplicate.value)
            } else {
                guard begin() else {
                    return AccountRefresh(label: account.label, status: .notStarted, fable: .notRun)
                }
                let probeBegan = clock()
                var checkedAfter: Date?
                let outcome = runProbe(
                    account: account, probe: probe, fable: false,
                    identityFailedAt: { checkedAfter = $0 })
                // An uninstall or a remove that ran during the probe took the setup or the account;
                // a save would bring it back.
                guard Self.maySave(account, wasSetUp: wasSetUp, context: context) else {
                    return AccountRefresh(label: account.label, status: .notStarted, fable: .notRun)
                }
                switch outcome {
                case .failed(let issue):
                    status = .failed(issue)
                    // Dated when the probe began, as a check is, so the two order the same way,
                    // unless the check after the probe found it, which saw the account then.
                    plainFailedAt = checkedAfter ?? probeBegan
                    try? store.noteFailedCheck(label: account.label, at: clock())
                    keepRejection(issue, of: account, tokenStamp: stamp)
                case .reading(var reading):
                    reading.tokenStamp = stamp
                    // The clock read that dated the reading decides its merge: a later read, set
                    // back, would keep a passed reset time under a reading dated after it.
                    do {
                        let merged = try store.record(
                            reading, label: account.label, callsHook: probe.callsAfterProbeHook,
                            fable: config.fable, noLimit: account.noLimit,
                            auto: NoLimitDetection.auto(
                                for: account, config: config, store: store, context: context),
                            now: reading.readAt)
                        stored = merged
                        status = .probed(merged)
                    } catch let error as ToolError where error.code == .checkFailed {
                        // A reply the store refuses is a failed check like any other, so the
                        // next pick does not probe this account again at once.
                        status = .failed(Issue(.checkFailed, .error, error.message))
                        let failedAt = clock()
                        plainFailedAt = failedAt
                        try? store.noteFailedCheck(label: account.label, at: failedAt)
                    }
                }
            }

            var fableStatus = FableRefreshStatus.notRun
            var fableFailedAt: Date?
            var plainFailed = false
            if case .failed = status { plainFailed = true }
            now = clock()
            if !plainFailed, let stored, fableDue(stored, now: now, mode: mode) {
                let plain = AccountRefresh(
                    label: account.label, status: status, fable: .notRun,
                    duplicate: duplicate.value, tokenStamp: stamp)
                // A Fable probe still running at a deadline leaves the plain result to stand.
                report(plain)
                guard begin() else { return plain }
                let tried = now
                var fableCheckedAfter: Date?
                let outcome = runProbe(
                    account: account, probe: probe, fable: true,
                    identityFailedAt: { fableCheckedAfter = $0 })
                guard Self.maySave(account, wasSetUp: wasSetUp, context: context) else {
                    return plain
                }
                switch outcome {
                case .failed(let issue):
                    fableStatus = .failed(issue)
                    // Dated as a plain probe is, so a sign-in check orders against it by its start.
                    fableFailedAt = fableCheckedAfter ?? tried
                    keepRejection(issue, of: account, tokenStamp: stamp)
                case .reading(var reading):
                    reading.tokenStamp = stamp
                    // A Fable reply the store refuses fails only the Fable probe; the plain
                    // reading saved above stands. As for the plain one, the reply's own time
                    // decides the merge, so a reset time that passed during the probe is not held.
                    do {
                        try store.record(
                            reading, label: account.label, callsHook: probe.callsAfterProbeHook,
                            fable: config.fable, noLimit: account.noLimit,
                            auto: NoLimitDetection.auto(
                                for: account, config: config, store: store, context: context),
                            now: reading.readAt)
                        fableStatus = .probed
                    } catch let error as ToolError where error.code == .checkFailed {
                        fableStatus = .failed(Issue(.checkFailed, .error, error.message))
                    }
                }
                var result = AccountRefresh(
                    label: account.label, status: status, fable: fableStatus,
                    duplicate: duplicate.value, tokenStamp: stamp)
                result.fableFailedAt = fableFailedAt
                // Counted once its result is taken, so one cut off unheard is not put off a day.
                if finish(result) {
                    try? store.noteFableAttempt(
                        label: account.label, at: tried, check: Self.fableCheck(of: fableStatus))
                }
                return result
            }
            var result = AccountRefresh(
                label: account.label, status: status, fable: fableStatus,
                duplicate: duplicate.value, tokenStamp: stamp)
            result.failedAt = plainFailedAt
            // Heard before the lock is let go, so no later probe of the account comes first.
            _ = finish(result)
            return result
        } catch let error as ToolError {
            return failed(Issue(error.code ?? .checkFailed, .error, error.message))
        } catch {
            return failed(Issue(.checkFailed, .error, "Check failed: a file could not be used."))
        }
    }

    /// How a Fable probe ended, as `Reading.fableCheck` keeps it. A reply counts as the answer of
    /// the day even when it named no Fable window, and only a failure that names usage credits or
    /// the plan keeps the account out of Fable launches.
    static func fableCheck(of status: FableRefreshStatus) -> String {
        switch status {
        case .probed: return FableCheck.worked
        case .failed(let issue):
            let refused = [ProbeReader.usageCredits, ProbeReader.planRefused]
            return refused.contains { issue.text.hasPrefix($0) }
                ? FableCheck.refused : FableCheck.failed
        case .notRun: return FableCheck.failed
        }
    }

    /// A token account's rejection is written to the record that keeps the token out before any
    /// status rebuild, so a command ended while that rebuild waits still keeps it.
    private func keepRejection(_ issue: Issue, of account: Account, tokenStamp: String?) {
        guard keepsRejections, issue.code == .loginRejected, account.kind == Kind.token else {
            return
        }
        _ = StatusBuilder.keepRejection(context: context, account: account, tokenStamp: tokenStamp)
    }

    /// What a check of `account` does under the data folder (`steps`): it reads the config and
    /// the stored reading, opens the account's probe lock, makes its probe folder in `probe/` and
    /// removes it, as each probe does with its own, and writes the reading over the stored one,
    /// adding a line to the log when what it replaces was not a reading (`saveFromReader`);
    /// it also opens the token folder for a token account, or the account's folders for a folder
    /// account. The token file it reads is the one the token save makes in that folder, a new
    /// file the save's own plan proves the reader can open there. When it keeps rejections
    /// (`keepsRejections`), for a token account it also takes the token records' lock, reads
    /// `current.json`, and writes the token rejections (`StatusBuilder.keepRejection`).
    func checkPlan(account: Account) -> NoFollowWriter.Plan {
        var targets: [NoFollowWriter.Target] = [
            .file([], ConfigStore.fileName, [.read]),
            .file(Layout.locksFolders, Layout.lockName(account.label), [.lock]),
            .scratch(Layout.probeFolders, prefix: Layout.probeFolderPrefix, staleAfter: staleAfter),
            .file(Layout.readingsFolders, Layout.readingName(account.label), [.read, .replace]),
            .file(Layout.logsFolders, Layout.logName, [.append]),
        ]
        // A reply without the window an account had is noted in its history.
        if account.role == Role.pool, account.toolDecidesNoLimit {
            targets += [
                .file(Layout.locksFolders, StatusBuilder.lockName, [.lock]),
                .folder(ReadingHistory.folders, [.create]),
                .file(
                    ReadingHistory.folders, ReadingHistory.fileName(account.label),
                    [.read, .replace, .append], readLimit: ReadingHistory.readLimit),
                .file(Layout.stateFolders, StatusBuilder.currentName, [.read]),
            ]
        }
        if account.kind == Kind.token {
            targets.append(TokenPaths.openTarget)
            targets += StatusBuilder.tokenRecordTargets
        } else if account.kind == Kind.folder {
            targets.append(.folder(FolderPaths.folders(label: account.label), [.open]))
        }
        var plan = NoFollowWriter.Plan(step: "check", targets: targets)
        plan.judgedAt = Upkeep.judgedAt(now: Date(), recorded: recorded)
        return plan
    }

    /// Seconds after which a probe folder left behind is another probe's no longer.
    private var staleAfter: TimeInterval {
        Double(max(config.probe.timeoutSeconds, config.fable.probeTimeoutSeconds))
    }

    /// A Fable probe runs when `fable.probe` is on, a reading is stored and the last Fable probe
    /// was more than a day ago, or its time went with an early reset of the week, or a held low
    /// Fable reply is 5 minutes old. A pick also asks again 10 minutes after a try when the Fable
    /// reading is a day old. `--force` does not lift this limit, because a Fable probe costs cents
    /// rather than fractions of one.
    func fableDue(_ stored: Reading, now: Date) -> Bool {
        fableDue(stored, now: now, mode: .daily)
    }

    /// Seconds between two Fable probes that the weekly-rise rule asks for.
    static let fableRiseCooldown: TimeInterval = 600

    func fableDue(_ stored: Reading, now: Date, mode: FableMode) -> Bool {
        guard config.fable.probe, mode != .none else { return false }
        guard let last = stored.fableProbedAt else { return true }
        // A time ahead of the clock would otherwise block the probe until that time.
        if last > now.addingTimeInterval(60) { return true }
        if now.timeIntervalSince(last) >= Self.fableInterval { return true }
        // The first low Fable reply is held, so one more probe after the gap confirms or drops it.
        if let low = stored.fable?.lowerSince, low >= last,
            now.timeIntervalSince(low) >= ReadingMerge.earlyResetGap
        {
            return true
        }
        guard mode == .forPick, now.timeIntervalSince(last) >= Self.fableRiseCooldown else {
            return false
        }
        // A pick refuses a Fable reading a day old, so a failed try of the day must not hold it.
        // A check that worked and named no Fable window is the answer of that day, and a plan that
        // refused it is asked again only the next day.
        let read = stored.fable?.readAt
        if read.map({ now.timeIntervalSince($0) >= Self.fableInterval }) ?? true {
            if stored.fable?.lowerSince != nil { return true }
            return stored.fableCheck != FableCheck.worked && stored.fableCheck != FableCheck.refused
        }
        guard let fable = stored.fable, fable.source == ReadingSource.probe else { return false }
        if let reset = fable.resetsAt, reset <= now { return true }
        if let weekly = stored.sevenDay?.usedPercent, let at = fable.weeklyUsedPercentAtRead,
            weekly - at >= Double(config.fable.recheckAfterWeeklyRisePercent)
        {
            return true
        }
        return false
    }

    /// True once the account's last day (`endsAt`) is over, by the one rule a pick uses.
    public static func hasEnded(_ account: Account, now: Date) -> Bool {
        Picker.endsAtEnd(account.endsAt).map { now >= $0 } ?? false
    }

    /// False when setup had run at the start of a check and is gone now. Every lock of a check
    /// makes its folder when it is missing, so each reader asks this before it takes one.
    public static func setupHolds(wasSetUp: Bool, context: ToolContext) -> Bool {
        !wasSetUp || ConfigStore(context: context).isSetUp
    }

    /// True when a check that began with the setup and `account` in place may save what it
    /// found: neither an uninstall nor a remove of the account came in between. A rename waits for
    /// the check, whose lock it needs, and so does a new email of a login or folder account. The
    /// email of a token account can change beside the check, which found the use of the same token.
    static func maySave(_ account: Account, wasSetUp: Bool, context: ToolContext) -> Bool {
        setupHolds(wasSetUp: wasSetUp, context: context)
            && registryStillHolds(account, context: context, sameEmail: false)
    }

    /// False when a saved registry no longer holds `account` under its label: the same account
    /// key, kind and, unless `sameEmail` is false, email, compared without letter case. With no
    /// registry saved there is nothing to compare with, and one that cannot be read counts as
    /// changed.
    static func registryStillHolds(
        _ account: Account, context: ToolContext, sameEmail: Bool = true
    ) -> Bool {
        let saved: Config?
        do {
            saved = try ConfigStore(context: context).load()
        } catch {
            return false
        }
        guard let saved else { return true }
        guard let current = saved.account(account.label) else { return false }
        return isSameAccount(current, account, sameEmail: sameEmail)
    }

    /// True when two registry entries of one label stand for the same account: the same account
    /// key, kind and, unless `sameEmail` is false, email, compared without letter case.
    static func isSameAccount(_ a: Account, _ b: Account, sameEmail: Bool = true) -> Bool {
        a.accountKey == b.accountKey && a.kind == b.kind
            && (!sameEmail || a.email?.lowercased() == b.email?.lowercased())
    }

    /// The first error that says a login or folder account is not signed in as its own account, or
    /// nil. Other kinds have no sign-in to check.
    static func identityIssue(account: Account, runner: ClaudeRunner, now: Date) -> Issue? {
        guard Kind.signInChecked.contains(account.kind),
            let handler = AccountKinds.handler(for: account.kind)
        else { return nil }
        let codes: [StateCode] = [.wrongAccount, .loginRejected, .checkFailed]
        return handler.check(account: account, runner: runner, now: now).issues.first {
            $0.severity == .error && codes.contains($0.code)
        }
    }

    /// A probe bound to the account's sign-in: it is checked just before the probe and again after
    /// it, and a reading made while the sign-in was another account's is dropped.
    private func runProbe(
        account: Account, probe: ProbeContext, fable: Bool,
        identityFailedAt: (Date) -> Void = { _ in }
    ) -> ProbeReadResult {
        if let issue = Self.identityIssue(account: account, runner: runner, now: clock()) {
            return .failed(issue)
        }
        let result = runProbeUnchecked(account: account, probe: probe, fable: fable)
        guard case .reading = result else { return result }
        let checkedAt = clock()
        if let issue = Self.identityIssue(account: account, runner: runner, now: checkedAt) {
            identityFailedAt(checkedAt)
            return .failed(issue)
        }
        return result
    }

    private func runProbeUnchecked(account: Account, probe: ProbeContext, fable: Bool)
        -> ProbeReadResult
    {
        // The probe's own folder would make the data folder's part for it again.
        guard Self.setupHolds(wasSetUp: wasSetUp, context: context) else {
            return .failed(Issue(.checkFailed, .error, Messages.refreshNotChecked))
        }
        let timeout = fable ? config.fable.probeTimeoutSeconds : config.probe.timeoutSeconds
        let folder: String
        let lock: FileLock
        do {
            // Another probe's folder is aged against the tool's own records, not the clock alone.
            (folder, lock) = try writer.makeLockedScratchFolder(
                parent: Layout.probeFolders, prefix: Layout.probeFolderPrefix,
                staleAfter: staleAfter, judgedAt: Upkeep.judgedAt(now: Date(), recorded: recorded))
        } catch let error as ToolError {
            return .failed(Issue(.checkFailed, .error, "Check failed: \(error.message)"))
        } catch {
            return .failed(Issue(.checkFailed, .error, "Check failed: no probe folder."))
        }
        defer {
            writer.removeScratchFolder(
                parent: Layout.probeFolders, name: folder, prefix: Layout.probeFolderPrefix)
            lock.release()
        }
        let cwd = context.dataRoot.appendingPathComponent("probe", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)

        let arguments = provider.probeArguments(
            fable: fable, config: config, extra: probe.extraArguments)
        let output: RunOutput
        let startedAt = clock()
        let awakeAtStart = awakeTime()
        do {
            output = try runner.run(
                arguments: arguments, configDir: probe.configDir, timeout: Double(timeout),
                passProxyEnv: config.probe.passProxyEnv, workingDirectory: cwd,
                environment: .probe)
        } catch let error as ToolError {
            return .failed(Issue(error.code ?? .checkFailed, .error, error.message))
        } catch {
            return .failed(Issue(.checkFailed, .error, "Check failed: claude could not run."))
        }
        // The uptime stops while the Mac sleeps, so a wall clock far ahead of it dates the answer
        // at the wake, hours after `claude` gave it.
        let ran = awakeTime() - awakeAtStart
        var readAt = clock()
        if readAt.timeIntervalSince(startedAt) > ran + Self.sleepSlack {
            readAt = startedAt.addingTimeInterval(max(0, ran))
        }
        let result = provider.probeResult(output, readAt: readAt)
        // A token or folder account signs in again through `login`, which the reader cannot name.
        if account.kind != Kind.login, case .failed(let issue) = result,
            issue.code == .loginRejected
        {
            return .failed(
                Issue(issue.code, issue.severity, Messages.folderLoginRejected(account.label)))
        }
        return result
    }

    /// Seconds the wall clock may run ahead of the awake time before a probe counts as slept through.
    static let sleepSlack: TimeInterval = 60
}

/// The time a command that the menu app runs may spend on its sign-in checks, shorter than the
/// app's own timeout for that command so the status rebuild at its end still runs. Each bound
/// holds for every child the checks start (`ChildDeadline`), whatever time each asks for.
public enum CommandDeadline {
    /// The app ends `refresh` at 300 seconds. 60 seconds stay for the status rebuild and the
    /// plan records after the checks: 240 + 20 + 2 + 2 + 30 = 294, and no check starts with
    /// `signInStartLeaving` seconds or less of the window left.
    public static let refreshSignInSeconds: TimeInterval = 240
    /// The app ends `signin-check` at 120 seconds. After this window a check that is still
    /// running gets `ChildProcess.signInGrace` and the kill wait to end, then the status rebuild
    /// waits up to `StatusBuilder.lockWaitSeconds` for its lock: 55 + 20 + 2 + 2 + 30 = 109.
    public static let signInCheckSeconds: TimeInterval = 55
    /// The least time a sign-in check needs to be left when it starts: it may renew the sign-in,
    /// which takes up to 30 seconds.
    public static let signInStartLeaving: TimeInterval = 30
    /// A test may shorten a bound, never lengthen it. A release build reads neither variable.
    #if DEBUG
        static let shortenName = "AGENT_BALANCER_TEST_DEADLINE_SECONDS"
        static let statusLockName = "AGENT_BALANCER_TEST_STATUS_LOCK_SECONDS"
        static let pickSpentName = "AGENT_BALANCER_TEST_PICK_SPENT_SECONDS"
    #endif

    /// Seconds a test adds to what a pick has spent, to reach the end of the 90 seconds at once.
    /// A release build adds none.
    static func pickSpentHead(_ context: ToolContext) -> TimeInterval {
        #if DEBUG
            return context.ambient[pickSpentName].flatMap(Double.init).map { max(0, $0) } ?? 0
        #else
            return 0
        #endif
    }

    /// The end of a sign-in phase of `seconds` that began at `started`.
    public static func end(
        context: ToolContext, started: Date, seconds: TimeInterval
    ) -> Date {
        #if DEBUG
            return started.addingTimeInterval(shortened(seconds, context.ambient[shortenName]))
        #else
            return started.addingTimeInterval(seconds)
        #endif
    }

    /// The last moment a check may start in a phase of `seconds` that began at `started`, so that
    /// `leaving` seconds of it are left. A test that shortens the phase shortens `leaving` by the
    /// same share.
    public static func lastStart(
        context: ToolContext, started: Date, seconds: TimeInterval, leaving: TimeInterval
    ) -> Date {
        let end = end(context: context, started: started, seconds: seconds)
        return end.addingTimeInterval(-leaving * end.timeIntervalSince(started) / seconds)
    }

    /// How long a status rebuild waits for the history lock.
    static func statusLockWait(_ context: ToolContext) -> TimeInterval {
        #if DEBUG
            return shortened(StatusBuilder.lockWaitSeconds, context.ambient[statusLockName])
        #else
            return StatusBuilder.lockWaitSeconds
        #endif
    }

    #if DEBUG
        static func shortened(_ seconds: TimeInterval, _ text: String?) -> TimeInterval {
            guard let text, let value = Double(text), value.isFinite, value > 0 else {
                return seconds
            }
            return min(seconds, value)
        }
    #endif
}
