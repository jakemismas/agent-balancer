import Foundation
import Testing

@testable import Core

@Suite struct ReadingStoreTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let reset = Date(timeIntervalSince1970: 1_800_100_000)
    let fable = FableSettings()

    func reading(
        week: Double, at: Date, resets: Date? = nil, fableUsed: Double? = nil
    ) -> Reading {
        var r = Reading(
            readAt: at,
            windows: [
                WindowName.sevenDay: WindowReading(
                    usedPercent: week, resetsAt: resets ?? reset, readAt: at)
            ])
        if let fableUsed {
            r.fable = FableReading(
                source: ReadingSource.probe, usedPercent: fableUsed, resetsAt: resets ?? reset,
                readAt: at, weeklyUsedPercentAtRead: week)
        }
        return r
    }

    /// The reset time of each window of `everyWindow`.
    var everyReset: [String: Date] {
        [
            WindowName.fiveHour: t0.addingTimeInterval(3_600), WindowName.sevenDay: reset,
            "monthly_extra": reset,
        ]
    }

    /// Every window, the Fable one too, at `used`, with its reset moved by `moved`, or none.
    func everyWindow(_ used: Double, at: Date, moved: TimeInterval? = 0) -> Reading {
        var r = Reading(readAt: at)
        for (name, resetsAt) in everyReset {
            r.windows[name] = WindowReading(
                usedPercent: used, resetsAt: moved.map { resetsAt.addingTimeInterval($0) },
                readAt: at)
        }
        r.fable = FableReading(
            source: ReadingSource.probe, usedPercent: used,
            resetsAt: moved.map { reset.addingTimeInterval($0) }, readAt: at,
            weeklyUsedPercentAtRead: used)
        return r
    }

    /// What a pick and the status read of `reading`: all but the times of its low readings.
    func shown(_ reading: Reading) -> Reading {
        var r = reading
        for name in r.windows.keys { r.windows[name]?.lowerSince = nil }
        r.fable?.lowerSince = nil
        return r
    }

    @Test func theOutcomeOfTheLastFableCheckIsOptionalAndSurvivesAMerge() throws {
        let old =
            #"{"schemaVersion":1,"source":"probe","readAt":"2027-01-15T08:00:00Z","windows":{}}"#
        let plain = try #require(ReadingStore.reading(in: Data(old.utf8)))
        #expect(plain.fableCheck == nil)
        // A file of a newer tool, with a field this one does not know, still reads.
        let newer =
            #"{"schemaVersion":1,"source":"probe","readAt":"2027-01-15T08:00:00Z","windows":{},"fableCheck":"worked","someFutureField":3}"#
        #expect(ReadingStore.reading(in: Data(newer.utf8))?.fableCheck == FableCheck.worked)

        let failed =
            #"{"schemaVersion":1,"source":"probe","readAt":"2027-01-15T08:00:00Z","windows":{},"plainFailedAt":"2027-01-15T08:05:00Z"}"#
        #expect(ReadingStore.reading(in: Data(failed.utf8))?.plainFailedAt != nil)

        var stored = reading(week: 40, at: t0)
        stored.fableCheck = FableCheck.refused
        let merged = ReadingMerge.merge(
            stored: stored, incoming: reading(week: 41, at: t0.addingTimeInterval(60)),
            fableSettings: fable, now: t0.addingTimeInterval(60))
        #expect(merged.fableCheck == FableCheck.refused)
    }

    @Test func oneLowerValueReplacesNothingAndReadAtDoesNotMove() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        _ = try store.record(
            reading(week: 80, at: t0), label: "a", callsHook: false, fable: fable, now: t0)
        let later = t0.addingTimeInterval(600)
        let merged = try store.record(
            reading(week: 40, at: later), label: "a", callsHook: false, fable: fable, now: later)
        #expect(merged.sevenDay?.usedPercent == 80)
        #expect(merged.sevenDay?.readAt == t0)
        let saved = try store.load(label: "a")
        #expect(saved?.sevenDay?.usedPercent == 80)
        #expect(saved?.sevenDay?.readAt == t0)
        #expect(saved?.readAt == later)
    }

    @Test func theSameUseInTheSameWindowMovesTheReadTimeOfEveryWindow() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        let names = [WindowName.fiveHour, WindowName.sevenDay, "monthly_extra"]
        func reply(at: Date, resets: Date) -> Reading {
            var r = Reading(readAt: at)
            for name in names {
                r.windows[name] = WindowReading(usedPercent: 40, resetsAt: resets, readAt: at)
            }
            return r
        }
        let minute = Date(
            timeIntervalSince1970: (t0.timeIntervalSince1970 / 60).rounded(.up) * 60 + 7_200)
        let later = t0.addingTimeInterval(600)
        _ = try store.record(
            reply(at: t0, resets: minute), label: "a", callsHook: false, fable: fable, now: t0)
        // The same window: its reset time is equal to the minute.
        _ = try store.record(
            reply(at: later, resets: minute + 30), label: "a", callsHook: false, fable: fable,
            now: later)
        let saved = try #require(try store.load(label: "a"))
        for name in names {
            #expect(saved.windows[name]?.usedPercent == 40, "\(name)")
            #expect(saved.windows[name]?.readAt == later, "\(name)")
        }
    }

    @Test func theSameUseWithNoResetTimeEitherTimeMovesTheReadTime() {
        let old = WindowReading(usedPercent: 40, resetsAt: nil, readAt: t0)
        let new = WindowReading(usedPercent: 40, resetsAt: nil, readAt: t0 + 60)
        #expect(
            ReadingMerge.window(stored: old, incoming: new, now: t0 + 60, name: "seven_day") == new)
    }

    @Test func aHigherValueReplacesTheStoredOne() {
        let merged = ReadingMerge.merge(
            stored: reading(week: 40, at: t0), incoming: reading(week: 60, at: t0 + 60),
            fableSettings: fable, now: t0 + 60)
        #expect(merged.sevenDay?.usedPercent == 60)
        #expect(merged.sevenDay?.readAt == t0 + 60)
    }

    @Test func oneReadingThatClaimsAnEarlyResetIsDiscarded() {
        let early = reset.addingTimeInterval(7 * 86_400)
        let merged = ReadingMerge.merge(
            stored: reading(week: 80, at: t0),
            incoming: reading(week: 2, at: t0 + 60, resets: early), fableSettings: fable,
            now: t0 + 60)
        #expect(merged.sevenDay?.usedPercent == 80)
        #expect(merged.sevenDay?.resetsAt == reset)
    }

    @Test func aNewWindowReplacesOneWhoseResetHasPassed() {
        let next = reset.addingTimeInterval(7 * 86_400)
        let after = reset.addingTimeInterval(60)
        let merged = ReadingMerge.merge(
            stored: reading(week: 80, at: t0),
            incoming: reading(week: 2, at: after, resets: next), fableSettings: fable, now: after)
        #expect(merged.sevenDay?.usedPercent == 2)
        #expect(merged.sevenDay?.resetsAt == next)
    }

    @Test func resetTimesEqualToTheMinuteAreOneWindow() {
        let minuteStart = Date(
            timeIntervalSince1970: (reset.timeIntervalSince1970 / 60).rounded(.down) * 60)
        let a = reading(week: 80, at: t0, resets: minuteStart)
        let b = reading(week: 10, at: t0 + 60, resets: minuteStart.addingTimeInterval(30))
        let merged = ReadingMerge.merge(
            stored: a, incoming: b, fableSettings: fable, now: t0 + 60)
        #expect(merged.sevenDay?.usedPercent == 80)
    }

    @Test func aHeldWindowAPickReadsTakesAHigherUseButKeepsItsResetTime() {
        let later = t0.addingTimeInterval(1_200)
        let stored = everyWindow(40, at: t0)
        // The stored resets have not passed; the reply names none, and a moved one is taken
        // by aHeldWindowAPickReadsTakesAMovedResetThatIsAhead.
        for moved in [nil] as [TimeInterval?] {
            func after(_ used: Double) -> Reading {
                ReadingMerge.merge(
                    stored: stored, incoming: everyWindow(used, at: later, moved: moved),
                    fableSettings: fable, now: later)
            }
            // A reply with the stored use confirms it, so the window takes that reply's time too.
            for used in [40.0, 95] {
                let note = "use \(used), reset moved by \(moved.map { "\($0)" } ?? "none")"
                let merged = after(used)
                for name in [WindowName.fiveHour, WindowName.sevenDay] {
                    #expect(
                        merged.windows[name]
                            == WindowReading(
                                usedPercent: used, resetsAt: everyReset[name], readAt: later),
                        "\(name), \(note)")
                }
                #expect(merged.fable?.usedPercent == used, "\(note)")
                #expect(merged.fable?.resetsAt == reset && merged.fable?.readAt == later, "\(note)")
                #expect(merged.fable?.weeklyUsedPercentAtRead == used, "\(note)")
                // A window no pick reads keeps the stored use and its time while it holds.
                #expect(
                    merged.windows["monthly_extra"] == stored.windows["monthly_extra"], "\(note)")
            }
            // One lower use from a reply never lowers a held window.
            let kept = shown(after(5))
            #expect(kept.windows == stored.windows && kept.fable == stored.fable)
        }
    }

    @Test func aHeldWindowAPickReadsTakesAMovedResetThatIsAhead() {
        let later = t0.addingTimeInterval(1_200)
        let stored = everyWindow(40, at: t0)
        for moved in [2 * 86_400, -1_800] as [TimeInterval] {
            let merged = ReadingMerge.merge(
                stored: stored, incoming: everyWindow(41, at: later, moved: moved),
                fableSettings: fable, now: later)
            for name in [WindowName.fiveHour, WindowName.sevenDay] {
                #expect(
                    merged.windows[name]
                        == WindowReading(
                            usedPercent: 41,
                            resetsAt: everyReset[name]?.addingTimeInterval(moved), readAt: later),
                    "\(name), moved by \(moved)")
            }
            #expect(merged.fable?.resetsAt == reset.addingTimeInterval(moved), "moved \(moved)")
            #expect(merged.fable?.usedPercent == 41 && merged.fable?.readAt == later)
        }
    }

    @Test func aMovedResetThatHasPassedOrIsMissingKeepsTheStoredOne() {
        let later = t0.addingTimeInterval(1_200)
        let stored = everyWindow(40, at: t0)
        for moved in [-200_000, nil] as [TimeInterval?] {
            let merged = ReadingMerge.merge(
                stored: stored, incoming: everyWindow(41, at: later, moved: moved),
                fableSettings: fable, now: later)
            for name in [WindowName.fiveHour, WindowName.sevenDay] {
                #expect(merged.windows[name]?.resetsAt == everyReset[name], "\(name)")
                // A reply of an ended window changes nothing; one with no reset time gives its use.
                #expect(merged.windows[name]?.usedPercent == (moved == nil ? 41 : 40), "\(name)")
            }
            #expect(merged.fable?.resetsAt == reset)
        }
    }

    @Test func anOlderReplyNeverMovesTheResetOfANewerReading() {
        let newer = t0.addingTimeInterval(1_200)
        let stored = everyWindow(40, at: newer)
        let merged = ReadingMerge.merge(
            stored: stored, incoming: everyWindow(41, at: t0, moved: 2 * 86_400),
            fableSettings: fable, now: newer)
        for name in [WindowName.fiveHour, WindowName.sevenDay] {
            #expect(merged.windows[name]?.resetsAt == everyReset[name], "\(name)")
        }
    }

    @Test func aLateReplyOfAnEndedWindowChangesNothingInTheNewOne() {
        let ended = t0.addingTimeInterval(-16)
        let stored = everyWindow(1, at: t0)
        var late = everyWindow(97, at: t0, moved: nil)
        for name in [WindowName.fiveHour, WindowName.sevenDay] {
            late.windows[name]?.resetsAt = ended
        }
        late.fable?.resetsAt = ended
        let merged = ReadingMerge.merge(
            stored: stored, incoming: late, fableSettings: fable, now: t0)
        #expect(merged.windows[WindowName.fiveHour] == stored.windows[WindowName.fiveHour])
        #expect(merged.windows[WindowName.sevenDay] == stored.windows[WindowName.sevenDay])
        #expect(merged.fable?.usedPercent == 1)
    }

    /// The service reset the week early at 0 percent use, so no reply shows less than the stored
    /// use, and each names a reset time the tool does not take before the old one has passed.
    @Test func aFableReplyWithTheSameUseAndANewResetTimeKeepsAFablePickOpen() throws {
        let day = 86_400.0
        let (old, new) = (t0 + 6 * day, t0 + 7 * day + 10_800)
        let record = try recorder(reading(week: 0, at: t0, resets: old, fableUsed: 0))
        for days in [1.0, 2, 5] {
            let at = t0 + days * day + 600
            let read = try record(reading(week: 0, at: at, resets: new, fableUsed: 0))
            #expect(read.fable?.readAt == at && read.fable?.resetsAt == new, "day \(days)")
            let d = fablePick(read, at: at)
            #expect(d.chosen == 0, "day \(days): \(d.candidates.first?.reason ?? "")")
        }
        let last = try record(reading(week: 0, at: old + 600, resets: new, fableUsed: 0))
        #expect(last.sevenDay?.resetsAt == new && last.fable?.resetsAt == new)
    }

    /// A Fable pick of `reading` on a pool account a minute after `at`.
    func fablePick(_ reading: Reading, at: Date) -> PickDecision {
        let account = Account(label: "a", kind: Kind.token, role: Role.pool)
        return Picker.decide(
            inputs: [PickInput(account: account, reading: reading)], config: Config(),
            model: .fable, openLeases: [:], now: at.addingTimeInterval(60))
    }

    @Test func aFableReprobeWithTheSameUseKeepsAFablePickOpenADayLater() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        _ = try store.record(
            reading(week: 40, at: t0, fableUsed: 31), label: "a", callsHook: false,
            fable: fable, now: t0)
        // 25 hours later, before the window resets, the probe shows the same Fable use.
        let later = t0.addingTimeInterval(25 * 3_600)
        let merged = try store.record(
            reading(week: 40, at: later, fableUsed: 31), label: "a", callsHook: false,
            fable: fable, now: later)
        #expect(merged.fable?.usedPercent == 31)
        #expect(merged.fable?.readAt == later)
        let d = fablePick(merged, at: later)
        #expect(d.chosen == 0, "\(d.candidates.first?.reason ?? "")")
        #expect(d.reason.contains("Fable at least 69% of cap left."))
    }

    @Test func aStoredFableReadingWithNoTimeTakesTheTimeOfTheReplyThatConfirmsIt() {
        var stored = reading(week: 40, at: t0, fableUsed: 31)
        stored.fable?.readAt = nil
        let merged = ReadingMerge.merge(
            stored: stored, incoming: reading(week: 40, at: t0 + 60, fableUsed: 31),
            fableSettings: fable, now: t0 + 60)
        #expect(merged.fable?.readAt == t0 + 60)
        // A lower reply confirms nothing, so the reading still has no time and stays stale.
        let lower = ReadingMerge.merge(
            stored: stored, incoming: reading(week: 40, at: t0 + 60, fableUsed: 20),
            fableSettings: fable, now: t0 + 60)
        #expect(shown(lower).fable == stored.fable)
    }

    @Test func theFableRiseRuleCountsFromTheProbeThatConfirmedTheUse() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        _ = try store.record(
            reading(week: 40, at: t0, fableUsed: 31), label: "a", callsHook: false,
            fable: fable, now: t0)
        // All-models use rose 8 points; ten minutes later the probe shows the same Fable use.
        let later = t0.addingTimeInterval(600)
        let risen = try store.record(
            reading(week: 48, at: later, fableUsed: 31), label: "a", callsHook: false,
            fable: fable, now: later)
        #expect(risen.fable?.readAt == later)
        #expect(risen.fable?.weeklyUsedPercentAtRead == 48)
        let d = fablePick(risen, at: later)
        #expect(d.chosen == 0, "\(d.candidates.first?.reason ?? "")")
    }

    @Test func oneLowerFableUseInTheSameWindowLowersNothingAndMovesNoTime() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        let first = try store.record(
            reading(week: 40, at: t0, fableUsed: 31), label: "a", callsHook: false,
            fable: fable, now: t0)
        let later = t0.addingTimeInterval(25 * 3_600)
        let merged = try store.record(
            reading(week: 40, at: later, fableUsed: 20), label: "a", callsHook: false,
            fable: fable, now: later)
        #expect(shown(merged).fable == first.fable)
        #expect(try store.load(label: "a")?.fable?.usedPercent == 31)
        // The lower reply confirms nothing, so the reading is as old as the reply that showed it.
        let d = fablePick(merged, at: later)
        #expect(d.chosen == nil)
        #expect(d.candidates.first?.reason == "Fable reading is stale, refresh failed.")
    }

    @Test func theFableReadingMergesByTheSameRule() {
        let merged = ReadingMerge.merge(
            stored: reading(week: 50, at: t0, fableUsed: 70),
            incoming: reading(week: 50, at: t0 + 60, fableUsed: 20), fableSettings: fable,
            now: t0 + 60)
        #expect(merged.fable?.source == "probe")
        #expect(merged.fable?.usedPercent == 70)
    }

    // An early reset: the service put a window's use back before its reset time. One low reading
    // can be a mistake, so a second one in a row, at least five minutes after the first, decides.

    /// Saves `stored` as the reading of an account. The step it gives back records one more
    /// reading there and returns what the file then holds.
    func recorder(_ stored: Reading, settings: FableSettings = FableSettings()) throws
        -> (Reading) throws -> Reading
    {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        try store.save(stored, label: "a")
        return { incoming in
            try withExtendedLifetime(t) {
                try store.record(
                    incoming, label: "a", callsHook: false, fable: settings, now: incoming.readAt)
                return try #require(try store.load(label: "a"))
            }
        }
    }

    /// The low readings keep the stored reset times or name later ones, earlier ones or none.
    @Test(arguments: [0, 2 * 86_400, -1_800, nil] as [TimeInterval?])
    func theSecondLowReadingInARowReplacesEveryWindow(moved: TimeInterval?) throws {
        let stored = everyWindow(96, at: t0)
        let record = try recorder(stored)
        // Low readings less than five minutes after the first one do not put the moment off.
        for seconds in [600.0, 700, 899] {
            let kept = shown(try record(everyWindow(2, at: t0 + seconds, moved: moved)))
            #expect(kept.windows == stored.windows, "\(seconds) seconds")
            #expect(kept.fable == stored.fable, "\(seconds) seconds")
        }
        let second = everyWindow(3, at: t0 + 900, moved: moved)
        let replaced = try record(second)
        #expect(replaced.windows == second.windows)
        #expect(replaced.fable == second.fable)
    }

    @Test(arguments: [96, 97], [0, 1_800] as [TimeInterval])
    func aReadingAtOrAboveTheStoredUseDropsTheLowOneBeforeIt(
        high: Double, moved: TimeInterval
    ) throws {
        var stored = everyWindow(96, at: t0)
        stored.fableProbedAt = t0
        let record = try recorder(stored)
        _ = try record(everyWindow(2, at: t0 + 600, moved: moved))
        let held = try record(everyWindow(high, at: t0 + 700, moved: moved))
        #expect(held.sevenDay?.usedPercent == high && held.fable?.usedPercent == high)
        // Five minutes and more after the first low reading, yet not the second one in a row.
        for seconds in [900.0, 1_199] {
            let low = shown(try record(everyWindow(2, at: t0 + seconds, moved: moved)))
            #expect(low.windows == shown(held).windows, "\(seconds) seconds")
            #expect(low.fable == shown(held).fable, "\(seconds) seconds")
        }
        let second = everyWindow(2, at: t0 + 1_200, moved: moved)
        #expect(try record(second).windows == second.windows)

        // Twenty minutes later a low reading would confirm a reset. A high one must not.
        let refresh = try recorder(stored)
        func plain(_ used: Double, after seconds: TimeInterval) throws -> Reading {
            var reply = everyWindow(used, at: t0 + seconds, moved: moved)
            reply.fable = nil
            return try refresh(reply)
        }
        _ = try plain(2, after: 600)
        let late = try plain(high, after: 1_800)
        for name in [WindowName.fiveHour, WindowName.sevenDay] {
            #expect(
                late.windows[name]?.resetsAt
                    == stored.windows[name]?.resetsAt?
                    .addingTimeInterval(moved))
        }
        #expect(
            late.windows["monthly_extra"]?.resetsAt == stored.windows["monthly_extra"]?.resetsAt)
        #expect(late.fable == stored.fable && late.fableProbedAt == t0)
    }

    @Test func aLowReadingDatedAheadOfTheNextOneCountsAsNone() throws {
        let stored = reading(week: 96, at: t0)
        let record = try recorder(stored)
        // The clock ran half a day ahead for the first low reading and was then set right.
        for seconds in [43_200.0, 600, 899] {
            let kept = shown(try record(reading(week: 2, at: t0 + seconds)))
            #expect(kept.windows == stored.windows, "\(seconds) seconds")
        }
        let second = reading(week: 2, at: t0 + 900)
        #expect(try record(second).windows == second.windows)
    }

    @Test(arguments: [[0.96, 0.02], [0.02, 0.96]])
    func twoEntriesOfOneReplyCountAsOneReading(first: [Double]) throws {
        let minute = Int(reset.timeIntervalSince1970 / 60) * 60
        func reply(_ uses: [Double], after seconds: TimeInterval) throws -> Reading {
            let lines = uses.map {
                "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"unifiedWindows\":{"
                    + "\"seven_day\":{\"utilization\":\($0),\"resetsAt\":\(minute)}}}}"
            }
            let parsed = ProbeReader.parse(lines.joined(separator: "\n"), readAt: t0 + seconds)
            guard case .reading(let reading) = parsed else {
                throw ToolError("expected a reading, got \(parsed)")
            }
            return reading
        }
        // A reply that names the week at 96 and at 2 percent shows 96.
        let stored = try reply(first, after: 0)
        #expect(stored.sevenDay?.usedPercent == 96)
        let record = try recorder(stored)
        for seconds in [600.0, 899] {
            let kept = shown(try record(try reply([0.02, 0.01], after: seconds)))
            #expect(kept.windows == stored.windows, "\(seconds) seconds")
        }
        #expect(try record(try reply([0.02, 0.01], after: 900)).sevenDay?.usedPercent == 2)
    }

    /// A Fable reading from before the first low reading is one of the week that ended, however
    /// little of that week was used when it was taken, or when it does not say. The low readings
    /// keep the stored reset time or name a later one.
    @Test(
        arguments: [
            (96, 96, 1), (96, nil, 1), (96, 3, 1), (30, 4, 1), (96, 96, 91), (4, 4, 1.9), (4, 4, 0),
        ] as [(stored: Double, atFable: Double?, low: Double)], [0, 2 * 86_400] as [TimeInterval])
    func aWeekPutBackEarlyDropsTheFableReadingBeforeIt(
        week: (stored: Double, atFable: Double?, low: Double), moved: TimeInterval
    ) throws {
        var stored = reading(week: week.stored, at: t0, fableUsed: 8)
        stored.fable?.weeklyUsedPercentAtRead = week.atFable
        stored.fableProbedAt = t0
        // The setting is about a rise of the week, so its value changes nothing here.
        let record = try recorder(
            stored, settings: FableSettings(recheckAfterWeeklyRisePercent: 100))
        let resets = reset.addingTimeInterval(moved)
        let first = try record(reading(week: week.low, at: t0 + 3_600, resets: resets))
        #expect(first.fable == stored.fable && first.fableProbedAt == t0)
        let second = try record(reading(week: week.low, at: t0 + 7_200, resets: resets))
        // The estimate from the new week stands in, and a Fable probe is due.
        #expect(second.fable == .estimate(weeklyUsedPercent: week.low, capPercentOfWeekly: 50))
        #expect(second.fableProbedAt == nil)
        // One Fable reply then stands, whatever its use.
        let reply = reading(week: week.low, at: t0 + 7_210, resets: resets, fableUsed: 0)
        #expect(try record(reply).fable == reply.fable)
    }

    /// Only the reset time tells an early reset from a correction here: the use climbed back while
    /// nothing read it. The low readings name a later reset time or none.
    @Test(arguments: [2 * 86_400, nil] as [TimeInterval?])
    func aWeekWithANewResetTimeDropsTheFableReadingHoweverSmallTheFall(
        moved: TimeInterval?
    ) throws {
        var stored = reading(week: 96, at: t0, fableUsed: 90)
        stored.fableProbedAt = t0
        let record = try recorder(stored)
        let resets = moved.map { reset + $0 }
        func low(after seconds: TimeInterval) -> Reading {
            var low = reading(week: 95.9, at: t0 + seconds)
            low.windows[WindowName.sevenDay]?.resetsAt = resets
            return low
        }
        _ = try record(low(after: 3_600))
        let second = try record(low(after: 7_200))
        #expect(second.sevenDay?.usedPercent == 95.9 && second.sevenDay?.resetsAt == resets)
        #expect(second.fable?.source == ReadingSource.estimate && second.fableProbedAt == nil)
    }

    /// A small fall with the same reset time can be a correction, so the Fable reading stays and no
    /// probe is due. The week's low readings do not count for it, only lower Fable replies do.
    @Test(arguments: [(96, 95.9), (96, 91.1), (4, 2)] as [(stored: Double, low: Double)])
    func aSmallFallOfTheWeekLeavesTheFableReadingToTwoFableReplies(
        week: (stored: Double, low: Double)
    ) throws {
        var stored = reading(week: week.stored, at: t0, fableUsed: 8)
        stored.fableProbedAt = t0
        let record = try recorder(stored)
        _ = try record(reading(week: week.low, at: t0 + 3_600))
        let fallen = try record(reading(week: week.low, at: t0 + 7_200))
        #expect(fallen.sevenDay?.usedPercent == week.low)
        #expect(fallen.fable == stored.fable && fallen.fableProbedAt == t0)
        let first = try record(reading(week: week.low, at: t0 + 10_800, fableUsed: 3))
        #expect(shown(first).fable == stored.fable)
        let second = reading(week: week.low, at: t0 + 87_000, fableUsed: 4)
        #expect(try record(second).fable == second.fable)
    }

    /// The week dips by a point and climbs back. One mistaken Fable reply a day later must not free
    /// an account that is at its Fable limit.
    @Test func oneLowFableReplyAfterADipOfTheWeekFreesNoAccountAtItsFableLimit() throws {
        let record = try recorder(reading(week: 60, at: t0, fableUsed: 100))
        let weeks = try [(1.0, 59.0), (2, 59), (3, 61)].map { hours, used in
            try record(reading(week: used, at: t0 + hours * 3_600)).sevenDay?.usedPercent
        }
        #expect(weeks == [60, 59, 61])
        let later = t0 + 86_400
        let read = try record(reading(week: 61, at: later, fableUsed: 0))
        #expect(read.fable?.usedPercent == 100)
        #expect(fablePick(read, at: later).chosen == nil)
    }

    @Test func theFableReplyThatPutsTheWeekBackGivesItsOwnFableUse() throws {
        let record = try recorder(reading(week: 96, at: t0, fableUsed: 90))
        _ = try record(reading(week: 1, at: t0 + 600))
        let second = reading(week: 1, at: t0 + 900, fableUsed: 4)
        let read = try record(second)
        #expect(read.sevenDay == second.sevenDay)
        #expect(read.fable == second.fable)
    }

    /// A Fable reply between the two low readings, or one that is itself the first, belongs to the
    /// new week when it shows that week's use, and to the old one when the first low reading was
    /// only a correction. The replies keep the stored reset time or name a later one.
    @Test(
        arguments: [(1, 1, 620, true), (1, 1, 600, true), (0, 0, 620, true), (95.9, 1, 620, false)]
            as [(first: Double, second: Double, fableAt: TimeInterval, stays: Bool)],
        [0, 2 * 86_400] as [TimeInterval])
    func aFableReadingOfTheNewWeekStays(
        week: (first: Double, second: Double, fableAt: TimeInterval, stays: Bool),
        moved: TimeInterval
    ) throws {
        var stored = reading(week: 96, at: t0, fableUsed: 0)
        stored.fableProbedAt = t0
        let record = try recorder(stored)
        let resets = reset + moved
        let fableAt = t0 + week.fableAt
        if fableAt > t0 + 600 {
            _ = try record(reading(week: week.first, at: t0 + 600, resets: resets))
        }
        let probed = try record(
            reading(week: week.first, at: fableAt, resets: resets, fableUsed: 1))
        #expect(probed.sevenDay?.lowerSince == t0 + 600 && probed.fable?.readAt == fableAt)
        let second = try record(reading(week: week.second, at: t0 + 900, resets: resets))
        #expect(second.sevenDay?.usedPercent == week.second)
        #expect((second.fable == probed.fable) == week.stays)
        #expect((second.fableProbedAt == t0) == week.stays)
        // A day later the daily Fable probe finds the same use, and a Fable pick stays open.
        let later = fableAt + 86_400
        let daily = try record(reading(week: week.second, at: later, resets: resets, fableUsed: 1))
        #expect(fablePick(daily, at: later).chosen == 0)
    }

    @Test func aFableWindowPutBackAloneTakesTwoFableReplies() throws {
        let stored = reading(week: 40, at: t0, fableUsed: 90)
        let record = try recorder(stored)
        let day = 86_400.0
        _ = try record(reading(week: 40, at: t0 + 600, fableUsed: 3))
        // A plain reading shows nothing of the Fable window.
        let plain = try record(reading(week: 40, at: t0 + 3_600))
        #expect(shown(plain).fable == stored.fable)
        let second = reading(week: 40, at: t0 + 600 + day, fableUsed: 4)
        #expect(try record(second).fable == second.fable)
    }

    /// What version 1.4.0 reads of a stored reading.
    struct EarlierReading: Decodable, Equatable {
        struct Window: Decodable, Equatable {
            var usedPercent: Double
            var resetsAt: Date?
            var readAt: Date
        }
        struct Fable: Decodable, Equatable {
            var source: String
            var usedPercent: Double?
            var resetsAt: Date?
            var readAt: Date?
            var weeklyUsedPercentAtRead: Double?
        }
        var schemaVersion: Int
        var source: String
        var readAt: Date
        var windows: [String: Window]
        var fable: Fable?
        var fableProbedAt: Date?
    }

    @Test func anEarlierVersionReadsWhatThisOneStoresAndTheOtherWayRound() throws {
        let earlier = """
            {
              "fable" : {
                "readAt" : "2027-01-15T08:00:00Z",
                "resetsAt" : "2027-01-16T11:46:40Z",
                "source" : "probe",
                "usedPercent" : 90,
                "weeklyUsedPercentAtRead" : 96
              },
              "fableProbedAt" : "2027-01-15T08:00:00Z",
              "readAt" : "2027-01-15T08:00:00Z",
              "schemaVersion" : 1,
              "source" : "probe",
              "windows" : {
                "seven_day" : {
                  "readAt" : "2027-01-15T08:00:00Z",
                  "resetsAt" : "2027-01-16T11:46:40Z",
                  "usedPercent" : 96
                }
              }
            }
            """
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        try store.save(reading(week: 1, at: t0), label: "a")
        try writeRaw(t, earlier)
        var expected = reading(week: 96, at: t0, fableUsed: 90)
        expected.fableProbedAt = t0
        #expect(try store.load(label: "a") == expected)

        // The low reading this version keeps beside the stored use changes nothing 1.4.0 reads.
        let url = t.context.dataRoot.appendingPathComponent("state/readings/a.json")
        func asEarlier() throws -> EarlierReading {
            try Reading.decoder().decode(EarlierReading.self, from: Data(contentsOf: url))
        }
        var before = try asEarlier()
        let at = t0 + 600
        try store.record(
            reading(week: 1, at: at, fableUsed: 2), label: "a", callsHook: false, fable: fable,
            now: at)
        let kept = try #require(try store.load(label: "a"))
        #expect(kept.sevenDay?.lowerSince == at && kept.fable?.lowerSince == at)
        before.readAt = at
        #expect(try asEarlier() == before)
    }

    @Test func noFableReadingKeepsTheEstimate() {
        let at41 = ReadingMerge.merge(
            stored: nil, incoming: reading(week: 41, at: t0), fableSettings: fable, now: t0)
        #expect(at41.fable?.source == "estimate")
        #expect(at41.fable?.usedPercent == nil)
        #expect(at41.fable?.upToPercentOfWeekly == 41)
        #expect(at41.fable?.guaranteedRoomPercentOfCap == 18)
        let at55 = ReadingMerge.merge(
            stored: nil, incoming: reading(week: 55, at: t0), fableSettings: fable, now: t0)
        #expect(at55.fable?.upToPercentOfWeekly == 50)
        #expect(at55.fable?.guaranteedRoomPercentOfCap == 0)
    }

    @Test func switchingFableProbeOffFallsBackToTheEstimate() {
        var off = fable
        off.probe = false
        let merged = ReadingMerge.merge(
            stored: reading(week: 41, at: t0, fableUsed: 30),
            incoming: reading(week: 41, at: t0 + 60), fableSettings: off, now: t0 + 60)
        #expect(merged.fable?.source == "estimate")
    }

    @Test func freshnessUsesTheAgeLimitAndRejectsFutureDates() {
        let r = reading(week: 10, at: t0)
        #expect(r.isFresh(now: t0 + 14 * 60, maxAgeMinutes: 15))
        #expect(!r.isFresh(now: t0 + 15 * 60, maxAgeMinutes: 15))
        #expect(!r.isFresh(now: t0 - 120, maxAgeMinutes: 15))
    }

    @Test func theEncodedKeySetIsPinned() throws {
        var r = reading(week: 41, at: t0, fableUsed: 10)
        r.fableProbedAt = t0
        r.tokenStamp = "12-1700000000-1"
        r.windows[WindowName.fiveHour] = WindowReading(usedPercent: 1, resetsAt: reset, readAt: t0)
        let data = try Reading.encoder().encode(r)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(
            Set(object.keys)
                == [
                    "schemaVersion", "source", "readAt", "windows", "fable", "fableProbedAt",
                    "tokenStamp",
                ])
        let windows = try #require(object["windows"] as? [String: [String: Any]])
        #expect(Set(windows.keys) == ["five_hour", "seven_day"])
        #expect(Set(windows["seven_day"]!.keys) == ["usedPercent", "resetsAt", "readAt"])
        let f = try #require(object["fable"] as? [String: Any])
        #expect(
            Set(f.keys)
                == ["source", "usedPercent", "resetsAt", "readAt", "weeklyUsedPercentAtRead"])
        let estimate = FableReading.estimate(weeklyUsedPercent: 41, capPercentOfWeekly: 50)
        let e = try #require(
            JSONSerialization.jsonObject(with: Reading.encoder().encode(estimate))
                as? [String: Any])
        #expect(Set(e.keys) == ["source", "upToPercentOfWeekly", "guaranteedRoomPercentOfCap"])
        // A window whose last reading was a low one holds one more key, and so does the Fable one.
        r.windows[WindowName.sevenDay]?.lowerSince = t0
        r.fable?.lowerSince = t0
        let marked = try #require(
            JSONSerialization.jsonObject(with: Reading.encoder().encode(r)) as? [String: Any])
        let week = (marked["windows"] as? [String: [String: Any]])?["seven_day"]
        #expect(week.map { Set($0.keys) } == ["usedPercent", "resetsAt", "readAt", "lowerSince"])
        let markedFable = marked["fable"] as? [String: Any]
        #expect(markedFable.map { Set($0.keys) } == Set(f.keys).union(["lowerSince"]))
    }

    @Test func savedFileIsPrivateAndRoundTrips() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        let r = reading(week: 41, at: t0, fableUsed: 10)
        try store.save(r, label: "a")
        #expect(try store.load(label: "a") == r)
        let url = t.context.dataRoot.appendingPathComponent("state/readings/a.json")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
        #expect((mode as? NSNumber)?.intValue == 0o600)
        #expect(try store.load(label: "missing") == nil)
    }

    @Test func theHookRunsOnlyWhenTheCallerSaysSo() throws {
        let t = try TestHome()
        let calls = HookCalls()
        var store = ReadingStore(context: t.context)
        store.afterProbe = { label, _ in calls.add(label) }
        _ = try store.record(
            reading(week: 1, at: t0), label: "a", callsHook: true, fable: fable, now: t0)
        _ = try store.record(
            reading(week: 1, at: t0), label: "b", callsHook: false, fable: fable, now: t0)
        #expect(calls.labels == ["a"])
    }

    @Test func aStoredFarFutureResetDoesNotPinTheWindow() {
        let far = Date(timeIntervalSince1970: 9_000_000_000)
        let now = t0.addingTimeInterval(600)
        let merged = ReadingMerge.merge(
            stored: reading(week: 80, at: t0, resets: far),
            incoming: reading(week: 5, at: now, resets: reset), fableSettings: fable, now: now)
        #expect(merged.sevenDay?.usedPercent == 5)
        #expect(merged.sevenDay?.resetsAt == reset)
    }

    @Test func aStoredResetAtTheCeilingStillHoldsTheWindow() {
        let weekly = 7 * 86_400.0
        let atEdge = t0.addingTimeInterval(weekly + 600)
        let merged = ReadingMerge.merge(
            stored: reading(week: 80, at: t0, resets: atEdge),
            incoming: reading(week: 5, at: t0, resets: reset), fableSettings: fable, now: t0)
        #expect(merged.sevenDay?.usedPercent == 80)
        let beyond = t0.addingTimeInterval(weekly + 601)
        let replaced = ReadingMerge.merge(
            stored: reading(week: 80, at: t0, resets: beyond),
            incoming: reading(week: 5, at: t0, resets: reset), fableSettings: fable, now: t0)
        #expect(replaced.sevenDay?.usedPercent == 5)
    }

    @Test func aStoredFarFutureFableResetDoesNotPinTheFableReading() {
        let far = Date(timeIntervalSince1970: 9_000_000_000)
        let merged = ReadingMerge.merge(
            stored: reading(week: 80, at: t0, resets: far, fableUsed: 90),
            incoming: reading(week: 81, at: t0 + 60, resets: reset, fableUsed: 10),
            fableSettings: fable, now: t0 + 60)
        #expect(merged.fable?.usedPercent == 10)
    }

    func writeRaw(_ t: TestHome, _ text: String) throws {
        let url = t.context.dataRoot.appendingPathComponent("state/readings/a.json")
        try Data(text.utf8).write(to: url)
    }

    @Test func aStoredResetOrLowReadingTimeThatDoesNotDecodeReadsAsUnknownAndKeepsTheRest()
        throws
    {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        var stored = reading(week: 41, at: t0, fableUsed: 10)
        stored.windows[WindowName.sevenDay]?.lowerSince = t0 + 60
        stored.fable?.lowerSince = t0 + 60
        try store.save(stored, label: "a")
        #expect(try store.load(label: "a") == stored)
        let url = t.context.dataRoot.appendingPathComponent("state/readings/a.json")
        var text = try String(contentsOf: url, encoding: .utf8)
        for good in ["2027-01-16T11:46:40Z", "2027-01-15T08:01:00Z"] {
            #expect(text.components(separatedBy: good).count == 3)
            text = text.replacingOccurrences(of: good, with: "-4712-01-01T00:00:00Z")
        }
        try writeRaw(t, text)
        let loaded = try #require(try store.load(label: "a"))
        #expect(loaded.sevenDay?.usedPercent == 41)
        #expect(loaded.sevenDay?.resetsAt == nil && loaded.sevenDay?.lowerSince == nil)
        #expect(loaded.fable?.usedPercent == 10)
        #expect(loaded.fable?.resetsAt == nil && loaded.fable?.lowerSince == nil)
    }

    @Test func aStoredUseOutsideZeroToHundredIsDroppedOnLoad() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        var r = reading(week: 41, at: t0)
        r.windows[WindowName.fiveHour] = WindowReading(
            usedPercent: 1e9, resetsAt: reset, readAt: t0)
        try store.save(r, label: "a")
        let loaded = try #require(try store.load(label: "a"))
        #expect(loaded.fiveHour == nil)
        #expect(loaded.sevenDay?.usedPercent == 41)
    }

    @Test func aStoredWindowWhoseNameFailsTheProbesShapeIsDroppedOnLoad() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        var r = reading(week: 41, at: t0)
        for name in [
            "five_hour\n", "seven_day\r", "five_hour\r\n", "Monthly Extra", "monthly_extra",
        ] {
            r.windows[name] = WindowReading(usedPercent: 20, resetsAt: reset, readAt: t0)
        }
        try store.save(r, label: "a")
        let loaded = try #require(try store.load(label: "a"))
        #expect(Set(loaded.windows.keys) == [WindowName.sevenDay, "monthly_extra"])
        #expect(loaded.sevenDay?.usedPercent == 41)
        #expect(loaded.fiveHour == nil)
    }

    @Test func aDeleteThatLeavesAReadingThrowsWithItsFolderAndAMissingOneCountsAsDeleted()
        throws
    {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        try store.save(reading(week: 41, at: t0), label: "a")
        let folder = t.context.dataRoot.appendingPathComponent("state/readings").path
        let place = "~/.agent-balancer/state/readings"
        func refusal(_ label: String = "a") -> String? {
            do {
                try store.delete(label: label)
                return nil
            } catch {
                return (error as? ToolError)?.message ?? "\(error)"
            }
        }
        // A folder at 0500 still opens and reads, and keeps the unlink from working.
        #expect(chmod(folder, 0o500) == 0)
        let byMode = refusal()
        #expect(chmod(folder, 0o700) == 0)
        #expect(
            byMode?.hasPrefix(
                "The stored reading of 'a' in `\(place)` could not be deleted. Refused `\(place)`:")
                == true, "\(byMode ?? "nil")")
        #expect(byMode?.contains("`chmod 700 \(place)`") == true, "\(byMode ?? "nil")")
        #expect(try store.load(label: "a")?.sevenDay?.usedPercent == 41)

        // A locked file names the `chflags` that clears it.
        let file = folder + "/a.json"
        #expect(chflags(file, UInt32(UF_IMMUTABLE)) == 0)
        let byFlag = refusal()
        #expect(chflags(file, 0) == 0)
        #expect(
            byFlag?.contains("`chflags nouchg \(place)/a.json`") == true, "\(byFlag ?? "nil")")
        #expect(try store.load(label: "a") != nil)

        try store.delete(label: "a")
        #expect(try store.load(label: "a") == nil)
        #expect(refusal() == nil)
        // What `load` never reads as a reading may stay: a file that is not one, and a link.
        try writeRaw(t, "garbage")
        #expect(chmod(folder, 0o500) == 0)
        let notReading = refusal()
        #expect(chmod(folder, 0o700) == 0)
        #expect(notReading == nil, "\(notReading ?? "")")
        try FileManager.default.createSymbolicLink(
            atPath: folder + "/b.json", withDestinationPath: file)
        #expect(refusal("b") == nil)
        #expect(FileManager.default.fileExists(atPath: file))
    }

    @Test func aFileThatIsNotJSONLoadsAsNoReading() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        try store.save(reading(week: 41, at: t0), label: "a")
        try writeRaw(t, "garbage")
        #expect(try store.load(label: "a") == nil)
        let merged = try store.record(
            reading(week: 12, at: t0), label: "a", callsHook: false, fable: fable, now: t0)
        #expect(merged.sevenDay?.usedPercent == 12)
        #expect(try store.load(label: "a")?.sevenDay?.usedPercent == 12)

        // A file whose only fault is one reset time that does not decode still loads, so the
        // next reading merges into it: the stored weekly use holds, and the window whose reset
        // did not decode takes the new value.
        var damaged = reading(week: 80, at: t0)
        damaged.windows[WindowName.fiveHour] = WindowReading(
            usedPercent: 30, resetsAt: t0.addingTimeInterval(3600), readAt: t0)
        try store.save(damaged, label: "a")
        let url = t.context.dataRoot.appendingPathComponent("state/readings/a.json")
        let text = try String(contentsOf: url, encoding: .utf8)
        let fiveHourReset = "\"2027-01-15T09:00:00Z\""
        #expect(text.components(separatedBy: fiveHourReset).count == 2)
        try writeRaw(
            t, text.replacingOccurrences(of: fiveHourReset, with: "\"-4712-01-01T00:00:00Z\""))
        var next = reading(week: 12, at: t0 + 60)
        next.windows[WindowName.fiveHour] = WindowReading(
            usedPercent: 10, resetsAt: t0.addingTimeInterval(7200), readAt: t0 + 60)
        let kept = try store.record(next, label: "a", callsHook: false, fable: fable, now: t0 + 60)
        #expect(kept.sevenDay?.usedPercent == 80)
        #expect(kept.fiveHour?.usedPercent == 10)
    }

    @Test func recordRefusesAReadingWithoutTheWeeklyUseOrAStoredFiveHour() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        var both = reading(week: 40, at: t0)
        both.windows[WindowName.fiveHour] = WindowReading(
            usedPercent: 10, resetsAt: t0.addingTimeInterval(3600), readAt: t0)
        try store.save(both, label: "a")
        let url = t.context.dataRoot.appendingPathComponent("state/readings/a.json")
        let before = try Data(contentsOf: url)
        let later = t0.addingTimeInterval(7200)
        // The refusal is the only place that can advise the setting while a window is stored.
        #expect(
            throws: ToolError(
                "Check failed: the probe reply carried no 5-hour usage. If the plan has no 5-hour limit, run `agent-balancer config set <label> no-limit five_hour` in Terminal.",
                code: .checkFailed)
        ) {
            try store.record(
                reading(week: 45, at: later), label: "a", callsHook: false, fable: fable,
                now: later)
        }
        let noWeekly = Reading(
            readAt: later,
            windows: [
                WindowName.fiveHour: WindowReading(
                    usedPercent: 12, resetsAt: t0.addingTimeInterval(3600), readAt: later)
            ])
        #expect(throws: ToolError(ProbeReader.noWeekly, code: .checkFailed)) {
            try store.record(noWeekly, label: "a", callsHook: false, fable: fable, now: later)
        }
        #expect(try Data(contentsOf: url) == before)
        // With no five_hour stored, the weekly use alone is recorded.
        try store.save(reading(week: 40, at: t0), label: "b")
        let recorded = try store.record(
            reading(week: 45, at: later), label: "b", callsHook: false, fable: fable, now: later)
        #expect(recorded.sevenDay?.usedPercent == 45)
    }

    /// `no-limit five_hour` is the person's word that the plan has no such window, so a reply
    /// without one takes the stored one away, also one that a low reading holds.
    @Test(arguments: [false, true])
    func aReplyWithoutFiveHourDropsTheStoredOneWhenTheAccountHasNoSuchLimit(held: Bool) throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        let set = [WindowName.fiveHour]
        func five(_ used: Double, at: Date) -> WindowReading {
            WindowReading(usedPercent: used, resetsAt: t0.addingTimeInterval(3_600), readAt: at)
        }
        var both = reading(week: 40, at: t0)
        both.windows[WindowName.fiveHour] = five(97, at: t0)
        if held { both.windows[WindowName.fiveHour]?.lowerSince = t0 }
        both.windows["monthly_extra"] = WindowReading(usedPercent: 5, resetsAt: nil, readAt: t0)
        try store.save(both, label: "a")
        let url = t.context.dataRoot.appendingPathComponent("state/readings/a.json")
        let before = try Data(contentsOf: url)

        // The setting says nothing about the weekly use, so a reply without that is refused.
        let later = t0.addingTimeInterval(600)
        #expect(throws: ToolError(ProbeReader.noWeekly, code: .checkFailed)) {
            try store.record(
                Reading(readAt: later, windows: [WindowName.fiveHour: five(98, at: later)]),
                label: "a", callsHook: false, fable: fable, noLimit: set, now: later)
        }
        #expect(try Data(contentsOf: url) == before)

        try store.record(
            reading(week: 45, at: later), label: "a", callsHook: false, fable: fable,
            noLimit: set, now: later)
        let saved = try #require(try store.load(label: "a"))
        #expect(saved.sevenDay?.usedPercent == 45)
        #expect(saved.fiveHour == nil)
        #expect(saved.windows["monthly_extra"]?.usedPercent == 5)

        // A window that comes back is stored as it is read, and nothing of the old one holds it.
        let last = later.addingTimeInterval(600)
        var back = reading(week: 46, at: last)
        back.windows[WindowName.fiveHour] = five(12, at: last)
        try store.record(
            back, label: "a", callsHook: false, fable: fable, noLimit: set, now: last)
        #expect(try store.load(label: "a")?.fiveHour == five(12, at: last))
    }

    // Eviction: a stored window that the new probe reading does not carry goes once its value is
    // more than 32 days old or more than 60 seconds ahead; at most 14 other names stay.

    func other(_ used: Double, at: Date) -> WindowReading {
        WindowReading(usedPercent: used, resetsAt: nil, readAt: at)
    }

    @Test func aWindowNoReadingCarriedForMoreThan32DaysIsEvictedAtTheNextMerge() throws {
        let day = 86_400.0
        var stored = reading(week: 40, at: t0.addingTimeInterval(-40 * day))
        stored.windows["gone_33d"] = other(5, at: t0.addingTimeInterval(-33 * day))
        stored.windows["gone_32d1s"] = other(5, at: t0.addingTimeInterval(-32 * day - 1))
        stored.windows["kept_32d"] = other(5, at: t0.addingTimeInterval(-32 * day))
        stored.windows["kept_31d"] = other(5, at: t0.addingTimeInterval(-31 * day))
        stored.windows["gone_ahead_2m"] = other(5, at: t0.addingTimeInterval(120))
        stored.windows["kept_ahead_1m"] = other(5, at: t0.addingTimeInterval(60))
        stored.windows["carried_40d"] = other(5, at: t0.addingTimeInterval(-40 * day))
        var incoming = reading(week: 41, at: t0)
        incoming.windows["carried_40d"] = other(6, at: t0)
        let expected: Set<String> = [
            WindowName.sevenDay, "kept_32d", "kept_31d", "kept_ahead_1m", "carried_40d",
        ]
        let merged = ReadingMerge.merge(
            stored: stored, incoming: incoming, fableSettings: fable, now: t0)
        #expect(Set(merged.windows.keys) == expected)
        #expect(merged.windows["carried_40d"]?.usedPercent == 6)
        // The saved file holds the same names.
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        try store.save(stored, label: "a")
        try store.record(incoming, label: "a", callsHook: false, fable: fable, now: t0)
        #expect(Set(try #require(try store.load(label: "a")).windows.keys) == expected)
    }

    @Test func atMostFourteenOtherNamesStayWithTheNewReadingsNamesFirst() {
        var stored = reading(week: 40, at: t0)
        stored.windows[WindowName.fiveHour] = WindowReading(
            usedPercent: 10, resetsAt: t0.addingTimeInterval(3600), readAt: t0)
        for i in 0..<20 {
            stored.windows[String(format: "o%02d", i)] = other(
                1, at: t0.addingTimeInterval(-Double(i) * 3600))
        }
        // The oldest name is carried at a lower use, so it keeps its old time and stays only
        // because the new reading carries it.
        stored.windows["o19"]?.usedPercent = 9
        var incoming = reading(week: 41, at: t0)
        incoming.windows[WindowName.fiveHour] = stored.windows[WindowName.fiveHour]
        for name in ["n0", "n1", "o19"] { incoming.windows[name] = other(2, at: t0) }
        let merged = ReadingMerge.merge(
            stored: stored, incoming: incoming, fableSettings: fable, now: t0)
        // The carried names first, then the newest of the rest.
        let newest = (0..<11).map { String(format: "o%02d", $0) }
        #expect(
            Set(merged.windows.keys).subtracting(WindowName.picker)
                == Set(["n0", "n1", "o19"] + newest))
        #expect(merged.windows["o19"]?.usedPercent == 9)
        #expect(merged.fiveHour != nil && merged.sevenDay != nil)
        // With equal times, name order decides.
        var tied = reading(week: 40, at: t0)
        let names = (0..<20).map { String(format: "a%02d", $0) }
        for name in names.shuffled() { tied.windows[name] = other(1, at: t0) }
        let merged2 = ReadingMerge.merge(
            stored: tied, incoming: reading(week: 41, at: t0), fableSettings: fable, now: t0)
        #expect(Set(merged2.windows.keys).subtracting(WindowName.picker) == Set(names.prefix(14)))
    }

    @Test func theMergeNeverEvictsFiveHourOrSevenDay() {
        // Only a direct call can merge a reading that carries neither: the store refuses one.
        for at in [t0.addingTimeInterval(-40 * 86_400), t0.addingTimeInterval(3600)] {
            let stored = Reading(
                readAt: at,
                windows: [
                    WindowName.fiveHour: other(10, at: at), WindowName.sevenDay: other(96, at: at),
                ])
            let incoming = Reading(readAt: t0, windows: ["monthly_extra": other(1, at: t0)])
            let merged = ReadingMerge.merge(
                stored: stored, incoming: incoming, fableSettings: fable, now: t0)
            #expect(merged.fiveHour?.usedPercent == 10)
            #expect(merged.sevenDay?.usedPercent == 96)
        }
    }

    @Test func loadingAndSavingTheFableProbeTimeEvictNothing() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        var stored = reading(week: 40, at: t0)
        stored.windows["monthly_extra"] = other(5, at: t0.addingTimeInterval(-40 * 86_400))
        try store.save(stored, label: "a")
        #expect(try store.load(label: "a")?.windows["monthly_extra"] != nil)
        try store.noteFableAttempt(label: "a", at: t0)
        let after = try #require(try store.load(label: "a"))
        #expect(after.windows["monthly_extra"] != nil)
        #expect(after.fableProbedAt == t0)
    }

    @Test func eachStoredResetIsJudgedByItsOwnWindowLength() {
        let extra = "monthly_extra"
        let fiveHourCeiling = ResetBounds.storedCeiling(window: WindowName.fiveHour, now: t0)
        // Past the five_hour ceiling but inside the seven_day one; inside 31 days but past 7.
        let stored = Reading(
            readAt: t0,
            windows: [
                WindowName.fiveHour: WindowReading(
                    usedPercent: 80, resetsAt: fiveHourCeiling.addingTimeInterval(60), readAt: t0),
                extra: WindowReading(
                    usedPercent: 80, resetsAt: t0.addingTimeInterval(20 * 86_400), readAt: t0),
            ])
        let soon = t0.addingTimeInterval(3600)
        let incoming = Reading(
            readAt: t0,
            windows: [
                WindowName.fiveHour: WindowReading(usedPercent: 5, resetsAt: soon, readAt: t0),
                extra: WindowReading(usedPercent: 5, resetsAt: soon, readAt: t0),
            ])
        let merged = ReadingMerge.merge(
            stored: stored, incoming: incoming, fableSettings: fable, now: t0)
        #expect(merged.fiveHour?.usedPercent == 5)
        #expect(merged.windows[extra]?.usedPercent == 80)
    }

    @Test func theResetBoundsHoldPerWindowName() {
        let now = t0
        #expect(
            ResetBounds.contains(
                now.addingTimeInterval(5 * 3600 + 300), window: "five_hour", readAt: now))
        #expect(
            !ResetBounds.contains(
                now.addingTimeInterval(5 * 3600 + 301), window: "five_hour", readAt: now))
        #expect(
            !ResetBounds.contains(
                Date(timeIntervalSince1970: .infinity), window: "seven_day", readAt: now))
        #expect(
            !ResetBounds.contains(
                Date(timeIntervalSince1970: .nan), window: "seven_day", readAt: now))
    }
}

