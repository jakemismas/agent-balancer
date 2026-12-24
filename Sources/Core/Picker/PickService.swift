import Foundation
import os

public struct PickRequest: Sendable {
    public var model: String?
    public var settings: String?
    public var fullLogin: Bool
    public var caller: PickCaller
    public var exclude: [String]
    public var dryRun: Bool
    /// `--engine`: judge the accounts of this one engine. The answer is schema 2.
    public var engine: String?
    /// `--task`: judge the engines the person listed for this task, in their order. Schema 2.
    public var task: String?

    public init(
        model: String? = nil, settings: String? = nil, fullLogin: Bool = false,
        caller: PickCaller = .typed, exclude: [String] = [], dryRun: Bool = false,
        engine: String? = nil, task: String? = nil
    ) {
        self.model = model
        self.settings = settings
        self.fullLogin = fullLogin
        self.caller = caller
        self.exclude = exclude
        self.dryRun = dryRun
        self.engine = engine
        self.task = task
    }
}

/// Collects the warnings of one pick from any thread.
public final class PickWarnings: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    public init() {}

    public func add(_ text: String) {
        lock.lock()
        lines.append(text)
        lock.unlock()
    }

    public var items: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }
}

/// `pick`: refreshes stale readings, then under the pick lock decides, writes the launch file and
/// the lease, and logs one line (docs/ARCHITECTURE.md sections 4A and 7.2). A thrown `ToolError`
/// is exit 1, and no lease or `picks.log` line was written for it; a launch file written for it
/// is deleted again, or its text names that file.
public struct PickService: Sendable {
    public let context: ToolContext
    public var clock: @Sendable () -> Date = { Date() }
    /// Seconds to wait for the pick lock.
    public var lockWaitSeconds: TimeInterval = 30
    /// How long a pick waits for the status lock at its end.
    static let statusLockWaitSeconds: TimeInterval = 5
    /// The seconds a caller is told to wait for a pick. The checks and probes before the lock, the
    /// wait for the lock, the checks under it and the wait for the status lock together stay in it.
    static let callerWaitSeconds: TimeInterval = 90

    /// The most the status rebuild at the end of a pick waits for its lock after `spent` seconds:
    /// the short wait, or the whole wait of a pick that found a sign-in rejected, cut to what is
    /// left of `callerWaitSeconds`. The sign-in checks are never cut for it.
    static func statusLockWait(spent: TimeInterval, foundRejectedSignIn: Bool) -> TimeInterval {
        let wanted = foundRejectedSignIn ? StatusBuilder.lockWaitSeconds : statusLockWaitSeconds
        return min(wanted, max(0, callerWaitSeconds - spent))
    }
    /// The most seconds the sign-in check of one account may take in a pick, and all of them
    /// together under the pick lock, well inside the time another pick waits for that lock.
    var signInCheckSeconds: TimeInterval = 10
    /// The most seconds a pick waits for probes that only read a young reading again.
    var earlyProbeSeconds: TimeInterval = 10
    /// Receives the warning lines of a pick, which the pick finds after its answer is made. The
    /// caller adds them to the answer (`PickResult.warnings`).
    public var warn: @Sendable (String) -> Void = { _ in }
    /// The engines a pick may use. The tool uses the table's; a test gives it a test-only engine.
    public var registry: EngineRegistry = .standard
    /// Where tests look for `codex` so none outside their temporary home is reached. The tool
    /// leaves it nil and uses the engine table's fixed folders.
    var codexCandidates: [URL]?
    /// The same for `agy`, which a pick only looks up and never starts.
    var agyCandidates: [URL]?

    public init(context: ToolContext) {
        self.context = context
    }

