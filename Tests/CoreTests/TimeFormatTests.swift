import Foundation
import Testing

@testable import Core

/// Every fixed date pattern names its zone, and each caller keeps the zone it had. Zones are bound
/// per task or passed in, so no test here writes a process-wide zone.
@Suite struct TimeFormatTests {
    static let instant = Date(timeIntervalSince1970: 1_794_848_400)  // 2026-11-16 17:00 UTC

    static func zone(_ id: String) -> TimeZone { TimeZone(identifier: id) ?? .gmt }

    static func at(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso) ?? Date(timeIntervalSince1970: 0)
    }

    @Test func instantIsTheStatedMoment() {
        #expect(Self.instant == Self.at("2026-11-16T17:00:00Z"))
    }

    @Test(arguments: [
        ("UTC", "5:00 PM", "Mon 5:00 PM", "2026-11-16"),
        ("America/Los_Angeles", "9:00 AM", "Mon 9:00 AM", "2026-11-16"),
        ("Asia/Kolkata", "10:30 PM", "Mon 10:30 PM", "2026-11-16"),
        ("Pacific/Chatham", "6:45 AM", "Tue 6:45 AM", "2026-11-17"),
    ])
    func eachPatternReadsTheZoneItIsGiven(
        id: String, clock: String, weekday: String, day: String
    ) {
        let zone = Self.zone(id)
        #expect(TimeFormat.clock(Self.instant, in: zone) == clock)
        #expect(TimeFormat.weekdayClock(Self.instant, in: zone) == weekday)
        #expect(TimeFormat.day(Self.instant, in: zone) == day)
    }

    @Test func theSystemZoneIsTheMachinesOwn() {
        let calendar = Calendar(identifier: .gregorian)
        var local = calendar
        local.timeZone = TimeZone.current
        let parts = local.dateComponents([.year, .month, .day], from: Self.instant)
        let expected = String(
            format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        #expect(TimeFormat.system.identifier == TimeZone.current.identifier)
        #expect(TimeFormat.day(Self.instant, in: TimeFormat.system) == expected)
    }

    @Test func theUtcZoneIsUtc() {
        #expect(TimeFormat.utc.secondsFromGMT() == 0)
        #expect(TimeFormat.day(Self.at("2026-11-16T23:30:00Z"), in: TimeFormat.utc) == "2026-11-16")
        #expect(TimeFormat.day(Self.at("2026-11-17T00:30:00Z"), in: TimeFormat.utc) == "2026-11-17")
        // The status marks a stored end day, which is a UTC day.
        #expect(StatusBuilder.day(Self.at("2026-11-17T00:30:00Z")) == "2026-11-17")
    }

    /// The callers that follow the app's own zone read what is bound to their task.
    @Test func appZoneCallersFollowTheBoundZone() {
        for (id, clock, weekday, day) in [
            ("America/Los_Angeles", "9:00 AM", "Mon 9:00 AM", "2026-11-16"),
            ("Pacific/Chatham", "6:45 AM", "Tue 6:45 AM", "2026-11-17"),
        ] {
            LocalTime.$taskZone.withValue(Self.zone(id)) {
                #expect(MenuFormat.when(Self.instant) == weekday, "\(id)")
                #expect(Picker.shortTime(Self.instant) == weekday, "\(id)")
                #expect(ManageFormat.clockTime(Self.instant) == clock, "\(id)")
                #expect(ManageFormat.isoDay(Self.instant) == day, "\(id)")
                #expect(ManageFormat.localDay(Self.instant) == day, "\(id)")
                #expect(
                    LoginKind.shortDate(Self.instant)
                        == (day == "2026-11-17" ? "Nov 17" : "Nov 16"),
                    "\(id)")
                #expect(
                    ManageBuilder.spokenTime(Self.instant, today: false, now: Self.instant)
                        == (day == "2026-11-17" ? "Tuesday 6:45 AM" : "Monday 9 AM"), "\(id)")
                #expect(ConfigValidator.isTodayOrLater(day, now: Self.instant), "\(id)")
                #expect(!ConfigValidator.isTodayOrLater("2026-11-15", now: Self.instant), "\(id)")
            }
        }
    }

    @Test func theBackupDayFormatterKeepsTheMachinesZoneAndTheGregorianCalendar() {
        let formatter = ConfigStore.backupDayFormatter()
        #expect(formatter.timeZone.identifier == TimeZone.current.identifier)
        #expect(formatter.calendar.identifier == .gregorian)
        formatter.timeZone = Self.zone("Pacific/Chatham")
        #expect(
            ConfigStore.backupName(Self.instant, number: 1, formatter: formatter)
                == "config-2026-11-17.json")
    }
}

