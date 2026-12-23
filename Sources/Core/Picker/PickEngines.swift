import Foundation

/// The engines a scoped pick may use, in the person's order.
struct EngineScope: Sendable {
    var order: [String]
}

/// What the engines other than `claude` say of a scoped pick.
struct OtherEvaluation: Sendable {
    /// The best account of each engine that has one.
    var contenders: [EnginePick.Contender] = []
    /// One list per engine, in the scope's order.
    var candidates: [String: [CandidateResult]] = [:]
    /// The engines of the scope that are off, so no account of theirs was judged.
    var off: [String] = []
    /// The engines of `off` that the person switched off, whose account may still stand.
    var switchedOff: [String] = []
}

extension PickService {
    /// The engines `--engine` or `--task` name, or nil for a plain pick. An unknown engine or task
    /// exits 1, and so do both flags together.
    func engineScope(_ request: PickRequest, config: Config) throws -> EngineScope? {
        if request.engine != nil && request.task != nil {
            throw ToolError("--engine and --task cannot be used together.")
        }
        if let engine = request.engine {
            // Antigravity is judged only for a task the person lists it in, never on its own.
            let names = registry.names.filter { $0 != Engine.antigravity }
            if engine == Engine.antigravity, config.antigravity.enabled {
                throw ToolError(Self.antigravityTaskOnly)
            }
            guard registry.spec(for: engine) != nil, names.contains(engine) else {
                throw ToolError("--engine must be one of: \(names.joined(separator: ", ")).")
            }
            return EngineScope(order: [engine])
        }
        if let task = request.task {
            guard let list = config.tasks[task] else {
                throw ToolError(
                    "No task is named '\(Display.typed(task, limit: 64))'. Set one with `agent-balancer config set task.<name> claude,codex`."
                )
            }
            // A task that lists only an engine that is off keeps it, so the pick can say why.
            if list.isEmpty,
                let listed = (try? ConfigStore(context: context).loadRequired())?
                    .tasks[task], listed.allSatisfy({ $0 == Engine.antigravity })
            {
                return EngineScope(order: listed)
            }
            return EngineScope(order: list)
        }
        return nil
    }

    /// Why `--engine antigravity` gives no pick.
    static let antigravityTaskOnly =
        "Antigravity is picked only for a task that lists it. Set one in your own terminal with `agent-balancer config set task.<name> antigravity`, then pick with --task <name>."

    /// Judges the accounts of every engine of the scope except `claude`, from stored readings.
    /// No reading is refreshed and no program starts.
    func otherEvaluation(
        scope: EngineScope, config: Config, store: ReadingStore, request: PickRequest,
        leases: [Lease], now: Date
    ) -> OtherEvaluation {
        var out = OtherEvaluation()
        let counts = LeaseStore.counts(leases)
        for engine in scope.order where engine != Engine.claude {
            // A task may still list an engine that the person switched off.
            if engine == Engine.antigravity, !config.antigravity.enabled {
                out.off.append(engine)
                out.switchedOff.append(engine)
                continue
            }
            guard let spec = registry.spec(for: engine) else { continue }
            let accounts = config.accounts.filter { $0.resolvedEngine == engine }
            guard !accounts.isEmpty else {
                out.off.append(engine)
                continue
            }
            let provider = registry.provider(for: engine)
            var readings: [String: Reading] = [:]
            for account in accounts {
                if let reading = try? store.load(label: account.label) {
                    // An engine that reports per model group is judged on one group's windows.
                    readings[account.label] = provider?.judged(reading, for: account) ?? reading
                }
            }
            let evaluation = EnginePick.evaluate(
                spec: spec, accounts: accounts, readings: readings, config: config,
                exclude: request.exclude, ambient: context.ambient, caller: request.caller,
                hasProvider: provider != nil, programRefusal: programRefusal(of: spec),
                folderRefusals: folderRefusals(accounts),
                health: { account, reading in
                    provider?.health(from: reading.map { .reading($0) } ?? .unavailable(.signedOut))
                        ?? .unknown
                }, openLeases: counts, now: now)
            out.candidates[engine] = evaluation.candidates
            if let contender = evaluation.contender { out.contenders.append(contender) }
        }
        return out
    }

