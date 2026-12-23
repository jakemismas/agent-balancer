import Foundation
import Testing

@testable import Core

/// Days of real use in fast motion, in process. A made-up server holds the truth of two to six
/// accounts and answers through a stand-in for `claude`; a clock the test moves drives the real
/// services (PickService, Refresher, the status rebuild, upkeep, the lease and event files) in a
/// temporary home through the calls the commands use. The seed decides everything. A failure
/// prints the seed, the rule and the smallest plan the shrinker found. The normal run is a few
/// short seeds and stays under two seconds. `SIM_DAYS` sets the days of each seed, `SIM_SEEDS`
/// how many seeds run and `RANDOM_OFFSET` (shared with RandomStateTests) where they start, so a
/// long run can be split into parts. `SIM_NOSHRINK` skips the shrinker, `SIM_VERBOSE` prints the
/// counts of each seed and `SIM_OFF` names features to leave out.

/// What one seed may do. A shrunk plan turns features off, then cuts accounts and days.
struct SimPlan: Sendable {
    enum Feature: String, CaseIterable, Sendable {
        case bursts, flaky, sleeps, configChanges, signIns, fable, chats
    }
    var seed: UInt64
    var days: Double
    var accounts: Int
    var features: Set<Feature>

    static func make(seed: UInt64, days: Double) -> SimPlan {
        var g = SplitMix(state: seed &* 0x2545_F491)
        let count = Int.random(in: 2...6, using: &g)
        var features = Set(Feature.allCases)
        for name in (ProcessInfo.processInfo.environment["SIM_OFF"] ?? "").split(separator: ",") {
            if let f = Feature(rawValue: String(name)) { features.remove(f) }
        }
        return SimPlan(seed: seed, days: days, accounts: count, features: features)
    }

    var description: String {
        "seed \(seed) days \(days) accounts \(accounts) features \(features.map(\.rawValue).sorted())"
    }
}

/// The truth of one account on the made-up server.
struct Truth: Sendable {
    var fiveUsed = 0.0
    var fiveReset: Date?
    var weekUsed = 0.0
    var weekReset: Date
    var fableUsed = 0.0
    var plan = "max_20x"
    var email: String
    /// ok, reject, fail, late, hang
    var mode = "ok"
    var signedIn = true
    var otherAccount = false

    mutating func roll(to now: Date) {
        if let end = fiveReset, end <= now {
            fiveReset = nil
            fiveUsed = 0
        }
        while weekReset <= now {
            weekReset = weekReset.addingTimeInterval(7 * 86_400)
            weekUsed = 0
            fableUsed = 0
        }
    }

    /// A use of `points` of the 5-hour window, which begins at the first use after a reset.
    mutating func use(points: Double, fableShare: Double, at now: Date) {
        roll(to: now)
        if fiveReset == nil {
            let end = now.timeIntervalSince1970 + WindowName.fiveHourLength
            fiveReset = Date(timeIntervalSince1970: (end / 60).rounded(.down) * 60)
        }
        fiveUsed = min(100, fiveUsed + points)
        weekUsed = min(100, weekUsed + points * 0.09)
        fableUsed = min(100, fableUsed + points * fableShare)
    }
}

/// One chat a person or a launcher started: it uses the limits up until it ends.
struct SimChat: Sendable {
    var id: String
    var label: String
    var leaseId: String
    var model: String?
    var rate: Double
    var endsAt: Date
    var record: URL
}

/// A moved clock. The services read it through the closures they already take.
final class SimClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date) { current = start }
    var now: Date { lock.withLock { current } }
    func set(_ date: Date) { lock.withLock { current = date } }
}

/// The calls the stand-in answered, counted since the last look.
struct SimCalls: Sendable {
    var plain: [String: Int] = [:]
    var fable: [String: Int] = [:]
    var auth: [String: Int] = [:]
}

final class Sim: @unchecked Sendable {
    let plan: SimPlan
    let home: TestHome
    let clock: SimClock
    var g: SplitMix
    var truth: [String: Truth] = [:]
    var chats: [SimChat] = []
    var nextChat = 0
    var story: [String] = []
    var lastDoc: StatusDocument?
    var authSeen = ""
    var upkeepAt = Date.distantPast
    var lastEntries: [String: (state: String, code: String?)] = [:]
    var eventsSeen = 0
    var callCursor = 0
    var asleep = false
    /// The truth of each account at its last probe, by label.
    var probed: [String: (truth: Truth, at: Date)] = [:]
    var picksToday: [String: Int] = [:]
    var lastFailure: [String: Date] = [:]
    var modeUntil: [String: Date] = [:]
    var lastPickAt: Date?
    var rejectedKeys: Set<String> = []
    var roomGood: [String: [Int: Int]] = [:]
    var betterSkips: [String: [Int: Int]] = [:]
    var excused: [String: [Int: Int]] = [:]
    var pickCount: [Int: Int] = [:]
    var limitDays: Set<Int> = []
    var roomBad: [String: [Int: Int]] = [:]
    var picked: [(label: String, at: Date)] = []
    var context: ToolContext
    static let base = Date(timeIntervalSince1970: 1_798_502_400)

    init(plan: SimPlan) throws {
        self.plan = plan
        home = try TestHome()
        clock = SimClock(Self.base)
        g = SplitMix(state: plan.seed)
        context = ToolContext(home: home.home, ambient: [:])
        try install()
        try setUpAccounts()
    }

    var now: Date { clock.now }
    var simFolder: URL { home.home.appendingPathComponent(".ab-sim") }

    func note(_ text: String) {
        story.append("\(Int(now.timeIntervalSince(Self.base))) \(text)")
        if story.count > 40 { story.removeFirst() }
    }

    // MARK: Stand-in for claude

    static let script = """
        #!/bin/sh
        sim="$HOME/.ab-sim"
        log="$sim/calls.log"
        case "$1" in
          --version) echo "2.1.341 (Claude Code)"; exit 0 ;;
          --help) echo "Usage: claude [options] [command]"; exit 0 ;;
          auth)
            if [ "$2" = "login" ]; then exit 0; fi
            printf 'auth default\\n' >> "$log"
            if [ "$3" = "--text" ]; then exit 0; fi
            cat "$sim/default/auth.json"
            exit "$(cat "$sim/default/auth.exit")"
            ;;
          -p)
            model=""; settings=""; prev=""
            for a in "$@"; do
              if [ "$prev" = "--model" ]; then model="$a"; fi
              if [ "$prev" = "--settings" ]; then settings="$a"; fi
              prev="$a"
            done
            acct="default"
            if [ -n "$settings" ]; then acct="${settings##*/}"; acct="${acct%.json}"; fi
            printf 'probe %s %s\\n' "$acct" "$model" >> "$log"
            read -r mode < "$sim/$acct/mode"
            if [ "$mode" = "hang" ]; then exec sleep 30; fi
            if [ "$mode" = "late" ]; then sleep 0.15; fi
            if [ "$mode" = "fail" ]; then
              echo '{"type":"result","subtype":"error_during_execution","is_error":true,"result":"boom","api_error_status":503}'
              exit 1
            fi
            if [ "$mode" = "reject" ]; then
              echo '{"type":"result","subtype":"success","is_error":true,"result":"Invalid API key","api_error_status":401}'
              exit 1
            fi
            if [ "$model" = "fable" ]; then cat "$sim/$acct/fable.jsonl"; else cat "$sim/$acct/plain.jsonl"; fi
            exit 0
            ;;
        esac
        exit 2
        """

