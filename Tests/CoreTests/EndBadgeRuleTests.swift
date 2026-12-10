import Foundation
import Testing

@testable import Core

/// An account's end date in the menu's badge and the Manage list: its year once it is a year or
/// more away, and the warning mark from 3 days before it, both judged by the whole date.
struct EndBadgeRuleTests {
    static func date(_ text: String) -> Date? { ISO8601DateFormatter().date(from: text) }
    /// Noon in Los Angeles on the day a macOS 14 run read "ENDS DEC 10" for an end a year out.
    static let vmNow = date("2026-12-09T20:00:00Z")!
    static let months = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ]

    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// A status file with one pool token account that has this end and state.
    static func status(endsAt: String?, endingSoon: Bool = false, state: String = "ok")
        -> StatusLoad
    {
        let ends = endsAt.map { #""endsAt": "\#($0)","# } ?? ""
        let soon = endingSoon ? #""endingSoon": true,"# : ""
        let ended = #""error": { "code": "account_ended", "text": "Account ended." },"#
        let error = state == "ended" ? ended : ""
        let text = """
            { "schemaVersion": 1, "generatedAt": "2026-12-09T19:59:00Z", "banner": null,
              "next": { "all": { "label": "pool-c", "reason": "r" }, "fable": { "label": null, "reason": "r" } },
              "accounts": [
                { "label": "pool-c", "role": "pool", "kind": "token", "state": "\(state)", \(error)
                  \(ends) \(soon)
                  "weekly": { "usedPercent": 18.0, "resetsAt": "2026-12-14T15:34:00Z", "source": "probe" },
                  "readingsAge": 60 } ] }
            """
        return StatusSnapshot.parse(Data(text.utf8))
    }

    static func account(endsAt: String?, endingSoon: Bool = false) throws -> AccountSnapshot {
        guard case .loaded(let s) = status(endsAt: endsAt, endingSoon: endingSoon) else {
            return try #require(nil as AccountSnapshot?)
        }
        return try #require(s.accounts.first)
    }

    /// The menu's row for that account, built as the menu builds it.
    static func row(endsAt: String?, endingSoon: Bool = false, state: String = "ok", now: Date)
        throws -> RowModel
    {
        let screen = MenuBuilder.screen(
            MenuInputs(
                configExists: true, cliFound: true, cliTried: [],
                status: status(endsAt: endsAt, endingSoon: endingSoon, state: state), now: now,
                backgroundMinutes: 60))
        guard case .accounts(let a) = screen else { return try #require(nil as RowModel?) }
        return try #require(a.rows.first)
    }

    @Test(.localZone("America/Los_Angeles")) func anEndAYearOutShowsItsYearAndNoMark() throws {
        let far = try Self.row(endsAt: "2027-12-10", now: Self.vmNow)
        #expect(far.endBadge == "ends Dec 10, 2027")
        #expect(!far.endWarns)
        let tomorrow = try Self.row(endsAt: "2026-12-10", now: Self.vmNow)
        #expect(tomorrow.endBadge == "ends Dec 10")
        #expect(tomorrow.endWarns)
    }

    @Test(.localZone("America/Los_Angeles")) func theNamedDaysAroundEachEdge() throws {
        let table: [(ends: String, text: String, warns: Bool)] = [
            ("2025-12-08", "ends Dec 8, 2025", true),
            ("2025-12-09", "ends Dec 9, 2025", true),
            ("2025-12-10", "ends Dec 10", true),
            ("2026-12-08", "ends Dec 8", true),
            ("2026-12-09", "ends Dec 9", true),
            ("2026-12-10", "ends Dec 10", true),
            ("2026-12-11", "ends Dec 11", true),
            ("2026-12-12", "ends Dec 12", true),
            ("2026-12-13", "ends Dec 13", false),
            ("2026-12-23", "ends Dec 23", false),
            ("2027-01-05", "ends Jan 5", false),
            ("2027-12-08", "ends Dec 8", false),
            ("2027-12-09", "ends Dec 9, 2027", false),
            ("2027-12-10", "ends Dec 10, 2027", false),
            ("2028-12-09", "ends Dec 9, 2028", false),
            ("2028-12-10", "ends Dec 10, 2028", false),
        ]
        for (ends, text, warns) in table {
            let row = try Self.row(endsAt: ends, now: Self.vmNow)
            #expect(row.endBadge == text, "\(ends)")
            #expect(row.endWarns == warns, "\(ends)")
        }
    }

    @Test(.localZone("America/Los_Angeles")) func bothEdgesMoveAtLocalMidnight() throws {
        let lastSecond = Self.date("2026-12-10T07:59:59Z")!
        let midnight = Self.date("2026-12-10T08:00:00Z")!
        #expect(try !Self.row(endsAt: "2026-12-13", now: lastSecond).endWarns)
        #expect(try Self.row(endsAt: "2026-12-13", now: midnight).endWarns)
        #expect(try Self.row(endsAt: "2027-12-09", now: lastSecond).endBadge == "ends Dec 9, 2027")
        #expect(try Self.row(endsAt: "2027-12-09", now: midnight).endBadge == "ends Dec 9")
    }

    @Test(.localZone("Pacific/Auckland")) func todayIsTheLocalDay() throws {
        // The same moment is already December 10 in Auckland.
        #expect(try Self.row(endsAt: "2027-12-10", now: Self.vmNow).endBadge == "ends Dec 10, 2027")
        #expect(try Self.row(endsAt: "2027-12-09", now: Self.vmNow).endBadge == "ends Dec 9")
        #expect(try Self.row(endsAt: "2026-12-13", now: Self.vmNow).endWarns)
        #expect(try !Self.row(endsAt: "2026-12-14", now: Self.vmNow).endWarns)
    }

    /// Moments at a day's edges, on daylight saving changes and around a leap day.
    static let moments = [
        "2026-12-09T20:00:00Z", "2026-12-10T07:59:59Z", "2026-12-10T08:00:00Z",
        "2026-12-31T20:00:00Z", "2027-03-14T10:30:00Z", "2027-11-07T09:30:00Z",
        "2027-03-01T20:00:00Z", "2028-02-28T20:00:00Z", "2028-02-29T20:00:00Z",
    ]
    static let offsets = [
        -731, -730, -366, -365, -364, -4, -3, -1, 0, 1, 2, 3, 4, 5, 14, 30, 364, 365, 366, 730, 731,
    ]

    /// The day a badge's words name, read as a person reads them: a day with no year is the
    /// nearest such day from today on, or for an end that has passed the latest one before today.
    static func read(_ text: String, today: Date, passed: Bool) -> Date? {
        let words = text.dropFirst("ends ".count).replacingOccurrences(of: ",", with: "")
            .split(separator: " ")
        guard words.count >= 2, let m = months.firstIndex(of: String(words[0])),
            let day = Int(words[1])
        else { return nil }
        func date(_ year: Int) -> Date? {
            guard let d = utc.date(from: DateComponents(year: year, month: m + 1, day: day)),
                utc.component(.day, from: d) == day
            else { return nil }
            return d
        }
        if words.count == 3, let year = Int(words[2]) { return date(year) }
        let year = utc.component(.year, from: today)
        let days = (year - 3...year + 3).compactMap(date)
        return passed ? days.filter { $0 < today }.max() : days.filter { $0 >= today }.min()
    }

    static func checkGrid() throws {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = LocalTime.zone
        for moment in moments {
            let now = try #require(Self.date(moment))
            let t = local.dateComponents([.year, .month, .day], from: now)
            let today = try #require(
                utc.date(from: DateComponents(year: t.year, month: t.month, day: t.day)))
            let next = try #require(t.year) + 1
            let january = [1, 15, 31].compactMap {
                utc.date(from: DateComponents(year: next, month: 1, day: $0))
            }
            let ends = offsets.compactMap { utc.date(byAdding: .day, value: $0, to: today) }
            for end in ends + january {
                let days = try #require(utc.dateComponents([.day], from: today, to: end).day)
                let e = utc.dateComponents([.year, .month, .day], from: end)
                let (y, m, d) = (try #require(e.year), try #require(e.month), try #require(e.day))
                let day = String(format: "%04d-%02d-%02d", y, m, d)
                let at = "\(LocalTime.zone.identifier) \(moment) \(day)"
                let row = try Self.row(endsAt: day, now: now)
                let short = "\(months[m - 1]) \(d)"
                #expect(
                    row.endBadge == "ends " + (abs(days) >= 365 ? "\(short), \(y)" : short), "\(at)"
                )
                #expect(row.endWarns == (days <= 3), "\(at)")
                let text = try #require(row.endBadge)
                #expect(
                    read(text, today: today, passed: days < 0) == end, "\(at) reads as another day")
                let account = try Self.account(endsAt: day)
                #expect(ManageBuilder.endText(account, now: now) == text, "\(at)")
            }
        }
    }

    @Test(.localZone("America/Los_Angeles")) func theGridHoldsInLosAngeles() throws {
        try Self.checkGrid()
    }

    @Test(.localZone("Pacific/Auckland")) func theGridHoldsInAuckland() throws {
        try Self.checkGrid()
    }

    @Test(.localZone("UTC")) func theGridHoldsInUTC() throws {
        try Self.checkGrid()
    }

    /// The row of an account marked ending soon, in this state, with these extra fields.
    static func soonRow(state: String, extra: String, readingsAge: Int) throws -> RowModel {
        let text = """
            { "schemaVersion": 1, "generatedAt": "2026-12-09T19:59:00Z", "banner": null,
              "accounts": [
                { "label": "pool-c", "role": "pool", "kind": "token", "endingSoon": true,
                  "state": "\(state)", \(extra)
                  "weekly": { "usedPercent": 18.0, "resetsAt": "2026-12-14T15:34:00Z", "source": "probe" },
                  "readingsAge": \(readingsAge) } ] }
            """
        let screen = MenuBuilder.screen(
            MenuInputs(
                configExists: true, cliFound: true, cliTried: [],
                status: StatusSnapshot.parse(Data(text.utf8)), now: vmNow, backgroundMinutes: 60))
        guard case .accounts(let a) = screen else { return try #require(nil as RowModel?) }
        return try #require(a.rows.first)
    }

    @Test(.localZone("America/Los_Angeles")) func endingSoonWarnsOnlyOnceEnded() throws {
        let stale = #""warnings": [ { "code": "stale", "text": "Last read 5 h ago." } ],"#
        let limited = #""limited": { "window": "weekly", "until": "2026-12-14T15:34:00Z" },"#
        let rejected = #""error": { "code": "login_rejected", "text": "Logged out." },"#
        let settings = #""error": { "code": "settings_changed", "text": "Settings changed." },"#
        let missing = #""error": { "code": "token_missing", "text": "No token." },"#
        let ended = #""error": { "code": "account_ended", "text": "Account ended." },"#
        let table: [(what: String, state: String, extra: String, age: Int, warns: Bool)] = [
            ("ok", "ok", "", 60, false),
            ("stale", "ok", stale, 20_000, false),
            ("limited", "limited", limited, 60, false),
            ("error", "error", rejected, 60, false),
            ("error, settings changed", "error", settings, 60, false),
            ("error, no token", "error", missing, 60, false),
            ("a state this app does not know", "paused", "", 60, false),
            ("ended", "ended", ended, 60, true),
        ]
        for row in table {
            let model = try Self.soonRow(state: row.state, extra: row.extra, readingsAge: row.age)
            #expect(model.endBadge == "ending soon", "\(row.what)")
            #expect(model.endWarns == row.warns, "\(row.what)")
        }
    }

    /// An end on Dec 12 warns from local midnight on Dec 9, 3 calendar days before the date the
    /// badge shows, through Dec 12 and after it.
    static func checkTheDec12Example() throws {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = LocalTime.zone
        func at(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int) throws -> Date {
            try #require(
                local.date(
                    from: DateComponents(
                        year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second)
                ))
        }
        let table: [(day: Int, hour: Int, minute: Int, second: Int, warns: Bool)] = [
            (8, 23, 59, 0, false), (8, 23, 59, 59, false), (9, 0, 0, 0, true), (9, 12, 0, 0, true),
            (12, 0, 0, 0, true), (12, 23, 59, 59, true), (13, 0, 0, 0, true), (13, 12, 0, 0, true),
        ]
        for t in table {
            let now = try at(t.day, t.hour, t.minute, t.second)
            let row = try Self.row(endsAt: "2026-12-12", now: now)
            let when = "\(LocalTime.zone.identifier) Dec \(t.day) \(t.hour):\(t.minute):\(t.second)"
            #expect(row.endBadge == "ends Dec 12", "\(when)")
            #expect(row.endWarns == t.warns, "\(when)")
        }
    }

    @Test(.localZone("America/Los_Angeles")) func anEndOnDec12WarnsFromDec9InLosAngeles() throws {
        try Self.checkTheDec12Example()
    }

    @Test(.localZone("Asia/Tokyo")) func anEndOnDec12WarnsFromDec9InTokyo() throws {
        try Self.checkTheDec12Example()
    }

    @Test(.localZone("America/Los_Angeles")) func anUnreadableOrPassedDateWarns() throws {
        let bad = try Self.row(endsAt: "2026-13-45", now: Self.vmNow)
        #expect(bad.endBadge == "ends 2026-13-45")
        #expect(bad.endWarns)
        let passed = try Self.row(endsAt: "2026-12-01", state: "ended", now: Self.vmNow)
        #expect(passed.endBadge == "ends Dec 1")
        #expect(passed.endWarns)
        let none = try Self.row(endsAt: nil, now: Self.vmNow)
        #expect(none.endBadge == nil)
        #expect(!none.endWarns)
    }

    @Test(.localZone("America/Los_Angeles")) func withNoClockTheYearAndTheMarkShow() throws {
        let row = MenuBuilder.row(try Self.account(endsAt: "2026-12-10"), staleAfter: 3600)
        #expect(row.endBadge == "ends Dec 10, 2026")
        #expect(row.endWarns)
    }

    @Test(.localZone("America/Los_Angeles")) func theManageListShowsTheYearToo() throws {
        let token = try Self.account(endsAt: "2027-12-10")
        #expect(ManageBuilder.listRow(token, now: Self.vmNow).subtitle == "Ends Dec 10, 2027")
        let ended =
            #""state": "ended", "error": { "code": "account_ended", "text": "Account ended." }"#
        let placed = #""linked": true, "planTier": "max_20x", "signInCheck": "signed_in""#
        let text = """
            { "schemaVersion": 1, "generatedAt": "2026-12-09T19:59:00Z", "banner": null,
              "accounts": [
                { "label": "old", "role": "pool", "kind": "folder", "endsAt": "2025-12-08", \(placed), \(ended) },
                { "label": "new", "role": "pool", "kind": "folder", "endsAt": "2026-12-01", \(placed), \(ended) } ] }
            """
        guard case .loaded(let s) = StatusSnapshot.parse(Data(text.utf8)) else {
            Issue.record("the status did not load")
            return
        }
        let lines = Dictionary(
            uniqueKeysWithValues: s.accounts.map {
                ($0.label, ManageBuilder.listRow($0, now: Self.vmNow).subtitle)
            })
        #expect(lines["old"] == "Signed in \u{00B7} ended Dec 8, 2025")
        #expect(lines["new"] == "Signed in \u{00B7} ended Dec 1")
    }
}
