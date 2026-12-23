import ArgumentParser
import Core
import Foundation

struct StatusCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "status",
        abstract: "Show every account's state, usage, sessions and the next launch.")

    @Flag(name: .long, help: "Print the status document as JSON.")
    var json = false

    @Flag(name: .long, help: "Rebuild from saved readings and start no child process.")
    var cached = false

    @Flag(
        name: .long,
        help:
            "Print one line from the saved status alone, for a status line. Start no child process and write nothing."
    )
    var line = false

    /// True only when `config.json` is absent: a damaged one is not a missing setup.
    private static func setupHasNotRun(_ context: ToolContext) -> Bool {
        do { return try ConfigStore(context: context).load() == nil } catch { return false }
    }

    func run() throws {
        if line {
            guard !json && !cached else {
                throw ToolError("Use --line on its own: it prints one line from the saved status.")
            }
            // A status line runs after every reply, so this form reads the saved status only.
            let context = try ToolContext.current()
            let saved = StatusReader(context: context).load()
            // After an uninstall no status is saved either, and `status` says setup has not run.
            if case .missing = saved, Self.setupHasNotRun(context) {
                throw ToolError(Messages.notSetUp)
            }
            print(try OneLineStatus.text(saved, now: Date()))
            return
        }
        let context = try ToolContext.current()
        // One function prints these bytes here; the MCP status tool derives its answer from them.
        if cached && json {
            print(try StatusBuilder.cachedText(context: context))
            return
        }
        let config = try ConfigStore(context: context).loadRequired()
        var observations = StatusObservations()
        if !cached {
            // Only a login or folder account is checked, with `auth status`. A status never probes
            // and never runs a command for a token account.
            let runner = ProviderSeam.make(context: context).runner
            for account in config.claudeOnly.accounts
            where Kind.signInChecked.contains(account.kind) {
                guard let handler = AccountKinds.handler(for: account.kind) else { continue }
                let began = Date()
                let check = handler.check(account: account, runner: runner, now: began)
                observations.auth[account.label] = AuthObservation(check, now: began)
            }
        }
        let document = try StatusBuilder.requiredDocument(
            context: context, observations: observations)
        if json {
            print(try StatusBuilder.text(of: document))
        } else {
            Self.printTable(document)
            if StatusBuilder.tokenRejectionsUnreadable(context: context) {
                print("Error: " + Messages.tokenRejectionsUnreadable)
            }
        }
    }

    static func time(_ date: Date?, now: Date? = nil) -> String {
        guard let date else { return "-" }
        if let now, MenuFormat.isSevenDaysOn(date, now: now) {
            return TimeFormat.string(date, "MMM d", in: TimeFormat.system)
        }
        return TimeFormat.weekdayClock(date, in: TimeFormat.system)
    }

    static func percent(_ window: WindowStatus?) -> String {
        guard let used = window?.usedPercent else { return "n/a" }
        return Display.percent1(used)
    }

    /// One row for each account of an engine other than `claude`, after the rows of `claude`.
    static func printEngines(_ document: StatusDocument) {
        for (engine, entry) in (document.engines ?? [:]).sorted(by: { $0.key < $1.key }) {
            for a in entry.accounts {
                func use(_ name: String) -> String {
                    guard let used = a.windows.first(where: { $0.name == name })?.usedPercent
                    else { return "n/a" }
                    return Display.percent1(used)
                }
                let reset = a.windows.first { $0.name == WindowName.sevenDay }?.resetsAt
                print(
                    "\(Display.safe(a.label)) [\(Display.safe(engine)), \(Display.safe(a.kind))] "
                        + "sign-in \(Display.safe(a.signIn)) week \(use(WindowName.sevenDay)) "
                        + "5h \(use(WindowName.fiveHour)) resets \(time(reset, now: document.generatedAt))"
                )
                // An engine that reports per model group shows the group its row judges.
                if a.modelGroups != nil {
                    let group =
                        a.modelGroup.map { Display.safe($0, limit: 64) }
                        ?? "the one named is not in the last reading"
                    print("  model group: \(group)")
                }
                if a.allowed == false {
                    print("  limited: the vendor says ordinary use is closed")
                }
                if let limited = a.limited {
                    print(
                        "  limited (\(Display.safe(limited.window, limit: 16))) until \(time(limited.resetsAt, now: document.generatedAt))"
                    )
                }
                if let unavailable = a.unavailable {
                    print(
                        "  unavailable \(Display.safe(unavailable.code)): run \(Display.safe(unavailable.command, limit: 100))"
                    )
                }
            }
        }
    }

    static func printTable(_ document: StatusDocument) {
        if let banner = document.banner {
            print(Display.safe(banner.text, limit: Shared.issueLimit))
        }
        if document.accounts.isEmpty && (document.engines ?? [:]).isEmpty {
            print(Messages.noAccountsSetUp)
        }
        for a in document.accounts {
            let uses = a.inUse.count.map(String.init) ?? "unknown"
            print(
                "\(Display.safe(a.label)) [\(Display.safe(a.kind)), \(Display.safe(a.role))] "
                    + "\(Display.safe(a.state)) week \(percent(a.weekly)) 5h \(percent(a.fiveHour)) "
                    + "resets \(time(a.weekly.resetsAt, now: document.generatedAt)) in use \(uses)")
            if let names = a.noLimit {
                print("  no-limit: \(Display.safe(names.joined(separator: ", ")))")
            }
            if let since = a.noLimitDetectedSince {
                print(
                    "  No 5-hour limit, detected from the readings since \(LoginKind.shortDate(since)). "
                        + "If this plan has one, run: agent-balancer config set \(Display.safe(a.label)) no-limit none"
                )
            }
            if let suggestion = a.fiveHourSuggestion {
                print(
                    "  No five-hour window seen since \(LoginKind.shortDate(suggestion.since)). "
                        + "If this plan has none, run: \(Display.safe(suggestion.command))")
            }
            if let limited = a.limited {
                let end =
                    limited.until.map {
                        MenuFormat.limitEnd(
                            time($0, now: document.generatedAt), until: $0,
                            now: document.generatedAt)
                    } ?? "until -"
                print("  limited (\(Display.safe(limited.window))) \(end)")
            }
            if let error = a.error {
                print(
                    "  error \(Display.safe(error.code)): \(Display.safe(error.text, limit: Shared.issueLimit))"
                )
            }
            for warning in a.warnings {
                print(
                    "  warning \(Display.safe(warning.code)): \(Display.safe(warning.text, limit: Shared.issueLimit))"
                )
            }
        }
        printEngines(document)
        if let label = document.next.all.label {
            print("next: \(Display.safe(label))")
        } else {
            print("next: none")
        }
        if let label = document.next.fable.label {
            print("next for fable: \(Display.safe(label))")
        } else {
            print("next for fable: none")
        }
    }
}
