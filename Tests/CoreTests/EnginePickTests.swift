import Foundation
import Testing

@testable import Core

/// The pick across engines, against test-only engines (FakeEngineSupport.swift): the ranking, the
/// fail-closed matrix, the two properties of sacred constraint 11 and the main account's reserve.
@Suite struct EnginePickTests {
    static let alpha = "fakea"
    static let beta = "fakeb"
    static let gamma = "fakec"

    func two(
        _ accounts: [Account]? = nil, tasks: [String: [String]] = [:], claude: Bool = false
    ) throws -> EngineWorld {
        try EngineWorld(
            accounts: accounts ?? [
                EngineWorld.account("a1", engine: Self.alpha),
                EngineWorld.account("b1", engine: Self.beta),
            ],
            engines: [FakeEngine(Self.alpha), FakeEngine(Self.beta), FakeEngine(Self.gamma)],
            tasks: tasks, claude: claude)
    }

    // MARK: Ranking across engines

    @Test func theSoonestWeeklyExpiryLeadsAndNoPercentRanks() throws {
        let w = try two(tasks: ["review": [Self.alpha, Self.beta]])
        // Alpha has far more room, beta resets sooner: beta leads.
        try w.read("a1", weekly: 5, weeklyReset: 300_000)
        try w.read("b1", weekly: 85, weeklyReset: 100_000)
        let result = try w.service.pick(PickRequest(task: "review"))
        #expect(result.label == "b1")
        #expect(result.engine == Self.beta)
        #expect(result.reason.contains("Chosen across engines: \(Self.beta)"))
    }

