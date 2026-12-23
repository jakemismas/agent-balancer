import Foundation
import Testing

@testable import Core

extension MenuControllerTests.Fake {
    /// One account of a status file a test writes.
    struct Row {
        var label = "main"
        var state = "ok"
        var weeklyUsed: Double? = 10
        var age: Int?
    }

    func writeStatus(generatedAt: Date, rows: [Row]) throws {
        let writer = NoFollowWriter(root: context.dataRoot)
        let stamp = ISO8601DateFormatter().string(from: generatedAt)
        let accounts = rows.map { row -> String in
            let weekly =
                row.weeklyUsed.map {
                    "{ \"usedPercent\": \($0), \"resetsAt\": \"2030-01-01T00:00:00Z\", \"source\": \"probe\" }"
                } ?? "null"
            let age = row.age.map { ", \"readingsAge\": \($0)" } ?? ""
            let role = row.label == "main" ? "main" : "pool"
            return """
                { "label": "\(row.label)", "role": "\(role)", "state": "\(row.state)",
                  "weekly": \(weekly)\(age) }
                """
        }
        let text = """
            { "schemaVersion": 1, "generatedAt": "\(stamp)", "banner": null,
              "next": { "all": { "label": null, "reason": "r" }, "fable": { "label": null, "reason": "r" } },
              "accounts": [ \(accounts.joined(separator: ",")) ] }
            """
        try writer.put(Data(text.utf8), folders: ["state"], name: "status.json")
    }

    /// A valid config whose refresh interval is `minutes`.
    func writeConfig(minutes: Int) throws {
        var config = Config(accounts: [
            Account(label: "main", kind: Kind.login, role: Role.main, email: "main@example.com")
        ])
        config.refresh.backgroundMinutes = minutes
        try NoFollowWriter(root: context.dataRoot).put(
            JSONEncoder().encode(config), folders: [], name: "config.json")
    }
}

/// The refresh loop on a clock a test moves: the wait is the seam, and each wait moves the clock
/// by the seconds the loop asked for.
extension MenuControllerTests {
    static let minute = 60.0

    @MainActor static func controller(_ fake: Fake, clock: StepClock, interval: Double? = nil)
        -> MenuController
    {
        var timing = MenuTiming()
        timing.refreshSecondsOverride = interval
        timing.statusPollSeconds = 1e9
        return MenuController(
            context: fake.context, runner: fake.runner, timing: timing, clock: { clock.now })
    }

    /// Runs the refresh loop for `minutes` of the stepped clock. `events` run when the clock first
    /// reaches their minute. Returns the minute of each `refresh` call, from the clock at the
    /// time the loop next waited, which is when that refresh ended: the clock stands still
    /// during one.
    @MainActor static func driveRefresh(
        _ controller: MenuController, _ fake: Fake, clock: StepClock, minutes: Double,
        events: [(at: Double, run: () throws -> Void)] = []
    ) async -> [Double] {
        let start = clock.now
        var pending = events.sorted { $0.at < $1.at }
        var seen = 0
        var times: [Double] = []
        controller.refreshWait = { seconds in
            let count = fake.calls().filter { $0 == "refresh" }.count
            let now = clock.now.timeIntervalSince(start) / minute
            if count > seen { times += Array(repeating: now, count: count - seen) }
            seen = count
            if now * minute + seconds > minutes * minute {
                withUnsafeCurrentTask { $0?.cancel() }
                return
            }
            clock.now = clock.now.addingTimeInterval(seconds)
            let reached = clock.now.timeIntervalSince(start) / minute
            while let next = pending.first, next.at <= reached + 1e-9 {
                pending.removeFirst()
                try? next.run()
            }
        }
        await Task { @MainActor in await controller.refreshLoop() }.value
        return times
    }

    static let t0 = SignInScheduleTests.start

    @Test @MainActor func aChangedIntervalCountsAtOnceNotAtTheNextWake() async throws {
        let fake = try Fake()
        try fake.writeConfig(minutes: 60)
        try fake.writeStatus(generatedAt: Self.t0)
        let clock = StepClock(Self.t0)
        let controller = Self.controller(fake, clock: clock)
        let times = await Self.driveRefresh(
            controller, fake, clock: clock, minutes: 16.5,
            events: [(5, { try fake.writeConfig(minutes: 15) })])
        #expect(times.count == 1 && (15...16).contains(times[0]), "\(times)")
    }

