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
            print("schemaVersion: \(config.schemaVersion)")
            print("sharedSource: \(Display.safe(config.sharedSource))")
            print("probe.safeMode: \(config.probe.safeMode)")
            print("refresh.backgroundMinutes: \(config.refresh.backgroundMinutes)")
            print("menu.showFable: \(config.menu.showFable) (default false)")
            // Printed only while on, so a registry that never turned it on shows what it did.
            if config.antigravity.enabled {
                print("\(AntigravitySettings.enabledKey): true (default false)")
            }
            for name in config.tasks.keys.sorted() {
                let engines = (config.tasks[name] ?? []).map { Display.safe($0) }
                print("task.\(Display.safe(name)): \(engines.joined(separator: ", "))")
            }
            for a in config.accounts {
                print("account \(Display.safe(a.label))")
                print("  kind: \(Display.safe(a.kind))")
                print("  role: \(Display.safe(a.role))")
                if emails, let tier = a.expectedPlanTier { print("  plan: \(Display.safe(tier))") }
                if emails, let email = a.email { print("  email: \(Display.safe(email))") }
                if let ends = a.endsAt {
                    print("  ends: \(Display.safe(String(describing: ends)))")
                }
                if a.endingSoon == true { print("  ending-soon: true") }
                if let names = a.noLimit {
                    print("  no-limit: \(Display.safe(names.joined(separator: ", ")))")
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

    struct Validate: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "validate", abstract: "Check the registry against the rules.")

        func run() throws {
            let context = try ToolContext.current()
            _ = try ConfigStore(context: context).loadRequired()
            print("Config is valid.")
        }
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
                    throw ToolError("No account is labelled '\(Display.safe(label))'.")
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
                    throw ToolError("No account is labelled '\(Display.safe(label))'.")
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
                config set refresh.backgroundMinutes <n>
                config set menu.showFable true|false
                config set antigravity.enabled true|false
                config set task.<name> claude,codex
                An account keeps one end marker: `ends <date>` clears ending-soon, `ending-soon
                true` clears the date, and `ends none` clears both. `no-limit five_hour` says the
                account's plan has no 5-hour limit; `no-limit none` takes it back.
                `fable-launches true|false` says whether `pick` may give a Claude Code account a
                Fable launch; with neither, the main account takes none and a pool account may.
                Antigravity is not verified with a real account yet and is off until
                `antigravity.enabled true`. `model-group <name>` names the model group of an
                Antigravity account that `pick` judges, and `model-group none` judges the most used
                group again.
                """)

        @Argument(parsing: .remaining) var words: [String] = []

        func run() throws {
            let context = try ToolContext.current()
            try Shared.requireOwnTerminal(context)
            var lines: [String] = []
            var observations = StatusObservations()
            // Under the pick lock like every registry writer, so an add, remove or role change
            // saved at the same moment is kept and a remove never sees a rename half way.
            let changed = try TokenAccounts.changeAccount(context: context, label: words.first) {
                config in
                lines = try Self.change(words, in: &config)
            }
            for lock in changed.probeLocks { lock.release() }
            let config = changed.config
            let signInChanged = changed.signInChanged != nil
            if let label = changed.signInChanged { observations.readingDropped = [label] }
            for line in lines { print(line) }
            // What the check finds is recorded however the command ends, after any plan is saved.
            defer { Shared.rebuildStatus(context, observations: observations) }
            // A rename saved with a step left over says so and exits 1.
            if let unfinished = changed.unfinished { throw ToolError(unfinished) }
            // A new email is checked as `status` checks it, since no check of the old one counts.
            // Another engine's sign-in is its own program's, so Claude Code never checks it.
            if words.count == 3, words[1] == "email", let account = config.account(words[0]),
                account.resolvedEngine == Engine.claude,
                let handler = AccountKinds.handler(for: account.kind)
            {
                let check = handler.check(
                    account: account, runner: ProviderSeam.make(context: context).runner,
                    now: Date())
                let observation = AuthObservation(check)
                observations.auth[account.label] = observation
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

        /// Applies one change to `config` and returns the lines to print.
        static func change(_ words: [String], in config: inout Config) throws -> [String] {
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
                    "Usage: config set <label> email|ends|ending-soon|label|no-limit <value>, or config set <label> fable-launches true|false, or config set <label> model-group <name>|none, or config set refresh.backgroundMinutes <n>, or config set menu.showFable true|false, or config set antigravity.enabled true|false, or config set task.<name> claude,codex."
                )
            }
            let label = words[0]
            let field = words[1]
            let value = words[2]
            guard let index = config.accounts.firstIndex(where: { $0.label == label }) else {
                throw ToolError("No account is labelled '\(Display.safe(label))'.")
            }
            var account = config.accounts[index]
            var cleared: String?
            var forgotten: String?
            switch field {
            case "email":
                guard value.contains("@"), !value.contains(" ") else {
                    throw ToolError("That is not an email address.")
                }
                let old = account
                account.email = value
                // A plan recorded for the old sign-in says nothing about the new one.
                if TokenAccounts.changesSignIn(from: old, to: account) {
                    account.expectedPlanTier = nil
                    if account.noLimit != nil { forgotten = "no-limit" }
                    account.noLimit = nil
                }
            case "ends":
                if value != "none" {
                    guard ConfigValidator.isTodayOrLater(value) else {
                        throw ToolError(
                            "ends must be today or a later date like 2026-12-31, or none.")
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
                        "A token account cannot be renamed. Run `agent-balancer remove \(Display.safe(label))`, then `agent-balancer add \(Display.safe(value))` and `agent-balancer login \(Display.safe(value))`."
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
                        "Label '\(Display.safe(value))' is not valid. Use 1 to 32 lowercase letters, digits or hyphens, starting with a letter or digit."
                    )
                }
                guard config.account(value) == nil || value == label else {
                    throw ToolError("Label '\(Display.safe(value))' is already used.")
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
            case "no-limit":
                if value == "none" {
                    account.noLimit = nil
                } else if WindowName.mayHaveNoLimit.contains(value) {
                    account.noLimit = [value]
                } else {
                    let names = WindowName.mayHaveNoLimit.sorted().joined(separator: ", ")
                    throw ToolError("no-limit must be \(names) or none.")
                }
            default:
                throw ToolError(
                    "Unknown field '\(Display.safe(field))'. Use email, ends, ending-soon, label, no-limit or fable-launches. An Antigravity account also takes model-group."
                )
            }
            config.accounts[index] = account
            var lines = ["Updated \(field) for '\(Display.safe(label))'."]
            if let cleared {
                lines.append("Also cleared \(cleared): an account keeps one end marker.")
            }
            if let forgotten {
                lines.append("Also cleared \(forgotten): it was set for the old sign-in.")
            }
            return lines
        }
    }
}