    /// Why each Codex folder account of `accounts` cannot start in its folder now, by label, as
    /// its recipe would refuse. No program is started.
    func folderRefusals(_ accounts: [Account]) -> [String: String] {
        var out: [String: String] = [:]
        for account in accounts
        where account.resolvedEngine == Engine.codex && account.kind == Kind.folder {
            out[account.label] = CodexFolder.unusableReason(context: context, label: account.label)
        }
        return out
    }

    /// Why the program of `spec` cannot be started, or nil. A recipe for a program that is missing
    /// or refused could not be launched, so no account of its engine is offered. `codex` and `agy`
    /// are looked up here; no program is started.
    func programRefusal(of spec: EngineSpec) -> String? {
        do {
            switch spec.engine {
            case Engine.codex: _ = try codexRunner().locate()
            case Engine.antigravity:
                _ = try AgyRunner(context: context, candidates: agyCandidates).locate()
            default: return nil
            }
            return nil
        } catch let error as ToolError {
            return Display.safe(error.message, limit: 600)
        } catch {
            return "\(spec.program.rawValue) could not be checked"
        }
    }

    /// The answer when no account of `claude` is in the running: only the other engines are judged,
    /// under the pick lock, and nothing of the Claude flow runs. The main account's reserve is
    /// neither read nor spent. `claudeRefusal` is why Claude was left out of a scope that lists
    /// it: each Claude account is then a candidate that is skipped with that reason.
    func pickOtherEngines(
        _ request: PickRequest, scope: EngineScope, caller: CallerSettings?,
        claudeRefusal: String? = nil
    ) throws -> PickResult {
        let lock = try PickLock.take(context: context, wait: lockWaitSeconds)
        defer { lock.release() }
        let now = clock()
        let config = try ConfigStore(context: context).loadRequired().active
        let leaseStore = LeaseStore(context: context)
        let leases = try leaseStore.current(now: now, leaseMinutes: config.picker.leaseMinutes)
        let store = ReadingStore(context: context)
        // The same rule as a pick that also judges Claude: one account left has nothing to spread to.
        let judged = config.accounts.filter { scope.order.contains($0.resolvedEngine) }
        let countsLeases = !Self.leavesOneAccount(request, of: judged.map(\.label))
        let others = otherEvaluation(
            scope: scope, config: config, store: store, request: request,
            leases: countsLeases ? leaseStore.counted(leases) { try? store.load(label: $0) } : [],
            now: now)
        var none = PickDecision(chosen: nil, reason: "", candidates: [])
        var refusedClaude = ""
        if let claudeRefusal {
            let why = Display.safe(Scrubber.scrubText(claudeRefusal), limit: 600)
            none.candidates = config.claudeOnly.accounts.map {
                CandidateResult(
                    label: $0.label, eligible: false, reason: why, engine: Engine.claude)
            }
            refusedClaude = "claude: \(why)"
        }
        let writer = NoFollowWriter(root: context.dataRoot)
        let result: PickResult
        if let winner = EnginePick.choose(others.contenders, order: scope.order) {
            result = try finishOther(
                winner, request: request, scope: scope, others: others, claude: none,
                caller: caller, leases: leases, leaseStore: leaseStore, now: now, writer: writer)
        } else {
            var empty = PickResult(
                pickedAt: now, model: request.model ?? "default", label: nil, env: nil, args: nil,
                launchPrefix: nil, launchArgs: nil, unsetEnv: nil, backgroundOnly: false,
                reason: "", candidates: [], dryRun: request.dryRun)
            Self.markEngines(
                &empty, claude: none, scope: scope, others: others,
                claudeNote: refusedClaude.isEmpty ? nil : refusedClaude)
            result = empty
            if !request.dryRun {
                logPick(
                    time: now, model: result.model, label: nil, leaseId: nil, reason: result.reason,
                    writer: writer)
            }
        }
        return result
    }

