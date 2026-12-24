import Foundation
import Testing

@testable import Core

/// A limit an error or an end hid: the entry keeps it, and the `recovered` that ends the error is
/// followed in the same rebuild by the `limited` or `limit_cleared` it hid.
extension HistoryTests {
    func probe(_ code: StateCode?) -> StatusObservations {
        var obs = StatusObservations()
        obs.probe["main"] = ProbeObservation(error: code.map { Issue($0, .error, "Probe: x.") })
        return obs
    }

    func types(_ built: StatusBuild) -> [String] { built.events.map(\.type) }

    /// Rebuilds of `main` limited at weekly 97 at `now`, then in a probe's error ten minutes on,
    /// with the same reading.
    func limitedThenError() -> (limited: StatusBuild, error: StatusBuild) {
        let a = account()
        let limited = build([a], reading: reading(weekly: 97, at: now))
        let error = build(
            [a], reading: reading(weekly: 97, at: now), previous: limited.current,
            observations: probe(.checkFailed), at: now.addingTimeInterval(600))
        return (limited, error)
    }

    @Test func aLimitAnErrorHidIsClearedRightAfterItsRecovery() throws {
        let (limited, error) = limitedThenError()
        #expect(types(limited) == ["account_added", "limited"])
        #expect(types(error) == ["error"])
        let first = try #require(limited.events.last)
        // The entry keeps the limit through the error; the status does not show it.
        let kept = try #require(error.current.accounts["main"])
        #expect(kept.state == "error" && kept.limitedWindow == "weekly")
        #expect(kept.limitedUntil == first.resetsAt && kept.limitedSince == now)
        #expect(error.document.accounts[0].limited == nil)
        let later = now.addingTimeInterval(1200)
        let recovered = build(
            [account()], reading: reading(weekly: 10, at: later), previous: error.current,
            observations: probe(nil), at: later)
        #expect(types(recovered) == ["recovered", "limit_cleared"])
        let cleared = try #require(recovered.events.last)
        #expect(cleared.window == first.window && cleared.resetsAt == first.resetsAt)
        #expect(cleared.text == "Limit cleared." && cleared.code == nil)
        #expect(recovered.events.map(\.notBefore) == [now, now])
        let entry = try #require(recovered.current.accounts["main"])
        #expect(entry.state == "ok" && entry.limitedWindow == nil)
        #expect(entry.limitedUntil == nil && entry.limitedSince == nil)
    }

    @Test func aLimitAnErrorHidIsWrittenRightAfterItsRecovery() throws {
        let a = account()
        let ok = build([a], reading: reading(weekly: 40, at: now))
        let error = build(
            [a], reading: reading(weekly: 40, at: now), previous: ok.current,
            observations: probe(.checkFailed), at: now.addingTimeInterval(600))
        #expect(types(error) == ["error"])
        #expect(error.current.accounts["main"]?.limitedWindow == nil)
        let later = now.addingTimeInterval(1200)
        let recovered = build(
            [a], reading: reading(weekly: 96, at: later), previous: error.current,
            observations: probe(nil), at: later)
        #expect(types(recovered) == ["recovered", "limited"])
        let limited = try #require(recovered.events.last)
        #expect(limited.window == "weekly")
        #expect(limited.resetsAt == later.addingTimeInterval(86_400))
        #expect(limited.text.hasPrefix("Limited until "))
        #expect(recovered.events.map(\.notBefore) == [now, now])
        #expect(recovered.document.accounts[0].limited?.since == later)
    }

