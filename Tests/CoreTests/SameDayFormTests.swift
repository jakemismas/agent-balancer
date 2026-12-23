import Foundation
import Testing

@testable import Core

/// The times that switch form on "the same local day as now" read the bound zone at each call:
/// across local midnight, across a zone change and across the daylight saving changes.
@Suite struct SameDayFormTests {
    static func at(_ iso: String) -> Date { TimeFormatTests.at(iso) }

    static func zone(_ id: String) -> TimeZone { TimeFormatTests.zone(id) }

    static func snapshot() throws -> AccountSnapshot {
        let text =
            #"{ "schemaVersion": 1, "accounts": [ { "label": "lab", "role": "pool", "kind": "token", "state": "ok", "readingsAge": 0 } ] }"#
        guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(text.utf8)),
            let first = snapshot.accounts.first
        else { throw TimeFormatTestsUnread() }
        return first
    }

    /// The three same-day patterns for one reading, in the bound zone.
    static func forms(read: Date, now: Date, in id: String) throws -> [String] {
        let account = try snapshot()
        return LocalTime.$taskZone.withValue(zone(id)) {
            [
                ManageBuilder.spokenTime(read, today: true, now: now),
                ManageBuilder.lastChecked(account, checked: read, now: now).value,
                MenuFormat.resetWhen(read, now: now),
            ]
        }
    }

    /// Noon on Monday Nov 16 in Los Angeles.
    static let noon = at("2026-11-16T20:00:00Z")

    @Test func eachFormFlipsAtLosAngelesMidnightAndNotAMinuteBefore() throws {
        let sameDay = ["12 PM", "12:00 PM", "12:00 PM"]
        let nextDay = ["Monday 12 PM", "Nov 16, 12:00 PM", "Mon 12:00 PM"]
        let id = "America/Los_Angeles"
        #expect(
            try Self.forms(read: Self.noon, now: Self.at("2026-11-17T07:59:00Z"), in: id) == sameDay
        )
        #expect(
            try Self.forms(read: Self.noon, now: Self.at("2026-11-17T07:59:59Z"), in: id) == sameDay
        )
        #expect(
            try Self.forms(read: Self.noon, now: Self.at("2026-11-17T08:00:00Z"), in: id) == nextDay
        )
        #expect(
            try Self.forms(read: Self.noon, now: Self.at("2026-11-17T08:01:00Z"), in: id) == nextDay
        )
        #expect(
            try Self.forms(read: Self.noon, now: Self.at("2026-11-16T08:00:00Z"), in: id) == sameDay
        )
        #expect(
            try Self.forms(read: Self.noon, now: Self.at("2026-11-16T07:59:00Z"), in: id) == nextDay
        )
    }

    /// A weekly reset exactly seven days on names the date: the weekday alone would read as today.
    @Test func aWeeklyResetOnTheSameWeekdayNextWeekNamesTheDate() {
        let la = Self.zone("America/Los_Angeles")
        let tuesday = Self.at("2026-12-22T17:30:00Z")
        func text(_ reset: String, now: Date) -> String? {
            LocalTime.$taskZone.withValue(la) {
                MenuBuilder.resetText(five: nil, weekly: Self.at(reset), now: now)
            }
        }
        #expect(text("2026-12-29T16:00:00Z", now: tuesday) == "Resets Dec 29")
        #expect(text("2026-12-22T22:00:00Z", now: tuesday) == "Resets Tue 2:00 PM")
        #expect(text("2026-12-22T16:00:00Z", now: tuesday) == "Reset at 8:00 AM")
        #expect(
            text("2026-12-29T16:00:00Z", now: Self.at("2026-12-23T17:30:00Z"))
                == "Resets Tue 8:00 AM")
    }

    @Test func aBoundZoneChangeIsReadByTheNextCall() throws {
        let read = Self.at("2026-11-16T17:00:00Z")
        let now = Self.at("2026-11-16T19:00:00Z")
        let la = ["9 AM", "9:00 AM", "9:00 AM"]
        let kolkata = ["Monday 10:30 PM", "Nov 16, 10:30 PM", "Mon 10:30 PM"]
        #expect(try Self.forms(read: read, now: now, in: "America/Los_Angeles") == la)
        #expect(try Self.forms(read: read, now: now, in: "Asia/Kolkata") == kolkata)
        #expect(try Self.forms(read: read, now: now, in: "America/Los_Angeles") == la)
        #expect(
            try Self.forms(read: read, now: now, in: "Pacific/Chatham")
                == ["6:45 AM", "6:45 AM", "6:45 AM"])
    }

    /// The text of each fixed pattern for `instant` in Los Angeles; `now` is two days on, so the
    /// last-checked row takes its day form.
    static func patterns(_ instant: Date) throws -> [String] {
        let account = try snapshot()
        let later = instant.addingTimeInterval(2 * 86_400)
        return LocalTime.$taskZone.withValue(zone("America/Los_Angeles")) {
            [
                TimeFormat.clock(instant, in: LocalTime.zone),
                TimeFormat.weekdayClock(instant, in: LocalTime.zone),
                MenuFormat.when(instant),
                LoginKind.shortDate(instant),
                ManageBuilder.lastChecked(account, checked: instant, now: later).value,
            ]
        }
    }

    @Test func theSpringForwardChangeIsPinnedOnBothSides() throws {
        #expect(
            try Self.patterns(Self.at("2026-03-08T09:59:00Z"))
                == ["1:59 AM", "Sun 1:59 AM", "Sun 1:59 AM", "Mar 8", "Mar 8, 1:59 AM"])
        #expect(
            try Self.patterns(Self.at("2026-03-08T10:00:00Z"))
                == ["3:00 AM", "Sun 3:00 AM", "Sun 3:00 AM", "Mar 8", "Mar 8, 3:00 AM"])
    }

    @Test func theFallBackChangeIsPinnedOnBothSides() throws {
        #expect(
            try Self.patterns(Self.at("2026-11-01T08:59:00Z"))
                == ["1:59 AM", "Sun 1:59 AM", "Sun 1:59 AM", "Nov 1", "Nov 1, 1:59 AM"])
        #expect(
            try Self.patterns(Self.at("2026-11-01T09:00:00Z"))
                == ["1:00 AM", "Sun 1:00 AM", "Sun 1:00 AM", "Nov 1", "Nov 1, 1:00 AM"])
    }

    @Test func theSameDayRuleHoldsAcrossTheChanges() throws {
        let id = "America/Los_Angeles"
        // The 23-hour day: 00:00 PST to 24:00 PDT is one local day.
        let early = Self.at("2026-03-08T08:00:00Z")
        let late = Self.at("2026-03-09T06:59:00Z")
        #expect(try Self.forms(read: early, now: late, in: id)[2] == "12:00 AM")
        #expect(
            try Self.forms(read: early, now: Self.at("2026-03-09T07:00:00Z"), in: id)[2]
                == "Sun 12:00 AM")
        // The 25-hour day: 00:00 PDT to 24:00 PST.
        let first = Self.at("2026-11-01T07:00:00Z")
        #expect(
            try Self.forms(read: first, now: Self.at("2026-11-02T07:59:00Z"), in: id)[2]
                == "12:00 AM")
        #expect(
            try Self.forms(read: first, now: Self.at("2026-11-02T08:00:00Z"), in: id)[2]
                == "Sun 12:00 AM")
    }
}

struct TimeFormatTestsUnread: Error {}
