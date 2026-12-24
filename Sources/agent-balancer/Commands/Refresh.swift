import ArgumentParser
import Core
import Foundation

struct RefreshCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "refresh",
        abstract: "Read each account's usage with a one-turn probe and store the reading.",
        discussion:
            "A reading younger than picker.maxReadingAgeMinutes is kept without a plain probe, except when its five-hour or weekly reset time has passed, or when a probe found the account's sign-in rejected, as the status records it: then the account is probed again; while fable.probe is on, its default, the daily Fable probe still runs on a fresh reading. It also checks the sign-in of each login and folder account whose probe did not fail, with `claude auth status`, which spends no usage, and prints the error a check finds. An account whose last day is over is not probed unless you name it with --label. An Antigravity account, not verified with a real account yet and off unless you turn it on, waits for a tested agy version; once one is recorded, it is read only with --engine antigravity, in your own terminal or from the menu's refresh button beside Antigravity. A refresh without it never starts agy."
    )

    @Option(name: .long, help: "Refresh only this account.")
    var label: String?

    @Flag(name: .long, help: "Probe even when the stored reading is still fresh.")
    var force = false

    @Option(
        name: .long,
        help:
            "Refresh only the accounts of this engine: claude, codex or antigravity. Antigravity is read only this way."
    )
    var engine: String?

    func run() throws {
        let started = Date()
        let context = try ToolContext.current()
        let full = try ConfigStore(context: context).loadRequired()
        // An uninstall that ends while this refresh runs takes the data folder; no step after it
        // may make the folder again.
        let wasSetUp = ConfigStore(context: context).isSetUp
        let folderHolds = { Refresher.setupHolds(wasSetUp: wasSetUp, context: context) }
        if let engine {
            guard EngineTable.spec(for: engine) != nil else {
                let names = EngineTable.specs.map(\.engine).joined(separator: ", ")
                throw ToolError("--engine must be one of: \(names).")
            }
            // While Antigravity is off, nothing reads it and agy never starts.
            if engine == Engine.antigravity, !full.antigravity.enabled {
                throw ToolError(Messages.antigravityOff)
            }
            // Only a person reads Antigravity, so an agent's shell is refused as a consent
            // command is; the menu's own call comes from no chat shell.
            if engine == Engine.antigravity { try Shared.requireOwnTerminal(context) }
        }
        // While Antigravity is off, its account is left out as if it were not there.
        let config = full.active
        // Read before this run's probes record anything, so a clock that moved forward ages
        // nothing by itself.
        let recorded = Upkeep.newestRecorded(
            context: context, labels: config.accounts.map(\.label))
        var accounts = config.accounts
        if let label {
            guard let one = config.account(label) else {
                throw ToolError(Messages.noAccountLabelled(label))
            }
            if let engine, one.resolvedEngine != engine {
                throw ToolError("'\(Display.safe(label))' is not an account of \(engine).")
            }
            accounts = [one]
        }
        if let engine { accounts = accounts.filter { $0.resolvedEngine == engine } }
        guard !accounts.isEmpty else {
            // `doctor` sends people here to delete a write's leftovers, with or without accounts.
            if folderHolds() { Self.upkeep(context, config, recorded) }
            print("No accounts to refresh.")
            return
        }
        // No pick takes an account whose last day is over, so only a person who names it reads it.
        let ended = Set(
            accounts.filter { label == nil && Refresher.hasEnded($0, now: started) }.map(\.label))
        // Another engine's accounts are read by that engine's own reader, further down. An
        // Antigravity account is read only when this run names its engine.
        let codexAccounts = accounts.filter { $0.resolvedEngine == Engine.codex }
        let agyAccounts = accounts.filter { $0.resolvedEngine == Engine.antigravity }
        accounts = accounts.filter { $0.resolvedEngine == Engine.claude }
        let probed = accounts.filter { !ended.contains($0.label) }

        // A sign-in check that sees the old sign-in leaves a probe's rejection standing, so such
        // an account is probed again even while its reading is fresh. The rest keep the
        // freshness rule.
        var rejected: [String: Date] = [:]
        for account in probed {
            if let at = StatusBuilder.probeRejection(context: context, account: account) {
                rejected[account.label] = at
            }
        }
        // The menu ends a refresh past its timeout with the terminate signal, which waits for a
        // rejection being kept.
        TerminateGate.shared.install()
        let recorder = RefreshRecorder(context: context, wasSetUp: wasSetUp)
        var refresher = Refresher(context: context, config: config)
        // Made before the first check, so it knows that setup had run when the command began.
        let codexReader = CodexReader(context: context, config: config)
        refresher.recorded = recorded
        refresher.keepsRejections = true
        let results = refresher.refresh(
            accounts: probed, force: force, reprobe: rejected,
            watch: RefreshWatch(record: { recorder.record($0) }))
        var failed = false
        for result in results {
            let name = Display.safe(result.label)
            switch result.status {
            case .probed(let reading): print("\(name): \(Self.summary(reading, prefix: "read"))")
            case .fresh(let reading): print("\(name): \(Self.summary(reading, prefix: "fresh"))")
            case .usedStored(let reading):
                print("\(name): \(Self.summary(reading, prefix: "busy, kept stored"))")
            case .failed(let issue):
                print("\(name): " + Shared.line(issue))
            case .notStarted:
                print("\(name): " + Messages.refreshNotChecked)
            case .notShared(let verdict):
                print("\(name): " + Messages.notSharedNoCheck(result.label, verdict))
            }
            switch result.fable {
            case .notRun: break
            case .probed: print("\(name): fable meter read")
            case .failed(let issue): print("\(name): fable " + Shared.line(issue))
            }
            // A missing email waits for the person, not for a retry, as in the sign-in check below.
            if case .failed(let issue) = result.status, issue.text == Messages.emailNotRecorded {
                if case .failed = result.fable { failed = true }
            } else if result.failed {
                failed = true
            }
        }
        for account in accounts + codexAccounts where ended.contains(account.label) {
            print("\(Display.safe(account.label)): not read: the account has ended")
        }
        // The checks share one end, earlier than the menu's, so the rebuild below still runs.
        let end = CommandDeadline.end(
            context: context, started: started, seconds: CommandDeadline.refreshSignInSeconds)
        let codexResults = ChildDeadline.within(until: end) {
            codexReader.refresh(
                accounts: codexAccounts.filter { !ended.contains($0.label) }, force: force)
        }
        for result in codexResults {
            print("\(Display.safe(result.label)): " + result.line)
            if result.failed { failed = true }
        }
        if engine == Engine.antigravity {
            let reader = try AntigravityReader(context: context, config: config)
            let agyResults = ChildDeadline.within(until: end) {
                reader.refresh(accounts: agyAccounts)
            }
            for result in agyResults {
                print("\(Display.safe(result.label)): " + result.line)
                if result.failed { failed = true }
            }
        } else {
            for account in agyAccounts {
                print("\(Display.safe(account.label)): \(Self.agyNotRead)")
            }
        }
        if folderHolds() { Self.upkeep(context, config, recorded) }
        var observations = StatusObservations()
        observations.add(recorder.unrecorded(results))
        // Every refresh checks the sign-in, which costs no usage, so a sign-in that is back clears
        // a check's `login_rejected` without waiting for the reading to age.
        var tiers: [String: (tier: String, emailDigest: String?)] = [:]
        let runner = ProviderSeam.make(context: context).runner
        var cutOff: [String] = []
        // A check may renew the sign-in, so none starts with too little time left to finish it.
        let lastStart = CommandDeadline.lastStart(
            context: context, started: started, seconds: CommandDeadline.refreshSignInSeconds,
            leaving: CommandDeadline.signInStartLeaving)
        ChildDeadline.within(until: end) {
            for account in accounts where Kind.signInChecked.contains(account.kind) {
                // An ended account that was not probed has no outcome and still gets its check.
                let outcome = results.first { $0.label == account.label }
                guard outcome?.failed != true,
                    let handler = AccountKinds.handler(for: account.kind)
                else { continue }
                guard Date() < lastStart else {
                    cutOff.append(account.label)
                    continue
                }
                // The check is dated when it began, since a slow one may end after a `login`.
                let began = Date()
                let check = handler.check(account: account, runner: runner, now: began)
                let observation = AuthObservation(check, now: began)
                observations.auth[account.label] = observation
                if Date() >= end, observation.seen == nil {
                    cutOff.append(account.label)
                } else if let found = observation.error, outcome?.status != .notStarted,
                    let issue = shownError(found, of: account, started: started, context: context)
                {
                    // A check of an account that changed meanwhile compared the old email.
                    print("\(Display.safe(account.label)): " + Shared.line(issue))
                    // A plan change or a missing email waits for the person, not for a retry.
                    if issue.severity == .error, issue.code != .planChanged,
                        issue.text != Messages.emailNotRecorded
                    {
                        failed = true
                    }
                }
                // Only the first check that placed the expected sign-in in its own folder fixes
                // the plan; a later one that sees another plan reports `plan_changed`, as
                // `status` does.
                if account.expectedPlanTier == nil, observation.seen == .signedIn,
                    let tier = check.planTier
                {
                    tiers[account.label] = (tier, check.emailDigest)
                }
            }
        }
        if !cutOff.isEmpty { print("Warning: " + Messages.signInChecksCutOff(cutOff)) }
        // What the probes found is recorded however the refresh ends, after any plan is saved.
        let plan = Result {
            try Shared.recordExpectedTiers(context: context, tiers: tiers, wasSetUp: wasSetUp)
        }
        let outcome = Shared.rebuildStatus(
            context, observations: observations, warn: true, wasSetUp: wasSetUp)
        try plan.get()
        // The status is the purpose of a refresh, so one that could not save it fails.
        if case .notSaved(let cause) = outcome { throw ToolError(Messages.statusNotSaved(cause)) }
        if failed { throw ExitCode.failure }
    }

    /// What a refresh that does not name Antigravity says of its account, which it never reads.
    static var agyNotRead: String {
        EngineTable.antigravity.testedVersions == nil
            ? "not read: " + Messages.antigravityWaits
            : "not read: Antigravity is read only when you ask, with the refresh button beside it in the menu or `agent-balancer refresh --engine antigravity`"
    }

    /// Runs the launch file upkeep and says which of the writer's temporary files that may hold a
    /// token it could not delete, or, when it did not run, why and which ones are still there.
    static func upkeep(_ context: ToolContext, _ config: Config, _ recorded: Date?) {
        let pass = Upkeep.runLocked(context: context, config: config, recorded: recorded)
        for text in (pass.notRun.map { [$0] } ?? []) + pass.temporariesLeft {
            // The tool's own text, so a list of files in one prints whole.
            print("Warning: " + Display.safe(text, limit: Int.max))
        }
    }

    /// The error a sign-in check found, as the account's row words it, or nil when the row reads as
    /// ended instead.
    private func shownError(
        _ found: Issue, of account: Account, started: Date, context: ToolContext
    ) -> Issue? {
        if Refresher.hasEnded(account, now: started) { return nil }
        guard account.endingSoon == true else { return found }
        if found.code == .loginRejected {
            return Issue(found.code, found.severity, Messages.loginRejectedEnding)
        }
        if found.code == .planChanged { return nil }
        // A plan that has dropped keeps the row ended whatever a later check finds.
        let last = PlanChange.lastCheck(of: account, context: context)
        let ended = last?.endedByPlan == true && last?.emailDigest == account.emailDigest
        return ended ? nil : found
    }

    static func summary(_ reading: Reading, prefix: String) -> String {
        func percent(_ window: WindowReading?) -> String {
            window.map { Display.percent1($0.usedPercent) } ?? "n/a"
        }
        return
            "\(prefix) (5 hour \(percent(reading.fiveHour)), week \(percent(reading.sevenDay)))"
    }
}