/// The one reader of a `YYYY-MM-DD` day behind all four callers.
@Suite struct CalendarDayTests {
    static let good = ["2026-11-16", "2028-02-29", "2026-12-31", "2000-01-01", "9999-12-31"]
    static let bad = [
        "2026-02-30", "2026-13-45", "2026-00-10", "2026-04-31", "2027-02-29", "2100-02-29",
        "2026-1-5", "26-11-16", "2026-11-16 ", " 2026-11-16", "2026-11-16\n", "+026-11-16",
        "2026/11/16", "", "2026-11", "2026-11-16-01", "２０２６-11-16",
    ]

    @Test func readsRealDays() {
        for text in Self.good {
            let parts = CalendarDay.parts(text)
            #expect(parts != nil, "\(text)")
            #expect(
                String(
                    format: "%04d-%02d-%02d", parts?.year ?? 0, parts?.month ?? 0, parts?.day ?? 0)
                    == text)
        }
    }

    @Test func refusesEverythingElse() {
        for text in Self.bad { #expect(CalendarDay.parts(text) == nil, "\(text)") }
    }

    @Test func february30IsStillRefusedByEveryCaller() {
        #expect(!ConfigValidator.isValidDate("2026-02-30"))
        #expect(MenuFormat.dateParts("2026-02-30") == nil)
        #expect(MenuFormat.dayIfDate("2026-02-30") == nil)
        #expect(AuthStatusReader.utcDay("2026-02-30") == nil)
    }

    @Test func allCallersAgreeWithTheParser() {
        for text in Self.good + Self.bad {
            let parts = CalendarDay.parts(text)
            #expect(ConfigValidator.isValidDate(text) == (parts != nil), "\(text)")
            let menu = MenuFormat.dateParts(text)
            #expect(
                menu?.year == parts?.year && menu?.month == parts?.month
                    && menu?.day == parts?.day, "\(text)")
            // 9999-12-31 and 2000-01-01 sit at or past the plausible range's ends.
            if let utc = AuthStatusReader.utcDay(text) {
                #expect(parts != nil, "\(text)")
                #expect(AuthStatusReader.plausibleSeconds.contains(utc.timeIntervalSince1970))
            } else if parts != nil {
                #expect(text == "9999-12-31", "\(text)")
            }
        }
    }

    @Test func utcDayIsMidnightUtcWhateverTheAppZone() throws {
        for id in ["America/Los_Angeles", "Asia/Kolkata", "Pacific/Chatham"] {
            LocalTime.$taskZone.withValue(TimeZone(identifier: id) ?? .gmt) {
                #expect(
                    AuthStatusReader.utcDay("2026-11-16")?.timeIntervalSince1970 == 1_794_787_200,
                    "\(id)")
            }
        }
    }
}

/// A day, an age and a zone are read at each call: a clock that crosses midnight, a daylight
/// saving change or a zone change moves the answer, with nothing held from the first read.
@Suite struct DayClockStepTests {
    static func at(_ iso: String) -> Date { TimeFormatTests.at(iso) }

    static func zone(_ id: String) -> TimeZone { TimeFormatTests.zone(id) }

    static func inZone<T>(_ id: String, _ body: () -> T) -> T {
        LocalTime.$taskZone.withValue(zone(id), operation: body)
    }

