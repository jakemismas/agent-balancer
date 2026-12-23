import Foundation
import Testing

@testable import Core

/// An account that had a 5-hour window and stops reporting it: each such reply is noted as one
/// more reading without a window and refused until the readings show no limit and another account
/// still shows a window.
@Suite struct NoLimitTrapTests {
    static let day: TimeInterval = 86_400
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func reading(week: Double, at: Date, five: Bool) -> Reading {
        var windows = [
            WindowName.sevenDay: WindowReading(
                usedPercent: week, resetsAt: start.addingTimeInterval(7 * Self.day), readAt: at)
        ]
        if five {
            windows[WindowName.fiveHour] = WindowReading(
                usedPercent: 5, resetsAt: at.addingTimeInterval(3_600), readAt: at)
        }
        return Reading(readAt: at, windows: windows)
    }

    func pool(
        _ noLimit: [String]? = nil, role: String = Role.pool, detect: Bool? = nil
    ) -> Account {
        var account = Account(
            label: "pool-a", kind: Kind.token, role: role, accountKey: "key-pool-a",
            noLimit: noLimit)
        account.detectNoLimit = detect
        return account
    }

    /// Stores a first reading with a window, then offers one reply without it every 4 hours for
    /// `days`, the week rising by one point a reply. `witness` says what the others show at each
    /// step. Returns what each reply did, in order.
    func run(
        days: Double, account: Account? = nil, witness: (Date) -> [Reading],
        context: ToolContext
    ) throws -> (refused: [Date], taken: [Date], store: ReadingStore) {
        let store = ReadingStore(context: context)
        let account = account ?? pool()
        try store.save(reading(week: 10, at: start, five: true), label: account.label)
        var refused: [Date] = []
        var taken: [Date] = []
        var step = 1
        while Double(step) * 14_400 <= days * Self.day {
            let at = start.addingTimeInterval(Double(step) * 14_400)
            let incoming = reading(week: 10 + Double(step), at: at, five: false)
            do {
                try store.record(
                    incoming, label: account.label, callsHook: false, fable: FableSettings(),
                    noLimit: account.noLimit,
                    auto: NoLimitDetection.auto(
                        for: account, config: Config(accounts: [account]), store: store,
                        context: context
                    ).map {
                        var shown = $0
                        shown.witnesses = witness(at)
                        return shown
                    }, now: at)
                taken.append(at)
            } catch let error as ToolError where error.code == .checkFailed {
                #expect(error.message == ReadingStore.noFiveHourText)
                refused.append(at)
            }
            step += 1
        }
        return (refused, taken, store)
    }

    @Test func anAccountThatHadAWindowIsTakenOnceTheRuleHoldsWithAWitness() throws {
        let t = try TestHome()
        let result = try run(
            days: 4, witness: { [self] in [reading(week: 20, at: $0, five: true)] },
            context: t.context)
        let first = try #require(result.taken.first)
        // The first note is 4 hours after the start, so the 19th reply is the first 3 days on.
        #expect(first.timeIntervalSince(start) == 3 * Self.day + 14_400)
        #expect(result.refused.allSatisfy { $0 < first })
        #expect(result.refused.count == 18)
        let stored = try #require(try result.store.load(label: "pool-a"))
        #expect(stored.fiveHour == nil)
        let lines = try ReadingHistory(context: t.context).read(label: "pool-a")
        #expect(lines.allSatisfy { $0.fiveHour == nil && $0.source == ReadingSource.probe })
        #expect(lines.count >= 12)
    }

    @Test func withoutAWitnessTheReplyStaysRefusedAndNothingIsStored() throws {
        let t = try TestHome()
        let result = try run(days: 6, witness: { _ in [] }, context: t.context)
        #expect(result.taken.isEmpty)
        let stored = try #require(try result.store.load(label: "pool-a"))
        #expect(stored.fiveHour != nil && stored.readAt == start)
    }

