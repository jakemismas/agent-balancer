import Foundation

/// A pool account whose readings show a plan with no 5-hour limit, decided from the stored
/// history each time it is needed. Nothing is written to `config.json`.
public struct NoLimitDetected: Equatable, Sendable {
    /// The time of the first reading the decision counts.
    public var since: Date

    public init(since: Date) { self.since = since }
}

/// The rule that reads a plan without a 5-hour limit from the history (docs/ARCHITECTURE.md
/// section 7.2). `pick` and `status` both call `detected`, so they never disagree.
public enum NoLimitDetection {
    /// The first counted reading is at least this old.
    public static let span: TimeInterval = 3 * 86_400
    /// At least this many full readings count.
    public static let minimumReadings = 12
    /// The weekly use rose by at least this many points over them.
    public static let minimumRise = 10.0
    /// Another account must have shown a 5-hour window in a full reading this recently.
    public static let witnessSpan: TimeInterval = 3 * 86_400
    /// A read of one history file goes back at most this many lines.
    static let lineLimit = 100_000

    /// What a read of the history tells so far, as lines come newest first.
    struct Tally {
        var times: [Date] = []
        var weeklies: [Double] = []
        /// The newest time of a line that carries a 5-hour window.
        var windowAt: Date?
        /// The window of that line, and whether the line records a refusal (state error).
        var window: HistoryWindow?
        var windowRefused = false

        mutating func add(at: Date, weekly: Double) {
            times.append(at)
            weeklies.append(weekly)
        }

        /// The readings newer than the last window, oldest first.
        var counted: [(at: Date, weekly: Double)] {
            zip(times, weeklies).filter { pair in windowAt.map { pair.0 > $0 } ?? true }
                .sorted { $0.0 < $1.0 }.map { (at: $0.0, weekly: $0.1) }
        }

        func holds(now: Date) -> NoLimitDetected? {
            let readings = counted
            guard readings.count >= NoLimitDetection.minimumReadings,
                let first = readings.first?.at,
                now.timeIntervalSince(first) >= NoLimitDetection.span
            else { return nil }
            // The sum of the rises from one reading to the next; a fall, as at a weekly reset,
            // takes nothing off.
            var rise = 0.0
            for (a, b) in zip(readings, readings.dropFirst()) where b.weekly > a.weekly {
                rise += b.weekly - a.weekly
            }
            // Readings hold one decimal, so the sum is compared in tenths: a true rise of 10.0 can
            // add up to 9.999999999999998.
            return (rise * 10).rounded() >= NoLimitDetection.minimumRise * 10
                ? NoLimitDetected(since: first) : nil
        }
    }

    /// The decision over `lines`, oldest first. The readings that count are the full ones (a probe
    /// line with a weekly window) of the account's key, at or after `from`, newer than its last
    /// line with a 5-hour window and not dated after `now`. A window object with an empty percent
    /// is a window.
    public static func evaluate(
        accountKey: String, lines: [HistoryLine], now: Date, from: Date? = nil
    ) -> NoLimitDetected? {
        var tally = Tally()
        for line in lines.reversed() {
            if step(line, accountKey: accountKey, now: now, from: from, tally: &tally) == .stop {
                break
            }
        }
        return tally.holds(now: now)
    }

    private enum Step { case next, stop }

    /// Feeds one line, newest first, into `tally`. A line before `from` ends the read, and so does
    /// a line that is not newer than the last window seen, unless it is another copy of that
    /// window: the readings before it count for nothing. The file's order is not trusted past
    /// that, since a rebuild can add a line for an old stored reading after newer ones.
    private static func step(
        _ line: HistoryLine, accountKey: String, now: Date, from: Date?, tally: inout Tally
    ) -> Step {
        guard line.accountKey == accountKey else { return .next }
        if let from, line.at < from { return .stop }
        // A refused sign-in dates a copy of the old window when the refusal was found. The same
        // window at an earlier time is the old one, so the count goes back to its time, once.
        if let windowAt = tally.windowAt, tally.windowRefused, line.at < windowAt,
            let window = line.fiveHour, window == tally.window
        {
            tally.windowAt = line.at
            tally.windowRefused = false
            return .next
        }
        if let windowAt = tally.windowAt, line.at <= windowAt {
            // A rebuild writes the old window line again after each note, dated at its read time.
            if line.at == windowAt && line.fiveHour != nil { return .next }
            return .stop
        }
        if line.fiveHour != nil {
            tally.windowAt = line.at
            tally.window = line.fiveHour
            tally.windowRefused = line.state == "error"
            return .next
        }
        guard line.source == ReadingSource.probe, let weekly = line.weekly?.usedPercent,
            line.at <= now
        else { return .next }
        tally.add(at: line.at, weekly: weekly)
        return .next
    }

