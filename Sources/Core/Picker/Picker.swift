import Foundation

/// The model a pick is for. Only the Fable rules depend on it (section 7.2 rule 4).
public enum PickModel: Equatable, Sendable {
    case fable
    case other
    /// No `--model`, or a name placed neither way: the session may start on a Fable model.
    case unknown

    /// Name parts of the model families that are not Fable.
    static let otherFamilies = ["opus", "sonnet", "haiku"]

    public static func parse(_ name: String?) -> PickModel {
        guard let name = name?.lowercased() else { return .unknown }
        if name.contains("fable") { return .fable }
        return otherFamilies.contains { name.contains($0) } ? .other : .unknown
    }

    /// `--model` only chooses the Fable rules and must match this shape.
    public static func isValidName(_ name: String) -> Bool {
        name.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._:\[\]-]{0,63}\z"#, options: .regularExpression)
            != nil
    }
}

/// One account as the picker sees it: the account, its reading after the refresh, and a reason to
/// skip it that the caller already settled (kind checks, ambient rule, exclusion).
public struct PickInput: Sendable {
    public var account: Account
    public var reading: Reading?
    public var skip: String?
    /// Set when this pick's check of the account failed: why, in the tool's own cut words, or an
    /// empty text when the cause has no fixed words.
    public var checkFailure: String?
    /// The oldest this account's reading may be, in minutes, for an engine whose readings a pick
    /// does not refresh; nil for the picker's own limit, which a Claude pick meets by refreshing.
    public var maxAgeMinutes: Int?
    /// Set when the stored readings show a pool account's plan has no 5-hour limit
    /// (`NoLimitDetection`). The 5-hour use then counts as known, as with the setting.
    public var noLimitDetected: NoLimitDetected?

    public init(
        account: Account, reading: Reading?, skip: String? = nil, checkFailure: String? = nil,
        maxAgeMinutes: Int? = nil, noLimitDetected: NoLimitDetected? = nil
    ) {
        self.noLimitDetected = noLimitDetected
        self.account = account
        self.reading = reading
        self.skip = skip
        self.checkFailure = checkFailure
        self.maxAgeMinutes = maxAgeMinutes
    }
}

/// What puts one eligible account ahead of another across engines: whether its 5-hour use is
/// known, then when its weekly window or its end date expires.
public struct PickRank: Equatable, Sendable {
    public var fiveHourKnown: Bool
    public var expiry: Date

    /// The expiry as a minute count, so two expiries inside one minute tie.
    public var expiryMinute: Double { (expiry.timeIntervalSince1970 / 60).rounded(.down) }
}

public struct PickDecision: Equatable, Sendable {
    /// Index into the inputs of the chosen account, or nil.
    public var chosen: Int?
    public var reason: String
    public var candidates: [CandidateResult]
    /// The rank of the chosen account; nil when none was chosen.
    public var rank: PickRank? = nil
    /// True when no account was refused for its use and a check of one failed, so the answer
    /// says that no account could be checked.
    public var unchecked = false
}

/// The pure picker of docs/ARCHITECTURE.md section 7.2: `(config, readings, now, model)` to a
/// decision. It reads no file and starts no process. Keep it free of I/O and the clock: `PickService`
/// does both, so the decision stays testable as a table.
public enum Picker {
    /// The most characters of a pick reason that any place shows: a refusal names every account.
    public static let reasonLimit = 2000

    private struct Eligible {
        var index: Int
        var expiry: Date
        var expiryFromReset: Bool
        /// The weekly reset time, nil when the reading has none; `expiry` then starts from the far
        /// future.
        var weeklyReset: Date?
        var room: Double
        var reason: String
        var fableNote: String?
        var fiveHourKnown: Bool
    }

    private static let fiveHourUnknown = "5-hour use unknown."
    /// The sentence that begins the answer when no account was refused for its use and the
    /// check of one failed.
    static let noneChecked = "No account could be checked."
    static let noClaudeAccount =
        "No account has room. No Claude Code account is configured. Use --engine or --task for the other engines."
    /// The answer for a registry that holds no account at all.
    static let noAccountConfigured =
        "No account is configured. Run `agent-balancer init`, or `agent-balancer add <label>`."
    private static let openPicksCount = "Open picks count; try again in a few minutes."

