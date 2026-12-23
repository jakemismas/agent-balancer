import Foundation
import Testing

@testable import Core

/// An account's last day ends at the first moment of the next local day. Where the clocks skip
/// that day's midnight it starts at 01:00, and the pick, the status, the menu's day count and the
/// Manage list end the account there, not a second before. Each zone is bound to its own task.
@Suite struct EndOfDayWithNoMidnightTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let zone: String
        let ends: String
        /// The first moment of the day after `ends`, in UTC.
        let end: String
        /// That moment's local hour: 1 where the day has no midnight.
        let hour: Int
        /// `ends` as the menu writes it.
        let shown: String
        var testDescription: String { "\(zone) \(ends)" }
    }

    static let cases: [Case] = [
        Case(
            zone: "Atlantic/Azores", ends: "2026-03-28", end: "2026-03-29T01:00:00Z", hour: 1,
            shown: "Mar 28"),
        Case(
            zone: "America/Santiago", ends: "2026-09-05", end: "2026-09-06T04:00:00Z", hour: 1,
            shown: "Sep 5"),
        Case(
            zone: "Asia/Beirut", ends: "2026-03-28", end: "2026-03-28T22:00:00Z", hour: 1,
            shown: "Mar 28"),
        // The same night, but its clocks move at 01:00, so the midnight is there.
        Case(
            zone: "Europe/Lisbon", ends: "2026-03-28", end: "2026-03-29T00:00:00Z", hour: 0,
            shown: "Mar 28"),
        // The last day itself has no midnight; the next one has.
        Case(
            zone: "Atlantic/Azores", ends: "2026-03-29", end: "2026-03-30T00:00:00Z", hour: 0,
            shown: "Mar 29"),
        Case(
            zone: "America/Santiago", ends: "2026-09-06", end: "2026-09-07T03:00:00Z", hour: 0,
            shown: "Sep 6"),
        Case(
            zone: "Asia/Beirut", ends: "2026-03-29", end: "2026-03-29T21:00:00Z", hour: 0,
            shown: "Mar 29"),
        // The clocks go back from midnight to 23:00, so the last day has 25 hours.
        Case(
            zone: "Asia/Beirut", ends: "2026-10-24", end: "2026-10-24T22:00:00Z", hour: 0,
            shown: "Oct 24"),
        // The next day has two midnights, as the clocks go back from 01:00; the first one ends it.
        Case(
            zone: "Atlantic/Azores", ends: "2026-10-24", end: "2026-10-25T00:00:00Z", hour: 0,
            shown: "Oct 24"),
    ]

    /// One second before the end, at it, and one second after.
    static let steps: [(offset: TimeInterval, ended: Bool)] = [(-1, false), (0, true), (1, true)]

    static func moment(_ iso: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: iso))
    }

    /// A fresh reading with room, so only the end can stop the account.
    static func reading(_ now: Date) -> Reading {
        Reading(
            readAt: now,
            windows: [
                WindowName.sevenDay: WindowReading(
                    usedPercent: 10, resetsAt: now.addingTimeInterval(3 * 86_400), readAt: now),
                WindowName.fiveHour: WindowReading(
                    usedPercent: 10, resetsAt: now.addingTimeInterval(3_600), readAt: now),
            ])
    }

    @Test(arguments: cases) func theEndIsTheFirstMomentOfTheNextLocalDay(_ c: Case) throws {
        let zone = try #require(TimeZone(identifier: c.zone))
        let end = try Self.moment(c.end)
        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        // The zone data moves the clocks where the case says it does.
        #expect(local.component(.hour, from: end) == c.hour)
        #expect(local.component(.minute, from: end) == 0)
        let jump = zone.secondsFromGMT(for: end) - zone.secondsFromGMT(for: end - 1)
        #expect(jump == (c.hour == 1 ? 3_600 : 0))
        #expect(LocalTime.$taskZone.withValue(zone) { Picker.endsAtEnd(c.ends) } == end)
        // The end uses the zone it is given, not the one bound to the task.
        let other = try #require(TimeZone(identifier: "Pacific/Kiritimati"))
        #expect(LocalTime.$taskZone.withValue(other) { Picker.endsAtEnd(c.ends, in: zone) } == end)
    }

    @Test(arguments: cases) func thePickEndsTheAccountAtTheEnd(_ c: Case) throws {
        let zone = try #require(TimeZone(identifier: c.zone))
        let end = try Self.moment(c.end)
        let home = try TestHome()
        defer { withExtendedLifetime(home) {} }
        let account = Account(label: "pool-a", kind: Kind.token, role: Role.pool, endsAt: c.ends)
        for step in Self.steps {
            let now = end.addingTimeInterval(step.offset)
            var service = PickService(context: home.context)
            service.clock = { now }
            let (decision, skip) = LocalTime.$taskZone.withValue(zone) {
                (
                    Picker.decide(
                        inputs: [PickInput(account: account, reading: Self.reading(now))],
                        config: Config(), model: .other, openLeases: [:], now: now),
                    service.registrySkip(
                        account, config: Config(accounts: [account]), request: PickRequest())
                )
            }
            #expect(decision.chosen == (step.ended ? nil : 0), "\(step.offset)")
            #expect(
                (decision.candidates.first?.reason == "Account ended.") == step.ended,
                "\(step.offset)")
            #expect(skip?.reason == (step.ended ? "account ended" : nil), "\(step.offset)")
        }
    }

    @Test(arguments: cases) func theStatusEndsTheAccountAtTheEnd(_ c: Case) throws {
        let zone = try #require(TimeZone(identifier: c.zone))
        let end = try Self.moment(c.end)
        let account = Account(
            label: "pool-a", kind: Kind.login, role: Role.pool, email: "pool-a@example.com",
            expectedPlanTier: "max_20x", endsAt: c.ends)
        for step in Self.steps {
            let now = end.addingTimeInterval(step.offset)
            var seen = StatusObservations()
            seen.auth["pool-a"] = AuthObservation(
                error: nil, planTier: "max_20x",
                loginExpiresAt: now.addingTimeInterval(30 * 86_400),
                signedIn: true)
            let built = LocalTime.$taskZone.withValue(zone) {
                StatusBuilder.build(
                    config: Config(accounts: [account]), readings: ["pool-a": Self.reading(now)],
                    previous: CurrentFile(), observations: seen, sessions: .empty, tokens: [:],
                    launchExists: { _ in true }, launchUnchecked: { _ in false }, now: now,
                    settingsFile: statusFileShown)
            }
            let row = try #require(built.document.accounts.first)
            #expect(row.state == (step.ended ? "ended" : "ok"), "\(step.offset)")
            #expect(row.error?.code == (step.ended ? "account_ended" : nil), "\(step.offset)")
        }
    }

    @Test(arguments: cases) func theMenuCountsDownToTheEndAndNotPastIt(_ c: Case) throws {
        let zone = try #require(TimeZone(identifier: c.zone))
        let end = try Self.moment(c.end)
        let snapshot = try EndBadgeRuleTests.account(endsAt: c.ends)
        for step in Self.steps {
            let now = end.addingTimeInterval(step.offset)
            let (days, ended, open) = LocalTime.$taskZone.withValue(zone) {
                (
                    MenuFormat.daysUntil(c.ends, now: now),
                    ManageBuilder.endedText(snapshot, now: now),
                    ConfigValidator.isTodayOrLater(c.ends, now: now)
                )
            }
            #expect(days == (step.ended ? -1 : 0), "\(step.offset)")
            #expect(ended == (step.ended ? "ended \(c.shown)" : "ended"), "\(step.offset)")
            #expect(open == !step.ended, "\(step.offset)")
        }
    }

    /// Every half hour from a day and a half before the end to half a day after it.
    @Test(arguments: cases) func theDayCountTurnsNegativeOnlyOnceTheAccountHasEnded(_ c: Case)
        throws
    {
        let zone = try #require(TimeZone(identifier: c.zone))
        let end = try Self.moment(c.end)
        for half in -72...24 {
            let now = end.addingTimeInterval(Double(half) * 1_800)
            let days = LocalTime.$taskZone.withValue(zone) {
                MenuFormat.daysUntil(c.ends, now: now)
            }
            let count = try #require(days, "\(half)")
            #expect((count < 0) == (now >= end), "\(half)")
            #expect((-1...1).contains(count), "\(half)")
        }
    }
}