    /// The decision over the bytes of a history file, read from the end backwards. A line that
    /// does not hold the account key is passed over without a decode, and the read goes back at
    /// most `lineLimit` lines. With `early`, the read stops as soon as the rule holds; the `since`
    /// of that answer is then the oldest reading seen, not the first of the whole stretch, and a
    /// window line dated later that stands earlier in the file is not met, so no caller that
    /// shows the answer to a person uses it. The rule is asked after the 12th reading and after
    /// each doubling of it, and once at the end, since each ask sorts the readings. `decoded`
    /// counts the lines decoded.
    static func evaluate(
        accountKey: String, data: Data?, now: Date, from: Date? = nil, early: Bool,
        decoded: inout Int, lineLimit: Int = NoLimitDetection.lineLimit
    ) -> NoLimitDetected? {
        var asked = 0
        return evaluate(
            accountKey: accountKey, data: data, now: now, from: from, early: early,
            decoded: &decoded, asked: &asked, lineLimit: lineLimit)
    }

    /// `evaluate` that also counts how many times the rule was asked (`asked`).
    static func evaluate(
        accountKey: String, data: Data?, now: Date, from: Date? = nil, early: Bool,
        decoded: inout Int, asked: inout Int, lineLimit: Int = NoLimitDetection.lineLimit
    ) -> NoLimitDetected? {
        guard let data, !data.isEmpty else { return nil }
        var tally = Tally()
        var count = 0
        var questions = 0
        var nextAsk = NoLimitDetection.minimumReadings
        defer {
            decoded = count
            asked = questions
        }
        func holds() -> NoLimitDetected? {
            questions += 1
            return tally.holds(now: now)
        }
        let needle = try? EventLog.encoder().encode(accountKey)
        ReadingHistory.walkBack(data, holding: needle, lineLimit: lineLimit) { line in
            count += 1
            guard let line else { return false }
            if step(line, accountKey: accountKey, now: now, from: from, tally: &tally) == .stop {
                return true
            }
            if early, tally.times.count >= nextAsk {
                if holds() != nil { return true }
                nextAsk = tally.times.count * 2
            }
            return false
        }
        return holds()
    }

    /// Whether another Claude account showed a 5-hour window in a full reading of the last
    /// `witnessSpan`, and its own last check did not fail: a window that is still the last thing
    /// it showed does not say what it shows now. A change in Claude Code's output takes the window
    /// from every account at once, so a lone account that lost it is not read as having no limit.
    /// With `notBefore`, the reading must also be that new: a window seen before the account's own
    /// first reading without one cannot tell a plan from a change of Claude Code's output, which
    /// takes the window from every account in the same pass.
    public static func hasWitness(
        readings: [Reading], now: Date, notBefore: Date = .distantPast
    ) -> Bool {
        readings.contains {
            $0.source == ReadingSource.probe && $0.sevenDay != nil && $0.fiveHour != nil
                && !$0.checkFailedAfterRead && $0.readAt <= now && $0.readAt >= notBefore
                && now.timeIntervalSince($0.readAt) <= witnessSpan
        }
    }

    /// What the tool decides for `account`, or nil. Only a pool account of Claude Code whose key
    /// is not set (`config set <label> no-limit auto`, the default) and whose stored `reading` has
    /// no 5-hour window can be detected. A missing or unreadable history file is not detected.
    /// `from` is the time of the account's last new sign-in, key or plan, from which lines count.
    public static func detected(
        account: Account, reading: Reading?, context: ToolContext, now: Date,
        from: @autoclosure () -> Date?, early: Bool = false
    ) -> NoLimitDetected? {
        guard account.role == Role.pool, account.resolvedEngine == Engine.claude,
            account.toolDecidesNoLimit, ConfigValidator.isValidLabel(account.label),
            let reading, reading.sevenDay != nil, reading.fiveHour == nil
        else { return nil }
        return fromFile(
            account: account, context: context, now: now, from: from(), early: early)
    }

