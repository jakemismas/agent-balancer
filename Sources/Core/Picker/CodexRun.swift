import Foundation

/// `run` for a Codex account: the recipe of `pick` for a person who names the account. Codex has
/// no launch file and no settings, so the run takes a lease and starts the program with no
/// argument and no environment beyond the person's own minus what `ChildEnvironment` strips, and
/// for a folder account `CODEX_HOME` set to its own folder.
extension PickService {
    func codexRunner() -> CodexRunner {
        CodexRunner(context: context, candidates: codexCandidates)
    }

    /// Starts the session `prepareRun` gave for a Codex account: a folder account in its own
    /// folder and never without it, a login account in Codex's default folder. Returns the exit
    /// status, or 128 plus the signal number.
    public func launchCodex(_ launch: RunLaunch) throws -> Int32 {
        guard launch.kind != Kind.folder else {
            guard let home = launch.configDir else {
                throw ToolError(
                    "No folder was given for '\(Display.safe(launch.label, limit: 32))', so Codex was not started."
                )
            }
            return try codexRunner().launchAttached(home: home)
        }
        return try codexRunner().launchAttached()
    }

    func prepareCodexRun(account: Account, config: Config, printOnly: Bool) throws -> RunLaunch {
        let label = account.label
        guard let spec = registry.spec(for: Engine.codex),
            let provider = registry.provider(for: Engine.codex)?.bound(to: context)
        else { throw ToolError("The engine of this account is not available.") }
        guard account.kind == Kind.login || account.kind == Kind.folder else {
            throw ToolError("A Codex account must be a login or folder account.")
        }
        // The person's shell holds what a typed line cannot remove.
        if printOnly,
            let name = ChildEnvironment.typedRefusedNames(for: spec).first(where: {
                context.ambient[$0] != nil
            })
        {
            throw ToolError(
                "\(name) is set in this shell and changes what Codex reads, so no line is given. Run `agent-balancer run \(label)` without --print-command."
            )
        }
        _ = try codexRunner().locate()
        let recipe = try provider.recipe(for: account, caller: nil)
        try EnginePick.checkRecipe(recipe, spec: spec)
        let assignment = printOnly ? try EnginePick.homeAssignment(recipe: recipe, spec: spec) : ""

        let writer = NoFollowWriter(root: context.dataRoot)
        let lock = try PickLock.take(
            context: context, wait: lockWaitSeconds,
            busy: "Another pick is running. Try again in a moment.")
        defer { lock.release() }
        let now = clock()
        guard Refresher.registryStillHolds(account, context: context) else {
            throw ToolError(
                "The account labelled '\(Display.safe(label, limit: 32))' changed while this run waited, so nothing was started. Try again."
            )
        }
        let leaseStore = LeaseStore(context: context)
        var leases = try leaseStore.current(now: now, leaseMinutes: config.picker.leaseMinutes)
        let id = freshLeaseId(leases)
        leases.append(Lease(id: id, label: label, model: "default", at: now))
        try leaseStore.save(leases)
        logPick(
            time: now, model: "default", label: label, leaseId: id, reason: "run by name",
            writer: writer)
        lock.release()
        StatusBuilder.rebuildQuietly(context: context)

        let line =
            printOnly
            ? assignment
                + [spec.launchPrefix, recipe.program.rawValue, spec.launchArgs].filter {
                    !$0.isEmpty
                }
                .joined(separator: " ")
            : ""
        // The launch uses the folder the recipe set, and a login account none.
        let home = spec.homeVariable.flatMap { recipe.environment[$0] }.map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
        return RunLaunch(
            label: label, program: recipe.program, kind: account.kind, leaseId: id,
            arguments: recipe.arguments, line: line, configDir: home)
    }

    /// After a Codex session ends: reads the account's usage again and, when the reading says
    /// limited, records the hit. Returns the line to show, or nil when nothing is limited or the
    /// read failed. A failed read changes nothing but the stored reading, as `refresh` does.
    public func afterCodexRun(label: String) -> String? {
        guard let config = try? ConfigStore(context: context).loadRequired(),
            let account = config.account(label), account.resolvedEngine == Engine.codex
        else { return nil }
        var reader = CodexReader(
            context: context, config: config, store: nil, candidates: codexCandidates)
        reader.clock = clock
        guard case .read(let reading) = reader.refresh(account: account, force: true).status else {
            return nil
        }
        let now = clock()
        let limit = CodexLimit.judge(reading, limitedAtPercent: config.picker.limitedAtPercent)
        CodexLimit.record(account: account, limit: limit, context: context, now: now)
        StatusBuilder.rebuildQuietly(context: context)
        guard let limit else { return nil }
        return
            "'\(Display.safe(label, limit: 32))' is limited until \(Picker.shortTime(limit.resetsAt))."
    }
}
