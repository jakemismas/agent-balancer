import Foundation
import Testing

@testable import Core

/// The Codex recipe, its child commands, the environment a launch gets and `run` for a Codex
/// account. No test starts a real `codex`: every lookup is limited to the temporary home.
@Suite struct CodexRecipeTests {
    static let planted = [
        "CLAUDE_CONFIG_DIR", "CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY", "GEMINI_API_KEY",
        "GOOGLE_API_KEY", "XAI_API_KEY",
    ]

    func account(_ label: String = "cx", kind: String = Kind.login) -> Account {
        var account = Account(label: label, kind: kind, role: Role.pool)
        account.engine = Engine.codex
        return account
    }

    // MARK: the recipe

    @Test func theRecipeIsTheProgramAloneAndUnsetsTheHomesAndTheCodexKeysOnly() throws {
        let recipe = try CodexProvider().recipe(for: account(), caller: nil)
        #expect(recipe.program == .codex)
        #expect(recipe.arguments.isEmpty)
        #expect(!recipe.arguments.contains("--settings"))
        // The default home needs no variable, so no name is set at all.
        #expect(recipe.environment.isEmpty)
        #expect(
            recipe.unsetNames == [
                "CLAUDE_CONFIG_DIR", "CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY",
            ])
        // Another vendor's key cannot choose the Codex account, so a launcher keeps it.
        for name in ["GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY"] {
            #expect(!recipe.unsetNames.contains(name), "\(name)")
        }
        try EnginePick.checkRecipe(recipe, spec: EngineTable.codex)
    }

    @Test func aTokenAccountHasNoCodexRecipeAndAFolderAccountNeedsItsDataFolder() {
        #expect(throws: ToolError.self) {
            try CodexProvider().recipe(for: account(kind: Kind.token), caller: nil)
        }
        // Without the data folder the account's own folder cannot be named, so no recipe.
        #expect(throws: ToolError.self) {
            try CodexProvider().recipe(for: account(kind: Kind.folder), caller: nil)
        }
    }

    @Test func aCodexRecipeThatCarriesASettingsFileOrACredentialIsRefused() {
        let spec = EngineTable.codex
        let good = LaunchRecipe(program: .codex, arguments: [], environment: [:], unsetNames: [])
        #expect(throws: Never.self) { try EnginePick.checkRecipe(good, spec: spec) }
        var withSettings = good
        withSettings.arguments = ["--settings", "/x"]
        var withKey = good
        withKey.environment = ["OPENAI_API_KEY": "x"]
        var withClaudeHome = good
        withClaudeHome.environment = ["CLAUDE_CONFIG_DIR": "/x"]
        var wrongProgram = good
        wrongProgram.program = .claude
        for bad in [withSettings, withKey, withClaudeHome, wrongProgram] {
            #expect(throws: ToolError.self) { try EnginePick.checkRecipe(bad, spec: spec) }
        }
    }

    // MARK: ChildCommand

    @Test func everyCodexChildCommandIsBuiltFromTheTableAndNoAccountField() throws {
        let plain = CodexProvider().readCommand(for: account())
        var odd = account("x-y")
        odd.email = "someone@example.com"
        odd.expectedPlanTier = "pro; rm -rf /"
        odd.endsAt = "2030-01-01"
        let other = CodexProvider().readCommand(for: odd)
        #expect(plain == other)
        guard case .exchange(let program, let arguments, let requests, let id)? = plain else {
            Issue.record("not an exchange")
            return
        }
        #expect(program == .codex)
        #expect(arguments == EngineTable.CodexCommands.appServer)
        #expect(requests == CodexWire.requests && id == CodexWire.rateLimitsID)
        // The other starts of codex are the table's lists, and a launch takes none.
        let table = EngineTable.commands(of: .codex)
        #expect(
            table == [
                "version": ["--version"], "appServer": ["app-server"], "login": ["login"],
                "logout": ["logout"],
            ])
        #expect(try CodexProvider().recipe(for: odd, caller: nil).arguments == [])
    }

    // MARK: the environment of a launch

    @Test func aLaunchGetsNoHomeVariableAndNoCodexKeyWhateverTheCallerHolds() {
        var ambient = [String: String]()
        for name in Self.planted { ambient[name] = "planted" }
        ambient["TERM"] = "xterm"
        ambient[ProtectedEnv.tokenVariable] = "planted"
        ambient["ANTHROPIC_API_KEY"] = "planted"
        let context = ToolContext(home: URL(fileURLWithPath: "/tmp/ab-env-home"), ambient: ambient)
        let env = ChildEnvironment.person(spec: EngineTable.codex, context: context, configDir: nil)
        // Another vendor's keys are not this child's credentials, so they pass.
        #expect(
            Set(env.keys) == [
                "USER", "LOGNAME", "TERM", "GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY",
            ])
    }

    @Test func aHomeVariableIsSetOnlyToAFolderThatIsNotTheDefault() {
        let home = URL(fileURLWithPath: "/tmp/ab-env-home")
        let context = ToolContext(home: home, ambient: ["CODEX_HOME": "/elsewhere"])
        let standard = home.appendingPathComponent(".codex", isDirectory: true)
        let made = home.appendingPathComponent(
            ".agent-balancer/engines/codex/cx", isDirectory: true)
        let name = ["USER": NSUserName(), "LOGNAME": NSUserName()]
        #expect(
            ChildEnvironment.person(spec: EngineTable.codex, context: context, configDir: standard)
                == name)
        let env = ChildEnvironment.person(
            spec: EngineTable.codex, context: context, configDir: made)
        #expect(env == name.merging(["CODEX_HOME": made.path]) { $1 })
    }

    // MARK: Codex reads wait as long as Claude's

    @Test func theCodexReadPolicyIsClaudesAndTheFreshRuleIsTheSameConfigValue() throws {
        #expect(EngineTable.codex.readPolicy == EngineTable.claude.readPolicy)
        for minutes in [5, 15, 30] {
            let w = try CodexReaderTests.World()
            var config = w.config
            config.picker.maxReadingAgeMinutes = minutes
            let start = Date()
            func reader(_ at: Date) -> CodexReader {
                var reader = CodexReader(
                    context: w.context, config: config, store: nil, candidates: w.candidates)
                reader.clock = { at }
                return reader
            }
            _ = reader(start).refresh(account: w.account, force: true)
            let limit = Double(minutes) * 60
            // One second before the limit no program starts; at the limit one does.
            for (offset, fresh) in [(limit - 1, true), (limit, false), (limit + 1, false)] {
                let result = reader(start.addingTimeInterval(offset)).refresh(
                    account: w.account, force: false)
                if case .fresh = result.status {
                    #expect(fresh, "\(minutes) min, offset \(offset)")
                } else {
                    #expect(!fresh, "\(minutes) min, offset \(offset)")
                }
                // The read at the limit stores a newer reading; put the first back.
                _ = reader(start).refresh(account: w.account, force: true)
            }
            // A clock set back by an hour or a day or a zone change never makes it fresh.
            for back in [-3_600.0, -86_400.0] {
                let result = reader(start.addingTimeInterval(back)).refresh(
                    account: w.account, force: false)
                if case .fresh = result.status { Issue.record("fresh after a clock set back") }
                _ = reader(start).refresh(account: w.account, force: true)
            }
        }
    }

    // MARK: run

    func world() throws -> (CodexReaderTests.World, PickService) {
        let w = try CodexReaderTests.World()
        var service = PickService(context: w.context)
        service.codexCandidates = w.candidates
        return (w, service)
    }

    /// The run read the account before the date was saved and got the pick lock after it.
    @Test func anEndDateSavedWhileARunWaitedRefusesItAndNamesTheCommandThatClearsIt() throws {
        let (w, service) = try world()
        var saved = w.config
        saved.accounts[0].endsAt = "2020-01-01"
        try ConfigStore(context: w.context).save(saved)
        let error = #expect(throws: ToolError.self) {
            try service.prepareCodexRun(account: w.account, config: w.config, printOnly: false)
        }
        #expect(
            error?.message
                == "account ended. Run `agent-balancer config set cx ends none` to use it again.")
        #expect(
            try LeaseStore(context: w.context).current(now: Date(), leaseMinutes: 60).isEmpty)
    }

    @Test func aRunTakesALeaseAndNoLaunchFileAndHoldsNoArgument() throws {
        let (w, service) = try world()
        let launch = try service.prepareRun(label: "cx", arguments: [])
        #expect(launch.program == .codex && launch.arguments.isEmpty && launch.configDir == nil)
        #expect(launch.line.isEmpty)
        #expect(
            !FileManager.default.fileExists(atPath: LaunchFiles.rootURL(context: w.context).path))
        let leases = try LeaseStore(context: w.context).current(now: Date(), leaseMinutes: 60)
        #expect(leases.map(\.label) == ["cx"] && leases.first?.id == launch.leaseId)
        // Nothing started: the program was only looked for.
        #expect(w.home.fakeLines("codex-args.log").isEmpty)
        let log = try String(
            contentsOf: w.context.dataRoot.appendingPathComponent("state/picks.log"),
            encoding: .utf8)
        #expect(log.contains(" cx ") && log.contains("run by name"))
    }

    @Test func aRunGivesNoArgumentToCodexNotEvenOnePastTheDoubleDash() throws {
        let (w, service) = try world()
        for arguments in [["--model", "x"], ["login"], ["--config", "a=b"], ["--settings", "x"]] {
            #expect(throws: ToolError.self) {
                try service.prepareRun(label: "cx", arguments: arguments)
            }
            #expect(throws: ToolError.self) {
                try service.chatShellLine(label: "cx", arguments: arguments)
            }
        }
        #expect(try LeaseStore(context: w.context).current(now: Date(), leaseMinutes: 60).isEmpty)
    }

    @Test func aPrintedLineIsTheProgramAlone() throws {
        let (w, service) = try world()
        defer { withExtendedLifetime(w) {} }
        let launch = try service.prepareRun(label: "cx", arguments: [], printOnly: true)
        #expect(launch.line == "codex")
        #expect(try service.chatShellLine(label: "cx", arguments: []) == "agent-balancer run cx")
    }

    @Test(arguments: ["CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY"])
    func aPrintedLineIsRefusedWhileAProtectedNameIsSetInTheShell(name: String) throws {
        let w = try CodexReaderTests.World(ambient: [name: "x"])
        var service = PickService(context: w.context)
        service.codexCandidates = w.candidates
        #expect(throws: ToolError.self) {
            try service.prepareRun(label: "cx", arguments: [], printOnly: true)
        }
        // A start removes the name from the child instead, so it is not refused.
        #expect(throws: Never.self) { try service.prepareRun(label: "cx", arguments: []) }
    }

    /// Claude's home and another vendor's key change nothing Codex reads, so the line is given.
    @Test(arguments: ["CLAUDE_CONFIG_DIR", "GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY"])
    func aPrintedLineIsGivenWhileANameOutsideTheCodexRowIsSet(name: String) throws {
        let w = try CodexReaderTests.World(ambient: [name: "x"])
        var service = PickService(context: w.context)
        service.codexCandidates = w.candidates
        #expect(try service.prepareRun(label: "cx", arguments: [], printOnly: true).line == "codex")
    }

    @Test func aMissingOrRefusedProgramStartsNothingAndLeavesNoLease() throws {
        let w = try CodexReaderTests.World(fake: false)
        var service = PickService(context: w.context)
        service.codexCandidates = w.candidates
        #expect(throws: ToolError.self) { try service.prepareRun(label: "cx", arguments: []) }
        // A program anyone may write is refused too.
        let exe = try FakeEngineTests.fake(.codex, in: w.home.home)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: exe.path)
        #expect(throws: ToolError.self) { try service.prepareRun(label: "cx", arguments: []) }
        #expect(try LeaseStore(context: w.context).current(now: Date(), leaseMinutes: 60).isEmpty)
        #expect(w.home.fakeLines("codex-args.log").isEmpty)
    }

    @Test func aStartThatCouldNotHappenDropsItsLease() throws {
        let (w, service) = try world()
        let launch = try service.prepareRun(label: "cx", arguments: [])
        #expect(service.abandon(launch) == nil)
        #expect(try LeaseStore(context: w.context).current(now: Date(), leaseMinutes: 60).isEmpty)
    }

    @Test func aRunWhileThePickLockIsHeldGivesTheOneBusyTextAndTakesNoLease() throws {
        let (w, base) = try world()
        var service = base
        service.lockWaitSeconds = 0
        let held = try #require(
            try NoFollowWriter(root: w.context.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: Layout.pickLockName, wait: 0))
        defer { held.release() }
        do {
            _ = try service.prepareRun(label: "cx", arguments: [])
            Issue.record("the run started while the lock was held")
        } catch {
            #expect(ToolError.text(of: error) == Messages.pickBusy)
        }
        #expect(try LeaseStore(context: w.context).current(now: Date(), leaseMinutes: 60).isEmpty)
        #expect(w.home.fakeLines("codex-args.log").isEmpty)
    }

    // MARK: the limit check after a run

    func events(_ w: CodexReaderTests.World) throws -> [EventRecord] {
        try EventLog(context: w.context).read().events.filter { $0.label == "cx" }
    }

    @Test func aLimitedReadingAfterARunIsRecordedOnceAndTakenBackWhenItClears() throws {
        let (w, service) = try world()
        try w.stage(allowed: "false")
        let line = service.afterCodexRun(label: "cx")
        #expect(line?.contains("limited until") == true)
        let first = try events(w)
        #expect(first.map(\.type) == [EventType.limited])
        #expect(first.first?.accountKey == w.account.accountKey)
        // A second read that says limited again adds nothing.
        _ = service.afterCodexRun(label: "cx")
        #expect(try events(w).count == 1)
        // Ordinary use open again ends the limit.
        try w.stage(allowed: "true")
        #expect(service.afterCodexRun(label: "cx") == nil)
        #expect(try events(w).map(\.type) == [EventType.limited, EventType.limitCleared])
    }

    @Test func aWindowAtTheLimitCountsAndOneStepBelowDoesNot() throws {
        let (w, service) = try world()
        let limit = w.config.picker.limitedAtPercent
        for (percent, limited) in [(limit - 1, false), (limit, true)] {
            let at = Int(Date().timeIntervalSince1970)
            try w.stage(
                limits: CodexReplies.limits([
                    CodexReplies.window(10, minutes: 300, reset: at + 10_000),
                    CodexReplies.window(percent, minutes: 10080, reset: at + 400_000),
                ]))
            #expect((service.afterCodexRun(label: "cx") != nil) == limited, "\(percent)")
        }
    }

    @Test func aReadThatFailsRecordsNothingAndNeverThrows() throws {
        let (w, service) = try world()
        try w.home.fake("codex-error-limits.json", "{\"code\":-1,\"message\":\"no\"}")
        #expect(service.afterCodexRun(label: "cx") == nil)
        #expect(try events(w).isEmpty)
        #expect(service.afterCodexRun(label: "nobody") == nil)
    }

    @Test func theRecordedEventHoldsOnlyLabelTimesAndTheWindow() throws {
        let (w, service) = try world()
        try w.stage(allowed: "false")
        _ = service.afterCodexRun(label: "cx")
        let text = try String(
            contentsOf: w.context.dataRoot.appendingPathComponent("state/events.jsonl"),
            encoding: .utf8)
        for secret in [CodexReplies.accountId, CodexReplies.email, CodexReplies.plan] {
            #expect(!text.contains(secret))
        }
    }
}