    public func pick(_ request: PickRequest) throws -> PickResult {
        // While Antigravity is off, nothing of it is judged or named.
        let saved = try ConfigStore(context: context).loadRequired()
        let fullConfig = saved.active
        let scope = try engineScope(request, config: fullConfig)
        // The Claude flow below sees the accounts of `claude` only.
        let config = fullConfig.claudeOnly
        if let name = request.model, !PickModel.isValidName(name) {
            throw ToolError("--model is not a valid model name.")
        }
        for label in request.exclude where !ConfigValidator.isValidLabel(label) {
            throw ToolError("--exclude needs a valid account label.")
        }
        // A typo would otherwise exclude nothing, and the pick would name the account left in.
        for label in request.exclude where saved.account(label) == nil {
            throw ToolError(Messages.noAccountLabelled(label))
        }
        let caller = try CallerSettings.validate(request.settings, launch: config.launch)
        if let scope, !scope.order.contains(Engine.claude) {
            return try pickOtherEngines(request, scope: scope, caller: caller)
        }
        let model = PickModel.parse(request.model)
        let started = DispatchTime.now()
        let inherited = AmbientState(context.ambient)
        // Only a typed line is prefix-less for a login or token account, so only it needs proof
        // that the caller's own folder is the default one.
        let prefixlessReason =
            request.caller == .typed ? SessionFolder.prefixlessReason(context: context) : nil
        let ambientKey = inherited.key
        // A refusal that stops every Claude pick. A task that lists another engine leaves Claude
        // out and judges that engine; a Claude-only scope exits 1 as before.
        let seam = ProviderSeam.make(context: context, config: config)
        let runner = seam.runner
        do {
            // No measurement says a background worker ignores a hooks-off or stored-login name.
            if request.caller == .typed {
                try Self.checkHooksOff(inherited)
                try Self.checkStoredLogin(inherited)
            }
            // A refused binary stops every pick, a dry run too, before its sign-in checks.
            try runner.checkFound()
        } catch let refusal as ToolError {
            guard let scope, scope.order.contains(where: { $0 != Engine.claude }) else {
                throw refusal
            }
            return try pickOtherEngines(
                request, scope: scope, caller: caller, claudeRefusal: refusal.message)
        }

        // Settings of the default folder: hook record, and key names (never values).
        let state = settingsState()
        let settingsIssue = state.issue
        let carriesKey = state.carriesKey
        let settingsKind = state.kind
        var observations = StatusObservations()
        observations.settings = SettingsObservation(
            issue: settingsKind, carriesKey: carriesKey, hooksOff: state.hooksOff)

        // Skips settled before any probe.
        var skips: [String: String] = [:]
        let starts = OSAllocatedUnfairLock(initialState: [String: Date]())
        let checks = signInChecks(config.accounts) { account in
            var seen = StatusObservations()
            let began = starts.withLock { held in
                if let at = held[account.label] { return at }
                let at = clock()
                held[account.label] = at
                return at
            }
            let skip = preSkip(
                account, config: config, request: request, prefixlessReason: prefixlessReason,
                settingsIssue: settingsIssue, began: began, carriesKey: carriesKey, runner: runner,
                observations: &seen)
            return (reason: skip?.reason, auth: seen.auth[account.label])
        }
        for (account, check) in zip(config.accounts, checks) {
            skips[account.label] = check.reason
            observations.auth[account.label] = check.auth
        }

        // Refresh every account still in the running, at the same time, under one deadline.
        let store = ReadingStore(context: context)
        let live = config.accounts.filter { skips[$0.label] == nil }
        // Leases count only when the pick will spread over more than one account.
        let judgedLabels =
            (config.claudeOnly.accounts
            + config.active.accounts.filter {
                $0.resolvedEngine != Engine.claude
                    && scope?.order.contains($0.resolvedEngine) == true
            }).map(\.label)
        let leasesCount = !Self.leavesOneAccount(request, of: judgedLabels)
        // Read once, without the pick lock, for the pass-over and the early probes alike; the
        // leases are read again under it, before they decide.
        let leaseReader = LeaseStore(context: context)
        let openNow =
            (try? leaseReader.current(now: clock(), leaseMinutes: config.picker.leaseMinutes)) ?? []
        let endedCounting =
            leasesCount ? leaseReader.counted([]) { try? store.load(label: $0) } : []
        let openCounts = LeaseStore.counts(leasesCount ? openNow + endedCounting : [])
        // An account whose check failed a moment ago waits while another one has a fresh reading
        // that can still take the launch, open picks counted.
        let passedOver = failedLately(
            live, store: store, config: config, model: model, openLeases: openCounts)
        let checked = live.filter { !passedOver.contains($0.label) }
        // Running time, which stands still while the Mac sleeps.
        let elapsed =
            Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1e9
        var remaining = max(1, Double(config.picker.deadlineSeconds) - elapsed)
        // A pick that probes only to read a young reading again waits for no more than that is
        // worth: its caller gives up after 30 seconds, and the stored reading still serves.
        if model != .fable,
            !checked.contains(where: { needsProbe($0, store: store, config: config) })
        {
            remaining = min(remaining, earlyProbeSeconds)
        }
        var refresher = Refresher(context: context, config: config, store: store)
        refresher.clock = clock
        let watch = RefreshWatch()
        let results = refresher.refresh(
            accounts: checked, force: false,
            fable: model == .fable ? .forPick : .none, deadline: remaining,
            reprobe: dueEarly(
                checked, store: store, within: remaining + lockWaitSeconds, picker: config.picker,
                ended: endedCounting),
            watch: watch)
        observations.add(results)
        func skipRejected(_ results: [AccountRefresh]) {
            for result in results {
                if case .failed(let issue) = result.status {
                    switch issue.code {
                    case .loginRejected: skips[result.label] = "login rejected"
                    case .tokenMissing: skips[result.label] = noTokenReason(result.label)
                    default: break
                    }
                }
                if case .failed(let issue) = result.fable, issue.code == .loginRejected {
                    skips[result.label] = "login rejected"
                }
            }
        }
        skipRejected(results)
        // A registry that went while the probes ran (`uninstall`) stops the pick before any lock.
        if Self.registryMissing(context) { throw ToolError(Messages.notSetUp) }
        // What the probes found is recorded however the pick ends, after the pick lock is let go.
        // This defer is declared before the lock's, so it runs after the lock is released.
        defer {
            // A registry removed since leaves nothing to rebuild and no folder to make again.
            if !Self.registryMissing(context) {
                // A rejection a probe found after the deadline counts too.
                observations.add(watch.close().filter(Self.rejectsSignIn))
                // The wait here is short, and never more than is left of what a caller waits. A
                // rejected sign-in is kept only by this rebuild, so that pick waits as long as it may.
                let spent =
                    Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1e9
                    + CommandDeadline.pickSpentHead(context)
                let outcome = StatusBuilder.rebuildOutcome(
                    context: context, observations: observations,
                    lockWait: Self.statusLockWait(
                        spent: spent, foundRejectedSignIn: observations.foundRejectedSignIn))
                if outcome == .lockBusy { warn(Messages.statusNotRebuilt) }
            }
        }

        // The decision, the launch file and the lease happen under the pick lock.
        let writer = NoFollowWriter(root: context.dataRoot)
        let lock = try PickLock.take(context: context, wait: lockWaitSeconds)
        defer { lock.release() }
        // Running time, from which the work under the lock that starts programs gets its seconds.
        let lockStart = DispatchTime.now().uptimeNanoseconds

        let now = clock()
        // A role, reserve or end saved while the probes ran or the pick waited counts.
        let current = try Self.registryNow(checked: config, context: context)
        let decided = current.config.claudeOnly
        let accounts = current.accounts
        let leaseStore = LeaseStore(context: context)
        var leases = try leaseStore.current(now: now, leaseMinutes: decided.picker.leaseMinutes)
        // Judged by what the tool recorded before this pick's probes, so a clock that moved
        // forward ends no lease and ages no file by itself.
        Upkeep.run(
            context: context, snapshot: SessionsReader.read(context: context), openLeases: leases,
            leaseMinutes: decided.picker.leaseMinutes, keepDays: decided.launch.keepDays, now: now,
            recorded: refresher.recorded)
        // A rename or add since the registry was read can leave another account's reading here.
        for label in current.changed where skips[label] == nil {
            skips[label] = "the account changed while the pick waited"
        }
        // The registry's own skips again, as saved; one found before the probes stands.
        for account in accounts where skips[account.label] == nil {
            if let skip = registrySkip(account, config: decided, request: request) {
                skips[account.label] = skip.reason
            }
        }
        // A sign-in may have switched since the checks before the probes, so a login or folder
        // account is checked again before its reading is trusted.
        let rechecked = accounts.filter {
            skips[$0.label] == nil && Kind.signInChecked.contains($0.kind)
        }
        // An account read in this pick whose reading went out of date in the wait, by age or by a
        // reset time that passed, is read again at the same time as those checks, up to their end.
        let waited = Set(
            results.filter {
                switch $0.status {
                case .fresh, .probed: return true
                default: return false
                }
            }.map(\.label))
        let outdated = accounts.filter {
            skips[$0.label] == nil && waited.contains($0.label)
                && needsProbe($0, store: store, config: decided)
        }
        let reread = RereadResults()
        let rereading = DispatchGroup()
        if !outdated.isEmpty {
            let spent = Double(DispatchTime.now().uptimeNanoseconds - lockStart) / 1e9
            let left = max(0, signInCheckSeconds - spent)
            rereading.enter()
            let reader = refresher
            Thread {
                reread.results = reader.refresh(
                    accounts: outdated, force: false, fable: model == .fable ? .forPick : .none,
                    deadline: left, watch: watch)
                rereading.leave()
            }.start()
        }
        let issues = signInChecks(rechecked, together: true, since: lockStart) {
            Refresher.identityIssue(account: $0, runner: runner, now: now)
        }
        rereading.wait()
        observations.add(reread.results)
        skipRejected(reread.results)
        for (account, issue) in zip(rechecked, issues) {
            skips[account.label] = issue.map { Display.safe($0.text, limit: 200) }
        }
        // Why a check of this pick failed, so the reason of a stale reading can say so.
        var failures: [String: String] = [:]
        for label in passedOver { failures[label] = Messages.passedOverWhy }
        for result in results + reread.results {
            if case .failed(let issue) = result.status {
                failures[result.label] = Messages.checkFailureWhy(issue)
            } else if case .probed = result.status {
                failures[result.label] = nil
            }
        }
        // Read last, after those checks: another command may have recorded a token's rejection.
        for account in accounts
        where account.kind == Kind.token && skips[account.label] == nil
            && tokenRejectionStands(account)
        {
            skips[account.label] = "login rejected"
        }
        // A probe still running at the deadline may have found the sign-in rejected meanwhile.
        for late in watch.results() where Self.rejectsSignIn(late) {
            skips[late.label] = "login rejected"
        }
        // The settings and the folder links may have changed while the probes ran or the pick
        // waited, so they are read again just before the decision and refuse as they would have
        // before the probes.
        let again = settingsState()
        observations.settings = SettingsObservation(
            issue: again.kind, carriesKey: again.carriesKey, hooksOff: again.hooksOff)
        for account in accounts where skips[account.label] == nil {
            if let skip = settingsSkip(
                account, settingsIssue: again.issue, carriesKey: again.carriesKey)
            {
                skips[account.label] = skip.reason
            }
        }
        var decision: PickDecision
        var leaseId: String?
        var path: URL?
        var typedArgs: String?
        var typedPrefix = ""
        let active = current.config.active
        // The accounts this pick judges, those of the other engines of its scope included.
        let judged =
            accounts
            + active.accounts.filter {
                $0.resolvedEngine != Engine.claude
                    && scope?.order.contains($0.resolvedEngine) == true
            }
        let countsLeases = !Self.leavesOneAccount(request, of: judged.map(\.label))
        // The other engines of a scoped pick are judged once, from their stored readings.
        let others = scope.map {
            otherEvaluation(
                scope: $0, config: active, store: store, request: request,
                leases: countsLeases
                    ? leaseStore.counted(leases) { try? store.load(label: $0) } : [], now: now)
        }
        var otherWinner: EnginePick.Contender?
        while true {
            let inputs = accounts.map { account -> PickInput in
                let reading = try? store.load(label: account.label)
                return PickInput(
                    account: account, reading: reading, skip: skips[account.label],
                    checkFailure: failures[account.label],
                    noLimitDetected: NoLimitDetection.detected(
                        account: account, reading: reading, context: context, now: now,
                        from: NoLimitDetection.storedFrom(account: account, context: context)))
            }
            // Judged on the same readings as the accounts, since a late probe can store a newer one.
            let counted =
                countsLeases
                ? leaseStore.counted(leases) { label in
                    inputs.first { $0.account.label == label }?.reading
                } : []
            decision = Picker.decide(
                inputs: inputs, config: decided, model: model,
                openLeases: LeaseStore.counts(counted), now: now,
                otherEngines: current.config.active.hasOtherEngine)
            if let scope, let others, !others.contenders.isEmpty {
                var field = others.contenders
                if let index = decision.chosen, let rank = decision.rank {
                    field.append(
                        EnginePick.Contender(
                            engine: Engine.claude, label: inputs[index].account.label, rank: rank,
                            reason: decision.reason))
                }
                if let best = EnginePick.choose(field, order: scope.order),
                    best.engine != Engine.claude
                {
                    otherWinner = best
                    break
                }
            }
            guard let index = decision.chosen else { break }
            let account = inputs[index].account
            if request.dryRun { break }
            // Checked again just before the launch file, since the binary may change during probes.
            try runner.checkFound()
            let id = freshLeaseId(leases)
            // Render the typed recipe before any file exists, so a refusal leaves nothing behind.
            if request.caller == .typed {
                typedArgs = try Recipe.launchArgs(
                    settingsPath: LaunchFiles.fileURL(
                        context: context, label: account.label, leaseId: id
                    ).path)
                if account.kind == Kind.folder {
                    typedPrefix = try Recipe.launchPrefix(
                        configDir: FolderPaths.configDir(context: context, label: account.label)
                            .path)
                }
            }
            do {
                path = try LaunchFiles.create(
                    context: context, account: account, leaseId: id, caller: caller)
            } catch let error as ToolError where error.code == .tokenMissing {
                skips[account.label] = noTokenReason(account.label)
                continue
            }
            leaseId = id
            do {
                // Dated now: a reading stored since the decision began cannot show this launch.
                leases.append(
                    Lease(
                        id: id, label: account.label, model: request.model ?? "default",
                        at: clock()))
                try leaseStore.save(leases)
            } catch {
                // The lease error comes first, then the launch file the cleanup could not delete.
                if let left = LaunchFiles.discard(
                    context: context, label: account.label, leaseId: id,
                    holdsToken: account.kind == Kind.token, command: "pick",
                    rerun: "agent-balancer pick")
                {
                    throw ToolError.adding(left, to: error)
                }
                throw error
            }
            break
        }

        if let winner = otherWinner, let scope, let others {
            let result = try finishOther(
                winner, request: request, scope: scope, others: others, claude: decision,
                caller: caller, leases: leases, leaseStore: leaseStore, now: clock(),
                writer: writer)
            lock.release()
            return result
        }
        let chosen = decision.chosen.map { accounts[$0] }
        let label = chosen?.label
        var result = PickResult(
            pickedAt: now, model: request.model ?? "default", label: label, env: nil, args: nil,
            launchPrefix: nil, launchArgs: nil, unsetEnv: nil, backgroundOnly: false,
            reason: decision.reason, candidates: decision.candidates, dryRun: request.dryRun)
        if request.dryRun, label != nil {
            result.backgroundOnly = request.caller == .typed && ambientKey
        } else if let chosen, let path {
            let recipe = try seam.provider.with(launchFile: path).recipe(
                for: chosen, caller: caller)
            let env = recipe.environment
            result.env = env
            result.args = recipe.arguments
            switch request.caller {
            case .typed:
                result.launchPrefix = typedPrefix
                result.launchArgs = typedArgs
                result.backgroundOnly = ambientKey
            case .launcher:
                result.unsetEnv = recipe.unsetNames
            }
        }
        if !request.dryRun {
            logPick(
                time: result.pickedAt, model: result.model, label: result.label,
                leaseId: leaseId, reason: result.reason, writer: writer)
        }
        if let scope, let others {
            Self.markEngines(&result, claude: decision, scope: scope, others: others)
        }
        lock.release()
        return result
    }