    /// The read of the history file alone, for the guards that the caller already applied.
    static func fromFile(
        account: Account, context: ToolContext, now: Date, from: Date?, early: Bool
    ) -> NoLimitDetected? {
        var decoded = 0
        return fromFile(
            account: account, context: context, now: now, from: from, early: early,
            decoded: &decoded)
    }

    static func fromFile(
        account: Account, context: ToolContext, now: Date, from: Date?, early: Bool,
        decoded: inout Int
    ) -> NoLimitDetected? {
        let reader = NoFollowReader(root: context.dataRoot)
        func file(_ label: String) -> Data? {
            (try? reader.read(
                folders: ReadingHistory.folders, name: ReadingHistory.fileName(label),
                limit: ReadingHistory.readLimit))
        }
        let own = file(account.label)
        // A rename of a login account leaves its lines in the old label's file, so the lines of
        // its key in the other files join the read, as `history` joins them.
        let moved = account.kind == Kind.login ? movedLines(of: account, context: context) : []
        if moved.isEmpty {
            return evaluate(
                accountKey: account.accountKey, data: own, now: now, from: from, early: early,
                decoded: &decoded)
        }
        var mine: [HistoryLine] = []
        ReadingHistory.walkBack(
            own ?? Data(), holding: keyBytes(account.accountKey), lineLimit: lineLimit
        ) { line in
            if let line, line.accountKey == account.accountKey { mine.append(line) }
            return false
        }
        let lines = moved + mine.reversed()
        // Newest last; lines of one time keep the order of their files.
        let ordered = lines.enumerated().sorted {
            ($0.element.at, $0.offset) < ($1.element.at, $1.offset)
        }
        .map(\.element)
        decoded = ordered.count
        return evaluate(accountKey: account.accountKey, lines: ordered, now: now, from: from)
    }

    /// The newest line of `account`'s key, in its own file and, for a login account, in the files
    /// of other labels that a rename left behind.
    static func lastLine(of account: Account, context: ToolContext) -> HistoryLine? {
        var decoded = 0
        let own = try? ReadingHistory(context: context).lastLine(
            label: account.label, accountKey: account.accountKey, decoded: &decoded)
        guard account.kind == Kind.login,
            let moved = movedLines(of: account, context: context).max(by: { $0.at < $1.at })
        else { return own }
        guard let own else { return moved }
        return moved.at > own.at ? moved : own
    }

    private static func keyBytes(_ accountKey: String) -> Data? {
        try? EventLog.encoder().encode(accountKey)
    }

    /// The lines of `account`'s key in the history files of other labels, oldest first.
    private static func movedLines(of account: Account, context: ToolContext) -> [HistoryLine] {
        let reader = NoFollowReader(root: context.dataRoot)
        guard let needle = keyBytes(account.accountKey),
            let labels = try? ReadingHistory(context: context).labels()
        else { return [] }
        var found: [HistoryLine] = []
        for label in labels where label != account.label {
            guard
                let data = try? reader.read(
                    folders: ReadingHistory.folders, name: ReadingHistory.fileName(label),
                    limit: ReadingHistory.readLimit),
                data.range(of: needle) != nil
            else { continue }
            var mine: [HistoryLine] = []
            ReadingHistory.walkBack(data, holding: needle, lineLimit: lineLimit) { line in
                if let line, line.accountKey == account.accountKey { mine.append(line) }
                return false
            }
            found += mine.reversed()
        }
        return found
    }

    /// What a check hands to `ReadingStore.record` for a pool account whose key is not set, so a
    /// reply without the window it had can be told from a reply the tool cannot read.
    public struct Auto: Sendable {
        public var account: Account
        public var context: ToolContext
        /// The time from which the account's history counts (`storedFrom`).
        public var from: Date?
        /// The stored readings of the other Claude accounts of the config.
        public var witnesses: [Reading]
        /// `history.retentionDays`. With 0 the history is off and a note writes no line.
        public var retentionDays: Int

