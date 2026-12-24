import Foundation
import Testing

@testable import Core

/// The pick fails closed at the main account's reserve edges, and each boundary of the pick is
/// pinned one step before, on, and one step past.
extension PickerTests {
    // MARK: The reserve line at its edges

    /// The line as it was before the empty-list and no-reset rules changed.
    static func formerReserveLine(_ reserve: Reserve, daysLeft: Double?) -> Double {
        let points = reserve.points.sorted { $0.daysLeft > $1.daysLeft }
        guard let first = points.first, let last = points.last else { return 0 }
        guard let d = daysLeft else { return Double(first.maxUsedPercent) }
        if d >= Double(first.daysLeft) { return Double(first.maxUsedPercent) }
        if d <= Double(last.daysLeft) { return Double(last.maxUsedPercent) }
        for (a, b) in zip(points, points.dropFirst()) {
            let hi = Double(a.daysLeft)
            let lo = Double(b.daysLeft)
            if d <= hi && d >= lo {
                if hi == lo { return Double(b.maxUsedPercent) }
                let t = (hi - d) / (hi - lo)
                return Double(a.maxUsedPercent)
                    + t * Double(b.maxUsedPercent - a.maxUsedPercent)
            }
        }
        return Double(last.maxUsedPercent)
    }

    func point(_ days: Int, _ percent: Int) -> ReservePoint {
        ReservePoint(daysLeft: days, maxUsedPercent: percent)
    }

