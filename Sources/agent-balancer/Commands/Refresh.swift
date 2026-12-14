import ArgumentParser
import Core
import Foundation

struct RefreshCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "refresh",
        abstract: "Read each account's usage with a one-turn probe and store the reading.",
        discussion:
            "A reading younger than picker.maxReadingAgeMinutes is kept without a plain probe, except for an account whose sign-in a probe found rejected, as the status records it, which is probed again; while fable.probe is on, its default, the daily Fable probe still runs on a fresh reading. It also checks the sign-in of each login and folder account whose probe did not fail, with `claude auth status`, which spends no usage. An Antigravity account, not verified with a real account yet and off unless you turn it on, waits for a tested agy version; once one is recorded, it is read only with --engine antigravity, in your own terminal or from the menu's refresh button beside Antigravity. A refresh without it never starts agy."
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
                throw ToolError("No account is labelled '\(Display.safe(label))'.")
            }
            if let engine, one.resolvedEngine != engine {
                throw ToolError("'\(Display.safe(label))' is not an account of \(engine).")
            }
            accounts = [one]
        }
        if let engine { accounts = accounts.filter { $0.resolvedEngine == engine } }
        guard !accounts.isEmpty else {
            // `doctor` sends people here to delete a write's leftovers, with or without accounts.
            Self.upkeep(context, config, recorded)
            print("No accounts to refresh.")
            return
        }
        // Another engine's accounts are read by that engine's own reader, further down. An
        // Antigravity account is read only when this run names its engine.
        let codexAccounts = accounts.filter { $0.resolvedEngine == Engine.codex }
        let agyAccounts = accounts.filter { $0.resolvedEngine == Engine.antigravity }
        accounts = accounts.filter { $0.resolvedEngine == Engine.claude }

        // A sign-in check that sees the old sign-in leaves a probe's rejection standing, so such
        // an account is probed again even while its reading is fresh. The rest keep the
        // freshness rule.
        var rejected: [String: Date] = [:]
        for account in accounts {
            if let at = StatusBuilder.probeRejection(context: context, account: account) {
                rejected[account.label] = at
            }
        }
        // The menu ends a refresh past its timeout with the terminate signal, which waits for a
        // rejection being kept.
        TerminateGate.shared.install()
        let recorder = RefreshRecorder(context: context)
        var refresher = Refresher(context: context, config: config)
        refresher.recorded = recorded
        refresher.keepsRejections = true
        let results = refresher.refresh(
            accounts: accounts, force: force, reprobe: rejected,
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
                print("\(name): not checked: the account changed while the check waited")
            }
            switch result.fable {
            case .notRun: break
            case .probed: print("\(name): fable meter read")
            case .failed(let issue): print("\(name): fable " + Shared.line(issue))
            }
            if result.failed { failed = true }
        }
        // The checks share one end, earlier than the menu's, so the rebuild below still runs.
        let end = CommandDeadline.end(
            context: context, started: started, seconds: CommandDeadline.refreshSignInSeconds)
        let codexResults = ChildDeadline.within(until: end) {
            CodexReader(context: context, config: config).refresh(
                accounts: codexAccounts, force: force)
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
        Self.upkeep(context, config, recorded)
        var observations = StatusObservations()
        observations.add(recorder.unrecorded(results))
        // What the probes found is recorded however the refresh ends, after any plan is saved.
        defer { Shared.rebuildStatus(context, observations: observations, warn: true) }
        // Every refresh checks the sign-in, which costs no usage, so a sign-in that is back clears
        // a check's `login_rejected` without waiting for the reading to age.
        var tiers: [String: (tier: String, emailDigest: String?)] = [:]
        let runner = ProviderSeam.make(context: context).runner
        var cutOff: [String] = []
        ChildDeadline.within(until: end) {
            for account in accounts where Kind.signInChecked.contains(account.kind) {
                guard let outcome = results.first(where: { $0.label == account.label }),
                    !outcome.failed, let handler = AccountKinds.handler(for: account.kind)
                else { continue }
                guard Date() < end else {
                    cutOff.append(account.label)
                    continue
                }
                let check = handler.check(account: account, runner: runner, now: Date())
                let observation = AuthObservation(check)
                observations.auth[account.label] = observation
                if Date() >= end, observation.seen == nil { cutOff.append(account.label) }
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
        try Shared.recordExpectedTiers(context: context, tiers: tiers)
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
    private var recorded: [String: AccountRefresh] = [:]

    init(context: ToolContext) {
        self.context = context
    }

    /// Says whether a Fable probe in the result may count as tried: false only for a rejection
    /// whose rebuild saved no `state/current.json`, so the next refresh runs that probe again.
    func record(_ result: AccountRefresh) -> Bool {
        var observations = StatusObservations()
        observations.add([result])
        guard let probe = observations.probe[result.label] else { return true }
        // A rebuild that saved no `state/current.json` leaves the result to the refresh's last one.
        guard StatusBuilder.rebuildQuietly(context: context, observations: observations) else {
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