    // MARK: Pieces

    /// What `check` finds for each of `accounts`, in their order. The checks run at the same time,
    /// at most as many as a refresh runs probes. The pick stops waiting for one `signInCheckSeconds`
    /// after it starts, or `together` that long after the first one starts, and goes on with the
    /// answer of a check that starts no program. The program of a check it stopped waiting for is
    /// left to end on its own: `claude auth status` may be saving a renewed sign-in just then.
    func signInChecks<Found: Sendable>(
        _ accounts: [Account], together: Bool = false,
        since start: UInt64 = DispatchTime.now().uptimeNanoseconds,
        _ check: @escaping @Sendable (Account) -> Found
    ) -> [Found] {
        // Running time, so a sleep of the Mac takes nothing from the checks still to start.
        let end = start + UInt64(signInCheckSeconds * 1e9)
        let queue = AccountQueue(count: accounts.count, first: 0)
        let found = OSAllocatedUnfairLock(initialState: [Int: Found]())
        let done = DispatchGroup()
        for _ in 0..<min(Refresher.maxProbesAtOnce, accounts.count) {
            done.enter()
            Thread {
                while let index = queue.next() {
                    let now = DispatchTime.now().uptimeNanoseconds
                    let left =
                        together ? Double(end > now ? end - now : 0) / 1e9 : signInCheckSeconds
                    let answer = CheckAnswer<Found>()
                    if left > 0 {
                        Thread { answer.set(check(accounts[index])) }.start()
                    }
                    let result =
                        left > 0 ? answer.wait(seconds: left) : nil
                    found.withLock {
                        $0[index] =
                            result
                            ?? ChildDeadline.within(until: .distantPast) { check(accounts[index]) }
                    }
                }
                done.leave()
            }.start()
        }
        done.wait()
        return found.withLock { found in accounts.indices.compactMap { found[$0] } }
    }

