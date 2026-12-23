import Foundation
import Testing

@testable import Core

/// A clock a test moves.
final class StepClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ start: Date) { value = start }

    var now: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

@Suite struct SignInScheduleTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    static let hour = 3600.0

    /// Offsets from the last run, in seconds, around each boundary: the hour, the day, and the
    /// same distances backwards.
    static let gaps: [Double] = [
        0, 1, 60, 3599, 3600, 3601, 12 * 3600, 86_399, 86_400, 86_401, 90_000, 7 * 86_400,
        -1, -3599, -3600, -3601, -86_399, -86_400, -86_401, -7 * 86_400,
    ]

    @Test func aCheckThatNeverRanIsDueAtAnyTime() {
        for offset in [0.0, 1, 3600, 1e9] {
            #expect(
                SignInSchedule.due(
                    now: Self.start.addingTimeInterval(offset), lastRun: nil,
                    intervalSeconds: 86_400))
        }
    }

    @Test func theDailyRuleOverAGridOfGaps() {
        for gap in Self.gaps {
            let due = SignInSchedule.due(
                now: Self.start.addingTimeInterval(gap), lastRun: Self.start,
                intervalSeconds: 86_400)
            #expect(due == (gap >= 86_400 || gap <= -86_400), "gap \(gap)")
        }
    }

    @Test func noIntervalIsShorterThanAnHour() {
        for interval in [0.0, 1, 60, 3599, 3600, 7200] {
            for gap in Self.gaps {
                let due = SignInSchedule.due(
                    now: Self.start.addingTimeInterval(gap), lastRun: Self.start,
                    intervalSeconds: interval)
                let floor = max(interval, 3600)
                #expect(due == (gap >= floor || gap <= -floor), "interval \(interval) gap \(gap)")
            }
        }
    }
}

extension MenuControllerTests {
    @MainActor static func controller(
        _ fake: Fake, clock: StepClock, center: SignInNoticeCenter? = nil,
        checkSeconds: Double? = nil, checkTimeout: Double? = nil, refreshTimeout: Double? = nil
    ) -> MenuController {
        var timing = MenuTiming()
        if let checkSeconds { timing.signInCheckSeconds = checkSeconds }
        if let checkTimeout { timing.signInTimeoutSeconds = checkTimeout }
        if let refreshTimeout { timing.refreshTimeoutSeconds = refreshTimeout }
        timing.refreshSecondsOverride = 3600
        timing.statusPollSeconds = 3600
        return MenuController(
            context: fake.context, runner: fake.runner, timing: timing,
            clock: { clock.now }, signInNotices: center)
    }

    /// Runs the sign-in loop with its wait stepped through `times`: each wait moves the clock to
    /// the next time, and the wait after the last one ends the loop before it checks. Returns the
    /// tool's calls after each time's pass.
    @MainActor static func drive(
        _ controller: MenuController, _ fake: Fake, clock: StepClock, times: [Date]
    ) async -> [Int] {
        var index = 0
        var counts: [Int] = []
        controller.signInWait = {
            if index > 0 { counts.append(fake.calls().count) }
            if index == times.count {
                withUnsafeCurrentTask { $0?.cancel() }
                return
            }
            clock.now = times[index]
            index += 1
        }
        await controller.signInLoop()
        return counts
    }
}