    /// The refusals of the accounts one after another, each ending in a period but the last, so
    /// no reason runs into the next account's name.
    static func sentences(_ texts: [String]) -> String {
        texts.enumerated().map { index, text in
            index < texts.count - 1 && !text.hasSuffix(".") ? text + "." : text
        }.joined(separator: " ")
    }

    /// "5 points for 1 open pick", the part of a use figure that comes from picks not yet ended.
    private static func openPicks(_ leases: Int, points: Double) -> String {
        String(format: "%.0f points for %ld open pick%@", points, leases, leases == 1 ? "" : "s")
    }

    /// The open-picks part of a refusal, only when the open picks tip it: the same comparison
    /// that refuses, made again with their points left out, would let the account through.
    private static func openPicksPart(_ leases: Int, points: Double, tipped: Bool) -> String? {
        leases > 0 && tipped ? openPicks(leases, points: points) : nil
    }

    private enum Verdict {
        /// Refused for its use or by a launch rule.
        case no(String)
        /// Left out for a reason that says nothing about its use: a skip, an end, or a reading
        /// that is missing or out of date.
        case skipped(String)
        case yes(Eligible)
    }

    /// `otherEngines` is true when the registry holds accounts of another engine that `config`, as
    /// the Claude flow sees it, leaves out.
    public static func decide(
        inputs: [PickInput], config: Config, model: PickModel, openLeases: [String: Int],
        now: Date, otherEngines: Bool = false
    ) -> PickDecision {
        var verdicts: [Verdict] = []
        for (index, input) in inputs.enumerated() {
            if let skip = input.skip {
                verdicts.append(.skipped(skip))
            } else {
                verdicts.append(
                    evaluate(
                        input, index: index, config: config, model: model,
                        leases: openLeases[input.account.label] ?? 0, now: now))
            }
        }
        let candidates = zip(inputs, verdicts).map { input, verdict -> CandidateResult in
            switch verdict {
            case .no(let reason), .skipped(let reason):
                return CandidateResult(label: input.account.label, eligible: false, reason: reason)
            case .yes(let e):
                return CandidateResult(label: input.account.label, eligible: true, reason: e.reason)
            }
        }
        let eligible = verdicts.compactMap { v -> Eligible? in
            if case .yes(let e) = v { return e }
            return nil
        }
        // 5-hour use known first, then soonest expiry (to the minute), most room, config order.
        let ranked = eligible.sorted { a, b in
            if a.fiveHourKnown != b.fiveHourKnown { return a.fiveHourKnown }
            let ma = (a.expiry.timeIntervalSince1970 / 60).rounded(.down)
            let mb = (b.expiry.timeIntervalSince1970 / 60).rounded(.down)
            if ma != mb { return ma < mb }
            if a.room != b.room { return a.room > b.room }
            return a.index < b.index
        }
        guard let best = ranked.first else {
            let detail = sentences(
                zip(inputs, candidates).map { "\(Display.safe($0.account.label)): \($1.reason)" })
            // A check that failed leaves the answer open, so it is no word on room.
            let refusedForUse = verdicts.contains {
                if case .no = $0 { return true }
                return false
            }
            let unchecked = !refusedForUse && inputs.contains { $0.checkFailure != nil }
            let head = unchecked ? noneChecked : "No account has room."
            var reason: String
            if !detail.isEmpty {
                reason = head + " " + detail
            } else if config.hasOtherEngine || otherEngines {
                reason = noClaudeAccount
            } else {
                reason = noAccountConfigured
            }
            if unchecked, inputs.contains(where: { $0.checkFailure == Messages.noFiveHourWhy }) {
                reason += (reason.hasSuffix(".") ? " " : ". ") + Messages.noFiveHourStep
            }
            return PickDecision(
                chosen: nil, reason: Display.safe(reason, limit: reasonLimit),
                candidates: candidates, unchecked: unchecked)
        }
        let head =
            best.expiryFromReset
            ? "Soonest weekly reset: resets \(shortTime(best.weeklyReset, now: now))."
            : "Soonest expiry: ends \(shortTime(best.expiry, now: now))."
        var reason = best.fableNote.map { head + " " + $0 } ?? head
        if !best.fiveHourKnown {
            reason += " " + fiveHourUnknown
        } else if ranked.contains(where: { !$0.fiveHourKnown }) {
            reason += " Accounts with no 5-hour reading go last."
        }
        return PickDecision(
            chosen: best.index, reason: reason, candidates: candidates,
            rank: PickRank(fiveHourKnown: best.fiveHourKnown, expiry: best.expiry))
    }