    /// Seconds a failed plain check keeps the next picks from asking again.
    static let failedCheckSeconds: TimeInterval = 60

    /// True when the plain check that ran after `reading` was stored failed less than a minute
    /// ago.
    static func failedRecently(_ reading: Reading, now: Date) -> Bool {
        guard reading.checkFailedAfterRead, let failed = reading.plainFailedAt else { return false }
        return abs(now.timeIntervalSince(failed)) < failedCheckSeconds
    }

    /// The labels of the accounts that need a check but failed one less than a minute ago, while
    /// another account has a fresh reading that the pick can hand out. With none the pick asks
    /// anyway, since passing over the account would leave it with nothing.
    func failedLately(
        _ accounts: [Account], store: ReadingStore, config: Config, model: PickModel,
        openLeases: [String: Int]
    ) -> Set<String> {
        let now = clock()
        let failed = accounts.filter { account in
            guard let reading = try? store.load(label: account.label) else { return false }
            return Self.failedRecently(reading, now: now)
                && needsProbe(account, store: store, config: config)
        }
        guard !failed.isEmpty else { return [] }
        // A failed account needs a probe, so none of them is among the fresh ones.
        let fresh = accounts.filter { !needsProbe($0, store: store, config: config) }
        let inputs = fresh.map { account -> PickInput in
            let reading = try? store.load(label: account.label)
            return PickInput(
                account: account, reading: reading,
                noLimitDetected: NoLimitDetection.detected(
                    account: account, reading: reading, context: context, now: now,
                    from: NoLimitDetection.storedFrom(account: account, context: context)))
        }
        let canServe =
            Picker.decide(
                inputs: inputs, config: config, model: model, openLeases: openLeases, now: now
            )
            .chosen != nil
        return canServe ? Set(failed.map(\.label)) : []
    }