    @Test @MainActor func aLongerIntervalHoldsTheRefreshBack() async throws {
        let fake = try Fake()
        try fake.writeConfig(minutes: 15)
        try fake.writeStatus(generatedAt: Self.t0)
        let clock = StepClock(Self.t0)
        let controller = Self.controller(fake, clock: clock)
        let times = await Self.driveRefresh(
            controller, fake, clock: clock, minutes: 80,
            events: [(10, { try fake.writeConfig(minutes: 60) })])
        #expect(times.count == 1 && (60...61).contains(times[0]), "\(times)")
    }

    @Test @MainActor func aFailedRefreshIsTriedAgainAfterFiveAndTenMinutesThenAfterTheInterval()
        async throws
    {
        let fake = try Fake(refreshExit: 1, refreshError: "refresh failed: probe timed out")
        try fake.writeConfig(minutes: 60)
        let clock = StepClock(Self.t0)
        let controller = Self.controller(fake, clock: clock)
        let times = await Self.driveRefresh(controller, fake, clock: clock, minutes: 72)
        #expect(times.count == 4, "\(times)")
        if times.count == 4 {
            #expect(times[0] == 0 && times[1] == 5 && times[2] == 10)
            #expect((70...71).contains(times[3]))
        }
    }

    @Test @MainActor func aRetryThatSucceedsGoesBackToTheInterval() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: "refresh failed: probe timed out")
        try fake.writeConfig(minutes: 60)
        let clock = StepClock(Self.t0)
        let controller = Self.controller(fake, clock: clock)
        let times = await Self.driveRefresh(
            controller, fake, clock: clock, minutes: 80,
            events: [(2, { try fake.refreshSucceeds() })])
        #expect(times.count == 3, "\(times)")
        if times.count == 3 {
            #expect(times[0] == 0 && times[1] == 5)
            #expect((65...66).contains(times[2]))
        }
        #expect(controller.refreshState == .idle)
    }

    @Test @MainActor func aShortIntervalLimitsTheRetryDelay() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: "refresh failed: probe timed out")
        try fake.writeConfig(minutes: 2)
        let clock = StepClock(Self.t0)
        let controller = Self.controller(fake, clock: clock)
        let times = await Self.driveRefresh(controller, fake, clock: clock, minutes: 3)
        #expect(times == [0, 2])
    }

    @Test @MainActor func aRefreshTheToolRejectsIsNotTriedAgain() async throws {
        typealias Tool = ToolInterfaceTests.FakeTool
        let tool = try Tool(version: Tool.later, body: "echo '\(Tool.rc1Usage)' >&2\nexit 1")
        let clock = StepClock(Self.t0)
        var timing = MenuTiming()
        timing.statusPollSeconds = 1e9
        let controller = MenuController(
            context: tool.context, runner: tool.runner, timing: timing, clock: { clock.now })
        var waits = 0
        controller.refreshWait = { seconds in
            waits += 1
            if waits > 30 {
                withUnsafeCurrentTask { $0?.cancel() }
                return
            }
            clock.now = clock.now.addingTimeInterval(seconds)
        }
        await Task { @MainActor in await controller.refreshLoop() }.value
        guard case .rejected = controller.refreshState else {
            Issue.record("expected a rejection")
            return
        }
        #expect(tool.calls().filter { $0.hasPrefix("refresh") }.count == 1)
    }

    /// A click's refresh that is still running when the timer falls due counts as this interval's
    /// refresh: the loop neither spins at 20 wakes a second nor starts a second one after it.
    @Test @MainActor func aRefreshDueWhileAClickRunsNeitherSpinsNorStartsASecondOne() async throws {
        let fake = try Fake()
        try fake.writeConfig(minutes: 60)
        try fake.writeStatus(generatedAt: Self.t0)
        try fake.holdRefresh()
        let clock = StepClock(Self.t0)
        let controller = Self.controller(fake, clock: clock)
        var waits: [Double] = []
        var click: Task<Void, Never>?
        controller.refreshWait = { seconds in
            waits.append(seconds)
            switch waits.count {
            case 1:
                clock.now = clock.now.addingTimeInterval(59 * Self.minute)
                click = Task { await controller.refreshNow() }
                _ = await Self.waitFor(MainActorWait.ceiling) {
                    controller.refreshState == .running
                }
            case 2:
                clock.now = clock.now.addingTimeInterval(2 * Self.minute)
            case 3:
                try? fake.releaseRefresh()
                await click?.value
                clock.now = clock.now.addingTimeInterval(seconds)
            case 4:
                clock.now = clock.now.addingTimeInterval(seconds)
            default:
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await Task { @MainActor in await controller.refreshLoop() }.value
        #expect(waits.count >= 3 && waits[2] >= 1, "\(waits)")
        #expect(fake.calls().filter { $0 == "refresh" }.count == 1, "\(fake.calls())")
    }

    /// A click on one engine that runs when the timer falls due is not the full refresh: the full
    /// one still starts at the first wake after it, and the loop waits a normal wake meanwhile.
    @Test @MainActor func aRefreshDueWhileAnEngineClickRunsStillRunsAfterIt() async throws {
        let fake = try Fake()
        try fake.writeConfig(minutes: 60)
        try fake.writeStatus(generatedAt: Self.t0)
        try fake.holdRefresh()
        let clock = StepClock(Self.t0)
        let controller = Self.controller(fake, clock: clock)
        var waits: [Double] = []
        var click: Task<Void, Never>?
        controller.refreshWait = { seconds in
            waits.append(seconds)
            switch waits.count {
            case 1:
                clock.now = clock.now.addingTimeInterval(59 * Self.minute)
                click = Task { await controller.refreshEngine(Engine.antigravity) }
                _ = await Self.waitFor(MainActorWait.ceiling) {
                    controller.refreshState == .running
                }
            case 2:
                clock.now = clock.now.addingTimeInterval(2 * Self.minute)
            case 3:
                try? fake.releaseRefresh()
                await click?.value
                clock.now = clock.now.addingTimeInterval(seconds)
            default:
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await Task { @MainActor in await controller.refreshLoop() }.value
        #expect(waits.count >= 3 && waits[2] >= 1, "\(waits)")
        #expect(fake.calls().filter { $0 == "refresh" }.count == 1, "\(fake.calls())")
        #expect(
            fake.calls().filter { $0 == "refresh --engine antigravity" }.count == 1,
            "\(fake.calls())")
    }

    @Test @MainActor func anAccountThatBecomesReadableGetsAReadingWithinAMinute() async throws {
        let fake = try Fake()
        try fake.writeConfig(minutes: 60)
        let rows = [
            Fake.Row(label: "main", age: 60),
            Fake.Row(label: "work", state: "login_rejected", weeklyUsed: nil),
        ]
        try fake.writeStatus(generatedAt: Self.t0, rows: rows)
        let clock = StepClock(Self.t0)
        let controller = Self.controller(fake, clock: clock)
        let times = await Self.driveRefresh(
            controller, fake, clock: clock, minutes: 80,
            events: [
                (
                    10,
                    {
                        try fake.writeStatus(
                            generatedAt: Self.t0 + 10 * Self.minute,
                            rows: [rows[0], Fake.Row(label: "work", weeklyUsed: nil)])
                    }
                )
            ])
        #expect(times.count == 2 && (10...11).contains(times[0]), "\(times)")
        if times.count == 2 { #expect((70...71).contains(times[1]), "\(times)") }
    }

    @Test @MainActor func anAccountThatStaysInErrorStartsNoExtraRefresh() async throws {
        let fake = try Fake()
        try fake.writeConfig(minutes: 60)
        let rows = [
            Fake.Row(label: "main", age: 60),
            Fake.Row(label: "work", state: "login_rejected", weeklyUsed: nil),
        ]
        try fake.writeStatus(generatedAt: Self.t0, rows: rows)
        let clock = StepClock(Self.t0)
        let controller = Self.controller(fake, clock: clock)
        let times = await Self.driveRefresh(controller, fake, clock: clock, minutes: 59)
        #expect(times.isEmpty, "\(times)")
    }

    @Test @MainActor func aSetupThatEndsAfterTheFailedRefreshGetsOneRefreshAtOnce() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError)
        let clock = StepClock(Self.t0)
        let controller = Self.controller(fake, clock: clock)
        let times = await Self.driveRefresh(
            controller, fake, clock: clock, minutes: 4,
            events: [
                (
                    2,
                    {
                        try fake.writeConfig(minutes: 60)
                        try fake.writeStatus(
                            generatedAt: Self.t0 + 2 * Self.minute,
                            rows: [Fake.Row(weeklyUsed: nil)])
                    }
                )
            ])
        #expect(times.count == 2 && (2...3).contains(times[1]), "\(times)")
    }

    /// The launch rule: which rows make the launch refresh run, with the interval at an hour.
    @Test(
        arguments: [
            ([Fake.Row(age: 60), Fake.Row(label: "work", age: 200_000)], true),
            ([Fake.Row(age: 60), Fake.Row(label: "work", age: 3000)], false),
            ([Fake.Row(age: 3000)], false),
            ([Fake.Row(age: 60), Fake.Row(label: "work", state: "ended", age: 200_000)], false),
            ([Fake.Row()], false),
            ([Fake.Row(weeklyUsed: nil)], true),
        ] as [([Fake.Row], Bool)])
    @MainActor func theLaunchRefreshLooksAtEachReadingNotOnlyAtTheFile(
        rows: [Fake.Row], runs: Bool
    ) async throws {
        let fake = try Fake()
        try fake.writeConfig(minutes: 60)
        try fake.writeStatus(generatedAt: Date(), rows: rows)
        let controller = MenuController(
            context: fake.context, runner: fake.runner,
            timing: {
                var timing = MenuTiming()
                timing.refreshSecondsOverride = 3600
                return timing
            }())
        controller.refreshWait = { _ in withUnsafeCurrentTask { $0?.cancel() } }
        await Task { @MainActor in await controller.refreshLoop() }.value
        #expect(fake.calls().contains("refresh") == runs)
    }

    @Test @MainActor func aFileThatIsTwentyMinutesOldAndHoldsAReadingNearTheLimitRefreshes()
        async throws
    {
        let fake = try Fake()
        try fake.writeConfig(minutes: 60)
        try fake.writeStatus(
            generatedAt: Date().addingTimeInterval(-1200), rows: [Fake.Row(age: 3000)])
        let controller = MenuController(
            context: fake.context, runner: fake.runner,
            timing: {
                var timing = MenuTiming()
                timing.refreshSecondsOverride = 3600
                return timing
            }())
        controller.refreshWait = { _ in withUnsafeCurrentTask { $0?.cancel() } }
        await Task { @MainActor in await controller.refreshLoop() }.value
        #expect(fake.calls().contains("refresh"))
    }
}

extension MenuControllerTests {
    /// A status the tool writes once Fable shows: the setting on and a Fable reading in the row.
    static let withFable = """
        { "schemaVersion": 1, "generatedAt": "2030-01-01T00:00:00Z", "banner": null,
          "settings": { "showFable": true },
          "next": { "all": { "label": null, "reason": "r" }, "fable": { "label": null, "reason": "r" } },
          "accounts": [ { "label": "main", "role": "main", "state": "ok",
            "weekly": { "usedPercent": 10, "resetsAt": "2030-01-01T00:00:00Z", "source": "probe" },
            "fable": { "usedPercent": 5, "resetsAt": "2030-01-01T00:00:00Z", "source": "probe" } } ] }
        """

    @Test @MainActor func aChangeInTheWindowShowsInTheMenuWithNoTimedRead() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: Self.t0)
        try fake.rebuildOnConfig(Self.withFable)
        let controller = MenuController(context: fake.context, runner: fake.runner)
        let vm = ManageViewModel(context: fake.context, runner: fake.runner)
        vm.afterRun = { [controller] _, _ in controller.reload() }
        func fable() -> MeterModel? {
            guard case .accounts(let accounts) = controller.screen,
                case .meters(let meters) = accounts.rows.first?.body
            else { return nil }
            return meters.fable
        }
        #expect(fable() == nil)
        await vm.setShowFable(true)
        #expect(fable() != nil)
    }
}
