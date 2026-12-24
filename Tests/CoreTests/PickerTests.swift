import Foundation
import Testing

@testable import Core

@Suite struct PickerTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    func reading(
        week: Double, five: Double? = 10, resetDays: Double = 3, fable: FableReading? = nil,
        readAge: TimeInterval = 60, source: String = ReadingSource.probe
    ) -> Reading {
        var windows = [
            WindowName.sevenDay: WindowReading(
                usedPercent: week, resetsAt: Self.now.addingTimeInterval(resetDays * 86_400),
                readAt: Self.now)
        ]
        if let five {
            windows[WindowName.fiveHour] = WindowReading(
                usedPercent: five, resetsAt: Self.now.addingTimeInterval(3_600), readAt: Self.now)
        }
        return Reading(
            source: source, readAt: Self.now.addingTimeInterval(-readAge), windows: windows,
            fable: fable)
    }

    func pool(_ label: String, _ tune: (inout Account) -> Void = { _ in }) -> Account {
        var a = Account(label: label, kind: Kind.token, role: Role.pool)
        tune(&a)
        return a
    }

    func main(_ label: String = "main") -> Account {
        Account(label: label, kind: Kind.login, role: Role.main, email: "main@example.com")
    }

    func decide(
        _ inputs: [PickInput], model: PickModel = .other, leases: [String: Int] = [:],
        tune: (inout Config) -> Void = { _ in }
    ) -> PickDecision {
        var config = Config()
        tune(&config)
        return Picker.decide(
            inputs: inputs, config: config, model: model, openLeases: leases, now: Self.now)
    }

    func reason(_ d: PickDecision, _ label: String) -> String {
        d.candidates.first { $0.label == label }?.reason ?? ""
    }

    // MARK: The reserve line

    @Test(arguments: [
        (7.0, 50.0), (5.0, 50.0), (4.5, 56.7), (4.0, 63.3), (3.5, 70.0), (3.0, 76.7),
        (2.5, 83.3), (2.0, 90.0), (1.0, 90.0), (0.5, 90.0),
    ])
    func theLineFollowsTheWorkedTable(days: Double, line: Double) {
        let got = Picker.reserveLine(.standard, daysLeft: days)
        #expect(abs(got - line) < 0.05)
    }

    @Test func theMainAccountLaunchesOnlyWhenUsePlusMarginIsUnderTheLine() {
        let ok = decide([PickInput(account: main(), reading: reading(week: 45, resetDays: 7))])
        #expect(ok.chosen == 0)
        let over = decide([PickInput(account: main(), reading: reading(week: 45.1, resetDays: 7))])
        #expect(over.chosen == nil)
        #expect(reason(over, "main").contains("reserve line"))
        let late = decide([PickInput(account: main(), reading: reading(week: 65, resetDays: 3.5))])
        #expect(late.chosen == 0)
    }

    @Test func theMainAccountNeedsFiveHourRoomForARun() {
        let blocked = decide([PickInput(account: main(), reading: reading(week: 10, five: 92))])
        #expect(blocked.chosen == nil)
        #expect(reason(blocked, "main").contains("5-hour"))
        let fine = decide([PickInput(account: main(), reading: reading(week: 10, five: 89))])
        #expect(fine.chosen == 0)
    }

    @Test func theMainAccountNeedsAProbeReading() {
        let d = decide([
            PickInput(
                account: main(), reading: reading(week: 10, source: ReadingSource.estimate))
        ])
        #expect(d.chosen == nil)
    }

    // MARK: Pool rules and ranking

    @Test func aPoolAccountNeedsRoomBelowTheLimitedLine() {
        let d = decide([
            PickInput(account: pool("a"), reading: reading(week: 89.9)),
            PickInput(account: pool("b"), reading: reading(week: 90)),
            PickInput(account: pool("c"), reading: reading(week: 95)),
        ])
        #expect(d.candidates.map(\.eligible) == [true, true, false])
        #expect(reason(d, "c").hasPrefix("Limited until"))
        let tight = decide([PickInput(account: pool("a"), reading: reading(week: 90.1))])
        #expect(tight.chosen == nil)
        #expect(reason(tight, "a").contains("is left"))
    }

    @Test func aFullFiveHourWindowLimitsAnAccount() {
        let d = decide([PickInput(account: pool("a"), reading: reading(week: 10, five: 95))])
        #expect(d.chosen == nil)
        #expect(reason(d, "a").hasPrefix("Limited until"))
    }

    @Test func theSoonestResetWinsThenTheMostRoomThenConfigOrder() {
        let soon = decide([
            PickInput(account: pool("a"), reading: reading(week: 10, resetDays: 4)),
            PickInput(account: pool("b"), reading: reading(week: 60, resetDays: 1)),
        ])
        #expect(soon.chosen == 1)
        let room = decide([
            PickInput(account: pool("a"), reading: reading(week: 50)),
            PickInput(account: pool("b"), reading: reading(week: 20)),
        ])
        #expect(room.chosen == 1)
        let order = decide([
            PickInput(account: pool("a"), reading: reading(week: 20)),
            PickInput(account: pool("b"), reading: reading(week: 20)),
        ])
        #expect(order.chosen == 0)
    }

    @Test func anEndingSoonAccountRanksAsIfItEndedInTwoDays() {
        let d = decide([
            PickInput(account: pool("a"), reading: reading(week: 10, resetDays: 3)),
            PickInput(
                account: pool("b") { $0.endingSoon = true },
                reading: reading(week: 10, resetDays: 6)),
        ])
        #expect(d.chosen == 1)
        #expect(d.reason.contains("ends"))
        // A known end that is sooner still ranks ahead of the assumption.
        var soonest = pool("c") { $0.endingSoon = true }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        soonest.endsAt = f.string(from: Self.now)
        let both = decide([
            PickInput(account: pool("b") { $0.endingSoon = true }, reading: reading(week: 10)),
            PickInput(account: soonest, reading: reading(week: 10, resetDays: 6)),
        ])
        #expect(both.chosen == 1)
    }

    @Test func anEndedAccountIsSkipped() {
        let d = decide([
            PickInput(
                account: pool("a") { $0.endsAt = "2000-01-01" }, reading: reading(week: 10))
        ])
        #expect(d.chosen == nil)
        #expect(reason(d, "a") == "Account ended.")
    }

    @Test func openLeasesAddExpectedRunUseSoCallersSpreadOut() {
        let inputs = [
            PickInput(account: pool("a"), reading: reading(week: 20)),
            PickInput(account: pool("b"), reading: reading(week: 22)),
        ]
        #expect(decide(inputs).chosen == 0)
        #expect(decide(inputs, leases: ["a": 1]).chosen == 1)
        let tight = decide(
            [PickInput(account: pool("a"), reading: reading(week: 80))], leases: ["a": 3])
        #expect(tight.chosen == nil)
    }

    @Test func nothingEligibleGivesNoLabelAndOneReasonPerAccount() {
        let d = decide([
            PickInput(account: pool("a"), reading: nil),
            PickInput(account: pool("b"), reading: reading(week: 10), skip: "excluded by caller"),
        ])
        #expect(d.chosen == nil)
        #expect(d.candidates.count == 2)
        #expect(reason(d, "a") == "no weekly reading")
        #expect(reason(d, "b") == "excluded by caller")
        #expect(d.reason.hasPrefix("No account has room."))
    }

    @Test func eachAccountOfARefusalEndsWithItsOwnPeriod() {
        let d = decide([
            PickInput(account: pool("a"), reading: reading(week: 10), skip: "excluded by caller"),
            PickInput(account: pool("b"), reading: reading(week: 10), skip: "excluded by caller"),
            PickInput(account: pool("c"), reading: reading(week: 99)),
        ])
        let head = "No account has room. a: excluded by caller. b: excluded by caller. c: "
        #expect(d.reason.hasPrefix(head))
    }

    @Test func aRegistryOfOtherEnginesOnlyNamesTheFlagsForThem() {
        var codex = pool("cx")
        codex.engine = Engine.codex
        let d = decide([]) { $0.accounts = [codex] }
        #expect(d.chosen == nil)
        #expect(d.reason.hasPrefix("No account has room. No Claude Code account is configured."))
        #expect(d.reason.contains("--engine"))
        #expect(d.reason.contains("--task"))
        #expect(
            decide([]).reason
                == "No account is configured. Run `agent-balancer init`, or `agent-balancer add <label>`."
        )
    }

    // MARK: Checks that failed

    @Test func aFailedCheckEndsTheStaleReasonAndTheAnswerSaysNoAccountWasChecked() {
        let old = reading(week: 10, readAge: 1_200)
        let d = decide([
            PickInput(account: pool("a"), reading: old, checkFailure: "no answer from the service"),
            PickInput(account: pool("b"), reading: old, checkFailure: ""),
            PickInput(account: pool("c"), reading: nil, skip: "login rejected"),
        ])
        #expect(d.unchecked)
        #expect(
            reason(d, "a") == "stale reading, refresh failed: no answer from the service")
        #expect(reason(d, "b") == "stale reading, refresh failed")
        #expect(d.reason.hasPrefix("No account could be checked. a: "))
    }

    @Test func anAccountRefusedForItsUseKeepsTheOldWords() {
        let d = decide([
            PickInput(
                account: pool("a"), reading: reading(week: 10, readAge: 1_200),
                checkFailure: "no answer from the service"),
            PickInput(account: pool("b"), reading: reading(week: 99)),
        ])
        #expect(!d.unchecked)
        #expect(d.reason.hasPrefix("No account has room."))
    }

    @Test func noFailedCheckLeavesTheOldWords() {
        let d = decide([PickInput(account: pool("a"), reading: reading(week: 10, readAge: 1_200))])
        #expect(!d.unchecked)
        #expect(d.reason.hasPrefix("No account has room. a: stale reading, refresh failed"))
    }

    @Test func onlyTheToolsOwnTextsSayWhyACheckFailed() {
        func why(_ text: String) -> String {
            Messages.checkFailureWhy(Issue(.checkFailed, .error, text))
        }
        #expect(why(ProbeReader.noAnswer) == "no answer from the service")
        // The first sentence of the vendor's error that follows is never kept.
        #expect(
            why(ProbeReader.noAnswer + " Cannot load the settings of Example Org.")
                == "no answer from the service")
        #expect(
            why("Check failed: the service answered HTTP 503.") == "the service answered HTTP 503")
        #expect(
            why("Could not write pool-a.json. " + Messages.diskFull)
                == "Could not write pool-a.json. The disk is full.")
        #expect(why("Check failed: Cannot load the settings of Example Org.") == "")
        #expect(why("Login rejected for someone@example.com") == "")
    }

    // MARK: Stale readings

    @Test func aWindowResetBeforeAnotherEnginesPickNamesTheRefreshStep() {
        var passed = reading(week: 10, readAge: 20 * 60)
        passed.windows[WindowName.fiveHour]?.resetsAt = Self.now.addingTimeInterval(-5 * 60)
        let other = decide([
            PickInput(account: pool("a"), reading: passed, maxAgeMinutes: 75)
        ])
        #expect(
            reason(other, "a")
                == "a window reset since the reading; run `agent-balancer refresh`")
        // A pick that refreshes by itself keeps its words.
        let own = decide([PickInput(account: pool("a"), reading: passed)])
        #expect(reason(own, "a") == "window reset, refresh failed")
    }

    @Test func staleReadingsAreSkippedWithTheDocumentedReasons() {
        let old = decide([PickInput(account: pool("a"), reading: reading(week: 10, readAge: 1_000))]
        )
        #expect(reason(old, "a") == "stale reading, refresh failed")
        var passed = reading(week: 10)
        passed.windows[WindowName.sevenDay]?.resetsAt = Self.now.addingTimeInterval(-1)
        let reset = decide([PickInput(account: pool("a"), reading: passed)])
        #expect(reason(reset, "a") == "window reset, refresh failed")
        var noWeek = reading(week: 10)
        noWeek.windows[WindowName.sevenDay] = nil
        #expect(
            reason(decide([PickInput(account: pool("a"), reading: noWeek)]), "a")
                == "no weekly reading")
        var future = reading(week: 10)
        future.readAt = Self.now.addingTimeInterval(120)
        #expect(
            reason(decide([PickInput(account: pool("a"), reading: future)]), "a")
                == "stale reading, refresh failed")
    }

    // MARK: No 5-hour reading

    @Test func theMainAccountNeedsAFiveHourReading() {
        let missing = "No 5-hour reading, which the main account needs."
        let none = [PickInput(account: main(), reading: reading(week: 10, five: nil))]
        for d in [
            decide(none), decide(none, model: .fable), decide(none, model: .unknown),
            decide(none, leases: ["main": 1]),
        ] {
            #expect(d.chosen == nil)
            #expect(d.candidates.map(\.eligible) == [false])
            #expect(reason(d, "main") == missing)
            #expect(d.reason == "No account has room. main: " + missing)
        }
        // The 5-hour refusal comes before the Fable one, and before an unknown model's.
        for model in [PickModel.fable, .unknown] {
            let noFable = decide(
                [
                    PickInput(
                        account: main().withFable(false), reading: reading(week: 10, five: nil))
                ],
                model: model)
            #expect(noFable.chosen == nil, "\(model)")
            #expect(reason(noFable, "main") == missing, "\(model)")
        }
        // The rule follows the role, whatever the kind.
        for kind in [Kind.token, Kind.folder] {
            let other = Account(label: "m", kind: kind, role: Role.main)
            let d = decide([PickInput(account: other, reading: reading(week: 10, five: nil))])
            #expect(d.chosen == nil, "\(kind)")
            #expect(reason(d, "m") == missing, "\(kind)")
        }
        let known = decide([PickInput(account: main(), reading: reading(week: 10, five: 10))])
        #expect(known.chosen == 0)
        let over = decide([
            PickInput(account: main(), reading: reading(week: 45.1, five: nil, resetDays: 7))
        ])
        #expect(over.chosen == nil)
        #expect(reason(over, "main").contains("reserve line"))
        #expect(reason(over, "main") != missing)
    }

    @Test func aFiveHourWindowWithNoResetTimeCountsAsPresent() {
        func noReset(_ five: Double) -> Reading {
            var r = reading(week: 10, five: five)
            r.windows[WindowName.fiveHour]?.resetsAt = nil
            return r
        }
        let open = decide([PickInput(account: main(), reading: noReset(10))])
        #expect(open.chosen == 0)
        #expect(!open.reason.contains("5-hour"))
        let full = decide([PickInput(account: main(), reading: noReset(92))])
        #expect(full.chosen == nil)
        #expect(reason(full, "main") == "5-hour use 92.0% leaves no room for a run.")
        let pooled = decide([PickInput(account: pool("a"), reading: noReset(10))])
        #expect(pooled.chosen == 0)
        #expect(!reason(pooled, "a").contains("5-hour"))
    }

    @Test(.localZone("UTC")) func aPoolAccountWithNoFiveHourReadingGoesLast() {
        let day = Picker.shortTime(Self.now.addingTimeInterval(86_400))
        let fourDays = Picker.shortTime(Self.now.addingTimeInterval(4 * 86_400))
        let unknown = PickInput(
            account: pool("u"), reading: reading(week: 10, five: nil, resetDays: 1))
        let goLast =
            "Soonest weekly reset: resets \(fourDays). Accounts with no 5-hour reading go last."
        let plain = "Soonest weekly reset: resets \(fourDays)."
        let knownPool = PickInput(
            account: pool("k"), reading: reading(week: 10, five: 10, resetDays: 4))
        for known in [
            knownPool,
            PickInput(account: main(), reading: reading(week: 10, five: 10, resetDays: 4)),
        ] {
            let d = decide([unknown, known])
            #expect(d.chosen == 1)
            #expect(d.candidates.map(\.eligible) == [true, true])
            #expect(reason(d, "u") == "Resets \(day). 5-hour use unknown.")
            #expect(reason(d, known.account.label) == "Resets \(fourDays).")
            #expect(d.reason == goLast)
            let flipped = decide([known, unknown])
            #expect(flipped.chosen == 0)
            #expect(flipped.reason == goLast)
        }
        let refused = decide([
            unknown,
            PickInput(account: pool("k"), reading: reading(week: 95, five: 10, resetDays: 4)),
            PickInput(account: main(), reading: reading(week: 95, five: 10, resetDays: 4)),
        ])
        #expect(refused.chosen == 0)
        #expect(refused.reason == "Soonest weekly reset: resets \(day). 5-hour use unknown.")
        // Within the group, the soonest reset still goes first, and only the note is added.
        let later = PickInput(
            account: pool("v"), reading: reading(week: 10, five: nil, resetDays: 2))
        let twoUnknown = decide([later, unknown])
        #expect(twoUnknown.chosen == 1)
        #expect(twoUnknown.reason == "Soonest weekly reset: resets \(day). 5-hour use unknown.")
        // A refused account with no 5-hour window is not passed over.
        for left in [
            PickInput(account: main(), reading: reading(week: 10, five: nil)),
            PickInput(account: pool("r"), reading: reading(week: 95, five: nil)),
        ] {
            let d = decide([left, knownPool])
            #expect(d.chosen == 1)
            #expect(d.reason == plain)
        }
        // An unknown account that resets later is still passed over.
        let lateUnknown = PickInput(
            account: pool("w"), reading: reading(week: 10, five: nil, resetDays: 5))
        #expect(decide([lateUnknown, knownPool]).reason == goLast)
        let twoKnown = decide([
            knownPool,
            PickInput(account: pool("m"), reading: reading(week: 10, five: 10, resetDays: 5)),
        ])
        #expect(twoKnown.chosen == 0)
        #expect(twoKnown.reason == plain)
        // A known account whose week has no reset time still ranks ahead of an unknown one.
        var open = reading(week: 10, five: 10)
        open.windows[WindowName.sevenDay]?.resetsAt = nil
        let openKnown = decide([unknown, PickInput(account: pool("o"), reading: open)])
        #expect(openKnown.chosen == 1)
        #expect(openKnown.reason.hasSuffix(". Accounts with no 5-hour reading go last."))
        // An unknown account marked ending soon, which ranks as ending in 2 days, still goes last.
        let endingSoon = PickInput(
            account: pool("e") { $0.endingSoon = true },
            reading: reading(week: 10, five: nil, resetDays: 3))
        for order in [[endingSoon, knownPool], [knownPool, endingSoon]] {
            let d = decide(order)
            #expect(d.chosen.map { order[$0].account.label } == "k")
            #expect(d.reason == goLast)
        }
        let fable = decide([unknown, knownPool], model: .fable)
        #expect(fable.chosen == 1)
        #expect(
            fable.reason
                == "Soonest weekly reset: resets \(fourDays). Fable room guaranteed at 80% of cap. Accounts with no 5-hour reading go last."
        )
    }

    @Test(.localZone("UTC")) func aLonePoolAccountWithNoFiveHourReadingIsPicked() {
        func lone(_ week: Double) -> [PickInput] {
            [PickInput(account: pool("a"), reading: reading(week: week, five: nil))]
        }
        let resets = Picker.shortTime(Self.now.addingTimeInterval(3 * 86_400))
        let d = decide(lone(10))
        #expect(d.chosen == 0)
        #expect(reason(d, "a") == "Resets \(resets). 5-hour use unknown.")
        #expect(d.reason == "Soonest weekly reset: resets \(resets). 5-hour use unknown.")
        let fable = decide(lone(10), model: .fable)
        #expect(fable.chosen == 0)
        #expect(
            fable.reason
                == "Soonest weekly reset: resets \(resets). Fable room guaranteed at 80% of cap. 5-hour use unknown."
        )
        // Ranked by ending soon rather than by its weekly reset, the pick still says so.
        let soon = decide([
            PickInput(
                account: pool("a") { $0.endingSoon = true }, reading: reading(week: 10, five: nil))
        ])
        #expect(soon.chosen == 0)
        let ends = Picker.shortTime(Self.now.addingTimeInterval(2 * 86_400))
        #expect(soon.reason == "Soonest expiry: ends \(ends). 5-hour use unknown.")
        let leased = decide(lone(80), leases: ["a": 3])
        #expect(leased.chosen == nil)
        #expect(
            reason(leased, "a")
                == "Only 0.0% of the week is left, and 5% is needed (use 80.0% plus 15 points for 3 open picks). Open picks count; try again in a few minutes."
        )
        let tight = decide(lone(90.1))
        #expect(tight.chosen == nil)
        #expect(reason(tight, "a") == "Only 4.9% of the week is left, and 5% is needed.")
    }

    @Test func aFiveHourReasonNamesTheOpenPicksThatRaisedTheUse() {
        let pooled = decide(
            [PickInput(account: pool("a"), reading: reading(week: 10, five: 91))],
            leases: ["a": 1])
        #expect(
            reason(pooled, "a")
                == "5-hour use 91.0% plus 5 points for 1 open pick leaves no room. Open picks count; try again in a few minutes."
        )
        let primary = decide(
            [PickInput(account: main(), reading: reading(week: 10, five: 86))],
            leases: ["main": 2])
        #expect(
            reason(primary, "main")
                == "5-hour use 86.0% plus 10 points for 2 open picks leaves no room for a run. Open picks count; try again in a few minutes."
        )
        let plainMain = decide([PickInput(account: main(), reading: reading(week: 10, five: 92))])
        #expect(reason(plainMain, "main") == "5-hour use 92.0% leaves no room for a run.")
    }

    @Test func aLimitReasonNamesTheLaterOfTheTwoResets() {
        func limited(week: Double, five: Double, weekHours: Double, fiveHours: Double)
            -> PickInput
        {
            PickInput(
                account: pool("a"),
                reading: Reading(
                    source: ReadingSource.probe, readAt: Self.now.addingTimeInterval(-60),
                    windows: [
                        WindowName.sevenDay: WindowReading(
                            usedPercent: week,
                            resetsAt: Self.now.addingTimeInterval(weekHours * 3_600),
                            readAt: Self.now),
                        WindowName.fiveHour: WindowReading(
                            usedPercent: five,
                            resetsAt: Self.now.addingTimeInterval(fiveHours * 3_600),
                            readAt: Self.now),
                    ]))
        }
        let both = decide([limited(week: 97, five: 97, weekHours: 2.5, fiveHours: 3)])
        #expect(
            reason(both, "a")
                == "Limited until \(Picker.shortTime(Self.now.addingTimeInterval(3 * 3_600))).")
        // The weekly reset is the later one, or the 5-hour window is below the limit.
        let weekLater = decide([limited(week: 97, five: 97, weekHours: 4, fiveHours: 3)])
        #expect(
            reason(weekLater, "a")
                == "Limited until \(Picker.shortTime(Self.now.addingTimeInterval(4 * 3_600))).")
        let weekOnly = decide([limited(week: 97, five: 50, weekHours: 2.5, fiveHours: 3)])
        #expect(
            reason(weekOnly, "a")
                == "Limited until \(Picker.shortTime(Self.now.addingTimeInterval(2.5 * 3_600))).")
    }

    @Test func aResetSevenDaysAwayReadsAsADateAndOneThisWeekKeepsItsWeekday() {
        let week = Self.now.addingTimeInterval(7 * 86_400)
        let date = TimeFormat.string(week, "MMM d", in: LocalTime.zone)
        let limited = decide([
            PickInput(account: pool("a"), reading: reading(week: 97, resetDays: 7))
        ])
        #expect(reason(limited, "a") == "Limited until \(date).")
        #expect(limited.reason.contains("Limited until \(date)."))
        let soon = decide([PickInput(account: pool("a"), reading: reading(week: 97, resetDays: 3))])
        #expect(
            reason(soon, "a")
                == "Limited until \(Picker.shortTime(Self.now.addingTimeInterval(3 * 86_400))).")
        let open = decide([PickInput(account: pool("a"), reading: reading(week: 10, resetDays: 7))])
        #expect(open.reason.contains("resets \(date)") || open.reason.contains("Resets \(date)"))
    }

    @Test func aPickThatCheckedNothingForWantOfFiveHourUsageNamesTheStep() {
        let why = "the reply had no 5-hour usage"
        let old = reading(week: 10, readAge: 1_200)
        let d = decide([PickInput(account: pool("a"), reading: old, checkFailure: why)])
        #expect(d.unchecked)
        #expect(d.reason.contains("`agent-balancer status`"))
        let other = decide([
            PickInput(account: pool("a"), reading: old, checkFailure: "no answer from the service")
        ])
        #expect(!other.reason.contains("agent-balancer status"))
        let ended = decide([
            PickInput(account: pool("a"), reading: old, checkFailure: why),
            PickInput(account: pool("b"), reading: old, checkFailure: "Account ended."),
        ])
        #expect(!ended.reason.contains(".."))
        #expect(ended.reason.contains("`agent-balancer status`"))
    }

    @Test func aReasonNamesTheOpenPicksThatRaisedTheUse() {
        let one = decide(
            [PickInput(account: main(), reading: reading(week: 41, resetDays: 7))],
            leases: ["main": 1])
        #expect(one.chosen == nil)
        #expect(
            reason(one, "main")
                == "Weekly use 41.0% plus 5 points for 1 open pick (46.0%) is above the reserve line of 50.0% minus a 5 point margin."
        )
        let pooled = decide(
            [PickInput(account: pool("a"), reading: reading(week: 88))], leases: ["a": 1])
        #expect(
            reason(pooled, "a")
                == "Only 2.0% of the week is left, and 5% is needed (use 88.0% plus 5 points for 1 open pick). Open picks count; try again in a few minutes."
        )
        let none = decide([PickInput(account: pool("a"), reading: reading(week: 91))])
        #expect(reason(none, "a") == "Only 4.0% of the week is left, and 5% is needed.")
    }

    @Test func aRefusalThatOpenPicksDoNotCauseDoesNotBlameThem() {
        let pooled = decide(
            [PickInput(account: pool("a"), reading: reading(week: 91))], leases: ["a": 1])
        #expect(reason(pooled, "a") == "Only 4.0% of the week is left, and 5% is needed.")
        let reserve = decide(
            [PickInput(account: main(), reading: reading(week: 60, resetDays: 7))],
            leases: ["main": 1])
        #expect(
            reason(reserve, "main")
                == "Weekly use 60.0% is above the reserve line of 50.0% minus a 5 point margin.")
        let five = decide(
            [PickInput(account: main(), reading: reading(week: 10, five: 91))],
            leases: ["main": 1])
        #expect(reason(five, "main") == "5-hour use 91.0% leaves no room for a run.")
    }

    @Test func sixPoolAccountsWithOpenPicksAreAllNamedInTheRefusal() {
        let labels = ["a", "b", "c", "d", "e", "f"]
        let d = decide(
            labels.map { PickInput(account: pool($0), reading: reading(week: 88)) },
            leases: Dictionary(uniqueKeysWithValues: labels.map { ($0, 1) }))
        #expect(d.chosen == nil)
        #expect(d.reason.count > 800)
        #expect(d.reason.contains("f: Only 2.0%"))
        #expect(!d.reason.hasSuffix("..."))
    }

    @Test func aStoredFiveHourWindowThatResetStillRefusesBothRoles() {
        var passed = reading(week: 10)
        passed.windows[WindowName.fiveHour]?.resetsAt = Self.now.addingTimeInterval(-1)
        for account in [main(), pool("a")] {
            let d = decide([PickInput(account: account, reading: passed)])
            #expect(d.chosen == nil)
            #expect(reason(d, account.label) == "window reset, refresh failed")
        }
    }

    // MARK: Fable

    func fableReading(used: Double, weekly: Double, age: TimeInterval = 60) -> FableReading {
        FableReading(
            source: ReadingSource.probe, usedPercent: used,
            resetsAt: Self.now.addingTimeInterval(86_400),
            readAt: Self.now.addingTimeInterval(-age),
            weeklyUsedPercentAtRead: weekly)
    }

    @Test func aFableReadingDecidesByPercentOfTheCap() {
        func go(_ used: Double) -> PickDecision {
            decide(
                [
                    PickInput(
                        account: pool("a"),
                        reading: reading(week: 40, fable: fableReading(used: used, weekly: 40)))
                ], model: .fable)
        }
        #expect(go(90).chosen == 0)
        #expect(go(90).reason.contains("Fable at least 10% of cap left."))
        #expect(go(90.1).chosen == nil)
        #expect(reason(go(96), "a").hasPrefix("Fable limited"))
    }

    @Test func aStaleFableReadingFailsClosed() {
        let aged = decide(
            [
                PickInput(
                    account: pool("a"),
                    reading: reading(
                        week: 40, fable: fableReading(used: 10, weekly: 40, age: 90_000)))
            ], model: .fable)
        #expect(aged.chosen == nil)
        let risen = decide(
            [
                PickInput(
                    account: pool("a"),
                    reading: reading(week: 46, fable: fableReading(used: 10, weekly: 40)))
            ], model: .fable)
        #expect(risen.chosen == nil)
        #expect(reason(risen, "a").contains("stale"))
        let small = decide(
            [
                PickInput(
                    account: pool("a"),
                    reading: reading(week: 44, fable: fableReading(used: 10, weekly: 40)))
            ], model: .fable)
        #expect(small.chosen == 0)
    }

    @Test func withoutAFableReadingOnlyGuaranteedRoomCounts() {
        let ok = decide([PickInput(account: pool("a"), reading: reading(week: 41))], model: .fable)
        #expect(ok.chosen == 0)
        let no = decide([PickInput(account: pool("a"), reading: reading(week: 46))], model: .fable)
        #expect(no.chosen == nil)
        #expect(
            reason(no, "a")
                == "Fable room not readable and not guaranteed above 50% weekly use.")
        let off = decide(
            [
                PickInput(
                    account: pool("a"),
                    reading: reading(week: 46, fable: fableReading(used: 1, weekly: 46)))
            ], model: .fable, tune: { $0.fable.probe = false })
        #expect(off.chosen == nil)
    }

    @Test func fableLaunchesCanBeSwitchedOffPerAccount() {
        let d = decide(
            [
                PickInput(
                    account: main().withFable(false), reading: reading(week: 10)),
                PickInput(account: pool("b"), reading: reading(week: 10)),
            ], model: .fable)
        #expect(d.chosen == 1)
        #expect(reason(d, "main") == "Fable launches not allowed on the main account.")
        // A model the tool places as not Fable is not refused for it.
        let other = decide(
            [PickInput(account: main().withFable(false), reading: reading(week: 10))],
            model: PickModel.parse("haiku"))
        #expect(other.chosen == 0)
        #expect(!other.reason.contains("Model unknown"))
    }

    @Test func anUnknownModelSkipsAccountsThatRefuseFableLaunches() {
        let inputs = [
            PickInput(account: main().withFable(false), reading: reading(week: 10)),
            PickInput(account: pool("b").withFable(false), reading: reading(week: 10)),
            PickInput(account: pool("c"), reading: reading(week: 60)),
        ]
        let unknown = decide(inputs, model: .unknown)
        #expect(unknown.chosen == 2)
        #expect(
            reason(unknown, "main")
                == "Model unknown, and Fable launches not allowed on the main account.")
        #expect(
            reason(unknown, "b") == "Model unknown, and Fable launches not allowed on this account."
        )
        let resets = Picker.shortTime(Self.now.addingTimeInterval(3 * 86_400))
        #expect(
            unknown.reason
                == "Soonest weekly reset: resets \(resets). Model unknown, so Fable room not checked."
        )
        // A Fable pick checks the room that an unknown model leaves unchecked.
        let fable = decide(inputs, model: .fable)
        #expect(fable.chosen == nil)
        #expect(
            reason(fable, "c") == "Fable room not readable and not guaranteed above 50% weekly use."
        )
        let alone = decide([inputs[0]], model: .unknown)
        #expect(alone.chosen == nil)
        #expect(
            alone.reason
                == "No account has room. main: Model unknown, and Fable launches not allowed on the main account."
        )
    }

    /// With no `fable` key the main account takes no Fable launch and no model the tool cannot
    /// place, and is judged for another model; a pool account with no key is judged; `true` lets
    /// the main account in.
    @Test func aMainAccountWithNoFableKeyTakesNoFableLaunch() {
        let inputs = [
            PickInput(account: main(), reading: reading(week: 10, resetDays: 2)),
            PickInput(account: pool("b"), reading: reading(week: 10, resetDays: 4)),
        ]
        let fable = decide(inputs, model: PickModel.parse("claude-fable-5"))
        #expect(fable.chosen == 1)
        #expect(reason(fable, "main") == "Fable launches not allowed on the main account.")
        #expect(fable.candidates[1].eligible)
        let unknown = decide(inputs, model: PickModel.parse(nil))
        #expect(unknown.chosen == 1)
        #expect(
            reason(unknown, "main")
                == "Model unknown, and Fable launches not allowed on the main account.")
        #expect(unknown.candidates[1].eligible)
        let opus = decide(inputs, model: PickModel.parse("opus"))
        #expect(opus.chosen == 0)
        let allowed = [
            PickInput(account: main().withFable(true), reading: inputs[0].reading), inputs[1],
        ]
        #expect(decide(allowed, model: .fable).chosen == 0)
        #expect(decide(allowed, model: .unknown).chosen == 0)
    }

    /// Each role, key and model: a model placed as not Fable never reads the key, and an absent
    /// key is off on the main account and on on a pool account.
    @Test func theFableKeyAndItsDefaultForEachRoleAndModel() {
        for role in Role.all {
            for key in [nil, true, false] as [Bool?] {
                var account = Account(label: "a", kind: Kind.login, role: role)
                account.fable = key.map { AccountFable(allowLaunches: $0) }
                let allowed = key ?? (role == Role.pool)
                #expect(
                    account.fableLaunchesAllowed == allowed, "\(role) \(String(describing: key))")
                let place = role == Role.main ? "the main account" : "this account"
                let models: [(PickModel, String?)] = [
                    (.fable, "Fable launches not allowed on \(place)."),
                    (.unknown, "Model unknown, and Fable launches not allowed on \(place)."),
                    (.other, nil),
                ]
                for (model, refusal) in models {
                    let d = decide(
                        [PickInput(account: account, reading: reading(week: 10))], model: model)
                    let name = "\(role) \(String(describing: key)) \(model)"
                    if let refusal, !allowed {
                        #expect(d.chosen == nil, "\(name)")
                        #expect(reason(d, "a") == refusal, "\(name)")
                    } else {
                        #expect(d.chosen == 0, "\(name)")
                    }
                }
            }
        }
    }

    @Test func theUnknownModelNoteComesBeforeTheFiveHourSentence() {
        let d = decide(
            [PickInput(account: pool("a"), reading: reading(week: 10, five: nil))], model: .unknown)
        let resets = Picker.shortTime(Self.now.addingTimeInterval(3 * 86_400))
        #expect(
            d.reason
                == "Soonest weekly reset: resets \(resets). Model unknown, so Fable room not checked. 5-hour use unknown."
        )
    }

    @Test func modelNamesAreClassifiedAndValidated() {
        for name in [
            "fable", "FABLE", "fable[1m]", "claude-fable-5", "claude-fable-5-2", "sonnet-fable",
        ] {
            #expect(PickModel.parse(name) == .fable, "\(name)")
        }
        for name in [
            "opus", "haiku", "Sonnet", "OPUS", "opusplan", "opusplan[1m]", "sonnet[1m]",
            "claude-opus-5-5", "claude-3-5-haiku-20241022",
        ] {
            #expect(PickModel.parse(name) == .other, "\(name)")
        }
        // No name, or one placed neither way, may start a session on a Fable model.
        #expect(PickModel.parse(nil) == .unknown)
        for name in ["default", "best", "claude-mythos-5-2", "mystery"] {
            #expect(PickModel.parse(name) == .unknown, "\(name)")
        }
        #expect(PickModel.isValidName("sonnet[1m]"))
        #expect(!PickModel.isValidName("a b"))
        #expect(!PickModel.isValidName("x; rm"))
        #expect(!PickModel.isValidName(""))
    }

    @Test func theTypedStringsRefuseAQuoteInThePath() throws {
        #expect(try Recipe.launchArgs(settingsPath: "/a/b.json") == "--settings '/a/b.json'")
        #expect(throws: ToolError.self) { try Recipe.launchArgs(settingsPath: "/a/b'.json") }
        #expect(throws: ToolError.self) { try Recipe.launchArgs(settingsPath: "/a/\nb.json") }
        #expect(throws: ToolError.self) { try Recipe.launchArgs(settingsPath: "rel.json") }
    }
}