    func install() throws {
        let bin = home.home.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(
            at: bin, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = bin.appendingPathComponent("claude")
        try Self.script.write(to: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        try FileManager.default.createDirectory(at: simFolder, withIntermediateDirectories: true)
        try "".write(
            to: simFolder.appendingPathComponent("calls.log"), atomically: true, encoding: .utf8)
    }

    func put(_ text: String, _ account: String, _ name: String) {
        let dir = simFolder.appendingPathComponent(account)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? text.write(
            to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    /// The answers of every account as the server would give them at this moment.
    func publish() {
        let at = now
        for key in truth.keys.sorted() {
            var t = truth[key] ?? Truth(weekReset: at, email: "")
            t.roll(to: at)
            truth[key] = t
            put(t.mode, key, "mode")
            let five =
                t.fiveReset
                ?? Date(
                    timeIntervalSince1970: ((at.timeIntervalSince1970 + WindowName.fiveHourLength)
                        / 60).rounded(.down)
                        * 60)
            func windows(_ extra: String) -> String {
                let used5 = t.fiveReset == nil ? 0 : t.fiveUsed
                return """
                    {"type":"system","subtype":"init","apiKeySource":"none","cwd":"/tmp/probe","owner":"someone@example.com"}
                    {"type":"rate_limit_event","rate_limit_info":{"status":"allowed","unifiedWindows":{"five_hour":{"utilization":\(used5 / 100),"resetsAt":\(Int(five.timeIntervalSince1970))},"seven_day":{"utilization":\(t.weekUsed / 100),"resetsAt":\(Int(t.weekReset.timeIntervalSince1970))}\(extra)}}}
                    {"type":"assistant","message":{"content":[{"type":"text","text":"OK"}]}}
                    {"type":"result","subtype":"success","is_error":false,"result":"OK"}
                    """
            }
            put(windows(""), key, "plain.jsonl")
            put(
                windows(
                    ",\"\(WindowName.fable)\":{\"utilization\":\(t.fableUsed / 100),\"resetsAt\":\(Int(t.weekReset.timeIntervalSince1970))}"
                ), key, "fable.jsonl")
            if key == "default" {
                let ends = ISO8601DateFormatter().string(from: at.addingTimeInterval(400 * 86_400))
                let email = t.otherAccount ? "other@example.com" : t.email
                if t.signedIn {
                    put(
                        "{\"loggedIn\":true,\"email\":\"\(email)\",\"planTier\":\"\(t.plan)\",\"subscriptionType\":\"max\",\"loginExpiresAt\":\"\(ends)\"}",
                        key, "auth.json")
                    put("0", key, "auth.exit")
                } else {
                    put("{\"loggedIn\":false,\"authMethod\":\"none\"}", key, "auth.json")
                    put("1", key, "auth.exit")
                }
            }
        }
    }

    /// Counts the calls since the last look and charges each probe to its account.
    @discardableResult
    func ingestCalls() -> SimCalls {
        var calls = SimCalls()
        let text =
            (try? String(
                contentsOf: simFolder.appendingPathComponent("calls.log"), encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n").map(String.init)
        for line in lines.dropFirst(callCursor) {
            let w = line.split(separator: " ").map(String.init)
            guard w.count >= 2 else { continue }
            if w[0] == "auth" {
                calls.auth["default", default: 0] += 1
            } else if w[0] == "probe" {
                let key = w[1]
                let isFable = w.count > 2 && w[2] == "fable"
                if isFable {
                    calls.fable[key, default: 0] += 1
                } else {
                    calls.plain[key, default: 0] += 1
                }
                if let t = truth[key], ["fail", "reject", "hang"].contains(t.mode) {
                    lastFailure[key] = now
                    if t.mode == "reject" { rejectedKeys.insert(key) }
                } else if let t = truth[key], t.mode == "ok" || t.mode == "late" {
                    rejectedKeys.remove(key)
                }
                if var t = truth[key], t.mode != "fail", t.mode != "reject", t.mode != "hang" {
                    probed[key] = (t, now)
                    t.use(points: 0.05, fableShare: isFable ? 1 : 0, at: now)
                    truth[key] = t
                }
            }
        }
        callCursor = lines.count
        return calls
    }

    // MARK: Accounts

    var labelOfKey: [String: String] = [:]

    func truthKey(_ account: Account) -> String {
        account.kind == Kind.login ? "default" : account.label
    }

    func setUpAccounts() throws {
        let day = 86_400.0
        var accounts: [Account] = []
        let withMain = Bool.random(using: &g)
        for i in 0..<plan.accounts {
            let isMain = withMain && i == 0
            let label = isMain ? "home" : "t\(i)"
            var a = Account(
                label: label, kind: isMain ? Kind.login : Kind.token,
                role: Role.pool, email: isMain ? "main@example.com" : nil,
                expectedPlanTier: isMain ? "max_20x" : nil)
            if !isMain { a.tokenCreatedAt = ISO8601DateFormatter().string(from: Self.base) }
            if Int.random(in: 0..<6, using: &g) == 0 {
                let days = Int.random(in: 1...12, using: &g)
                a.endsAt = Generator.localDay(Self.base, offset: days, zone: "UTC")
            }
            if Int.random(in: 0..<8, using: &g) == 0 { a.endingSoon = true }
            accounts.append(a)
            let key = truthKey(a)
            let anchor = Self.base.addingTimeInterval(
                (Double(Int.random(in: 600..<Int(7 * day), using: &g)) / 60).rounded(.down) * 60)
            truth[key] = Truth(
                weekUsed: Double(Int.random(in: 0..<60, using: &g)), weekReset: anchor,
                email: a.email ?? "")
            if isMain { labelOfKey["default"] = label }
            if !isMain {
                labelOfKey[key] = label
                _ = try home.makeTokenFile(label: label, secret: Canaries.oauth())
            }
        }
        var config = Config(accounts: accounts)
        config.fable.probe = plan.features.contains(.fable) && Int.random(in: 0..<3, using: &g) > 0
        config.probe.timeoutSeconds = 2
        config.fable.probeTimeoutSeconds = 2
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        publish()
    }

    var config: Config {
        (try? ConfigStore(context: context).loadRequired().active) ?? Config()
    }

    // MARK: Time

    /// Moves the clock to `date`; chats keep using the limits unless the Mac sleeps.
    func advance(to date: Date, sleeping: Bool = false) {
        var t = now
        while t < date {
            let step = min(date.timeIntervalSince(t), 300)
            t = t.addingTimeInterval(step)
            if !sleeping {
                for chat in chats where chat.endsAt > t.addingTimeInterval(-step) {
                    let key = chat.label == labelOfKey["default"] ? "default" : chat.label
                    guard var tr = truth[key] else { continue }
                    // Fable use counts in the weekly meter, so it stays under twice the weekly rise (the cap is
                    // half of the week).
                    let fableShare = chat.model == "fable" ? 0.15 : 0
                    tr.use(points: chat.rate * step / 3_600, fableShare: fableShare, at: t)
                    truth[key] = tr
                }
            } else {
                for i in truth.keys { truth[i]?.roll(to: t) }
            }
            for chat in chats where chat.endsAt <= t { endChat(chat) }
        }
        clock.set(date)
        publish()
    }

    // MARK: Chats

    var sessionsFolder: URL {
        context.defaultClaudeFolder.appendingPathComponent("sessions", isDirectory: true)
    }

    func startChat(_ result: PickResult) {
        guard let label = result.label, let path = result.args?.last else { return }
        let file = URL(fileURLWithPath: path)
        let leaseId = file.deletingPathExtension().lastPathComponent
        try? FileManager.default.setAttributes(
            [.modificationDate: now], ofItemAtPath: file.path)
        nextChat += 1
        let id = "sim\(nextChat)"
        try? FileManager.default.createDirectory(
            at: sessionsFolder, withIntermediateDirectories: true)
        let record = sessionsFolder.appendingPathComponent("\(id).json")
        let body =
            "{\"sessionId\":\"\(id)\",\"pid\":\(getpid()),\"name\":\"chat\",\"settings\":\"\(file.path)\"}"
        try? body.write(to: record, atomically: true, encoding: .utf8)
        let rates = [1.0, 3, 6, 12, 25]
        let minutes = Double(Int.random(in: 5..<300, using: &g))
        chats.append(
            SimChat(
                id: id, label: label, leaseId: leaseId,
                model: result.model == "fable" ? "fable" : nil,
                rate: rates.randomElement(using: &g) ?? 3,
                endsAt: now.addingTimeInterval(minutes * 60), record: record))
        picked.append((label, now))
        picksToday[label, default: 0] += 1
    }

    func endChat(_ chat: SimChat) {
        try? FileManager.default.removeItem(at: chat.record)
        chats.removeAll { $0.id == chat.id }
        note("chat \(chat.id) on \(chat.label) ended")
    }

    // MARK: Calls the commands make

    /// What `pick` does: the real service, with the clock the test moves.
    func touch(_ r: PickResult) {
        guard !r.dryRun, let path = r.args?.last else { return }
        try? FileManager.default.setAttributes(
            [.modificationDate: now], ofItemAtPath: path)
    }

    /// A pick rebuilds the status with the real clock, which the test cannot move, so what that
    /// rebuild writes is put back and the test rebuilds with its own clock. What a pick records
    /// of a refused sign-in stays.
    func snapshotRebuild() -> [String: Data] {
        var saved: [String: Data] = [:]
        let state = context.dataRoot.appendingPathComponent("state")
        for name in ["current.json", "events.jsonl", "status.json"] {
            saved["state/" + name] = try? Data(contentsOf: state.appendingPathComponent(name))
        }
        let history = state.appendingPathComponent("history")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: history.path)) ?? [] {
            saved["state/history/" + name] = try? Data(
                contentsOf: history.appendingPathComponent(name))
        }
        return saved
    }

    func restoreRebuild(_ saved: [String: Data]) {
        let state = context.dataRoot.appendingPathComponent("state")
        var names = Set(saved.keys)
        let history = state.appendingPathComponent("history")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: history.path)) ?? [] {
            names.insert("state/history/" + name)
        }
        for name in names {
            let url = context.dataRoot.appendingPathComponent(name)
            if let data = saved[name] {
                try? data.write(to: url)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// What the sign-in of the default folder is on the server, as a pick or a refresh would read it.
    func authNow() -> String {
        truth["default"].map { "\($0.signedIn) \($0.otherAccount) \($0.plan)" } ?? ""
    }

    func pick(model: String? = nil, dry: Bool = false) throws -> PickResult {
        var service = PickService(context: context)
        let clock = self.clock
        service.clock = { clock.now }
        let saved = snapshotRebuild()
        defer { restoreRebuild(saved) }
        let r = try service.pick(PickRequest(model: model, caller: .launcher, dryRun: dry))
        touch(r)
        return r
    }

    /// What the hourly refresh of the menu runs: `refresh`, its sign-in checks, upkeep and the
    /// status rebuild.
    @discardableResult
    func refresh() throws -> StatusDocument? {
        let cfg = config
        let at = now
        let recorded = Upkeep.newestRecorded(context: context, labels: cfg.accounts.map(\.label))
        let probed = cfg.accounts.filter {
            $0.resolvedEngine == Engine.claude && !Refresher.hasEnded($0, now: at)
        }
        var rejected: [String: Date] = [:]
        for account in probed {
            if let when = StatusBuilder.probeRejection(context: context, account: account) {
                rejected[account.label] = when
            }
        }
        var refresher = Refresher(context: context, config: cfg)
        let clock = self.clock
        refresher.clock = { clock.now }
        refresher.recorded = recorded
        let results = refresher.refresh(accounts: probed, force: false, reprobe: rejected)
        var observations = StatusObservations()
        observations.add(results)
        let runner = ProviderSeam.make(context: context).runner
        for account in cfg.accounts where Kind.signInChecked.contains(account.kind) {
            guard results.first(where: { $0.label == account.label })?.failed != true,
                let handler = AccountKinds.handler(for: account.kind)
            else { continue }
            let check = handler.check(account: account, runner: runner, now: at)
            observations.auth[account.label] = AuthObservation(check, now: at)
        }
        // Upkeep ages files at the newest time the tool recorded, not at the clock.
        upkeepAt = Upkeep.judgedAt(now: at, recorded: recorded)
        Upkeep.runLocked(context: context, config: cfg, now: at, recorded: recorded)
        authSeen = authNow()
        return try StatusBuilder.rebuild(context: context, observations: observations, now: at)
    }

    /// What `status` does.
    func status() throws -> StatusDocument? {
        try StatusBuilder.rebuild(context: context, now: now)
    }
}

/// The rules, each with the sentence of the documents it comes from.
enum SimRules {
    static let all: [(name: String, sentence: String)] = [
        (
            "pick-within-limits",
            "7.2 rules 1 to 4: no pick names an account over its limit, except for the age of a reading (6.3) and the expected use of a run (7.2 rule 7)"
        ),
        (
            "pick-finds-room",
            "7.2 rule 6: a pick says that no account has room only when none has"
        ),
        (
            "status-next-pick-menu-agree",
            "10.1: next names what a pick takes at the same moment, the rows show what a pick refuses, and the menu draws the status"
        ),
        (
            "one-event-per-change",
            "10.3: each change of state gives one event with its own words, and no change gives none"
        ),
        (
            "shown-is-the-last-reading",
            "10.1 and 11: a row holds the percent and times of the last reading, and no past time shows as coming"
        ),
        (
            "checks-stay-inside-the-documents",
            "6.3: a refresh checks an account at most once, and picks at the same moment probe it at most once"
        ),
        (
            "ended-chats-leave-nothing",
            "4A.6 and 7.2 rule 7: once every chat has ended and leaseMinutes has passed, no lease counts and no launch file stays"
        ),
        (
            "files-parse-and-leave-no-temporaries",
            "13: every file the tool writes parses after every step and no temporary file stays"
        ),
        (
            "no-account-with-room-starves",
            "7.2 rule 5: an account with room that ranks first is not left unused for a day while another is driven to its limit"
        ),
    ]
}

/// One run of one plan: the first message of each rule that broke, and the counts.
struct SimOutcome: Sendable {
    var broke: [String: String] = [:]
    var brokeAt: [String: Double] = [:]
    var seen: [String: Int] = [:]
    var steps = 0
    var picks = 0
    var probes = 0
    var refreshes = 0
    var story: [String] = []
}

extension Sim {
    func violate(_ out: inout SimOutcome, _ rule: String, _ text: String) {
        if out.broke[rule] == nil {
            out.broke[rule] = text + "\n" + story.suffix(14).joined(separator: "\n")
            out.brokeAt[rule] = now.timeIntervalSince(Self.base)
        }
    }

    var leaseMinutes: Int { config.picker.leaseMinutes }

    func label(of key: String) -> String? {
        key == "default" ? labelOfKey["default"] : key
    }

    func accountFor(_ label: String) -> Account? {
        config.accounts.first { $0.label == label }
    }

    func truthNow(_ label: String) -> Truth? {
        guard let a = accountFor(label) else { return nil }
        var t = truth[truthKey(a)]
        t?.roll(to: now)
        return t
    }

    /// Percent of use an account may have gained since its reading, at the highest rate of chats.
    func slack(_ label: String) -> Double {
        let sum = chats.filter { $0.label == label }.reduce(0.0) { $0 + $1.rate }
        let age = Double(config.picker.maxReadingAgeMinutes) / 60
        return sum * age + 1
    }

    // MARK: Rule 1 and 2, after a pick

    func checkPick(_ r: PickResult, model: String?, _ out: inout SimOutcome) {
        let cfg = config
        let limit = Double(cfg.picker.limitedAtPercent)
        guard let label = r.label else {
            // Rule 2: some account with clear room that answers its checks.
            for a in cfg.accounts where a.role == Role.pool {
                if Refresher.hasEnded(a, now: now) { continue }
                guard let t = truthNow(a.label), t.mode == "ok" || t.mode == "late", t.signedIn,
                    !t.otherAccount, t.plan == "max_20x"
                else { continue }
                if a.endingSoon == true { continue }
                if let failed = lastFailure[truthKey(a)], now.timeIntervalSince(failed) < 600 {
                    continue
                }
                // Left out: a check that did not finish in time under load of the machine, which
                // the pick names as a failed refresh.
                if r.reason.contains("\(a.label): stale reading, refresh failed") {
                    out.seen["a pick passed an account over on a failed refresh", default: 0] += 1
                    continue
                }
                // A sign-in the server refused stays refused until a check reads it again.
                if rejectedKeys.contains(truthKey(a)) { continue }
                if model == "fable" || a.fable?.allowLaunches == false { continue }
                let leases =
                    (try? LeaseStore(context: context).current(
                        now: now, leaseMinutes: cfg.picker.leaseMinutes))?.filter {
                        $0.label == a.label
                    }
                    .count ?? 0
                let held = Double(cfg.picker.expectedRunPercent * (leases + 1))
                let need = limit - Double(cfg.picker.minRoomPercent) - held - slack(a.label) - 10
                let five = t.fiveReset == nil ? 0 : t.fiveUsed
                if five <= need, t.weekUsed <= need {
                    violate(
                        &out, "pick-finds-room",
                        "pick said none (\(r.reason)) but \(a.label) has room: 5h \(five) week \(t.weekUsed)"
                    )
                }
            }
            return
        }
        guard let a = accountFor(label), let t = truthNow(label) else { return }
        recordRanking(chosen: a, truth: t)
        if let end = Picker.endsAtEnd(a.endsAt), now >= end {
            violate(&out, "pick-within-limits", "picked ended account \(label)")
        }
        let leases =
            (try? LeaseStore(context: context).current(
                now: now, leaseMinutes: cfg.picker.leaseMinutes))?.filter { $0.label == label }
            .count
            ?? 1
        let allowed = slack(label) + Double(cfg.picker.expectedRunPercent) * Double(max(1, leases))
        let five = t.fiveReset == nil ? 0 : t.fiveUsed
        if five >= limit + allowed || t.weekUsed >= limit + allowed {
            violate(
                &out, "pick-within-limits",
                "picked \(label) at 5h \(five) week \(t.weekUsed) with limit \(limit) allowed \(allowed)"
            )
        }
        // The use at the last probe, when no window reset since.
        if let seen = probed[truthKey(a)],
            now.timeIntervalSince(seen.at) <= Double(cfg.picker.maxReadingAgeMinutes) * 60
        {
            let atRead = seen.truth
            let fiveOpen = (atRead.fiveReset ?? .distantPast) > now
            if (fiveOpen && atRead.fiveUsed >= limit)
                || (atRead.weekReset > now && atRead.weekUsed >= limit)
            {
                violate(
                    &out, "pick-within-limits",
                    "picked \(label) whose last probe read 5h \(atRead.fiveUsed) week \(atRead.weekUsed)"
                )
            }
        }
        if model == "fable", t.fableUsed >= 100 - Double(cfg.fable.minRoomPercentOfCap) + allowed {
            violate(&out, "pick-within-limits", "fable pick on \(label) at fable \(t.fableUsed)")
        }
    }
}

// MARK: Rules 3 to 9

extension Sim {
    func jsonLines(_ url: URL) -> Bool {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
        for line in text.split(separator: "\n") {
            guard let data = line.data(using: .utf8),
                (try? JSONSerialization.jsonObject(with: data)) != nil
            else { return false }
        }
        return true
    }

    /// Rule 8: every file parses and no temporary file stays.
    func checkFiles(_ out: inout SimOutcome) {
        guard
            let walker = FileManager.default.enumerator(
                at: context.dataRoot, includingPropertiesForKeys: [.isRegularFileKey])
        else { return }
        for case let url as URL in walker {
            let name = url.lastPathComponent
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            else { continue }
            let short = url.path.replacingOccurrences(of: context.dataRoot.path, with: "")
            if name.hasPrefix(".tmp-") {
                violate(
                    &out, "files-parse-and-leave-no-temporaries", "temporary file stays: \(short)")
            } else if name.hasSuffix(".json") {
                guard let data = try? Data(contentsOf: url),
                    (try? JSONSerialization.jsonObject(with: data)) != nil
                else {
                    violate(
                        &out, "files-parse-and-leave-no-temporaries", "does not parse: \(short)")
                    continue
                }
            } else if name.hasSuffix(".jsonl"), !jsonLines(url) {
                violate(
                    &out, "files-parse-and-leave-no-temporaries", "a line does not parse: \(short)")
            }
        }
    }

    /// The state and error code that `state/current.json` holds for each label.
    func storedEntries() -> [String: (state: String, code: String?)] {
        let reader = NoFollowReader(root: context.dataRoot)
        guard let data = try? reader.read(folders: Layout.stateFolders, name: "current.json"),
            let file = try? BoundedJSON.decode(
                CurrentFile.self, from: data, using: EventLog.decoder())
        else { return [:] }
        return file.accounts.mapValues { ($0.state, $0.code) }
    }

    /// Whether the last limit event of the label says that it is limited.
    func heldLimit(_ label: String, before events: ArraySlice<EventRecord>) -> Bool {
        events.last {
            $0.label == label && ($0.type == EventType.limited || $0.type == EventType.limitCleared)
        }?
        .type == EventType.limited
    }

    /// Rule 4, with the rows of the previous and the new status.
    func checkEvents(_ doc: StatusDocument, _ out: inout SimOutcome) {
        guard let parsed = try? EventLog(context: context).read() else {
            violate(&out, "files-parse-and-leave-no-temporaries", "events cannot be read")
            return
        }
        let all = parsed.events
        let fresh = Array(all.dropFirst(eventsSeen))
        eventsSeen = all.count
        let entries = storedEntries()
        defer {
            lastDoc = doc
            lastEntries = entries
        }
        for (a, b) in zip(all, all.dropFirst()) where b.seq <= a.seq || b.at < a.at {
            violate(
                &out, "one-event-per-change",
                "events out of order: \(a.seq) \(a.type) at \(a.at.timeIntervalSince(Self.base)) then \(b.seq) \(b.type) at \(b.at.timeIntervalSince(Self.base))"
            )
        }
        guard let prev = lastDoc else { return }
        let before = Dictionary(uniqueKeysWithValues: prev.accounts.map { ($0.label, $0) })
        let guarded: Set<String> = [
            EventType.limited, EventType.limitCleared, EventType.error, EventType.recovered,
        ]
        for row in doc.accounts {
            guard let was = before[row.label], was.accountKey == row.accountKey else { continue }
            let mine = fresh.filter { $0.label == row.label && guarded.contains($0.type) }
            let types = mine.map(\.type)
            let recent = all.filter { $0.label == row.label }.suffix(3).map {
                "\($0.type)/\($0.code ?? "-")"
            }
            let place =
                "\(row.label) \(was.state) -> \(row.state) code \(was.error?.code ?? "-") -> \(row.error?.code ?? "-") last events \(recent) new \(fresh.count) at \(Int(now.timeIntervalSince(Self.base)))"
            // A rejection that only a pick kept shows in the row at once; its event follows with
            // the next check, so the change is judged where the status records it.
            let from = lastEntries[row.label] ?? (was.state, was.error?.code)
            let to = entries[row.label] ?? (row.state, row.error?.code)
            switch (from.state, to.state) {
            case (let x, let y) where x == y:
                // Another error is news; the same state with the same words is not.
                let changed = x == "error" && from.code != to.code
                if !types.isEmpty, !(changed && types == [EventType.error]) {
                    violate(&out, "one-event-per-change", "\(place) gave \(types)")
                }
            case (_, "limited") where from.state == "ok" || from.state == "error":
                // An error keeps the limit the entry had, so the limit event came before it.
                let held =
                    from.state == "error" && heldLimit(row.label, before: all.dropLast(fresh.count))
                if types.filter({ $0 == EventType.limited }).count != (held ? 0 : 1) {
                    violate(&out, "one-event-per-change", "\(place) gave \(types)")
                } else if let e = mine.first(where: { $0.type == EventType.limited }),
                    e.window != row.limited?.window
                {
                    violate(
                        &out, "one-event-per-change",
                        "\(place) named the window \(e.window ?? "none"), the row says \(row.limited?.window ?? "none")"
                    )
                }
            case ("limited", "ok"):
                if types.filter({ $0 == EventType.limitCleared }).count != 1 {
                    violate(&out, "one-event-per-change", "\(place) gave \(types)")
                }
            case ("ok", "error"):
                if types.filter({ $0 == EventType.error }).count != 1 {
                    violate(&out, "one-event-per-change", "\(place) gave \(types)")
                }
            case ("error", "ok"):
                let held = heldLimit(row.label, before: all.dropLast(fresh.count))
                if types.filter({ $0 == EventType.recovered }).count != 1
                    || types.filter({ $0 == EventType.limitCleared }).count != (held ? 1 : 0)
                {
                    violate(&out, "one-event-per-change", "\(place) gave \(types)")
                }
            default: break
            }
            for e in mine where e.text.trimmingCharacters(in: .whitespaces).isEmpty {
                violate(&out, "one-event-per-change", "\(place): an event with no words")
            }
        }
    }

    /// Rule 5, against the stored reading and the truth at the probe.
    func checkShown(_ doc: StatusDocument, _ out: inout SimOutcome) {
        let store = ReadingStore(context: context)
        for row in doc.accounts {
            guard let reading = (try? store.load(label: row.label)) ?? nil else { continue }
            guard row.error == nil || row.state == "limited" else { continue }
            if let used = row.weekly.usedPercent, let week = reading.sevenDay {
                if used != week.usedPercent || row.weekly.resetsAt != week.resetsAt {
                    violate(
                        &out, "shown-is-the-last-reading",
                        "\(row.label) weekly shows \(used)% reset \(String(describing: row.weekly.resetsAt)), the reading holds \(week.usedPercent)% reset \(String(describing: week.resetsAt))"
                    )
                }
            }
            if let shown = row.fiveHour?.usedPercent, let five = reading.fiveHour,
                shown != five.usedPercent
            {
                violate(
                    &out, "shown-is-the-last-reading",
                    "\(row.label) 5-hour shows \(shown)%, the reading holds \(five.usedPercent)%")
            }
            // The data keeps the time of the last reading; the words the rows and the table use for
            // it must say that it has passed.
            if let until = row.limited?.until, row.state == "limited", until <= doc.generatedAt {
                let words = MenuFormat.limitEnd("then", until: until, now: doc.generatedAt)
                if !words.contains("not read since") {
                    violate(
                        &out, "shown-is-the-last-reading",
                        "\(row.label) says limited \(words), a time that has passed")
                }
            }
            // The reading holds what the server held at the probe that made it.
            if let seen = probed[
                truthKey(accountFor(row.label) ?? Account(label: "", kind: "", role: ""))],
                abs(reading.readAt.timeIntervalSince(seen.at)) < 1
            {
                let truthWeek = Reading.round1(seen.truth.weekUsed)
                if let week = reading.sevenDay, abs(week.usedPercent - truthWeek) > 0.11 {
                    violate(
                        &out, "shown-is-the-last-reading",
                        "\(row.label) reading holds week \(week.usedPercent), the server held \(truthWeek)"
                    )
                }
            }
        }
    }

    /// Rule 3, right after a rebuild: next, the rows, a pick at the same moment and the menu.
    func leasesCount() -> Int {
        let store = LeaseStore(context: context)
        let open = (try? store.current(now: now, leaseMinutes: leaseMinutes)) ?? []
        let readings = ReadingStore(context: context)
        return store.counted(open, reading: { (try? readings.load(label: $0)) ?? nil }).count
    }

    func checkAgree(_ doc: StatusDocument, _ out: inout SimOutcome) throws {
        // `next` is judged without leases (10.1), so it is compared where none count.
        let leased = leasesCount() > 0
        // A pick that probed changed the readings, so the status no longer shows what it judged on.
        // A pick reads the sign-in again, and the rebuild it makes is put back, so the status
        // shows the one the last refresh read.
        var probed = authNow() != authSeen
        for model in [nil, "fable"] as [String?] where !leased && !probed {
            _ = ingestCalls()
            let dry = try pick(model: model, dry: true)
            let calls = ingestCalls()
            if !calls.plain.isEmpty || !calls.fable.isEmpty {
                probed = true
                continue
            }
            let next = model == nil ? doc.next.all.label : doc.next.fable.label
            // Left out: an error row of a failed check that a pick's probe answered later; the
            // rebuild of that pick would clear it, and this test puts that rebuild back.
            if dry.label != next,
                let row = doc.accounts.first(where: { $0.label == dry.label }),
                row.error?.code == "check_failed"
            {
                out.seen["an error row is answered by a later probe", default: 0] += 1
            } else if dry.label != next {
                violate(
                    &out, "status-next-pick-menu-agree",
                    "next (\(model ?? "other")) names \(next ?? "none"), a pick takes \(dry.label ?? "none"): \(dry.reason)"
                )
            }
        }
        _ = ingestCalls()
        let asked = leased || probed ? nil : try? pick(dry: true)
        let late = ingestCalls()
        let candidates = late.plain.isEmpty && late.fable.isEmpty ? asked?.candidates ?? [] : []
        for cand in candidates {
            guard let row = doc.accounts.first(where: { $0.label == cand.label }) else { continue }
            if cand.reason.hasPrefix("Limited until"), row.state != "limited", row.state != "ended"
            {
                violate(
                    &out, "status-next-pick-menu-agree",
                    "a pick says \"\(cand.reason)\" but \(row.label) shows \(row.state)")
            }
        }
        _ = ingestCalls()
        guard let data = try? StatusDocument.encoder().encode(doc) else { return }
        let screen = MenuBuilder.screen(
            MenuInputs(
                configExists: true, configAccounts: doc.accounts.count, cliFound: true,
                cliTried: ["/x/agent-balancer"], status: StatusSnapshot.parse(data), now: now,
                backgroundMinutes: 60))
        guard case .accounts(let accounts) = screen else {
            violate(
                &out, "status-next-pick-menu-agree",
                "no accounts screen for \(doc.accounts.count) accounts")
            return
        }
        if accounts.rows.count != doc.accounts.count {
            violate(
                &out, "status-next-pick-menu-agree",
                "\(accounts.rows.count) rows for \(doc.accounts.count) accounts")
        }
        let names = Set(accounts.next?.rows.map(\.spoken) ?? [])
        for label in [doc.next.all.label, doc.next.fable.label].compactMap({ $0 })
        where !names.contains(where: { $0.contains(label) }) {
            violate(&out, "status-next-pick-menu-agree", "the menu does not name \(label) as next")
        }
    }

    /// Rule 7.
    func checkLeft(_ out: inout SimOutcome) {
        let span = Double(leaseMinutes) * 60
        let named = Set(chats.map(\.leaseId))
        let root = LaunchFiles.rootURL(context: context)
        if let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let url as URL in walker where url.pathExtension == "json" {
                let id = url.deletingPathExtension().lastPathComponent
                let age = upkeepAt.timeIntervalSince(
                    (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]
                        as? Date) ?? now)
                if !named.contains(id), age > span + 3_660 {
                    violate(
                        &out, "ended-chats-leave-nothing",
                        "launch file \(url.deletingLastPathComponent().lastPathComponent)/\(id) is \(Int(age)) s old with no chat and no lease"
                    )
                }
            }
        }
        if chats.isEmpty, let last = lastPickAt, now.timeIntervalSince(last) > span {
            let store = LeaseStore(context: context)
            let open = (try? store.current(now: now, leaseMinutes: leaseMinutes)) ?? []
            let readings = ReadingStore(context: context)
            if !open.isEmpty {
                violate(
                    &out, "ended-chats-leave-nothing",
                    "\(open.count) lease(s) still open with every chat ended: \(open.map(\.label))")
            }
            // An ended lease counts until its account has a newer reading (7.2 rule 7), so only a
            // lease that counts beside such a reading is wrong.
            let counted = store.counted(open, reading: { (try? readings.load(label: $0)) ?? nil })
            for lease in counted.dropFirst(open.count) {
                if let reading = (try? readings.load(label: lease.label)) ?? nil,
                    reading.readAt > lease.at
                {
                    violate(
                        &out, "ended-chats-leave-nothing",
                        "the lease of \(lease.label) counts although a newer reading exists")
                }
            }
        }
    }
}

// MARK: The driver

final class BurstBox: @unchecked Sendable {
    private let lock = NSLock()
    private var found: [PickResult] = []
    private var error: Error?
    func add(_ r: PickResult) { lock.withLock { found.append(r) } }
    func fail(_ e: Error) {
        lock.withLock {
            if (e as? ToolError)?.message.hasPrefix("pick busy") == true {
                busy += 1
            } else {
                error = e
            }
        }
    }
    private var busy = 0
    var busyCount: Int { lock.withLock { busy } }
    var results: [PickResult] { lock.withLock { found } }
    var failure: Error? { lock.withLock { error } }
}

enum SimHunt {
    static let defaultDays = 0.08
    static let defaultSeeds = 1

    static var days: Double {
        ProcessInfo.processInfo.environment["SIM_DAYS"].flatMap { Double($0) } ?? defaultDays
    }
    static var seeds: Int {
        ProcessInfo.processInfo.environment["SIM_SEEDS"].flatMap { Int($0) } ?? defaultSeeds
    }
}

extension Sim {
    /// Runs the plan to its end and returns what broke.
    func drive() throws -> SimOutcome {
        var out = SimOutcome()
        let end = Self.base.addingTimeInterval(plan.days * 86_400)
        var nextRefresh = now
        var bursts = 0
        func afterRebuild(_ doc: StatusDocument?) throws {
            guard let doc else { return }
            checkEvents(doc, &out)
            checkShown(doc, &out)
        }
        while now < end {
            out.steps += 1
            restoreModes()
            // The hourly refresh of the menu, when the Mac is awake.
            if now >= nextRefresh {
                _ = ingestCalls()
                let busyBefore = picked.count
                let doc = try refresh()
                let calls = ingestCalls()
                out.refreshes += 1
                out.probes += calls.plain.values.reduce(0, +) + calls.fable.values.reduce(0, +)
                note(
                    "refresh plain \(calls.plain.sorted { $0.key < $1.key }) fable \(calls.fable.keys.sorted())"
                )
                for (key, n) in calls.plain where n > 1 {
                    violate(
                        &out, "checks-stay-inside-the-documents",
                        "one refresh probed \(key) \(n) times")
                }
                for (key, n) in calls.fable where n > 1 {
                    violate(
                        &out, "checks-stay-inside-the-documents",
                        "one refresh made \(n) Fable probes of \(key)")
                }
                _ = busyBefore
                try afterRebuild(doc)
                if let doc {
                    try checkAgree(doc, &out)
                    checkLeft(&out)
                    checkFiles(&out)
                }
                nextRefresh = now.addingTimeInterval(3_600)
                restoreModes()
            }
            // The next moment something happens.
            let gaps: [Double] = [60, 180, 600, 900, 1_800, 3_600]
            var gap = gaps.randomElement(using: &g) ?? 300
            var sleeping = false
            if plan.features.contains(.sleeps), Int.random(in: 0..<60, using: &g) == 0 {
                gap = Double(Int.random(in: 2...12, using: &g)) * 3_600
                sleeping = true
            }
            var target = now.addingTimeInterval(gap)
            if !sleeping, nextRefresh < target { target = nextRefresh }
            advance(to: min(target, end.addingTimeInterval(3_600)), sleeping: sleeping)
            if sleeping {
                note("the Mac slept \(Int(gap / 3_600)) h")
                continue
            }
            if now >= nextRefresh { continue }
            restoreModes()
            sampleRoom()
            // One action.
            let roll = Int.random(in: 0..<100, using: &g)
            switch roll {
            case 0..<48:
                let model: String? =
                    plan.features.contains(.fable) && Int.random(in: 0..<4, using: &g) == 0
                    ? "fable" : nil
                _ = ingestCalls()
                guard let r = try Sim.orBusy({ try pick(model: model) }) else {
                    out.seen["pick busy", default: 0] += 1
                    continue
                }
                _ = ingestCalls()
                out.picks += 1
                lastPickAt = now
                note("pick \(model ?? "-") -> \(r.label ?? "none")")
                checkPick(r, model: model, &out)
                if plan.features.contains(.chats), r.label != nil,
                    Int.random(in: 0..<10, using: &g) > 0
                {
                    startChat(r)
                }
            case 48..<56 where plan.features.contains(.bursts):
                bursts += 1
                let sizes = [2, 2, 2, 2, 2, 2, 2, 5, 5, 5, 5, 5, 5, 12, 12, 12, 12, 40, 40, 200]
                let n = sizes[Int.random(in: 0..<(plan.days >= 1 ? sizes.count : 17), using: &g)]
                _ = ingestCalls()
                let box = BurstBox()
                let saved = snapshotRebuild()
                DispatchQueue.concurrentPerform(iterations: n) { _ in
                    do {
                        box.add(try self.pickBurst())
                    } catch {
                        box.fail(error)
                    }
                }
                restoreRebuild(saved)
                if let failure = box.failure { throw failure }
                if box.busyCount > 0 {
                    out.seen["pick busy in a burst", default: 0] += box.busyCount
                }
                let results = box.results
                let calls = ingestCalls()
                out.picks += n
                lastPickAt = now
                note(
                    "burst of \(n): \(Dictionary(grouping: results.compactMap(\.label), by: { $0 }).mapValues(\.count).sorted { $0.key < $1.key })"
                )
                for (key, count) in calls.plain where count > 1 {
                    violate(
                        &out, "checks-stay-inside-the-documents",
                        "a burst of \(n) probed \(key) \(count) times")
                }
                for (key, count) in calls.fable where count > 1 {
                    violate(
                        &out, "checks-stay-inside-the-documents",
                        "a burst of \(n) made \(count) Fable probes of \(key)")
                }
                for r in results {
                    checkPick(r, model: nil, &out)
                    if plan.features.contains(.chats), r.label != nil { startChat(r) }
                }
            case 56..<68 where plan.features.contains(.flaky) || plan.features.contains(.signIns):
                changeTruth()
            case 68..<76 where plan.features.contains(.configChanges):
                try changeConfig()
            case 76..<88:
                let doc = try status()
                try afterRebuild(doc)
                note("status")
                if let doc { try checkAgree(doc, &out) }
            default:
                break
            }
        }
        // A last refresh, then the day-long rule.
        _ = try refresh()
        checkStarving(&out)
        _ = ingestCalls()
        out.story = story
        return out
    }

    /// A pick that waited 30 seconds for the lock says so; the caller tries again.
    static func orBusy(_ body: () throws -> PickResult) throws -> PickResult? {
        do {
            return try body()
        } catch let error as ToolError where error.message.hasPrefix("pick busy") {
            return nil
        }
    }

    func pickBurst() throws -> PickResult {
        var service = PickService(context: context)
        let clock = self.clock
        service.clock = { clock.now }
        let r = try service.pick(PickRequest(caller: .launcher))
        touch(r)
        return r
    }

    func sampleRoom() {
        let day = Int(now.timeIntervalSince(Self.base) / 86_400)
        for a in config.accounts {
            guard let t = truthNow(a.label) else { continue }
            let key = truthKey(a)
            let five = t.fiveReset == nil ? 0 : t.fiveUsed
            if five >= Double(config.picker.limitedAtPercent)
                || t.weekUsed >= Double(config.picker.limitedAtPercent)
            {
                limitDays.insert(day)
            }
            let good =
                (t.mode == "ok" || t.mode == "late") && t.signedIn && !t.otherAccount
                && five <= 40 && t.weekUsed <= 40
            if good {
                roomGood[key, default: [:]][day, default: 0] += 1
            } else {
                roomBad[key, default: [:]][day, default: 0] += 1
            }
        }
    }

    /// Takes a mode back after its time, so a failure never lasts for the whole run.
    func restoreModes() {
        for (key, until) in modeUntil where until <= now {
            truth[key]?.mode = "ok"
            modeUntil[key] = nil
        }
        publish()
    }

    func changeTruth() {
        guard let key = truth.keys.sorted().randomElement(using: &g) else { return }
        let r = Int.random(in: 0..<100, using: &g)
        let hold = Double(Int.random(in: 1..<4, using: &g)) * 1_200
        let hang = plan.days >= 1 && r < 4
        switch r {
        case 0..<30 where plan.features.contains(.flaky):
            truth[key]?.mode = hang ? "hang" : "late"
            modeUntil[key] = now.addingTimeInterval(hold)
        case 30..<55 where plan.features.contains(.flaky):
            truth[key]?.mode = "fail"
            modeUntil[key] = now.addingTimeInterval(hold)
        case 55..<75 where plan.features.contains(.signIns):
            truth[key]?.mode = "reject"
            if key == "default" { truth[key]?.signedIn = false }
            modeUntil[key] = now.addingTimeInterval(hold)
        case 75..<90 where plan.features.contains(.signIns) && key == "default":
            truth[key]?.otherAccount.toggle()
        default:
            if key == "default", plan.features.contains(.signIns) {
                truth[key]?.signedIn = true
                truth[key]?.otherAccount = false
            }
        }
        note(
            "server: \(key) mode \(truth[key]?.mode ?? "?") signedIn \(truth[key]?.signedIn ?? true) other \(truth[key]?.otherAccount ?? false)"
        )
        if truth[key]?.mode == "ok" { for k in truth.keys { restoreSignIn(k) } }
        publish()
    }

    func restoreSignIn(_ key: String) {
        if key == "default", truth[key]?.mode == "ok" { truth[key]?.signedIn = true }
    }

    func changeConfig() throws {
        let r = Int.random(in: 0..<100, using: &g)
        let cfg = config
        switch r {
        case 0..<30:
            guard let a = cfg.accounts.randomElement(using: &g) else { return }
            _ = try TokenAccounts.changeAccount(context: context, label: a.label) {
                guard let i = $0.accounts.firstIndex(where: { $0.label == a.label }) else { return }
                $0.accounts[i].endingSoon = Bool.random(using: &g) ? true : nil
            }
            note("config: endingSoon on \(a.label)")
        case 30..<60:
            _ = try TokenAccounts.updateConfig(context: context) {
                $0.picker.limitedAtPercent = [90, 95, 99].randomElement(using: &g) ?? 95
                $0.picker.minRoomPercent = [0, 5, 10].randomElement(using: &g) ?? 5
                $0.picker.expectedRunPercent = [0, 5, 10].randomElement(using: &g) ?? 5
            }
            note("config: picker")
        case 60..<80 where cfg.accounts.count < 6:
            let label = "n\(nextChat)x\(Int.random(in: 0..<1_000, using: &g))"
            _ = try home.makeTokenFile(label: label, secret: Canaries.oauth())
            var account = Account(label: label, kind: Kind.token, role: Role.pool)
            account.tokenCreatedAt = ISO8601DateFormatter().string(from: now)
            let weekEnd =
                now.timeIntervalSince1970 + Double(Int.random(in: 3_600..<600_000, using: &g))
            truth[label] = Truth(
                weekUsed: Double(Int.random(in: 0..<50, using: &g)),
                weekReset: Date(timeIntervalSince1970: (weekEnd / 60).rounded(.down) * 60),
                email: "")
            publish()
            _ = try TokenAccounts.updateConfig(context: context) { $0.accounts.append(account) }
            labelOfKey[label] = label
            note("config: added \(label)")
        default:
            let removable = cfg.accounts.filter { $0.kind == Kind.token }
            guard cfg.accounts.count > 2, let a = removable.randomElement(using: &g) else { return }
            _ = try TokenAccounts.removeAccount(context: context, label: a.label, config: cfg)
            for chat in chats where chat.label == a.label { endChat(chat) }
            note("config: removed \(a.label)")
        }
    }

    /// Rule 9: at each pick, which accounts with clear room ranked ahead of the one taken.
    func recordRanking(chosen: Account, truth t: Truth) {
        let day = Int(now.timeIntervalSince(Self.base) / 86_400)
        pickCount[day, default: 0] += 1
        for a in config.accounts where a.label != chosen.label {
            let key = truthKey(a)
            guard let other = truthNow(a.label) else { continue }
            let five = other.fiveReset == nil ? 0 : other.fiveUsed
            let clear =
                a.role == Role.pool && a.endingSoon != true && a.endsAt == nil
                && (other.mode == "ok" || other.mode == "late") && other.signedIn
                && !other.otherAccount && five <= 60 && other.weekUsed <= 60
                && !rejectedKeys.contains(key)
            if clear && other.weekReset < t.weekReset && chosen.endsAt == nil
                && chosen.endingSoon != true
            {
                betterSkips[a.label, default: [:]][day, default: 0] += 1
            } else {
                excused[a.label, default: [:]][day, default: 0] += 1
            }
        }
        excused[chosen.label, default: [:]][day, default: 0] += 1
    }

    /// Rule 9, at the end of the run: on a day when some account reached its limit, an account
    /// that clearly ranked ahead at every pick of the day and took none.
    func checkStarving(_ out: inout SimOutcome) {
        for (day, count) in pickCount.sorted(by: { $0.key < $1.key })
        where count >= 6 && limitDays.contains(day) {
            for (label, days) in betterSkips.sorted(by: { $0.key < $1.key }) {
                guard let skips = days[day], skips >= 1, (excused[label]?[day] ?? 0) == 0 else {
                    continue
                }
                violate(
                    &out, "no-account-with-room-starves",
                    "\(label) ranked ahead with room at all \(skips) of \(count) picks on day \(day) and took none, while an account reached its limit"
                )
            }
        }
    }
}

// MARK: Runs, shrinking and tests

enum SimRuns {
    /// The outcome of one plan, in the zone of the test.
    static func run(_ plan: SimPlan) -> SimOutcome {
        do {
            let sim = try Sim(plan: plan)
            var out = try LocalTime.$taskZone.withValue(TimeZone(identifier: "UTC")) {
                try sim.drive()
            }
            out.story = sim.story
            return out
        } catch {
            var out = SimOutcome()
            out.broke["files-parse-and-leave-no-temporaries"] = "the run stopped: \(error)"
            return out
        }
    }

    static func seeds() -> [UInt64] {
        let first = Hunt.offset
        return (0..<UInt64(SimHunt.seeds)).map { first &+ $0 &+ 1 }
    }

    /// Every seed runs once and all rules read the same outcomes.
    static let outcomes: [(plan: SimPlan, out: SimOutcome)] = seeds().map {
        let plan = SimPlan.make(seed: $0, days: SimHunt.days)
        return (plan, run(plan))
    }

    /// The smallest plan that still breaks `rule`: fewer features, then fewer accounts and days.
    static func shrink(_ start: SimPlan, rule: String) -> (SimPlan, String) {
        var best = start
        var message = run(start).broke[rule] ?? ""
        var changed = true
        func tryPlan(_ c: SimPlan) {
            if let m = run(c).broke[rule] {
                best = c
                message = m
                changed = true
            }
        }
        if let at = run(start).brokeAt[rule], at / 86_400 + 0.02 < best.days {
            var c = best
            c.days = at / 86_400 + 0.02
            tryPlan(c)
        }
        while changed {
            changed = false
            for f in best.features.sorted(by: { $0.rawValue < $1.rawValue }) {
                var c = best
                c.features.remove(f)
                tryPlan(c)
                if changed { break }
            }
            if changed { continue }
            if best.accounts > 2 {
                var c = best
                c.accounts -= 1
                tryPlan(c)
                if changed { continue }
            }
            if best.days > 0.1 {
                var c = best
                c.days = max(0.1, (best.days / 2 * 100).rounded() / 100)
                tryPlan(c)
            }
        }
        return (best, message)
    }

    static func check(_ rule: String, sourceLocation: SourceLocation = #_sourceLocation) {
        guard let sentence = SimRules.all.first(where: { $0.name == rule })?.sentence else {
            return
        }
        for (plan, out) in outcomes where out.broke[rule] != nil {
            let skip = ProcessInfo.processInfo.environment["SIM_NOSHRINK"] != nil
            let (small, message) = skip ? (plan, out.broke[rule] ?? "") : shrink(plan, rule: rule)
            Issue.record(
                "\(rule) broke at seed \(plan.seed): \(sentence)\nsmallest plan: \(small.description)\n\(message)",
                sourceLocation: sourceLocation)
            return
        }
    }
}

@Suite struct SimulatedDaysTests {
    @Test func theRunNamesItsWork() {
        // A run that did nothing would pass every rule.
        for (plan, out) in SimRuns.outcomes {
            if ProcessInfo.processInfo.environment["SIM_VERBOSE"] != nil {
                print(
                    "SIM seed \(plan.seed) \(plan.description): steps \(out.steps) picks \(out.picks) refreshes \(out.refreshes) probes \(out.probes) broke \(out.broke.keys.sorted()) seen \(out.seen)"
                )
            }
            #expect(
                out.picks > 0 && out.refreshes > 0,
                "seed \(plan.seed) did no work: \(out.picks) picks, \(out.refreshes) refreshes")
        }
    }

    @Test func picksStayWithinLimits() { SimRuns.check("pick-within-limits") }
    @Test func picksFindRoom() { SimRuns.check("pick-finds-room") }
    @Test func statusNextPickAndMenuAgree() { SimRuns.check("status-next-pick-menu-agree") }
    @Test func eachChangeGivesOneEvent() { SimRuns.check("one-event-per-change") }
    @Test func theRowsShowTheLastReading() { SimRuns.check("shown-is-the-last-reading") }
    @Test func checksStayInsideTheDocuments() { SimRuns.check("checks-stay-inside-the-documents") }
    @Test func endedChatsLeaveNothing() { SimRuns.check("ended-chats-leave-nothing") }
    @Test func filesParseAndLeaveNoTemporaries() {
        SimRuns.check("files-parse-and-leave-no-temporaries")
    }
    @Test func noAccountWithRoomStarves() { SimRuns.check("no-account-with-room-starves") }
}
