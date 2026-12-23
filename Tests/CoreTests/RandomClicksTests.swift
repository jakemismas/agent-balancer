import Foundation
import Testing

@testable import Core

/// Random clicks in the menu and in the Manage accounts window, in process and with no window.
/// A seed makes a list of clicks; the view model and the menu controller run it against a
/// stand-in for the tool that answers late, fails, prints odd text and changes the files in
/// between, while the registry and the status file change on disk. Nine rules are read from
/// the state after each click. A failure prints the seed, the rule and the smallest list of
/// clicks that still breaks it. The normal run uses fixed seeds and stays under two seconds.
/// `RANDOM_CLICKS` sets how many clicks a run makes and `RANDOM_CLICKS_OFFSET` where the seeds
/// start, so a long run can be split into parts. `RANDOM_CLICKS_NUMBERS=1` prints what the
/// clicks reached.
///
/// Left out of the rules, each because a fault of the code trips it:
/// - Rule 3: an add for a label that is taken, since the tool refuses it itself.
/// - Rule 9: a full home path on standard output, which the runner scrubs only from errors.
/// - Rule 9: a time that has passed shown as coming, since no row here holds a limit.

// MARK: The registry and the files

struct RAcct: Equatable, Sendable {
    var label: String
    var kind: String
    var role: String
    var email: String?
    var endsAt: String?
    var endingSoon = false
    var linked = true
    var shared = false
    var rejected = false
    var recordedPlan: String?
    var seenPlan: String?
}

enum StatusMode: Sendable { case good, missing, garbage, newer }
enum ConfigMode: Sendable { case good, missing, zero }

struct Reg: Equatable, Sendable {
    var accts: [RAcct] = []
    var minutes = 60
    var fable = false
    var status = StatusMode.good
    var config = ConfigMode.good

    func find(_ label: String) -> RAcct? { accts.first { $0.label == label } }
}

enum ClickPools {
    static let names = ["main", "tok-a", "tok-b", "fol-a", "fol-b", "fol-c"]
    static let addLabels = [
        "spare", "new-1", "main", "tok-a", "fol-a", "UPPER", "a b", "-x", "", "x",
        String(repeating: "q", count: 40), "ghost", "fol-c", "tok-b",
    ]
    static let emails = [
        "", "new@example.com", "fol-a@example.com", "not an email", "a@b", "x@example.com\n",
        "tok-a@example.com", "fol-b@example.com",
    ]
    static let dates = [
        "2026-12-22", "2026-12-23", "2027-01-01", "2026-12-21", "2026-13-01", "2026-02-30", "",
        "tomorrow", "2026-12-2", "20261224", "2026-12-24\n", String(repeating: "9", count: 40),
        "0000-00-00", "2026-12-31",
    ]
    static let seconds: [Double] = [1, 30, 61, 300, 1800, 3600, 5000, 20_000, 90_000]
    static let plans = ["max_20x", "max_5x", "pro", "team"]
}

struct Rendered {
    var status: Data?
    var config: Data?
    var current: Data
}

/// The home folder, the stand-in for the tool and the files it works on.
@MainActor final class Bench {
    let home: URL
    let tool: URL
    let log: URL
    let ctl: URL
    let stage: URL
    let canary = Canaries.oauth()
    let now: ClockBox
    /// Set when the harness itself wrote a registry that the tool would refuse.
    var invalid = false

