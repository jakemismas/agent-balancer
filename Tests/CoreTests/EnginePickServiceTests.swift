import Foundation
import Testing

@testable import Core

/// Schema 2 answers, recipes of another engine, leases, and the mix with `claude`, against
/// test-only engines (FakeEngineSupport.swift).
@Suite struct EnginePickServiceTests {
    static let alpha = "fakea"

    func world(
        prefix: String = "", args: String = "--fake-args", provider: FakeEngine? = nil,
        claude: Bool = false, tasks: [String: [String]] = [:], extra: [Account] = []
    ) throws -> EngineWorld {
        let spec = FakeEngine.spec(Self.alpha, prefix: prefix, args: args)
        let w = try EngineWorld(
            accounts: extra + [EngineWorld.account("a1", engine: Self.alpha)],
            engines: [provider ?? FakeEngine(spec: spec)], tasks: tasks, claude: claude)
        try w.read("a1")
        return w
    }

    func object(_ result: PickResult) throws -> [String: Any] {
        let data = try PickResult.encoder().encode(result)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: Schema 2

    /// The test engine's recipe sets its home variable, so the typed line sets it too, before the
    /// engine's own literal: a line that left out what `env` sets would start another account.
    static let typedHome = "CODEX_HOME='/fake/\(alpha)/a1' "

    @Test func aTypedPickOfAnotherEngineCarriesItsOwnLiterals() throws {
        let w = try world(prefix: "FAKE_PREFIX=1 ", args: "--fake-args")
        let result = try w.service.pick(PickRequest(engine: Self.alpha))
        #expect(result.label == "a1")
        #expect(result.schema == 2)
        #expect(result.engine == Self.alpha)
        #expect(result.program == "codex")
        #expect(result.args == [])
        #expect(result.env == ["CODEX_HOME": "/fake/\(Self.alpha)/a1"])
        #expect(result.launchPrefix == Self.typedHome + "FAKE_PREFIX=1 ")
        #expect(result.launchArgs == "--fake-args")
        #expect(!result.backgroundOnly)
        #expect(result.unsetEnv == nil)
        let json = try object(result)
        #expect(json["schemaVersion"] as? Int == 2)
        #expect(json["engine"] as? String == Self.alpha)
        #expect(json["program"] as? String == "codex")
        #expect(json["launchPrefix"] as? String == Self.typedHome + "FAKE_PREFIX=1 ")
        #expect(json["backgroundOnly"] as? Bool == false)
        let candidates = try #require(json["candidates"] as? [[String: Any]])
        #expect(candidates.first?["engine"] as? String == Self.alpha)
    }

    @Test func anEmptyTablePrefixGivesAnEmptyLiteralNotNull() throws {
        let w = try world(prefix: "")
        let json = try object(try w.service.pick(PickRequest(engine: Self.alpha)))
        // The engine's literal is empty, so the line holds only the home variable; never null.
        #expect(json["launchPrefix"] as? String == Self.typedHome)
    }

    @Test func underACallerThatLaunchesTheTypedFieldsStayNull() throws {
        let w = try world()
        let result = try w.service.pick(PickRequest(caller: .launcher, engine: Self.alpha))
        let json = try object(result)
        #expect(json["launchPrefix"] is NSNull)
        #expect(json["launchArgs"] is NSNull)
        #expect(json["backgroundOnly"] as? Bool == false)
        // A test engine has no key row, and its recipe sets its own home variable, so only the
        // other home variable goes.
        let unset = try #require(json["unsetEnv"] as? [String])
        #expect(unset == ["CLAUDE_CONFIG_DIR"], "\(unset)")
        #expect(json["env"] as? [String: String] != nil)
    }

    @Test func schemaOneKeepsEveryFieldInSchemaTwo() throws {
        let w = try world()
        let two = try object(try w.service.pick(PickRequest(engine: Self.alpha)))
        let one = PickResult(
            pickedAt: w.now, model: "default", label: nil, env: nil, args: nil, launchPrefix: nil,
            launchArgs: nil, unsetEnv: nil, backgroundOnly: false, reason: "", candidates: [],
            dryRun: false)
        let oneKeys = Set(try object(one).keys)
        #expect(oneKeys.isSubset(of: Set(two.keys)))
        #expect(Set(two.keys).subtracting(oneKeys) == ["engine", "program"])
        #expect(!oneKeys.contains("engine") && !oneKeys.contains("program"))
    }

    @Test func aDryRunNamesTheEngineAndCarriesNoRecipeAndWritesNothing() throws {
        let w = try world()
        let result = try w.service.pick(PickRequest(dryRun: true, engine: Self.alpha))
        #expect(result.label == "a1" && result.engine == Self.alpha)
        #expect(result.program == nil && result.env == nil && result.args == nil)
        #expect(result.launchPrefix == nil && result.launchArgs == nil && result.unsetEnv == nil)
        #expect(w.leaseLabels().isEmpty)
        #expect(w.picksLog().isEmpty)
    }

    @Test func aPickWritesALeaseAndALogLineButNoLaunchFile() throws {
        let w = try world()
        let first = try w.service.pick(PickRequest(engine: Self.alpha))
        #expect(first.label == "a1")
        #expect(w.leaseLabels() == ["a1"])
        #expect(w.launchFileCount() == 0)
        #expect(w.picksLog().contains(" a1 l-"))
        let second = try w.service.pick(PickRequest(engine: Self.alpha))
        #expect(second.label == "a1")
        #expect(w.leaseLabels() == ["a1", "a1"])
    }

    @Test func noPickGivesNullRecipeFieldsAndTheEngineIsNull() throws {
        let w = try world()
        let result = try w.service.pick(PickRequest(engine: "codex"))
        let json = try object(result)
        #expect(result.label == nil)
        #expect(json["engine"] is NSNull && json["program"] is NSNull)
        #expect(json["env"] is NSNull && json["args"] is NSNull)
        #expect(json["schemaVersion"] as? Int == 2)
        #expect(result.reason.contains("Engine codex is off"))
    }

    // MARK: The words of an answer with no account

    @Test func aRegistryOfOtherEnginesAloneSaysNoClaudeAccountAndNamesTheFlags() throws {
        let w = try world()
        for request in [PickRequest(), PickRequest(engine: "claude")] {
            let result = try w.service.pick(request)
            #expect(result.label == nil)
            #expect(result.reason.hasPrefix("No account has room."), "\(result.reason)")
            #expect(result.reason.contains("--engine"), "\(result.reason)")
        }
    }

    @Test func anEmptyRegistryTellsTheNextStep() throws {
        let w = try EngineWorld(accounts: [], engines: [], tasks: [:], claude: true)
        let result = try w.service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(
            result.reason
                == "No account is configured. Run `agent-balancer init`, or `agent-balancer add <label>`.",
            "\(result.reason)")
    }

    @Test func eachExcludedAccountOfAnEngineGetsItsOwnSentence() throws {
        let w = try world(extra: [EngineWorld.account("a2", engine: Self.alpha)])
        try w.read("a2")
        let result = try w.service.pick(
            PickRequest(exclude: ["a1", "a2"], engine: Self.alpha))
        #expect(result.label == nil)
        #expect(
            result.reason.contains("a2: excluded by caller. a1: excluded by caller")
                || result.reason.contains("a1: excluded by caller. a2: excluded by caller"),
            "\(result.reason)")
        #expect(!result.reason.contains("caller a"), "\(result.reason)")
    }

