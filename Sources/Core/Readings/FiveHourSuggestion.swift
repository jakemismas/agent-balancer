import Foundation

/// The advice to set `no-limit five_hour` on an account whose plan has shown no five-hour window.
/// Nothing applies it: the user runs the command.
public struct FiveHourSuggestion: Equatable, Sendable {
    /// How long an account must have been read, with no five-hour window, before the advice shows.
    public static let span: TimeInterval = 7 * 86_400

    /// The time of the first reading of the span.
    public var since: Date
    /// The exact command to run.
    public var command: String

    public init(since: Date, command: String) {
        self.since = since
        self.command = command
    }

    public static func command(label: String) -> String {
        "agent-balancer config set \(label) no-limit \(WindowName.fiveHour)"
    }

    /// The suggestion for `account` from its history `lines`, or nil.
    ///
    /// The rule: the account's first full reading is `span` or more before `now`, no line of the
    /// account carried a five-hour window, and `noLimit` does not already name it.
    ///
    /// - Only lines with the account's current key count, so a label removed and added again, or a
    ///   new sign-in that got a new key, starts its span over.
    /// - A window object counts as a five-hour window even when its percent is null: the plan
    ///   reported the window, so it is not one without it.
    /// - A line that carries a five-hour window ends the case wherever it sits, even when the
    ///   newest line has none: the plan changed, and the user decides, not a count.
    /// - Only a probe line with a weekly window is a full reading and can start the span. An
    ///   estimate line or a probe line with no windows says nothing about what the plan has.
    /// - A line dated after `now` is a clock error. The span starts at the oldest line, so such a
    ///   line never makes an account look old, and it still counts as proof of a five-hour window.
    /// - History keeps about `history.retentionDays` of lines (35 by default; a prune runs at
    ///   most once a day), so a short retention can keep the span under 7 days.
    public static func evaluate(
        account: Account, lines: [HistoryLine], now: Date
    ) -> FiveHourSuggestion? {
        guard ConfigValidator.isValidLabel(account.label),
            account.noLimit?.contains(WindowName.fiveHour) != true
        else { return nil }
        var first: Date?
        for line in lines where line.accountKey == account.accountKey {
            if line.fiveHour != nil { return nil }
            guard line.source == ReadingSource.probe, line.weekly != nil else { continue }
            if first.map({ line.at < $0 }) ?? true { first = line.at }
        }
        guard let first, now.timeIntervalSince(first) >= span else { return nil }
        return FiveHourSuggestion(since: first, command: command(label: account.label))
    }

    /// The suggestion for `account` from the bytes of its history file, with the same answer as
    /// `evaluate` over `ReadingHistory.parse(data).lines`.
    ///
    /// Most lines are skipped without decoding them: a line with no five-hour window and a time
    /// that is not before the span's first reading cannot change the answer. Any line that is
    /// not in the exact shape the writer produces is decoded in full, and the first line that
    /// carries a five-hour window ends the read.
    static func evaluate(account: Account, data: Data?, now: Date) -> FiveHourSuggestion? {
        var decoded = 0
        return evaluate(account: account, data: data, now: now, decoded: &decoded)
    }

