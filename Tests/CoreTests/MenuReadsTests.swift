import Foundation
import Testing

@testable import Core

/// The menu ages rows by the clock and reads a status without the picker's reason.
@Suite struct MenuReadsTests {
    static let now = ISO8601DateFormatter().date(from: "2026-12-09T12:00:00Z")!

    static func document(
        generated: String, age: Int, reason: Bool = true, weekly: Bool = true
    ) -> Data {
        let why = reason ? #", "reason": "why""# : ""
        let used = weekly ? #""usedPercent": 40,"# : ""
        return Data(
            """
            { "schemaVersion": 1, "generatedAt": "\(generated)", "banner": null,
              "next": { "all": { "label": "main"\(why) }, "fable": { "label": null\(why) } },
              "settings": { "showFable": false },
              "accounts": [ { "label": "main", "role": "main", "kind": "login", "state": "ok",
                "warnings": [],
                "weekly": { \(used) "resetsAt": "2026-12-12T00:00:00Z", "source": "probe" },
                "readingsAge": \(age) } ] }
            """.utf8)
    }

    static func accounts(_ data: Data, minutes: Int = 30) -> AccountsScreen? {
        guard case .loaded(let snapshot) = StatusSnapshot.parse(data) else { return nil }
        let inputs = MenuInputs(
            configExists: true, configAccounts: 1, cliFound: true, cliTried: [],
            status: .loaded(snapshot), now: now, backgroundMinutes: minutes)
        return MenuBuilder.accounts(snapshot, inputs)
    }

    @Test func aFileWrittenHoursAgoDimsTheRowAndShowsTheTrueAge() throws {
        let screen = try #require(
            Self.accounts(Self.document(generated: "2026-12-09T09:00:00Z", age: 60)))
        let row = screen.rows[0]
        #expect(row.dimmed)
        #expect(row.notes.map(\.text) == ["Last read \(MenuFormat.ago(seconds: 60 + 10_800))."])
    }

    @Test func aFileWrittenNowKeepsItsStoredAge() throws {
        let screen = try #require(
            Self.accounts(Self.document(generated: "2026-12-09T12:00:00Z", age: 60)))
        #expect(!screen.rows[0].dimmed)
        #expect(screen.rows[0].notes.isEmpty)
    }

    @Test func theDimBoundHoldsWithTheTrueAge() throws {
        // 30 minutes means stale after 3600 seconds; the file is 600 seconds old.
        let bound = 3600
        for (stored, dim) in [
            (bound - 600 - 1, false), (bound - 600, false), (bound - 600 + 1, true),
        ] {
            let screen = try #require(
                Self.accounts(Self.document(generated: "2026-12-09T11:50:00Z", age: stored)))
            #expect(screen.rows[0].dimmed == dim, "stored \(stored)")
        }
    }

    @Test func aFileWrittenInTheFutureKeepsItsStoredAge() throws {
        // The file claims to be written 600 seconds after now; the stored age must stand alone.
        let future = "2026-12-09T12:10:00Z"
        let bound = 3600
        for (stored, dim) in [(bound - 1, false), (bound, false), (bound + 1, true)] {
            let screen = try #require(
                Self.accounts(Self.document(generated: future, age: stored)))
            #expect(screen.rows[0].dimmed == dim, "stored \(stored)")
        }
        let stale = try #require(Self.accounts(Self.document(generated: future, age: 4000)))
        #expect(stale.rows[0].notes.map(\.text) == ["Last read \(MenuFormat.ago(seconds: 4000))."])
        let young = try #require(Self.accounts(Self.document(generated: future, age: 60)))
        #expect(!young.rows[0].dimmed)
        #expect(young.rows[0].notes.isEmpty)
    }

    @Test func aStatusWithoutTheReasonGivesTheSameScreen() throws {
        let with = try #require(
            Self.accounts(Self.document(generated: "2026-12-09T11:59:00Z", age: 60)))
        let without = try #require(
            Self.accounts(Self.document(generated: "2026-12-09T11:59:00Z", age: 60, reason: false)))
        #expect(with.next == without.next)
        #expect(with.rows == without.rows)
    }

    @Test func aStatusMissingAFieldTheMenuUsesStaysUnreadable() {
        let text = String(
            decoding: Self.document(generated: "2026-12-09T11:59:00Z", age: 60), as: UTF8.self
        ).replacingOccurrences(of: #""label": "main", "role""#, with: #""role""#)
        #expect(text.contains(#""label": "main", "role""#) == false)
        if case .loaded = StatusSnapshot.parse(Data(text.utf8)) {
            Issue.record("a row with no label should not load")
        }
    }
}