    // MARK: One account

    private static func evaluate(
        _ input: PickInput, index: Int, config: Config, model: PickModel, leases: Int, now: Date
    ) -> Verdict {
        let account = input.account
        let picker = config.picker
        if let ends = endsAtEnd(account.endsAt), now >= ends { return .skipped("Account ended.") }

        let maxAge = input.maxAgeMinutes ?? picker.maxReadingAgeMinutes
        guard let reading = input.reading, let weekly = reading.sevenDay else {
            return .skipped("no weekly reading")
        }
        let isMain = account.role == Role.main
        if isMain && reading.source != ReadingSource.probe {
            return .skipped("No probe reading, which the main account needs.")
        }
        for name in WindowName.picker {
            if let reset = reading.windows[name]?.resetsAt, reset <= now {
                // A pick of an engine that it does not refresh tried no refresh.
                if input.maxAgeMinutes != nil {
                    return .skipped(
                        "a window reset since the reading; run `agent-balancer refresh`")
                }
                return .skipped("window reset, refresh failed" + Self.because(input))
            }
        }
        guard reading.isFresh(now: now, maxAgeMinutes: maxAge) else {
            if input.maxAgeMinutes != nil { return .skipped(Self.tooOld(reading, now: now)) }
            return .skipped("stale reading, refresh failed" + Self.because(input))
        }

        let limitedAt = Double(picker.limitedAtPercent)
        let five = reading.fiveHour
        if weekly.usedPercent >= limitedAt {
            // Both windows full: the account is back only when the later one resets.
            var until = weekly.resetsAt
            if let five, five.usedPercent >= limitedAt, let fiveReset = five.resetsAt,
                let weeklyReset = until, fiveReset > weeklyReset
            {
                until = fiveReset
            }
            return .no("Limited until \(shortTime(until, now: now)).")
        }
        // A plan set or detected as having no 5-hour limit has no window to read; one in the
        // reading counts. A main account is never lifted by a detection.
        let fiveHourKnown =
            five != nil || account.noLimit?.contains(WindowName.fiveHour) == true
            || (!isMain && input.noLimitDetected != nil)
        if let five, five.usedPercent >= limitedAt {
            return .no("Limited until \(shortTime(five.resetsAt, now: now)).")
        }

        let bump = Double(leases * picker.expectedRunPercent)
        let used = min(100, weekly.usedPercent + bump)
        let fiveUsed = five.map { min(100, $0.usedPercent + bump) }
        let run = Double(picker.expectedRunPercent)

        var room: Double
        if isMain {
            let reserve = account.reserve ?? Reserve.standard
            let days = weekly.resetsAt.map { $0.timeIntervalSince(now) / 86_400 }
            let line = reserveLine(reserve, daysLeft: days)
            let margin = Double(reserve.marginPercent)
            if reserve.points.isEmpty || used + margin > line {
                let tipped = !reserve.points.isEmpty && weekly.usedPercent + margin <= line
                let part = Self.openPicksPart(leases, points: bump, tipped: tipped)
                return .no(
                    String(
                        format:
                            "Weekly use %@ is above the reserve line of %.1f%% minus a %ld point margin.",
                        part.map {
                            String(format: "%.1f%% plus %@ (%.1f%%)", weekly.usedPercent, $0, used)
                        } ?? String(format: "%.1f%%", tipped ? used : weekly.usedPercent),
                        line, reserve.marginPercent))
            }
            // Unknown 5-hour use could lock the user out until the reset, which nothing undoes.
            guard fiveHourKnown else {
                return .no("No 5-hour reading, which the main account needs.")
            }
            if let five, let fiveUsed, fiveUsed + run >= limitedAt {
                let part = Self.openPicksPart(
                    leases, points: bump, tipped: five.usedPercent + run < limitedAt)
                return .no(
                    part.map {
                        String(
                            format: "5-hour use %.1f%% plus %@ leaves no room for a run. %@",
                            five.usedPercent, $0, openPicksCount)
                    }
                        ?? String(
                            format: "5-hour use %.1f%% leaves no room for a run.", five.usedPercent)
                )
            }
            room = line - margin - used
        } else {
            let left = limitedAt - used
            if left < Double(picker.minRoomPercent) {
                let tipped = limitedAt - weekly.usedPercent >= Double(picker.minRoomPercent)
                let part = Self.openPicksPart(leases, points: bump, tipped: tipped)
                return .no(
                    String(
                        format: "Only %.1f%% of the week is left, and %ld%% is needed%@",
                        max(0, tipped ? left : limitedAt - weekly.usedPercent),
                        picker.minRoomPercent,
                        part.map {
                            String(
                                format: " (use %.1f%% plus %@). %@", weekly.usedPercent, $0,
                                openPicksCount)
                        } ?? "."))
            }
            if let five, let fiveUsed, fiveUsed >= limitedAt {
                let part = Self.openPicksPart(
                    leases, points: bump, tipped: five.usedPercent < limitedAt)
                return .no(
                    part.map {
                        String(
                            format: "5-hour use %.1f%% plus %@ leaves no room. %@",
                            five.usedPercent, $0, openPicksCount)
                    } ?? String(format: "5-hour use %.1f%% leaves no room.", five.usedPercent))
            }
            room = left
        }

        var fableNote: String?
        if model != .other {
            switch fableCheck(
                account: account, model: model, reading: reading, used: used, config: config,
                now: now)
            {
            case .no(let why): return .no(why)
            case .yes(let note): fableNote = note
            }
        }

        var expiry = weekly.resetsAt ?? .distantFuture
        var fromReset = true
        let assumed: Date? =
            account.endingSoon == true && account.endsAt == nil
            ? now.addingTimeInterval(Double(picker.endingSoonAssumeDays) * 86_400) : nil
        if let ends = endsAtEnd(account.endsAt), ends < expiry {
            expiry = ends
            fromReset = false
        }
        if let assumed, assumed < expiry {
            expiry = assumed
            fromReset = false
        }
        room = max(0, room)
        let note = fiveHourKnown ? "" : " " + fiveHourUnknown
        return .yes(
            Eligible(
                index: index, expiry: expiry, expiryFromReset: fromReset,
                weeklyReset: weekly.resetsAt, room: room,
                reason: "Resets \(shortTime(weekly.resetsAt, now: now))." + note,
                fableNote: fableNote,
                fiveHourKnown: fiveHourKnown))
    }

