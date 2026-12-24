import Foundation
import Testing

@testable import Core

/// A seeded generator of valid but odd states, and the rules that must hold in every one. A
/// failure prints the seed, the rule and the smallest state the shrinker found. `RANDOM_STATES`
/// sets how many states each rule runs and `RANDOM_OFFSET` where the seeds start, so a long run
/// can be split into parts.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// One account with everything the rules feed to the deciding functions.
struct Slot: Sendable {
    var account: Account
    var reading: Reading?
    var auth: AuthObservation?
    var probe: ProbeObservation?
    var token: TokenInfo?
    var folder: FolderInfo?
    var sessions: [LiveSession] = []
    var excluded = false
    var rejected = false
    var checkFailure: String?
    var leases = 0
    var previous: CurrentEntry?
}

struct World: Sendable {
    var seed: UInt64
    var now: Date
    var zone: String
    var picker: PickerSettings
    var fable: FableSettings
    var slots: [Slot]
    var sessionsClean = true

    var config: Config {
        Config(accounts: slots.map(\.account), fable: fable, picker: picker)
    }

    var readings: [String: Reading] {
        var out: [String: Reading] = [:]
        for slot in slots { if let r = slot.reading { out[slot.account.label] = r } }
        return out
    }

    var observations: StatusObservations {
        var o = StatusObservations()
        for slot in slots {
            if let a = slot.auth { o.auth[slot.account.label] = a }
            if let p = slot.probe { o.probe[slot.account.label] = p }
        }
        return o
    }

    var previous: CurrentFile {
        var file = CurrentFile()
        for slot in slots { if let p = slot.previous { file.accounts[slot.account.label] = p } }
        return file
    }

    var snapshot: SessionsSnapshot {
        SessionsSnapshot(clean: sessionsClean, live: slots.flatMap(\.sessions))
    }

    func inputs() -> [PickInput] {
        slots.map {
            PickInput(
                account: $0.account, reading: $0.reading,
                skip: $0.excluded ? "excluded" : $0.rejected ? "login rejected" : nil,
                checkFailure: $0.checkFailure)
        }
    }

    var leaseCounts: [String: Int] {
        var out: [String: Int] = [:]
        for slot in slots where slot.leases > 0 { out[slot.account.label] = slot.leases }
        return out
    }

    func build(
        previous: CurrentFile? = nil, at date: Date? = nil, order: [Int]? = nil
    ) -> StatusBuild {
        let picked = order.map { o in o.map { slots[$0] } } ?? slots
        var cfg = config
        cfg.accounts = picked.map(\.account)
        var tokens: [String: TokenInfo] = [:]
        var folders: [String: FolderInfo] = [:]
        for slot in picked {
            if let t = slot.token { tokens[slot.account.label] = t }
            if let f = slot.folder { folders[slot.account.label] = f }
        }
        return StatusBuilder.build(
            config: cfg, readings: readings, previous: previous ?? self.previous,
            observations: observations, sessions: snapshot, tokens: tokens,
            launchExists: { _ in true }, now: date ?? now, folders: folders,
            settingsFile: statusFileShown)
    }