    /// True when no young stored reading of `account` can serve this pick: there is none, it is
    /// too old, or a reset time of it has passed.
    func needsProbe(_ account: Account, store: ReadingStore, config: Config) -> Bool {
        let now = clock()
        guard let reading = try? store.load(label: account.label) else { return true }
        return !reading.isFresh(now: now, maxAgeMinutes: config.picker.maxReadingAgeMinutes)
            || Self.windowReset(reading, now: now)
    }

    /// The accounts a pick reads again although their stored reading is young, each with the time
    /// of that reading, for a refresh to probe them now. One is an account whose reading turns too
    /// old within `seconds`, the longest this pick can take until it decides; that margin is never
    /// more than half the age limit, so a new reading always has time left. The other is an account
    /// with a lease that has ended but still counts, since a new reading shows what that launch
    /// used, judged against the reading loaded here, so a reading a pick at the same moment stored
    /// since the leases were listed is not probed again. A reset time that comes in the wait is
    /// left alone, because a probe before it names the same one.
    func dueEarly(
        _ accounts: [Account], store: ReadingStore, within seconds: TimeInterval,
        picker: PickerSettings, ended: [Lease]
    ) -> [String: Date] {
        let now = clock()
        let maxAge = picker.maxReadingAgeMinutes
        let later = now.addingTimeInterval(min(seconds, Double(maxAge) * 30))
        var out: [String: Date] = [:]
        for account in accounts {
            guard let reading = try? store.load(label: account.label),
                ended.contains(where: { $0.label == account.label && $0.at >= reading.readAt })
                    || !reading.isFresh(now: later, maxAgeMinutes: maxAge),
                !Self.failedRecently(reading, now: now)
            else { continue }
            out[account.label] = reading.readAt
        }
        return out
    }