    /// The answer for a winner of another engine: its recipe from the engine's provider, checked
    /// against the rules for a recipe of another engine, then a lease and a log line. No launch file
    /// is written: that engine's recipe holds no settings file and no credential.
    func finishOther(
        _ winner: EnginePick.Contender, request: PickRequest, scope: EngineScope,
        others: OtherEvaluation, claude: PickDecision, caller: CallerSettings?, leases: [Lease],
        leaseStore: LeaseStore, now: Date, writer: NoFollowWriter
    ) throws -> PickResult {
        guard let spec = registry.spec(for: winner.engine),
            let provider = registry.provider(for: winner.engine),
            let account = try ConfigStore(context: context).loadRequired().active.account(
                winner.label)
        else { throw ToolError("The engine of the chosen account is not available.") }
        var result = PickResult(
            pickedAt: now, model: request.model ?? "default", label: winner.label, env: nil,
            args: nil, launchPrefix: nil, launchArgs: nil, unsetEnv: nil, backgroundOnly: false,
            reason: winner.reason, candidates: [], dryRun: request.dryRun)
        var leaseId: String?
        if !request.dryRun {
            let recipe = try provider.bound(to: context).recipe(for: account, caller: caller)
            try EnginePick.checkRecipe(recipe, spec: spec)
            result.program = recipe.program.rawValue
            result.env = recipe.environment
            result.args = recipe.arguments
            switch request.caller {
            case .typed:
                result.launchPrefix =
                    try EnginePick.homeAssignment(recipe: recipe, spec: spec) + spec.launchPrefix
                result.launchArgs = spec.launchArgs
            case .launcher:
                result.unsetEnv = EnginePick.unsetNames(
                    spec: spec, environment: recipe.environment)
            }
            let id = freshLeaseId(leases)
            leaseId = id
            var held = leases
            held.append(
                Lease(id: id, label: winner.label, model: request.model ?? "default", at: now))
            try leaseStore.save(held)
        }
        Self.markEngines(&result, claude: claude, scope: scope, others: others, winner: winner)
        if !request.dryRun {
            logPick(
                time: now, model: result.model, label: result.label, leaseId: leaseId,
                reason: result.reason, writer: writer)
        }
        return result
    }

    /// Writes the schema 2 fields of an answer: the chosen account's engine and the candidates of
    /// every engine of the scope, in the person's order.
    static func markEngines(
        _ result: inout PickResult, claude: PickDecision, scope: EngineScope,
        others: OtherEvaluation, winner: EnginePick.Contender? = nil, claudeNote: String? = nil
    ) {
        result.schema = PickResult.engineSchema
        if let winner {
            result.engine = winner.engine
        } else if result.label != nil {
            result.engine = Engine.claude
            if !result.dryRun { result.program = Program.claude.rawValue }
        }
        var merged: [CandidateResult] = []
        for engine in scope.order {
            if engine == Engine.claude {
                merged += claude.candidates.map {
                    CandidateResult(
                        label: $0.label, eligible: $0.eligible, reason: $0.reason,
                        engine: Engine.claude)
                }
            } else {
                merged += others.candidates[engine] ?? []
            }
        }
        result.candidates = merged
        // Say so when more than one engine had an account in the running.
        let chosen = winner?.engine ?? result.engine
        if let chosen, others.contenders.count + (claude.chosen == nil ? 0 : 1) > 1 {
            result.reason += " Chosen across engines: \(chosen)."
        }
        if result.label == nil {
            var detail = claudeNote.map { [$0] } ?? []
            detail += others.off.map {
                others.switchedOff.contains($0)
                    ? "Engine \($0) is off: turn it on with `agent-balancer config set antigravity.enabled true`."
                    : "Engine \($0) is off: no account was added."
            }
            detail += scope.order.filter { $0 != Engine.claude }.flatMap { engine in
                (others.candidates[engine] ?? []).map {
                    "\(Display.safe($0.label)): \($0.reason)"
                }
            }
            let tail = Picker.sentences(detail)
            // No other engine refused an account for its use, so the failed check says it all.
            let head =
                claude.unchecked && others.candidates.values.allSatisfy(\.isEmpty)
                ? Picker.noneChecked : "No account has room."
            if result.reason.isEmpty {
                result.reason = tail.isEmpty ? Picker.noAccountConfigured : head + " " + tail
            } else if !tail.isEmpty {
                result.reason += (result.reason.hasSuffix(".") ? " " : ". ") + tail
            }
            result.reason = Display.safe(result.reason, limit: Picker.reasonLimit)
        }
    }
}