/// Records each account's finished refresh in the status as it ends, so a refresh that is ended
/// early, as the menu ends one past its timeout, keeps what its finished accounts found.
private final class RefreshRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private let context: ToolContext
    private let wasSetUp: Bool
    private var recorded: [String: AccountRefresh] = [:]

    init(context: ToolContext, wasSetUp: Bool) {
        self.context = context
        self.wasSetUp = wasSetUp
    }

    /// Says whether a Fable probe in the result may count as tried: false only for a rejection
    /// whose rebuild saved no `state/current.json`, so the next refresh runs that probe again.
    func record(_ result: AccountRefresh) -> Bool {
        var observations = StatusObservations()
        observations.add([result])
        guard let probe = observations.probe[result.label] else { return true }
        // A rebuild that saved no `state/current.json` leaves the result to the refresh's last one.
        guard
            StatusBuilder.rebuildQuietly(
                context: context, observations: observations, wasSetUp: wasSetUp)
        else {
            return probe.error?.code != .loginRejected
        }
        lock.lock()
        recorded[result.label] = result
        lock.unlock()
        return true
    }

    /// The results the status does not hold yet in their last form.
    func unrecorded(_ results: [AccountRefresh]) -> [AccountRefresh] {
        lock.lock()
        defer { lock.unlock() }
        return results.filter { recorded[$0.label] != $0 }
    }
}