// MARK: a change whose save fails keeps the reading it deleted first

extension ReadingStoreTests {
    @Test func anEmailChangeWhoseSaveRunsOutOfDiskPutsTheReadingBack() throws {
        let t = try TestHome()
        let context = t.context
        try FileManager.default.createDirectory(
            at: context.dataRoot, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let main = Account(
            label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
            expectedPlanTier: "max_20x", accountKey: "key-main")
        try ConfigStore(context: context).save(Config(accounts: [main]))
        try HookRecord(context: context).record(.empty)
        let store = ReadingStore(context: context)
        try store.save(reading(week: 40, at: t0), label: "main")
        let before = try #require(try store.load(label: "main"))

        // The seam is keyed by file name only, so it fails just the writes under this test's data root.
        let real = try #require(realpath(context.dataRoot.path, nil))
        defer { free(real) }
        let root = String(cString: real)
        NoFollowWriter.writeCall.seam.set(ConfigStore.fileName) { fd, bytes, count in
            var path = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
            let named = path.withUnsafeMutableBytes { fcntl(fd, F_GETPATH, $0.baseAddress!) == 0 }
            guard named, String(decoding: path.prefix { $0 != 0 }, as: UTF8.self).hasPrefix(root)
            else {
                return Darwin.write(fd, bytes, count)
            }
            errno = ENOSPC
            return -1
        }
        defer { NoFollowWriter.writeCall.seam.set(ConfigStore.fileName, nil) }
        var said: String?
        do {
            _ = try TokenAccounts.changeAccount(context: context, label: "main") { config in
                config.accounts[0].email = "m2@example.com"
            }
        } catch { said = ToolError.text(of: error) }
        NoFollowWriter.writeCall.seam.set(ConfigStore.fileName, nil)

        #expect(said?.contains(Messages.diskFull) == true, "\(said ?? "nil")")
        #expect(
            try ConfigStore(context: context).loadRequired().accounts[0].email == "main@example.com"
        )
        #expect(try store.load(label: "main") == before)
    }
}