extension Account {
    fileprivate func withFable(_ allow: Bool) -> Account {
        var copy = self
        copy.fable = AccountFable(allowLaunches: allow)
        return copy
    }
}

/// The end rules rank a token account exactly as they rank a login account.
extension PickerTests {
    static func localDay(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    enum EndRule: CaseIterable {
        case none, endingSoon, endsToday

        func apply(_ account: inout Account) {
            switch self {
            case .none: break
            case .endingSoon: account.endingSoon = true
            case .endsToday: account.endsAt = PickerTests.localDay(PickerTests.now)
            }
        }
    }

    /// The position (0 or 1) pick chooses for two accounts with the same reading.
    func winner(_ first: Account, _ second: Account) -> (Int?, String) {
        let d = decide([
            PickInput(account: first, reading: reading(week: 10, resetDays: 6)),
            PickInput(account: second, reading: reading(week: 10, resetDays: 6)),
        ])
        return (d.chosen, d.reason)
    }

    @Test func theEndRulesRankATokenAccountAsTheyRankALoginAccount() {
        for firstRule in EndRule.allCases {
            for secondRule in EndRule.allCases {
                var answers: [Int?] = []
                for (firstKind, secondKind) in [(Kind.login, Kind.token), (Kind.token, Kind.login)]
                {
                    var first = Account(label: "first", kind: firstKind, role: Role.pool)
                    var second = Account(label: "second", kind: secondKind, role: Role.pool)
                    firstRule.apply(&first)
                    secondRule.apply(&second)
                    let (chosen, reason) = winner(first, second)
                    answers.append(chosen)
                    let marked = chosen == 0 ? firstRule : secondRule
                    #expect(reason.contains(marked == .none ? "weekly reset" : "ends"))
                }
                #expect(answers[0] == answers[1], "\(firstRule) then \(secondRule)")
            }
        }
        // The rules themselves: a mark moves the second account ahead, and a known end today
        // beats the ending-soon assumption of two days.
        for kinds in [(Kind.login, Kind.token), (Kind.token, Kind.login)] {
            let plain = Account(label: "plain", kind: kinds.0, role: Role.pool)
            var soon = Account(label: "soon", kind: kinds.1, role: Role.pool)
            EndRule.endingSoon.apply(&soon)
            #expect(winner(plain, soon).0 == 1)
            var today = Account(label: "today", kind: kinds.0, role: Role.pool)
            EndRule.endsToday.apply(&today)
            #expect(winner(soon, today).0 == 1)
            #expect(winner(today, soon).0 == 0)
            #expect(winner(plain, Account(label: "x", kind: kinds.1, role: Role.pool)).0 == 0)
        }
    }

    @Test func anEndedAccountIsSkippedWhateverItsKind() {
        for kind in [Kind.login, Kind.token] {
            let ended = Account(label: "gone", kind: kind, role: Role.pool, endsAt: "2000-01-01")
            let d = decide([PickInput(account: ended, reading: reading(week: 10))])
            #expect(d.chosen == nil)
            #expect(reason(d, "gone") == "Account ended.")
        }
    }
}
