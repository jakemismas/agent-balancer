import Foundation
import Testing

@testable import Core

/// The window length rules sit beside the window names, and every list of the picker's windows is
/// `WindowName.picker`.
@Suite struct WindowRulesTests {
    @Test func eachKindOfWindowNameHasItsLength() {
        #expect(ResetBounds.horizon(for: WindowName.fiveHour) == 5 * 3_600)
        #expect(ResetBounds.horizon(for: WindowName.sevenDay) == 7 * 86_400)
        #expect(ResetBounds.horizon(for: "seven_day_opus") == 7 * 86_400)
        #expect(ResetBounds.horizon(for: WindowName.fable) == 7 * 86_400)
        #expect(ResetBounds.horizon(for: "monthly_extra") == 31 * 86_400)
    }

    @Test func theBoundsUseTheRulesBesideTheNames() {
        for name in [WindowName.fiveHour, WindowName.sevenDay, "seven_day_opus", "monthly_extra"] {
            #expect(ResetBounds.horizon(for: name) == WindowName.length(of: name), "\(name)")
        }
        #expect(WindowName.fiveHourLength == 5 * 3_600)
        #expect(WindowName.weeklyLength == 7 * 86_400)
        #expect(WindowName.otherLength == 31 * 86_400)
        #expect(WindowName.weeklyPrefix == WindowName.sevenDay)
    }

    @Test func aStoredWindowOutlivesTheLongestResetItMayHold() {
        #expect(ReadingMerge.evictAfter > 31 * 86_400 + 2 * ResetBounds.slack)
        #expect(ReadingMerge.evictAfter > WindowName.otherLength + 2 * ResetBounds.slack)
    }

    /// A pick or a refresh leaves a younger reading alone, so with the defaults the probe after a
    /// low reading comes late enough to decide.
    @Test func theNextProbeOfAPickOrARefreshIsLateEnoughToConfirmAnEarlyReset() {
        #expect(ReadingMerge.earlyResetGap == 5 * 60)
        #expect(ReadingMerge.earlyResetGap <= Double(PickerSettings().maxReadingAgeMinutes) * 60)
        #expect(ReadingMerge.earlyResetGap <= Double(RefreshSettings().backgroundMinutes) * 60)
    }

    @Test func aReplyAndAStoredReadingKeepTheSameNumberOfOtherWindows() {
        #expect(WindowName.maxOthers == 14)
        #expect(ProbeReader.maxOtherWindows == WindowName.maxOthers)
        #expect(ReadingMerge.maxStoredOtherWindows == WindowName.maxOthers)
    }

    @Test func thePickersWindowsAreTheTwoTheListsNamed() {
        #expect(WindowName.picker == Set([WindowName.fiveHour, WindowName.sevenDay]))
        #expect(WindowName.picker == ["five_hour", "seven_day"])
    }

    @Test func aPassedResetInEitherPickerWindowAsksForAProbe() {
        let now = Date()
        let read = now.addingTimeInterval(-120)
        func reading(_ resets: [String: TimeInterval?]) -> Reading {
            var windows: [String: WindowReading] = [:]
            for (name, offset) in resets {
                windows[name] = WindowReading(
                    usedPercent: 10, resetsAt: offset.map { now.addingTimeInterval($0) },
                    readAt: read)
            }
            return Reading(readAt: read, windows: windows)
        }
        let five = WindowName.fiveHour
        let week = WindowName.sevenDay
        #expect(PickService.windowReset(reading([five: -1, week: 3_600]), now: now))
        #expect(PickService.windowReset(reading([five: 3_600, week: 0]), now: now))
        #expect(!PickService.windowReset(reading([five: 3_600, week: 3_600]), now: now))
        #expect(!PickService.windowReset(reading([five: nil, week: nil]), now: now))
        #expect(
            !PickService.windowReset(
                reading(["seven_day_opus": -1, "monthly_extra": -1, week: 3_600]), now: now))
        #expect(!PickService.windowReset(Reading(readAt: read, windows: [:]), now: now))
    }

    @Test func aPickProbesAFreshReadingOnlyWhenAPickerWindowHasReset() throws {
        for passed in [false, true] {
            let t = try TestHome()
            try t.installFake()
            try t.fakeFixture(auth: "logged_in")
            try t.fakeProbe("ok.jsonl")
            var config = Config(accounts: [
                Account(
                    label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                    expectedPlanTier: "max_20x")
            ])
            config.fable.probe = false
            try ConfigStore(context: t.context).save(config)
            try HookRecord(context: t.context).record(.empty)
            let now = Date()
            let read = now.addingTimeInterval(-120)
            let weekReset = now.addingTimeInterval(passed ? -60 : 3 * 86_400)
            try ReadingStore(context: t.context).save(
                Reading(
                    readAt: read,
                    windows: [
                        WindowName.fiveHour: WindowReading(
                            usedPercent: 5, resetsAt: now.addingTimeInterval(3_600), readAt: read),
                        WindowName.sevenDay: WindowReading(
                            usedPercent: 40, resetsAt: weekReset, readAt: read),
                    ]), label: "main")
            _ = try PickService(context: t.context).pick(PickRequest())
            #expect(t.fakeLines("models.log").count == (passed ? 1 : 0), "reset passed: \(passed)")
        }
    }
}