    @Test func aLimitThatOutlastsTheErrorWritesNoSecondLimitedAndKeepsItsSince() throws {
        let (limited, error) = limitedThenError()
        let later = now.addingTimeInterval(1200)
        let recovered = build(
            [account()], reading: reading(weekly: 96, at: later), previous: error.current,
            observations: probe(nil), at: later)
        #expect(
            types(limited) + types(error) + types(recovered)
                == ["account_added", "limited", "error", "recovered"])
        let row = recovered.document.accounts[0]
        #expect(row.state == "limited" && row.limited?.since == now)
        // The window and reset are the new reading's.
        #expect(row.limited?.until == later.addingTimeInterval(86_400))
    }

    /// The limit moves from the 5-hour window to the week while the account stays limited.
    @Test(arguments: [false, true])
    func aLimitThatMovesToAnotherWindowWritesNoEventAndKeepsItsStart(errorBetween: Bool) {
        func both(five: Double, weekly: Double, at time: Date) -> Reading {
            Reading(
                readAt: time,
                windows: [
                    WindowName.fiveHour: WindowReading(
                        usedPercent: five, resetsAt: time.addingTimeInterval(7_200), readAt: time),
                    WindowName.sevenDay: WindowReading(
                        usedPercent: weekly, resetsAt: time.addingTimeInterval(86_400),
                        readAt: time),
                ])
        }
        let a = account()
        let first = build([a], reading: both(five: 97, weekly: 40, at: now))
        #expect(types(first) == ["account_added", "limited"])
        #expect(first.events.last?.window == "fiveHour")
        var last = first
        if errorBetween {
            last = build(
                [a], reading: both(five: 97, weekly: 40, at: now), previous: first.current,
                observations: probe(.checkFailed), at: now.addingTimeInterval(600))
            #expect(types(last) == ["error"])
        }
        let later = now.addingTimeInterval(1200)
        let moved = build(
            [a], reading: both(five: 10, weekly: 97, at: later), previous: last.current,
            observations: probe(nil), at: later)
        #expect(types(moved) == (errorBetween ? ["recovered"] : []))
        let limit = moved.document.accounts[0].limited
        #expect(limit?.window == "weekly" && limit?.since == now)
        #expect(limit?.until == later.addingTimeInterval(86_400))
    }

    @Test func anErrorWhoseCodeChangesKeepsTheLimit() throws {
        let (limited, error) = limitedThenError()
        let other = build(
            [account()], reading: reading(weekly: 97, at: now), previous: error.current,
            observations: probe(.wrongAccount), at: now.addingTimeInterval(900))
        #expect(types(other) == ["error"] && other.events.first?.code == "wrong_account")
        let kept = try #require(other.current.accounts["main"])
        #expect(kept.limitedWindow == "weekly" && kept.limitedSince == now)
        #expect(kept.limitedUntil == limited.events.last?.resetsAt)
        let later = now.addingTimeInterval(1200)
        let recovered = build(
            [account()], reading: reading(weekly: 10, at: later), previous: other.current,
            observations: probe(nil), at: later)
        #expect(types(recovered) == ["recovered", "limit_cleared"])
        #expect(recovered.events.last?.resetsAt == limited.events.last?.resetsAt)
    }

    @Test func aDroppedReadingWritesNoLimitClearedAfterTheRecovery() {
        let (_, error) = limitedThenError()
        let later = now.addingTimeInterval(1200)
        var obs = probe(nil)
        obs.readingDropped = ["main"]
        let recovered = build(
            [account()], reading: reading(weekly: 10, at: later), previous: error.current,
            observations: obs, at: later)
        #expect(types(recovered) == ["recovered"])
    }

    /// The reading goes as the error begins, or as the account recovers from it. Either way the old
    /// sign-in's limit neither clears nor gives the new sign-in's limit its start.
    @Test(arguments: [true, false], [10.0, 96.0])
    func aDroppedReadingTakesTheLimitTheErrorKept(droppedFirst: Bool, weekly: Double) throws {
        let (limited, plain) = limitedThenError()
        var obs = probe(.wrongAccount)
        obs.readingDropped = ["main"]
        let dropped = build(
            [account()], reading: nil, previous: limited.current, observations: obs,
            at: now.addingTimeInterval(600))
        #expect(types(dropped) == ["error"])
        let entry = try #require(dropped.current.accounts["main"])
        #expect(entry.limitedWindow == nil && entry.limitedUntil == nil)
        #expect(entry.limitedSince == nil)
        obs = probe(nil)
        if !droppedFirst { obs.readingDropped = ["main"] }
        let later = now.addingTimeInterval(1200)
        let recovered = build(
            [account()], reading: reading(weekly: weekly, at: later),
            previous: droppedFirst ? dropped.current : plain.current, observations: obs, at: later)
        #expect(types(recovered) == (weekly == 96 ? ["recovered", "limited"] : ["recovered"]))
        #expect(recovered.document.accounts[0].limited?.since == (weekly == 96 ? later : nil))
    }

    @Test func aDroppedReadingGivesTheNextLimitItsOwnStart() {
        let (limited, _) = limitedThenError()
        let later = now.addingTimeInterval(1200)
        var obs = probe(nil)
        obs.readingDropped = ["main"]
        let again = build(
            [account()], reading: reading(weekly: 96, at: later), previous: limited.current,
            observations: obs, at: later)
        #expect(types(again) == [])
        #expect(again.document.accounts[0].limited?.since == later)
    }

    @Test func aCurrentFileWrittenBeforeTheChangeHoldsNoLimitSoItsRecoveryWritesOnlyRecovered()
        throws
    {
        // An earlier version cleared the limit as the entry went into error.
        var (_, error) = limitedThenError()
        var entry = try #require(error.current.accounts["main"])
        entry.limitedWindow = nil
        entry.limitedUntil = nil
        entry.limitedSince = nil
        error.current.accounts["main"] = entry
        let later = now.addingTimeInterval(1200)
        let recovered = build(
            [account()], reading: reading(weekly: 10, at: later), previous: error.current,
            observations: probe(nil), at: later)
        #expect(types(recovered) == ["recovered"])
        // No event says that the old limit is over, so the status has to.
        let row = recovered.document.accounts[0]
        #expect(row.state == "ok" && row.limited == nil)
    }

    @Test func anEndedAccountKeepsItsLimitUntilItsRecovery() throws {
        let (limited, _) = limitedThenError()
        var ending = account()
        ending.endsAt = "2026-11-01"
        let ended = build(
            [ending], reading: reading(weekly: 97, at: now), previous: limited.current,
            at: now.addingTimeInterval(600))
        #expect(types(ended) == ["error"] && ended.events.first?.code == "account_ended")
        let kept = try #require(ended.current.accounts["main"])
        #expect(kept.state == "ended" && kept.limitedWindow == "weekly")
        #expect(kept.limitedSince == now && kept.limitedUntil == limited.events.last?.resetsAt)
        let later = now.addingTimeInterval(1200)
        let recovered = build(
            [account()], reading: reading(weekly: 10, at: later), previous: ended.current,
            at: later)
        #expect(types(recovered) == ["recovered", "limit_cleared"])
        #expect(recovered.events.last?.window == "weekly")
    }

    @Test func theRecoveryAndTheLimitItHidTakeConsecutiveNumbersInTheRecord() throws {
        let t = try TestHome()
        let context = t.context
        try ConfigStore(context: context).save(Config(accounts: [account()]))
        try HookRecord(context: context).record(.empty)
        let store = ReadingStore(context: context)
        try store.save(reading(weekly: 97, at: now), label: "main")
        try StatusBuilder.rebuild(context: context, now: now)
        try StatusBuilder.rebuild(
            context: context, observations: probe(.checkFailed), now: now.addingTimeInterval(600))
        let later = now.addingTimeInterval(1200)
        try store.save(reading(weekly: 10, at: later), label: "main")
        try StatusBuilder.rebuild(context: context, observations: probe(nil), now: later)
        let events = try EventLog(context: context).answer(EventsQuery(), now: later).events
        #expect(
            events.map(\.type) == [
                "account_added", "limited", "error", "recovered", "limit_cleared",
            ])
        let seqs = events.map(\.seq)
        #expect(seqs == Array(seqs[0]..<(seqs[0] + 5)))
        let first = try #require(events.first { $0.type == "limited" })
        let last = try #require(events.last)
        #expect(last.window == first.window && last.resetsAt == first.resetsAt)
        #expect(last.notBefore == events[3].notBefore)
    }

    /// A reset exactly seven days on reads as its date in an event too, since the weekday alone
    /// would read as today.
    @Test func aLimitEventWithAResetSevenDaysOnNamesTheDate() throws {
        let resets = now.addingTimeInterval(7 * 86_400)
        let limited = build(
            [account()],
            reading: Reading(
                readAt: now,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 97, resetsAt: resets, readAt: now)
                ]))
        let text = try #require(limited.events.last { $0.type == "limited" }?.text)
        #expect(text == "Limited until \(MenuFormat.when(resets, now: now)).")
        #expect(text != "Limited until \(MenuFormat.when(resets)).")
    }

    @Test func aCodexLimitEventWithAResetSevenDaysOnNamesTheDate() throws {
        let t = try TestHome()
        let resets = now.addingTimeInterval(7 * 86_400)
        CodexLimit.record(
            account: Account(label: "cx", kind: Kind.token, role: Role.pool),
            limit: CodexLimit(window: WindowName.sevenDay, resetsAt: resets),
            context: t.context, now: now)
        let events = try EventLog(context: t.context).answer(EventsQuery()).events
        let text = try #require(events.first { $0.type == "limited" }?.text)
        #expect(text == "Limited until \(MenuFormat.when(resets, now: now)).")
        #expect(text != "Limited until \(MenuFormat.when(resets)).")
    }
}
