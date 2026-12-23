import Foundation
import Testing

@testable import Core

/// An end badge on a row that also has a sign-in line, the five-hour hint or the Fable meter: the
/// badge keeps its words, its mark follows the end's date alone, and the line, the hint and the
/// meter still come through.
@Suite(.localZone("America/Los_Angeles")) struct EndBadgeRowLinesTests {
    /// Ends around both edges of the rule, from the clock the end badge rule tests read (Dec 9 in
    /// Los Angeles): 2 days out, the last day that warns and the first that does not, the last
    /// day without a year and the first with one, a year out, and an end with no date.
    static let ends: [(endsAt: String?, text: String, warns: Bool)] = [
        ("2026-12-11", "ends Dec 11", true),
        ("2026-12-12", "ends Dec 12", true),
        ("2026-12-13", "ends Dec 13", false),
        ("2027-12-08", "ends Dec 8", false),
        ("2027-12-09", "ends Dec 9, 2027", false),
        ("2027-12-10", "ends Dec 10, 2027", false),
        (nil, "ending soon", false),
    ]

    static let levels: [(name: String?, shown: SignInShown?)] = [
        (nil, nil), ("notice", .notice), ("warning", .warning), ("error", .error),
    ]

    static let solidFable =
        #""fable": { "usedPercent": 31.0, "resetsAt": "2026-12-13T13:43:00Z", "source": "probe" },"#
    static let estimateFable =
        #""fable": { "guaranteedLeftPercentOfCap": 40.0, "possibleLeftPercentOfCap": 100.0, "resetsAt": "2026-12-13T13:43:00Z", "source": "estimate" },"#

    /// The Fable setting hidden and shown, each with no Fable reading, a solid one and an
    /// estimate. The meter shows only with the setting on and a reading.
    static let fables: [(show: Bool, reading: String?, name: String)] = [
        (false, nil, "Fable hidden, no reading"), (false, solidFable, "Fable hidden, reading"),
        (false, estimateFable, "Fable hidden, estimate"), (true, nil, "Fable shown, no reading"),
        (true, solidFable, "Fable shown, reading"), (true, estimateFable, "Fable shown, estimate"),
    ]

    /// A folder account with this end, the sign-in line at `level`, the five-hour hint when asked
    /// and this Fable reading, in a status file the menu reads with this Fable setting.
    static func status(
        endsAt: String?, level: String?, hint: Bool, showFable: Bool = false,
        fable: String? = nil
    ) -> StatusLoad {
        let ends = endsAt.map { #""endsAt": "\#($0)","# } ?? #""endingSoon": true,"#
        let sign =
            level.map {
                """
                "signIn": { "endsAt": "2026-12-20T00:00:00Z", "latestEndsAt": null,
                  "endsSource": "auth-text", "level": "\($0)",
                  "command": "agent-balancer login pool-g" },
                "warnings": [ { "code": "login_expiring", "text": "Login expires Dec 20." } ],
                """
            } ?? ""
        let suggestion =
            hint
            ? """
            "fiveHourSuggestion": { "since": "2026-12-01T10:00:00Z",
              "command": "agent-balancer config set pool-g no-limit five_hour" },
            """ : ""
        let text = """
            { "schemaVersion": 1, "generatedAt": "2026-12-09T19:59:00Z", "banner": null,
              "settings": { "showFable": \(showFable) },
              "next": { "all": { "label": "pool-g", "reason": "r" }, "fable": { "label": null, "reason": "r" } },
              "accounts": [
                { "label": "pool-g", "email": "pat@example.com", "role": "\(hint ? "main" : "pool")",
                  "kind": "folder",
                  "state": "ok", \(ends) \(sign) \(suggestion) \(fable ?? "")
                  "weekly": { "usedPercent": 71.0, "resetsAt": "2026-12-13T13:43:00Z", "source": "probe" },
                  "readingsAge": 60 } ] }
            """
        return StatusSnapshot.parse(Data(text.utf8))
    }

    static func row(
        endsAt: String?, level: String?, hint: Bool, showFable: Bool = false, fable: String? = nil
    ) throws -> RowModel {
        let screen = MenuBuilder.screen(
            MenuInputs(
                configExists: true, cliFound: true, cliTried: [],
                status: status(
                    endsAt: endsAt, level: level, hint: hint, showFable: showFable, fable: fable),
                now: EndBadgeRuleTests.vmNow, backgroundMinutes: 60))
        guard case .accounts(let a) = screen else { return try #require(nil as RowModel?) }
        return try #require(a.rows.first)
    }

    /// Every end with every sign-in level, with and without the hint, under each Fable setting
    /// and reading: the badge's words and mark are the end's own, and the line, the hint and the
    /// Fable meter are there exactly when the status has them.
    @Test func theEndBadgeAndTheLinesComeThroughTogether() throws {
        for end in Self.ends {
            for level in Self.levels {
                for hint in [false, true] {
                    for fable in Self.fables {
                        try Self.check(end: end, level: level, hint: hint, fable: fable)
                    }
                }
            }
        }
    }

    static func check(
        end: (endsAt: String?, text: String, warns: Bool),
        level: (name: String?, shown: SignInShown?), hint: Bool,
        fable: (show: Bool, reading: String?, name: String)
    ) throws {
        let row = try Self.row(
            endsAt: end.endsAt, level: level.name, hint: hint, showFable: fable.show,
            fable: fable.reading)
        let at = Comment(
            rawValue: "\(end.endsAt ?? "ending soon") \(level.name ?? "no line") "
                + (hint ? "hint" : "no hint") + ", \(fable.name)")
        #expect(row.endBadge == end.text, at)
        #expect(row.endWarns == end.warns, at)
        guard case .meters(let meters) = row.body else {
            Issue.record(Comment(rawValue: "not a meters row: " + at.rawValue))
            return
        }
        // The meter shows only with the setting on and a reading, so each case reads
        // the setting it names.
        #expect((meters.fable != nil) == (fable.show && fable.reading != nil), at)
        if let shown = level.shown {
            let note = try #require(row.signIn, at)
            #expect(note.level == shown, at)
            #expect(note.text == "Login expires Dec 20.", at)
            #expect(note.steps.command == "agent-balancer login pool-g", at)
            #expect(!note.steps.steps.isEmpty, at)
        } else {
            #expect(row.signIn == nil, at)
        }
        // The sign-in warning is the line, never a second note under it.
        #expect(!row.notes.contains { $0.text == "Login expires Dec 20." }, at)
        if hint {
            let shownHint = try #require(row.fiveHourHint, at)
            #expect(shownHint.rowText == "No 5-hour limit seen since Dec 1", at)
            #expect(
                shownHint.command
                    == "agent-balancer config set pool-g no-limit five_hour", at)
        } else {
            #expect(row.fiveHourHint == nil, at)
        }
    }
}