    /// What the caller's environment already holds: a config folder, or a token or key. One
    /// predicate for `pick` and for a typed `run --print-command`.
    struct AmbientState {
        var configDir: Bool
        var key: Bool
        /// The first name that may switch hooks off, so the refusal can name it.
        var hooksOffName: String?
        /// The first name that chooses the stored login, so the refusal can name it.
        var storeName: String?

        init(_ ambient: [String: String]) {
            hooksOffName = ambient.keys.filter(ProtectedEnv.mayDisableHooks).min()
            configDir = ambient[ProtectedEnv.configDirVariable] != nil
            key = ambient.keys.contains { ProtectedEnv.carriesCredential($0) }
            storeName = ProtectedEnv.storeNames.first { ambient[$0] != nil }
        }
    }

    static func checkHooksOff(_ ambient: AmbientState) throws {
        if let name = ambient.hooksOffName {
            let shown = ProtectedEnv.displayName(name)
            throw ToolError(
                "\(shown) is set in this shell and may switch hooks off, so no line is given. Start the line from a shell without it."
            )
        }
    }

    /// A folder prefix does not override these names, so no kind is offered on such a line.
    static func checkStoredLogin(_ ambient: AmbientState) throws {
        if let name = ambient.storeName {
            throw ToolError(
                "\(name) is set in this shell and chooses which stored login a session reads, so no line is given. Start the line from a shell without it."
            )
        }
    }