    private enum FableVerdict {
        case no(String)
        case yes(String)
    }

    /// Rule 4 and section 7.4, for a Fable model or one the tool cannot place.
    private static func fableCheck(
        account: Account, model: PickModel, reading: Reading, used: Double, config: Config,
        now: Date
    ) -> FableVerdict {
        if !account.fableLaunchesAllowed {
            let place = account.role == Role.main ? "the main account" : "this account"
            return .no(
                model == .fable
                    ? "Fable launches not allowed on \(place)."
                    : "Model unknown, and Fable launches not allowed on \(place).")
        }
        // Room needs a Fable reading that only a Fable pick's paid probe keeps fresh.
        if model == .unknown { return .yes("Model unknown, so Fable room not checked.") }
        let settings = config.fable
        // A plan that gives Fable only with usage credits stops a worker at a question that nobody
        // answers, so the estimate does not stand in for a reading that never came.
        if model == .fable, settings.probe, reading.fableCheck == FableCheck.refused {
            return .no(Messages.fableNoReading)
        }
        if settings.probe, let f = reading.fable, f.source == ReadingSource.probe,
            let fableUsed = f.usedPercent
        {
            let rawWeekly = reading.sevenDay?.usedPercent ?? used
            let rise = rawWeekly - (f.weeklyUsedPercentAtRead ?? rawWeekly)
            let old = f.readAt.map { now.timeIntervalSince($0) >= 86_400 } ?? true
            let reset = f.resetsAt.map { $0 <= now } ?? false
            if old || reset || rise >= Double(settings.recheckAfterWeeklyRisePercent) {
                return .no("Fable reading is stale, refresh failed.")
            }
            let left = 100 - fableUsed
            if fableUsed >= Double(config.picker.limitedAtPercent) {
                return .no("Fable limited until \(shortTime(f.resetsAt, now: now)).")
            }
            if left < Double(settings.minRoomPercentOfCap) {
                return .no(
                    String(
                        format: "Fable has %.0f%% of its cap left, and %ld%% is needed.",
                        max(0, left).rounded(.down), settings.minRoomPercentOfCap))
            }
            return .yes(String(format: "Fable at least %.0f%% of cap left.", left.rounded(.down)))
        }
        // No reading yet, or probing is off: only the guaranteed room counts.
        let cap = Double(settings.capPercentOfWeekly)
        let guaranteedWeek = max(0, cap - used)
        if guaranteedWeek < Double(config.picker.minRoomPercent) {
            return .no(
                "Fable room not readable and not guaranteed above \(settings.capPercentOfWeekly)% weekly use."
            )
        }
        let ofCap = (guaranteedWeek / cap * 100).rounded(.down)
        return .yes(String(format: "Fable room guaranteed at %.0f%% of cap.", ofCap))
    }