    @Test func daysUntilStepsAtLocalMidnight() {
        let before = Self.at("2026-11-17T07:59:00Z")  // 23:59 on Nov 16 in Los Angeles
        let after = Self.at("2026-11-17T08:01:00Z")  // 00:01 on Nov 17
        #expect(
            Self.inZone("America/Los_Angeles") { MenuFormat.daysUntil("2026-11-17", now: before) }
                == 1)
        #expect(
            Self.inZone("America/Los_Angeles") { MenuFormat.daysUntil("2026-11-17", now: after) }
                == 0)
        #expect(
            Self.inZone("America/Los_Angeles") { ManageFormat.localDay(before) } == "2026-11-16")
        #expect(Self.inZone("America/Los_Angeles") { ManageFormat.localDay(after) } == "2026-11-17")
    }

    @Test func anEndDayEndsAtTheNextLocalMidnight() {
        let ends = Self.inZone("America/Los_Angeles") { Picker.endsAtEnd("2026-11-16") }
        #expect(ends == Self.at("2026-11-17T08:00:00Z"))
    }

    @Test func daylightSavingChangeNeverMovesTheDayCount() {
        let la = "America/Los_Angeles"
        // Spring forward on 2026-03-08: 01:30 PST, then 03:30 PDT an hour of clock later.
        let beforeJump = Self.at("2026-03-08T09:30:00Z")
        let afterJump = Self.at("2026-03-08T10:30:00Z")
        #expect(Self.inZone(la) { MenuFormat.daysUntil("2026-03-09", now: beforeJump) } == 1)
        #expect(Self.inZone(la) { MenuFormat.daysUntil("2026-03-09", now: afterJump) } == 1)
        // The 23-hour day ends at 00:00 PDT.
        #expect(
            Self.inZone(la) { Picker.endsAtEnd("2026-03-08") } == Self.at("2026-03-09T07:00:00Z"))
        #expect(
            Self.inZone(la) { Picker.endsAtEnd("2026-03-07") } == Self.at("2026-03-08T08:00:00Z"))
        // Fall back on 2026-11-01: the 25-hour day ends at 00:00 PST.
        #expect(
            Self.inZone(la) { Picker.endsAtEnd("2026-11-01") } == Self.at("2026-11-02T08:00:00Z"))
        let repeated = Self.at("2026-11-01T09:30:00Z")  // the second 01:30
        #expect(Self.inZone(la) { MenuFormat.daysUntil("2026-11-02", now: repeated) } == 1)
        #expect(Self.inZone(la) { ManageFormat.localDay(repeated) } == "2026-11-01")
    }

    @Test func aZoneChangeIsReadAtTheNextCall() {
        let now = Self.at("2026-11-16T07:30:00Z")
        let expected = [
            ("America/Los_Angeles", 1, "2026-11-15"), ("Asia/Kolkata", 0, "2026-11-16"),
            ("Pacific/Chatham", 0, "2026-11-16"), ("America/Los_Angeles", 1, "2026-11-15"),
        ]
        for (id, days, day) in expected {
            #expect(
                Self.inZone(id) { MenuFormat.daysUntil("2026-11-16", now: now) } == days, "\(id)")
            #expect(Self.inZone(id) { ManageFormat.localDay(now) } == day, "\(id)")
            #expect(
                Self.inZone(id) { ConfigValidator.isTodayOrLater("2026-11-16", now: now) }
                    == (day == "2026-11-16" || day == "2026-11-15"), "\(id)")
        }
    }

    @Test func theUtcDayDoesNotStepWithTheAppZone() {
        let utc = TimeFormat.day(Self.at("2026-11-16T23:30:00Z"), in: TimeFormat.utc)
        for id in ["America/Los_Angeles", "Pacific/Chatham"] {
            #expect(
                Self.inZone(id) {
                    TimeFormat.day(Self.at("2026-11-16T23:30:00Z"), in: TimeFormat.utc)
                } == utc)
        }
    }
}