    @Test func aPickOfOtherEnginesWhileThePickLockIsHeldGivesTheOneBusyText() throws {
        var w = try two(tasks: ["t": [Self.alpha, Self.beta]])
        try w.read("a1")
        w.service.lockWaitSeconds = 0
        let held = try #require(
            try NoFollowWriter(root: w.context.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: Layout.pickLockName, wait: 0))
        defer { held.release() }
        do {
            _ = try w.service.pick(PickRequest(task: "t"))
            Issue.record("the pick decided while the lock was held")
        } catch {
            #expect(ToolError.text(of: error) == Messages.pickBusy)
        }
        #expect(w.leaseLabels().isEmpty && w.launchFileCount() == 0)
    }

    @Test func thePersonsOrderBreaksATieToTheMinute() throws {
        for order in [[Self.alpha, Self.beta], [Self.beta, Self.alpha]] {
            let w = try two(tasks: ["t": order])
            try w.read("a1", weeklyReset: w.aligned(200_000))
            try w.read("b1", weeklyReset: w.aligned(200_000) + 30)
            let result = try w.service.pick(PickRequest(task: "t"))
            #expect(result.engine == order[0], "\(order)")
        }
    }

    @Test func aMinuteApartIsNotATie() throws {
        // Two expiries in different minutes: the sooner leads whatever the person's order.
        let w = try two(tasks: ["t": [Self.alpha, Self.beta]])
        try w.read("a1", weeklyReset: 200_000 + 120)
        try w.read("b1", weeklyReset: 200_000)
        #expect(try w.service.pick(PickRequest(task: "t")).engine == Self.beta)
    }

    @Test func aKnownFiveHourLeadsASoonerExpiry() throws {
        let w = try two(tasks: ["t": [Self.alpha, Self.beta]])
        try w.read("a1", five: nil, weeklyReset: 50_000)
        try w.read("b1", five: 10, weeklyReset: 300_000)
        let result = try w.service.pick(PickRequest(task: "t"))
        #expect(result.engine == Self.beta)
    }

    @Test func aWeeklyWindowWithNoResetTimeRanksLast() throws {
        let w = try two(tasks: ["t": [Self.alpha, Self.beta]])
        try w.read("a1", weeklyReset: nil)
        try w.read("b1", weeklyReset: 600_000)
        #expect(try w.service.pick(PickRequest(task: "t")).engine == Self.beta)
        // And alone, it still ranks and is picked.
        let alone = try two(tasks: ["t": [Self.alpha]])
        try alone.read("a1", weeklyReset: nil)
        #expect(try alone.service.pick(PickRequest(task: "t")).label == "a1")
    }

    @Test func theUnitOrderIsLexicographicOnKnownThenMinuteThenPlace() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        func contender(_ engine: String, known: Bool, after: TimeInterval) -> EnginePick.Contender {
            EnginePick.Contender(
                engine: engine, label: engine,
                rank: PickRank(fiveHourKnown: known, expiry: t.addingTimeInterval(after)),
                reason: "")
        }
        let order = ["a", "b", "c"]
        #expect(
            EnginePick.choose(
                [
                    contender("a", known: false, after: 0),
                    contender("b", known: true, after: 9000),
                    contender("c", known: true, after: 100),
                ], order: order)?.engine == "c")
        // Inside one minute the person's place decides.
        #expect(
            EnginePick.choose(
                [contender("c", known: true, after: 5), contender("b", known: true, after: 50)],
                order: order)?.engine == "b")
        // An engine the person did not place comes after every placed one.
        #expect(
            EnginePick.choose(
                [contender("z", known: true, after: 5), contender("c", known: true, after: 5)],
                order: order)?.engine == "c")
        #expect(EnginePick.choose([], order: order) == nil)
    }

    // MARK: --engine and --task

    @Test func engineJudgesOnlyThatEnginesAccountsAndTaskOnlyTheListedOnes() throws {
        let w = try two(tasks: ["only-b": [Self.beta]])
        try w.read("a1", weeklyReset: 10_000)
        try w.read("b1", weeklyReset: 400_000)
        let byEngine = try w.service.pick(PickRequest(dryRun: true, engine: Self.beta))
        #expect(byEngine.label == "b1")
        #expect(byEngine.candidates.map(\.label) == ["b1"])
        let byTask = try w.service.pick(PickRequest(dryRun: true, task: "only-b"))
        #expect(byTask.label == "b1")
        #expect(byTask.candidates.map(\.engine) == [Self.beta])
    }

    @Test func anUnknownTaskAnUnknownEngineAndBothFlagsAreRefused() throws {
        let w = try two(tasks: ["t": [Self.alpha]])
        for request in [
            PickRequest(task: "nope"), PickRequest(engine: "nope"),
            PickRequest(engine: Self.alpha, task: "t"),
        ] {
            #expect(throws: ToolError.self) { try w.service.pick(request) }
        }
        #expect(w.leaseLabels().isEmpty)
        #expect(w.picksLog().isEmpty)
    }

    @Test func anUntrustedTaskNameIsShownSafely() throws {
        let w = try two()
        let hostile = "x\u{1B}[31m" + String(repeating: "y", count: 5000)
        do {
            _ = try w.service.pick(PickRequest(task: hostile))
            Issue.record("expected a refusal")
        } catch let error as ToolError {
            #expect(!error.message.contains("\u{1B}"))
            #expect(error.message.count < 400)
        }
    }

    // MARK: The pick matrix: one fixture per failure per engine

    struct Failure: Sendable, CustomStringConvertible {
        let name: String
        let reason: String
        let write: @Sendable (EngineWorld, String) throws -> Void
        var description: String { name }
    }

    static let failures: [Failure] = [
        Failure(name: "missing reading", reason: "no weekly reading") { _, _ in },
        Failure(name: "stale reading", reason: "minutes old") { w, label in
            try w.read(label, age: 76 * 60)
        },
        Failure(name: "unreadable reading", reason: "no weekly reading") { w, label in
            try w.read(label)
            let file = w.context.dataRoot.appendingPathComponent("state/readings/\(label).json")
            try "not json".write(to: file, atomically: true, encoding: .utf8)
        },
        Failure(name: "past reset", reason: "window reset") { w, label in
            try w.read(label, weeklyReset: -60)
        },
        Failure(name: "no weekly window", reason: "no weekly reading") { w, label in
            try w.read(label, weekly: nil)
        },
        Failure(name: "version too new", reason: "outside the tested window") { w, label in
            try w.read(label, version: "2.0.0")
        },
        Failure(name: "version too old", reason: "outside the tested window") { w, label in
            try w.read(label, version: "0.9.9")
        },
        Failure(name: "version unknown", reason: "version of the reading is unknown") { w, label in
            try w.read(label, version: nil)
        },
        Failure(name: "signed out", reason: "signed out") { w, label in
            try w.read(label, source: ReadingSource.usageCommand)
        },
        Failure(name: "health unknown", reason: "sign-in not confirmed") { w, label in
            try w.read(label, source: ReadingSource.probe)
        },
        Failure(name: "ordinary usage not allowed", reason: "Limited until") { w, label in
            try w.read(label, allowed: false)
        },
        Failure(name: "limited weekly", reason: "Limited until") { w, label in
            try w.read(label, weekly: 96)
        },
    ]

    @Test(arguments: failures, [alpha, beta])
    func aFailureGivesNoRecipeAndItsReasonForThatEngine(failure: Failure, engine: String) throws {
        let label = engine == Self.alpha ? "a1" : "b1"
        let w = try two(tasks: ["t": [Self.alpha, Self.beta]])
        // The other engine has no reading, so the failing one is the only one in question.
        try failure.write(w, label)
        let result = try w.service.pick(PickRequest(task: "t"))
        #expect(result.label == nil, "\(failure)")
        #expect(result.env == nil && result.args == nil && result.launchArgs == nil)
        let line = try #require(result.candidates.first { $0.label == label })
        #expect(line.engine == engine)
        #expect(!line.eligible)
        #expect(line.reason.contains(failure.reason), "\(failure): \(line.reason)")
        #expect(w.leaseLabels().isEmpty)
        #expect(w.launchFileCount() == 0)
    }

    @Test func aClosedEngineAccountWordsAResetSevenDaysAwayAsADate() throws {
        let w = try two(tasks: ["t": [Self.alpha, Self.beta]])
        try w.read("a1", weeklyReset: 7 * 86_400, allowed: false)
        let result = try w.service.pick(PickRequest(task: "t"))
        let line = try #require(result.candidates.first { $0.label == "a1" })
        let date = TimeFormat.string(
            w.now.addingTimeInterval(7 * 86_400), "MMM d", in: LocalTime.zone)
        #expect(line.reason == "Limited until \(date).")
    }

    @Test(arguments: [alpha, beta])
    func theControlFixturePassesSoEachFailureIsTheCause(engine: String) throws {
        let label = engine == Self.alpha ? "a1" : "b1"
        let w = try two(tasks: ["t": [Self.alpha, Self.beta]])
        try w.read(label)
        let result = try w.service.pick(PickRequest(task: "t"))
        #expect(result.label == label)
        #expect(result.engine == engine)
    }

    @Test(arguments: [alpha, beta])
    func anEngineWithNoTestedWindowRecordedGivesNoRecipe(engine: String) throws {
        let w = try EngineWorld(
            accounts: [EngineWorld.account("a1", engine: engine)],
            engines: [FakeEngine(engine, versions: nil)])
        try w.read("a1")
        let result = try w.service.pick(PickRequest(engine: engine))
        #expect(result.label == nil)
        #expect(result.candidates.first?.reason.contains("no tested version window") == true)
    }

    @Test(arguments: [alpha, beta])
    func anEngineThatIsOffGivesNoRecipe(engine: String) throws {
        // Only the other engine has an account.
        let other = engine == Self.alpha ? Self.beta : Self.alpha
        let w = try EngineWorld(
            accounts: [EngineWorld.account("o1", engine: other)],
            engines: [FakeEngine(Self.alpha), FakeEngine(Self.beta)])
        try w.read("o1")
        let result = try w.service.pick(PickRequest(engine: engine))
        #expect(result.label == nil)
        #expect(result.reason.contains("Engine \(engine) is off"))
        #expect(w.leaseLabels().isEmpty)
    }

    @Test(arguments: [alpha, beta])
    func anEngineNotListedForTheTaskNeverWins(engine: String) throws {
        let listed = engine == Self.alpha ? Self.beta : Self.alpha
        let w = try two(tasks: ["t": [listed]])
        try w.read("a1", weeklyReset: 1_000)
        try w.read("b1", weeklyReset: 1_000)
        let result = try w.service.pick(PickRequest(task: "t"))
        #expect(result.engine == listed)
        #expect(!result.candidates.contains { $0.engine == engine })
        // With the listed engine failing too, nothing is chosen from the unlisted one.
        let listedLabel = listed == Self.alpha ? "a1" : "b1"
        try w.read(listedLabel, age: 80 * 60)
        #expect(try w.service.pick(PickRequest(task: "t")).label == nil)
    }

    @Test func anAccountOfAnEngineOtherThanClaudeIsNeverTheMainAccount() throws {
        let w = try EngineWorld(
            accounts: [EngineWorld.account("a1", engine: Self.alpha, role: Role.main)],
            engines: [FakeEngine(Self.alpha)])
        try w.read("a1")
        let result = try w.service.pick(PickRequest(engine: Self.alpha))
        #expect(result.label == nil)
        let reason = result.candidates.first?.reason ?? ""
        #expect(reason.contains("cannot be the main account"), "\(reason)")
        #expect(reason.hasSuffix("Run `agent-balancer config clear-main a1`."), "\(reason)")
    }

    @Test(arguments: ["CODEX_HOME"])
    func aTypedLineIsRefusedWhileAProtectedNameIsSetInTheShell(name: String) throws {
        let w = try two()
        try w.read("a1")
        var service = w.service
        service = PickService(context: ToolContext(home: w.home.home, ambient: [name: "x"]))
        service.registry = w.service.registry
        let typed = try service.pick(PickRequest(engine: Self.alpha))
        #expect(typed.label == nil)
        #expect(typed.candidates.first?.reason.contains(name) == true)
        // A launcher removes the name instead, so it is not refused.
        let launcher = try service.pick(PickRequest(caller: .launcher, engine: Self.alpha))
        #expect(launcher.label == "a1")
        // The recipe sets its own home variable, so that one is not removed.
        #expect(launcher.unsetEnv?.contains(name) == (name != "CODEX_HOME"))
    }

    /// A test engine has no key row, so only its own home variable refuses its typed line.
    @Test(arguments: EnginePick.protectedNames.filter { $0 != "CODEX_HOME" })
    func aTypedLineIsGivenWhileANameOutsideTheEnginesRowIsSet(name: String) throws {
        let w = try two()
        try w.read("a1")
        var service = PickService(context: ToolContext(home: w.home.home, ambient: [name: "x"]))
        service.registry = w.service.registry
        #expect(try service.pick(PickRequest(engine: Self.alpha)).label == "a1", "\(name)")
        // Its recipe sets its own home variable, so only the other one is removed.
        let launcher = try service.pick(PickRequest(caller: .launcher, engine: Self.alpha))
        #expect(launcher.unsetEnv == ["CLAUDE_CONFIG_DIR"], "\(name)")
    }

    // MARK: The main account's reserve

    @Test func aPickOfAnotherEngineNeverReadsOrSpendsTheMainAccount() throws {
        var main = Account(
            label: "main", kind: Kind.login, role: Role.main, email: "main@example.com")
        main.reserve = .standard
        let w = try EngineWorld(
            accounts: [main, EngineWorld.account("a1", engine: Self.alpha)],
            engines: [FakeEngine(Self.alpha)], tasks: ["t": [Self.alpha]], claude: true)
        try w.read("a1")
        // A stored reading of the main account that the Claude flow would use.
        var stored = Reading(
            readAt: w.now,
            windows: [
                WindowName.fiveHour: WindowReading(
                    usedPercent: 1, resetsAt: w.now.addingTimeInterval(9000), readAt: w.now),
                WindowName.sevenDay: WindowReading(
                    usedPercent: 1, resetsAt: w.now.addingTimeInterval(500_000), readAt: w.now),
            ])
        stored.source = ReadingSource.probe
        try ReadingStore(context: w.context).save(stored, label: "main")
        let file = w.context.dataRoot.appendingPathComponent("state/readings/main.json")
        let before = try Data(contentsOf: file)
        for request in [PickRequest(engine: Self.alpha), PickRequest(task: "t")] {
            let result = try w.service.pick(request)
            #expect(result.label == "a1")
            #expect(!result.candidates.contains { $0.label == "main" })
        }
        #expect(try Data(contentsOf: file) == before)
        #expect(w.leaseLabels().allSatisfy { $0 == "a1" })
        // The main account's program never ran: no probe, no sign-in check.
        #expect(w.home.fakeRecord("args.log").isEmpty)
        #expect(w.launchFileCount() == 0)
    }

    // MARK: Properties of sacred constraint 11

    /// A small generator with a fixed seed, so a failing case replays.
    struct Rng {
        var state: UInt64
        mutating func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
    }

    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    struct Fixture {
        var specs: [EngineSpec]
        var accounts: [Account]
        var readings: [String: Reading]
    }

    static func fixture(_ rng: inout Rng) -> Fixture {
        let names = [alpha, beta, gamma]
        var accounts: [Account] = []
        var readings: [String: Reading] = [:]
        for engine in names {
            for i in 0..<(1 + rng.next(3)) {
                let label = "\(engine)-\(i)"
                accounts.append(EngineWorld.account(label, engine: engine))
                if rng.next(5) == 0 { continue }
                var windows: [String: WindowReading] = [:]
                if rng.next(4) != 0 {
                    windows[WindowName.fiveHour] = WindowReading(
                        usedPercent: Double(rng.next(80)),
                        resetsAt: now.addingTimeInterval(3600), readAt: now)
                }
                windows[WindowName.sevenDay] = WindowReading(
                    usedPercent: Double(rng.next(80)),
                    resetsAt: rng.next(6) == 0
                        ? nil : now.addingTimeInterval(Double(3600 * (1 + rng.next(150)))),
                    readAt: now)
                var reading = Reading(
                    source: ReadingSource.appServer, readAt: now, windows: windows)
                reading.vendorVersion = "1.2.0"
                readings[label] = reading
            }
        }
        return Fixture(
            specs: names.map { FakeEngine.spec($0) }, accounts: accounts, readings: readings)
    }

    /// The winner across engines among the accounts not in `exclude`.
    static func winner(_ f: Fixture, exclude: [String], order: [String]) -> EnginePick.Contender? {
        let config = Config(accounts: f.accounts)
        var contenders: [EnginePick.Contender] = []
        for spec in f.specs {
            let mine = f.accounts.filter { $0.resolvedEngine == spec.engine }
            let evaluation = EnginePick.evaluate(
                spec: spec, accounts: mine, readings: f.readings, config: config,
                exclude: exclude,
                health: { _, reading in
                    reading?.source == ReadingSource.appServer ? .ok : .unknown
                }, openLeases: [:], now: now)
            if let c = evaluation.contender { contenders.append(c) }
        }
        return EnginePick.choose(contenders, order: order)
    }

    /// Every account in the order picks would give them, ineligible ones last. Each round picks
    /// the winner and excludes it, so the loop ends after at most one round per account.
    static func ranking(_ f: Fixture, order: [String]) -> [String] {
        var taken: [String] = []
        for _ in f.accounts {
            guard let next = winner(f, exclude: taken, order: order) else { break }
            taken.append(next.label)
        }
        return taken
    }

    static func place(_ label: String, in ranking: [String], of count: Int) -> Int {
        ranking.firstIndex(of: label) ?? count
    }

    @Test func droppingOrAgeingAReadingNeverRaisesItsAccountsRank() {
        var rng = Rng(state: 7)
        let order = [Self.alpha, Self.beta, Self.gamma]
        var cases = 0
        for _ in 0..<150 {
            let f = Self.fixture(&rng)
            let before = Self.ranking(f, order: order)
            for account in f.accounts {
                let count = f.accounts.count
                let was = Self.place(account.label, in: before, of: count)
                var dropped = f
                dropped.readings[account.label] = nil
                #expect(
                    Self.place(account.label, in: Self.ranking(dropped, order: order), of: count)
                        >= was)
                // Ageing past the engine's limit makes the reading stale.
                if var reading = f.readings[account.label] {
                    var aged = f
                    reading.readAt = Self.now.addingTimeInterval(-80 * 60)
                    aged.readings[account.label] = reading
                    #expect(
                        Self.place(
                            account.label, in: Self.ranking(aged, order: order), of: count)
                            >= was)
                }
                cases += 1
            }
        }
        #expect(cases > 300)
    }

    @Test func changingOneEnginesPercentagesNeverChangesWhichEngineWins() {
        var rng = Rng(state: 11)
        let order = [Self.alpha, Self.beta, Self.gamma]
        var changed = 0
        for _ in 0..<150 {
            let f = Self.fixture(&rng)
            guard let base = Self.winner(f, exclude: [], order: order) else { continue }
            for engine in [Self.alpha, Self.beta, Self.gamma] {
                var other = f
                for account in f.accounts where account.resolvedEngine == engine {
                    guard var reading = other.readings[account.label] else { continue }
                    // A new percent that keeps the engine eligible: below the limited line with
                    // room left, so its place by time does not move.
                    for name in [WindowName.fiveHour, WindowName.sevenDay] {
                        if var window = reading.windows[name] {
                            window.usedPercent = Double(rng.next(80))
                            reading.windows[name] = window
                        }
                    }
                    other.readings[account.label] = reading
                    changed += 1
                }
                let now = Self.winner(other, exclude: [], order: order)
                #expect(now?.engine == base.engine, "\(engine)")
            }
        }
        #expect(changed > 300)
    }

    // MARK: Bounds

    @Test func choosingAmongManyContendersIsOneLinearPass() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let many = (0..<20_000).map {
            EnginePick.Contender(
                engine: "e\($0)", label: "l\($0)",
                rank: PickRank(
                    fiveHourKnown: $0 % 2 == 0, expiry: t.addingTimeInterval(Double($0 * 60))),
                reason: "")
        }
        let started = Date()
        #expect(EnginePick.choose(many, order: []) == many[0])
        #expect(Date().timeIntervalSince(started) < 5)
    }

    // MARK: Clock steps

    @Test func aStoredReadingsAgeIsJudgedAgainstTheClockAtEachStep() throws {
        // The limit is the table's 60 minutes plus maxReadingAgeMinutes, 15: eligible one second
        // before, stale at it, and a clock that moves back keeps a reading dated up to 60 seconds
        // ahead, no further.
        let w = try two()
        try w.read("a1", age: 0)
        let t0 = w.now
        func pick(at offset: TimeInterval) throws -> PickResult {
            var service = w.service
            service.clock = { t0.addingTimeInterval(offset) }
            return try service.pick(PickRequest(dryRun: true, engine: Self.alpha))
        }
        #expect(try pick(at: 75 * 60 - 1).label == "a1")
        #expect(try pick(at: 75 * 60).label == nil)
        #expect(try pick(at: -59).label == "a1")
        #expect(try pick(at: -61).label == nil)
        // Across a day boundary and a zone change the age is the same absolute span.
        #expect(try pick(at: 86_400).label == nil)
    }

    @Test(.localZone("Pacific/Chatham"))
    func theAgeDoesNotDependOnTheLocalZone() throws {
        let w = try two()
        try w.read("a1", age: 14 * 60)
        #expect(try w.service.pick(PickRequest(dryRun: true, engine: Self.alpha)).label == "a1")
    }
}
