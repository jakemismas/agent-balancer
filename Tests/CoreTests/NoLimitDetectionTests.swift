import Foundation
import Testing

@testable import Core

/// The rule that reads a plan without a 5-hour limit from the history.
@Suite struct NoLimitDetectionTests {
    let now = StatusBuilderTests.now
    static let day: TimeInterval = 86_400
    let key = "key-pool"

    func line(
        ago: TimeInterval, weekly: Double = 10, key: String = "key-pool",
        five: HistoryWindow? = nil, source: String = ReadingSource.probe
    ) -> HistoryLine {
        HistoryLine(
            accountKey: key, at: now.addingTimeInterval(-ago), source: source, state: "ok",
            weekly: HistoryWindow(usedPercent: weekly, resetsAt: nil), fiveHour: five, fable: nil)
    }

    func rule(_ lines: [HistoryLine], from: Date? = nil) -> NoLimitDetected? {
        NoLimitDetection.evaluate(accountKey: key, lines: lines, now: now, from: from)
    }

    /// `count` readings spread over `span`, the weekly use rising by `rise` points in all.
    func readings(count: Int, span: TimeInterval, rise: Double, start: Double = 10)
        -> [HistoryLine]
    {
        (0..<count).map { index in
            let share = count == 1 ? 0 : Double(index) / Double(count - 1)
            return line(ago: span * (1 - share), weekly: start + rise * share)
        }
    }

    // MARK: The shape of a real account

    /// An account without the limit: no window in 40 full readings over 7 days while its week rose
    /// by 78 points, and the readings came in clumps: 2 on the first day, none for four days,
    /// then 6, 25 and 7 a day.
    @Test func theRealShapeOfClumpedReadingsIsDetected() {
        var lines: [HistoryLine] = []
        var weekly = 4.0
        func clump(_ number: Int, dayAgo: Double, rise: Double) {
            for index in 0..<number {
                weekly += rise / Double(number)
                lines.append(line(ago: dayAgo * Self.day - Double(index) * 600, weekly: weekly))
            }
        }
        clump(2, dayAgo: 7, rise: 6)
        clump(6, dayAgo: 2, rise: 20)
        clump(25, dayAgo: 1, rise: 40)
        clump(7, dayAgo: 0.2, rise: 12)
        lines.sort { $0.at < $1.at }
        #expect(lines.count == 40)
        let found = rule(lines)
        #expect(found?.since == lines.first?.at)
    }

    @Test func threeDaysWithUseAreDetectedAndThreeIdleDaysAreNot() {
        #expect(rule(readings(count: 14, span: 3 * Self.day, rise: 12)) != nil)
        #expect(rule(readings(count: 14, span: 3 * Self.day, rise: 0)) == nil)
    }

    /// A true rise of exactly 10.0 points counts, although the sum of the Double steps is below it.
    @Test func aRiseOfExactlyTenPointsCountsDespiteRounding() {
        let series = [
            12.4, 13.1, 14.3, 14.4, 16.0, 16.2, 18.0, 18.3, 19.5, 20.0, 20.0, 22.4,
        ]
        let lines = series.enumerated().map { index, weekly in
            line(
                ago: 3 * Self.day * Double(series.count - 1 - index) / Double(series.count - 1),
                weekly: weekly)
        }
        var sum = 0.0
        for (a, b) in zip(series, series.dropFirst()) where b > a { sum += b - a }
        #expect(sum < 10.0)
        #expect(rule(lines) != nil)
    }

    @Test func theThreeNumbersAreEdges() {
        #expect(rule(readings(count: 12, span: 3 * Self.day, rise: 10)) != nil)
        #expect(rule(readings(count: 11, span: 3 * Self.day, rise: 40)) == nil)
        #expect(rule(readings(count: 12, span: 3 * Self.day, rise: 9)) == nil)
        #expect(rule(readings(count: 12, span: 3 * Self.day - 1, rise: 40)) == nil)
        #expect(rule(readings(count: 12, span: 3 * Self.day, rise: 9.9)) == nil)
    }

    @Test func aWeeklyResetBetweenTwoReadingsIsNoFall() {
        var lines = readings(count: 6, span: 3 * Self.day, rise: 0, start: 80)
        lines += (0..<6).map { line(ago: Double(5 - $0) * 1000, weekly: Double($0) * 3) }
        // 80 down to 0 is not a fall; the rise after it is 15.
        lines.sort { $0.at < $1.at }
        #expect(rule(lines) != nil)
        let flat = (0..<12).map {
            line(ago: 3 * Self.day - Double($0) * 60, weekly: 90 - Double($0))
        }
        #expect(rule(flat.sorted { $0.at < $1.at }) == nil)
    }

