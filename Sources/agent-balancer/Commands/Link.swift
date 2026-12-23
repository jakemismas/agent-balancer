import ArgumentParser
import Core
import Foundation

struct LinkCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "link",
        abstract: "Share settings with a folder account, or accept a changed hook set.",
        discussion:
            "`link <label>` lists every link first and makes them only after you type the label back. `link --accept-source-change` re-records the default folder's hooks. With `--dry-run`, each form prints the digest of its plan as the last line. Only the menu app applies a plan with `--plan-digest`, and never inside a Claude Code session; every other caller types the label in a terminal."
    )

    @Flag(
        name: .customLong("accept-source-change"),
        help: "Re-record the hooks of the default folder, which every account shares.")
    var acceptSourceChange = false

    @Flag(name: .long, help: "With --accept-source-change: cover every linked folder account.")
    var all = false

    @Flag(name: .long, help: "Make a broken or changed link right again.")
    var repair = false

    @Flag(
        name: .customLong("dry-run"),
        help: "Print what would change and the digest of that plan. Ask for nothing.")
    var dryRun = false

    @Option(
        name: .customLong("plan-digest"),
        help:
            "Apply the plan a dry run showed, only while it still has this digest. Only the menu app needs no typed answer; a terminal still asks."
    )
    var planDigest: String?

    @Argument(help: "The label of a folder account.")
    var label: String?

    func run() throws {
        let context = try ToolContext.current()
        // A digest counts only from the menu app, with no chat program above the tool.
        var quiet = false
        if let planDigest {
            guard !dryRun else { throw ToolError(Messages.digestWithDryRun) }
            quiet = try Shared.requirePerson(context) == .app
            try LinkConsent.requireShape(planDigest)
        } else {
            try Shared.requireOwnTerminal(context)
        }
        if acceptSourceChange {
            guard !repair else {
                throw ToolError("--repair does not go with --accept-source-change.")
            }
            try acceptHooks(context, quiet: quiet)
            return
        }
        guard !all else { throw ToolError("--all goes with --accept-source-change.") }
        guard let label else {
            throw ToolError("Name a folder account: `agent-balancer link <label>`.")
        }
        try linkFolder(context, label: label, quiet: quiet)
    }

    /// What the menu app is told when something it did not see happened: every refusal before the
    /// change is the one text, and the list opened again says why.
    private func early<T>(_ quiet: Bool, _ body: () throws -> T) throws -> T {
        guard quiet else { return try body() }
        do { return try body() } catch is ToolError { throw ToolError(Messages.listChanged) }
    }

    private func refusal(_ text: String, quiet: Bool) -> ToolError {
        ToolError(quiet ? Messages.listChanged : text)
    }

    // MARK: Folder links

    private func linkFolder(_ context: ToolContext, label: String, quiet: Bool) throws {
        let config = try early(quiet) { try ConfigStore(context: context).loadRequired() }
        let plan = try early(quiet) {
            try Linker.plan(context: context, config: config, label: label, repair: repair)
        }
        func say(_ text: String) { if !quiet { print(text) } }
        say("Account folder: \(context.display(plan.folder))")
        for item in plan.items {
            let target = item.target.map { context.display(URL(fileURLWithPath: $0)) } ?? "-"
            let resolved =
                item.sourceIsLink ? " (the source is a link, resolved to its real target)" : ""
            say(
                "  \(item.name): \(Self.describe(item.action)); target \(target)\(resolved); now: \(item.destination)"
            )
        }
        if let rules = plan.rules {
            let target = rules.target.map { context.display(URL(fileURLWithPath: $0)) } ?? "-"
            say(
                "  \(rules.name): \(Self.describeRules(rules)); target \(target); now: \(rules.destination)"
            )
        }
        let conflicts = plan.conflicts
        if !conflicts.isEmpty {
            for text in conflicts {
                say("Refused: \(Display.safe(text, limit: Shared.issueLimit))")
            }
            throw refusal("Nothing was changed.", quiet: quiet)
        }
        // A listed link whose source is gone is not in place, and only `--repair` lists it no more.
        let brokenAfter = plan.skippedListed.isEmpty ? nil : ToolError(Messages.linkBroken(label))
        guard plan.changesAnything || !HookRecord(context: context).isLinked(label) else {
            if let brokenAfter { throw refusal(brokenAfter.message, quiet: quiet) }
            // A digest stood for a change, so a plan with none is another plan.
            if quiet { throw ToolError(Messages.listChanged) }
            print(
                plan.skippedCount == 0
                    ? "Nothing to change: every link is in place."
                    : "Nothing to change: every link is in place except the \(plan.skippedCount) skipped above."
            )
            return
        }

        // The verdict a reader saved is used, so this command never opens the default folder's
        // settings. A missing or stale verdict sends the person to a command that reads them.
        let seen = plan.verdict
        if let issue = seen.issue {
            // Recording the hooks again cannot switch them back on, so no command is named.
            if seen.hooksOff != nil { throw refusal(issue, quiet: quiet) }
            switch issue {
            case Messages.settingsChanged:
                throw refusal(
                    "The hooks of the default folder changed since they were recorded. Run `agent-balancer link --accept-source-change --all` first.",
                    quiet: quiet)
            case Messages.hookRecordMissing:
                throw refusal(
                    "No hook record exists for the default folder. Run `agent-balancer link --accept-source-change` first, so the hooks are recorded after you review them.",
                    quiet: quiet)
            case Messages.settingsNotChecked:
                throw refusal(Messages.settingsNotChecked, quiet: quiet)
            default:
                // A file that cannot be used has its own cause and fix, which `doctor` would only repeat.
                throw refusal(issue, quiet: quiet)
            }
        }
        // The digest covers these hooks, so the list names every one, by event, matcher and a
        // short hash, never by its command.
        say("Hook entries in the default folder's settings: \(seen.hooks.count)")
        for entry in seen.hooks { say("  \(entry.summary)") }
        if dryRun {
            print("Dry run: nothing was changed.")
            if let brokenAfter { throw brokenAfter }
            guard let account = config.account(label) else { return }
            let digest = try LinkConsent.digest(of: plan, account: account, context: context)
            print(LinkConsent.digestPrefix + digest)
            return
        }
        if quiet, brokenAfter != nil { throw ToolError(Messages.listChanged) }
        if !quiet {
            try Shared.requireTerminal()
            guard Shared.ask("Type the label (\(label)) to make these changes: ") == label else {
                throw ToolError("Not confirmed. Nothing was changed.")
            }
        }
        let applied = try Linker.apply(
            context: context, plan: plan,
            replanning: planDigest.map {
                LinkConsent.replanner(
                    context: context, label: label, repair: repair, digest: $0)
            })
        print(
            "Linked '\(Display.safe(label, limit: 32))': \(applied.created) made, \(applied.replaced) replaced, \(applied.dropped) removed, \(applied.present) already in place, \(applied.skipped) skipped."
        )
        var observations = StatusObservations(
            settings: SettingsObservation(issue: nil, carriesKey: seen.carriesKey))
        // The folder's sign-in is checked as `status` checks it, so the window reads what the
        // folder holds before it offers Sign in.
        if let account = try? ConfigStore(context: context).loadRequired().account(label),
            account.kind == Kind.folder, let handler = AccountKinds.handler(for: account.kind)
        {
            let began = Date()
            let check = handler.check(
                account: account, runner: ProviderSeam.make(context: context).runner, now: began)
            observations.auth[label] = AuthObservation(check, now: began)
        }
        Shared.rebuildStatus(context, observations: observations)
        if let brokenAfter { throw brokenAfter }
    }

    /// The rules line says why nothing is made when the account keeps its own `rules` or the
    /// source cannot be checked, and never that no source exists while one does.
    private static func describeRules(_ item: LinkPlan.Item) -> String {
        guard item.action == .skipMissing else { return describe(item.action) }
        if item.sourceUnchecked { return "left as it is, its source cannot be checked" }
        if item.sourceUnusable { return "left as it is, its source cannot be used" }
        if item.target != nil { return "skipped, the account has its own rules" }
        return describe(item.action)
    }

    private static func describe(_ action: LinkPlan.Action) -> String {
        switch action {
        case .create: return "make the link"
        case .present: return "already linked"
        case .replace: return "replace the link"
        case .drop: return "remove the link, its source is gone"
        case .skipMissing: return "skipped, no source exists"
        case .conflict(let text): return "refused, \(Display.safe(text, limit: 200))"
        }
    }

    // MARK: Hook record

    private func acceptHooks(_ context: ToolContext, quiet: Bool) throws {
        func say(_ text: String) { if !quiet { print(text) } }
        let config = try early(quiet) { try ConfigStore(context: context).loadRequired() }
        let hooks = HookRecord(context: context)
        if let label {
            guard let account = config.account(label), account.kind == Kind.folder,
                hooks.isLinked(label)
            else {
                throw refusal(
                    "'\(Display.typed(label, limit: 32))' is not a linked folder account. With no label, the default folder's record is accepted.",
                    quiet: quiet)
            }
        }
        let facts = try early(quiet) { try hooks.readSettings() }
        let seenRecord = hooks.snapshot()
        let diff = hooks.diff(current: facts)
        if let diff {
            say("Hook entries added: \(diff.added.count)")
            for entry in diff.added { say("  + \(entry.summary)") }
            say("Hook entries removed: \(diff.removed.count)")
            for entry in diff.removed { say("  - \(entry.summary)") }
        } else {
            say("No hook record exists. Current hook entries: \(facts.hooks.count)")
            for entry in facts.hooks { say("  + \(entry.summary)") }
        }
        say("disableAllHooks: \(facts.disableAllHooks ? "present" : "not present")")
        if !facts.hooksOffEnvNames.isEmpty {
            let names = facts.hooksOffEnvNames.map(ProtectedEnv.displayName)
            say("env names that may switch hooks off: \(names.joined(separator: ", "))")
        }
        let covered = LinkConsent.covered(context: context, config: config)
        // The digest covers these accounts, so a dry run always names them.
        if all || label != nil || dryRun {
            let names = covered.map { Display.safe($0.label, limit: 32) }
            say(
                "Linked folder accounts that share this record: \(names.isEmpty ? "none" : names.joined(separator: ", "))"
            )
        }
        // A record taken now keeps hooks off, so the status would stay changed after every run.
        if let cause = facts.hooksOffCause {
            throw refusal(hooks.hooksOffText(cause), quiet: quiet)
        }
        if let diff, diff.isEmpty {
            // A digest stood for a change, so a record that matches is another plan.
            if quiet { throw ToolError(Messages.listChanged) }
            print("Nothing to accept: the hooks match the record.")
            // The status shows the settings as read now, so a setting removed since a pick clears.
            // A dry run writes nothing but the saved check.
            if !dryRun {
                Shared.rebuildStatus(
                    context, observations: StatusObservations(settings: hooks.observation(facts)))
            }
            return
        }
        if dryRun {
            print("Dry run: nothing was changed.")
            let digest = try LinkConsent.digest(
                accepting: facts, replacing: seenRecord, label: label, all: all, covering: covered)
            print(LinkConsent.digestPrefix + digest)
            return
        }
        if !quiet {
            try Shared.requireTerminal()
            guard Shared.ask("Type accept to record these hooks: ") == "accept" else {
                throw ToolError("Not accepted. The record is unchanged.")
            }
            // What is recorded must still be what the person was shown.
            guard try hooks.readSettings() == facts else {
                throw ToolError(
                    "The default folder's settings changed after you were shown them, so nothing was recorded. Run `agent-balancer link --accept-source-change` again."
                )
            }
        }
        // The menu app has no record to compare: the digest covers it, and is checked under the lock.
        try hooks.record(
            facts, ifRecordIs: quiet ? nil : seenRecord,
            confirming: planDigest.map {
                LinkConsent.acceptCheck(context: context, label: label, all: all, digest: $0)
            })
        print("Recorded \(facts.hooks.count) hook entries.")
        Shared.rebuildStatus(
            context,
            observations: StatusObservations(
                settings: SettingsObservation(issue: nil, carriesKey: facts.carriesKey)))
    }
}
