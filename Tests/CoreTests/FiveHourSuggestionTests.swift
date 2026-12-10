import Foundation
import Testing

@testable import Core

/// The rule that suggests `no-limit five_hour`, and the reading of the history it needs.
@Suite struct FiveHourSuggestionTests {
    let now = StatusBuilderTests.now
    static let day: TimeInterval = 86_400
    static let spans: [TimeInterval] = [
        6 * day + 23 * 3600 + 59 * 60, 7 * day - 1, 7 * day, 7 * day + 1, 30 * day,
    ]

    func account(
        _ key: String = "key-main", label: String = "main", noLimit: [String]? = nil
    ) -> Account {
        Account(
            label: label, kind: Kind.login, role: Role.pool, accountKey: key, noLimit: noLimit)
    }

    func line(
        ago: TimeInterval, key: String = "key-main", five: HistoryWindow? = nil,
        weekly: HistoryWindow? = HistoryWindow(usedPercent: 10, resetsAt: nil),
        source: String = ReadingSource.probe, state: String = "ok"
    ) -> HistoryLine {
        HistoryLine(
            accountKey: key, at: now.addingTimeInterval(-ago), source: source, state: state,
            weekly: weekly, fiveHour: five, fable: nil)
    }

    let five = HistoryWindow(usedPercent: 3, resetsAt: nil)
    let fiveNull = HistoryWindow(usedPercent: nil, resetsAt: nil)

    func suggest(_ lines: [HistoryLine], noLimit: [String]? = nil) -> FiveHourSuggestion? {
        FiveHourSuggestion.evaluate(account: account(noLimit: noLimit), lines: lines, now: now)
    }

    // MARK: The rule over a grid

