import Foundation
import Testing

@testable import Core

/// The pick of a Codex account: one fixture per failure, Codex among the engines, and Claude as a
/// skipped candidate when only Claude refuses. The program is only looked for, in the temporary
/// home; no test starts it or reaches a folder outside that home.
@Suite struct CodexPickTests {
    static let version = "0.177.4"

    func claude() -> Account {
        Account(
            label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
            expectedPlanTier: "max_20x")
    }

    func world(
        claude withClaude: Bool = false, tasks: [String: [String]] = [:], program: Bool = true,
        ambient: [String: String] = [:]
    ) throws -> EngineWorld {
        var w = try EngineWorld(
            accounts: (withClaude ? [claude()] : [])
                + [EngineWorld.account("cx", engine: Engine.codex)],
            engines: [], tasks: tasks, claude: withClaude)
        w.service = PickService(context: ToolContext(home: w.home.home, ambient: ambient))
        w.service.registry = .standard
        if program { _ = try FakeEngineTests.fake(.codex, in: w.home.home) }
        w.service.codexCandidates = [w.home.home.appendingPathComponent(".local/bin/codex")]
        return w
    }

    // MARK: one fixture per failure

    struct Failure: Sendable, CustomStringConvertible {
        let name: String
        let reason: String
        let write: @Sendable (EngineWorld) throws -> Void
        var description: String { name }
    }

    static let failures: [Failure] = [
        Failure(name: "no reading", reason: "no weekly reading") { _ in },
        Failure(name: "limited, the vendor says ordinary use is closed", reason: "Limited until") {
            try $0.read("cx", version: version, allowed: false)
        },
        Failure(name: "limited, the week is used", reason: "Limited until") {
            try $0.read("cx", weekly: 96, version: version)
        },
        Failure(name: "older than its engine allows", reason: "76 minutes old") {
            try $0.read("cx", version: version, age: 76 * 60)
        },
        Failure(name: "past a reset", reason: "window reset") {
            try $0.read("cx", weeklyReset: -60, version: version)
        },
        Failure(name: "no weekly window", reason: "no weekly reading") {
            try $0.read("cx", weekly: nil, version: version)
        },
        Failure(name: "version outside the window", reason: "outside the tested window") {
            try $0.read("cx", version: "0.178.0")
        },
        Failure(name: "version unknown", reason: "version of the reading is unknown") {
            try $0.read("cx", version: nil)
        },
    ]

    @Test(arguments: failures)
    func aFailureGivesNoRecipeAndItsReason(failure: Failure) throws {
        let w = try world()
        try failure.write(w)
        let result = try w.service.pick(PickRequest(engine: Engine.codex))
        #expect(result.label == nil && result.env == nil && result.args == nil, "\(failure)")
        let line = try #require(result.candidates.first)
        #expect(line.engine == Engine.codex && !line.eligible)
        #expect(line.reason.contains(failure.reason), "\(failure): \(line.reason)")
        #expect(w.leaseLabels().isEmpty && w.launchFileCount() == 0)
    }

    @Test func aReadingOlderThanItsRefreshIntervalIsStillPickedUntilTheHourlyReadIsLate() throws {
        let w = try world()
        for minutes in [16.0, 20, 59, 74] {
            try w.read("cx", version: Self.version, age: minutes * 60)
            let result = try w.service.pick(PickRequest(dryRun: true, engine: Engine.codex))
            #expect(result.label == "cx", "\(minutes) minutes: \(result.candidates)")
        }
    }

    @Test func aTooOldReadingNamesItsAgeAndTheRefreshCommandNotAFailedRefresh() throws {
        let w = try world()
        try w.read("cx", version: Self.version, age: 80 * 60)
        let result = try w.service.pick(PickRequest(dryRun: true, engine: Engine.codex))
        let reason = try #require(result.candidates.first).reason
        #expect(result.label == nil)
        #expect(reason.contains("80 minutes old") && reason.contains("agent-balancer refresh"))
        #expect(!reason.contains("refresh failed"))
    }

    @Test func theLimitIsTheTablesReadAgePlusThePickersAge() throws {
        var w = try world()
        let now = w.now
        w.service.clock = { now }
        try w.read("cx", version: Self.version, age: 74 * 60 + 59)
        #expect(try w.service.pick(PickRequest(dryRun: true, engine: Engine.codex)).label == "cx")
        try w.read("cx", version: Self.version, age: 75 * 60)
        #expect(try w.service.pick(PickRequest(dryRun: true, engine: Engine.codex)).label == nil)
        let spec = try #require(EngineTable.spec(for: Engine.codex))
        #expect(spec.pickAgeMinutes(readingMaxMinutes: 15) == 75)
        #expect(spec.pickAgeMinutes(readingMaxMinutes: 30) == 90)
    }