    // MARK: Helpers

    /// Why a reading of an engine that a pick does not refresh is left out: its age and the step.
    private static func tooOld(_ reading: Reading, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(reading.readAt) / 60)
        let age = minutes < 0 ? "dated ahead of the clock" : "\(minutes) minutes old"
        return "reading is \(age); run `agent-balancer refresh`"
    }

    /// The words that end a "refresh failed" reason: why the check of this pick failed, if known.
    private static func because(_ input: PickInput) -> String {
        input.checkFailure.flatMap { $0.isEmpty ? nil : ": " + $0 } ?? ""
    }

    /// The reserve line of section 7.2 rule 2: the configured value, linear between points, flat
    /// beyond the ends. With no known reset the lowest line of any point applies. No points
    /// means no launch: the picker refuses the main account whatever line this returns.
    static func reserveLine(_ reserve: Reserve, daysLeft: Double?) -> Double {
        let points = reserve.points.sorted { $0.daysLeft > $1.daysLeft }
        guard let first = points.first, let last = points.last else { return 0 }
        guard let d = daysLeft else {
            return Double(points.map(\.maxUsedPercent).min() ?? first.maxUsedPercent)
        }
        if d >= Double(first.daysLeft) { return Double(first.maxUsedPercent) }
        if d <= Double(last.daysLeft) { return Double(last.maxUsedPercent) }
        for (a, b) in zip(points, points.dropFirst()) {
            let hi = Double(a.daysLeft)
            let lo = Double(b.daysLeft)
            if d <= hi && d >= lo {
                if hi == lo { return Double(b.maxUsedPercent) }
                let t = (hi - d) / (hi - lo)
                return Double(a.maxUsedPercent)
                    + t * Double(b.maxUsedPercent - a.maxUsedPercent)
            }
        }
        return Double(last.maxUsedPercent)
    }

    /// An account's `endsAt` date is its last day: it ends when that local day is over, at the
    /// first moment of the next one, which is 01:00 where the clocks skip that midnight. The
    /// pick, the status and the menu's day count all end it here.
    static func endsAtEnd(_ text: String?) -> Date? {
        endsAtEnd(text, in: LocalTime.zone)
    }

    /// The same end in a zone the caller has already read.
    static func endsAtEnd(_ text: String?, in zone: TimeZone) -> Date? {
        guard let text, let day = CalendarDay.parts(text) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let noon = DateComponents(year: day.year, month: day.month, day: day.day, hour: 12)
        guard let last = calendar.date(from: noon) else { return nil }
        // Noon plus 24 hours is on the next day unless the clocks jump by 12 hours or more.
        return calendar.startOfDay(for: last.addingTimeInterval(86_400))
    }

    /// A time as a pick words it. With `now`, a moment seven days on reads as its date, as the
    /// status and the menu word it, since the weekday alone would read as today.
    static func shortTime(_ date: Date?, now: Date? = nil) -> String {
        guard let date else { return "an unknown time" }
        return MenuFormat.when(date, now: now)
    }
}