    /// Lines from `span` ago to now, four of them, with a five-hour window at none or at one place.
    @Test func gridOfSpansPositionsAndNoLimit() {
        let positions: [Int?] = [nil, 0, 1, 2, 3]
        for span in Self.spans {
            for position in positions {
                for noLimit in [nil, [], ["five_hour"]] as [[String]?] {
                    let ago = [span, span / 2, span / 4, 0]
                    let lines = ago.enumerated().map {
                        line(ago: $0.element, five: $0.offset == position ? five : nil)
                    }
                    let got = suggest(lines, noLimit: noLimit)
                    let expected =
                        span >= 7 * Self.day && position == nil && noLimit != ["five_hour"]
                    #expect(
                        (got != nil) == expected,
                        "span \(span) position \(String(describing: position)) noLimit \(String(describing: noLimit))"
                    )
                    if expected {
                        #expect(got?.since == now.addingTimeInterval(-span))
                        #expect(got?.command == "agent-balancer config set main no-limit five_hour")
                    }
                }
            }
        }
    }

    @Test func exactlySevenDaysSuggestsAndOneSecondLessDoesNot() {
        #expect(suggest([line(ago: 7 * Self.day)]) != nil)
        #expect(suggest([line(ago: 7 * Self.day - 1)]) == nil)
    }

    @Test func theSuggestionNamesTheLabelOfTheAccount() {
        let got = FiveHourSuggestion.evaluate(
            account: account(label: "pool-b"), lines: [line(ago: 8 * Self.day)], now: now)
        #expect(got?.command == "agent-balancer config set pool-b no-limit five_hour")
    }

    @Test func noLimitOtherThanFiveHourDoesNotHideIt() {
        #expect(suggest([line(ago: 8 * Self.day)], noLimit: ["other"]) != nil)
    }

    // MARK: Edge cases

    @Test func noHistoryGivesNothing() {
        #expect(suggest([]) == nil)
    }

    @Test func aWindowWithANullPercentCountsAsAFiveHourWindow() {
        #expect(suggest([line(ago: 9 * Self.day), line(ago: 1, five: fiveNull)]) == nil)
        #expect(suggest([line(ago: 9 * Self.day, five: fiveNull)]) == nil)
    }

    @Test func aFiveHourWindowSeenOnceLongAgoEndsTheCaseEvenIfNeverAgain() {
        let lines =
            [line(ago: 20 * Self.day, five: five)]
            + (0..<10).map { line(ago: Double($0) * Self.day) }
        #expect(suggest(lines) == nil)
    }

    @Test func theNewestLineWithoutAFiveHourWindowDoesNotBringItBackAfterAnOlderHadOne() {
        #expect(suggest([line(ago: 10 * Self.day, five: five), line(ago: 60)]) == nil)
    }

    @Test func anotherKeyIsIgnoredAndAKeyChangeStartsTheSpanOver() {
        let old = line(ago: 20 * Self.day, key: "key-old")
        #expect(suggest([old, line(ago: 2 * Self.day)]) == nil)
        #expect(suggest([old]) == nil)
        #expect(
            suggest([line(ago: 20 * Self.day, key: "key-old", five: five), line(ago: 9 * Self.day)])
                != nil)
        #expect(
            suggest([old, line(ago: 8 * Self.day)])?.since == now.addingTimeInterval(-8 * Self.day))
    }

    @Test func estimateLinesAndLinesWithoutAWeeklyWindowDoNotStartTheSpan() {
        #expect(suggest([line(ago: 9 * Self.day, source: ReadingSource.estimate)]) == nil)
        #expect(suggest([line(ago: 9 * Self.day, weekly: nil)]) == nil)
        let got = suggest([
            line(ago: 9 * Self.day, weekly: nil), line(ago: 8 * Self.day),
        ])
        #expect(got?.since == now.addingTimeInterval(-8 * Self.day))
    }

    @Test func aFiveHourWindowOnAnEstimateOrWeeklylessLineStillEndsTheCase() {
        #expect(
            suggest([
                line(ago: 9 * Self.day), line(ago: 1, five: five, source: ReadingSource.estimate),
            ]) == nil)
        #expect(suggest([line(ago: 9 * Self.day), line(ago: 1, five: five, weekly: nil)]) == nil)
    }

    @Test func aFutureDatedLineNeverMakesAnAccountLookOld() {
        #expect(suggest([line(ago: -8 * Self.day)]) == nil)
        #expect(suggest([line(ago: -8 * Self.day), line(ago: 3 * Self.day)]) == nil)
        #expect(suggest([line(ago: -30)]) == nil)
        #expect(suggest([line(ago: -8 * Self.day, five: five), line(ago: 9 * Self.day)]) == nil)
    }

    @Test func aLineLessThanAMinuteAheadStillCountsAsAReading() {
        let got = suggest([line(ago: 9 * Self.day), line(ago: -30)])
        #expect(got?.since == now.addingTimeInterval(-9 * Self.day))
    }

    @Test func theFirstLineIsTheOldestEvenWhenFileOrderIsOff() {
        let got = suggest([line(ago: 2 * Self.day), line(ago: 9 * Self.day), line(ago: 1)])
        #expect(got?.since == now.addingTimeInterval(-9 * Self.day))
    }

    @Test func anInvalidLabelGivesNothing() {
        let bad = Account(
            label: "Bad Label", kind: Kind.login, role: Role.pool, accountKey: "key-main")
        #expect(
            FiveHourSuggestion.evaluate(account: bad, lines: [line(ago: 9 * Self.day)], now: now)
                == nil)
    }

    // MARK: The loader

    func write(_ t: TestHome, _ label: String, _ lines: [HistoryLine]) throws {
        let h = ReadingHistory(context: t.context)
        for (index, item) in lines.enumerated() {
            var copy = item
            // Distinct numbers so the writer never treats two lines as one reading.
            copy.weekly = HistoryWindow(usedPercent: Double(index), resetsAt: nil)
            try h.append(copy, label: label)
        }
    }

    func load(_ t: TestHome, noLimit: [String]? = nil, label: String = "main")
        -> FiveHourSuggestion?
    {
        FiveHourSuggestion.load(
            account: account(label: label, noLimit: noLimit), context: t.context, now: now)
    }

    @Test func theLoaderReadsTheFileThatStatusWrites() throws {
        let t = try TestHome()
        let a = account()
        func reading(_ ago: TimeInterval, five: Bool) -> Reading {
            let at = now.addingTimeInterval(-ago)
            var windows = [
                WindowName.sevenDay: WindowReading(
                    usedPercent: ago / 1000, resetsAt: nil, readAt: at)
            ]
            if five {
                windows[WindowName.fiveHour] = WindowReading(
                    usedPercent: 1, resetsAt: nil, readAt: at)
            }
            return Reading(readAt: at, windows: windows)
        }
        let h = ReadingHistory(context: t.context)
        for ago in [9 * Self.day, 5 * Self.day, 60] {
            try h.append(
                StatusBuilder.historyLine(
                    account: a, reading: reading(ago, five: false), state: "ok"),
                label: "main")
        }
        #expect(load(t)?.since == now.addingTimeInterval(-9 * Self.day))
        try h.append(
            StatusBuilder.historyLine(account: a, reading: reading(30, five: true), state: "ok"),
            label: "main")
        #expect(load(t) == nil)
    }

    @Test func theLoaderGivesNothingForAMissingFileANoLimitAccountAndAnotherLabel() throws {
        let t = try TestHome()
        #expect(load(t) == nil)
        try write(t, "main", [line(ago: 9 * Self.day), line(ago: 60)])
        #expect(load(t) != nil)
        #expect(load(t, noLimit: ["five_hour"]) == nil)
        #expect(load(t, label: "pool-b") == nil)
    }

    @Test func theLoaderSkipsLinesThatDoNotParseAndLinesOfAnotherKey() throws {
        let t = try TestHome()
        try write(t, "main", [line(ago: 9 * Self.day, key: "key-old"), line(ago: 60)])
        let url = t.context.dataRoot.appendingPathComponent("state/history/main.jsonl")
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("not json\n{\"at\":".utf8))
        try handle.close()
        #expect(load(t) == nil)
        try write(t, "main", [line(ago: 8 * Self.day)])
        #expect(load(t)?.since == now.addingTimeInterval(-8 * Self.day))
    }

    @Test func theLoaderRefusesALinkedHistoryFile() throws {
        let t = try TestHome()
        try write(t, "pool-b", [line(ago: 9 * Self.day)])
        let folder = t.context.dataRoot.appendingPathComponent("state/history")
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("main.jsonl"),
            withDestinationURL: folder.appendingPathComponent("pool-b.jsonl"))
        #expect(load(t) == nil)
        #expect(load(t, label: "pool-b") != nil)
    }

    @Test func afterAPruneToSixDaysTheLoaderNeverSuggests() throws {
        let t = try TestHome()
        try write(t, "main", [line(ago: 9 * Self.day), line(ago: 5 * Self.day), line(ago: 60)])
        #expect(load(t) != nil)
        try ReadingHistory(context: t.context).prune(retentionDays: 6, now: now)
        #expect(load(t) == nil)
    }

    @Test func aPruneOfAnOldFiveHourLineLetsTheSuggestionAppear() throws {
        let t = try TestHome()
        try write(
            t, "main",
            [line(ago: 40 * Self.day, five: five), line(ago: 20 * Self.day), line(ago: 60)])
        #expect(load(t) == nil)
        try ReadingHistory(context: t.context).prune(retentionDays: 35, now: now)
        #expect(load(t)?.since == now.addingTimeInterval(-20 * Self.day))
    }

    @Test func aFullRetentionFileOfThousandsOfLinesReadsToTheSameAnswer() throws {
        let t = try TestHome()
        let folder = t.context.dataRoot.appendingPathComponent("state/history")
        try ReadingHistory(context: t.context).append(line(ago: 1), label: "seed")
        var text = ""
        // 35 days at the fastest rate the writer allows: one line every 15 minutes.
        for index in 0..<3_360 {
            var item = line(ago: Double(3_360 - index) * 900)
            item.weekly = HistoryWindow(usedPercent: Double(index % 100), resetsAt: now)
            text += String(decoding: try EventLog.encoder().encode(item), as: UTF8.self) + "\n"
        }
        let file = folder.appendingPathComponent("main.jsonl")
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let got = load(t)
        #expect(got?.since == now.addingTimeInterval(-3_360 * 900))
    }
}