    /// What the default folder's settings file shows: the hook record state and key names.
    func settingsState() -> (issue: String?, kind: String?, carriesKey: Bool, hooksOff: HooksOff?) {
        HookRecord(context: context).currentState()
    }

    /// Why a token account whose token cannot be used is left out: what keeps it from use when
    /// that names a fix, such as a refused token folder, else the `token_missing` text.
    func noTokenReason(_ label: String) -> String {
        TokenStore.blockedText(context: context, label: label) ?? Messages.tokenMissing(label)
    }

    /// True for a launcher whose exclusions take accounts out of `labels` and leave one. Leases
    /// spread picks over accounts, so here they would only hold the launcher's own picks against
    /// that account.
    static func leavesOneAccount(_ request: PickRequest, of labels: [String]) -> Bool {
        request.caller == .launcher && labels.contains(where: request.exclude.contains)
            && labels.filter { !request.exclude.contains($0) }.count == 1
    }

    /// Why an account is left out, and the state code when one applies.
    struct Skip {
        var reason: String
        var code: StateCode?
        init(_ reason: String, code: StateCode? = nil) {
            self.reason = reason
            self.code = code
        }
    }

    /// True only when no registry is saved; a damaged one still counts as saved.
    static func registryMissing(_ context: ToolContext) -> Bool {
        do { return try ConfigStore(context: context).load() == nil } catch { return false }
    }

    /// The registry as saved now, and the accounts of `checked` in their order, each as saved, or
    /// as checked when the saved registry no longer holds that account under its label
    /// (`changed`). A registry gone or unreadable by now throws what a command throws for it at
    /// its start, so the pick decides nothing.
    static func registryNow(checked: Config, context: ToolContext) throws -> (
        config: Config, accounts: [Account], changed: Set<String>
    ) {
        let saved = try ConfigStore(context: context).loadRequired()
        var changed = Set<String>()
        let accounts = checked.accounts.map { account -> Account in
            guard let current = saved.account(account.label),
                Refresher.isSameAccount(current, account)
            else {
                changed.insert(account.label)
                return account
            }
            return current
        }
        return (saved, accounts, changed)
    }

    /// A reason to leave an account out that the registry alone gives, or nil.
    func registrySkip(_ account: Account, config: Config, request: PickRequest) -> Skip? {
        if request.exclude.contains(account.label) { return Skip("excluded by caller") }
        if account.role != Role.main, let email = account.email?.lowercased(),
            config.accounts.contains(where: {
                $0.label != account.label && $0.email?.lowercased() == email
            })
        {
            return Skip("duplicate login", code: .duplicateLogin)
        }
        if let ends = Picker.endsAtEnd(account.endsAt), clock() >= ends {
            return Skip("account ended")
        }
        guard Kind.all.contains(account.kind) else {
            return Skip("this account kind is not available in this version")
        }
        if request.fullLogin && !Kind.hasFullLogin(account.kind) {
            return Skip("token sessions have no connectors")
        }
        return nil
    }

    /// A reason to leave an account out before any probe, or nil.
    /// A sign-in check it makes is dated `began`, the start of the first run of it: the placeholder
    /// of a check cut off after `signInCheckSeconds` runs it again and carries the same time.
    func preSkip(
        _ account: Account, config: Config, request: PickRequest, prefixlessReason: String?,
        settingsIssue: String?, began: Date,
        carriesKey: Bool, runner: ClaudeRunner, observations: inout StatusObservations
    ) -> Skip? {
        if let skip = registrySkip(account, config: config, request: request) { return skip }
        // A folder account's recipe carries its own literal prefix, which beats whatever the
        // caller's environment holds. A login or token recipe has no prefix.
        if let prefixlessReason, account.kind != Kind.folder { return Skip(prefixlessReason) }
        // A folder account links the default folder's settings file, so it carries the same keys.
        if account.kind == Kind.folder {
            if carriesKey {
                return Skip("settings carry an API key or key helper", code: .keyInSettings)
            }
            let outcome = Verifier.failures(
                context: context, account: account, runner: runner, settingsIssue: settingsIssue,
                now: clock(), stopAtFirst: true)
            if let check = outcome.check {
                observations.auth[account.label] = AuthObservation(check, now: began)
            }
            if let failure = outcome.failures.first {
                return Skip(failure.reason, code: failure.code)
            }
            return nil
        }
        if let skip = settingsSkip(account, settingsIssue: settingsIssue, carriesKey: carriesKey) {
            return skip
        }
        if account.kind == Kind.token {
            // A file that does not parse counts as no token, so it is never probed or offered.
            guard TokenStore.isUsable(context: context, label: account.label) else {
                return Skip(noTokenReason(account.label), code: .tokenMissing)
            }
            if tokenRejectionStands(account) {
                return Skip("login rejected", code: .loginRejected)
            }
        }
        if account.kind == Kind.login, let handler = AccountKinds.handler(for: Kind.login) {
            let check = handler.check(account: account, runner: runner, now: began)
            observations.auth[account.label] = AuthObservation(check, now: began)
            if let issue = check.issues.first(where: { $0.severity == .error }) {
                return Skip(Display.safe(issue.text, limit: 200), code: issue.code)
            }
        }
        return nil
    }

