import Foundation
import Testing

@testable import Core

/// The early-stopping read of a history file must answer exactly what the full parse answers.
@Suite struct FiveHourSuggestionScanTests {
    let now = StatusBuilderTests.now
    static let day: TimeInterval = 86_400
    let account = Account(
        label: "main", kind: Kind.login, role: Role.pool, accountKey: "key-main")

    struct Generator {
        var state: UInt64
        mutating func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
    }

    func encoded(
        ago: TimeInterval, key: String = "key-main", five: Bool = false, weekly: Bool = true,
        source: String = ReadingSource.probe
    ) -> String {
        let line = HistoryLine(
            accountKey: key, at: now.addingTimeInterval(-ago), source: source, state: "ok",
            weekly: weekly ? HistoryWindow(usedPercent: 10, resetsAt: nil) : nil,
            fiveHour: five ? HistoryWindow(usedPercent: 3, resetsAt: nil) : nil, fable: nil)
        return String(decoding: try! EventLog.encoder().encode(line), as: UTF8.self)
    }

    func data(_ lines: [String], trailingNewline: Bool = true) -> Data {
        Data((lines.joined(separator: "\n") + (trailingNewline ? "\n" : "")).utf8)
    }

    func same(_ bytes: Data, _ note: String) {
        let fast = FiveHourSuggestion.evaluate(account: account, data: bytes, now: now)
        let full = FiveHourSuggestion.evaluate(
            account: account, lines: ReadingHistory.parse(bytes).lines, now: now)
        #expect(fast == full, "\(note)")
    }

    /// Lines before the time a reading was dropped count for nothing, in both reads.
    @Test func linesBeforeTheDropAreLeftOutByBothReads() {
        let from = now.addingTimeInterval(-9 * Self.day)
        let lines = [
            encoded(ago: 20 * Self.day, five: true), encoded(ago: 12 * Self.day, five: true),
            encoded(ago: 8.5 * Self.day), encoded(ago: 3 * Self.day),
            encoded(ago: 9 * Self.day + 0.4).replacingOccurrences(of: "Z\"", with: "+00:00\""),
        ]
        let bytes = data(lines)
        let fast = FiveHourSuggestion.evaluate(account: account, data: bytes, now: now, from: from)
        let full = FiveHourSuggestion.evaluate(
            account: account, lines: ReadingHistory.parse(bytes).lines, now: now, from: from)
        #expect(fast == full)
        #expect(fast?.since == now.addingTimeInterval(-8.5 * Self.day))
        #expect(FiveHourSuggestion.evaluate(account: account, data: bytes, now: now) == nil)
    }

    @Test func gridOfHistoriesGivesTheFullParsesAnswer() {
        let spans: [TimeInterval] = [
            0, 6 * Self.day, 7 * Self.day - 1, 7 * Self.day, 7 * Self.day + 1, 20 * Self.day,
            35 * Self.day,
        ]
        let oddLines = [
            "", "not json", "{", "{\"accountKey\":\"key-main\"}", "   ",
            "{\"accountKey\": \"key-main\", \"at\": \"2000-01-01T00:00:00Z\", \"fiveHour\": null}",
            encoded(ago: 9 * Self.day).replacingOccurrences(of: "Z\"", with: "+00:00\""),
            encoded(ago: 30 * Self.day, key: "key-other"),
            encoded(ago: 30 * Self.day, key: "key-other", five: true),
            encoded(ago: 30 * Self.day, five: true).replacingOccurrences(
                of: "\"state\":\"ok\"", with: "\"state\":\"bogus\""),
            encoded(ago: 30 * Self.day, weekly: false),
            encoded(ago: 30 * Self.day, source: ReadingSource.estimate),
            encoded(ago: -9 * Self.day),
            encoded(ago: -9 * Self.day, five: true),
            encoded(ago: 30 * Self.day).replacingOccurrences(of: "Z\"", with: "+00:00\""),
            encoded(ago: 30 * Self.day).replacingOccurrences(of: "Z\"", with: "-05:00\""),
            encoded(ago: 30 * Self.day, five: true).replacingOccurrences(
                of: "\"fable\":null", with: "\"fable\":null,\"fiveHour\":null"),
            encoded(ago: 30 * Self.day).replacingOccurrences(
                of: "\"fiveHour\":null", with: "\"fiveHour\":null,\"fiveHour\":{\"usedPercent\":1}"),
            encoded(ago: 30 * Self.day).replacingOccurrences(
                of: "key-main", with: "key-fiveHour"),
        ]
        var rng = Generator(state: 7)
        for round in 0..<400 {
            var lines: [String] = []
            let count = rng.next(7)
            for _ in 0..<count {
                switch rng.next(5) {
                case 0: lines.append(oddLines[rng.next(oddLines.count)])
                case 1: lines.append(encoded(ago: spans[rng.next(spans.count)], five: true))
                default:
                    lines.append(encoded(ago: spans[rng.next(spans.count)]))
                }
            }
            if rng.next(2) == 0 { lines.sort() }
            same(data(lines, trailingNewline: rng.next(3) != 0), "round \(round)")
        }
    }