    @Test func aLineThatRisesAsDaysFallKeepsItsFormerValueAtEveryDay() {
        let sets: [[ReservePoint]] = [
            Reserve.standard.points,
            [point(7, 20), point(4, 55), point(1, 95)],
            [point(6, 40), point(3, 40)],
            [point(5, 50)],
            [point(9, 10), point(8, 10), point(2, 100), point(0, 100)],
            [point(2, 90), point(5, 50), point(3, 70)],
        ]
        var days: [Double?] = [nil]
        days += stride(from: -1.0, through: 10.0, by: 0.25).map { Optional($0) }
        for points in sets {
            let reserve = Reserve(points: points, marginPercent: 5)
            for d in days {
                #expect(
                    Picker.reserveLine(reserve, daysLeft: d)
                        == Self.formerReserveLine(reserve, daysLeft: d),
                    "\(points) at \(String(describing: d))")
            }
        }
    }

    @Test func withNoKnownResetTheLineIsTheLowestOfAnyPoint() {
        let falling = Reserve(points: [point(5, 90), point(2, 50)], marginPercent: 5)
        #expect(Picker.reserveLine(falling, daysLeft: nil) == 50)
        let rising = Reserve(points: [point(5, 50), point(2, 90)], marginPercent: 5)
        #expect(Picker.reserveLine(rising, daysLeft: nil) == 50)
        let three = Reserve(points: [point(6, 70), point(4, 30), point(1, 95)], marginPercent: 5)
        #expect(Picker.reserveLine(three, daysLeft: nil) == 30)
    }

    @Test func aMainAccountWithNoKnownResetAndAFallingLineIsJudgedByTheLowestPoint() {
        var account = main()
        account.reserve = Reserve(points: [point(5, 90), point(2, 50)], marginPercent: 5)
        var r = reading(week: 60)
        r.windows[WindowName.sevenDay]?.resetsAt = nil
        let d = decide([PickInput(account: account, reading: r)])
        #expect(d.chosen == nil)
        #expect(reason(d, "main").contains("reserve line of 50.0%"))
        var fine = reading(week: 44.9)
        fine.windows[WindowName.sevenDay]?.resetsAt = nil
        #expect(decide([PickInput(account: account, reading: fine)]).chosen == 0)
    }

    @Test func aMainAccountWithNoReservePointsIsNeverPickedAndKeepsTheReserveReason() {
        for margin in [0, 5] {
            var account = main()
            account.reserve = Reserve(points: [], marginPercent: margin)
            for week in [0.0, 10, 50] {
                let d = decide([PickInput(account: account, reading: reading(week: week))])
                #expect(d.chosen == nil, "margin \(margin) week \(week)")
                #expect(reason(d, "main").contains("is above the reserve line of"))
            }
        }
    }

    // MARK: A weekly or 5-hour window whose reset time has passed

    @Test func aWindowResetAtOrBeforeNowRefusesTheAccountAndALaterOneDoesNot() {
        for name in [WindowName.sevenDay, WindowName.fiveHour] {
            for (offset, refused) in [(-1.0, true), (0, true), (1, false)] {
                var r = reading(week: 10)
                r.windows[name]?.resetsAt = Self.now.addingTimeInterval(offset)
                let d = decide([PickInput(account: pool("a"), reading: r)])
                #expect(d.chosen == (refused ? nil : 0), "\(name) \(offset)")
                if refused { #expect(reason(d, "a") == "window reset, refresh failed") }
            }
        }
    }

    // MARK: Reading age

    @Test func aReadingDatedAMinuteAheadIsFreshButNotOneMoreSecondAhead() {
        let base = reading(week: 10)
        for (age, fresh) in [(-61.0, false), (-60, true), (-59, true), (0, true)] {
            var r = base
            r.readAt = Self.now.addingTimeInterval(-age)
            #expect(r.isFresh(now: Self.now, maxAgeMinutes: 15) == fresh, "age \(age)")
            #expect(decide([PickInput(account: pool("a"), reading: r)]).chosen == (fresh ? 0 : nil))
        }
    }

    @Test func aReadingIsStaleAtTheMaximumAgeAndFreshASecondBefore() {
        let max = Config().picker.maxReadingAgeMinutes
        for (age, fresh) in [
            (Double(max * 60 - 1), true), (Double(max * 60), false),
            (Double(max * 60 + 1), false),
        ] {
            let d = decide([PickInput(account: pool("a"), reading: reading(week: 10, readAge: age))]
            )
            #expect(d.chosen == (fresh ? 0 : nil), "age \(age)")
        }
    }

    // MARK: The 5-hour window

    @Test func theMainAccountIsRefusedAtExactlyNinetyFiveHourUse() {
        for (five, ok) in [(89.9, true), (90.0, false), (90.1, false)] {
            let d = decide([PickInput(account: main(), reading: reading(week: 10, five: five))])
            #expect(d.chosen == (ok ? 0 : nil), "five \(five)")
            if !ok { #expect(reason(d, "main").contains("leaves no room for a run")) }
        }
    }

    @Test func aFiveHourWindowIsLimitedAtNinetyFiveAndNotAtNinetyFourPointNine() {
        for (five, ok) in [(94.8, true), (94.9, true), (95.0, false), (95.1, false)] {
            let d = decide([PickInput(account: pool("a"), reading: reading(week: 10, five: five))])
            #expect(d.chosen == (ok ? 0 : nil), "five \(five)")
            if !ok { #expect(reason(d, "a").hasPrefix("Limited until")) }
        }
    }

    @Test func aLeaseMovesAPoolFiveHourWindowOntoNinetyFiveAndRefusesIt() {
        // A lease adds five points: 89.9 becomes 94.9 and 90.0 becomes 95.0.
        for (five, ok) in [(89.9, true), (90.0, false), (90.1, false)] {
            let d = decide(
                [PickInput(account: pool("a"), reading: reading(week: 10, five: five))],
                leases: ["a": 1])
            #expect(d.chosen == (ok ? 0 : nil), "five \(five)")
            if !ok { #expect(reason(d, "a").contains("leaves no room")) }
        }
    }

    // MARK: The last day of an account

    @Test func anAccountEndsAtTheLocalMidnightThatFollowsItsLastDay() throws {
        // Other tests set the zone of the whole process while this one runs.
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        try LocalTime.$taskZone.withValue(zone) {
            let ends = try #require(Picker.endsAtEnd("2027-01-16"))
            let parts = calendar.dateComponents([.hour, .minute, .second], from: ends)
            #expect(parts.hour == 0 && parts.minute == 0 && parts.second == 0)
            for (offset, ended) in [(-1.0, false), (0, true), (1, true)] {
                let at = ends.addingTimeInterval(offset)
                var r = reading(week: 10)
                r.readAt = at
                for name in r.windows.keys {
                    r.windows[name]?.resetsAt = at.addingTimeInterval(3_600)
                }
                var account = pool("a")
                account.endsAt = "2027-01-16"
                let d = Picker.decide(
                    inputs: [PickInput(account: account, reading: r)], config: Config(),
                    model: .other,
                    openLeases: [:], now: at)
                #expect(d.chosen == (ended ? nil : 0), "offset \(offset)")
                #expect((d.candidates[0].reason == "Account ended.") == ended, "offset \(offset)")
            }
        }
    }

    // MARK: The Fable reading

    func fableReading(
        readAge: TimeInterval = 60, risen: Double = 0, resetsIn: TimeInterval = 3_600
    ) -> Reading {
        let week = 20.0
        return reading(
            week: week,
            fable: FableReading(
                source: ReadingSource.probe, usedPercent: 50,
                resetsAt: Self.now.addingTimeInterval(resetsIn),
                readAt: Self.now.addingTimeInterval(-readAge),
                weeklyUsedPercentAtRead: week - risen))
    }

    @Test func aFableReadingIsStaleAtADayOldAndFreshASecondBefore() {
        for (age, ok) in [(86_399.0, true), (86_400, false), (86_401, false)] {
            let r = fableReading(readAge: age)
            let d = decide([PickInput(account: pool("a"), reading: r)], model: .fable)
            #expect(d.chosen == (ok ? 0 : nil), "age \(age)")
            if !ok { #expect(reason(d, "a") == "Fable reading is stale, refresh failed.") }
        }
    }

    @Test func aFableReadingIsStaleOnceTheWeekRoseByTheRecheckPercent() {
        for (risen, ok) in [(4.9, true), (5.0, false), (5.1, false)] {
            let d = decide(
                [PickInput(account: pool("a"), reading: fableReading(risen: risen))],
                model: .fable)
            #expect(d.chosen == (ok ? 0 : nil), "risen \(risen)")
            if !ok { #expect(reason(d, "a") == "Fable reading is stale, refresh failed.") }
        }
    }

    @Test func aFableReadingIsStaleWhenItsWindowResetAtOrBeforeNow() {
        for (resetsIn, ok) in [(-1.0, false), (0, false), (1, true)] {
            let d = decide(
                [PickInput(account: pool("a"), reading: fableReading(resetsIn: resetsIn))],
                model: .fable)
            #expect(d.chosen == (ok ? 0 : nil), "resetsIn \(resetsIn)")
        }
    }

    // MARK: Ties

    @Test func resetsInTheSameMinuteTieOnRoomAndTheNextMinuteDoesNot() {
        // Self.now is on a minute, so +59 seconds is the same minute and +60 is the next.
        #expect(Self.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60) == 0)
        for (gap, laterWins) in [(0.0, true), (1, true), (59, true), (60, false), (61, false)] {
            var early = reading(week: 50, resetDays: 3)
            early.windows[WindowName.sevenDay]?.resetsAt =
                Self.now.addingTimeInterval(3 * 86_400)
            var late = reading(week: 20, resetDays: 3)
            late.windows[WindowName.sevenDay]?.resetsAt =
                Self.now.addingTimeInterval(3 * 86_400 + gap)
            let d = decide([
                PickInput(account: pool("early"), reading: early),
                PickInput(account: pool("late"), reading: late),
            ])
            #expect(d.chosen == (laterWins ? 1 : 0), "gap \(gap)")
        }
    }
}

/// An account at 94.9 or 95.0 percent is `limited` in the status build.
extension HistoryTests {
    func limitedState(weekly: Double, five: Double?) -> String {
        var windows = [
            WindowName.sevenDay: WindowReading(
                usedPercent: weekly, resetsAt: now.addingTimeInterval(86_400), readAt: now)
        ]
        if let five {
            windows[WindowName.fiveHour] = WindowReading(
                usedPercent: five, resetsAt: now.addingTimeInterval(3_600), readAt: now)
        }
        return build([account()], reading: Reading(readAt: now, windows: windows))
            .document.accounts[0].state
    }

    @Test func aWindowIsLimitedAtNinetyFivePercentAndNotAtNinetyFourPointNine() {
        for (used, limited) in [(94.8, false), (94.9, false), (95.0, true), (95.1, true)] {
            #expect(
                limitedState(weekly: used, five: nil) == (limited ? "limited" : "ok"),
                "week \(used)")
            #expect(
                limitedState(weekly: 10, five: used) == (limited ? "limited" : "ok"), "five \(used)"
            )
        }
    }
}