    // MARK: What ends it

    @Test func aWindowThatComesBackOnceStartsTheCountOver() {
        let five = HistoryWindow(usedPercent: 3, resetsAt: nil)
        var lines = readings(count: 20, span: 5 * Self.day, rise: 30)
        #expect(rule(lines) != nil)
        lines.append(line(ago: 100, weekly: 41, five: five))
        #expect(rule(lines) == nil)
        lines += readings(count: 12, span: 90, rise: 30, start: 41).map {
            var again = $0
            again.at = $0.at.addingTimeInterval(80)
            return again
        }
        #expect(rule(lines) == nil)
    }

    /// A rebuild writes a line for the old stored reading when the account's state changes, so a
    /// line with a window can sit after newer readings in the file. Its time decides, not its place.
    @Test func aStaleWindowLineInTheMiddleOfNewerReadingsDoesNotCloseTheCase() {
        let five = HistoryWindow(usedPercent: 3, resetsAt: nil)
        var lines = (0..<6).map {
            line(ago: 4 * Self.day - Double($0) * 1_000, weekly: 10 + Double($0) * 2)
        }
        lines.append(line(ago: 6 * Self.day, weekly: 5, five: five))
        lines += (0..<8).map {
            line(ago: Self.day - Double($0) * 1_000, weekly: 22 + Double($0) * 2)
        }
        #expect(rule(lines) != nil)
        var data = Data()
        for each in lines { data += try! EventLog.encoder().encode(each) + Data([0x0A]) }
        var decoded = 0
        #expect(
            NoLimitDetection.evaluate(
                accountKey: key, data: data, now: now, early: false, decoded: &decoded) != nil)
        // A window newer than every reading still closes it.
        #expect(rule(lines + [line(ago: 1, five: five)]) == nil)
    }

    @Test func aWindowWithAnEmptyPercentIsAWindow() {
        let empty = HistoryWindow(usedPercent: nil, resetsAt: nil)
        var lines = readings(count: 20, span: 5 * Self.day, rise: 30)
        lines.append(line(ago: 50, weekly: 40, five: empty))
        #expect(rule(lines) == nil)
    }

    @Test func aNewKeyAndANewSignInStartOver() {
        var lines = readings(count: 20, span: 5 * Self.day, rise: 30)
        #expect(rule(lines) != nil)
        // Another key under the same label counts for nothing.
        lines = lines.map {
            var other = $0
            other.accountKey = "key-old"
            return other
        }
        #expect(rule(lines) == nil)
        // The sign-in dropped the reading 1 day ago.
        let all = readings(count: 20, span: 5 * Self.day, rise: 30)
        #expect(rule(all, from: now.addingTimeInterval(-Self.day)) == nil)
        #expect(rule(all, from: now.addingTimeInterval(-6 * Self.day)) != nil)
    }

    @Test func aClockSetBackAndALineFromTheFutureCountForNothing() {
        var lines = readings(count: 14, span: 3 * Self.day, rise: 20)
        lines.append(line(ago: -Self.day, weekly: 99))
        #expect(rule(lines) != nil)
        // The future line is no reading and its rise is no rise.
        let low =
            readings(count: 14, span: 3 * Self.day, rise: 5)
            + [line(ago: -Self.day, weekly: 99)]
        #expect(rule(low) == nil)
        // A future window line holds the case closed.
        #expect(
            rule(lines + [line(ago: -60, five: HistoryWindow(usedPercent: 1, resetsAt: nil))])
                == nil)
    }

    /// The file as the tool wrote it for an account that lost its window: the window line, then one
    /// note an hour, each followed by the old window line again, state error, dated at its read
    /// time.
    func lostWindowFile(notes: Int) -> [HistoryLine] {
        let five = HistoryWindow(usedPercent: 5, resetsAt: nil)
        let old = line(ago: Double(notes + 1) * 3_600, five: five)
        var lines = [old]
        for index in 1...notes {
            lines.append(
                line(ago: Double(notes + 1 - index) * 3_600, weekly: 10 + Double(index) / 4))
            var copy = old
            copy.state = "error"
            lines.append(copy)
        }
        return lines
    }

    @Test func copiesOfTheOldWindowLineDoNotEndTheRead() {
        // 74 notes an hour apart: the first is 73 hours old, so 3 days and 1 hour.
        let lines = lostWindowFile(notes: 74)
        #expect(rule(lines)?.since == lines[1].at)
        var decoded = 0
        let early = NoLimitDetection.evaluate(
            accountKey: key, data: bytes(lines), now: now, early: false, decoded: &decoded)
        #expect(early?.since == lines[1].at)
        #expect(rule(lostWindowFile(notes: 60)) == nil)
    }

    /// A refused sign-in writes the stored reading at its own time and then the same window dated
    /// when the refusal was found: neither starts the count over.
    @Test func aRejectedSignInCopyDatedNowKeepsTheNotesBeforeIt() {
        let five = HistoryWindow(usedPercent: 5, resetsAt: nil)
        let notes = 74
        let old = line(ago: Double(notes + 1) * 3_600, five: five)
        var lines = [old]
        for index in 1...notes {
            lines.append(
                line(ago: Double(notes + 1 - index) * 3_600, weekly: 10 + Double(index) / 4))
        }
        var showed = old
        showed.state = "ok"
        var written = old
        written.state = "error"
        written.at = now
        lines += [showed, written]
        #expect(rule(lines)?.since == lines[1].at)
        var decoded = 0
        #expect(
            NoLimitDetection.evaluate(
                accountKey: key, data: bytes(lines), now: now, early: false, decoded: &decoded)?
                .since == lines[1].at)
        // A different window dated now is a new window: the count starts over.
        var other = written
        other.fiveHour = HistoryWindow(usedPercent: 9, resetsAt: nil)
        #expect(rule(Array(lines.dropLast()) + [other]) == nil)
    }

    @Test func aWindowlessLineAtTheWindowTimeAndAnOlderWindowLineStillEndTheRead() {
        let five = HistoryWindow(usedPercent: 5, resetsAt: nil)
        let at = 4 * Self.day
        // The window, a windowless line at its time (counts for nothing), then 11 readings.
        var lines = [line(ago: at, five: five), line(ago: at, weekly: 5)]
        lines += (0..<11).map {
            line(ago: at - Double($0 + 1) * 6 * 3_600, weekly: 6 + Double($0) * 2)
        }
        #expect(rule(lines) == nil)
        // An older window line ends the read too, with or without copies after it.
        let older = line(ago: at + 3_600, five: five)
        #expect(rule([older] + lostWindowFile(notes: 20)) == nil)
        #expect(rule([older] + readings(count: 14, span: 3 * Self.day, rise: 20)) != nil)
    }

    @Test func aWitnessWhoseLastCheckFailedDoesNotCount() {
        func shown(failedAfter: TimeInterval?) -> Reading {
            let read = now.addingTimeInterval(-3_600)
            var reading = Reading(
                readAt: read,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 20, resetsAt: nil, readAt: read),
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 5, resetsAt: nil, readAt: read),
                ])
            reading.plainFailedAt = failedAfter.map { read.addingTimeInterval($0) }
            return reading
        }
        #expect(NoLimitDetection.hasWitness(readings: [shown(failedAfter: nil)], now: now))
        // A failure before the reading was stored is old news.
        #expect(NoLimitDetection.hasWitness(readings: [shown(failedAfter: -60)], now: now))
        #expect(!NoLimitDetection.hasWitness(readings: [shown(failedAfter: 60)], now: now))
        #expect(
            NoLimitDetection.hasWitness(
                readings: [shown(failedAfter: 60), shown(failedAfter: nil)], now: now))
    }

    @Test func aHistoryKeptForOnlyTwoDaysProvesNothing() {
        #expect(rule(readings(count: 40, span: 2 * Self.day, rise: 60)) == nil)
    }

    @Test func estimateLinesAndLinesOfAnotherKeyAreNotReadings() {
        var lines = readings(count: 12, span: 3 * Self.day, rise: 20).map {
            var estimate = $0
            estimate.source = ReadingSource.estimate
            return estimate
        }
        #expect(rule(lines) == nil)
        lines = readings(count: 11, span: 3 * Self.day, rise: 20)
        lines.append(line(ago: 10, weekly: 30, key: "key-other"))
        #expect(rule(lines) == nil)
    }

    // MARK: The read of the file

    func bytes(_ lines: [HistoryLine]) -> Data {
        lines.reduce(into: Data()) {
            $0 += try! EventLog.encoder().encode($1) + Data([0x0A])
        }
    }

    @Test func theReadOfTheFileAnswersAsTheListDoes() {
        let five = HistoryWindow(usedPercent: 3, resetsAt: nil)
        let cases: [[HistoryLine]] = [
            readings(count: 20, span: 5 * Self.day, rise: 30),
            readings(count: 20, span: 5 * Self.day, rise: 3),
            readings(count: 20, span: 5 * Self.day, rise: 30) + [line(ago: 5, five: five)],
            [line(ago: 9 * Self.day, five: five)]
                + readings(count: 20, span: 5 * Self.day, rise: 30),
        ]
        for lines in cases {
            var decoded = 0
            let full = NoLimitDetection.evaluate(
                accountKey: key, data: bytes(lines), now: now, early: false, decoded: &decoded)
            var early = 0
            let quick = NoLimitDetection.evaluate(
                accountKey: key, data: bytes(lines), now: now, early: true, decoded: &early)
            #expect(full == rule(lines))
            #expect((quick != nil) == (full != nil))
        }
    }

    @Test func aBadTailAndBlankLinesChangeNothing() {
        var data = bytes(readings(count: 20, span: 5 * Self.day, rise: 30))
        data += Data("\nnot json\n{\n\n".utf8)
        var decoded = 0
        #expect(
            NoLimitDetection.evaluate(
                accountKey: key, data: data, now: now, early: true, decoded: &decoded) != nil)
        #expect(
            NoLimitDetection.evaluate(
                accountKey: key, data: Data(), now: now, early: true, decoded: &decoded) == nil)
        #expect(
            NoLimitDetection.evaluate(
                accountKey: key, data: nil, now: now, early: true, decoded: &decoded) == nil)
    }

    /// A file at the read limit: a pick stops after the readings that settle the answer.
    @Test func aFileAtTheReadLimitIsReadOnlyAsFarAsTheAnswerNeedsIt() {
        let five = HistoryWindow(usedPercent: 3, resetsAt: nil)
        let recent = readings(count: 20, span: 4 * Self.day, rise: 30)
        // Window lines of an older time than the newest one: the first of them met ends the read.
        let filler = line(ago: 31 * Self.day, weekly: 1, five: five)
        let newest = line(ago: 30 * Self.day, weekly: 1, five: five)
        let one = try! EventLog.encoder().encode(filler) + Data([0x0A])
        var data = Data(capacity: ReadingHistory.readLimit)
        let tail = bytes([newest]) + bytes(recent)
        while data.count + one.count < ReadingHistory.readLimit - tail.count {
            data += one
        }
        data += tail
        #expect(data.count <= ReadingHistory.readLimit)
        var decoded = 0
        let started = Date()
        let found = NoLimitDetection.evaluate(
            accountKey: key, data: data, now: now, early: true, decoded: &decoded)
        #expect(found != nil)
        // The 20 readings, the newest window line and the older one that closes the read.
        #expect(decoded <= 22)
        #expect(Date().timeIntervalSince(started) < 1)
        // With no reading to find, the first window line closes the read.
        var windowed = Data()
        for _ in 0..<1_000 { windowed += one }
        windowed += bytes([line(ago: 100, weekly: 5, five: five)])
        var stopped = 0
        #expect(
            NoLimitDetection.evaluate(
                accountKey: key, data: windowed, now: now, early: true, decoded: &stopped) == nil)
        #expect(stopped <= 2)
    }

    /// An account that is never detected: the lines of other keys are skipped before they are
    /// decoded.
    @Test func linesOfOtherKeysAreNotDecoded() {
        let others = (0..<500).map { line(ago: Double($0 + 1) * 60, key: "key-other") }
        var decoded = 0
        #expect(
            NoLimitDetection.evaluate(
                accountKey: key, data: bytes(others), now: now, early: false, decoded: &decoded)
                == nil)
        #expect(decoded == 0)
        var mixed = 0
        let own = readings(count: 3, span: Self.day, rise: 1)
        _ = NoLimitDetection.evaluate(
            accountKey: key, data: bytes(others + own), now: now, early: false, decoded: &mixed)
        #expect(mixed == 3)
    }

    /// The read of an account that is never detected stops at the limit of lines.
    @Test func theReadGoesBackOnlyAsFarAsTheLimitOfLines() {
        let idle = (0..<50).map { line(ago: Double($0 + 1) * 60, weekly: 10) }
        var decoded = 0
        #expect(
            NoLimitDetection.evaluate(
                accountKey: key, data: bytes(idle), now: now, early: false, decoded: &decoded,
                lineLimit: 20) == nil)
        #expect(decoded == 20)
        // Lines of other keys count toward the limit too, so a file of them is cut short as well.
        let others = (0..<50).map { line(ago: Double($0 + 1) * 60, key: "key-other") }
        var mixed = 0
        _ = NoLimitDetection.evaluate(
            accountKey: key, data: bytes(idle + others), now: now, early: false, decoded: &mixed,
            lineLimit: 20)
        #expect(mixed == 0)
        #expect(NoLimitDetection.lineLimit >= 20_000)
    }

    /// A long history that never reaches the rule is judged with a handful of asks, not one a line,
    /// since each ask sorts the readings.
    @Test func aLongHistoryThatNeverHoldsAsksTheRuleFewTimes() {
        // 20,000 readings over 5 days with no rise: the rule never holds.
        let lines = readings(count: 20_000, span: 5 * Self.day, rise: 0)
        var decoded = 0
        var asked = 0
        let found = NoLimitDetection.evaluate(
            accountKey: key, data: bytes(lines), now: now, early: true, decoded: &decoded,
            asked: &asked)
        #expect(found == nil)
        #expect(decoded == 20_000)
        // After 12, 24, 48 and so on up to 12,288 readings, and once at the end.
        #expect(asked == 12)
        // A history that holds is still found, as soon as an ask sees it.
        var rising = 0
        var askedRising = 0
        let held = NoLimitDetection.evaluate(
            accountKey: key, data: bytes(readings(count: 20_000, span: 5 * Self.day, rise: 80)),
            now: now, early: true, decoded: &rising, asked: &askedRising)
        #expect(held != nil)
        // The rule first holds at 3 days, at 12,288 readings, the 11th ask.
        #expect(rising == 12_288)
        #expect(askedRising == 12)
    }

    /// The last line of one account's key is found from the end of the file by decoding that one
    /// line, however long the file is.
    @Test func theLastLineOfAKeyDecodesOneLine() {
        let all = readings(count: 4_000, span: 5 * Self.day, rise: 10)
        var decoded = 0
        let last = ReadingHistory.lastLine(accountKey: key, data: bytes(all), decoded: &decoded)
        #expect(last?.at == all.last?.at)
        #expect(decoded == 1)
        // Lines of another key after it are walked over, and a missing key walks the whole file.
        let other = line(ago: 1, key: "key-other")
        var skipped = 0
        let found = ReadingHistory.lastLine(
            accountKey: key, data: bytes(all + [other, other]), decoded: &skipped)
        #expect(found?.at == all.last?.at && skipped == 3)
        var none = 0
        #expect(
            ReadingHistory.lastLine(accountKey: "key-none", data: bytes(all), decoded: &none)
                == nil)
        #expect(none == 4_000)
        var empty = 0
        #expect(ReadingHistory.lastLine(accountKey: key, data: nil, decoded: &empty) == nil)
    }

    // MARK: The witness

    @Test func aWitnessIsAnotherAccountsFullReadingWithAWindowInTheLastThreeDays() {
        func reading(ago: TimeInterval, five: Bool, source: String = ReadingSource.probe)
            -> Reading
        {
            var out = Reading(
                source: source, readAt: now.addingTimeInterval(-ago),
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 10, resetsAt: nil, readAt: now.addingTimeInterval(-ago))
                ])
            if five {
                out.windows[WindowName.fiveHour] = WindowReading(
                    usedPercent: 1, resetsAt: nil, readAt: now.addingTimeInterval(-ago))
            }
            return out
        }
        #expect(NoLimitDetection.hasWitness(readings: [reading(ago: 60, five: true)], now: now))
        #expect(
            NoLimitDetection.hasWitness(
                readings: [reading(ago: 3 * Self.day, five: true)], now: now))
        #expect(
            !NoLimitDetection.hasWitness(
                readings: [reading(ago: 3 * Self.day + 1, five: true)], now: now))
        #expect(!NoLimitDetection.hasWitness(readings: [reading(ago: 60, five: false)], now: now))
        #expect(!NoLimitDetection.hasWitness(readings: [], now: now))
    }
}