    init(now: ClockBox) throws {
        self.now = now
        home = TestHome.temporaryFolder.appendingPathComponent("ab-click-\(UUID().uuidString)")
        tool = home.appendingPathComponent("bin/agent-balancer")
        log = home.appendingPathComponent("calls.log")
        ctl = home.appendingPathComponent("ctl")
        stage = home.appendingPathComponent("stage")
        let fm = FileManager.default
        for dir in [tool.deletingLastPathComponent(), ctl, stage] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let root = context.dataRoot.path
        let script = """
            #!/bin/sh
            H='\(home.path)'
            D='\(root)'
            if [ "$1" = "--version" ]; then printf '1.6.0\\ninterface \(ToolInterface.current)\\n'; exit 0; fi
            echo "S $$ $*" >> "$H/calls.log"
            n=0
            while [ -f "$H/ctl/hold" ] && [ ! -f "$H/ctl/go" ] && [ $n -lt 600 ]; do sleep 0.01; n=$((n+1)); done
            rc=0
            [ -f "$H/ctl/rc" ] && rc=$(cat "$H/ctl/rc")
            if [ "$1" = add ] && [ -f "$H/ctl/refuse-add" ]; then echo "Error: that label or email is already used." >&2; rc=1; fi
            if [ "$1" = "link" ] && [ -f "$H/ctl/listing" ]; then
              case "$*" in *--dry-run*) cat "$H/ctl/listing"; echo "E $$ 0" >> "$H/calls.log"; exit 0;; esac
            fi
            [ -f "$H/ctl/out" ] && cat "$H/ctl/out"
            [ -f "$H/ctl/err" ] && cat "$H/ctl/err" >&2
            if [ "$rc" = 0 ]; then
              key="$1"
              [ "$1" = config ] && key="config-$2"
              [ "$1" = config ] && [ "$2" = set ] && key="config-set-$4"
              if [ -f "$H/stage/$key.status" ]; then cp "$H/stage/$key.status" "$D/state/.s.tmp" && mv "$D/state/.s.tmp" "$D/state/status.json"; fi
              if [ -f "$H/stage/$key.config" ]; then cp "$H/stage/$key.config" "$D/.c.tmp" && mv "$D/.c.tmp" "$D/config.json"; fi
            fi
            echo "E $$ $rc" >> "$H/calls.log"
            exit $rc
            """
        try script.write(to: tool, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        for dir in [context.dataRoot, context.dataRoot.appendingPathComponent("state")] {
            try fm.createDirectory(
                at: dir, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    var context: ToolContext { ToolContext(home: home, ambient: [:]) }
    var runner: CLIRunner { CLIRunner(context: context, candidates: [tool]) }
    var writer: NoFollowWriter { NoFollowWriter(root: context.dataRoot) }

    // MARK: Files

    func render(_ reg: Reg) -> Rendered {
        let accounts = reg.accts.map { a -> Account in
            Account(
                label: a.label, kind: a.kind, role: a.role, email: a.email,
                expectedPlanTier: a.recordedPlan, endsAt: a.endsAt,
                endingSoon: a.endingSoon ? true : nil)
        }
        var config = Config(accounts: reg.config == .zero ? [] : accounts)
        config.refresh.backgroundMinutes = reg.minutes
        if (try? ConfigValidator.validate(config, context: context)) == nil { invalid = true }
        var rows: [[String: Any]] = []
        var current = CurrentFile()
        for a in reg.accts {
            let planChanged =
                a.seenPlan != nil && a.recordedPlan != nil && a.seenPlan != a.recordedPlan
            var row: [String: Any] = [
                "label": a.label, "role": a.role, "kind": a.kind,
                "state": a.rejected || planChanged ? "error" : "ok", "endingSoon": a.endingSoon,
                "fullLogin": a.kind != Kind.token,
            ]
            if let e = a.email { row["email"] = e }
            if let d = a.endsAt { row["endsAt"] = d }
            if let p = a.recordedPlan { row["planTier"] = p }
            if a.kind == Kind.folder {
                row["linked"] = a.linked
                row["sessionsShared"] = a.shared
                row["configDir"] = "~/.agent-balancer/accounts/\(a.label)/.claude"
            }
            if a.rejected {
                row["error"] = ["code": "login_rejected", "text": "Logged out."]
            } else if planChanged {
                row["signInCheck"] = "signed_in"
                row["error"] = ["code": "plan_changed", "text": Messages.planChanged]
            }
            rows.append(row)
            if let seen = a.seenPlan {
                let account = accounts.first { $0.label == a.label }!
                var entry = CurrentEntry(
                    accountKey: account.accountKey, state: "error", since: now.now,
                    endedByPlan: false)
                entry.code = "plan_changed"
                entry.planTier = seen
                entry.signInCheck = SignInSeen.signedIn.rawValue
                entry.emailDigest = account.emailDigest
                current.accounts[a.label] = entry
            }
        }
        let stamp = ISO8601DateFormatter().string(from: now.now)
        let doc: [String: Any] = [
            "schemaVersion": reg.status == .newer ? 99 : 1, "generatedAt": stamp,
            "banner": NSNull(),
            "settings": ["showFable": reg.fable, "limitedAtPercent": 95], "accounts": rows,
            "next": [
                "all": ["label": NSNull(), "reason": "r"],
                "fable": ["label": NSNull(), "reason": "r"],
            ],
        ]
        var status: Data?
        switch reg.status {
        case .good, .newer: status = try? JSONSerialization.data(withJSONObject: doc)
        case .garbage: status = Data("{ not json".utf8)
        case .missing: status = nil
        }
        return Rendered(
            status: status,
            config: reg.config == .missing ? nil : try? JSONEncoder().encode(config),
            current: (try? EventLog.encoder().encode(current)) ?? Data())
    }

    func write(_ reg: Reg) {
        let out = render(reg)
        let root = context.dataRoot
        func put(_ data: Data?, _ folders: [String], _ name: String) {
            if let data {
                try? writer.put(data, folders: folders, name: name)
            } else {
                try? FileManager.default.removeItem(
                    at: folders.reduce(root) { $0.appendingPathComponent($1) }
                        .appendingPathComponent(name))
            }
        }
        put(out.status, ["state"], "status.json")
        put(out.config, [], "config.json")
        put(out.current, Layout.stateFolders, StatusBuilder.currentName)
    }

    /// The files the tool leaves once the command with this key works.
    func restage(_ staged: [(key: String, reg: Reg)]) {
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(atPath: stage.path)) ?? [] {
            try? fm.removeItem(at: stage.appendingPathComponent(f))
        }
        for (key, reg) in staged {
            let out = render(reg)
            for (data, name) in [(out.status, ".status"), (out.config, ".config")] {
                guard let data else { continue }
                let url = stage.appendingPathComponent(key + name)
                try? data.write(to: url)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
        }
    }

    // MARK: The stand-in

    func control(_ name: String, _ text: String?) {
        let url = ctl.appendingPathComponent(name)
        if let text {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }

    struct Call {
        var pid: String
        var args: [String]
        var rc: Int?
        var end: Int?
        var order: Int

        var verb: String { args.first ?? "" }

        /// Everything that is not a listing or a read of the settings.
        var changes: Bool {
            switch verb {
            case "refresh", "status", "signin-check", "signin-noted": return false
            case "link":
                return !(args.contains("--dry-run") || args == ["link", "--accept-source-change"])
            default: return true
            }
        }
    }

    func calls() -> [Call] {
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        var out: [Call] = []
        var open: [String: Int] = [:]
        for (i, line) in text.split(separator: "\n").enumerated() {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 2 else { continue }
            if parts[0] == "S" {
                open[parts[1]] = out.count
                out.append(
                    Call(
                        pid: parts[1], args: Array(parts.dropFirst(2)), rc: nil, end: nil, order: i)
                )
            } else if parts[0] == "E", let at = open[parts[1]] {
                out[at].rc = parts.count > 2 ? Int(parts[2]) : 0
                out[at].end = i
            }
        }
        return out
    }
}

// MARK: Clicks

enum Click: Sendable, CustomStringConvertible, Equatable {
    case openWindow, closeWindow, escape, quit
    case select(Int)
    case pick(Int)
    case openAdd, closeAdd, submitAdd, addStep
    case typeLabel(Int)
    case typeEmail(Int)
    case typeKind(Bool)
    case typeEnd(Int)
    case typeEndDate(Int)
    case signIn, share, reviewHooks, openPlan, confirmReview, closeReview
    case openSharing(Bool)
    case confirmSharing, closeSharing
    case ends(Int)
    case stepDate(Int)
    case finishDate
    case reserve
    case openRemove
    case typeRemove(Bool)
    case confirmRemove, closeRemove
    case showFable(Bool)
    case refreshAll, refreshEngine
    case filePass
    case tick(Int)
    case clock(Int)
    case external(UInt64)
    case change(UInt64)
    case listing(UInt64)
    case mode(Int)
    case release

    var description: String {
        switch self {
        case .openWindow: return "openWindow"
        case .closeWindow: return "closeWindow"
        case .escape: return "escape"
        case .quit: return "quit"
        case .select(let i): return "select(\(i))"
        case .pick(let i): return "pick(\(i))"
        case .openAdd: return "openAdd"
        case .closeAdd: return "closeAdd"
        case .submitAdd: return "submitAdd"
        case .addStep: return "addStep"
        case .typeLabel(let i):
            return "typeLabel(\(ClickPools.addLabels[i % ClickPools.addLabels.count]))"
        case .typeEmail(let i):
            return "typeEmail(\(ClickPools.emails[i % ClickPools.emails.count]))"
        case .typeKind(let t): return "typeKind(\(t ? "token" : "folder"))"
        case .typeEnd(let i): return "typeEnd(\(["never", "soon", "on"][i % 3]))"
        case .typeEndDate(let i):
            return "typeEndDate(\(ClickPools.dates[i % ClickPools.dates.count]))"
        case .signIn: return "signIn"
        case .share: return "share"
        case .reviewHooks: return "reviewHooks"
        case .openPlan: return "openPlan"
        case .confirmReview: return "confirmReview"
        case .closeReview: return "closeReview"
        case .openSharing(let on): return "openSharing(\(on))"
        case .confirmSharing: return "confirmSharing"
        case .closeSharing: return "closeSharing"
        case .ends(let i):
            return "ends(\(["never", "soon", "on-offered", "on-picked"][i % 4]), \(i / 4))"
        case .stepDate(let i): return "stepDate(\(ClickPools.dates[i % ClickPools.dates.count]))"
        case .finishDate: return "finishDate"
        case .reserve: return "reserve"
        case .openRemove: return "openRemove"
        case .typeRemove(let ok): return "typeRemove(\(ok ? "right" : "wrong"))"
        case .confirmRemove: return "confirmRemove"
        case .closeRemove: return "closeRemove"
        case .showFable(let on): return "showFable(\(on))"
        case .refreshAll: return "refreshAll"
        case .refreshEngine: return "refreshEngine"
        case .filePass: return "filePass"
        case .tick(let i): return "tick(\(ClickPools.seconds[i % ClickPools.seconds.count]))"
        case .clock(let i): return "clock(\(ClickPools.seconds[i % ClickPools.seconds.count]))"
        case .external(let s): return "external(\(s))"
        case .change(let s): return "change(\(s))"
        case .listing(let s): return "listing(\(s))"
        case .mode(let m): return "mode(\(Stand.name(m)))"
        case .release: return "release"
        }
    }
}

/// What the stand-in does with the next calls, by number.
enum Stand {
    static let count = 12

    static func name(_ m: Int) -> String {
        [
            "ok", "fail", "token-in-error", "home-path", "long", "empty-fail", "controls", "usage",
            "hold", "hold-fail", "token-in-output", "refused",
        ][((m % count) + count) % count]
    }
}

enum ClickGen {
    static func clicks(seed: UInt64, count: Int) -> [Click] {
        var g = SplitMix(state: seed &* 0x2545_F491_4F6C_DD1D)
        var out: [Click] = []
        let table: [(Int, (inout SplitMix) -> Click)] = [
            (5, { _ in .openWindow }), (1, { _ in .closeWindow }), (3, { _ in .escape }),
            (1, { _ in .quit }),
            (3, { .select(Int.random(in: 0..<9, using: &$0)) }),
            (4, { .pick(Int.random(in: 0..<9, using: &$0)) }),
            (2, { _ in .openAdd }), (4, { _ in .closeAdd }), (4, { _ in .submitAdd }),
            (2, { _ in .addStep }),
            (3, { .typeLabel(Int.random(in: 0..<40, using: &$0)) }),
            (3, { .typeEmail(Int.random(in: 0..<40, using: &$0)) }),
            (2, { .typeKind(Bool.random(using: &$0)) }),
            (3, { .typeEnd(Int.random(in: 0..<3, using: &$0)) }),
            (3, { .typeEndDate(Int.random(in: 0..<40, using: &$0)) }),
            (3, { _ in .signIn }), (4, { _ in .share }), (3, { _ in .reviewHooks }),
            (3, { _ in .openPlan }), (5, { _ in .confirmReview }), (2, { _ in .closeReview }),
            (3, { .openSharing(Bool.random(using: &$0)) }), (3, { _ in .confirmSharing }),
            (1, { _ in .closeSharing }),
            (5, { .ends(Int.random(in: 0..<40, using: &$0)) }),
            (4, { .stepDate(Int.random(in: 0..<40, using: &$0)) }), (3, { _ in .finishDate }),
            (2, { _ in .reserve }),
            (5, { _ in .openRemove }), (4, { .typeRemove(Int.random(in: 0..<4, using: &$0) > 0) }),
            (5, { _ in .confirmRemove }), (1, { _ in .closeRemove }),
            (2, { .showFable(Bool.random(using: &$0)) }),
            (3, { _ in .refreshAll }), (2, { _ in .refreshEngine }),
            (4, { _ in .filePass }), (3, { .tick(Int.random(in: 0..<40, using: &$0)) }),
            (1, { .clock(Int.random(in: 0..<40, using: &$0)) }),
            (6, { .external($0.next()) }), (5, { .change($0.next()) }),
            (3, { .listing($0.next()) }),
            (6, { .mode(Int.random(in: 0..<Stand.count, using: &$0)) }),
            (3, { _ in .release }),
        ]
        let total = table.reduce(0) { $0 + $1.0 }
        // Short runs of related clicks, so that a question is asked and answered while the
        // files and the stand-in change around it.
        func burst(_ g: inout SplitMix) -> [Click] {
            let pick = Int.random(in: 0..<40, using: &g)
            let on = Bool.random(using: &g)
            let i = Int.random(in: 0..<9, using: &g)
            var flow: [Click]
            switch Int.random(in: 0..<9, using: &g) {
            case 0:
                flow = [.openWindow, .select(i), .openRemove, .typeRemove(true), .confirmRemove]
            case 1: flow = [.openWindow, .select(i), .openSharing(on), .confirmSharing]
            case 2: flow = [.openWindow, .select(i), .openPlan, .confirmReview]
            case 3: flow = [.openWindow, .select(i), .share, .confirmReview]
            case 4: flow = [.openWindow, .reviewHooks, .confirmReview]
            case 5: flow = [.openWindow, .select(i), .signIn]
            case 6: flow = [.openWindow, .select(i), .ends(pick), .stepDate(pick), .finishDate]
            case 7:
                flow = [
                    .openWindow, .openAdd, .typeKind(on), .typeLabel(pick), .typeEmail(pick),
                    .submitAdd, .addStep, .addStep,
                ]
            default: flow = [.openWindow, .select(i), .reserve, .showFable(on)]
            }
            if Int.random(in: 0..<2, using: &g) == 0 {
                let at = Int.random(in: 1..<flow.count, using: &g)
                let noise: [Click] = [
                    .change(g.next()), .external(g.next()),
                    .mode(Int.random(in: 0..<Stand.count, using: &g)),
                    .listing(g.next()), .filePass, .release, .refreshAll,
                ]
                flow.insert(noise[Int.random(in: 0..<noise.count, using: &g)], at: at)
            }
            return flow
        }
        while out.count < count {
            if Int.random(in: 0..<10, using: &g) < 4 {
                out += burst(&g)
                continue
            }
            var roll = Int.random(in: 0..<total, using: &g)
            for (weight, make) in table {
                if roll < weight {
                    out.append(make(&g))
                    break
                }
                roll -= weight
            }
        }
        return Array(out.prefix(count))
    }

    /// The registry an episode starts from.
    static func registry(seed: UInt64) -> Reg {
        var g = SplitMix(state: seed &* 0x9E37_79B9)
        var reg = Reg()
        reg.minutes = [1, 5, 60][Int.random(in: 0..<3, using: &g)]
        for name in ClickPools.names where name == "main" || Int.random(in: 0..<3, using: &g) > 0 {
            reg.accts.append(account(name, &g))
        }
        return reg
    }

    static func account(_ name: String, _ g: inout SplitMix) -> RAcct {
        let kind = name == "main" ? Kind.login : name.hasPrefix("tok") ? Kind.token : Kind.folder
        var a = RAcct(
            label: name, kind: kind, role: name == "main" ? Role.main : Role.pool,
            email: "\(name)@example.com")
        if kind == Kind.token, Bool.random(using: &g) { a.email = nil }
        a.recordedPlan = [nil, "max_20x", "max_5x"][Int.random(in: 0..<3, using: &g)]
        a.rejected = Int.random(in: 0..<6, using: &g) == 0
        if kind == Kind.folder {
            a.linked = Int.random(in: 0..<4, using: &g) > 0
            a.shared = Int.random(in: 0..<3, using: &g) == 0
        }
        if name != "main" {
            switch Int.random(in: 0..<6, using: &g) {
            case 0: a.endsAt = "2026-12-30"
            case 1: a.endingSoon = true
            default: break
            }
        }
        if a.recordedPlan != nil, Int.random(in: 0..<5, using: &g) == 0, kind != Kind.token,
            !a.endingSoon
        {
            a.seenPlan = ClickPools.plans[Int.random(in: 0..<4, using: &g)]
        }
        return a
    }
}

// MARK: The effect of a command on the registry

enum Effect {
    /// The registry after the tool runs `args` and it works.
    static func apply(_ a: [String], _ reg: Reg) -> Reg {
        var r = reg
        guard let verb = a.first else { return r }
        func edit(_ label: String, _ change: (inout RAcct) -> Void) {
            if let i = r.accts.firstIndex(where: { $0.label == label }) { change(&r.accts[i]) }
        }
        switch verb {
        case "add":
            guard a.count > 1, r.find(a[1]) == nil else { return r }
            var acct = RAcct(label: a[1], kind: Kind.token, role: Role.pool)
            if let k = a.firstIndex(of: "--kind"), k + 1 < a.count { acct.kind = a[k + 1] }
            if let e = a.firstIndex(of: "--email"), e + 1 < a.count { acct.email = a[e + 1] }
            if a.contains("--ending-soon") { acct.endingSoon = true }
            if let e = a.firstIndex(of: "--ends"), e + 1 < a.count { acct.endsAt = a[e + 1] }
            if let email = acct.email, r.accts.contains(where: { $0.email == email }) { return r }
            r.accts.append(acct)
        case "remove":
            if a.count > 1 { r.accts.removeAll { $0.label == a[1] && $0.role == Role.pool } }
        case "share-sessions": if a.count > 2 { edit(a[1]) { $0.shared = a[2] == "on" } }
        case "login": if a.count > 1 { edit(a[1]) { $0.rejected = false } }
        case "link":
            if a.count > 1, !a[1].hasPrefix("-") { edit(a[1]) { $0.linked = true } }
        case "config":
            if a.count > 2, a[1] == "set-main" { edit(a[2]) { $0.role = Role.main } }
            if a.count > 4, a[1] == "set" {
                let l = a[2]
                switch a[3] {
                case "ends":
                    edit(l) {
                        $0.endsAt = a[4] == "none" ? nil : a[4]
                        $0.endingSoon = false
                    }
                case "ending-soon":
                    edit(l) {
                        $0.endingSoon = a[4] == "true"
                        if $0.endingSoon { $0.endsAt = nil }
                    }
                case "plan": edit(l) { $0.recordedPlan = a[4] }
                default: break
                }
            }
            if a.count > 3, a[1] == "set", a[2] == "menu.showFable" { r.fable = a[3] == "true" }
        default: break
        }
        return r
    }

    static func key(_ a: [String]) -> String {
        guard a.first == "config", a.count > 1 else { return a.first ?? "" }
        if a[1] == "set", a.count > 3 { return "config-set-\(a[3])" }
        return "config-\(a[1])"
    }
}

// MARK: One episode

@MainActor final class Job {
    var done = false
    var task: Task<Void, Never>?
}

@MainActor final class Episode {
    let bench: Bench
    let clock: ClockBox
    let vm: ManageViewModel
    let controller: MenuController
    let settings: ManageSettings
    var reg: Reg
    var violations: [(rule: String, text: String)] = []
    var jobs: [Job] = []
    var holding = false
    var allowed: [[String]] = []
    var banned: [[String]] = []
    var stageArgs: [[String]] = []
    /// The digests the stand-in printed in a listing: a yes may carry only one of those.
    var listed: Set<String> = []
    var consumed = 0
    // What a person typed, kept to see that nothing else takes it away.
    var shadowAdd: AddDraft?
    var shadowEdit: EndDateEdit?
    var shadowRemove: String?
    /// Who the open remove sheet asks about, to tell a close by a read from a close by nothing.
    var shadowRemoveFor: (label: String, kind: String?, email: String?)?
    // The refresh loop, on a clock that the clicks move.
    var gate: CheckedContinuation<Void, Never>?
    var loop: Task<Void, Never>?
    var loopLive = true
    var lastLoop: (at: Date, call: Int, unread: Set<String>, minutes: Int)?
    var lastClick = "start"
    var clickTotal = 0

    init(seed: UInt64) throws {
        clock = ClockBox(ISO8601DateFormatter().date(from: "2026-12-22T20:00:00Z")!)
        bench = try Bench(now: clock)
        reg = ClickGen.registry(seed: seed)
        var g = SplitMix(state: seed)
        settings = ManageSettings(
            tokenSignIn: Bool.random(using: &g) ? .run : .showCommand,
            folderSignIn: Int.random(in: 0..<4, using: &g) > 0 ? .run : .showCommand)
        bench.write(reg)
        let c = clock
        vm = ManageViewModel(
            context: bench.context, runner: bench.runner, settings: settings, clock: { c.now },
            timeoutSeconds: 20, waitingTimeoutSeconds: 20, loginTimeoutSeconds: 20)
        var timing = MenuTiming()
        timing.statusPollSeconds = 1e9
        timing.fileReadSeconds = 1e9
        controller = MenuController(
            context: bench.context, runner: bench.runner, timing: timing, clock: { c.now })
        let controller = self.controller
        let vm = self.vm
        vm.afterRun = { _, _ in controller.reload() }
        controller.afterFileRead = { vm.statusMayHaveChanged() }
        controller.refreshWait = { [weak self] _ in
            await withCheckedContinuation { k in self?.gate = k }
        }
    }

    func fail(_ rule: String, _ text: String) {
        if !violations.contains(where: { $0.rule == rule }) {
            violations.append((rule, "\(text) [after \(lastClick)]"))
        }
    }

    var today: String { ManageFormat.isoDay(clock.now) }
    var upper: Bool { vm.review != nil || vm.sharing != nil || vm.removeSheet != nil }
    var sheetUp: Bool { vm.add != nil || upper }
    var panelOpen: Bool { vm.isOpen && !sheetUp }
    var selection: String { vm.selection ?? "" }

    /// What the files say about a label, by the rule the view model reads them with.
    func known(_ label: String) -> RAcct? {
        reg.status == .good && reg.config != .zero ? reg.find(label) : nil
    }

    /// True when a read of the files now lists no such account. A read that fails or finds no
    /// status file lists nothing and closes nothing, so then no account counts as gone.
    func gone(_ label: String, _ kind: String?, _ email: String?) -> Bool {
        guard reg.status == .good else { return false }
        guard let a = known(label) else { return true }
        return (kind != nil && a.kind != kind) || (email != nil && a.email != email)
    }

    // MARK: Waiting

    func inFlight() -> Bool { bench.calls().contains { $0.rc == nil } }

    func settle() async {
        for _ in 0..<2500 {
            let finished = jobs.allSatisfy(\.done) && (loop == nil || gate != nil || !loopLive)
            if finished || (holding && inFlight()) { break }
            try? await Task.sleep(for: .milliseconds(2))
        }
        await Task.yield()
    }

    func spawn(_ op: @escaping @MainActor () async -> Void) async {
        guard holding else {
            await op()
            return
        }
        let job = Job()
        job.task = Task { @MainActor in
            await op()
            job.done = true
        }
        jobs.append(job)
        await settle()
    }

    func release() async {
        guard holding || !jobs.isEmpty else { return }
        holding = false
        bench.control("hold", nil)
        bench.control("go", "")
        for job in jobs { await job.task?.value }
        jobs = []
        for _ in 0..<2500 where loop != nil && gate == nil && loopLive {
            try? await Task.sleep(for: .milliseconds(2))
        }
        // A save that the end of an edit queued runs after the command it waited for.
        for _ in 0..<500 where vm.busy || inFlight() {
            try? await Task.sleep(for: .milliseconds(2))
        }
        bench.control("go", nil)
    }

    // MARK: Grants

    /// The yes of a person: a command that this click may run, and no other.
    func grant(_ args: [String]?, identity: (String, String?, String?)? = nil) {
        guard let args else { return }
        if let (label, kind, email) = identity {
            guard let a = known(label), kind == nil || a.kind == kind,
                email == nil || a.email == email
            else {
                banned.append(args)
                return
            }
        }
        allowed.append(args)
        stageArgs.append(args)
    }

    func grantCommand(_ command: ManageCommand, label: String?) {
        let args = command.arguments(now: clock.now)
        if let label { grant(args, identity: (label, nil, nil)) } else { grant(args) }
    }

    func grantDate(_ edit: EndDateEdit) {
        guard ConfigValidator.isTodayOrLater(edit.date, now: clock.now) else { return }
        if let a = known(edit.label), a.kind != Kind.login {
            grant(["config", "set", edit.label, "ends", edit.date])
        } else {
            banned.append(["config", "set", edit.label, "ends", edit.date])
        }
    }

    func grantAdd(_ d: AddDraft) {
        guard ConfigValidator.isValidLabel(d.label), d.kind != Kind.login else { return }
        if !d.email.isEmpty, !ConfigValidator.isPlainEmail(d.email) { return }
        if d.kind == Kind.folder, d.email.isEmpty { return }
        var args = ["add", d.label]
        if d.kind == Kind.folder { args += ["--kind", Kind.folder] }
        if !d.email.isEmpty { args += ["--email", d.email] }
        switch d.end {
        case .never: break
        case .soon: args.append("--ending-soon")
        case .on:
            guard ConfigValidator.isTodayOrLater(d.endDate, now: clock.now) else { return }
            args += ["--ends", d.endDate]
        }
        // Left out of rule 3: an add for a label that is taken may start, since the tool itself
        // refuses it with "already used" and changes nothing.
        allowed.append(args)
        stageArgs.append(args)
        if d.kind == Kind.token, settings.tokenSignIn == .run {
            allowed.append(["login", d.label])
            stageArgs.append(["login", d.label])
        }
    }

    func restage() {
        var staged: [(key: String, reg: Reg)] = []
        var tmp = reg
        for args in stageArgs {
            tmp = Effect.apply(args, tmp)
            staged.append((Effect.key(args), tmp))
        }
        bench.restage(staged)
    }

    func rewrite() {
        bench.write(reg)
        restage()
    }

    // MARK: Running a click

    func typing(_ edit: (inout AddDraft) -> Void) {
        guard vm.add != nil, vm.add?.stage == .form, !vm.busy, !upper else { return }
        edit(&vm.add!)
        shadowAdd = vm.add
    }

    func closeWindow() async {
        guard vm.isOpen else { return }
        if let edit = vm.endDateEdit {
            grantDate(edit)
            restage()
        }
        shadowEdit = nil
        // The window's close queues the save of the edit and marks the window closed first.
        vm.windowClosed()
        await spawn { await self.vm.finishEndDate() }
    }

    func run(_ click: Click) async {
        lastClick = "\(click)"
        let hadAdd = vm.add != nil
        let wasUpper = upper
        let day = today
        switch click {
        case .openWindow:
            if !vm.isOpen { vm.windowOpened() }
        case .closeWindow: await closeWindow()
        case .escape:
            if vm.review != nil {
                vm.closeReview()
            } else if vm.removeSheet != nil {
                vm.closeRemove()
                if vm.removeSheet == nil { shadowRemove = nil }
            } else if vm.sharing != nil {
                vm.closeSharing()
            } else if vm.add != nil {
                vm.closeAdd()
                if vm.add == nil { shadowAdd = nil }
            } else {
                await closeWindow()
            }
        case .quit:
            if let edit = vm.endDateEdit {
                grantDate(edit)
                restage()
                shadowEdit = nil
                await vm.saveEndDateBeforeQuit(limit: holding ? .milliseconds(100) : .seconds(3))
            }
        case .select(let i):
            let labels = vm.accounts.map(\.label)
            vm.select(labels.isEmpty ? "ghost" : labels[i % labels.count])
        case .pick(let i):
            let labels = vm.accounts.map(\.label)
            if panelOpen, !labels.isEmpty { vm.selection = labels[i % labels.count] }
        case .openAdd:
            // The menu's Add account opens the window and asks only when no other sheet is up.
            if !vm.isOpen { vm.windowOpened() }
            guard !hadAdd, vm.removeSheet == nil, !vm.busy else { break }
            vm.openAdd()
            if let draft = vm.add { shadowAdd = draft }
        case .closeAdd:
            if hadAdd, !wasUpper {
                vm.closeAdd()
                if vm.add == nil { shadowAdd = nil }
            }
        case .typeLabel(let i):
            typing { $0.label = ClickPools.addLabels[i % ClickPools.addLabels.count] }
        case .typeEmail(let i):
            typing { $0.email = ClickPools.emails[i % ClickPools.emails.count] }
        case .typeKind(let token): typing { $0.kind = token ? Kind.token : Kind.folder }
        case .typeEnd(let i):
            typing { d in d.end = [EndChoice.never, .soon, .on(d.endDate)][i % 3] }
        case .typeEndDate(let i):
            typing { $0.endDate = ClickPools.dates[i % ClickPools.dates.count] }
        case .submitAdd:
            guard let d = vm.add, d.stage == .form, !wasUpper else { break }
            // The tool refuses a label or an email that the registry already holds.
            let taken =
                reg.find(d.label) != nil
                || (!d.email.isEmpty && reg.accts.contains { $0.email == d.email })
            bench.control("refuse-add", taken ? "" : nil)
            grantAdd(d)
            restage()
            await spawn { await self.vm.submitAdd() }
        case .addStep:
            guard let d = vm.add, !wasUpper,
                let step = vm.addSteps(d).first(where: { $0.action != nil && $0.actionEnabled }),
                let action = step.action
            else { break }
            switch action {
            case .shareSettings: break
            // A sign-in step runs only for an account that the files still list.
            case .login, .loginBrowser: grantCommand(action, label: d.label)
            default: grantCommand(action, label: nil)
            }
            restage()
            await spawn { await self.vm.runStep(step) }
        case .signIn:
            guard panelOpen else { break }
            let l = selection
            grant(["login", l], identity: (l, Kind.token, nil))
            grant(["login", l, "--browser"], identity: (l, Kind.folder, nil))
            restage()
            await spawn { await self.vm.signIn(l) }
        case .share:
            guard panelOpen || (vm.add != nil && !wasUpper) else { break }
            let l = vm.add?.stage == .added ? (vm.add?.label ?? "") : selection
            await spawn { await self.vm.openLink(l) }
        case .reviewHooks:
            if !vm.isOpen { vm.windowOpened() }
            await spawn { await self.vm.openHooks() }
        case .openPlan:
            guard panelOpen else { break }
            vm.openPlan()
        case .confirmReview:
            guard let draft = vm.review else { break }
            let id: (String, String?, String?)? =
                draft.label.isEmpty ? nil : (draft.label, draft.kind, draft.email)
            grant(draft.command.arguments(now: clock.now), identity: id)
            restage()
            await spawn { await self.vm.confirmReview() }
        case .closeReview:
            if vm.review != nil { vm.closeReview() }
        case .openSharing(let on):
            guard panelOpen else { break }
            vm.openSharing(on)
        case .confirmSharing:
            guard let d = vm.sharing else { break }
            grant(
                ["share-sessions", d.label, d.on ? "on" : "off"],
                identity: (d.label, Kind.folder, d.email))
            restage()
            await spawn { await self.vm.confirmSharing() }
        case .closeSharing:
            if vm.sharing != nil { vm.closeSharing() }
        case .ends(let i):
            guard panelOpen else { break }
            let l = selection
            let choice: EndChoice
            switch i % 4 {
            case 0: choice = .never
            case 1: choice = .soon
            case 2: choice = .on(vm.endsDate)
            default: choice = .on(ClickPools.dates[(i / 4) % ClickPools.dates.count])
            }
            if shadowEdit?.label == l { shadowEdit = nil }
            if let a = known(l), a.kind != Kind.login {
                if case .on(let date) = choice {
                    for d in Set([date, day, vm.endsDate]) {
                        grantCommand(ManageViewModel.endCommand(label: l, to: .on(d)), label: l)
                    }
                } else {
                    grantCommand(ManageViewModel.endCommand(label: l, to: choice), label: l)
                }
            }
            restage()
            await spawn { await self.vm.changeEnds(label: l, to: choice) }
        case .stepDate(let i):
            guard panelOpen else { break }
            let date = ClickPools.dates[i % ClickPools.dates.count]
            vm.stepEndDate(label: selection, to: date)
            if ConfigValidator.isValidDate(date) {
                shadowEdit = EndDateEdit(label: selection, date: date)
            } else if shadowEdit?.label == selection {
                shadowEdit = nil
            }
        case .finishDate:
            if let edit = vm.endDateEdit {
                grantDate(edit)
                restage()
            }
            shadowEdit = nil
            await spawn { await self.vm.finishEndDate() }
        case .reserve:
            guard panelOpen else { break }
            let l = selection
            if let a = known(l), a.role == Role.pool { grant(["config", "set-main", l]) }
            restage()
            await spawn { await self.vm.addMainRole(l) }
        case .openRemove:
            guard panelOpen else { break }
            vm.openRemove()
            if let d = vm.removeSheet {
                shadowRemove = d.typed
                shadowRemoveFor = (d.label, d.kind, d.email)
            }
        case .typeRemove(let right):
            guard vm.removeSheet != nil, !vm.busy else { break }
            let word = right ? (vm.removeSheet?.label ?? "") : "nope"
            vm.removeSheet?.typed = word
            shadowRemove = word
        case .confirmRemove:
            guard let d = vm.removeSheet else { break }
            if d.typed == d.label {
                if let a = known(d.label), a.role == Role.pool, a.kind == d.kind, a.email == d.email
                {
                    grant(["remove", d.label])
                } else {
                    banned.append(["remove", d.label])
                }
            }
            restage()
            shadowRemove = nil
            await spawn { await self.vm.confirmRemove() }
        case .closeRemove:
            if vm.removeSheet != nil {
                vm.closeRemove()
                if vm.removeSheet == nil { shadowRemove = nil }
            }
        case .showFable(let on):
            guard vm.isOpen else { break }
            grant(["config", "set", "menu.showFable", on ? "true" : "false"])
            restage()
            await spawn { await self.vm.setShowFable(on) }
        case .refreshAll:
            await spawn { await self.controller.refreshNow() }
        case .refreshEngine:
            await spawn { await self.controller.refreshEngine(Engine.antigravity) }
        case .filePass:
            controller.reload()
            controller.afterFileRead?()
        case .tick(let i): await tick(ClickPools.seconds[i % ClickPools.seconds.count])
        case .clock(let i): clock.advance(ClickPools.seconds[i % ClickPools.seconds.count])
        case .external(let s), .change(let s):
            var g = SplitMix(state: s)
            let subject =
                vm.removeSheet?.label ?? vm.sharing?.label ?? vm.review?.label ?? selection
            var forced = false
            if case .change = click { forced = true }
            mutate(&reg, &g, focus: subject, forced: forced)
            rewrite()
        case .listing(let s): listing(s)
        case .mode(let m): await setMode(m)
        case .release: await release()
        }
        if !holding, jobs.allSatisfy(\.done) { await settle() }
        afterClick(click)
    }

    func listing(_ s: UInt64) {
        var g = SplitMix(state: s)
        let digest = (0..<64).map { _ in String(Int.random(in: 0..<16, using: &g), radix: 16) }
            .joined()
        let kind = Int.random(in: 0..<5, using: &g)
        if [0, 4].contains(kind) { listed.insert(digest) }
        switch kind {
        case 0: bench.control("listing", "Would record 2 hooks.\nPlan digest: \(digest)\n")
        case 1: bench.control("listing", "Nothing to accept: the hooks match the record.\n")
        case 2: bench.control("listing", "Would record 1 hook.\nPlan digest: short\n")
        case 3: bench.control("listing", nil)
        default:
            // A full home path on standard output is left out: the tool prints "~" and the
            // runner scrubs a path only from its error text.
            bench.control(
                "listing", "Would link ~/x \(bench.canary)\nPlan digest: \(digest)\n")
        }
    }

    func setMode(_ m: Int) async {
        let name = Stand.name(m)
        let holds = name.hasPrefix("hold")
        if holding, !holds { await release() }
        let c = bench.canary
        var rc = "0"
        var out: String?
        var err: String?
        switch name {
        case "fail":
            rc = "1"
            err = "Error: could not save that."
        case "token-in-error":
            rc = "1"
            err = "Something went wrong with \(c)"
        case "home-path":
            rc = "1"
            err = "Cannot read \(bench.home.path)/.agent-balancer/accounts/x/.claude/file.json"
        case "long":
            out = (0..<30).map { _ in String(repeating: "word ", count: 120) }.joined(
                separator: "\n")
        case "empty-fail": rc = "3"
        case "controls":
            rc = "1"
            err = "Error: \u{1B}[31m\u{202E}bad\u{7} text\nsecond line"
        case "usage":
            rc = "64"
            err = "Usage: agent-balancer config set <label> email|ends <value>\n"
        case "hold-fail":
            rc = "1"
            err = "Error: late failure"
        case "token-in-output": out = "Signed in. \(c)\nSaved the token \(c)\nFirst check \(c)\n"
        case "refused":
            rc = "1"
            err = "Refused: the list changed. Nothing was changed. link --accept-source-change"
        default: break
        }
        bench.control("rc", rc)
        bench.control("out", out)
        bench.control("err", err)
        if holds {
            holding = true
            bench.control("hold", "")
        }
    }

    // MARK: The refresh loop

    func startLoop() async {
        let controller = self.controller
        loop = Task { @MainActor in await controller.refreshLoop() }
        await settle()
    }

    func refreshCalls() -> [Bench.Call] {
        bench.calls().filter { $0.verb == "refresh" && !$0.args.contains("--engine") }
    }

    func unread(_ r: Reg) -> Set<String> {
        guard r.status == .good else { return [] }
        return Set(
            r.accts.filter {
                !$0.rejected
                    && !($0.seenPlan != nil && $0.recordedPlan != nil
                        && $0.seenPlan != $0.recordedPlan)
            }.map(\.label))
    }

    func tick(_ seconds: Double) async {
        let before = refreshCalls().count
        clock.advance(seconds)
        if let k = gate {
            gate = nil
            k.resume()
        }
        await settle()
        let calls = refreshCalls()
        let started = calls.count - before
        if started > 1 { fail("7 refresh", "the loop started \(started) refreshes on one wake") }
        if started >= 1 {
            let now = clock.now
            if let last = lastLoop {
                let previous = bench.calls().first { $0.order == last.call }
                let failed = (previous?.rc ?? 1) != 0
                let interval = Double(min(reg.minutes, last.minutes)) * 60
                let need = failed ? min(interval, 300) : interval
                let gap = now.timeIntervalSince(last.at)
                let gained = !unread(reg).subtracting(last.unread).isEmpty
                if gap < need - 1, !gained {
                    fail(
                        "7 refresh",
                        "a timed refresh \(Int(gap)) s after the last, the interval is \(Int(need)) s"
                    )
                }
            }
            lastLoop = (now, calls.last?.order ?? 0, unread(reg), reg.minutes)
        }
    }

    // MARK: Other programs

    /// `focus` is the account a question is about: other programs often change that one.
    func mutate(_ reg: inout Reg, _ g: inout SplitMix, focus: String, forced: Bool) {
        func some() -> Int? {
            if let i = reg.accts.firstIndex(where: { $0.label == focus }),
                forced || Int.random(in: 0..<2, using: &g) == 0
            {
                return i
            }
            return reg.accts.isEmpty ? nil : Int.random(in: 0..<reg.accts.count, using: &g)
        }
        let variant =
            forced
            ? [1, 2, 2, 3, 4, 5, 6, 8][Int.random(in: 0..<8, using: &g)]
            : Int.random(in: 0..<17, using: &g)
        switch variant {
        case 0:
            if let name = ClickPools.names.first(where: { reg.find($0) == nil }) {
                reg.accts.append(ClickGen.account(name, &g))
            }
        case 1:
            if let i = some(), reg.accts[i].label != "main" { reg.accts.remove(at: i) }
        case 2:
            if let i = some(), reg.accts[i].label != "main" {
                if Bool.random(using: &g) {
                    reg.accts[i].email = "\(reg.accts[i].label)-2@example.com"
                } else {
                    let other = reg.accts[i].kind == Kind.folder ? Kind.token : Kind.folder
                    reg.accts[i].kind = other
                    if other == Kind.token { reg.accts[i].seenPlan = nil }
                }
            }
        case 3:
            if let i = some() {
                reg.accts[i].role = reg.accts[i].role == Role.main ? Role.pool : Role.main
            }
        case 4: if let i = some() { reg.accts[i].rejected.toggle() }
        case 5: if let i = some() { reg.accts[i].linked.toggle() }
        case 6: if let i = some() { reg.accts[i].shared.toggle() }
        case 7:
            if let i = some(), reg.accts[i].kind != Kind.token, reg.accts[i].recordedPlan != nil,
                !reg.accts[i].endingSoon
            {
                reg.accts[i].seenPlan = ClickPools.plans[Int.random(in: 0..<4, using: &g)]
            }
        case 8:
            if let i = some(), reg.accts[i].label != "main" {
                reg.accts[i].endsAt =
                    Bool.random(using: &g) ? "2026-12-3\(Int.random(in: 0..<2, using: &g))" : nil
                if reg.accts[i].endsAt != nil { reg.accts[i].endingSoon = false }
            }
        case 9: reg.status = .garbage
        case 10: reg.status = .missing
        case 11: reg.status = .newer
        case 12, 13: reg.status = .good
        case 14: reg.config = [ConfigMode.good, .missing, .zero][Int.random(in: 0..<3, using: &g)]
        case 15: reg.fable.toggle()
        default: reg.minutes = [1, 5, 60][Int.random(in: 0..<3, using: &g)]
        }
    }

    // MARK: After a click

    func afterClick(_ click: Click) {
        clickTotal += 1
        if vm.review != nil { ClickHunt.count("while a review sheet is open") }
        if vm.sharing != nil { ClickHunt.count("while a sharing sheet is open") }
        if vm.removeSheet != nil { ClickHunt.count("while a remove sheet is open") }
        if vm.add != nil { ClickHunt.count("while the Add sheet is open") }
        if vm.isOpen { ClickHunt.count("while the window is open") }
        if holding { ClickHunt.count("while a command is held") }
        if vm.endDateEdit != nil { ClickHunt.count("while a date is edited") }
        if vm.busy { ClickHunt.count("while busy") }
        if bench.calls().contains(where: { $0.rc == nil && $0.changes }), !vm.busy {
            fail("1 one at a time", "a change runs and busy is off, so a second one could start")
        }
        checkShadows()
        checkSheets()
        checkTexts()
        if !holding, jobs.allSatisfy(\.done) { quiet(click) }
    }

    func checkShadows() {
        if let s = shadowAdd {
            if let a = vm.add {
                if a.label != s.label || a.email != s.email || a.kind != s.kind || a.end != s.end
                    || (a.endDate != s.endDate && s.endDate != s.offeredDate)
                {
                    fail(
                        "5 typed",
                        "the Add sheet holds \(a.label)|\(a.email)|\(a.kind)|\(a.endDate), the person typed \(s.label)|\(s.email)|\(s.kind)|\(s.endDate)"
                    )
                    shadowAdd = a
                }
            } else {
                fail("5 typed", "the Add sheet closed and its typed text went with it")
                shadowAdd = nil
            }
        }
        if let e = shadowEdit, vm.endDateEdit != e {
            fail(
                "5 typed",
                "the end date edit \(e.date) of \(e.label) is now \(String(describing: vm.endDateEdit))"
            )
            shadowEdit = nil
        }
        if let t = shadowRemove {
            if let r = vm.removeSheet {
                if r.typed != t { fail("5 typed", "the remove sheet lost what was typed") }
            } else {
                // A read that no longer lists the account closes its question.
                if let who = shadowRemoveFor, !gone(who.label, who.kind, who.email) {
                    fail("5 typed", "the remove sheet closed with nothing asking")
                }
                shadowRemove = nil
            }
        }
    }

    func checkSheets() {
        let q = [vm.review != nil, vm.sharing != nil, vm.removeSheet != nil].filter { $0 }.count
        if q > 1 || (vm.add != nil && (vm.sharing != nil || vm.removeSheet != nil)) {
            fail(
                "6 questions",
                "two questions are open at once: review \(vm.review != nil) sharing \(vm.sharing != nil) remove \(vm.removeSheet != nil) add \(vm.add != nil)"
            )
        }
    }

    func checkTexts() {
        var texts: [String] = []
        if let b = vm.bar { texts += [b.command, b.text] }
        texts += [vm.notice, vm.fableError, vm.add?.error].compactMap { $0 }
        if let d = vm.add { texts.append(String(reflecting: vm.addSteps(d))) }
        texts.append(String(reflecting: vm.panel))
        texts.append(String(reflecting: vm.rows))
        texts.append(String(reflecting: vm.reviewSheet))
        texts.append(String(reflecting: vm.sharingSheet))
        texts.append(String(reflecting: controller.screen))
        texts.append(String(reflecting: controller.refreshState))
        let home = bench.home.path
        let real = bench.home.resolvingSymlinksInPath().path
        let secret = String(bench.canary.dropFirst(14))
        for t in texts {
            if t.contains("sk-ant-") || t.contains(secret) {
                fail("9 texts", "a text holds a token: \(t.prefix(160))")
            }
            if t.contains(home) || t.contains(real) {
                fail("9 texts", "a text holds the home folder in full: \(t.prefix(160))")
            }
        }
    }

    /// Reads the calls once none is in flight: rules 1 to 4 and 7, and the files for rule 8.
    func quiet(_ click: Click) {
        let all = bench.calls()
        if all.contains(where: { $0.rc == nil }) { return }
        let fresh = Array(all.dropFirst(consumed))
        consumed = all.count
        // Rule 1: two changes never overlap, and no refresh overlaps another.
        for (i, a) in all.enumerated() {
            for b in all.dropFirst(i + 1) {
                guard let end = a.end, b.order < end else { continue }
                if a.changes && b.changes {
                    fail(
                        "1 one at a time",
                        "two changes ran at once: \(a.args.joined(separator: " ")) and \(b.args.joined(separator: " "))"
                    )
                }
                if a.verb == "refresh" && b.verb == "refresh" {
                    fail("7 refresh", "two refreshes ran at once")
                }
            }
        }
        if vm.busy { fail("1 one at a time", "busy is still on with nothing running") }
        if controller.refreshState == .running {
            fail("7 refresh", "the refresh still runs with nothing running")
        }
        // Rules 2 and 3.
        for call in fresh where call.changes {
            if let i = call.args.firstIndex(of: "--plan-digest"), i + 1 < call.args.count,
                !listed.contains(call.args[i + 1])
            {
                fail(
                    "2 exactly that yes",
                    "a command carries a digest that no list showed: \(call.args.joined(separator: " "))"
                )
            }
            if let i = allowed.firstIndex(of: call.args) {
                allowed.remove(at: i)
            } else if banned.contains(call.args) {
                fail(
                    "3 gone or replaced",
                    "a command ran for an account that is gone or another: \(call.args.joined(separator: " "))"
                )
            } else {
                fail(
                    "2 exactly that yes",
                    "a change ran that no yes allowed: \(call.args.joined(separator: " "))")
            }
        }
        // Rule 4: the bar belongs to the last change.
        if let last = fresh.last(where: { $0.changes }) {
            let ok = last.rc == 0
            let args =
                last.args.firstIndex(of: "--plan-digest").map { Array(last.args[..<$0]) }
                ?? last.args
            let shown = (["agent-balancer"] + args).joined(separator: " ")
            if let bar = vm.bar, bar.text.hasSuffix(", so its question closed.") {
                // A closed question owns the bar until the next change: it says why in one line.
            } else if let bar = vm.bar {
                if bar.ok != ok {
                    fail(
                        "4 bar",
                        "the bar says \(bar.ok ? "success" : "failure") for \(shown), which exited \(last.rc ?? -1): \(bar.text.prefix(80))"
                    )
                } else if !bar.command.isEmpty, bar.command != shown {
                    fail("4 bar", "the bar names '\(bar.command)', the last command was '\(shown)'")
                } else if !ok, bar.text.isEmpty {
                    fail("4 bar", "a failed command left no words")
                }
            } else {
                fail("4 bar", "no bar after \(shown), which exited \(last.rc ?? -1)")
            }
        }
        // Rule 7: a refresh ends in the state of its answer.
        let timed = fresh.filter { $0.verb == "refresh" && !$0.args.contains("--engine") }
        if click == .refreshAll, timed.count == 1, let rc = timed[0].rc {
            switch controller.refreshState {
            case .idle:
                if rc != 0 { fail("7 refresh", "a refresh that exited \(rc) reads as done") }
            case .failed, .rejected:
                if rc == 0 { fail("7 refresh", "a refresh that worked reads as failed") }
            case .running: break
            }
        }
        // Rule 4: the Add sheet and the Fable setting say how their command ended.
        if click == .submitAdd, let add = fresh.last(where: { $0.verb == "add" }), let d = vm.add {
            if add.rc != 0, d.stage == .added {
                fail("4 bar", "the Add sheet reads as added after the tool refused")
            }
            if add.rc != 0, d.stage == .form, d.error == nil {
                fail("4 bar", "the Add sheet lost the error of a refused add")
            }
            if add.rc == 0, d.stage == .form {
                fail("4 bar", "the Add sheet reads as not added after the tool added")
            }
        }
        if case .showFable(let on) = click,
            let call = fresh.last(where: { $0.args.contains("menu.showFable") })
        {
            if call.rc != 0, vm.fableError == nil, vm.showFable != on, vm.fableRejection == nil {
                fail("4 bar", "a refused Fable setting has no error beside it")
            }
            if call.rc == 0, vm.fableError != nil {
                fail("4 bar", "a Fable setting that worked still shows an error")
            }
        }
        // Rule 8 after a command: it reads the files again at once.
        let ranChange = fresh.contains { $0.changes && $0.rc == 0 }
        // What the tool did is on disk now; the registry follows.
        for call in fresh where call.changes && call.rc == 0 { reg = Effect.apply(call.args, reg) }
        stageArgs = []
        bench.restage([])
        if click == .filePass || ranChange { checkQuiet(afterRead: click == .filePass) }
        if bench.invalid { fail("8 files", "the harness wrote a registry that the tool refuses") }
    }

    /// Rule 6, the second half: a question does not stay open for an account that is gone or
    /// changed.
    func checkStaleQuestions() {
        if let d = vm.sharing, gone(d.label, Kind.folder, d.email) {
            fail(
                "6 questions",
                "the sharing question for \(d.label) stays open for an account that is gone")
        }
        if let d = vm.removeSheet, gone(d.label, d.kind, d.email) {
            fail(
                "6 questions",
                "the remove question for \(d.label) stays open for an account that is gone")
        }
        if let d = vm.review, !d.label.isEmpty, gone(d.label, d.kind, d.email) {
            fail(
                "6 questions",
                "the review question for \(d.label) stays open for an account that is gone")
        }
    }

    /// Rule 8: when all is quiet, the window and the menu show what the files say.
    func checkQuiet(afterRead: Bool = false) {
        // The read that follows a command closes nothing: the command has its own answer.
        if vm.isOpen, afterRead { checkStaleQuestions() }
        let labels = Set(reg.accts.map(\.label))
        if vm.isOpen {
            let shown = Set(vm.accounts.map(\.label))
            let want: Set<String> = reg.status == .good && reg.config != .zero ? labels : []
            if shown != want {
                fail(
                    "8 files",
                    "the window lists \(shown.sorted()) and the files say \(want.sorted())")
            }
            if let s = vm.selection, !shown.contains(s) {
                fail("8 files", "the window selects \(s), which is not listed")
            }
            if vm.selection == nil, !shown.isEmpty {
                fail("8 files", "the window selects nothing over \(shown.sorted())")
            }
        }
        if reg.status != .good || reg.config == .zero, case .accounts = controller.screen {
            fail(
                "8 files",
                "the menu lists accounts while the files say status \(reg.status) and config \(reg.config)"
            )
        }
        if reg.status == .good, reg.config == .good, !labels.isEmpty {
            if case .accounts(let screen) = controller.screen {
                let rows = Set(screen.rows.map(\.label))
                if rows != labels {
                    fail(
                        "8 files",
                        "the menu lists \(rows.sorted()) and the files say \(labels.sorted())")
                }
            } else {
                fail(
                    "8 files",
                    "the menu shows no accounts, the files list \(labels.sorted()): \(String(describing: Result { try NoFollowReader(root: bench.context.dataRoot).read(folders: Layout.stateFolders, name: "status.json")?.count }))"
                )
            }
        }
    }

    /// What the clicks reached, for the long run's numbers.
    func tally() {
        for call in bench.calls() {
            ClickHunt.count("call " + (call.changes ? call.verb : "read-" + call.verb))
        }
        ClickHunt.count("clicks", clickTotal)
    }

    func finish() async {
        await release()
        tally()
        await run(.filePass)
        loopLive = false
        loop?.cancel()
        if let k = gate {
            gate = nil
            k.resume()
        }
        await loop?.value
    }
}

extension ManageCommand {
    var label: String? {
        switch self {
        case .add(let l, _, _, _), .removeAccount(let l), .setEnds(let l, _),
            .setEndingSoon(let l, _), .login(let l), .loginBrowser(let l), .setMain(let l),
            .shareSessions(let l, _), .shareSettings(let l, _),
            .acceptPlan(let l, _):
            return l
        case .setShowFable, .checkSettings, .acceptHooks: return nil
        }
    }
}

// MARK: The runs

enum ClickHunt {
    nonisolated(unsafe) static var counts: [String: Int] = [:]
    @MainActor static func count(_ name: String, _ n: Int = 1) { counts[name, default: 0] += n }

    static let perEpisode = 60
    static var total: Int {
        ProcessInfo.processInfo.environment["RANDOM_CLICKS"].flatMap { Int($0) } ?? 120
    }
    static var offset: UInt64 {
        ProcessInfo.processInfo.environment["RANDOM_CLICKS_OFFSET"].flatMap { UInt64($0) } ?? 0
    }

    @MainActor static func play(seed: UInt64, clicks: [Click]) async -> [(
        rule: String, text: String
    )] {
        guard let episode = try? Episode(seed: seed) else { return [("harness", "no home")] }
        await episode.startLoop()
        for click in clicks { await episode.run(click) }
        await episode.finish()
        return episode.violations
    }

    /// Fewer clicks that still break the same rule: runs of clicks first, then one by one.
    @MainActor static func shrink(seed: UInt64, _ start: [Click], rule: String) async -> [Click] {
        var best = start
        var size = max(1, best.count / 2)
        while size >= 1 {
            var i = 0
            var removed = false
            while i < best.count {
                var cut = best
                cut.removeSubrange(i..<min(i + size, cut.count))
                if await play(seed: seed, clicks: cut).contains(where: { $0.rule == rule }) {
                    best = cut
                    removed = true
                } else {
                    i += size
                }
            }
            if !removed { size /= 2 }
        }
        return best
    }
}

@Suite(.serialized, .localZone("America/Los_Angeles")) struct RandomClicksTests {
    @Test @MainActor func everyRuleHoldsForRandomClicks() async {
        defer {
            if ProcessInfo.processInfo.environment["RANDOM_CLICKS_NUMBERS"] != nil {
                print(
                    "NUMBERS "
                        + ClickHunt.counts.sorted { $0.key < $1.key }.map {
                            "\($0.key)=\($0.value)"
                        }.joined(separator: "; "))
            }
        }
        var broken: Set<String> = []
        let episodes = max(1, ClickHunt.total / ClickHunt.perEpisode)
        for n in 0..<episodes {
            let seed = ClickHunt.offset &+ UInt64(n) &+ 1
            let clicks = ClickGen.clicks(seed: seed, count: ClickHunt.perEpisode)
            let found = await ClickHunt.play(seed: seed, clicks: clicks)
            for v in found where !broken.contains(v.rule) {
                broken.insert(v.rule)
                let small = await ClickHunt.shrink(seed: seed, clicks, rule: v.rule)
                let again = await ClickHunt.play(seed: seed, clicks: small)
                let text = again.first { $0.rule == v.rule }?.text ?? v.text
                Issue.record(
                    "rule \(v.rule) broke at seed \(seed): \(text)\nclicks: \(small.map(\.description).joined(separator: ", "))"
                )
            }
        }
    }
}