    @Test func theControlReadingGivesTheCodexRecipe() throws {
        let w = try world()
        try w.read("cx", version: Self.version)
        let result = try w.service.pick(PickRequest(caller: .launcher, engine: Engine.codex))
        #expect(result.label == "cx" && result.engine == Engine.codex)
        #expect(result.program == "codex" && result.args == [] && result.env == [:])
        #expect(result.unsetEnv == Self.codexRow)
        #expect(w.launchFileCount() == 0 && w.leaseLabels() == ["cx"])
    }

    /// What a Codex child loses by the table: both home variables and the Codex keys.
    static let codexRow = ["CLAUDE_CONFIG_DIR", "CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY"]

    @Test(arguments: EnginePick.protectedNames)
    func aTypedPickIsRefusedOnlyForCodexsOwnNamesAndALauncherUnsetsOnlyTheRow(name: String)
        throws
    {
        let w = try world(ambient: [name: "x", "ANTHROPIC_API_KEY": "x"])
        try w.read("cx", version: Self.version)
        let own = ["CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY"].contains(name)
        let typed = try w.service.pick(PickRequest(engine: Engine.codex))
        #expect((typed.label == nil) == own, "\(name)")
        #expect(typed.candidates.first?.reason.contains(name) == own, "\(name)")
        let launcher = try w.service.pick(PickRequest(caller: .launcher, engine: Engine.codex))
        #expect(launcher.label == "cx", "\(name)")
        #expect(launcher.unsetEnv == Self.codexRow, "\(name)")
    }

    @Test func aProgramThatIsMissingGivesNoRecipe() throws {
        let w = try world(program: false)
        try w.read("cx", version: Self.version)
        let result = try w.service.pick(PickRequest(engine: Engine.codex))
        #expect(result.label == nil)
        let reason = try #require(result.candidates.first).reason
        #expect(reason.contains("codex program was not found"), "\(reason)")
        #expect(w.leaseLabels().isEmpty)
    }

