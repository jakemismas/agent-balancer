import Foundation
import Testing

@testable import Core

/// The line `status --line` prints, rule by rule, from status files written here.
@Suite struct OneLineStatusTests {
    struct Unparsed: Error {}

    static func choice(_ label: String?) -> String {
        let shown = label.map { "\"\($0)\"" } ?? "null"
        return #"{ "label": \#(shown), "reason": "r" }"#
    }

    static func next(_ all: String?, _ fable: String?) -> String {
        #"{ "all": \#(choice(all)), "fable": \#(choice(fable)) }"#
    }

    /// A row with an email and a plan, as the tool writes them, and the two windows given.
    static func row(_ label: String, weekly: String = "null", five: String? = "null") -> String {
        let fiveHour = five.map { #", "fiveHour": { "usedPercent": \#($0), "source": "probe" }"# }
        return #"{ "label": "\#(label)", "email": "\#(label)@example.com", "role": "pool", "#
            + #""planTier": "max_20x", "accountKey": "key-\#(label)", "#
            + #""weekly": { "usedPercent": \#(weekly), "source": "probe" }\#(fiveHour ?? "") }"#
    }

    static func snapshot(next: String?, rows: [String] = [], generatedAt: String? = nil)
        throws -> StatusSnapshot
    {
        let tail = next.map { #", "next": \#($0)"# } ?? ""
        let stamp = generatedAt.map { #", "generatedAt": "\#($0)""# } ?? ""
        let text =
            #"{ "schemaVersion": 1, "accounts": [ \#(rows.joined(separator: ", ")) ]\#(tail)\#(stamp) }"#
        guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(text.utf8)) else {
            throw Unparsed()
        }
        return snapshot
    }

    static func line(next: String?, rows: [String] = []) throws -> String {
        try OneLineStatus.text(.loaded(snapshot(next: next, rows: rows)), now: Date())
    }

    /// The line for a status saved at `savedAt`, read at `now`.
    static func line(savedAt: String, now: Date) throws -> String {
        let rows = [Self.row("main", weekly: "41", five: "18")]
        let status = try snapshot(next: next("main", nil), rows: rows, generatedAt: savedAt)
        return try OneLineStatus.text(.loaded(status), now: now)
    }

    static func refusal(_ body: () throws -> String) -> String? {
        do {
            _ = try body()
            return nil
        } catch let error as ToolError {
            return error.message
        } catch {
            return "\(error)"
        }
    }

    @Test func aLineFromAnOldStatusSaysHowOldItIs() throws {
        let saved = "2026-12-14T12:00:00Z"
        let base = try #require(SnapshotDates.parse(saved))
        let plain = "next: main week 41.0% 5h 18.0% | next for fable: none"
        #expect(
            try Self.line(savedAt: saved, now: base.addingTimeInterval(26 * 3_600))
                == plain + " | 26 h old")
        #expect(try Self.line(savedAt: saved, now: base.addingTimeInterval(119 * 60)) == plain)
        #expect(try Self.line(savedAt: saved, now: base.addingTimeInterval(7_200)) == plain)
        #expect(try Self.line(savedAt: saved, now: base.addingTimeInterval(-3_600)) == plain)
    }

    /// A row whose windows carry reset times (ISO text) and whose readings have the given age.
    static func timedRow(
        _ label: String, weekly: (Int, String?), five: (Int, String?), readingsAge: Int? = nil
    ) -> String {
        func window(_ w: (Int, String?)) -> String {
            let reset = w.1.map { #", "resetsAt": "\#($0)""# } ?? ""
            return #"{ "usedPercent": \#(w.0)\#(reset), "source": "probe" }"#
        }
        let age = readingsAge.map { #", "readingsAge": \#($0)"# } ?? ""
        return #"{ "label": "\#(label)", "email": "\#(label)@example.com", "role": "pool", "#
            + #""planTier": "max_20x", "accountKey": "key-\#(label)", "#
            + #""weekly": \#(window(weekly)), "fiveHour": \#(window(five))\#(age) }"#
    }

    @Test func aWindowThatHasResetShowsAsEmptyLikeTheChoiceOfTheNextAccount() throws {
        let saved = "2026-12-14T12:00:00Z"
        let now = try #require(SnapshotDates.parse(saved))
        let before = "2026-12-14T11:59:00Z"
        let ahead = "2026-12-14T15:00:00Z"
        func line(weekly: (Int, String?), five: (Int, String?)) throws -> String {
            let rows = [Self.timedRow("main", weekly: weekly, five: five)]
            let status = try Self.snapshot(
                next: Self.next("main", nil), rows: rows, generatedAt: saved)
            return try OneLineStatus.text(.loaded(status), now: now)
        }
        #expect(
            try line(weekly: (50, ahead), five: (97, before))
                == "next: main week 50.0% 5h 0.0% | next for fable: none")
        #expect(
            try line(weekly: (97, before), five: (20, ahead))
                == "next: main week 0.0% 5h 20.0% | next for fable: none")
        #expect(
            try line(weekly: (50, ahead), five: (97, saved))
                == "next: main week 50.0% 5h 0.0% | next for fable: none")
        #expect(
            try line(weekly: (50, ahead), five: (97, ahead))
                == "next: main week 50.0% 5h 97.0% | next for fable: none")
    }

    @Test func theAgeMarkCountsTheAgeOfTheReadingsNotOnlyOfTheFile() throws {
        let saved = "2026-12-14T12:00:00Z"
        let now = try #require(SnapshotDates.parse(saved)).addingTimeInterval(60)
        func line(readingsAge: Int?) throws -> String {
            let rows = [
                Self.timedRow("main", weekly: (41, nil), five: (18, nil), readingsAge: readingsAge)
            ]
            let status = try Self.snapshot(
                next: Self.next("main", nil), rows: rows, generatedAt: saved)
            return try OneLineStatus.text(.loaded(status), now: now)
        }
        let plain = "next: main week 41.0% 5h 18.0% | next for fable: none"
        #expect(try line(readingsAge: 90_000) == plain + " | 25 h old")
        #expect(try line(readingsAge: 7_000) == plain)
        #expect(try line(readingsAge: nil) == plain)
    }

    @Test func theLineNamesBothNextAccountsAndTheUseOfTheFirst() throws {
        let rows = [
            Self.row("main", weekly: "41", five: "18"),
            Self.row("personal", weekly: "47", five: "9"),
        ]
        #expect(
            try Self.line(next: Self.next("personal", "main"), rows: rows)
                == "next: personal week 47.0% 5h 9.0% | next for fable: main")
        #expect(
            try Self.line(next: Self.next("main", "main"), rows: rows)
                == "next: main week 41.0% 5h 18.0% | next for fable: main")
    }

    @Test func noAccountShowsAsNoneWithNoUse() throws {
        let rows = [Self.row("main", weekly: "41", five: "18")]
        #expect(
            try Self.line(next: Self.next(nil, nil), rows: rows)
                == "next: none | next for fable: none")
        #expect(
            try Self.line(next: Self.next(nil, "main"), rows: rows)
                == "next: none | next for fable: main")
        #expect(
            try Self.line(next: Self.next("main", nil), rows: rows)
                == "next: main week 41.0% 5h 18.0% | next for fable: none")
    }

    /// Each edge of a percent the status reader keeps, and one step past it. A saved -0 shows as
    /// 0.0%, never -0.0%.
    @Test(arguments: [
        ("-0.1", "n/a"), ("-0", "0.0%"), ("-0.0", "0.0%"), ("0", "0.0%"), ("0.1", "0.1%"),
        ("99.9", "99.9%"), ("100", "100.0%"), ("100.1", "n/a"), ("null", "n/a"), ("1e308", "n/a"),
    ])
    func aWeeklyUseOutsideZeroToOneHundredShowsAsNotAvailable(value: String, shown: String) throws {
        let rows = [Self.row("lab", weekly: value, five: "4")]
        #expect(
            try Self.line(next: Self.next("lab", nil), rows: rows)
                == "next: lab week \(shown) 5h 4.0% | next for fable: none")
    }

    @Test(arguments: [
        ("-0.1", "n/a"), ("-0", "0.0%"), ("0", "0.0%"), ("100", "100.0%"), ("100.1", "n/a"),
    ])
    func aFiveHourUseOutsideZeroToOneHundredShowsAsNotAvailable(value: String, shown: String)
        throws
    {
        let rows = [Self.row("lab", weekly: "22", five: value)]
        #expect(
            try Self.line(next: Self.next("lab", nil), rows: rows)
                == "next: lab week 22.0% 5h \(shown) | next for fable: none")
    }

    @Test func aMissingWindowOrRowShowsAsNotAvailable() throws {
        let noFive = [Self.row("lab", weekly: "22", five: nil)]
        #expect(
            try Self.line(next: Self.next("lab", nil), rows: noFive)
                == "next: lab week 22.0% 5h n/a | next for fable: none")
        #expect(
            try Self.line(next: Self.next("lab", nil), rows: [])
                == "next: lab week n/a 5h n/a | next for fable: none")
    }

    /// Only a label the tool could have made shows; any other text in a label stops the line, so
    /// an edited file cannot put an email into a status line.
    @Test(arguments: [
        ("a", true), (String(repeating: "a", count: 31), true),
        (String(repeating: "a", count: 32), true), (String(repeating: "a", count: 33), false),
        ("lab-2", true), ("Lab", false), ("-lab", false), ("la b", false), ("", false),
        ("pat@example.com", false), ("lab\\u0007", false),
    ])
    func aLabelShowsOnlyWhenTheToolCouldHaveMadeIt(label: String, shows: Bool) throws {
        for next in [Self.next(label, nil), Self.next(nil, label)] {
            let refused = Self.refusal { try Self.line(next: next, rows: [Self.row(label)]) }
            if shows {
                #expect(refused == nil, "\(label)")
            } else {
                #expect(
                    refused
                        == "The status file has a missing or wrong-typed field. Run agent-balancer status to save it again.",
                    "\(label)")
            }
        }
    }

    @Test func theLineHoldsNoEmailPlanOrKeyOfAnyRow() throws {
        let rows = [Self.row("main", weekly: "41", five: "18"), Self.row("lab", weekly: "22")]
        let text = try Self.line(next: Self.next("main", "lab"), rows: rows)
        for part in ["@", "example.com", "max_20x", "key-"] {
            #expect(!text.contains(part), "\(part)")
        }
        // The longest line: two labels of 32 characters and two uses of 100 percent.
        let long = String(repeating: "a", count: 32)
        let longest = try Self.line(
            next: Self.next(long, long), rows: [Self.row(long, weekly: "100", five: "100")])
        #expect(longest.count == 111)
    }

    @Test func eachStatusTheLineCannotShowSaysWhatToRun() throws {
        #expect(
            Self.refusal { try OneLineStatus.text(.missing, now: Date()) }
                == "No status is saved yet. Run agent-balancer status to save one.")
        #expect(
            Self.refusal { try OneLineStatus.text(.newerSchema(2), now: Date()) }
                == "The status file is newer than this tool reads. Update agent-balancer.")
        #expect(
            Self.refusal {
                try OneLineStatus.text(
                    .unreadable("The status file could not be read."), now: Date())
            }
                == "The status file could not be read. Run agent-balancer status to save it again.")
        #expect(
            Self.refusal { try Self.line(next: nil, rows: [Self.row("lab")]) }
                == "The status file has a missing or wrong-typed field. Run agent-balancer status to save it again."
        )
    }
}