    /// The reason the default folder's settings, as read in `settingsIssue` and `carriesKey`, keep
    /// `account` out, or nil: for a folder account the key, then verify checks 1 to 3; for any
    /// other kind the settings issue, then the key. It starts no child process.
    func settingsSkip(_ account: Account, settingsIssue: String?, carriesKey: Bool) -> Skip? {
        if account.kind == Kind.folder {
            if carriesKey {
                return Skip("settings carry an API key or key helper", code: .keyInSettings)
            }
            let failure = Verifier.linkFailures(
                context: context, account: account, settingsIssue: settingsIssue,
                stopAtFirst: true
            ).first
            return failure.map { Skip($0.reason, code: $0.code) }
        }
        if let settingsIssue { return Skip(settingsIssue, code: .settingsChanged) }
        if carriesKey {
            return Skip("settings carry an API key or key helper", code: .keyInSettings)
        }
        return nil
    }

    /// True while a probe's rejection of the token of `account` stands, as `state/current.json`
    /// records it. A fresh reading starts no probe, so the rejection holds until a newer reading.
    func tokenRejectionStands(_ account: Account) -> Bool {
        guard let rejectedAt = StatusBuilder.probeRejection(context: context, account: account)
        else { return false }
        return (try? ReadingStore(context: context).load(label: account.label))
            .map({ $0.readAt <= rejectedAt }) ?? true
    }

    /// True when the plain or the Fable probe of `result` found the sign-in rejected.
    static func rejectsSignIn(_ result: AccountRefresh) -> Bool {
        if case .failed(let issue) = result.status, issue.code == .loginRejected { return true }
        if case .failed(let issue) = result.fable, issue.code == .loginRejected { return true }
        return false
    }

    /// True when a stored window's reset time has passed, so its use is no longer current.
    static func windowReset(_ reading: Reading, now: Date) -> Bool {
        WindowName.picker.contains { name in
            (reading.windows[name]?.resetsAt).map { $0 <= now } ?? false
        }
    }

    func freshLeaseId(_ leases: [Lease]) -> String {
        while true {
            let id = LaunchFiles.makeLeaseId()
            if !leases.contains(where: { $0.id == id }) { return id }
        }
    }

    /// One line per pick: time, model, label or none, lease id, reason. Nothing personal. Every
    /// caller holds the pick lock, which orders this file's writers, so a full log moves to its
    /// older copy here.
    func logPick(
        time: Date, model: String, label: String?, leaseId: String?, reason: String,
        writer: NoFollowWriter
    ) {
        let line =
            [
                ISO8601DateFormatter().string(from: time), model, label ?? "none", leaseId ?? "-",
                Display.safe(Scrubber.scrubText(reason), limit: 300),
            ].joined(separator: " ") + "\n"
        try? writer.appendRotating(
            Data(line.utf8), folders: Layout.stateFolders, name: Layout.picksLogName)
    }
}

extension PickService {
    /// One pick with the warnings it found in its answer: what `pick` prints, and what the MCP
    /// server's pick tool answers with.
    public func answer(_ request: PickRequest) throws -> PickResult {
        var service = self
        let warnings = PickWarnings()
        service.warn = { warnings.add($0) }
        var result = try service.pick(request)
        result.warnings = warnings.items
        return result
    }
}

/// What the read of the accounts that went out of date in a pick's wait found.
private final class RereadResults: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [AccountRefresh] = []
    var results: [AccountRefresh] {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// The answer of one sign-in check that runs on a thread of its own, which a pick waits for up to
/// a limit and no longer.
private final class CheckAnswer<Found: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private var value: Found?

    func set(_ answer: Found) {
        lock.withLock { value = answer }
        ready.signal()
    }

    /// The answer, or nil when the check has not ended after `seconds`.
    func wait(seconds: TimeInterval) -> Found? {
        guard ready.wait(timeout: .now() + seconds) == .success else { return nil }
        return lock.withLock { value }
    }
}