    @Test func aProgramThatIsRefusedGivesNoRecipe() throws {
        let w = try world()
        try w.read("cx", version: Self.version)
        let exe = w.home.home.appendingPathComponent(".local/bin/codex")
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: exe.path)
        let result = try w.service.pick(PickRequest(engine: Engine.codex))
        #expect(result.label == nil)
        let reason = try #require(result.candidates.first).reason
        #expect(reason.contains("Refused") || reason.contains("refus"), "\(reason)")
        #expect(w.leaseLabels().isEmpty)
        // The other engine's judgment does not look the program up at all.
        #expect(w.home.fakeLines("codex-args.log").isEmpty)
    }

    /// Sign-in failures reach the pick as a read that left no reading.
    @Test func aSignedOutAndAnUnavailableReadEachLeaveNoRecipe() throws {
        let cases: [(String, @Sendable (CodexReaderTests.World) throws -> Void)] = [
            (
                "signed out",
                { try $0.stage(account: "{\"account\":null,\"requiresOpenaiAuth\":true}") }
            ),
            (
                "unavailable",
                { try $0.home.fake("codex-error-limits.json", "{\"code\":-1,\"message\":\"x\"}") }
            ),
            ("outside the window", { try $0.stage(version: "codex-cli 9.9.9") }),
        ]
        for (name, stage) in cases {
            let w = try CodexReaderTests.World()
            try stage(w)
            let read = w.refresh()
            if case .read = read.status, name != "outside the window" {
                Issue.record("\(name): the read gave a reading")
            }
            var service = PickService(context: w.context)
            service.codexCandidates = w.candidates
            let result = try service.pick(PickRequest(engine: Engine.codex))
            #expect(result.label == nil, "\(name)")
            #expect(try #require(result.candidates.first).eligible == false, "\(name)")
        }
    }

    // MARK: Codex among the engines

    func mixed(codexReset: TimeInterval?, order: [String], claudeWeekly: Double = 20) throws
        -> EngineWorld
    {
        let w = try world(claude: true, tasks: ["t": order])
        try w.read("cx", weekly: 20, weeklyReset: codexReset, version: Self.version)
        return w
    }

    @Test func aSoonerResetOfCodexBeatsClaudeAndASoonerOneOfClaudeKeepsIt() throws {
        let sooner = try mixed(codexReset: 100_000, order: ["claude", "codex"])
        let won = try sooner.service.pick(PickRequest(task: "t"))
        #expect(won.engine == Engine.codex && won.label == "cx" && won.program == "codex")
        #expect(sooner.launchFileCount() == 0)
        let later = try mixed(codexReset: 600_000, order: ["codex", "claude"])
        let kept = try later.service.pick(PickRequest(task: "t"))
        #expect(kept.engine == Engine.claude && kept.label == "main")
    }

    @Test func equalResetsGoToThePersonsOrderAndAMissingResetRanksLast() throws {
        // Claude's weekly reset is 400000 seconds from the world's start.
        for order in [["claude", "codex"], ["codex", "claude"]] {
            let w = try mixed(codexReset: 400_000, order: order)
            #expect(try w.service.pick(PickRequest(task: "t")).engine == order[0], "\(order)")
        }
        let none = try mixed(codexReset: nil, order: ["codex", "claude"])
        #expect(try none.service.pick(PickRequest(task: "t")).engine == Engine.claude)
    }

    @Test func aCodexPickNeverReadsOrSpendsTheMainAccountsReserve() throws {
        let w = try world(claude: true, tasks: ["t": ["codex"]])
        try w.read("cx", version: Self.version)
        let result = try w.service.pick(PickRequest(task: "t"))
        #expect(result.label == "cx")
        #expect(w.home.fakeLines("args.log").isEmpty)
        #expect(!result.candidates.contains { $0.label == "main" })
    }

    // MARK: a Claude-only refusal with another engine in the scope

    static let refusals: [(String, [String: String])] = [
        ("hooks off", ["CLAUDE_CODE_SIMPLE": "1"]),
        ("stored login", [ProtectedEnv.storeDirVariable: "/x"]),
    ]

    @Test(arguments: refusals.map(\.0))
    func claudeIsSkippedWithItsReasonWhenTheScopeListsCodex(name: String) throws {
        let ambient = try #require(Self.refusals.first { $0.0 == name }).1
        let w = try world(claude: true, tasks: ["both": ["claude", "codex"]], ambient: ambient)
        try w.read("cx", version: Self.version)
        let result = try w.service.pick(PickRequest(task: "both"))
        #expect(result.label == "cx" && result.engine == Engine.codex, "\(name)")
        let skipped = try #require(result.candidates.first { $0.engine == Engine.claude })
        #expect(skipped.label == "main" && !skipped.eligible && !skipped.reason.isEmpty)
        #expect(skipped.reason.contains(ambient.keys.first ?? "?"), "\(skipped.reason)")
        #expect(w.leaseLabels() == ["cx"] && w.launchFileCount() == 0)
        // A dry run judges the same way.
        let dry = try w.service.pick(PickRequest(dryRun: true, task: "both"))
        #expect(dry.label == "cx")
    }

    @Test(arguments: refusals.map(\.0))
    func aClaudeOnlyScopeStillExitsOneOnTheSameRefusal(name: String) throws {
        let ambient = try #require(Self.refusals.first { $0.0 == name }).1
        let w = try world(
            claude: true, tasks: ["solo": ["claude"], "both": ["claude", "codex"]],
            ambient: ambient)
        try w.read("cx", version: Self.version)
        for request in [
            PickRequest(), PickRequest(engine: Engine.claude), PickRequest(task: "solo"),
        ] {
            #expect(throws: ToolError.self) { try w.service.pick(request) }
        }
        #expect(w.leaseLabels().isEmpty)
    }

    @Test func aRefusedClaudeBinaryIsSkippedForATaskWithCodexAndFatalForClaudeAlone() throws {
        let w = try world(
            claude: true, tasks: ["both": ["claude", "codex"], "solo": ["claude"]])
        try w.read("cx", version: Self.version)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o777], ofItemAtPath: w.home.fakePath.path)
        let result = try w.service.pick(PickRequest(caller: .launcher, task: "both"))
        #expect(result.label == "cx" && result.engine == Engine.codex)
        let skipped = try #require(result.candidates.first { $0.engine == Engine.claude })
        #expect(!skipped.eligible && !skipped.reason.isEmpty)
        #expect(throws: ToolError.self) { try w.service.pick(PickRequest(task: "solo")) }
        #expect(throws: ToolError.self) { try w.service.pick(PickRequest()) }
    }

    @Test func whenCodexHasNoRoomEitherTheAnswerNamesWhyClaudeWasLeftOut() throws {
        let w = try world(
            claude: true, tasks: ["both": ["claude", "codex"]],
            ambient: ["CLAUDE_CODE_SIMPLE": "1"])
        let result = try w.service.pick(PickRequest(task: "both"))
        #expect(result.label == nil)
        #expect(result.reason.contains("claude:") && result.reason.contains("CLAUDE_CODE_SIMPLE"))
        #expect(result.candidates.map(\.engine) == ["claude", "codex"])
        #expect(w.leaseLabels().isEmpty)
    }

    @Test func aPlainPickIsUntouchedByACodexAccount() throws {
        let w = try world(claude: true, tasks: ["t": ["claude", "codex"]])
        try w.read("cx", weeklyReset: 1_000, version: Self.version)
        let result = try w.service.pick(PickRequest())
        #expect(result.schema == 1 && result.engine == nil && result.label == "main")
    }
}
