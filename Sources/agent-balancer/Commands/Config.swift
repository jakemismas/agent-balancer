import ArgumentParser
import Core
import Foundation

struct ConfigCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "config", abstract: "Show, check and change the account registry.",
        subcommands: [Show.self, Validate.self, SetMain.self, ClearMain.self, SetField.self])

    struct Show: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "show",
            abstract: "Print the registry. Emails and plan tiers stay hidden by default.")

        @Flag(help: "Show email addresses and plan tiers.") var emails = false

        func run() throws {
            let context = try ToolContext.current()
            let config = try ConfigStore(context: context).loadRequired()
            let fresh = Config(accounts: [])
            print("schemaVersion: \(config.schemaVersion) (default \(fresh.schemaVersion))")
            print(
                "sharedSource: \(Display.safe(config.sharedSource)) (default \(Display.safe(fresh.sharedSource)))"
            )
            print("probe.safeMode: \(config.probe.safeMode) (default \(fresh.probe.safeMode))")
            print(
                "refresh.backgroundMinutes: \(config.refresh.backgroundMinutes) (default \(fresh.refresh.backgroundMinutes))"
            )
            print("menu.showFable: \(config.menu.showFable) (default false)")
            // Printed only while on, so a registry that never turned it on shows what it did.
            if config.antigravity.enabled {
                print("\(AntigravitySettings.enabledKey): true (default false)")
            }
            for line in ConfigCommand.settingLines(config) { print(line) }
            for name in config.tasks.keys.sorted() {
                let engines = (config.tasks[name] ?? []).map { Display.safe($0) }
                print("task.\(Display.safe(name)): \(engines.joined(separator: ", "))")
            }
            for a in config.accounts {
                print("account \(Display.safe(a.label))")
                print("  kind: \(Display.safe(a.kind))")
                print("  role: \(Display.safe(a.role))")
                if emails, let tier = a.expectedPlanTier { print("  plan: \(Display.safe(tier))") }
                if emails,
                    let seen = PlanChange.seen(
                        for: a, in: PlanChange.lastCheck(of: a, context: context))
                {
                    print("  plan at the last sign-in check: \(Display.safe(seen))")
                }
                if emails, let email = a.email { print("  email: \(Display.safe(email))") }
                if let ends = a.endsAt {
                    print("  ends: \(Display.safe(String(describing: ends)))")
                }
                if a.endingSoon == true { print("  ending-soon: true") }
                // The tool detects it for Claude Code only; a value the person set counts in a pick
                // of every engine.
                if a.resolvedEngine == Engine.claude || a.noLimit != nil || a.detectNoLimit == false
                {
                    print("  no-limit: \(NoLimitDetection.summary(of: a, context: context))")
                }
                if let reserve = a.reserve { print("  reserve: \(reserve.summary)") }
                if a.resolvedEngine == Engine.claude {
                    let note = a.fable == nil ? " (default)" : ""
                    print("  \(SetField.fableLaunches): \(a.fableLaunchesAllowed)\(note)")
                }
                if a.freePersonal == true { print("  free-personal: confirmed at add") }
                if let group = a.modelGroup { print("  model-group: \(Display.safe(group))") }
            }
        }
    }

    /// One line for each saved setting the lines of `show` leave out, with its default. They come
    /// from the encoded registry, so a key added later is never forgotten.
    static func settingLines(_ config: Config) -> [String] {
        func sections(_ config: Config) -> [String: [String: Any]]? {
            guard let data = try? JSONEncoder().encode(config) else { return nil }
            let top = (try? BoundedJSON.object(data)) as? [String: Any]
            return top?.compactMapValues { $0 as? [String: Any] }
        }
        func text(_ value: Any?) -> String {
            switch value {
            case let list as [Any]:
                return list.isEmpty ? "none" : list.map { text($0) }.joined(separator: ", ")
            case let number as NSNumber:
                return CFGetTypeID(number) == CFBooleanGetTypeID()
                    ? (number.boolValue ? "true" : "false") : number.stringValue
            case let string as String: return Display.safe(string)
            default: return "none"
            }
        }
        let printed: Set<String> = [
            "probe.safeMode", "refresh.backgroundMinutes", "menu.showFable",
        ]
        guard let saved = sections(config), let defaults = sections(Config(accounts: []))
        else { return [] }
        var lines: [String] = []
        for section in [
            "probe", "refresh", "fable", "picker", LaunchFiles.configKey, "history", "menu",
        ] {
            let values = saved[section] ?? [:]
            for key in values.keys.sorted() where !printed.contains("\(section).\(key)") {
                lines.append(
                    "\(section).\(key): \(text(values[key])) (default \(text(defaults[section]?[key])))"
                )
            }
        }
        return lines
    }

    struct Validate: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "validate", abstract: "Check the registry against the rules.")

        func run() throws {
            let context = try ToolContext.current()
            let config = try ConfigStore(context: context).loadRequired()
            if let problem = ConfigCommand.sharedKeyProblem(config) { throw ToolError(problem) }
            print("Config is valid.")
        }
    }

    /// Accounts that share an `accountKey`. Only `validate` and `doctor` look, because a check
    /// in the loader would stop every command and every pick.
    static func sharedKeyProblem(_ config: Config) -> String? {
        for account in config.accounts {
            let sharing = config.accounts.filter { $0.accountKey == account.accountKey }
            if sharing.count > 1 { return Messages.accountKeyShared(sharing.map(\.label)) }
        }
        return nil
    }

    struct SetMain: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "set-main", abstract: "Make an account the main account.")

        @Argument var label: String

        func run() throws {
            let context = try ToolContext.current()
            try Shared.requireOwnTerminal(context)
            // Under the pick lock, so the role never changes while `remove` checks it and deletes.
            let config = try TokenAccounts.updateConfig(context: context, backup: true) { config in
                guard let index = config.accounts.firstIndex(where: { $0.label == label }) else {
                    throw ToolError(Messages.noAccountLabelled(label))
                }
                guard config.accounts[index].resolvedEngine == Engine.claude else {
                    throw ToolError(Messages.appliesOnlyToClaude("set-main"))
                }
                config.accounts[index].role = Role.main
                if config.accounts[index].reserve == nil {
                    config.accounts[index].reserve = .standard
                }
            }
            let account = config.account(label)
            let reserve = account?.reserve ?? .standard
            let safe = Display.safe(label)
            print("'\(safe)' is the main account. Reserve: \(reserve.summary).")
            if let account, account.resolvedEngine == Engine.claude, account.fable == nil,
                !account.fableLaunchesAllowed
            {
                print(
                    "Fable launches on '\(safe)' are off while it is the main account. To allow them, run `agent-balancer config set \(safe) \(SetField.fableLaunches) true`."
                )
            }
            Shared.rebuildStatus(context)
        }
    }

    struct ClearMain: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "clear-main", abstract: "Take the main role off an account.")

        @Argument var label: String

        func run() throws {
            let context = try ToolContext.current()
            try Shared.requireOwnTerminal(context)
            try TokenAccounts.updateConfig(context: context, backup: true) { config in
                guard let index = config.accounts.firstIndex(where: { $0.label == label }) else {
                    throw ToolError(Messages.noAccountLabelled(label))
                }
                config.accounts[index].role = Role.pool
                config.accounts[index].reserve = nil
            }
            print("'\(Display.safe(label))' is a pool account.")
            Shared.rebuildStatus(context)
        }
    }

    struct SetField: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "set",
            abstract: "Change one field.",
            discussion: """
                config set <label> email|ends|ending-soon|label|no-limit <value>
                config set <label> fable-launches true|false
                config set <label> model-group <name>|none
                config set <label> plan <plan>
                config set refresh.backgroundMinutes <n>
                config set menu.showFable true|false
                config set antigravity.enabled true|false
                config set task.<name> claude,codex
                An account keeps one end marker: `ends <date>` clears ending-soon, `ending-soon true` clears the date, and `ends none` clears both. `no-limit five_hour` says the account's plan has no 5-hour limit; `no-limit none` says it has one, so the tool never guesses otherwise; `no-limit auto`, the default, lets the tool decide from the readings of a pool account.
                `plan <plan>` accepts a changed plan: name the plan of the last sign-in check, which `config show --emails` prints beside the recorded one. The account expects that plan from then on, and its stored reading is deleted, because the old plan gave it.
                `plan none` forgets the recorded plan after a check that read no plan; the next refresh records the plan that it reads.
                `fable-launches true|false` says whether `pick` may give a Claude Code account a Fable launch; with neither, the main account takes none and a pool account may.
                Antigravity is not verified with a real account yet and is off until `antigravity.enabled true`. `model-group <name>` names the model group of an Antigravity account that `pick` judges, and `model-group none` judges the most used group again.
                """)

        @Argument(parsing: .remaining) var words: [String] = []

        func run() throws {
            let started = Date()
            let context = try ToolContext.current()
            try Shared.requireOwnTerminal(context)
            var lines: [String] = []
            var observations = StatusObservations()
            // Under the pick lock like every registry writer, so an add, remove or role change
            // saved at the same moment is kept and a remove never sees a rename half way.
            var changed: TokenAccounts.AccountChange?
            var planLocks: [FileLock] = []
            var putBack: (() -> Bool)?
            // An accepted plan waits for a long check of the account with no lock held, and only
            // briefly under the pick lock, so the button answers in its own time and no launch
            // waits behind it. The order stays the pick lock, then the probe lock.
            let planEnds =
                DispatchTime.now().uptimeNanoseconds
                + UInt64(TokenAccounts.freeProbeLockWaitSeconds * 1e9)
            while changed == nil {
                do {
                    changed = try TokenAccounts.changeAccount(
                        context: context, label: words.first
                    ) { config in
                        let plan = words.count == 3 && words[1] == Self.plan
                        let seen =
                            plan
                            ? config.account(words[0]).flatMap {
                                PlanChange.lastCheck(of: $0, context: context)
                            } : nil
                        lines = try Self.change(words, in: &config, seen: seen)
                        guard plan else { return }
                        // One reading never lowers a stored use, so a reading of the old plan would
                        // judge the new one until a second lower reading or the reset.
                        planLocks = try TokenAccounts.takeProbeLocks(
                            context: context, labels: [words[0]], config: config,
                            wait: TokenAccounts.underPickProbeLockWaitSeconds)
                        putBack = try ReadingStore(context: context).deleteBeforeChange(
                            label: words[0])
                        observations.readingDropped = [words[0]]
                    }
                } catch let error as ToolError
                    where words.count == 3 && words[1] == Self.plan
                    && error.message == TokenAccounts.probeLockBusy(words[0])
                {
                    let now = DispatchTime.now().uptimeNanoseconds
                    guard now < planEnds,
                        try TokenAccounts.probeLockFree(
                            context: context, label: words[0],
                            wait: Double(planEnds - now) / 1e9)
                    else { throw error }
                } catch {
                    // A plan that was not saved leaves its reading where it was.
                    if let putBack, putBack() { observations.readingDropped = [] }
                    if !observations.readingDropped.isEmpty {
                        Shared.rebuildStatus(context, observations: observations)
                    }
                    throw error
                }
            }
            guard let changed else { return }
            for lock in planLocks + changed.probeLocks { lock.release() }
            let config = changed.config
            let signInChanged = changed.signInChanged != nil
            if let label = changed.signInChanged { observations.readingDropped = [label] }
            for line in lines { print(line) }
            // What the check finds is recorded however the command ends, after any plan is saved.
            defer { Shared.rebuildStatus(context, observations: observations) }
            // A rename saved with a step left over says so and exits 1.
            if let unfinished = changed.unfinished { throw ToolError(unfinished) }
            // A new email is checked as `status` checks it, since no check of the old one counts, and
            // an accepted plan is checked so that the row no longer shows the change.
            // Another engine's sign-in is its own program's, so Claude Code never checks it.
            if words.count == 3, ["email", Self.plan].contains(words[1]),
                let account = config.account(words[0]),
                account.resolvedEngine == Engine.claude,
                let handler = AccountKinds.handler(for: account.kind)
            {
                let began = Date()
                // The menu ends this command at 120 seconds: 55 + 20 + 2 + 2 + 30 for the rebuild.
                let end = CommandDeadline.end(
                    context: context, started: started,
                    seconds: CommandDeadline.signInCheckSeconds)
                let check = ChildDeadline.within(until: end) {
                    handler.check(
                        account: account, runner: ProviderSeam.make(context: context).runner,
                        now: began)
                }
                let observation = AuthObservation(check, now: began)
                observations.auth[account.label] = observation
                if let issue = observation.error {
                    print(Shared.line(issue))
                    if words[1] == "email", issue.code == .wrongAccount {
                        print(LoginCommand.wrongEmail(account.label))
                    }
                }
                // The first check that places the new sign-in fixes the plan it is expected to keep.
                if signInChanged, account.expectedPlanTier == nil, observation.seen == .signedIn,
                    let tier = check.planTier
                {
                    try Shared.recordExpectedTiers(
                        context: context, tiers: [account.label: (tier, check.emailDigest)])
                }
            }
        }

        static let taskPrefix = "task."
        static let fableLaunches = "fable-launches"
        static let plan = "plan"

        /// `task.<name> claude,codex`: the engines a task may use, in the person's order. `none`
        /// takes the task back.
        static func setTask(_ words: [String], in config: inout Config) throws -> [String] {
            let name = String(words[0].dropFirst(taskPrefix.count))
            guard ConfigValidator.isValidEngineName(name) else {
                throw ToolError(
                    "A task name is 1 to 32 lowercase letters, digits or hyphens, starting with a letter."
                )
            }
            if words[1] == "none" {
                config.tasks[name] = nil
                return ["Task '\(name)' is removed."]
            }
            let engines = words[1].split(separator: ",", omittingEmptySubsequences: false)
                .map(String.init)
            // While Antigravity is off, no task may list it.
            if engines.contains(Engine.antigravity), !config.antigravity.enabled {
                throw ToolError(Messages.antigravityOff)
            }
            let known = EngineRegistry.standard.names
            guard (1...ConfigValidator.maxEnginesPerTask).contains(engines.count),
                Set(engines).count == engines.count, engines.allSatisfy({ known.contains($0) })
            else {
                throw ToolError(
                    "A task lists one or more different engines from \(known.joined(separator: ", ")), separated by commas."
                )
            }
            config.tasks[name] = engines
            return ["Task '\(name)' uses \(engines.joined(separator: ", "))."]
        }

        /// Applies one change to `config` and returns the lines to print. `seen` is what the last
        /// checks of the account recorded, for a change of its plan.
        static func change(
            _ words: [String], in config: inout Config, seen: CurrentEntry? = nil
        ) throws -> [String] {
            if words.count == 2, words[0] == "refresh.backgroundMinutes" {
                guard let minutes = Int(words[1]), (1...ConfigLimits.spanMinutes).contains(minutes)
                else {
                    throw ToolError(
                        "refresh.backgroundMinutes must be a whole number from 1 to \(ConfigLimits.spanMinutes)."
                    )
                }
                config.refresh.backgroundMinutes = minutes
                return ["refresh.backgroundMinutes is \(minutes)."]
            }
            if words.count == 2, words[0] == MenuSettings.showFableKey {
                guard words[1] == "true" || words[1] == "false" else {
                    throw ToolError("menu.showFable must be true or false.")
                }
                config.menu.showFable = words[1] == "true"
                return ["menu.showFable is \(words[1])."]
            }
            if words.count == 2, words[0] == AntigravitySettings.enabledKey {
                guard words[1] == "true" || words[1] == "false" else {
                    throw ToolError("\(AntigravitySettings.enabledKey) must be true or false.")
                }
                config.antigravity.enabled = words[1] == "true"
                return [
                    "\(AntigravitySettings.enabledKey) is \(words[1]).",
                    config.antigravity.enabled
                        ? "Antigravity is on. It is not verified with a real account yet, and it waits for a tested agy version; once one is recorded, it is read only when you ask."
                        : "Antigravity is off: nothing reads, shows or picks it, and its account stays in the registry.",
                ]
            }
            if words.count == 2, words[0].hasPrefix(Self.taskPrefix) {
                return try setTask(words, in: &config)
            }
            let globalKeys = [
                "refresh.backgroundMinutes", MenuSettings.showFableKey,
                AntigravitySettings.enabledKey,
            ]
            guard words.count == 3, !globalKeys.contains(words[0]) else {
                throw ToolError(
                    "Usage: config set <label> email|ends|ending-soon|label|no-limit <value>, or config set <label> fable-launches true|false, or config set <label> model-group <name>|none, or config set <label> plan <plan>, or config set refresh.backgroundMinutes <n>, or config set menu.showFable true|false, or config set antigravity.enabled true|false, or config set task.<name> claude,codex."
                )
            }
            let label = words[0]
            let field = words[1]
            let value = words[2]
            guard let index = config.accounts.firstIndex(where: { $0.label == label }) else {
                throw ToolError(Messages.noAccountLabelled(label))
            }
            var account = config.accounts[index]
            var cleared: String?
            var forgotten: String?
            switch field {
            case "email":
                try AddCommand.requireUsableEmail(
                    value, in: config, forLabel: label, engine: account.resolvedEngine)
                let old = account
                account.email = value
                // A plan recorded for the old sign-in says nothing about the new one.
                if TokenAccounts.changesSignIn(from: old, to: account) {
                    account.expectedPlanTier = nil
                    if account.noLimit != nil || account.detectNoLimit != nil {
                        forgotten = "no-limit"
                    }
                    account.noLimit = nil
                    account.detectNoLimit = nil
                }
            case "ends":
                if value != "none" {
                    guard ConfigValidator.isTodayOrLater(value) else {
                        throw ToolError(
                            "ends must be YYYY-MM-DD, today or later, or none.")
                    }
                }
                if account.endingSoon == true { cleared = "ending-soon" }
                account.endsAt = value == "none" ? nil : value
                account.endingSoon = nil
            case "ending-soon":
                guard value == "true" || value == "false" else {
                    throw ToolError("ending-soon must be true or false.")
                }
                if value == "true" {
                    if account.endsAt != nil { cleared = "ends" }
                    account.endsAt = nil
                    account.endingSoon = true
                } else {
                    account.endingSoon = nil
                }
            case "label":
                // A token account's files carry its label, so a rename would strand the token.
                guard account.kind != Kind.token else {
                    throw ToolError(
                        "A token account cannot be renamed. Run `agent-balancer remove \(Display.safe(label))`, then `agent-balancer add \(Display.typed(value))` and `agent-balancer login \(Display.typed(value))`."
                    )
                }
                // A rename would leave the folder, with its sign-in and links, under the old name.
                guard account.kind != Kind.folder else {
                    throw ToolError(
                        "A folder account cannot be renamed: its folder is named for the label. Nothing was changed."
                    )
                }
                guard ConfigValidator.isValidLabel(value) else {
                    throw ToolError(
                        "Label '\(Display.typed(value))' is not valid. Use 1 to 32 lowercase letters, digits or hyphens, starting with a letter or digit."
                    )
                }
                guard config.account(value) == nil || value == label else {
                    throw ToolError("Label '\(Display.typed(value))' is already used.")
                }
                account.label = value
            case "model-group":
                guard account.resolvedEngine == Engine.antigravity else {
                    throw ToolError("model-group is for an Antigravity account.")
                }
                if value == "none" {
                    account.modelGroup = nil
                } else {
                    guard AntigravityShape.isGroupName(value) else {
                        throw ToolError(
                            "A model group is 1 to 48 letters, digits, spaces or . _ ( ) + / -, starting with a letter or digit, with no run of more than 16 letters, digits and underscores, or none."
                        )
                    }
                    account.modelGroup = value
                }
            case Self.fableLaunches:
                guard account.resolvedEngine == Engine.claude else {
                    throw ToolError("fable-launches applies only to Claude Code accounts.")
                }
                guard value == "true" || value == "false" else {
                    throw ToolError("fable-launches must be true or false.")
                }
                account.fable = AccountFable(allowLaunches: value == "true")
            case Self.plan:
                if value == "none" {
                    try PlanChange.requireNotRead(for: account, in: seen)
                    account.expectedPlanTier = nil
                } else {
                    try PlanChange.requireSeen(value, for: account, in: seen)
                    account.expectedPlanTier = value
                }
            case "no-limit":
                // `none` is a key of its own, because the released 1.5.0 refuses an empty list.
                if value == "auto" {
                    account.noLimit = nil
                    account.detectNoLimit = nil
                } else if value == "none" {
                    account.noLimit = nil
                    account.detectNoLimit = false
                } else if WindowName.mayHaveNoLimit.contains(value) {
                    account.noLimit = [value]
                    account.detectNoLimit = nil
                } else {
                    let names = WindowName.mayHaveNoLimit.sorted().joined(separator: ", ")
                    throw ToolError("no-limit must be \(names), none or auto.")
                }
            default:
                throw ToolError(
                    "Unknown field '\(Display.typed(field))'. Use email, ends, ending-soon, label, no-limit or fable-launches. An Antigravity account also takes model-group. An account whose plan changed also takes plan."
                )
            }
            config.accounts[index] = account
            var lines = ["Updated \(field) for '\(Display.safe(label))'."]
            if field == Self.plan {
                lines.append("Run `agent-balancer refresh` to read the account again.")
            }
            if let cleared {
                lines.append("Also cleared \(cleared): an account keeps one end marker.")
            }
            if let forgotten {
                let after =
                    account.role == Role.main
                    ? "The main account keeps its 5-hour guard."
                    : "The tool decides it again from the readings of the new one."
                lines.append(
                    "Also cleared \(forgotten): it was set for the old sign-in. \(after)")
            }
            if field == Self.plan, account.noLimit != nil || account.detectNoLimit != nil {
                let safe = Display.safe(label)
                let command = "agent-balancer config set \(safe) no-limit"
                let main = account.role == Role.main
                if account.noLimit != nil {
                    lines.append(
                        main
                            ? "no-limit is still set for '\(safe)'. If the new plan has a 5-hour limit, run `\(command) auto` to bring the guard back. A main account with this setting has no 5-hour guard."
                            : "no-limit is still set for '\(safe)'. If the new plan has a 5-hour limit, run `\(command) none`, or `no-limit auto` to let the tool decide from the readings."
                    )
                } else {
                    lines.append(
                        main
                            ? "no-limit is still none for '\(safe)'. If the new plan has no 5-hour limit, run `\(command) auto` to bring back the advice. A main account keeps its 5-hour guard."
                            : "no-limit is still none for '\(safe)'. If the new plan has no 5-hour limit, run `\(command) auto` to let the tool decide from the readings."
                    )
                }
            }
            return lines
        }
    }
}