    /// As above, and `decoded` counts the lines that were decoded in full.
    static func evaluate(
        account: Account, data: Data?, now: Date, decoded: inout Int
    ) -> FiveHourSuggestion? {
        guard ConfigValidator.isValidLabel(account.label),
            account.noLimit?.contains(WindowName.fiveHour) != true,
            let data, !data.isEmpty
        else { return nil }
        let decoder = EventLog.decoder()
        var first: Date?
        var firstRaw: [UInt8]?
        var count = 0
        defer { decoded = count }
        let found: Bool = data.withUnsafeBytes { whole in
            var start = 0
            while start <= whole.count {
                var end = start
                if let hit = memchr(whole.baseAddress! + start, 0x0A, whole.count - start) {
                    end = whole.baseAddress!.distance(to: UnsafeRawPointer(hit))
                } else {
                    end = whole.count
                }
                defer { start = end + 1 }
                guard end > start else { continue }
                let bytes = UnsafeRawBufferPointer(rebasing: whole[start..<end])
                let raw = canonicalTime(bytes)
                if let firstRaw, let raw, noFiveHourWindow(bytes),
                    !raw.lexicographicallyPrecedes(firstRaw)
                {
                    continue
                }
                count += 1
                guard
                    let line = try? BoundedJSON.decode(
                        HistoryLine.self, from: Data(String(decoding: bytes, as: UTF8.self).utf8),
                        using: decoder),
                    line.isSound, line.accountKey == account.accountKey
                else { continue }
                if line.fiveHour != nil { return false }
                guard line.source == ReadingSource.probe, line.weekly != nil else { continue }
                if first.map({ line.at < $0 }) ?? true {
                    first = line.at
                    firstRaw = raw
                }
            }
            return true
        }
        guard found, let first, now.timeIntervalSince(first) >= span else { return nil }
        return FiveHourSuggestion(since: first, command: command(label: account.label))
    }

    /// The 20 bytes of the line's `at` value when they are exactly `yyyy-MM-ddTHH:mm:ssZ`, the
    /// form that orders the same as time; nil otherwise.
    private static func canonicalTime(_ line: UnsafeRawBufferPointer) -> [UInt8]? {
        let marker: StaticString = "\"at\":\""
        guard let at = find(marker, in: line, from: 0) else { return nil }
        let begin = at + marker.utf8CodeUnitCount
        guard begin + 21 <= line.count, line[begin + 20] == 0x22 else { return nil }
        let value = Array(line[begin..<begin + 20])
        for (index, byte) in value.enumerated() {
            switch index {
            case 4, 7: if byte != 0x2D { return nil }
            case 10: if byte != 0x54 { return nil }
            case 13, 16: if byte != 0x3A { return nil }
            case 19: if byte != 0x5A { return nil }
            default: if byte < 0x30 || byte > 0x39 { return nil }
            }
        }
        return value
    }

    /// True when the line surely holds no five-hour window: the name does not occur, or occurs
    /// once as a key with a null value.
    private static func noFiveHourWindow(_ line: UnsafeRawBufferPointer) -> Bool {
        let name: StaticString = "fiveHour"
        guard let hit = find(name, in: line, from: 0) else { return true }
        guard find(name, in: line, from: hit + 1) == nil else { return false }
        let after: StaticString = "\":null"
        let tail = hit + name.utf8CodeUnitCount
        guard hit > 0, line[hit - 1] == 0x22, tail + after.utf8CodeUnitCount <= line.count
        else { return false }
        return memcmp(line.baseAddress! + tail, after.utf8Start, after.utf8CodeUnitCount) == 0
    }

    private static func find(
        _ needle: StaticString, in line: UnsafeRawBufferPointer, from: Int
    ) -> Int? {
        guard from < line.count,
            let hit = memmem(
                line.baseAddress! + from, line.count - from, needle.utf8Start,
                needle.utf8CodeUnitCount)
        else { return nil }
        return line.baseAddress!.distance(to: UnsafeRawPointer(hit))
    }

    /// Reads the account's history file and applies `evaluate`. A missing, unreadable or refused
    /// file gives nil, because the advice is optional. The `noLimit` check comes before any read,
    /// and the read stops at the first five-hour line.
    public static func load(
        account: Account, context: ToolContext, now: Date
    ) -> FiveHourSuggestion? {
        guard ConfigValidator.isValidLabel(account.label),
            account.noLimit?.contains(WindowName.fiveHour) != true
        else { return nil }
        let reader = NoFollowReader(root: context.dataRoot)
        guard
            let data = try? reader.read(
                folders: ReadingHistory.folders, name: ReadingHistory.fileName(account.label),
                limit: ReadingHistory.readLimit)
        else { return nil }
        return evaluate(account: account, data: data, now: now)
    }
}