    @Test func spansJustUnderAndOverSevenDaysWithAndWithoutAFiveHourLine() {
        for span in [7 * Self.day - 1, 7 * Self.day, 7 * Self.day + 1] {
            for position in [nil, 0, 1, 2] as [Int?] {
                let ago = [span, span / 2, 60]
                let lines = ago.enumerated().map {
                    encoded(ago: $0.element, five: $0.offset == position)
                }
                same(data(lines), "span \(span) position \(String(describing: position))")
            }
        }
    }

    @Test func retentionEdgesAndEmptyInput() {
        same(Data(), "empty")
        same(data([""]), "one blank line")
        same(data([encoded(ago: 35 * Self.day)]), "oldest kept line")
        same(data([encoded(ago: 6 * Self.day)]), "seven days not reached")
    }

    @Test func aFileOrderThatIsNotOldestFirstGivesTheOldestLine() {
        let lines = [encoded(ago: 2 * Self.day), encoded(ago: 9 * Self.day), encoded(ago: 1)]
        let got = FiveHourSuggestion.evaluate(account: account, data: data(lines), now: now)
        #expect(got?.since == now.addingTimeInterval(-9 * Self.day))
    }

    @Test func aMalformedTailOrBlankLinesChangeNothing() {
        let good = (0..<5).map { encoded(ago: Double(9 - $0) * Self.day) }
        same(data(good + ["{\"accountKey\":\"key-ma"], trailingNewline: false), "cut tail")
        same(data(good + ["", "", "garbage"]), "blank and garbage")
    }

    @Test func aDuplicateFiveHourKeyOnALaterLineIsNotSkipped() {
        let dup = encoded(ago: 60).replacingOccurrences(
            of: "\"fiveHour\":null", with: "\"fiveHour\":null,\"fiveHour\":{\"usedPercent\":1}")
        same(data([encoded(ago: 9 * Self.day), dup]), "duplicate key")
        let lone = encoded(ago: 60, five: true)
        same(data([encoded(ago: 9 * Self.day), lone]), "lone window")
        #expect(
            FiveHourSuggestion.evaluate(
                account: account, data: data([encoded(ago: 9 * Self.day), lone]), now: now) == nil)
    }

    @Test func aLineInAnotherZoneThatLooksNewerButIsOlderStillWins() {
        let first = now.addingTimeInterval(-8 * Self.day)
        let older = first.addingTimeInterval(-3600)
        let local = ISO8601DateFormatter()
        local.timeZone = TimeZone(secondsFromGMT: 5 * 3600)
        local.formatOptions = [.withInternetDateTime]
        let stamp = local.string(from: older)
        #expect(stamp.hasSuffix("+05:00"))
        let line = encoded(ago: 0).replacingOccurrences(
            of: ISO8601DateFormatter().string(from: now), with: stamp)
        same(data([encoded(ago: 8 * Self.day), line]), "zone line")
        let got = FiveHourSuggestion.evaluate(
            account: account, data: data([encoded(ago: 8 * Self.day), line]), now: now)
        #expect(got?.since == older)
    }

    // MARK: Early stop

    @Test func theReadStopsAtTheFirstFiveHourLine() {
        let lines =
            [encoded(ago: 9 * Self.day), encoded(ago: 8 * Self.day, five: true)]
            + (0..<500).map { encoded(ago: Double($0) * 60) }
        var decoded = 0
        let got = FiveHourSuggestion.evaluate(
            account: account, data: data(lines), now: now, decoded: &decoded)
        #expect(got == nil)
        #expect(decoded == 2)
    }

    @Test func aLongHistoryWithoutAFiveHourLineDecodesOnlyTheFirstReading() {
        let lines = (0..<3000).map { encoded(ago: 35 * Self.day - Double($0) * 900) }
        var decoded = 0
        let got = FiveHourSuggestion.evaluate(
            account: account, data: data(lines), now: now, decoded: &decoded)
        #expect(got?.since == now.addingTimeInterval(-35 * Self.day))
        #expect(decoded == 1)
    }

    @Test func aLineOlderThanTheFirstIsDecodedSoTheOldestWins() {
        let lines = [encoded(ago: 8 * Self.day), encoded(ago: 9 * Self.day), encoded(ago: 10)]
        var decoded = 0
        let got = FiveHourSuggestion.evaluate(
            account: account, data: data(lines), now: now, decoded: &decoded)
        #expect(got?.since == now.addingTimeInterval(-9 * Self.day))
        #expect(decoded == 2)
    }

    @Test func aFiveHourKeyWithSpacingIsStillFoundAndDecoded() {
        let spaced = encoded(ago: 1, five: true).replacingOccurrences(
            of: "\"fiveHour\":", with: "\"fiveHour\" : ")
        same(data([encoded(ago: 9 * Self.day), spaced]), "spaced key")
        #expect(
            FiveHourSuggestion.evaluate(
                account: account, data: data([encoded(ago: 9 * Self.day), spaced]), now: now)
                == nil)
    }
}