extension MenuControllerTests {
    @Test @MainActor func theDailyCheckRunsOnlySigninCheckAndOnceADay() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: SignInScheduleTests.start)
        let t0 = SignInScheduleTests.start
        let clock = StepClock(t0)
        let controller = Self.controller(fake, clock: clock)
        let minute = 60.0
        let times = [
            t0, t0 + 5 * minute, t0 + 3600, t0 + 23 * 3600, t0 + 86_400 - 1, t0 + 86_400,
            t0 + 86_400 + 600, t0 + 2 * 86_400 - 1, t0 + 2 * 86_400 + 5,
        ]
        let counts = await Self.drive(controller, fake, clock: clock, times: times)
        #expect(counts == [1, 1, 1, 1, 1, 2, 2, 2, 3])
        #expect(Set(fake.calls()) == ["signin-check"])
    }

    @Test @MainActor func aClockStepForwardOrBackBeyondADayChecksAgainAndASmallOneDoesNot()
        async throws
    {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: SignInScheduleTests.start)
        let t0 = SignInScheduleTests.start
        let clock = StepClock(t0)
        let controller = Self.controller(fake, clock: clock)
        let times = [
            t0,
            t0 - 3600,  // back an hour: no check
            t0 + 7 * 86_400,  // a week ahead: check
            t0 + 7 * 86_400 - 2 * 86_400,  // two days back: check
            t0 + 7 * 86_400 - 2 * 86_400 + 60,  // a minute on: no check
        ]
        let counts = await Self.drive(controller, fake, clock: clock, times: times)
        #expect(counts == [1, 1, 2, 3, 3])
        #expect(Set(fake.calls()) == ["signin-check"])
    }

    @Test @MainActor func noCheckRunsWhileTheAppsOwnRefreshIsRunning() async throws {
        let fake = try Fake(first: .holdOnceSetUp)
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: SignInScheduleTests.start)
        let clock = StepClock(SignInScheduleTests.start)
        // Held commands end only as late as the fake holds them, so a busy main actor cannot end
        // one before the test lets it go.
        let controller = Self.controller(
            fake, clock: clock, refreshTimeout: MainActorWait.ceiling)
        let refresh = Task { await controller.refreshNow() }
        #expect(
            await Self.waitFor(MainActorWait.ceiling) { controller.refreshState == .running },
            "timed out waiting")
        await controller.checkSignInsIfDue()
        #expect(!fake.calls().contains("signin-check"))
        try fake.release()
        await refresh.value
        // The skipped check did not count as a run, so the next pass makes it.
        await controller.checkSignInsIfDue()
        #expect(fake.calls().filter { $0 == "signin-check" }.count == 1)
        await controller.checkSignInsIfDue()
        #expect(fake.calls().filter { $0 == "signin-check" }.count == 1)
    }

    @Test @MainActor func theResultOnlyReloadsTheScreen() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        let clock = StepClock(SignInScheduleTests.start)
        let controller = Self.controller(fake, clock: clock)
        if case .accounts = controller.screen { Issue.record("expected no accounts yet") }
        try fake.writeStatus(generatedAt: SignInScheduleTests.start)
        await controller.checkSignInsIfDue()
        if case .accounts(let a) = controller.screen {
            #expect(a.rows.map(\.label) == ["main"])
        } else {
            Issue.record("the check did not reload the screen")
        }
        #expect(fake.calls() == ["signin-check"])
        #expect(controller.refreshState == .idle)
    }

    @Test @MainActor func startQueuesTheLoopWithoutRunningItAtOnce() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: Date())
        var timing = MenuTiming()
        timing.refreshSecondsOverride = 3600
        timing.statusPollSeconds = 3600
        timing.signInPollSeconds = 3600
        let controller = MenuController(context: fake.context, runner: fake.runner, timing: timing)
        // The loop reaches its wait before any check; the wait never ends, so none can run.
        var reached = false
        controller.signInWait = {
            reached = true
            try? await Task.sleep(for: .seconds(3600))
        }
        controller.start()
        #expect(await Self.waitFor(MainActorWait.ceiling) { reached }, "timed out waiting")
        controller.stop()
        #expect(!fake.calls().contains("signin-check"))
    }

    static func writeStatus(_ fake: Fake, _ account: String) throws {
        let text = """
            { "schemaVersion": 1, "generatedAt": "2026-12-09T11:59:00Z", "banner": null,
              "accounts": [ \(account) ] }
            """
        try NoFollowWriter(root: fake.context.dataRoot).put(
            Data(text.utf8), folders: ["state"], name: "status.json")
    }

    /// The call the app makes for the sign-in of the default fixture.
    static let notedMain = "signin-noted main --ends-at 2027-01-04T00:00:00Z"

    static func notedCalls(_ fake: Fake) -> [String] {
        fake.calls().filter { $0.hasPrefix("signin-noted") }
    }

    @Test @MainActor func aWarningPostsOnceAndTheToolIsToldOnceAcrossManyReloads() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        let notifier = RecordingNotifier()
        let controller = Self.controller(
            fake, clock: StepClock(SignInFixtures.now),
            center: SignInNoticeCenter(notifier: notifier))
        try Self.writeStatus(fake, SignInFixtures.account(level: "warning"))
        for _ in 0..<4 { controller.reload() }
        #expect(
            await Self.waitFor(MainActorWait.ceiling) { Self.notedCalls(fake).count == 1 },
            "timed out waiting")
        // A call starts only for a notice posted by a reload, so the count is final at once.
        for _ in 0..<4 { controller.reload() }
        #expect(notifier.delivered.count == 1)
        #expect(Self.notedCalls(fake) == [Self.notedMain])
    }

    @Test @MainActor func aNoticeMacOSRefusesIsNotRecordedAndTheNextStartTriesItAgain()
        async throws
    {
        let fake = try Fake()
        try fake.writeConfig()
        let refused = RecordingNotifier()
        refused.shown = false
        let center = SignInNoticeCenter(notifier: refused)
        let controller = Self.controller(
            fake, clock: StepClock(SignInFixtures.now), center: center)
        try Self.writeStatus(fake, SignInFixtures.account(level: "error"))
        controller.reload()
        #expect(
            await Self.waitFor(MainActorWait.ceiling) { refused.delivered.count == 1 },
            "timed out waiting")
        // Later reads of the same status ask macOS no more in this process.
        for _ in 0..<3 {
            controller.reload()
            await Task { @MainActor in }.value
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(fake.calls().isEmpty)
        #expect(center.pending.isEmpty)
        #expect(refused.delivered.count == 1)
        // A new process, with a notifier that shows the notice: one notice and one call.
        let shown = RecordingNotifier()
        let next = Self.controller(
            fake, clock: StepClock(SignInFixtures.now),
            center: SignInNoticeCenter(notifier: shown))
        next.reload()
        #expect(
            await Self.waitFor(MainActorWait.ceiling) { Self.notedCalls(fake) == [Self.notedMain] },
            "timed out waiting")
        #expect(shown.delivered.count == 1)
    }

    /// Holds each notice until the test answers, as macOS does while a permission question is
    /// open.
    @MainActor final class OpenQuestion: SignInNotifier {
        var asked = 0
        var answer: CheckedContinuation<Bool, Never>?
        func deliver(_ notice: SignInNotice) async -> Bool {
            asked += 1
            return await withCheckedContinuation { answer = $0 }
        }
    }

    @Test @MainActor func anOpenPermissionQuestionNeverHoldsARefresh() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        let question = OpenQuestion()
        let controller = Self.controller(
            fake, clock: StepClock(SignInFixtures.now),
            center: SignInNoticeCenter(notifier: question))
        try Self.writeStatus(fake, SignInFixtures.account(level: "error"))
        controller.reload()
        #expect(
            await Self.waitFor(MainActorWait.ceiling) { question.answer != nil },
            "timed out waiting")
        await controller.refreshNow()
        #expect(controller.refreshState == .idle)
        #expect(fake.calls() == ["refresh"])
        controller.reload()
        #expect(question.asked == 1)
        question.answer?.resume(returning: true)
        #expect(
            await Self.waitFor(MainActorWait.ceiling) {
                Self.notedCalls(fake) == [Self.notedMain]
            }, "timed out waiting")
    }

    @Test @MainActor func aStatusWithNoEndWhileTheRecordIsInFlightStillMakesTheCall() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        let notifier = RecordingNotifier()
        let center = SignInNoticeCenter(notifier: notifier)
        let controller = Self.controller(
            fake, clock: StepClock(SignInFixtures.now), center: center)
        let warning = SignInFixtures.status([SignInFixtures.account(level: "warning")])
        let none = SignInFixtures.status([SignInFixtures.account(level: nil)])
        #expect(await center.process(warning) == ["main"])
        _ = await center.process(none)
        await controller.recordNotices(["main"])
        #expect(Self.notedCalls(fake) == [Self.notedMain])
    }

    @Test @MainActor func aRecordTheToolAlreadyHoldsPostsNothingAndRunsNothing() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        let notifier = RecordingNotifier()
        let controller = Self.controller(
            fake, clock: StepClock(SignInFixtures.now),
            center: SignInNoticeCenter(notifier: notifier))
        try Self.writeStatus(
            fake, SignInFixtures.account(level: "warning", notified: "2027-01-04T00:00:00Z"))
        controller.reload()
        #expect(notifier.delivered.isEmpty)
        #expect(fake.calls().isEmpty)
    }

    @Test @MainActor func aFailedRecordIsNotRepeatedThisSessionAndIsRetriedAtTheDailyCheck()
        async throws
    {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.noteFails(true)
        let notifier = RecordingNotifier()
        let center = SignInNoticeCenter(notifier: notifier)
        let clock = StepClock(SignInScheduleTests.start)
        let controller = Self.controller(fake, clock: clock, center: center)
        try Self.writeStatus(fake, SignInFixtures.account(level: "warning"))
        controller.reload()
        #expect(
            await Self.waitFor(MainActorWait.ceiling) { Self.notedCalls(fake).count == 1 },
            "timed out waiting")
        for _ in 0..<3 { controller.reload() }
        #expect(Self.notedCalls(fake).count == 1)
        #expect(notifier.delivered.count == 1)
        #expect(center.pending.keys.sorted() == ["main"])
        // The daily check runs signin-check and then tries the record again; it fails again.
        await controller.checkSignInsIfDue()
        #expect(Self.notedCalls(fake).count == 2)
        #expect(center.pending.keys.sorted() == ["main"])
        // The next day it works, and nothing waits any more.
        try fake.noteFails(false)
        clock.now = SignInScheduleTests.start.addingTimeInterval(86_400 + 5)
        await controller.checkSignInsIfDue()
        #expect(Self.notedCalls(fake).count == 3)
        #expect(center.pending.isEmpty)
        #expect(notifier.delivered.count == 1)
        #expect(
            fake.calls() == [
                Self.notedMain, "signin-check", Self.notedMain, "signin-check",
                Self.notedMain,
            ])
    }

    @Test @MainActor func aSignInAgainPostsAndRecordsTheNewEnd() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        let notifier = RecordingNotifier()
        let controller = Self.controller(
            fake, clock: StepClock(SignInFixtures.now),
            center: SignInNoticeCenter(notifier: notifier))
        try Self.writeStatus(fake, SignInFixtures.account(level: "warning"))
        controller.reload()
        #expect(
            await Self.waitFor(MainActorWait.ceiling) { Self.notedCalls(fake).count == 1 },
            "timed out waiting")
        try Self.writeStatus(
            fake, SignInFixtures.account(level: "warning", endsAt: "2027-12-30T00:00:00Z"))
        controller.reload()
        #expect(
            await Self.waitFor(MainActorWait.ceiling) { Self.notedCalls(fake).count == 2 },
            "timed out waiting")
        #expect(notifier.delivered.count == 2)
    }

    @Test @MainActor func noRecordRunsForAnAccountWhoseLabelTheToolWouldRefuse() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        let center = SignInNoticeCenter(notifier: RecordingNotifier())
        let controller = Self.controller(
            fake, clock: StepClock(SignInFixtures.now),
            center: center)
        try Self.writeStatus(fake, SignInFixtures.account(label: "Bad Label", level: "warning"))
        controller.reload()
        #expect(center.pending.isEmpty)
        #expect(fake.calls().isEmpty)
    }

    static func checkCalls(_ fake: Fake) -> Int {
        fake.calls().filter { $0 == "signin-check" }.count
    }

    @Test @MainActor func aFailedCheckIsRetriedAfterAnHourAndAGoodOneAfterADay() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: SignInScheduleTests.start)
        let t0 = SignInScheduleTests.start
        let clock = StepClock(t0)
        let controller = Self.controller(fake, clock: clock)
        try fake.checkFails(true)
        // (offset from t0, checks made so far after that pass)
        let failing: [(Double, Int)] = [
            (0, 1), (60, 1), (3599, 1), (3600, 2), (3600 + 3599, 2), (7200, 3), (7200 + 60, 3),
        ]
        for (offset, count) in failing {
            clock.now = t0 + offset
            await controller.checkSignInsIfDue()
            #expect(Self.checkCalls(fake) == count, "failing, offset \(offset)")
        }
        // It works at the next retry, and then waits a day from that run.
        try fake.checkFails(false)
        let good = t0 + 3 * 3600
        let passes: [(Double, Int)] = [
            (0, 4), (3600, 4), (23 * 3600, 4), (86_400 - 1, 4), (86_400, 5), (86_400 + 3600, 5),
        ]
        for (offset, count) in passes {
            clock.now = good + offset
            await controller.checkSignInsIfDue()
            #expect(Self.checkCalls(fake) == count, "good, offset \(offset)")
        }
        // A later failure goes back to hourly.
        try fake.checkFails(true)
        clock.now = good + 2 * 86_400
        await controller.checkSignInsIfDue()
        #expect(Self.checkCalls(fake) == 6)
        clock.now = good + 2 * 86_400 + 3600
        await controller.checkSignInsIfDue()
        #expect(Self.checkCalls(fake) == 7)
        #expect(Set(fake.calls()) == ["signin-check"])
    }

    @Test @MainActor func aCheckThatTimesOutIsRetriedAfterAnHour() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: SignInScheduleTests.start)
        let t0 = SignInScheduleTests.start
        let clock = StepClock(t0)
        let controller = Self.controller(fake, clock: clock, checkTimeout: 0.3)
        try fake.holdCheck(true)
        await controller.checkSignInsIfDue()
        #expect(Self.checkCalls(fake) == 1)
        clock.now = t0 + 3599
        await controller.checkSignInsIfDue()
        #expect(Self.checkCalls(fake) == 1)
        clock.now = t0 + 3600
        await controller.checkSignInsIfDue()
        #expect(Self.checkCalls(fake) == 2)
    }

    @Test @MainActor func aCheckNeverRunsMoreThanOnceAnHourWhateverTheTimingSays() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: SignInScheduleTests.start)
        let t0 = SignInScheduleTests.start
        let clock = StepClock(t0)
        for failing in [false, true] {
            try fake.checkFails(failing)
            let controller = Self.controller(fake, clock: clock, checkSeconds: 1)
            let before = Self.checkCalls(fake)
            for offset in [0.0, 1, 60, 3599, 3600, 3601, 7199, 7200] {
                clock.now = t0 + offset
                await controller.checkSignInsIfDue()
            }
            #expect(Self.checkCalls(fake) - before == 3, "failing \(failing)")
        }
    }

    @Test @MainActor func aRefreshAskedDuringACheckStartsWhenTheCheckEnds() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: SignInScheduleTests.start)
        let controller = Self.controller(
            fake, clock: StepClock(SignInScheduleTests.start), checkTimeout: MainActorWait.ceiling)
        try fake.holdCheck(true)
        let check = Task { await controller.checkSignInsIfDue() }
        #expect(
            await Self.waitFor(MainActorWait.ceiling) { fake.calls() == ["signin-check"] },
            "timed out waiting")
        // Two asks in the window: neither is dropped, and only one refresh runs.
        let first = Task { await controller.refreshNow() }
        let second = Task { await controller.refreshNow() }
        try fake.releaseCheck()
        await check.value
        await first.value
        await second.value
        // The fake logs the end of a held check, so a refresh begun during it would log before it.
        #expect(fake.calls() == ["signin-check", "signin-check-done", "refresh"])
        #expect(controller.refreshState == .idle)
    }

    @Test @MainActor func aRefreshAskedDuringACheckShowsItRunningAtOnceAndAsksOnce() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: SignInScheduleTests.start)
        let controller = Self.controller(
            fake, clock: StepClock(SignInScheduleTests.start), checkTimeout: MainActorWait.ceiling)
        try fake.holdCheck(true)
        let check = Task { await controller.checkSignInsIfDue() }
        #expect(
            await Self.waitFor(MainActorWait.ceiling) { fake.calls() == ["signin-check"] },
            "timed out waiting")
        let first = Task { await controller.refreshNow() }
        // The main actor runs jobs in the order they were queued, so the ask has begun by now.
        let running = await Task { controller.refreshState == .running }.value
        #expect(running)
        #expect(fake.calls() == ["signin-check"])
        // A second click starts nothing more, and a read of the files does not end the wait.
        let second = Task { await controller.refreshNow() }
        controller.reload()
        #expect(controller.refreshState == .running)
        try fake.releaseCheck()
        await check.value
        await first.value
        await second.value
        #expect(fake.calls() == ["signin-check", "signin-check-done", "refresh"])
        #expect(controller.refreshState == .idle)
    }

    @Test @MainActor func aCheckThatComesDueDuringARefreshWaitsForItAndNothingElseRuns()
        async throws
    {
        let fake = try Fake(first: .holdOnceSetUp)
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: SignInScheduleTests.start)
        let clock = StepClock(SignInScheduleTests.start)
        let controller = Self.controller(
            fake, clock: clock, refreshTimeout: MainActorWait.ceiling)
        let refresh = Task { await controller.refreshNow() }
        #expect(
            await Self.waitFor(MainActorWait.ceiling) { fake.calls() == ["refresh"] },
            "timed out waiting")
        for _ in 0..<3 {
            clock.now += 86_400
            await controller.checkSignInsIfDue()
        }
        #expect(fake.calls() == ["refresh"])
        try fake.release()
        await refresh.value
        await controller.checkSignInsIfDue()
        #expect(fake.calls() == ["refresh", "signin-check"])
    }

    @Test @MainActor func aSecondCheckNeverStartsWhileOneRuns() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: SignInScheduleTests.start)
        let clock = StepClock(SignInScheduleTests.start)
        let controller = Self.controller(fake, clock: clock, checkTimeout: MainActorWait.ceiling)
        try fake.holdCheck(true)
        let check = Task { await controller.checkSignInsIfDue() }
        #expect(
            await Self.waitFor(MainActorWait.ceiling) { Self.checkCalls(fake) == 1 },
            "timed out waiting")
        // Due again by the clock, yet the first is still running.
        clock.now += 3 * 86_400
        await controller.checkSignInsIfDue()
        #expect(Self.checkCalls(fake) == 1)
        try fake.releaseCheck()
        await check.value
        #expect(Self.checkCalls(fake) == 1)
    }

    @Test @MainActor func aRefreshWithNoCheckRunningStartsAtOnce() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        let controller = Self.controller(fake, clock: StepClock(SignInScheduleTests.start))
        await controller.refreshNow()
        #expect(fake.calls() == ["refresh"])
    }

    @Test @MainActor func aRecordStillInFlightDoesNotClearTheNewSignInsEntry() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.holdNoted(true)
        let notifier = RecordingNotifier()
        let center = SignInNoticeCenter(notifier: notifier)
        let controller = Self.controller(
            fake, clock: StepClock(SignInFixtures.now), center: center,
            checkTimeout: MainActorWait.ceiling)
        let first = "2027-01-04T00:00:00Z"
        let second = "2027-12-30T00:00:00Z"
        // The first notice is posted and its record is running, held in the tool.
        let firstStatus = SignInFixtures.status([SignInFixtures.account(level: "warning")])
        #expect(await center.process(firstStatus) == ["main"])
        let inFlight = Task { await controller.recordNotices(["main"]) }
        #expect(
            await Self.waitFor(MainActorWait.ceiling) {
                Self.notedCalls(fake) == ["signin-noted main --ends-at \(first)"]
            },
            "timed out waiting")
        // The person signs in again: the new end posts and waits for its own record.
        let again = SignInFixtures.status([
            SignInFixtures.account(level: "warning", endsAt: second)
        ])
        #expect(await center.process(again) == ["main"])
        // The first record ends after that. It must leave the new entry alone.
        try fake.releaseNoted()
        await inFlight.value
        #expect(center.pending.keys.sorted() == ["main"])
        await controller.recordNotices(["main"])
        #expect(
            Self.notedCalls(fake) == [
                "signin-noted main --ends-at \(first)", "signin-noted main --ends-at \(second)",
            ])
        #expect(center.pending.isEmpty)
        #expect(notifier.delivered.count == 2)
    }
}
