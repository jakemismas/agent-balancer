import Foundation
import Testing

@testable import Core

/// An account that had a window and loses it, run through the tool's own writing: the check
/// notes each refused reply, and the status rebuild writes its lines after it.
@Suite struct NoLimitLostWindowTests {
    static let day: TimeInterval = 86_400
    static let hour: TimeInterval = 3_600

    func reading(week: Double, at: Date, five: Bool) -> Reading {
        var windows = [
            WindowName.sevenDay: WindowReading(
                usedPercent: week, resetsAt: at.addingTimeInterval(5 * Self.day), readAt: at)
        ]
        if five {
            windows[WindowName.fiveHour] = WindowReading(
                usedPercent: 5, resetsAt: at.addingTimeInterval(Self.hour), readAt: at)
        }
        return Reading(readAt: at, windows: windows)
    }

    struct Box {
        let t: TestHome
        let config: Config
        let store: ReadingStore
        let base: Date
        var taken: [String: Int] = [:]
    }

    func box(labels: [String]) throws -> Box {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_in")
        try t.fakeProbe("ok.jsonl")
        var config = Config(
            accounts: labels.map {
                Account(label: $0, kind: Kind.token, role: Role.pool, accountKey: "key-" + $0)
            })
        config.fable.probe = false
        try ConfigStore(context: t.context).save(config)
        try HookRecord(context: t.context).record(.empty)
        for label in labels { _ = try t.makeTokenFile(label: label, secret: Canaries.oauth()) }
        return Box(
            t: t, config: config, store: ReadingStore(context: t.context),
            base: Date().addingTimeInterval(-Self.hour))
    }

    /// One hour of the tool: each label in `plain` shows its window and each in `lost` replies
    /// without it, which a check refuses or takes; then the status is rebuilt.
    func hour(
        _ box: inout Box, _ index: Int, plain: [String], lost: [String], failing: [String] = []
    ) throws {
        let at = box.base.addingTimeInterval(Double(index) * Self.hour)
        var observations = StatusObservations()
        for label in plain {
            try box.store.save(
                reading(week: 20 + Double(index) / 4, at: at, five: true), label: label)
        }
        for label in failing { try box.store.noteFailedCheck(label: label, at: at) }
        for label in lost {
            let account = try #require(box.config.accounts.first { $0.label == label })
            let incoming = reading(week: 10 + Double(index) / 4, at: at, five: false)
            do {
                try box.store.record(
                    incoming, label: label, callsHook: false, fable: FableSettings(),
                    auto: NoLimitDetection.auto(
                        for: account, config: box.config, store: box.store,
                        context: box.t.context), now: at)
                if box.taken[label] == nil { box.taken[label] = index }
            } catch let error as ToolError where error.code == .checkFailed {
                try box.store.noteFailedCheck(label: label, at: at)
                observations.probe[label] = ProbeObservation(
                    error: Issue(.checkFailed, .error, error.message),
                    accountKey: account.accountKey,
                    failedAt: at)
            }
        }
        // The reset times of a stored reading move with the clock, so the rebuild sees a new
        // signature for the same read time.
        for label in lost {
            if var stored = try box.store.load(label: label), stored.fiveHour != nil,
                var week = stored.sevenDay
            {
                week.resetsAt = week.resetsAt?.addingTimeInterval(Self.hour)
                stored.windows[WindowName.sevenDay] = week
                try box.store.save(stored, label: label)
            }
        }
        try StatusBuilder.rebuild(context: box.t.context, observations: observations, now: at)
        // A later `status` or `pick` rebuilds again, with no check of its own to report.
        try StatusBuilder.rebuild(
            context: box.t.context, now: at.addingTimeInterval(Self.hour / 2))
    }