    /// The text that goes with a failure: only what the rule reads.
    var description: String {
        var lines = [
            "now \(now.timeIntervalSince1970) zone \(zone) picker \(picker.limitedAtPercent)/\(picker.minRoomPercent)/\(picker.maxReadingAgeMinutes)/\(picker.expectedRunPercent) fable.probe \(fable.probe)"
        ]
        for s in slots {
            let a = s.account
            var line =
                "  \(a.label) \(a.kind) \(a.role) engine \(a.engine ?? "-") ends \(a.endsAt ?? "-") soon \(a.endingSoon ?? false) noLimit \(a.noLimit ?? []) email \(a.email ?? "-")"
            if s.excluded { line += " EXCLUDED" }
            if s.rejected { line += " REJECTED" }
            if s.leases > 0 { line += " leases \(s.leases)" }
            if let r = s.reading {
                line += " | reading \(r.source) at \(r.readAt.timeIntervalSince(now))"
                for name in r.windows.keys.sorted() {
                    guard let w = r.windows[name] else { continue }
                    line +=
                        " \(name) \(w.usedPercent)% reset \(w.resetsAt.map { String($0.timeIntervalSince(now)) } ?? "nil") read \(w.readAt.timeIntervalSince(now))"
                }
                if let f = r.fable {
                    line += " fable \(f.source) \(f.usedPercent ?? -1)"
                }
            } else {
                line += " | no reading"
            }
            if let p = s.previous { line += " | previous \(p.state) \(p.code ?? "-")" }
            if let a = s.auth {
                line +=
                    " | auth \(a.error?.code.rawValue ?? "ok") ends \(a.loginExpiresAt.map { String($0.timeIntervalSince(now)) } ?? "-") at \(a.checkedAt.map { String($0.timeIntervalSince(now)) } ?? "-")"
            }
            if let t = s.token { line += " | token usable \(t.usable)" }
            if let f = s.folder { line += " | folder \(f.facts.verdict)" }
            if let e = s.probe?.error { line += " | probe \(e.code.rawValue)" }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}

enum Generator {
    static let zones = [
        "UTC", "America/Los_Angeles", "Pacific/Auckland", "Asia/Kolkata", "Pacific/Kiritimati",
        "America/St_Johns", "Europe/London", "Australia/Lord_Howe", "America/Havana",
        "Asia/Beirut", "America/Asuncion",
    ]
    static let percents: [Double] = [0, 0.1, 4.9, 5, 49.9, 50, 89.9, 90, 94.9, 95, 99.9, 100]

    static func world(seed: UInt64) -> World {
        var g = SplitMix(state: seed)
        let day = Double(Int.random(in: 0..<420, using: &g))
        let second = Double(Int.random(in: 0..<86_400, using: &g))
        let now = Date(timeIntervalSince1970: 1_798_000_000 + day * 86_400 + second)
        let zone = zones.randomElement(using: &g) ?? "UTC"
        var picker = PickerSettings()
        if Bool.random(using: &g) {
            picker.limitedAtPercent = [80, 90, 95, 99, 100].randomElement(using: &g) ?? 95
            picker.minRoomPercent = [0, 1, 5, 10].randomElement(using: &g) ?? 5
            picker.maxReadingAgeMinutes = [1, 15, 60].randomElement(using: &g) ?? 15
            picker.expectedRunPercent = [0, 5, 10].randomElement(using: &g) ?? 5
            picker.endingSoonAssumeDays = [1, 2, 5].randomElement(using: &g) ?? 2
        }
        var fable = FableSettings()
        fable.probe = Int.random(in: 0..<4, using: &g) > 0
        let count = Int.random(in: 0...8, using: &g)
        let mainAt =
            count > 0 && Int.random(in: 0..<3, using: &g) == 0
            ? Int.random(in: 0..<count, using: &g) : -1
        var slots: [Slot] = []
        for i in 0..<count {
            slots.append(slot(i, isMain: i == mainAt, now: now, zone: zone, using: &g))
        }
        var w = World(
            seed: seed, now: now, zone: zone, picker: picker, fable: fable, slots: slots)
        w.sessionsClean = Int.random(in: 0..<8, using: &g) > 0
        return w
    }

    static func slot(
        _ i: Int, isMain: Bool, now: Date, zone: String, using g: inout SplitMix
    ) -> Slot {
        // Only one account of Claude Code is the login account.
        let kind = (i == 0 ? Kind.all : Kind.addable).randomElement(using: &g) ?? Kind.login
        let label = "a\(i)"
        var email: String? = "u\(Int.random(in: 0..<6, using: &g))@example.com"
        if Int.random(in: 0..<6, using: &g) == 0 { email = nil }
        var account = Account(
            label: label, kind: kind, role: isMain ? Role.main : Role.pool, email: email,
            expectedPlanTier: "max_20x", accountKey: "key-\(label)")
        if isMain, Bool.random(using: &g) {
            account.reserve = Reserve(
                points: Bool.random(using: &g)
                    ? [ReservePoint(daysLeft: 5, maxUsedPercent: 60)]
                    : [
                        ReservePoint(daysLeft: 6, maxUsedPercent: 40),
                        ReservePoint(daysLeft: 1, maxUsedPercent: 95),
                    ],
                marginPercent: [0, 5, 10].randomElement(using: &g) ?? 5)
        }
        switch Int.random(in: 0..<8, using: &g) {
        case 0: account.endsAt = localDay(now, offset: -1, zone: zone)
        case 1: account.endsAt = localDay(now, offset: 0, zone: zone)
        case 2: account.endsAt = localDay(now, offset: 1, zone: zone)
        case 3:
            account.endsAt = localDay(now, offset: Int.random(in: 2..<60, using: &g), zone: zone)
        default: break
        }
        if Int.random(in: 0..<6, using: &g) == 0 { account.endingSoon = true }
        if Int.random(in: 0..<8, using: &g) == 0 { account.noLimit = [WindowName.fiveHour] }
        if Int.random(in: 0..<10, using: &g) == 0 {
            account.fable = AccountFable(allowLaunches: Bool.random(using: &g))
        }
        if Int.random(in: 0..<7, using: &g) == 0 { account.engine = Engine.codex }

        var s = Slot(account: account, reading: reading(now: now, using: &g))
        if s.reading != nil, account.engine != nil { s.reading?.engine = account.engine }
        s.excluded = Int.random(in: 0..<10, using: &g) == 0
        s.rejected = Int.random(in: 0..<12, using: &g) == 0
        if Int.random(in: 0..<10, using: &g) == 0 {
            s.checkFailure = Bool.random(using: &g) ? "" : "timed out"
        }
        if Int.random(in: 0..<4, using: &g) == 0 { s.leases = Int.random(in: 1...3, using: &g) }
        if kind == Kind.token {
            s.token = TokenInfo(
                usable: Int.random(in: 0..<5, using: &g) > 0,
                modified: now.addingTimeInterval(
                    -Double(Int.random(in: 0..<90, using: &g)) * 86_400))
        }
        if kind == Kind.folder {
            let verdict: FolderVerdict = Int.random(in: 0..<5, using: &g) == 0 ? .notLinked : .ok
            s.folder = FolderInfo(
                facts: FolderFacts(verdict: verdict, sharesSettings: Bool.random(using: &g)),
                display: "~/f/\(label)")
        }
        if Int.random(in: 0..<8, using: &g) == 0 {
            let code: StateCode =
                [.loginRejected, .checkFailed, .wrongAccount].randomElement(using: &g)
                ?? .checkFailed
            s.auth = AuthObservation(
                error: Issue(code, .error, "x"), planTier: "max_20x", loginExpiresAt: nil,
                signedIn: code != .loginRejected,
                checkedAt: now.addingTimeInterval(-Double(Int.random(in: 0..<600, using: &g))))
        } else if kind != Kind.token, Int.random(in: 0..<3, using: &g) > 0 {
            var ends: Date?
            if Int.random(in: 0..<3, using: &g) == 0 {
                ends = now.addingTimeInterval(Double(Int.random(in: -3..<20, using: &g)) * 86_400)
            }
            s.auth = AuthObservation(
                error: nil, planTier: "max_20x", loginExpiresAt: ends, signedIn: true,
                checkedAt: now.addingTimeInterval(-Double(Int.random(in: 0..<600, using: &g))))
        }
        if Int.random(in: 0..<10, using: &g) == 0 {
            s.probe = ProbeObservation(
                error: Issue(.checkFailed, .error, "probe failed"), accountKey: account.accountKey,
                failedAt: now.addingTimeInterval(-60))
        }
        if Int.random(in: 0..<4, using: &g) == 0 {
            var entry = CurrentEntry(
                accountKey: account.accountKey,
                state: ["ok", "limited", "error", "ended"].randomElement(using: &g) ?? "ok",
                code: nil,
                since: now.addingTimeInterval(-Double(Int.random(in: 0..<200_000, using: &g))),
                endedByPlan: false)
            if entry.state == "limited" {
                entry.limitedWindow = Bool.random(using: &g) ? "weekly" : "fiveHour"
                entry.limitedSince = entry.since
                entry.limitedUntil =
                    Bool.random(using: &g)
                    ? now.addingTimeInterval(Double(Int.random(in: -100_000..<400_000, using: &g)))
                    : nil
            }
            if entry.state == "error" { entry.code = "check_failed" }
            entry.lastReadingAt = s.reading?.readAt
            s.previous = entry
        }
        let sessionCount = Int.random(in: 0..<4, using: &g)
        for n in 0..<sessionCount {
            let ref = LaunchRef(label: label, leaseId: "l\(n)")
            s.sessions.append(
                LiveSession(
                    id: "s\(i)-\(n)", name: Bool.random(using: &g) ? "chat" : nil,
                    refs: Bool.random(using: &g) ? [ref] : [],
                    folderLabel: kind == Kind.folder && Bool.random(using: &g) ? label : nil))
        }
        return s
    }

    static func localDay(_ now: Date, offset: Int, zone: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
        let day = calendar.date(byAdding: .day, value: offset, to: now) ?? now
        let p = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", p.year ?? 2026, p.month ?? 1, p.day ?? 1)
    }

    static func offset(using g: inout SplitMix) -> Double? {
        switch Int.random(in: 0..<12, using: &g) {
        case 0: return nil
        case 1: return -1
        case 2: return -60
        case 3: return -3 * 86_400
        case 4: return 0
        case 5: return 1
        case 6: return 59
        case 7: return 60
        case 8: return Double(Int.random(in: 1..<300, using: &g)) * 60
        case 9: return Double(Int.random(in: 1..<8, using: &g)) * 86_400
        case 10: return Double(Int.random(in: 8..<120, using: &g)) * 86_400
        default: return Double(Int.random(in: 1..<5 * 3_600, using: &g))
        }
    }

    static func percent(using g: inout SplitMix) -> Double {
        if Bool.random(using: &g) { return percents.randomElement(using: &g) ?? 0 }
        return Reading.round1(Double.random(in: 0...100, using: &g))
    }

    static func window(now: Date, readAt: Date, using g: inout SplitMix) -> WindowReading {
        WindowReading(
            usedPercent: percent(using: &g),
            resetsAt: offset(using: &g).map { now.addingTimeInterval($0) }, readAt: readAt)
    }

    static func reading(now: Date, using g: inout SplitMix) -> Reading? {
        if Int.random(in: 0..<10, using: &g) == 0 { return nil }
        let ages: [Double] = [
            -30, 0, 30, 5 * 60, 14 * 60, 15 * 60, 16 * 60, 3_600, 3 * 3_600, 40 * 3_600,
        ]
        let age = ages.randomElement(using: &g) ?? 0
        let at = now.addingTimeInterval(-age)
        var windows: [String: WindowReading] = [:]
        if Int.random(in: 0..<12, using: &g) > 0 {
            var w = window(now: now, readAt: at, using: &g)
            if w.resetsAt == nil, Bool.random(using: &g) {
                w.resetsAt = now.addingTimeInterval(86_400)
            }
            windows[WindowName.sevenDay] = w
        }
        if Int.random(in: 0..<10, using: &g) > 2 {
            windows[WindowName.fiveHour] = window(now: now, readAt: at, using: &g)
        }
        if Int.random(in: 0..<10, using: &g) == 0 {
            windows["seven_day_opus"] = window(now: now, readAt: at, using: &g)
        }
        var reading = Reading(
            source: Int.random(in: 0..<8, using: &g) == 0
                ? ReadingSource.appServer : ReadingSource.probe,
            readAt: at, windows: windows)
        switch Int.random(in: 0..<5, using: &g) {
        case 0:
            reading.fable = FableReading(
                source: ReadingSource.probe, usedPercent: percent(using: &g),
                resetsAt: offset(using: &g).map { now.addingTimeInterval($0) },
                readAt: now.addingTimeInterval(-Double(Int.random(in: 0..<200_000, using: &g))),
                weeklyUsedPercentAtRead: percent(using: &g))
            reading.fableCheck = FableCheck.worked
        case 1:
            reading.fableCheck = [FableCheck.refused, FableCheck.failed].randomElement(using: &g)
        default: break
        }
        return reading
    }
}

/// A rule: the sentence of the documents it comes from, and the check. The check returns a
/// message when the rule breaks.
struct Rule: Sendable {
    var name: String
    var sentence: String
    /// A rule that costs far less than the others runs more states.
    var weight = 1.0
    var check: @Sendable (World) -> String?
}

enum Hunt {
    /// States for each rule in the committed suite: the debug build takes about 3 ms for one state
    /// of a rule, so the default keeps the whole suite near three seconds. `RANDOM_STATES=2000`
    /// runs the full count of the documents.
    static let defaultCount = 250

    static func count(for rule: Rule) -> Int {
        ProcessInfo.processInfo.environment["RANDOM_STATES"].flatMap { Int($0) }
            ?? Int(Double(defaultCount) * rule.weight)
    }
    static var offset: UInt64 {
        ProcessInfo.processInfo.environment["RANDOM_OFFSET"].flatMap { UInt64($0) } ?? 0
    }

    static func run(_ rule: Rule, sourceLocation: SourceLocation = #_sourceLocation) {
        for n in 0..<count(for: rule) {
            let seed = offset &+ UInt64(n) &+ 1
            let world = Generator.world(seed: seed)
            if evaluate(rule, world) != nil {
                let small = shrink(rule, world)
                let message = evaluate(rule, small) ?? "?"
                Issue.record(
                    "\(rule.name) broke at seed \(seed): \(rule.sentence)\n\(message)\n\(small.description)",
                    sourceLocation: sourceLocation)
                return
            }
        }
    }

    static func evaluate(_ rule: Rule, _ world: World) -> String? {
        let zone = TimeZone(identifier: world.zone)
        return LocalTime.$taskZone.withValue(zone) { rule.check(world) }
    }

    /// The smallest state that still breaks the rule: fewer accounts, then simpler ones.
    static func shrink(_ rule: Rule, _ start: World) -> World {
        var best = start
        var changed = true
        while changed {
            changed = false
            for candidate in simpler(best) where evaluate(rule, candidate) != nil {
                best = candidate
                changed = true
                break
            }
        }
        return best
    }

    static func simpler(_ w: World) -> [World] {
        var out: [World] = []
        for i in w.slots.indices {
            var c = w
            c.slots.remove(at: i)
            out.append(c)
        }
        for i in w.slots.indices {
            let s = w.slots[i]
            func with(_ edit: (inout Slot) -> Void) {
                var c = w
                edit(&c.slots[i])
                out.append(c)
            }
            if s.excluded { with { $0.excluded = false } }
            if s.rejected { with { $0.rejected = false } }
            if s.leases > 0 { with { $0.leases = 0 } }
            if s.checkFailure != nil { with { $0.checkFailure = nil } }
            if !s.sessions.isEmpty { with { $0.sessions = [] } }
            if s.previous != nil { with { $0.previous = nil } }
            if s.auth != nil { with { $0.auth = nil } }
            if s.probe != nil { with { $0.probe = nil } }
            if s.account.endsAt != nil { with { $0.account.endsAt = nil } }
            if s.account.endingSoon != nil { with { $0.account.endingSoon = nil } }
            if s.account.noLimit != nil { with { $0.account.noLimit = nil } }
            if s.account.reserve != nil { with { $0.account.reserve = nil } }
            if s.account.fable != nil { with { $0.account.fable = nil } }
            if s.account.engine != nil { with { $0.account.engine = nil } }
            if s.reading?.fable != nil { with { $0.reading?.fable = nil } }
            if s.reading?.fableCheck != nil { with { $0.reading?.fableCheck = nil } }
            if s.reading?.windows["seven_day_opus"] != nil {
                with { $0.reading?.windows["seven_day_opus"] = nil }
            }
            if s.reading != nil { with { $0.reading = nil } }
        }
        if w.picker != PickerSettings() {
            var c = w
            c.picker = PickerSettings()
            out.append(c)
        }
        return out
    }
}

@Suite struct RandomStateTests {
    // MARK: Helpers

    static func eligibleChoice(_ w: World, inputs: [PickInput]? = nil, model: PickModel = .other)
        -> PickDecision
    {
        Picker.decide(
            inputs: inputs ?? w.inputs(), config: w.config, model: model,
            openLeases: w.leaseCounts, now: w.now)
    }

    /// A limited row whose end has passed says so ("Limit reset ..., not read since"), so a pick
    /// may take it before the next reading.
    static func limitHasEnded(_ row: AccountStatus, _ now: Date) -> Bool {
        row.state == "limited" && (row.limited?.until.map { $0 <= now } ?? false)
    }

    // MARK: Rules

    /// Section 7.2 rule 1: a pick never takes an account that is excluded, ended, rejected, or
    /// has no fresh reading, and rules 2 to 4 keep it inside its limits.
    static let neverBlocked = Rule(
        name: "pick-never-blocked",
        sentence:
            "7.2 rule 1: a pick returns no account that is excluded, ended, rejected or without a fresh reading"
    ) { w in
        let d = eligibleChoice(w)
        guard let i = d.chosen else { return nil }
        let s = w.slots[i]
        let limited = Double(w.picker.limitedAtPercent)
        if s.excluded || s.rejected { return "picked a skipped account \(s.account.label)" }
        if let end = Picker.endsAtEnd(s.account.endsAt), w.now >= end {
            return "picked ended account \(s.account.label)"
        }
        guard let r = s.reading, let week = r.sevenDay else {
            return "picked \(s.account.label) with no weekly reading"
        }
        if !r.isFresh(now: w.now, maxAgeMinutes: w.picker.maxReadingAgeMinutes) {
            return "picked \(s.account.label) with a stale reading"
        }
        for name in WindowName.picker {
            if let reset = r.windows[name]?.resetsAt, reset <= w.now {
                return "picked \(s.account.label) whose \(name) reset"
            }
        }
        let bump = Double(s.leases * w.picker.expectedRunPercent)
        if week.usedPercent + bump >= limited && week.usedPercent >= limited {
            return "picked \(s.account.label) at its limit"
        }
        if let five = r.fiveHour, five.usedPercent >= limited {
            return "picked \(s.account.label) with the 5-hour window at its limit"
        }
        if s.account.role == Role.main {
            if r.source != ReadingSource.probe {
                return "picked main on a reading that is no probe"
            }
            if r.fiveHour == nil && s.account.noLimit?.contains(WindowName.fiveHour) != true {
                return "picked main with no 5-hour reading"
            }
        } else if limited - min(100, week.usedPercent + bump) < Double(w.picker.minRoomPercent) {
            return "picked \(s.account.label) with less room than the minimum"
        }
        return nil
    }

    /// 7.2 rule 5: the same state always gives the same answer.
    static let deterministic = Rule(
        name: "same-state-same-answer", sentence: "7.2 rule 5: the answer never flips between runs",
        weight: 0.6
    ) { w in
        let a = eligibleChoice(w)
        let b = eligibleChoice(w)
        if a != b { return "two decisions on one state differ" }
        let x = w.build()
        let y = w.build()
        if x.document != y.document { return "two status documents of one state differ" }
        if x.events != y.events { return "two event lists of one state differ" }
        return nil
    }

    /// 7.2 rule 5: ties go to the most room, then to config order; nothing else depends on order.
    static let orderOfAccounts = Rule(
        name: "order-does-not-change-the-winner",
        sentence: "7.2 rule 5: the order of the accounts only breaks a tie in rank and room"
    ) { w in
        guard w.slots.count > 1 else { return nil }
        var g = SplitMix(state: w.seed ^ 0xABCD)
        let order = Array(w.slots.indices).shuffled(using: &g)
        var other = w
        other.slots = order.map { w.slots[$0] }
        let a = eligibleChoice(w)
        let b = eligibleChoice(other)
        let eligibleA = Set(a.candidates.filter(\.eligible).map(\.label))
        let eligibleB = Set(b.candidates.filter(\.eligible).map(\.label))
        if eligibleA != eligibleB { return "the set of eligible accounts depends on the order" }
        for c in a.candidates {
            if b.candidates.first(where: { $0.label == c.label }) != c {
                return "the verdict on \(c.label) depends on the order"
            }
        }
        let winnerA = a.chosen.map { w.slots[$0].account.label }
        let winnerB = b.chosen.map { other.slots[$0].account.label }
        if winnerA == winnerB { return nil }
        guard let x = winnerA, let y = winnerB, let ra = a.rank, let rb = b.rank else {
            return "one order picks \(winnerA ?? "none"), the other \(winnerB ?? "none")"
        }
        if ra.fiveHourKnown != rb.fiveHourKnown || ra.expiryMinute != rb.expiryMinute {
            return "winners \(x) and \(y) differ in rank, not in a tie"
        }
        return nil
    }

    /// True when the only failed check of an account is its probe and its reading is young, with no
    /// window that has reset: a pick then asks nothing and takes the account.
    static func readingOutlastsProbe(
        _ entry: CurrentEntry?, of label: String, in w: World
    ) -> Bool {
        guard let entry, entry.authError == nil,
            entry.probeError?.code == StateCode.checkFailed.rawValue,
            let reading = w.readings[label]
        else { return false }
        return reading.isFresh(now: w.now, maxAgeMinutes: w.picker.maxReadingAgeMinutes)
            && !PickService.windowReset(reading, now: w.now)
    }

    /// 10.1: `next` names the account a pick would take, and an account a pick may take is not
    /// shown as blocked.
    static let nextAndRows = Rule(
        name: "next-launch-and-rows",
        sentence:
            "10.1: next names what a pick takes; an account a pick may take is not shown as limited, ended or in error, but for a failed probe check that a young reading outlasts"
    ) { w in
        let built = w.build()
        let rows = Dictionary(uniqueKeysWithValues: built.document.accounts.map { ($0.label, $0) })
        for choice in [built.document.next.all, built.document.next.fable] {
            guard let label = choice.label else { continue }
            guard let row = rows[label] else { return "next names \(label), which has no row" }
            if (row.state != "ok" || row.error != nil) && !Self.limitHasEnded(row, w.now)
                && !Self.readingOutlastsProbe(built.current.accounts[label], of: label, in: w)
            {
                return "next names \(label), whose row is \(row.state) \(row.error?.code ?? "")"
            }
        }
        // Each account judged alone: when a pick takes it, its row is not blocked.
        for slot in w.slots {
            guard let row = rows[slot.account.label] else {
                return "no row for \(slot.account.label)"
            }
            guard row.error == nil else { continue }
            var cfg = w.config
            cfg.accounts = [slot.account]
            let reading = slot.reading.map { StatusBuilder.forNext($0, now: w.now) }
            let d = Picker.decide(
                inputs: [PickInput(account: slot.account, reading: reading)], config: cfg,
                model: .other, openLeases: [:], now: w.now)
            if d.chosen != nil, row.state != "ok", !Self.limitHasEnded(row, w.now) {
                return "a pick may take \(slot.account.label) but its row is \(row.state)"
            }
        }
        return nil
    }

    /// 7.2 and 10.1: an account a pick refuses for its use is shown as limited or in error, an
    /// ended account is shown as ended, and next obeys the Fable and reserve rules.
    static let pickAndRowsAgree = Rule(
        name: "pick-refusals-are-shown",
        sentence:
            "7.2 and 10.1: a limit that refuses a pick shows on the row; next respects the Fable setting and the reserve line"
    ) { w in
        let built = w.build()
        let rows = Dictionary(uniqueKeysWithValues: built.document.accounts.map { ($0.label, $0) })
        for slot in w.slots {
            guard let row = rows[slot.account.label] else { return "no row" }
            let ended = Picker.endsAtEnd(slot.account.endsAt).map { w.now >= $0 } ?? false
            if ended && row.state != "ended" && row.error == nil {
                return "\(row.label) ended by its date but its row is \(row.state)"
            }
            if row.state == "ended" && !ended && row.error?.code != StateCode.accountEnded.rawValue
            {
                if slot.account.endingSoon != true {
                    return "\(row.label) row ended before its date"
                }
            }
            guard row.error == nil, row.state != "ended" else { continue }
            var cfg = w.config
            cfg.accounts = [slot.account]
            let d = Picker.decide(
                inputs: [PickInput(account: slot.account, reading: slot.reading)], config: cfg,
                model: .other, openLeases: [:], now: w.now)
            if let reason = d.candidates.first?.reason, reason.hasPrefix("Limited until"),
                row.state != "limited"
            {
                return "a pick says \"\(reason)\" but \(row.label) shows \(row.state)"
            }
        }
        let index = Dictionary(uniqueKeysWithValues: w.slots.map { ($0.account.label, $0.account) })
        if let label = built.document.next.fable.label, let account = index[label],
            !account.fableLaunchesAllowed
        {
            return "next names \(label) for Fable, whose Fable launches are off"
        }
        for label in [built.document.next.all.label, built.document.next.fable.label].compactMap({
            $0
        }) {
            if let reserve = rows[label]?.reserve, !reserve.launchAllowed {
                return "next names \(label) above its reserve line"
            }
        }
        return nil
    }

    /// 7.2 rule 5 and 10.1: the order of the accounts in config.json changes no row.
    static let configOrder = Rule(
        name: "config-order-changes-no-row",
        sentence:
            "10.1: a row is the same wherever its account stands in config.json, except which of two duplicates is named",
        weight: 0.6
    ) { w in
        guard w.slots.count > 1 else { return nil }
        var g = SplitMix(state: w.seed ^ 0x3131)
        let order = Array(w.slots.indices).shuffled(using: &g)
        let a = w.build()
        let b = w.build(order: order)
        let rowsA = Dictionary(uniqueKeysWithValues: a.document.accounts.map { ($0.label, $0) })
        for row in b.document.accounts {
            guard var base = rowsA[row.label] else { return "\(row.label) has no row" }
            var other = row
            let strip: (inout AccountStatus) -> Void = {
                // Which of several accounts is named as the duplicate follows the order.
                $0.error = $0.error.map {
                    $0.code == StateCode.duplicateLogin.rawValue
                        ? StatusIssue(code: $0.code, text: "") : $0
                }
                $0.warnings = $0.warnings.map {
                    $0.code == StateCode.possibleDuplicate.rawValue
                        || $0.code == StateCode.duplicateLogin.rawValue
                        ? StatusIssue(code: $0.code, text: "") : $0
                }
            }
            strip(&base)
            strip(&other)
            if base != other {
                return
                    "the row of \(row.label) depends on the order \(order) of config.json\n\(base)\n\(other)"
            }
        }
        let evA = Set(a.events.map { "\($0.label)|\($0.type)|\($0.code ?? "")|\($0.window ?? "")" })
        let evB = Set(b.events.map { "\($0.label)|\($0.type)|\($0.code ?? "")|\($0.window ?? "")" })
        if evA != evB { return "the events depend on the order: \(evA.symmetricDifference(evB))" }
        return nil
    }

    /// 7.2 rule 5: the account a pick takes ranks first, and taking one away that did not win
    /// never changes the winner.
    static let rankedFirst = Rule(
        name: "the-winner-ranks-first",
        sentence:
            "7.2 rule 5: the winner has a 5-hour reading first, then the soonest expiry to the minute; dropping a loser changes nothing"
    ) { w in
        let d = eligibleChoice(w)
        guard let win = d.chosen, let rank = d.rank else { return nil }
        let inputs = w.inputs()
        for (j, candidate) in d.candidates.enumerated() where candidate.eligible && j != win {
            let solo = Picker.decide(
                inputs: [inputs[j]], config: w.config, model: .other,
                openLeases: w.leaseCounts, now: w.now)
            guard let other = solo.rank else {
                return "\(candidate.label) is eligible but ranks nowhere"
            }
            if other.fiveHourKnown && !rank.fiveHourKnown {
                return
                    "\(w.slots[win].account.label) won without a 5-hour reading against \(candidate.label)"
            }
            if other.fiveHourKnown == rank.fiveHourKnown && other.expiryMinute < rank.expiryMinute {
                return "\(w.slots[win].account.label) won but \(candidate.label) expires sooner"
            }
        }
        // An exact copy of the winner ties on rank and room, so config order decides.
        var copy = inputs[win]
        copy.account.label = "copy"
        var leases = w.leaseCounts
        leases["copy"] = leases[w.slots[win].account.label]
        for before in [true, false] {
            var all = inputs
            all.insert(copy, at: before ? win : win + 1)
            let again = Picker.decide(
                inputs: all, config: w.config, model: .other, openLeases: leases, now: w.now)
            let label = again.chosen.map { all[$0].account.label }
            let expected = before ? "copy" : w.slots[win].account.label
            if label != expected {
                return
                    "a copy of the winner placed \(before ? "before" : "after") it gave \(label ?? "none"), expected \(expected): \(again.candidates.map { "\($0.label) \($0.eligible) \($0.reason)" }) rank \(String(describing: again.rank)) vs \(String(describing: d.rank))"
            }
        }
        for j in inputs.indices where j != win {
            var rest = inputs
            rest.remove(at: j)
            let again = Picker.decide(
                inputs: rest, config: w.config, model: .other, openLeases: w.leaseCounts, now: w.now
            )
            let label = again.chosen.map { rest[$0].account.label }
            if label != w.slots[win].account.label {
                return
                    "dropping \(w.slots[j].account.label) moved the winner from \(w.slots[win].account.label) to \(label ?? "none")"
            }
        }
        return nil
    }

    /// 7.1: a higher limit, less use or fewer leases never refuse an account a pick took.
    static let monotone = Rule(
        name: "more-room-never-refuses",
        sentence:
            "7.2 rules 2 to 4 and 7: a higher limitedAtPercent, less use or fewer leases never turn an eligible account away"
    ) { w in
        let base = eligibleChoice(w)
        let eligible = Set(base.candidates.filter(\.eligible).map(\.label))
        func eligibleAfter(_ edit: (inout World) -> Void) -> Set<String> {
            var other = w
            edit(&other)
            return Set(eligibleChoice(other).candidates.filter(\.eligible).map(\.label))
        }
        if w.picker.limitedAtPercent < 100 {
            let more = eligibleAfter { $0.picker.limitedAtPercent += 1 }
            if !eligible.isSubset(of: more) {
                return "a higher limitedAtPercent refused \(eligible.subtracting(more))"
            }
        }
        let fewer = eligibleAfter { for i in $0.slots.indices { $0.slots[i].leases = 0 } }
        if !eligible.isSubset(of: fewer) {
            return "no leases refused \(eligible.subtracting(fewer))"
        }
        let less = eligibleAfter {
            for i in $0.slots.indices {
                guard var r = $0.slots[i].reading else { continue }
                for name in WindowName.picker {
                    if var win = r.windows[name] {
                        win.usedPercent = max(0, win.usedPercent - 3)
                        r.windows[name] = win
                    }
                }
                $0.slots[i].reading = r
            }
        }
        if !eligible.isSubset(of: less) { return "less use refused \(eligible.subtracting(less))" }
        return nil
    }

    /// 7.2 rule 4: a Fable pick takes no account that a pick of an unplaced model would not, and
    /// that takes none that a pick of another model would not.
    static let models = Rule(
        name: "model-picks-nest",
        sentence:
            "7.2 rule 4: the accounts a Fable pick may take are among those of an unplaced model, and those among the accounts of another model"
    ) { w in
        func eligible(_ m: PickModel) -> Set<String> {
            Set(eligibleChoice(w, model: m).candidates.filter(\.eligible).map(\.label))
        }
        let fable = eligible(.fable)
        let unknown = eligible(.unknown)
        let other = eligible(.other)
        if !fable.isSubset(of: unknown) {
            return "Fable takes \(fable.subtracting(unknown)) that an unplaced model does not"
        }
        if !unknown.isSubset(of: other) {
            return
                "an unplaced model takes \(unknown.subtracting(other)) that another model does not"
        }
        for label in fable {
            if let slot = w.slots.first(where: { $0.account.label == label }),
                !slot.account.fableLaunchesAllowed
            {
                return "\(label) has Fable launches off but a Fable pick may take it"
            }
        }
        return nil
    }

    /// 6.3: the merge keeps every window of the reply, keeps use inside 0 to 100, and a reply
    /// merged twice gives what it gave once.
    static let mergeIsStable = Rule(
        name: "merge-is-stable",
        sentence:
            "6.3: a reply is merged once: the same reply again changes nothing, and no window of it is lost",
        weight: 4
    ) { w in
        for slot in w.slots {
            var g = SplitMix(
                state: w.seed ^ 0x9999
                    ^ UInt64(slot.account.label.utf8.reduce(0) { $0 &* 31 &+ UInt64($1) }))
            guard var reply = Generator.reading(now: w.now, using: &g), reply.sevenDay != nil else {
                continue
            }
            reply.readAt = w.now
            for (name, win) in reply.windows {
                var x = win
                x.readAt = w.now
                reply.windows[name] = x
            }
            let stored = slot.reading
            let once = ReadingMerge.merge(
                stored: stored, incoming: reply, fableSettings: w.fable, now: w.now)
            let twice = ReadingMerge.merge(
                stored: once, incoming: reply, fableSettings: w.fable, now: w.now)
            for name in reply.windows.keys where once.windows[name] == nil {
                return "\(slot.account.label) lost the window \(name) of the reply"
            }
            for (name, win) in once.windows {
                if !(0...100).contains(win.usedPercent) {
                    return "\(name) use \(win.usedPercent) is outside 0 to 100"
                }
            }
            if once.windows != twice.windows {
                let diff = once.windows.keys.sorted().filter {
                    once.windows[$0] != twice.windows[$0]
                }
                let d =
                    diff.first.map { n in
                        "\(n): once \(String(describing: once.windows[n])) twice \(String(describing: twice.windows[n])); stored \(String(describing: stored?.windows[n])); reply \(String(describing: reply.windows[n]))"
                    } ?? ""
                return "\(slot.account.label) the same reply twice changed \(diff): \(d)"
            }
        }
        return nil
    }

    /// 4A.3 and 10.1: an end date ends the account at the same moment for the pick, the status
    /// and the menu's day count.
    static let endDay = Rule(
        name: "end-day-agrees",
        sentence:
            "7.1: an account ends when its last local day is over, for the pick, the status row and the menu's day count"
    ) { w in
        let built = w.build()
        for (slot, row) in zip(w.slots, built.document.accounts) {
            guard let text = slot.account.endsAt else { continue }
            guard let end = Picker.endsAtEnd(text),
                let days = MenuFormat.daysUntil(text, now: w.now)
            else {
                return "\(text) is a valid day but gives no end"
            }
            let over = w.now >= end
            if over != (days < 0) {
                return
                    "\(slot.account.label) endsAt \(text): pick says ended \(over), menu counts \(days) days"
            }
            if over && row.state != "ended" && row.error == nil {
                return "\(slot.account.label) endsAt \(text) is over but its row is \(row.state)"
            }
            if !over && row.state == "ended" && slot.account.endingSoon != true {
                return "\(slot.account.label) endsAt \(text) has not passed but its row is ended"
            }
        }
        return nil
    }

    /// 10.1: the numbers of a row are those of its reading.
    static let rowNumbers = Rule(
        name: "row-numbers-are-the-reading",
        sentence: "10.1: the weekly, five-hour and age of a row are those of the stored reading"
    ) { w in
        let built = w.build()
        for (slot, row) in zip(w.slots, built.document.accounts) {
            guard let r = slot.reading else {
                if row.weekly != WindowStatus.none || row.fiveHour != nil || row.readingsAge != nil
                {
                    return "\(row.label) shows numbers with no reading"
                }
                continue
            }
            if let week = r.sevenDay {
                if row.weekly.usedPercent != Reading.round1(week.usedPercent)
                    || row.weekly.resetsAt != week.resetsAt
                {
                    return "\(row.label) weekly differs from its reading"
                }
            } else if row.weekly != WindowStatus.none {
                return "\(row.label) shows a weekly window its reading lacks"
            }
            if let five = r.fiveHour {
                if row.fiveHour?.usedPercent != Reading.round1(five.usedPercent)
                    || row.fiveHour?.resetsAt != five.resetsAt
                {
                    return "\(row.label) five hour differs from its reading"
                }
            } else if row.fiveHour != nil {
                return "\(row.label) shows a 5-hour window its reading lacks"
            }
            let age = max(0, Int(w.now.timeIntervalSince(r.readAt)))
            if row.readingsAge != age {
                return "\(row.label) age \(row.readingsAge ?? -1) not \(age)"
            }
        }
        return nil
    }

    /// 10.3: an event is never written twice.
    static let eventsOnce = Rule(
        name: "an-event-is-never-written-twice",
        sentence:
            "10.3: the same transition never gives two events, and a rebuild of the same state gives none",
        weight: 0.5
    ) { w in
        let first = w.build()
        var seen: [String] = []
        for e in first.events {
            let key = "\(e.label)|\(e.type)|\(e.code ?? "")|\(e.window ?? "")"
            if seen.contains(key) { return "one build wrote \(key) twice" }
            seen.append(key)
        }
        // A warning's event waits for a rebuild with no other event of its account, so the second
        // build may write that one and nothing else.
        let second = w.build(previous: first.current)
        if second.events.contains(where: { $0.type != EventType.loginExpiring }) {
            return
                "a rebuild of the same state wrote \(second.events.map(\.type)) for \(second.events.map(\.label))"
        }
        let third = w.build(previous: second.current, at: w.now)
        if !third.events.isEmpty {
            return
                "a third build of the same state wrote \(third.events.map(\.type)) for \(third.events.map(\.label))"
        }
        return nil
    }

    /// 6.3: within one window a single reading never lowers the stored use, and a reading that is
    /// older than the stored one never moves the window's reset time or its time.
    static let newerWins = Rule(
        name: "newer-reading-is-never-replaced-by-an-older-one",
        sentence:
            "6.3: an older reading never moves a stored window; a single lower reading never lowers it",
        weight: 8
    ) { w in
        for slot in w.slots {
            guard let stored = slot.reading, stored.readAt <= w.now else { continue }
            var g = SplitMix(
                state: w.seed ^ UInt64(slot.account.label.utf8.reduce(0) { $0 &* 31 &+ UInt64($1) })
            )
            for older in [true, false] {
                let gap = Double(Int.random(in: 1..<600, using: &g))
                let at = stored.readAt.addingTimeInterval(older ? -gap : gap)
                var incoming = Reading(source: stored.source, readAt: at)
                for (name, was) in stored.windows {
                    var win = WindowReading(
                        usedPercent: Generator.percent(using: &g), resetsAt: was.resetsAt,
                        readAt: at)
                    switch Int.random(in: 0..<4, using: &g) {
                    case 0: win.resetsAt = was.resetsAt?.addingTimeInterval(30)
                    case 1:
                        win.resetsAt = Generator.offset(using: &g).map {
                            w.now.addingTimeInterval($0)
                        }
                    default: break
                    }
                    incoming.windows[name] = win
                }
                if incoming.windows[WindowName.sevenDay] == nil { continue }
                let merged = ReadingMerge.merge(
                    stored: stored, incoming: incoming, fableSettings: w.fable, now: w.now)
                for (name, was) in stored.windows {
                    guard let new = incoming.windows[name], let after = merged.windows[name] else {
                        continue
                    }
                    let place =
                        "\(slot.account.label) \(name) stored \(was.usedPercent)% reset \(was.resetsAt.map { String($0.timeIntervalSince(w.now)) } ?? "nil") read \(was.readAt.timeIntervalSince(w.now)) lowerSince \(was.lowerSince.map { String($0.timeIntervalSince(w.now)) } ?? "nil"); \(older ? "older" : "newer") reply \(new.usedPercent)% reset \(new.resetsAt.map { String($0.timeIntervalSince(w.now)) } ?? "nil") read \(new.readAt.timeIntervalSince(w.now)) -> \(after.usedPercent)% reset \(after.resetsAt.map { String($0.timeIntervalSince(w.now)) } ?? "nil") read \(after.readAt.timeIntervalSince(w.now))"
                    let sameWindow = ReadingMerge.sameWindow(was.resetsAt, new.resetsAt)
                    // A window whose reset has passed is replaced by the next one, whatever its reply.
                    // A reset time past what the window allows is not trusted and gives way.
                    let trusted =
                        was.resetsAt.map {
                            $0 <= ResetBounds.storedCeiling(window: name, now: w.now)
                        } ?? true
                    if older, trusted, was.resetsAt.map({ $0 > w.now }) ?? true {
                        if !sameWindow, let reset = was.resetsAt, reset > w.now,
                            after.resetsAt != was.resetsAt
                        {
                            return "an older reply of another window moved the reset time: " + place
                        }
                    } else if trusted, sameWindow, new.usedPercent < was.usedPercent,
                        was.lowerSince == nil
                    {
                        if after.usedPercent != was.usedPercent {
                            return "one lower reply lowered the use: " + place
                        }
                    }
                }
            }
        }
        return nil
    }

    /// 11: no text shows a date in the past as a coming reset.
    static let noPastReset = Rule(
        name: "no-past-date-as-a-coming-reset",
        sentence: "11: a reset time that has passed is never shown as a coming reset"
    ) { w in
        let d = eligibleChoice(w)
        for (slot, c) in zip(w.slots, d.candidates) {
            guard let r = slot.reading else { continue }
            for text in [c.reason] {
                for (name, win) in r.windows where WindowName.picker.contains(name) {
                    guard let reset = win.resetsAt, reset <= w.now else { continue }
                    let shown = Picker.shortTime(reset)
                    for lead in ["Limited until ", "Resets ", "resets "]
                    where text.contains(lead + shown) {
                        // The same clock text may belong to a window a week ahead.
                        let other = r.windows.values.contains {
                            ($0.resetsAt ?? .distantPast) > w.now
                                && Picker.shortTime($0.resetsAt) == shown
                        }
                        if !other {
                            return "\(slot.account.label): \"\(text)\" names a reset in the past"
                        }
                    }
                }
            }
        }
        return menuTextsNamingAPastReset(w)
    }

    /// The reset line and the spoken words of each meter of the menu, against the reset times
    /// the status holds.
    static func menuTextsNamingAPastReset(_ w: World) -> String? {
        let built = w.build()
        guard let data = try? StatusDocument.encoder().encode(built.document),
            case .accounts(let accounts) = MenuBuilder.screen(
                MenuInputs(
                    configExists: true, configAccounts: w.slots.count, cliFound: true,
                    cliTried: ["/x/agent-balancer"], status: StatusSnapshot.parse(data),
                    now: w.now, backgroundMinutes: 60))
        else { return nil }
        for (row, status) in zip(accounts.rows, built.document.accounts) {
            guard case .meters(let meters) = row.body else { continue }
            let resets = [status.weekly.resetsAt, status.fiveHour?.resetsAt].compactMap { $0 }
            let ahead = resets.filter { $0 > w.now }
            let texts =
                [meters.resetText].compactMap { $0 }
                + [meters.fiveHour, meters.all, meters.fable].compactMap { $0?.accessibilityLabel }
            for reset in resets where reset <= w.now {
                let shown = [
                    MenuFormat.when(reset, now: w.now), MenuFormat.resetWhen(reset, now: w.now),
                ]
                // The same clock text may belong to a reset that is still ahead.
                let sameAhead = ahead.contains {
                    shown.contains(MenuFormat.when($0, now: w.now))
                        || shown.contains(MenuFormat.resetWhen($0, now: w.now))
                }
                if sameAhead { continue }
                for text in texts {
                    for time in shown where text.contains("esets " + time) {
                        return "\(row.label): \"\(text)\" names a reset in the past"
                    }
                }
            }
        }
        return nil
    }

    /// 8 and 10.1: the count of a row is the live sessions of the account, each counted once.
    static let sessionCounts = Rule(
        name: "session-counts",
        sentence:
            "10.1: the in-use count of a row is the number of live sessions that run on the account"
    ) { w in
        let built = w.build()
        let loginLabel = w.config.loginAccount?.label
        for (slot, row) in zip(w.slots, built.document.accounts) {
            if !w.sessionsClean {
                if !row.inUse.unknown {
                    return "\(row.label) shows a count from records it could not read"
                }
                continue
            }
            var expected = 0
            for session in w.slots.flatMap(\.sessions) {
                var labels = Set(session.refs.map(\.label))
                if let owner = session.folderLabel {
                    labels = [owner]
                } else if labels.isEmpty, let loginLabel {
                    labels = [loginLabel]
                }
                if labels.contains(slot.account.label) { expected += 1 }
            }
            if row.inUse.count != expected || row.inUse.sessions.count != expected {
                return "\(row.label) counts \(row.inUse.count ?? -1) sessions, expected \(expected)"
            }
        }
        return nil
    }

    /// The menu draws what the status holds: one row per account, and the same next launch.
    static let menuRows = Rule(
        name: "menu-shows-the-status",
        sentence: "11: the menu has one row for each account and names the account that next names",
        weight: 0.6
    ) { w in
        let built = w.build()
        guard let data = try? StatusDocument.encoder().encode(built.document) else {
            return "no encode"
        }
        let screen = MenuBuilder.screen(
            MenuInputs(
                configExists: true, configAccounts: w.slots.count, cliFound: true,
                cliTried: ["/x/agent-balancer"], status: StatusSnapshot.parse(data), now: w.now,
                backgroundMinutes: 60))
        if w.slots.isEmpty { return nil }
        guard case .accounts(let accounts) = screen else {
            return "no accounts screen for \(w.slots.count) accounts"
        }
        if accounts.rows.count != w.slots.count {
            return "\(accounts.rows.count) rows for \(w.slots.count) accounts"
        }
        for (row, status) in zip(accounts.rows, built.document.accounts) {
            if case .meters(let meters) = row.body, let used = status.weekly.usedPercent,
                meters.all.valueText != MenuFormat.percent(used) + " used"
            {
                return "\(row.label) menu shows \(meters.all.valueText) for \(used)"
            }
            let count = status.inUse.count ?? 0
            if (row.inUseText != nil) != (count > 0) {
                return
                    "\(row.label) menu in-use text \(row.inUseText ?? "none") for \(count) sessions"
            }
            if status.state == "limited", case .meters = row.body, row.notes.isEmpty {
                return "\(row.label) is limited with no note in the menu"
            }
            if status.state == "ok", row.notes.contains(where: { $0.style == .limit }) {
                return "\(row.label) is ok but the menu draws a limit"
            }
        }
        let names = Set(accounts.next?.rows.map(\.spoken) ?? [])
        for label in [built.document.next.all.label, built.document.next.fable.label].compactMap({
            $0
        }) {
            if !names.contains(where: { $0.contains(label) }) {
                return "the menu does not name \(label) as next"
            }
        }
        return nil
    }

    /// The state a rebuild leaves, fed to the next one a while later with new readings: the last
    /// limit event of a label says whether it is limited, no limit event repeats, and a row holds
    /// the fields its state needs.
    static let walk = Rule(
        name: "events-follow-the-state-over-many-rebuilds",
        sentence:
            "10.3: a label's last limit event says whether it is limited; no event repeats without a change between",
        weight: 0.3
    ) { w in
        var g = SplitMix(state: w.seed ^ 0x5151)
        var world = w
        var lastLimit: [String: String] = [:]
        var lastEvent: [String: EventDraft] = [:]
        // What the record already said before the first rebuild.
        for slot in w.slots {
            lastLimit[slot.account.label] =
                slot.previous?.state == "limited" ? "limited" : "cleared"
        }
        var story: [String] = []
        for step in 0..<6 {
            let built = world.build()
            for e in built.events {
                story.append(
                    "step \(step) \(e.label) \(e.type) \(e.window ?? "-") \(e.resetsAt.map { String($0.timeIntervalSince(world.now)) } ?? "-")"
                )
                if let last = lastEvent[e.label], last.type == e.type, last.window == e.window,
                    last.resetsAt == e.resetsAt, last.code == e.code,
                    e.type != EventType.loginExpiring, e.type != EventType.accountAdded
                {
                    return "\(e.label) wrote \(e.type) twice in a row\n"
                        + story.joined(separator: "\n")
                }
                lastEvent[e.label] = e
                if e.type == EventType.limited { lastLimit[e.label] = "limited" }
                if e.type == EventType.limitCleared { lastLimit[e.label] = "cleared" }
            }
            for row in built.document.accounts {
                if (row.state == "error")
                    != (row.error != nil && row.state != "ended" && row.state != "limited")
                    && row.state == "error"
                {
                    return "\(row.label) is error with no error"
                }
                if (row.state == "limited") != (row.limited != nil) {
                    return "\(row.label) state \(row.state) with limited \(row.limited != nil)"
                }
                if row.state == "error" || row.state == "ended" { continue }
                if (lastLimit[row.label] == "limited") != (row.state == "limited") {
                    return
                        "\(row.label) is \(row.state) at step \(step) but its last limit event is \(lastLimit[row.label] ?? "none")\n"
                        + story.joined(separator: "\n")
                }
            }
            // The next rebuild: a later or earlier clock, a new reading for some accounts.
            let jumps: [Double] = [
                -3_600, -61, 0, 1, 61, 600, 3_600, 86_400, 3 * 86_400, 9 * 86_400,
            ]
            let date = world.now.addingTimeInterval(jumps.randomElement(using: &g) ?? 0)
            var next = world
            next.now = date
            for i in next.slots.indices {
                next.slots[i].previous = built.current.accounts[next.slots[i].account.label]
                next.slots[i].auth = nil
                next.slots[i].probe = nil
                guard Int.random(in: 0..<3, using: &g) > 0 else { continue }
                guard var fresh = Generator.reading(now: date, using: &g), fresh.sevenDay != nil
                else { continue }
                fresh.readAt = date
                for (name, win) in fresh.windows {
                    var x = win
                    x.readAt = date
                    fresh.windows[name] = x
                }
                fresh.fable = nil
                fresh.fableCheck = nil
                let merged = ReadingMerge.merge(
                    stored: next.slots[i].reading, incoming: fresh, fableSettings: world.fable,
                    now: date)
                next.slots[i].reading = merged
                next.slots[i].probe = ProbeObservation(
                    error: nil, readAt: .at(merged.readAt),
                    accountKey: next.slots[i].account.accountKey)
            }
            world = next
        }
        return nil
    }

    /// Nothing traps when the clock jumps: every function takes any `now`.
    static let clockJump = Rule(
        name: "a-clock-that-jumps-traps-nothing",
        sentence: "6.3: any clock value gives an answer",
        weight: 0.5
    ) { w in
        var g = SplitMix(state: w.seed ^ 0x77)
        let jumps: [Double] = [
            -86_400 * 30, -7_200, -61, -1, 0, 1, 61, 7_200, 86_400 * 3, 86_400 * 90,
        ]
        var previous = w.build().current
        var date = w.now
        for _ in 0..<4 {
            date = date.addingTimeInterval(jumps.randomElement(using: &g) ?? 0)
            let built = w.build(previous: previous, at: date)
            previous = built.current
            _ = Self.eligibleChoice(
                {
                    var c = w
                    c.now = date
                    return c
                }())
        }
        return nil
    }

    // MARK: Tests

    @Test func pickNeverReturnsABlockedAccount() { Hunt.run(Self.neverBlocked) }
    @Test func theSameStateGivesTheSameAnswer() { Hunt.run(Self.deterministic) }
    @Test func theOrderOfAccountsOnlyBreaksTies() { Hunt.run(Self.orderOfAccounts) }
    @Test func nextLaunchAndRowsAgree() { Hunt.run(Self.nextAndRows) }
    @Test func pickRefusalsAreShown() { Hunt.run(Self.pickAndRowsAgree) }
    @Test func configOrderChangesNoRow() { Hunt.run(Self.configOrder) }
    @Test func theWinnerRanksFirst() { Hunt.run(Self.rankedFirst) }
    @Test func moreRoomNeverRefuses() { Hunt.run(Self.monotone) }
    @Test func modelPicksNest() { Hunt.run(Self.models) }
    @Test func mergeIsStable() { Hunt.run(Self.mergeIsStable) }
    @Test func endDayAgrees() { Hunt.run(Self.endDay) }
    @Test func rowNumbersAreTheReading() { Hunt.run(Self.rowNumbers) }
    @Test func anEventIsNeverWrittenTwice() { Hunt.run(Self.eventsOnce) }
    @Test func aNewerReadingIsNeverReplacedByAnOlderOne() { Hunt.run(Self.newerWins) }
    @Test func noPastDateShowsAsAComingReset() { Hunt.run(Self.noPastReset) }
    @Test func sessionCountsAreTheLiveSessions() { Hunt.run(Self.sessionCounts) }
    @Test func theMenuShowsTheStatus() { Hunt.run(Self.menuRows) }
    @Test func eventsFollowTheStateOverManyRebuilds() { Hunt.run(Self.walk) }
    @Test func aJumpingClockTrapsNothing() { Hunt.run(Self.clockJump) }
}