        public init(
            account: Account, context: ToolContext, from: Date?, witnesses: [Reading],
            retentionDays: Int = HistorySettings().retentionDays
        ) {
            self.retentionDays = retentionDays
            self.account = account
            self.context = context
            self.from = from
            self.witnesses = witnesses
        }
    }

    /// The value a check gives to `record` for `account`, or nil when the tool never decides it: a main account, an
    /// account of another engine, or one whose `noLimit` a person set.
    public static func auto(
        for account: Account, config: Config, store: ReadingStore, context: ToolContext
    ) -> Auto? {
        guard account.role == Role.pool, account.resolvedEngine == Engine.claude,
            account.toolDecidesNoLimit
        else { return nil }
        let others = config.accounts.filter {
            $0.label != account.label && $0.resolvedEngine == Engine.claude
        }
        return Auto(
            account: account, context: context,
            from: storedFrom(account: account, context: context),
            witnesses: others.compactMap { try? store.load(label: $0.label) },
            retentionDays: config.history.retentionDays)
    }

    /// Whether a reply without the window an account had may take the stored window away. It is
    /// noted in the history first, so the evidence builds up while the reply is refused. It then
    /// holds when the readings show no limit and another account still shows a window.
    static func takesWindowOff(_ incoming: Reading, auto: Auto, now: Date) -> Bool {
        note(incoming, auto: auto)
        guard
            let found = fromFile(
                account: auto.account, context: auto.context, now: now, from: auto.from,
                early: false)
        else { return false }
        return hasWitness(readings: auto.witnesses, now: now, notBefore: found.since)
    }

    /// Adds `incoming` to the account's history as a full reading without a window. The history
    /// lock is waited for a moment only: the note is evidence and the reply is refused anyway.
    static func note(_ incoming: Reading, auto: Auto) {
        guard auto.retentionDays > 0, incoming.source == ReadingSource.probe,
            let weekly = incoming.sevenDay
        else { return }
        let context = auto.context
        let writer = NoFollowWriter(root: context.dataRoot)
        guard
            let lock = try? writer.acquireLock(
                folders: Layout.locksFolders, name: StatusBuilder.lockName, wait: 2)
        else { return }
        defer { lock.release() }
        let history = ReadingHistory(context: context)
        let key = auto.account.accountKey
        var decoded = 0
        let last = try? history.lastLine(
            label: auto.account.label, accountKey: key, decoded: &decoded)
        if let last, abs(incoming.readAt.timeIntervalSince(last.at)) < ReadingHistory.minimumGap {
            return
        }
        let line = HistoryLine(
            accountKey: key, at: incoming.readAt, source: ReadingSource.probe, state: "ok",
            weekly: HistoryWindow(
                usedPercent: Reading.round1(weekly.usedPercent), resetsAt: weekly.resetsAt),
            fiveHour: nil, fable: nil)
        _ = try? history.append(line, label: auto.account.label)
    }

    /// The words of `config show` for the account's `no-limit`: which of the three holds and, for
    /// `auto`, what the tool decided.
    public static func summary(
        of account: Account, context: ToolContext, now: Date = Date()
    ) -> String {
        if let names = account.noLimit {
            return names.joined(separator: ", ") + " (set by you)"
        }
        if account.detectNoLimit == false {
            return "none (this plan has a 5-hour limit, the tool does not guess)"
        }
        guard account.role == Role.pool else {
            return "auto (a main account keeps its 5-hour guard)"
        }
        let reading = try? ReadingStore(context: context).load(label: account.label)
        if let reading, reading.fiveHour != nil {
            return reading.checkFailedAfterRead
                ? "auto (not detected: the stored reading holds a 5-hour window; the last check failed)"
                : "auto (not detected: the stored reading holds a 5-hour window)"
        }
        if let found = detected(
            account: account, reading: reading, context: context, now: now,
            from: storedFrom(account: account, context: context), early: false)
        {
            return "auto (detected: no 5-hour limit since \(LoginKind.shortDate(found.since)))"
        }
        return "auto (not detected)"
    }

    /// The time from which `account`'s history counts: the drop of its reading for a new sign-in,
    /// kept in `state/current.json`, or nil.
    public static func storedFrom(account: Account, context: ToolContext) -> Date? {
        PlanChange.lastCheck(of: account, context: context)?.adviceFrom
    }
}