    /// Claude Code changes its output: every account loses the window in the same pass, so the
    /// last window another account showed is older than the first reply without one.
    @Test func whenAllAccountsLoseTheWindowAtOnceNoOneIsDetected() throws {
        let t = try TestHome()
        let result = try run(
            days: 8, witness: { [self] _ in [reading(week: 20, at: start, five: true)] },
            context: t.context)
        #expect(result.taken.isEmpty)
        let stored = try #require(try result.store.load(label: "pool-a"))
        #expect(stored.fiveHour != nil)
    }

    @Test func aPersonsWordWinsAgainstTheDetection() throws {
        // none: the tool never guesses, so the reply stays refused.
        let one = try TestHome()
        let none = try run(
            days: 6, account: pool(detect: false),
            witness: { [self] in [reading(week: 20, at: $0, five: true)] }, context: one.context)
        #expect(none.taken.isEmpty)
        // five_hour: the setting takes the window off at once, as it always did.
        let two = try TestHome()
        let set = try run(
            days: 1, account: pool([WindowName.fiveHour]), witness: { _ in [] },
            context: two.context)
        #expect(set.refused.isEmpty && set.taken.count == 6)
    }

    /// With the history off (`history.retentionDays` 0) the note writes nothing, and the reply stays
    /// refused, because a rule that reads the history can never hold.
    @Test func withTheHistoryOffTheNoteWritesNoLine() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        let account = pool()
        try store.save(reading(week: 10, at: start, five: true), label: "pool-a")
        var config = Config(accounts: [account])
        config.history.retentionDays = 0
        let auto = try #require(
            NoLimitDetection.auto(for: account, config: config, store: store, context: t.context))
        #expect(auto.retentionDays == 0)
        let at = start.addingTimeInterval(14_400)
        #expect(throws: ToolError.self) {
            try store.record(
                reading(week: 11, at: at, five: false), label: "pool-a", callsHook: false,
                fable: FableSettings(), auto: auto, now: at)
        }
        #expect(try ReadingHistory(context: t.context).read(label: "pool-a").isEmpty)
    }

    @Test func aMainAccountKeepsItsRefusal() throws {
        let t = try TestHome()
        let main = pool(role: Role.main)
        let store = ReadingStore(context: t.context)
        #expect(
            NoLimitDetection.auto(
                for: main, config: Config(accounts: [main]), store: store, context: t.context)
                == nil)
        let result = try run(
            days: 6, account: main,
            witness: { [self] in [reading(week: 20, at: $0, five: true)] }, context: t.context)
        #expect(result.taken.isEmpty)
    }

    @Test func anIdleAccountProvesNothing() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        let account = pool()
        try store.save(reading(week: 10, at: start, five: true), label: "pool-a")
        var taken = 0
        for step in 1...40 {
            let at = start.addingTimeInterval(Double(step) * 14_400)
            do {
                try store.record(
                    reading(week: 10, at: at, five: false), label: "pool-a", callsHook: false,
                    fable: FableSettings(),
                    auto: NoLimitDetection.Auto(
                        account: account, context: t.context, from: nil,
                        witnesses: [reading(week: 20, at: at, five: true)]), now: at)
                taken += 1
            } catch let error as ToolError where error.code == .checkFailed {}
        }
        #expect(taken == 0)
    }

    /// The history takes one line in 15 minutes, as the rebuild does, so refresh runs that come
    /// close together never pile up readings that stand for the same hour.
    @Test func aRefusedReplyCloseToTheLastNoteAddsNoLine() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        let account = pool()
        try store.save(reading(week: 10, at: start, five: true), label: "pool-a")
        for (step, seconds) in [60.0, 300, 899, 960, 1_200].enumerated() {
            let at = start.addingTimeInterval(seconds)
            _ = try? store.record(
                reading(week: 11 + Double(step), at: at, five: false), label: "pool-a",
                callsHook: false, fable: FableSettings(),
                auto: NoLimitDetection.Auto(
                    account: account, context: t.context, from: nil, witnesses: []), now: at)
        }
        let lines = try ReadingHistory(context: t.context).read(label: "pool-a")
        #expect(lines.map { $0.at.timeIntervalSince(start) } == [60, 960])
    }
}