    // MARK: A provider that breaks the rules of a recipe

    @Test func aRecipeWithASettingsFileIsRefusedAndNothingIsWritten() throws {
        var bad = FakeEngine(Self.alpha)
        bad.extraArguments = ["--settings", "/x"]
        let w = try world(provider: bad)
        #expect(throws: ToolError.self) { try w.service.pick(PickRequest(engine: Self.alpha)) }
        #expect(w.leaseLabels().isEmpty)
        #expect(w.picksLog().isEmpty)
    }

    @Test(arguments: ["OPENAI_API_KEY", "CLAUDE_CONFIG_DIR", "ANTHROPIC_API_KEY", "PATH"])
    func aRecipeThatSetsAnythingBesideItsOwnHomeVariableIsRefused(name: String) throws {
        var bad = FakeEngine(Self.alpha)
        bad.extraEnvironment = [name: "x"]
        let w = try world(provider: bad)
        #expect(throws: ToolError.self) { try w.service.pick(PickRequest(engine: Self.alpha)) }
        #expect(w.leaseLabels().isEmpty)
    }

    @Test func aRecipeForAnotherProgramIsRefused() throws {
        let recipe = LaunchRecipe(
            program: .agy, arguments: [], environment: [:], unsetNames: [])
        #expect(throws: ToolError.self) {
            try EnginePick.checkRecipe(recipe, spec: FakeEngine.spec(Self.alpha))
        }
    }

    // MARK: The pick with claude in the running

    /// Claude's account reads 45.6 percent of the week and resets 400000 seconds from the world's
    /// start.
    func mixed(
        fakeReset: TimeInterval, order: [String], fakeWeekly: Double = 20
    ) throws -> EngineWorld {
        let claude = Account(
            label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
            expectedPlanTier: "max_20x")
        let w = try world(claude: true, tasks: ["t": order], extra: [claude])
        try w.read("a1", weekly: fakeWeekly, weeklyReset: fakeReset)
        return w
    }

    @Test func aSoonerResetOfAnotherEngineBeatsClaude() throws {
        let w = try mixed(fakeReset: 100_000, order: ["claude", Self.alpha])
        let result = try w.service.pick(PickRequest(task: "t"))
        #expect(result.label == "a1" && result.engine == Self.alpha)
        #expect(w.launchFileCount() == 0)
        #expect(w.leaseLabels() == ["a1"])
        #expect(result.candidates.map(\.engine) == ["claude", Self.alpha])
    }

    @Test func aLaterResetLeavesTheWinToClaudeWithItsLaunchFile() throws {
        let w = try mixed(fakeReset: 600_000, order: [Self.alpha, "claude"], fakeWeekly: 5)
        let result = try w.service.pick(PickRequest(task: "t"))
        #expect(result.label == "main" && result.engine == "claude")
        #expect(result.program == "claude")
        #expect(result.args?.first == "--settings")
        #expect(result.schema == 2)
        #expect(w.launchFileCount() == 1)
        #expect(w.leaseLabels() == ["main"])
    }

    @Test func aTieInTheMinuteGoesToThePersonsOrder() throws {
        for order in [["claude", Self.alpha], [Self.alpha, "claude"]] {
            // Claude's reset is the world's start plus 400000 seconds, truncated to the second.
            let w = try mixed(fakeReset: 400_000, order: order)
            let result = try w.service.pick(PickRequest(task: "t"))
            #expect(result.engine == order[0], "\(order)")
        }
    }

    @Test func aPlainPickIgnoresEveryOtherEnginesAccountAndStaysSchemaOne() throws {
        let w = try mixed(fakeReset: 1_000, order: [Self.alpha])
        let result = try w.service.pick(PickRequest())
        #expect(result.label == "main")
        #expect(result.schema == 1)
        #expect(result.engine == nil && result.program == nil)
        #expect(result.candidates.map(\.label) == ["main"])
        #expect(result.candidates.allSatisfy { $0.engine == nil })
        let json = try object(result)
        #expect(json["schemaVersion"] as? Int == 1)
        #expect(json["engine"] == nil && json["program"] == nil)
        let candidates = try #require(json["candidates"] as? [[String: Any]])
        #expect(candidates.allSatisfy { $0["engine"] == nil })
    }

    @Test func claudeAloneWithEngineClaudeIsTodaysPickInSchemaTwo() throws {
        let w = try mixed(fakeReset: 1_000, order: [Self.alpha])
        let plain = try w.service.pick(PickRequest(dryRun: true))
        let scoped = try w.service.pick(PickRequest(dryRun: true, engine: "claude"))
        #expect(scoped.label == plain.label)
        #expect(scoped.reason == plain.reason)
        #expect(scoped.schema == 2 && scoped.engine == "claude")
        #expect(scoped.candidates.map(\.label) == plain.candidates.map(\.label))
    }

    // MARK: Status

    @Test func theEnginesAndTasksKeysAppearOnlyWithAnotherEngine() throws {
        let w = try world(tasks: ["t": [Self.alpha]])
        let document = try #require(
            try StatusBuilder.rebuild(context: w.context, registry: w.service.registry))
        #expect(document.accounts.isEmpty)
        let engines = try #require(document.engines)
        #expect(Set(engines.keys) == [Self.alpha])
        let row = try #require(engines[Self.alpha]?.accounts.first)
        #expect(row.label == "a1" && row.signIn == "ok" && row.vendorVersion == "1.2.0")
        #expect(row.windows.map(\.name) == ["five_hour", "seven_day"])
        #expect(row.unavailable == nil)
        #expect(document.tasks == ["t": [Self.alpha]])
        let text = String(
            decoding: try StatusDocument.encoder().encode(document), as: UTF8.self)
        #expect(text.contains("\"engines\"") && text.contains("\"tasks\""))
    }

    @Test func theSectionIsNilForAConfigOfClaudeAlone() {
        let config = Config(
            accounts: [Account(label: "main", kind: Kind.login, role: Role.pool)],
            tasks: ["t": ["claude"]])
        #expect(EngineStatus.build(config: config, readings: [:], registry: .standard) == nil)
    }

    @Test func aClaudeOnlySetupHasNeitherKey() throws {
        let w = try EngineWorld(
            accounts: [Account(label: "main", kind: Kind.login, role: Role.pool)], engines: [])
        let document = try #require(
            try StatusBuilder.rebuild(context: w.context, registry: w.service.registry))
        #expect(document.engines == nil && document.tasks == nil)
        let text = String(
            decoding: try StatusDocument.encoder().encode(document), as: UTF8.self)
        #expect(!text.contains("\"engines\"") && !text.contains("\"tasks\""))
        #expect(document.accounts.map(\.label) == ["main"])
    }

    @Test func statusShowsAnAccountOfAnotherEngineWithTheCodeThatMendsIt() throws {
        let w = try world()
        try w.read("a1", source: ReadingSource.usageCommand)
        let signedOut = try #require(
            try StatusBuilder.rebuild(context: w.context, registry: w.service.registry))
        let row = try #require(signedOut.engines?[Self.alpha]?.accounts.first)
        #expect(row.signIn == "signed_out" && row.unavailable?.code == "signed_out")
        try ReadingStore(context: w.context).delete(label: "a1")
        let none = try #require(
            try StatusBuilder.rebuild(context: w.context, registry: w.service.registry))
        #expect(none.engines?[Self.alpha]?.accounts.first?.unavailable?.code == "no_reading")
    }

    @Test func aVendorVersionThatIsNotAVersionIsNeverShown() throws {
        let w = try world()
        try w.read("a1", version: "1.2.0\u{1B}[31m; rm")
        let document = try #require(
            try StatusBuilder.rebuild(context: w.context, registry: w.service.registry))
        #expect(document.engines?[Self.alpha]?.accounts.first?.vendorVersion == nil)
    }

    @Test func rebuildingTheStatusStartsNoChildProcess() throws {
        let claude = Account(label: "main", kind: Kind.login, role: Role.pool)
        let w = try world(claude: true, extra: [claude])
        _ = try StatusBuilder.rebuild(context: w.context, registry: w.service.registry)
        #expect(w.home.fakeRecord("args.log").isEmpty)
    }
}