    @Test func aLostWindowIsTakenOffThroughTheToolsOwnWriting() throws {
        var box = try box(labels: ["lost", "other"])
        try box.store.save(reading(week: 10, at: box.base, five: true), label: "lost")
        try hour(&box, 0, plain: ["other"], lost: [])
        for index in 1...90 {
            try hour(&box, index, plain: ["other"], lost: ["lost"])
            if box.taken["lost"] != nil { break }
        }
        let taken = try #require(box.taken["lost"])
        // The first note is at hour 1, so three days later is hour 73.
        #expect(taken == 73)
        let lines = try ReadingHistory(context: box.t.context).read(label: "lost")
        // The rebuild wrote the old window line again after the notes; the rule reads past it.
        #expect(lines.filter { $0.fiveHour != nil }.count > 2)
    }

    /// Three accounts lose the window one day apart. Each shows its window until the day it loses
    /// it, and its stored reading with that window stays while its own checks fail.
    @Test func aWitnessWhoseOwnCheckFailedIsNoWitness() throws {
        var box = try box(labels: ["a", "b", "c"])
        for label in ["a", "b", "c"] {
            try box.store.save(reading(week: 10, at: box.base, five: true), label: label)
        }
        try hour(&box, 0, plain: ["a", "b", "c"], lost: [])
        for index in 1...130 {
            var plain: [String] = []
            var lost = ["a"]
            if index < 25 { plain.append("b") } else { lost.append("b") }
            if index < 49 { plain.append("c") } else { lost.append("c") }
            try hour(&box, index, plain: plain, lost: lost)
        }
        #expect(box.taken.isEmpty)
    }

    @Test func aWitnessThatFailedOnceAndShowsItsWindowAgainCounts() throws {
        var box = try box(labels: ["lost", "other"])
        try box.store.save(reading(week: 10, at: box.base, five: true), label: "lost")
        try hour(&box, 0, plain: ["other"], lost: [])
        for index in 1...90 {
            // The witness fails at hour 30 and again at hour 73, then shows its window.
            let fails = index == 30 || index == 73
            try hour(
                &box, index, plain: fails ? [] : ["other"], lost: ["lost"],
                failing: fails ? ["other"] : [])
            if box.taken["lost"] != nil { break }
        }
        #expect(box.taken["lost"] == 74)
    }

    @Test func whenAllAccountsLoseTheWindowTogetherNoneIsTaken() throws {
        var box = try box(labels: ["lost", "other"])
        for label in ["lost", "other"] {
            try box.store.save(reading(week: 10, at: box.base, five: true), label: label)
        }
        try hour(&box, 0, plain: [], lost: [])
        for index in 1...100 { try hour(&box, index, plain: [], lost: ["lost", "other"]) }
        #expect(box.taken.isEmpty)
    }

    /// A reply with a window soon after a refused one is written to the history, though the last
    /// line of the file is the note of the refusal, which the rebuild's own mark does not know.
    @Test func aWindowThatReturnsSoonAfterANoteIsWritten() throws {
        let box = try box(labels: ["lost", "other"])
        let store = box.store
        try store.save(reading(week: 10, at: box.base, five: true), label: "lost")
        try store.save(reading(week: 20, at: box.base, five: true), label: "other")
        try StatusBuilder.rebuild(
            context: box.t.context, now: box.base.addingTimeInterval(180))
        // The refused reply is noted 16 minutes after the last line, and no line follows it.
        let refused = box.base.addingTimeInterval(960)
        let account = try #require(box.config.accounts.first { $0.label == "lost" })
        #expect(throws: ToolError.self) {
            try store.record(
                reading(week: 11, at: refused, five: false), label: "lost", callsHook: false,
                fable: FableSettings(),
                auto: NoLimitDetection.auto(
                    for: account, config: box.config, store: store, context: box.t.context),
                now: refused)
        }
        try StatusBuilder.rebuild(context: box.t.context, now: refused)
        let back = box.base.addingTimeInterval(1_020)
        try store.save(reading(week: 12, at: back, five: true), label: "lost")
        var observations = StatusObservations()
        observations.probe["lost"] = ProbeObservation(
            error: nil, readAt: .at(back), accountKey: "key-lost")
        try StatusBuilder.rebuild(context: box.t.context, observations: observations, now: back)
        let lines = try ReadingHistory(context: box.t.context).read(label: "lost")
        #expect(lines.map { $0.fiveHour != nil } == [true, false, true])
    }
}
