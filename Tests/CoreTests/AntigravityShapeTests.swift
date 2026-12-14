import Foundation
import Testing

@testable import Core

/// The one shape `agy usage --json` is read in, pinned by the doc-derived fixture: one row per
/// quota limit with the model group, the limit, the percent left and the reset time. Unknown or
/// missing keys, wrong types and anything else out of shape read as unavailable, never as a guess.
@Suite struct AntigravityShapeTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/antigravity/usage_reply_doc_derived.json")

    static func iso(_ offset: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(offset))
    }

    static func output(
        _ text: String, status: Int32 = 0, timedOut: Bool = false, truncated: Bool = false
    ) -> RunOutput {
        RunOutput(
            status: status, stdout: text, stderr: "", timedOut: timedOut, truncated: truncated)
    }

    /// One row, as the shape names its keys.
    static func row(
        _ group: Any = "Gemini models", _ limit: Any = "weekly", left: Any = 66,
        reset: Any? = nil
    ) -> [String: Any] {
        let fallback = (limit as? String) == "five_hour" ? iso(10_000) : iso(400_000)
        return [
            "model_group": group, "limit": limit, "remaining_percent": left,
            "reset_time": reset ?? fallback,
        ]
    }

    /// Both limits of each group named.
    static func rows(_ groups: [String] = ["Gemini models", "Claude and GPT models"])
        -> [[String: Any]]
    {
        groups.flatMap { [row($0, "five_hour", left: 88), row($0, "weekly", left: 66)] }
    }

    static func json(_ value: Any) -> String {
        String(
            decoding: (try? JSONSerialization.data(withJSONObject: value)) ?? Data(), as: UTF8.self)
    }

    static func read(_ value: Any) -> ReadOutcome {
        AntigravityShape.read(output(json(value)), now: now)
    }

    static func drift(_ outcome: ReadOutcome) -> String? {
        guard case .unavailable(.vendorChanged(let field)) = outcome else { return nil }
        return field
    }

    // MARK: the shape

    @Test func theDocDerivedFixtureGivesEachGroupItsTwoWindows() throws {
        let text = try String(contentsOf: Self.fixture, encoding: .utf8)
            .replacingOccurrences(of: "@RESET_5H@", with: Self.iso(10_000))
            .replacingOccurrences(of: "@RESET_7D@", with: Self.iso(400_000))
        guard case .reading(let reading) = AntigravityShape.read(Self.output(text), now: Self.now)
        else {
            Issue.record("the fixture did not read")
            return
        }
        #expect(reading.source == ReadingSource.usageCommand)
        #expect(reading.engine == Engine.antigravity)
        #expect(reading.readAt == Self.now)
        // A group's windows live under the group; a pick judges one group at a time.
        #expect(reading.windows.isEmpty)
        let groups = try #require(reading.groups)
        #expect(Set(groups.keys) == ["Gemini models", "Claude and GPT models"])
        let gemini = try #require(groups["Gemini models"])
        #expect(gemini[WindowName.fiveHour]?.usedPercent == 12)
        #expect(gemini[WindowName.sevenDay]?.usedPercent == 34)
        #expect(gemini[WindowName.sevenDay]?.resetsAt == Self.now.addingTimeInterval(400_000))
        let other = try #require(groups["Claude and GPT models"])
        #expect(other[WindowName.fiveHour]?.usedPercent == 0)
        #expect(other[WindowName.sevenDay]?.usedPercent == 5)
    }

    @Test func theFixtureIsMarkedAsDerivedFromTheDocsAndNotRecorded() throws {
        #expect(Self.fixture.lastPathComponent.contains("doc_derived"))
        let note = try String(
            contentsOf: Self.fixture.deletingLastPathComponent().appendingPathComponent(
                "README.txt"), encoding: .utf8)
        #expect(note.contains("Derived from Google's documentation"))
        #expect(note.contains("Not recorded from a real account."))
        #expect(note.contains("antigravity.google/docs/cli/commands/usage"))
    }

    @Test func theShapeIsTheFourDocumentedColumnsAndTheTwoDocumentedLimits() {
        #expect(
            AntigravityShape.rowKeys == ["model_group", "limit", "remaining_percent", "reset_time"])
        #expect(
            AntigravityShape.limits == [
                "five_hour": WindowName.fiveHour, "weekly": WindowName.sevenDay,
            ])
    }

    @Test func anUnknownKeyInARowIsUnavailable() {
        for extra in ["email", "account_id", "plan_tier", "remaining_amount", "disabled"] {
            var rows = Self.rows()
            rows[1][extra] = "x"
            #expect(Self.drift(Self.read(rows)) == "unknown key", "\(extra)")
        }
    }

    @Test func eachMissingKeyIsUnavailableAndNamesItsKey() {
        for key in AntigravityShape.rowKeys {
            var rows = Self.rows()
            rows[2][key] = nil
            #expect(Self.drift(Self.read(rows)) == key, "\(key)")
        }
    }

    @Test func aWrongTypeIsUnavailable() {
        let cases: [(String, Any)] = [
            ("model_group", 7), ("model_group", NSNull()), ("limit", 1), ("limit", true),
            ("remaining_percent", "66"), ("remaining_percent", true),
            ("remaining_percent", NSNull()),
            ("reset_time", 1_800_400_000), ("reset_time", NSNull()),
        ]
        for (key, value) in cases {
            var rows = Self.rows()
            rows[0][key] = value
            #expect(Self.drift(Self.read(rows)) == key, "\(key) \(value)")
        }
    }

    /// Each edge of the percent left, one step before it and one past it.
    @Test(
        arguments: [
            (-0.1, nil), (0.0, 100.0), (0.1, 99.9), (99.9, 0.1), (100.0, 0.0), (100.1, nil),
        ] as [(Double, Double?)])
    func thePercentLeftGrid(left: Double, used: Double?) {
        var rows = Self.rows()
        rows[1]["remaining_percent"] = left
        switch Self.read(rows) {
        case .reading(let reading):
            let week = reading.groups?["Gemini models"]?[WindowName.sevenDay]?.usedPercent
            #expect(used != nil && abs((week ?? -1) - (used ?? -2)) < 1e-9, "\(left)")
        case .unavailable(let why):
            #expect(used == nil, "\(left): \(why)")
            #expect(why == .vendorChanged(field: "remaining_percent"))
        }
    }

    @Test func aLimitOtherThanTheTwoDocumentedOnesIsUnavailable() {
        for limit in ["daily", "Weekly", "five-hour", "5h", "seven_day", ""] {
            var rows = Self.rows()
            rows[0]["limit"] = limit
            #expect(Self.drift(Self.read(rows)) == "limit", "\(limit)")
        }
    }

    @Test func aGroupWithoutBothLimitsOrARowTwiceIsUnavailable() {
        var missing = Self.rows()
        missing.remove(at: 0)
        #expect(Self.drift(Self.read(missing)) == "limit")
        var twice = Self.rows()
        twice.append(Self.row("Gemini models", "weekly", left: 10))
        #expect(Self.drift(Self.read(twice)) == "limit")
    }

    /// The most groups a reply may name, eight, which bounds what a reading keeps, and one more.
    @Test func theGroupCountGrid() {
        let names = (1...9).map { "Group \($0)" }
        let most = Self.rows(Array(names.dropLast()))
        guard case .reading(let reading) = Self.read(most) else {
            Issue.record("eight groups did not read")
            return
        }
        #expect(reading.groups?.count == 8)
        #expect(Self.drift(Self.read(Self.rows(names))) == "rows")
        #expect(Self.drift(Self.read(Self.rows([]))) == "rows")
        #expect(AntigravityShape.maxGroups == 8)
    }

    @Test func aReplyThatIsNotAListOfRowsIsUnavailable() {
        for text in [
            "", "null", "{}", "[]", "[1]", "[[]]", "\"rows\"", "not json", "{\"rows\":[]}",
        ] {
            #expect(
                AntigravityShape.read(Self.output(text), now: Self.now)
                    == .unavailable(.vendorChanged(field: "rows")), "\(text)")
        }
        // A row nested one level deeper than the shape is refused before the JSON reader.
        var rows = Self.rows()
        rows[0]["remaining_percent"] = ["66": 1]
        #expect(Self.drift(Self.read(rows)) == "rows")
    }

    /// A reset time within its window's length of the read, with five minutes of slack each way,
    /// and an instant written in full; anything else is out of shape.
    @Test func theResetTimeGrid() {
        let slack = ResetBounds.slack
        let week = WindowName.weeklyLength
        let five = WindowName.fiveHourLength
        let cases: [(String, Any, Bool)] = [
            ("weekly", Self.iso(-slack), true), ("weekly", Self.iso(-slack - 1), false),
            ("weekly", Self.iso(week + slack), true), ("weekly", Self.iso(week + slack + 1), false),
            ("five_hour", Self.iso(five + slack), true),
            ("five_hour", Self.iso(five + slack + 1), false),
            ("weekly", "2027-01-15T08:00:00.250Z", true),
            ("weekly", "2027-01-15T09:00:00+01:00", true),
            ("weekly", "2027-01-15T08:00:00", false), ("weekly", "2027-01-15", false),
            ("weekly", "tomorrow", false), ("weekly", "2027-01-15T08:00:00Z later", false),
            ("weekly", "", false),
        ]
        for (limit, reset, ok) in cases {
            var rows = Self.rows(["Gemini models"])
            let index = limit == "five_hour" ? 0 : 1
            rows[index]["reset_time"] = reset
            let outcome = Self.read(rows)
            if ok {
                guard case .reading = outcome else {
                    Issue.record("\(limit) \(reset): \(outcome)")
                    continue
                }
            } else {
                #expect(Self.drift(outcome) == "reset_time", "\(limit) \(reset)")
            }
        }
    }

    @Test func aGroupNameIsKeptOnlyInItsOwnShape() {
        // The longest name, in runs short enough to be words.
        let long = [16, 15, 15].map { String(repeating: "g", count: $0) }.joined(separator: " ")
        #expect(long.utf8.count == AntigravityShape.maxGroupLength)
        for name in [long, "Gemini 2.5 Pro (preview)", "Claude+GPT/other_x-y", "G"] {
            #expect(AntigravityShape.isGroupName(name), "\(name)")
            guard case .reading = Self.read(Self.rows([name])) else {
                Issue.record("\(name) did not read")
                continue
            }
        }
        for name in [
            long + "g", "", " Gemini", "-Gemini", "pat@example.com", "Gemini \"Pro\"",
            "Gemini\nPro", "Gemini\u{0}", "Gémini", "Gemini;rm",
        ] {
            #expect(!AntigravityShape.isGroupName(name), "\(name)")
            #expect(Self.drift(Self.read(Self.rows([name]))) == "model_group", "\(name)")
        }
    }

    /// A run of letters, digits and underscores longer than 16 has the shape of an account id or
    /// a key, never of a group: 16 is kept and 17 is not, an underscore counts, and a space or
    /// another mark ends a run.
    @Test func aGroupNameHoldsNoRunLongerThanSixteen() {
        let run = AntigravityShape.maxGroupRun
        #expect(run == 16)
        for name in [
            String(repeating: "a", count: run), "Gemini " + String(repeating: "9", count: run),
            String(repeating: "a_", count: run / 2), "abcdefghijklmnop-abcdefghijklmnop",
        ] {
            #expect(AntigravityShape.isGroupName(name), "\(name)")
        }
        for name in [
            String(repeating: "a", count: run + 1),
            "Gemini " + String(repeating: "9", count: run + 1),
            String(repeating: "a_", count: run / 2) + "a", "gaia_" + "Ab3Cd4Ef5Gh6Ij7Kl8Mn9Op0",
            "123456789012345678901",
        ] {
            #expect(!AntigravityShape.isGroupName(name), "\(name)")
            #expect(Self.drift(Self.read(Self.rows([name]))) == "model_group", "\(name)")
        }
    }

    // MARK: failures

    /// The usage command is not offered to a Gemini API-key sign-in (the vendor's usage page), and
    /// a signed-out profile has no quota: a failed run reads as signed out, whatever it printed.
    @Test func aGeminiAPIKeySignInReadsAsSignedOut() {
        let said =
            "The agy usage command isn't available when you sign in with a Gemini API key."
        for status: Int32 in [1, 2, 127] {
            for text in [said, Self.json(Self.rows())] {
                #expect(
                    AntigravityShape.read(Self.output(text, status: status), now: Self.now)
                        == .unavailable(.signedOut), "\(status)")
            }
        }
        #expect(AntigravityProvider().health(from: .unavailable(.signedOut)) == .signedOut)
    }

    @Test func aTimeoutAndATruncatedReplyAreUnavailable() {
        let good = Self.json(Self.rows())
        #expect(
            AntigravityShape.read(Self.output(good, status: -1, timedOut: true), now: Self.now)
                == .unavailable(.timeout))
        #expect(
            AntigravityShape.read(Self.output(good, truncated: true), now: Self.now)
                == .unavailable(.vendorChanged(field: "reply size")))
    }

    /// A failure names a key of the shape and never the vendor's text, wherever the text was.
    @Test func aFailureNeverHoldsVendorText() {
        let planted = "acct_" + String(repeating: "q", count: 20)
        var unknownKey = Self.rows()
        unknownKey[0][planted] = planted
        var badValue = Self.rows()
        badValue[0]["limit"] = planted
        var badGroup = Self.rows()
        badGroup[0]["model_group"] = planted + "@example.com"
        for rows in [unknownKey, badValue, badGroup] {
            let field = Self.drift(Self.read(rows))
            #expect(field != nil)
            #expect(!(field ?? "").contains(planted))
            #expect(AntigravityShape.rowKeys.union(["unknown key", "rows"]).contains(field ?? ""))
        }
    }

    /// Bounds: a mebibyte of text in a value, or of nesting, is refused in well under a second.
    @Test func aOneMebibyteAdversarialReplyIsBoundedAndRejected() {
        let mib = 1_048_576
        var big = Self.rows()
        big[0]["model_group"] = String(repeating: "G", count: mib)
        let deep = String(repeating: "[", count: mib / 2) + String(repeating: "]", count: mib / 2)
        let quoted = "[\"" + String(repeating: "\\\"", count: mib / 2) + "\"]"
        for text in [Self.json(big), deep, quoted] {
            let start = Date()
            let outcome = AntigravityShape.read(Self.output(text), now: Self.now)
            #expect(Date().timeIntervalSince(start) < 2)
            guard case .unavailable(.vendorChanged) = outcome else {
                Issue.record("read: \(outcome)")
                continue
            }
        }
        #expect(AntigravityShape.nesting(deep) == mib / 2)
        #expect(AntigravityShape.nesting("[{\"a\":\"[[[\"}]") == 2)
    }

    // MARK: what a reading keeps

    @Test func aStoredReadingKeepsOnlyGroupsOfTheirShape() throws {
        var reading = Reading(source: ReadingSource.usageCommand, readAt: Self.now)
        let window = WindowReading(usedPercent: 10, resetsAt: nil, readAt: Self.now)
        var groups: [String: [String: WindowReading]] = [
            "Gemini models": [WindowName.sevenDay: window, "other": window],
            "pat@example.com": [WindowName.sevenDay: window],
            "Claude and GPT models": [
                WindowName.sevenDay: WindowReading(
                    usedPercent: 140, resetsAt: nil, readAt: Self.now)
            ],
        ]
        for index in 0..<20 { groups["Group \(index)"] = [WindowName.sevenDay: window] }
        reading.groups = groups
        let kept = try #require(reading.sanitized().groups)
        #expect(kept.count == AntigravityShape.maxGroups)
        #expect(kept["pat@example.com"] == nil)
        #expect(kept["Claude and GPT models"]?.isEmpty == true)
        #expect(kept["Gemini models"].map { Set($0.keys) } == [WindowName.sevenDay])
        // A reading without groups keeps none, so another engine's file reads as it did.
        #expect(Reading(readAt: Self.now).sanitized().groups == nil)
        let plain = String(
            decoding: try Reading.encoder().encode(Reading(readAt: Self.now)), as: UTF8.self)
        #expect(!plain.contains("groups"))
    }
}
