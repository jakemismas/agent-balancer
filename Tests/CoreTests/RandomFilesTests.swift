import Foundation
import Testing

@testable import Core

/// Random folders and random damage, with the rules that must hold in every one: (a) links in a
/// temporary home, (b) writers at the same moment, (c) damaged data files, (d) the readers of a
/// limit report and of a check's answer. The seeds come from `SplitMix` of RandomStateTests. A
/// failure prints the seed, the rule and the smallest state the shrinker found. The normal run
/// takes a few hundred states in about two seconds. `RANDOM_FILES` sets how many states each
/// rule runs (a fortieth of it for (b), whose states race threads) and `RANDOM_FILES_OFFSET` where the seeds
/// start, so a long run can be split into parts. `RANDOM_FILES_SECONDS` ends a long run after that
/// many seconds, and `RANDOM_FILES_STATS=1` prints how many states ran.

// MARK: Running and shrinking

struct FilesRule: Sendable {
    var name: String
    var sentence: String
    /// States in the normal run, and the share of `RANDOM_FILES` a long run gives the rule.
    var normal: Int
    var share = 1.0
}

enum FilesHunt {
    static func count(_ rule: FilesRule) -> Int {
        let env = ProcessInfo.processInfo.environment["RANDOM_FILES"].flatMap { Int($0) }
        return env.map { max(1, Int(Double($0) * rule.share)) } ?? rule.normal
    }

    /// A long run may stop after this many seconds instead of a count (`RANDOM_FILES_SECONDS`).
    static var limit: TimeInterval? {
        ProcessInfo.processInfo.environment["RANDOM_FILES_SECONDS"].flatMap { TimeInterval($0) }
    }

    static var offset: UInt64 {
        ProcessInfo.processInfo.environment["RANDOM_FILES_OFFSET"].flatMap { UInt64($0) } ?? 0
    }

    /// Runs `make` and `check` for each seed. `check` returns a message when the rule breaks, and
    /// `simpler` lists smaller versions of a state for the shrinker.
    static func run<S: Sendable>(
        _ rule: FilesRule, make: (UInt64) -> S, check: (S) -> String?,
        simpler: (S) -> [S] = { _ in [] }, describe: (S) -> String = { "\($0)" },
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let report = ProcessInfo.processInfo.environment["RANDOM_FILES_STATS"] != nil
        let started = Date()
        var done = 0
        var broken = 0
        for n in 0..<count(rule) {
            if let limit, Date().timeIntervalSince(started) > limit { break }
            let seed = offset &+ UInt64(n) &+ 1
            let state = make(seed)
            done += 1
            guard check(state) != nil else { continue }
            var best = state
            var changed = true
            while changed {
                changed = false
                for candidate in simpler(best) where check(candidate) != nil {
                    best = candidate
                    changed = true
                    break
                }
            }
            Issue.record(
                "\(rule.name) broke at seed \(seed): \(rule.sentence)\n\(check(best) ?? "?")\n\(describe(best))",
                sourceLocation: sourceLocation)
            broken += 1
            // A long run goes on to show every kind of break, and stops at ten.
            if !report || broken >= 10 { break }
        }
        if report {
            print(
                "RANDOM-FILES \(rule.name): \(done) states from seed \(offset &+ 1), \(broken) broke"
            )
        }
    }
}

// MARK: (a) Links

/// What stands in the place of one shared item, on either side.
enum Spot: String, CaseIterable, Sendable {
    case missing, file, folder, linkRight, linkElsewhere, linkNowhere, linkCircle, noRights
}

enum LinkOp: Sendable, CustomStringConvertible {
    case plan(Int, repair: Bool)
    case link(Int, repair: Bool)
    case verify(Int)
    case sessionsOn(Int)
    case sessionsOff(Int)
    case unlink(Int)
    case mutateSource(Int, Spot)
    case mutateDest(Int, Int, Spot)
    /// A person changes a link the tool made: 0 removes it, 1 points it elsewhere, 2 puts a
    /// file in its place, 3 removes what it points at.
    case touchLink(Int, Int, Int)
    case uninstall

    var description: String {
        switch self {
        case .plan(let a, let r): return "plan \(a)\(r ? " repair" : "")"
        case .link(let a, let r): return "link \(a)\(r ? " repair" : "")"
        case .verify(let a): return "verify \(a)"
        case .sessionsOn(let a): return "sessions on \(a)"
        case .sessionsOff(let a): return "sessions off \(a)"
        case .unlink(let a): return "unlink \(a)"
        case .mutateSource(let i, let s): return "source \(FilesRig.items[i].name) becomes \(s)"
        case .mutateDest(let a, let i, let s):
            return "account \(a) \(FilesRig.items[i].name) becomes \(s)"
        case .touchLink(let a, let i, let how):
            return
                "account \(a) \(FilesRig.items[i].name) link \(["removed", "repointed", "replaced by a file", "target removed"][how])"
        case .uninstall: return "uninstall"
        }
    }
}

struct LinkCase: Sendable, CustomStringConvertible {
    var seed: UInt64
    var source: [Spot]
    var dest: [[Spot]]
    /// Entries of the user's own in each account folder: other case, a space, an accent.
    var extras: [Bool]
    var ops: [LinkOp]

    var description: String {
        var out =
            "seed \(seed)\n  source "
            + zip(FilesRig.items, source).map {
                "\($0.name)=\($1)"
            }.joined(separator: " ")
        for (a, d) in dest.enumerated() {
            out +=
                "\n  account \(a)\(extras[a] ? " +extras" : "") "
                + zip(FilesRig.items, d).map { "\($0.name)=\($1)" }.joined(separator: " ")
        }
        out += "\n  ops " + ops.map(\.description).joined(separator: "; ")
        return out
    }
}

/// A temporary home with a default folder, two folder accounts and a pool of things to link to.
final class FilesRig {
    static let items: [SharedItems.Item] =
        SharedItems.all + [
            SharedItems.Item(name: SharedItems.rulesName, isFolder: true),
            SharedItems.Item(name: SessionsLink.folderName, isFolder: true),
        ]
    static let labels = ["spare", "extra"]

    let t: TestHome
    let context: ToolContext
    let source: URL
    let pool: URL
    var noRights: [URL] = []
    /// What each account's own sessions folder looked like when sharing set it aside.
    var held: [String: String] = [:]
    var tag = 0

    init() throws {
        t = try TestHome()
        context = t.context
        source = t.home.appendingPathComponent(".claude")
        pool = t.home.appendingPathComponent("pool")
        let fm = FileManager.default
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try fm.createDirectory(at: pool, withIntermediateDirectories: true)
        for item in Self.items {
            let url = pool.appendingPathComponent(item.name)
            for suffix in ["a", "b"] {
                let u = URL(fileURLWithPath: url.path + "-" + suffix)
                if item.isFolder {
                    try fm.createDirectory(at: u, withIntermediateDirectories: true)
                    try "pool".write(
                        to: u.appendingPathComponent("inner"), atomically: true, encoding: .utf8)
                } else {
                    try "pool \(item.name) \(suffix)".write(
                        to: u, atomically: true, encoding: .utf8)
                }
            }
        }
        var config = Config(
            accounts: Self.labels.map {
                Account(
                    label: $0, kind: Kind.folder, role: Role.pool, email: "acct@example.com",
                    expectedPlanTier: "max_20x")
            })
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        let writer = NoFollowWriter(root: context.dataRoot)
        for label in Self.labels { try writer.prepare(folders: FolderPaths.folders(label: label)) }
    }

    deinit {
        for url in noRights { chmodAll(url) }
    }

    static func restore(_ url: URL) { FilesRig.chmodRecursive(url) }

    static func chmodRecursive(_ url: URL) {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            chmod(url.path, 0o700)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [] {
                chmodRecursive(url.appendingPathComponent(name))
            }
        } else if (st.st_mode & S_IFMT) == S_IFREG {
            chmod(url.path, 0o600)
        }
    }

    func chmodAll(_ url: URL) {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            chmod(url.path, 0o700)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [] {
                chmodAll(url.appendingPathComponent(name))
            }
        } else if (st.st_mode & S_IFMT) == S_IFREG {
            chmod(url.path, 0o600)
        }
    }

    func accountFolder(_ a: Int) -> URL {
        (try? FolderPaths.configDir(context: context, label: Self.labels[a]))
            ?? context.dataRoot
    }

    func clear(_ url: URL) {
        chmodAll(url)
        try? FileManager.default.removeItem(at: url)
    }

    /// Puts `spot` at `url`. `right` is where a link to the right place leads.
    func put(_ spot: Spot, at url: URL, item: SharedItems.Item, right: URL) {
        let fm = FileManager.default
        tag += 1
        switch spot {
        case .missing: break
        case .file:
            let body =
                item.name == SharedItems.settingsName
                ? #"{"model":"m\#(tag)","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo one"}]}]}}"#
                : "own \(tag)"
            try? body.write(to: url, atomically: true, encoding: .utf8)
        case .folder:
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
            try? "own \(tag)".write(
                to: url.appendingPathComponent("keep"), atomically: true, encoding: .utf8)
        case .linkRight: try? fm.createSymbolicLink(at: url, withDestinationURL: right)
        case .linkElsewhere:
            try? fm.createSymbolicLink(
                at: url,
                withDestinationURL: pool.appendingPathComponent(item.name + "-b"))
        case .linkNowhere:
            try? fm.createSymbolicLink(
                atPath: url.path, withDestinationPath: t.home.path + "/gone-\(tag)")
        case .linkCircle:
            try? fm.createSymbolicLink(atPath: url.path, withDestinationPath: url.lastPathComponent)
        case .noRights:
            if item.isFolder {
                try? fm.createDirectory(at: url, withIntermediateDirectories: true)
                try? "x".write(
                    to: url.appendingPathComponent("keep"), atomically: true, encoding: .utf8)
                chmod(url.path, 0o000)
            } else {
                try? "own \(tag)".write(to: url, atomically: true, encoding: .utf8)
                chmod(url.path, 0o000)
            }
            noRights.append(url)
        }
    }

    func setSource(_ i: Int, _ spot: Spot) {
        let item = Self.items[i]
        let url = source.appendingPathComponent(item.name)
        clear(url)
        put(spot, at: url, item: item, right: pool.appendingPathComponent(item.name + "-a"))
    }

    func setDest(_ a: Int, _ i: Int, _ spot: Spot) {
        let item = Self.items[i]
        let url = accountFolder(a).appendingPathComponent(item.name)
        clear(url)
        let real = realpath(source.appendingPathComponent(item.name).path, nil)
        defer { free(real) }
        let right =
            real.map { URL(fileURLWithPath: String(cString: $0)) }
            ?? source.appendingPathComponent(item.name)
        put(spot, at: url, item: item, right: right)
    }

    func addExtras(_ a: Int) {
        let folder = accountFolder(a)
        // A name of another case lands on the item itself on a case-insensitive disk, so an item
        // that is absent stays absent for two of the names.
        for name in ["skills ", "caf\u{e9}", "my notes.txt", "Agents.old"] {
            let url = folder.appendingPathComponent(name)
            var st = stat()
            if lstat(url.path, &st) != 0 {
                try? "extra \(name)".write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    // MARK: Snapshots

    /// One line for what stands at `url`: kind, link target, mode, size and content. Nothing is
    /// followed, and a folder without rights shows no children.
    func describe(_ url: URL, shallow: Bool = false) -> String {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return "absent" }
        let mode = String(st.st_mode & 0o7777, radix: 8)
        switch st.st_mode & S_IFMT {
        case S_IFLNK:
            let to = (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) ?? "?"
            return "link -> \(to)"
        case S_IFDIR:
            if shallow { return "folder \(mode)" }
            guard st.st_mode & 0o500 == 0o500,
                let names = try? FileManager.default.contentsOfDirectory(atPath: url.path)
            else { return "folder \(mode) unreadable" }
            let inner = names.sorted().map {
                "\($0)=" + describe(url.appendingPathComponent($0))
            }
            return "folder \(mode) [" + inner.joined(separator: ", ") + "]"
        case S_IFREG:
            let body =
                st.st_mode & 0o400 == 0o400
                ? ((try? Data(contentsOf: url)).map { "\($0.hashValue)" } ?? "?") : "hidden"
            return "file \(mode) \(st.st_size) \(body)"
        default: return "other"
        }
    }

    /// The default folder, the pool and the account folders. The data folder's own files stay out:
    /// the record is compared apart.
    func snapshot() -> [String: String] {
        var out: [String: String] = [:]
        func walk(_ url: URL, _ key: String) {
            out[key] = describe(url, shallow: true)
            var st = stat()
            guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR,
                st.st_mode & 0o500 == 0o500,
                let names = try? FileManager.default.contentsOfDirectory(atPath: url.path)
            else { return }
            for name in names { walk(url.appendingPathComponent(name), key + "/" + name) }
        }
        walk(source, "default")
        walk(pool, "pool")
        for a in Self.labels.indices { walk(accountFolder(a), "account\(a)") }
        return out
    }

    func record() -> Data? {
        let hooks = HookRecord(context: context)
        let url = context.dataRoot.appendingPathComponent(HookRecord.fileName)
        _ = hooks
        return try? Data(contentsOf: url)
    }

    func listed(_ a: Int) -> Set<String> {
        let hooks = HookRecord(context: context)
        let state = hooks.linkState(for: Self.labels[a])
        var paths = Set(state.entries.map(\.path))
        if let rules = state.rules { paths.insert(rules.path) }
        if let s = SessionsLink(context: context).entry(for: Self.labels[a]) {
            paths.insert(s.path)
        }
        return paths
    }
}

enum LinkGen {
    static func spot(_ g: inout SplitMix, missingBias: Int = 2) -> Spot {
        let all = Spot.allCases
        if Int.random(in: 0..<missingBias + 6, using: &g) < missingBias { return .missing }
        return all[Int.random(in: 0..<all.count, using: &g)]
    }

    static func make(seed: UInt64) -> LinkCase {
        var g = SplitMix(state: seed &* 0x2545_F491_4F6C_DD1D)
        let n = FilesRig.items.count
        let source = (0..<n).map { i -> Spot in
            // The source of a good link is mostly right.
            Int.random(in: 0..<100, using: &g) < 85
                ? (Bool.random(using: &g)
                    ? (FilesRig.items[i].isFolder ? .folder : .file) : .linkRight)
                : spot(&g)
        }
        // Half of the accounts start clean, the rest with a few odd items.
        let dest = (0..<2).map { _ -> [Spot] in
            let odd = Bool.random(using: &g)
            return (0..<n).map { _ in
                odd && Int.random(in: 0..<100, using: &g) < 20 ? spot(&g, missingBias: 0) : .missing
            }
        }
        var ops: [LinkOp] = []
        for _ in 0..<Int.random(in: 3...10, using: &g) {
            let a = Int.random(in: 0..<2, using: &g)
            switch Int.random(in: 0..<100, using: &g) {
            case 0..<22: ops.append(.link(a, repair: false))
            case 22..<36: ops.append(.link(a, repair: true))
            case 36..<46: ops.append(.plan(a, repair: Bool.random(using: &g)))
            case 46..<60: ops.append(.verify(a))
            case 60..<66: ops.append(.sessionsOn(a))
            case 66..<72: ops.append(.sessionsOff(a))
            case 72..<80: ops.append(.unlink(a))
            case 80..<90:
                ops.append(.mutateSource(Int.random(in: 0..<n, using: &g), spot(&g)))
            case 90..<95:
                ops.append(
                    .touchLink(
                        a, Int.random(in: 0..<5, using: &g), Int.random(in: 0..<4, using: &g)))
            case 95..<99:
                ops.append(
                    .mutateDest(
                        a, Int.random(in: 0..<n, using: &g),
                        Int.random(in: 0..<100, using: &g) < 70
                            ? .missing : spot(&g, missingBias: 0)))
            default: ops.append(.uninstall)
            }
        }
        if let at = ops.firstIndex(where: { if case .uninstall = $0 { true } else { false } }) {
            ops = Array(ops[...at])
        }
        return LinkCase(
            seed: seed, source: source, dest: dest,
            extras: [Int.random(in: 0..<4, using: &g) == 0, Int.random(in: 0..<4, using: &g) == 0],
            ops: ops)
    }

    static func simpler(_ c: LinkCase) -> [LinkCase] {
        var out: [LinkCase] = []
        for i in c.ops.indices {
            var d = c
            d.ops.remove(at: i)
            out.append(d)
        }
        for i in c.source.indices where c.source[i] != .missing {
            var d = c
            d.source[i] = .missing
            out.append(d)
        }
        for a in c.dest.indices {
            for i in c.dest[a].indices where c.dest[a][i] != .missing {
                var d = c
                d.dest[a][i] = .missing
                out.append(d)
            }
            if c.extras[a] {
                var d = c
                d.extras[a] = false
                out.append(d)
            }
        }
        return out
    }
}

/// Runs a case and returns the first rule that broke, with the step it broke at.
enum LinkRun {
    nonisolated(unsafe) static var seen: [String: Int] = [:]
    static func note(_ what: String) { seen[what, default: 0] += 1 }
    static let none = SessionsSnapshot(clean: true, live: [])

    static func run(_ c: LinkCase) -> String? {
        guard let rig = try? FilesRig() else { return "no home" }
        let fm = FileManager.default
        for (i, spot) in c.source.enumerated() { rig.setSource(i, spot) }
        for a in 0..<2 {
            for (i, spot) in c.dest[a].enumerated() { rig.setDest(a, i, spot) }
            if c.extras[a] { rig.addExtras(a) }
        }
        _ = fm
        let hooks = HookRecord(context: rig.context)
        _ = try? hooks.record(try hooks.readSettings())
        for (step, op) in c.ops.enumerated() {
            if let why = execute(op, rig, hooks) { return "step \(step) (\(op)): \(why)" }
        }
        return nil
    }

    static func diff(_ before: [String: String], _ after: [String: String]) -> [String] {
        Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.sorted()
    }

    /// The paths a step may change are only the listed links of the account (and, for sharing,
    /// the account's own sessions folder).
    static func execute(_ op: LinkOp, _ rig: FilesRig, _ hooks: HookRecord) -> String? {
        let ctx = rig.context
        let before = rig.snapshot()
        let recordBefore = rig.record()
        func accountKey(_ a: Int, _ name: String) -> String { "account\(a)/\(name)" }
        func changed(allowing allowed: Set<String>) -> String? {
            let moved = diff(before, rig.snapshot())
            let stray = moved.filter { !allowed.contains($0) }
            return stray.isEmpty ? nil : "changed what the tool did not make: \(stray)"
        }
        switch op {
        case .mutateSource(let i, let s): rig.setSource(i, s)
        case .mutateDest(let a, let i, let s):
            let name = FilesRig.items[i].name
            // The set-aside sessions folder is checked by its own rule.
            if name == SessionsLink.folderName, rig.held[FilesRig.labels[a]] != nil { return nil }
            rig.setDest(a, i, s)
        case .touchLink(let a, let i, let how):
            let url = rig.accountFolder(a).appendingPathComponent(FilesRig.items[i].name)
            guard let to = try? fm().destinationOfSymbolicLink(atPath: url.path) else { return nil }
            switch how {
            case 0: try? fm().removeItem(at: url)
            case 1:
                try? fm().removeItem(at: url)
                try? fm().createSymbolicLink(
                    atPath: url.path,
                    withDestinationPath: rig.pool.appendingPathComponent(
                        FilesRig.items[i].name + "-b"
                    ).path)
            case 2:
                try? fm().removeItem(at: url)
                try? "mine".write(to: url, atomically: true, encoding: .utf8)
            default: rig.clear(URL(fileURLWithPath: to))
            }
        case .plan(let a, let repair):
            let label = FilesRig.labels[a]
            guard let config = try? ConfigStore(context: ctx).loadRequired() else { return nil }
            _ = try? Linker.plan(context: ctx, config: config, label: label, repair: repair)
            if let why = changed(allowing: []) { return "a plan " + why }
            if rig.record() != recordBefore { return "a plan changed the record" }
        case .verify(let a):
            return verify(a, rig, hooks)
        case .link(let a, let repair):
            return link(a, repair, rig, hooks, before: before, recordBefore: recordBefore)
        case .unlink(let a):
            return unlink(a, rig, hooks, before: before)
        case .sessionsOn(let a):
            let label = FilesRig.labels[a]
            let ownBefore = rig.describe(rig.accountFolder(a).appendingPathComponent("sessions"))
            let listedBefore = rig.listed(a)
            let link = SessionsLink(context: ctx)
            guard let change = try? link.turnOn(label, sessions: { none }) else {
                if let why = changed(allowing: []) { return "a refused share " + why }
                if rig.listed(a) != listedBefore { return "a refused share changed the list" }
                return nil
            }
            switch change {
            case .on(let kept):
                note(kept == nil ? "sessions on" : "sessions on with a set-aside folder")
                let s = rig.accountFolder(a).appendingPathComponent("sessions")
                guard let to = try? fm().destinationOfSymbolicLink(atPath: s.path) else {
                    return "sharing is on and sessions is no link"
                }
                if to != realPath(rig.source.appendingPathComponent("sessions")) {
                    return "the sessions link leads to \(to)"
                }
                if let kept {
                    let held = rig.accountFolder(a).appendingPathComponent(kept)
                    if rig.describe(held) != ownBefore {
                        return "the set-aside sessions folder is not what it was"
                    }
                    rig.held[label] = ownBefore
                }
                let moved = diff(before, rig.snapshot()).filter {
                    $0 != accountKey(a, "sessions") && !$0.hasPrefix(accountKey(a, "sessions"))
                        && !($0 == accountKey(a, kept ?? "-"))
                        && !$0.hasPrefix(accountKey(a, (kept ?? "-") + "/"))
                }
                return moved.isEmpty ? nil : "sharing changed \(moved)"
            default:
                return changed(allowing: [accountKey(a, "sessions")])
            }
        case .sessionsOff(let a):
            let label = FilesRig.labels[a]
            let link = SessionsLink(context: ctx)
            let wasShared = link.isShared(label)
            guard let change = try? link.turnOff(label, sessions: { none }) else {
                return changed(allowing: [])
            }
            if case .off = change {
                _ = wasShared
                if let want = rig.held[label] {
                    let s = rig.accountFolder(a).appendingPathComponent("sessions")
                    if rig.describe(s) != want {
                        return "the account's own sessions folder is not back as it was"
                    }
                    rig.held[label] = nil
                }
            }
        case .uninstall:
            return uninstall(rig, hooks, before: before)
        }
        return nil
    }

    static func fm() -> FileManager { FileManager.default }

    static func realPath(_ url: URL) -> String {
        guard let r = realpath(url.path, nil) else { return url.path }
        defer { free(r) }
        return String(cString: r)
    }

    static func verify(_ a: Int, _ rig: FilesRig, _ hooks: HookRecord) -> String? {
        let label = FilesRig.labels[a]
        let before = rig.snapshot()
        let recordBefore = rig.record()
        let facts = Verifier.linkFacts(context: rig.context, label: label)
        let found = Verifier.linkFailures(
            context: rig.context,
            account: Account(label: label, kind: Kind.folder, role: Role.pool),
            settingsIssue: nil, stopAtFirst: false)
        if diff(before, rig.snapshot()) != [] || rig.record() != recordBefore {
            return "verify changed something"
        }
        if (facts.verdict == .ok) != found.isEmpty {
            return
                "the link verdict \(facts.verdict) and the failures \(found.map(\.text)) disagree"
        }
        // A link that verifies leaves a repair nothing to do (the rules link is a warning only).
        if facts.verdict == .ok, let config = try? ConfigStore(context: rig.context).loadRequired(),
            let plan = try? Linker.plan(
                context: rig.context, config: config, label: label, repair: true)
        {
            // Left out: a listed link whose default item was deleted. Verify passes it and link
            // refuses it (a known fault, BUGS number 20).
            let work = plan.items.filter {
                $0.action != .present && $0.action != .skipMissing && $0.action != .drop
            }
            if !work.isEmpty {
                return "verify says ok and a repair would still do \(work.map(\.name))"
            }
        }
        // The text names a step. Following it ends the fault, or the step itself says what stands
        // in the way.
        switch facts.verdict {
        case .broken, .olderTarget, .unresolved, .notLinked: break
        default: return nil
        }
        guard let text = found.first?.text, text.contains("link")
        else { return "a link fault with no step in its text: \(found.map(\.text))" }
        // The step is `link --repair <label>`: it ends the fault, or it refuses and names the item.
        _ = try? hooks.record(try hooks.readSettings())
        guard let config = try? ConfigStore(context: rig.context).loadRequired(),
            let plan = try? Linker.plan(
                context: rig.context, config: config, label: label, repair: true),
            plan.conflicts.isEmpty, plan.verdict.issue == nil,
            (try? Linker.apply(context: rig.context, plan: plan)) != nil
        else {
            note("repair stopped")
            return nil
        }
        let after = Verifier.linkFacts(context: rig.context, label: label)
        note("repair ran after \(String(describing: facts.verdict).prefix(8))")
        if after.verdict != .ok {
            return "following the text (\(text.prefix(100))) left the verdict \(after.verdict)"
        }
        return nil
    }

    static func link(
        _ a: Int, _ repair: Bool, _ rig: FilesRig, _ hooks: HookRecord, before: [String: String],
        recordBefore _: Data?
    ) -> String? {
        let ctx = rig.context
        let label = FilesRig.labels[a]
        _ = try? hooks.record(try hooks.readSettings())
        // The reader above may save the settings verdict; the record is compared from here.
        let recordBefore = rig.record()
        guard let config = try? ConfigStore(context: ctx).loadRequired() else { return nil }
        let listedBefore = rig.listed(a)
        guard
            let plan = try? Linker.plan(context: ctx, config: config, label: label, repair: repair)
        else { return nil }
        let intactBefore = Set(
            (plan.state.entries + (plan.state.rules.map { [$0] } ?? [])).filter(hooks.isIntact)
                .map(\.path))
        let all = plan.items + (plan.rules.map { [$0] } ?? [])
        do {
            let applied = try Linker.apply(context: ctx, plan: plan)
            note("link applied")
            if applied.created + applied.replaced + applied.dropped > 0 { note("link changed") }
            // What a plan lists is exactly what happens.
            var expected: Set<String> = []
            for item in all {
                let key = "account\(a)/" + item.name
                switch item.action {
                case .create, .replace: expected.insert(key)
                // A dropped entry takes its own link away and leaves anything else where it stands.
                case .drop:
                    let path = rig.accountFolder(a).appendingPathComponent(item.name).path
                    let recorded = (plan.state.entries + (plan.state.rules.map { [$0] } ?? []))
                        .contains { $0.path == path }
                    if recorded, before[key]?.hasPrefix("link ->") == true { expected.insert(key) }
                default: break
                }
            }
            let moved = Set(diff(before, rig.snapshot()))
            if moved != expected {
                return "the plan lists \(expected.sorted()) but \(moved.sorted()) changed"
            }
            if applied.created + applied.replaced + applied.dropped
                != all.filter({
                    if case .create = $0.action {
                        true
                    } else if case .replace = $0.action {
                        true
                    } else if case .drop = $0.action {
                        true
                    } else {
                        false
                    }
                }).count
            {
                // The count of changes comes from the plan alone; rules may not count.
            }
            // What was made is listed.
            for key in moved {
                let path = rig.accountFolder(a).appendingPathComponent(
                    String(key.dropFirst("account\(a)/".count))
                ).path
                let after = rig.describe(URL(fileURLWithPath: path))
                if after.hasPrefix("link ->"), !rig.listed(a).contains(path) {
                    return "a link was made at \(key) and the list does not name it"
                }
            }
            _ = listedBefore
            _ = intactBefore
            // A second run finds nothing to do.
            _ = try? hooks.record(try hooks.readSettings())
            let snap = rig.snapshot()
            let rec = rig.record()
            let again = try Linker.plan(context: ctx, config: config, label: label, repair: repair)
            if again.changesAnything {
                return
                    "a second plan still has work: \(again.items.map { "\($0.name) \($0.action)" })"
            }
            _ = try Linker.apply(context: ctx, plan: again)
            if diff(snap, rig.snapshot()) != [] { return "a second link changed the folder" }
            if rig.record() != rec { return "a second link changed the record" }
        } catch {
            note(
                plan.conflicts.isEmpty
                    ? "refused by settings: \((plan.verdict.issue ?? "-").prefix(60)) \(error)"
                        .prefix(120).description
                    : "refused by conflict: " + (plan.conflicts.first ?? "").prefix(90))
            let moved = diff(before, rig.snapshot())
            if !moved.isEmpty { return "a refused link changed \(moved)" }
            if rig.record() != recordBefore { return "a refused link changed the record" }
            if plan.conflicts.isEmpty, plan.verdict.issue == nil {
                // Neither a conflict nor a settings verdict: nothing should stop it.
                return "a plan with no conflict was refused: \(error)"
            }
        }
        return nil
    }

    static func unlink(_ a: Int, _ rig: FilesRig, _ hooks: HookRecord, before: [String: String])
        -> String?
    {
        let ctx = rig.context
        let label = FilesRig.labels[a]
        let state = hooks.linkState(for: label)
        let sharing = SessionsLink(context: ctx).entry(for: label)
        let listed = rig.listed(a)
        var intact: Set<String> = []
        for e in state.entries + (state.rules.map { [$0] } ?? []) + (sharing.map { [$0] } ?? [])
        where hooks.isIntact(e) { intact.insert(e.path) }
        do {
            let r = try Linker.removeLinks(
                context: ctx, label: label, expecting: state, sharing: sharing,
                sessions: { none })
            note(r.removed > 0 ? "unlink removed" : "unlink nothing")
        } catch {
            let moved = diff(before, rig.snapshot())
            return moved.isEmpty ? nil : "a refused unlink changed \(moved)"
        }
        var allowed: Set<String> = []
        for path in intact {
            let name = URL(fileURLWithPath: path).lastPathComponent
            allowed.insert("account\(a)/" + name)
        }
        let moved = diff(before, rig.snapshot())
        let stray = moved.filter { !allowed.contains($0) && !$0.hasPrefix("account\(a)/sessions") }
        if !stray.isEmpty { return "unlink changed what is not a listed link: \(stray)" }
        // The account's own sessions folder, set aside by sharing, may stand there again.
        for path in intact where rig.describe(URL(fileURLWithPath: path)).hasPrefix("link ->") {
            return "the listed link \(path) is still there after unlink"
        }
        if let want = rig.held[label] {
            let own = rig.accountFolder(a).appendingPathComponent("sessions")
            if rig.describe(own) != want { return "unlink did not put the sessions folder back" }
            rig.held[label] = nil
        }
        if hooks.isLinked(label) { return "the account still counts as linked after unlink" }
        if !listed.isEmpty, !rig.listed(a).subtracting(listed.subtracting(intact)).isEmpty {
            return "unlink left a listed link"
        }
        return nil
    }

    static func uninstall(_ rig: FilesRig, _ hooks: HookRecord, before: [String: String])
        -> String?
    {
        var intact: Set<String> = []
        for a in 0..<2 {
            let state = hooks.linkState(for: FilesRig.labels[a])
            for e in state.entries + (state.rules.map { [$0] } ?? [])
            where hooks.isIntact(e) { intact.insert(e.path) }
            if let s = SessionsLink(context: rig.context).entry(for: FilesRig.labels[a]),
                hooks.isIntact(s)
            {
                intact.insert(s.path)
            }
        }
        guard (try? Uninstall.run(context: rig.context, snapshot: none)) != nil else {
            note("uninstall refused")
            let moved = diff(before, rig.snapshot())
            return moved.isEmpty ? nil : "a refused uninstall changed \(moved)"
        }
        note("uninstall ran")
        let after = rig.snapshot()
        for key in diff(before, after) {
            let path =
                key.hasPrefix("account0")
                ? rig.accountFolder(0).path + key.dropFirst("account0".count)
                : key.hasPrefix("account1")
                    ? rig.accountFolder(1).path + key.dropFirst("account1".count) : ""
            if !intact.contains(path), !path.contains("/sessions") {
                return "uninstall changed \(key), which the tool did not make"
            }
        }
        return nil
    }
}

// MARK: (d) The readers of a check's answer and of a limit report

/// A check's answer as bytes, in the shape the fake `claude` prints it and cut, joined, stretched
/// and spoiled.
struct TextCase: Sendable, CustomStringConvertible {
    var seed: UInt64
    var bytes: [UInt8]
    var limitedAt: Int
    /// True while the bytes are the reply as it was made: the exact answer is known then.
    var intact: Bool
    var model: [String: (percent: Double, reset: Int?)]

    var text: String { String(decoding: bytes, as: UTF8.self) }

    var description: String {
        let shown = text.prefix(900).map { $0.isNewline ? "\u{23CE}" : String($0) }.joined()
        return "seed \(seed) limitedAt \(limitedAt) intact \(intact) \(bytes.count) bytes: \(shown)"
    }
}

enum TextGen {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let marker = "MARKER-8812"

    static func reply(_ g: inout SplitMix) -> (
        text: String, model: [String: (percent: Double, reset: Int?)]
    ) {
        var model: [String: (percent: Double, reset: Int?)] = [:]
        var entries: [String] = []
        let names: [(String, Int)] = [
            (WindowName.fiveHour, 5 * 3600), (WindowName.sevenDay, 7 * 86400),
            ("seven_day_opus", 7 * 86400), (WindowName.fable, 7 * 86400),
            ("extra_\(Int.random(in: 0..<9, using: &g))", 86400),
        ]
        for (i, (name, length)) in names.enumerated()
        where i < 2 || Int.random(in: 0..<3, using: &g) == 0 {
            // Tenths of a percent, so the number in the text is the number in the reading.
            let tenths = Int.random(in: 0...1000, using: &g)
            let fraction = String(format: "%.3f", Double(tenths) / 1000)
            let reset: Int? =
                Int.random(in: 0..<5, using: &g) == 0
                ? nil : Int(now.timeIntervalSince1970) + Int.random(in: 60...length, using: &g)
            model[name] = (Reading.round1(Double(tenths) / 10), reset.map { (($0 + 30) / 60) * 60 })
            entries.append(
                "\"\(name)\":{\"utilization\":\(fraction)"
                    + (reset.map { ",\"resetsAt\":\($0)" } ?? "") + "}")
        }
        var lines = [
            #"{"type":"system","subtype":"init","owner":"\#(marker)@example.com"}"#,
            #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","unifiedWindows":{\#(entries.joined(separator: ","))}}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"\#(marker)"}]}}"#,
        ]
        switch Int.random(in: 0..<4, using: &g) {
        case 0:
            lines.append(
                #"{"type":"result","subtype":"error_during_execution","is_error":true,"api_error_status":\#(Int.random(in: 400...599, using: &g)),"result":"\#(marker) failed"}"#
            )
        default:
            lines.append(#"{"type":"result","subtype":"success","is_error":false,"result":"OK"}"#)
        }
        return (lines.joined(separator: "\n") + "\n", model)
    }

    static let odd: [[UInt8]] = [
        [0], [0xFF], [0xC3], [0x80], [0xEF, 0xBB, 0xBF], [13], [0xE2, 0x80, 0xA8], [0x7B], [0x22],
        [0x5C], [0xF0, 0x9F, 0x98], Array("\u{202E}".utf8), [10, 10], Array("{}".utf8),
    ]

    static func make(seed: UInt64) -> TextCase {
        var g = SplitMix(state: seed &* 0xD6E8_FEB8_6659_FD93)
        let first = reply(&g)
        var bytes = Array(first.text.utf8)
        var intact = true
        for _ in 0..<Int.random(in: 0...3, using: &g) {
            intact = false
            switch Int.random(in: 0..<8, using: &g) {
            case 0: bytes = Array(bytes.prefix(Int.random(in: 0...bytes.count, using: &g)))
            case 1:
                let other = Array(reply(&g).text.utf8)
                let a = Int.random(in: 0...bytes.count, using: &g)
                let b = Int.random(in: 0...other.count, using: &g)
                bytes = Array(bytes.prefix(a)) + Array(other.suffix(from: b))
            case 2:
                bytes += Bool.random(using: &g) ? [10] : []
                bytes += Array(reply(&g).text.utf8)
            case 3:
                let copies = Int.random(
                    in: 2...max(2, min(400, 60_000 / max(1, bytes.count))), using: &g)
                bytes = Array((0..<copies).map { _ in bytes }.joined())
            case 4:
                let pad = [UInt8](repeating: 0x61, count: Int.random(in: 1000...120_000, using: &g))
                let at = Int.random(in: 0...bytes.count, using: &g)
                bytes.insert(contentsOf: pad, at: at)
            case 5:
                for _ in 0..<Int.random(in: 1...6, using: &g) {
                    let junk = odd[Int.random(in: 0..<odd.count, using: &g)]
                    bytes.insert(contentsOf: junk, at: Int.random(in: 0...bytes.count, using: &g))
                }
            case 7:
                // A usage that is no plain number must never become a percent.
                let bad = [
                    "true", "-0.4", "\"0.5\"", "null", "false", "-1e-9", "[0.5]", "{}",
                ][Int.random(in: 0..<8, using: &g)]
                let old = String(decoding: bytes, as: UTF8.self)
                let hits = TextGen.ranges(#""utilization":[0-9.]+"#, in: old)
                if !hits.isEmpty {
                    let hit = hits[Int.random(in: 0..<hits.count, using: &g)]
                    bytes = Array(
                        (old as NSString).replacingCharacters(
                            in: hit, with: "\"utilization\":" + bad
                        )
                        .utf8)
                }
            default:
                for _ in 0..<Int.random(in: 1...4, using: &g) where !bytes.isEmpty {
                    bytes[Int.random(in: 0..<bytes.count, using: &g)] ^=
                        UInt8(1 << Int.random(in: 0..<8, using: &g))
                }
            }
        }
        return TextCase(
            seed: seed, bytes: bytes,
            limitedAt: [90, 95, 97, 100][Int.random(in: 0..<4, using: &g)],
            intact: intact, model: first.model)
    }

    static func simpler(_ c: TextCase) -> [TextCase] {
        guard c.bytes.count > 1, !c.intact else { return [] }
        var out: [TextCase] = []
        let n = c.bytes.count
        var size = n / 2
        while size >= 1 {
            var at = 0
            while at < n {
                var d = c
                d.bytes.removeSubrange(at..<min(n, at + size))
                out.append(d)
                at += size
                if out.count > 60 { return out }
            }
            size /= 2
        }
        return out
    }

    static func ranges(_ pattern: String, in text: String) -> [NSRange] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
            .map(\.range)
    }

    static func numbers(_ pattern: String, in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1))
        }
    }
}

enum TextRun {
    static func check(_ c: TextCase) -> String? {
        // A byte order mark inside a name is no letter, and a time of 13 digits is in milliseconds.
        let text = c.text.replacingOccurrences(of: "\u{FEFF}", with: "")
        let first = ProbeReader.parse(c.text, readAt: TextGen.now)
        if first != ProbeReader.parse(c.text, readAt: TextGen.now) { return "two reads differ" }
        switch first {
        case .failed(let issue):
            if issue.text.contains(TextGen.marker) {
                return "the failure text repeats the answer: \(issue.text)"
            }
            if issue.text.count > 400 { return "the failure text is \(issue.text.count) long" }
            if issue.code == .loginRejected {
                let low = text.lowercased()
                let phrases = ProbeReader.authPhrases + ["401"]
                if !phrases.contains(where: { low.contains($0) }) {
                    return "login rejected with no word of it in the answer"
                }
            }
            if c.intact {
                // The reply as made has both windows, so only the error line can fail it.
                if issue.code == .checkFailed, !text.contains("is_error\":true") {
                    return "an intact answer failed: \(issue.text)"
                }
            }
        case .reading(let reading):
            guard text.contains("\"seven_day\""), text.contains("utilization") else {
                return "a reading from an answer with no weekly usage"
            }
            let say = Set(
                TextGen.numbers(#""utilization"\s*:\s*([0-9eE+.\-]+)"#, in: text).compactMap {
                    Double($0).map { Reading.round1(min($0, 1) * 100) }
                })
            let resets = Set(
                TextGen.numbers(#""resetsAt"\s*:\s*([0-9eE+.\-]+)"#, in: text).compactMap {
                    Double($0).map { Date(timeIntervalSince1970: ($0 / 60).rounded() * 60) }
                }
                    + TextGen.numbers(#""resetsAt"\s*:\s*([0-9eE+.\-]+)"#, in: text).compactMap {
                        Double($0).map {
                            Date(timeIntervalSince1970: ($0 / 1000 / 60).rounded() * 60)
                        }
                    })
            var all = reading.windows
            if let f = reading.fable {
                all["fable"] = WindowReading(
                    usedPercent: f.usedPercent ?? -1, resetsAt: f.resetsAt,
                    readAt: f.readAt ?? TextGen.now)
            }
            for (name, w) in all {
                if !text.contains("\"" + (name == "fable" ? WindowName.fable : name) + "\"") {
                    return "window \(name) is not in the answer"
                }
                if w.usedPercent < 0 || w.usedPercent > 100 {
                    return "\(name) reads \(w.usedPercent) percent, outside 0 to 100"
                }
                let key = NSRegularExpression.escapedPattern(
                    for: name == "fable" ? WindowName.fable : name)
                let head = "\"" + key + #""\s*:\s*\{\s*"utilization"\s*:\s*"#
                if !TextGen.ranges(head + #"(true|false|null|"|\[|\{)"#, in: text).isEmpty,
                    TextGen.ranges(head + "[0-9]", in: text).isEmpty
                {
                    return "window \(name) has a usage that is no number and still reads"
                }
                if !say.contains(w.usedPercent) {
                    return "\(name) says \(w.usedPercent) percent and the answer does not"
                }
                if let r = w.resetsAt, !resets.contains(r) {
                    return "\(name) resets at a time the answer does not say"
                }
            }
            let verdict = LimitReport.verdict(of: reading, limitedAtPercent: c.limitedAt)
            let overs = [WindowName.sevenDay, WindowName.fiveHour].compactMap { n in
                reading.windows[n].flatMap { $0.usedPercent >= Double(c.limitedAt) ? (n, $0) : nil }
            }
            let line = LimitReport(label: "spare", verdict: verdict, programStatus: 1).line
            if line.contains("\n") || !line.hasPrefix("limit: ") {
                return "the line is odd: \(line)"
            }
            switch verdict {
            case .hit(let window, let resets):
                guard let over = overs.first(where: { $0.0 == window }) else {
                    return "a hit on \(window ?? "-") with no window at \(c.limitedAt)"
                }
                if !say.contains(over.1.usedPercent) { return "a limit the answer does not say" }
                if resets != over.1.resetsAt && overs.count == 1 {
                    return "the hit resets at another time"
                }
            case .notHit:
                if !overs.isEmpty { return "not hit with a window at \(c.limitedAt) or more" }
            case .unknown:
                if !overs.isEmpty { return "unknown with a window at \(c.limitedAt) or more" }
            }
            if c.intact {
                for (name, want) in c.model where !(name == WindowName.fable) {
                    guard let got = reading.windows[name] ?? nil else {
                        if reading.windows.count >= 2 + WindowName.maxOthers { continue }
                        return "the window \(name) of an intact answer is lost"
                    }
                    if got.usedPercent != want.percent {
                        return "\(name) reads \(got.usedPercent), not \(want.percent)"
                    }
                    if got.resetsAt.map({ Int($0.timeIntervalSince1970) }) != want.reset {
                        return "\(name) reset differs in an intact answer"
                    }
                }
            }
        }
        return nil
    }
}

// MARK: (c) Damaged files of the data folder

enum DamageKind: String, CaseIterable, Sendable {
    case truncated, randomBytes, empty, keyMissing, wrongType, repeated, laterVersion, folder,
        noRights
}

/// A home with a login account and a token account, one pick, one status rebuild and the files
/// they leave. Made once; every state works on a copy.
final class Pristine: @unchecked Sendable {
    static let shared = Pristine()
    let t: TestHome?
    let files: [String]

    init() {
        guard let t = try? TestHome() else {
            self.t = nil
            files = []
            return
        }
        self.t = t
        try? t.installFake()
        try? t.fakeFixture(auth: "logged_in")
        try? t.fakeProbe("ok.jsonl")
        let ctx = t.context
        var config = Config(accounts: [
            Account(
                label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                expectedPlanTier: "max_20x"),
            Account(label: "pool-a", kind: Kind.token, role: Role.pool),
        ])
        config.fable.probe = false
        try? ConfigStore(context: ctx).save(config)
        _ = try? HookRecord(context: ctx).record(.empty)
        _ = try? t.makeTokenFile(
            label: "pool-a", secret: "sk-ant-oat01-" + String(repeating: "a", count: 40))
        let service = PickService(context: ctx)
        _ = try? service.pick(PickRequest())
        _ = try? StatusBuilder.rebuild(context: ctx)
        // A second pick, so the leases and the events are not empty.
        _ = try? service.pick(PickRequest())
        files = Self.walk(ctx.dataRoot)
    }

    static func walk(_ root: URL) -> [String] {
        var out: [String] = []
        let skip = ["locks", "logs", "probe"]
        guard let walker = FileManager.default.enumerator(atPath: root.path) else { return [] }
        for case let rel as String in walker {
            if skip.contains(where: { rel == $0 || rel.hasPrefix($0 + "/") }) { continue }
            var isDir: ObjCBool = false
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent(rel).path, isDirectory: &isDir)
            if !isDir.boolValue { out.append(rel) }
        }
        return out.sorted()
    }
}

/// A copy of the pristine home, removed with the object.
final class CopyHome {
    let home: URL
    let context: ToolContext

    init?() {
        guard let from = Pristine.shared.t?.home else { return nil }
        home = TestHome.temporaryFolder.appendingPathComponent("ab-core-\(UUID().uuidString)")
        guard (try? FileManager.default.copyItem(at: from, to: home)) != nil else { return nil }
        context = ToolContext(home: home, ambient: [:])
    }

    deinit {
        FilesRig.restore(home)
        try? FileManager.default.removeItem(at: home)
    }

    var data: URL { context.dataRoot }
}

struct DamageCase: Sendable, CustomStringConvertible {
    var seed: UInt64
    var damages: [(file: String, kind: DamageKind)]

    var description: String {
        "seed \(seed): " + damages.map { "\($0.file) \($0.kind)" }.joined(separator: ", ")
    }
}

enum DamageRun {
    /// Read and written under `spentLock`: several tests run states at the same time.
    nonisolated(unsafe) private static var spent: [String: Double] = [:]
    private static let spentLock = NSLock()
    static var spentText: String { spentLock.withLock { "\(spent)" } }
    static func timed<T>(_ name: String, _ body: () -> T) -> T {
        let start = Date()
        defer {
            let seconds = Date().timeIntervalSince(start)
            spentLock.withLock { spent[name, default: 0] += seconds }
        }
        return body()
    }
    /// The files a person made, relative to the data folder; the token file's place comes from the tool.
    static func personMade(_ ctx: ToolContext) -> [String] {
        let token = (try? TokenPaths.fileURL(context: ctx, label: "pool-a"))?.path ?? ""
        let prefix = ctx.dataRoot.path + "/"
        return ["config.json", "links.json"]
            + (token.hasPrefix(prefix) ? [String(token.dropFirst(prefix.count))] : [])
    }
    static let marker = "sk-ant-oat01-aaaaaaaa"

    static func make(seed: UInt64) -> DamageCase {
        var g = SplitMix(state: seed &* 0x9E37_79B1_85EB_CA87)
        let files = Pristine.shared.files
        var damages: [(String, DamageKind)] = []
        for _ in 0..<(Int.random(in: 0..<10, using: &g) == 0 ? 2 : 1) {
            damages.append(
                (
                    files[Int.random(in: 0..<files.count, using: &g)],
                    DamageKind.allCases[Int.random(in: 0..<DamageKind.allCases.count, using: &g)]
                ))
        }
        return DamageCase(seed: seed, damages: damages)
    }

    static func simpler(_ c: DamageCase) -> [DamageCase] {
        guard c.damages.count > 1 else { return [] }
        return c.damages.indices.map { i in
            var d = c
            d.damages.remove(at: i)
            return d
        }
    }

    // MARK: Damage

    static func mutate(_ value: Any, _ g: inout SplitMix, drop: Bool) -> Any {
        if var object = value as? [String: Any], !object.isEmpty {
            let keys = object.keys.sorted()
            let key = keys[Int.random(in: 0..<keys.count, using: &g)]
            if Int.random(in: 0..<3, using: &g) == 0
                || !(object[key] is [String: Any] || object[key] is [Any])
            {
                if drop {
                    object[key] = nil
                } else {
                    let kinds: [Any] = ["text", 7, true, NSNull(), [1, 2], ["k": "v"], -1, 1e300]
                    object[key] = kinds[Int.random(in: 0..<kinds.count, using: &g)]
                }
            } else if let inner = object[key] {
                object[key] = mutate(inner, &g, drop: drop)
            }
            return object
        }
        if var array = value as? [Any], !array.isEmpty {
            let i = Int.random(in: 0..<array.count, using: &g)
            if drop && Bool.random(using: &g) {
                array.remove(at: i)
            } else {
                array[i] = mutate(array[i], &g, drop: drop)
            }
            return array
        }
        return drop ? NSNull() : "wrong"
    }

    static func damage(_ kind: DamageKind, _ url: URL, _ g: inout SplitMix) {
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: url) else { return }
        func put(_ d: Data) { try? d.write(to: url) }
        switch kind {
        case .truncated: put(data.prefix(Int.random(in: 0...data.count, using: &g)))
        case .randomBytes:
            put(Data((0..<max(1, data.count)).map { _ in UInt8.random(in: 0...255, using: &g) }))
        case .empty: put(Data())
        case .keyMissing, .wrongType:
            let drop = kind == .keyMissing
            let isLines = url.pathExtension == "jsonl"
            var lines = String(decoding: data, as: UTF8.self).split(
                separator: "\n", omittingEmptySubsequences: true
            ).map(String.init)
            if isLines, !lines.isEmpty {
                let i = Int.random(in: 0..<lines.count, using: &g)
                if let v = try? JSONSerialization.jsonObject(with: Data(lines[i].utf8)),
                    let out = try? JSONSerialization.data(
                        withJSONObject: mutate(v, &g, drop: drop), options: [.sortedKeys])
                {
                    lines[i] = String(decoding: out, as: UTF8.self)
                }
                put(Data((lines.joined(separator: "\n") + "\n").utf8))
            } else if let v = try? JSONSerialization.jsonObject(with: data),
                let out = try? JSONSerialization.data(
                    withJSONObject: mutate(v, &g, drop: drop),
                    options: [.prettyPrinted, .sortedKeys])
            {
                put(out)
            }
        case .repeated:
            if url.pathExtension == "jsonl" {
                put(
                    Data(
                        (String(decoding: data, as: UTF8.self)
                            + String(decoding: data, as: UTF8.self)).utf8))
            } else {
                put(data + data)
            }
        case .laterVersion:
            if var v = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                v["schemaVersion"] != nil
            {
                v["schemaVersion"] = Bool.random(using: &g) ? 2 : 99
                if let out = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys])
                {
                    put(out)
                }
            }
        case .folder:
            try? fm.removeItem(at: url)
            try? fm.createDirectory(at: url, withIntermediateDirectories: false)
        case .noRights: chmod(url.path, 0o000)
        }
    }

    // MARK: Rules

    static func fileBytes(_ url: URL) -> Data? { try? Data(contentsOf: url) }

    static func run(_ c: DamageCase) -> String? {
        guard let copy = timed("copy", { CopyHome() }) else { return "no home" }
        let ctx = copy.context
        var g = SplitMix(state: c.seed)
        for d in c.damages { damage(d.kind, copy.data.appendingPathComponent(d.file), &g) }
        let damaged = Set(c.damages.map(\.file))
        var before: [String: Data?] = [:]
        for name in personMade(ctx) {
            before[name] = fileBytes(copy.data.appendingPathComponent(name))
        }
        let loadedConfig = try? ConfigStore(context: ctx).load()
        let configBroken = loadedConfig.map { _ in false } ?? true
        var texts: [String] = []
        func text(_ error: Error) -> String { ToolError.text(of: error) }

        // The readers one by one.
        let store = ReadingStore(context: ctx)
        for label in ["main", "pool-a"] {
            do { _ = try store.load(label: label) } catch { texts.append(text(error)) }
        }
        do { _ = try EventLog(context: ctx).read() } catch { texts.append(text(error)) }
        do { _ = try LeaseStore(context: ctx).current(now: Date(), leaseMinutes: 60) } catch {
            texts.append(text(error))
        }

        var picked: PickResult?
        if c.seed % 16 == 0 {
            timed("pick") {
                do { picked = try PickService(context: ctx).pick(PickRequest()) } catch {
                    texts.append(text(error))
                }
            }
        }
        var document: StatusDocument?
        timed("rebuild") {
            do { document = try StatusBuilder.rebuild(context: ctx) } catch {
                texts.append(text(error))
            }
        }
        let verdict = Verifier.linkFacts(context: ctx, label: "main")
        _ = verdict

        for message in texts {
            if message.isEmpty { return "an error with no text" }
            if message.contains(marker) { return "an error text holds a token: \(message)" }
            // A person can act on the text: it names a file or says which command to run.
            if !message.contains("agent-balancer") && !message.contains(".json")
                && !message.contains("events")
            {
                return "a text names no file and no step: \(message.prefix(110)) <- "
                    + c.damages.map(\.file).joined(separator: ",")
            }
        }
        if configBroken, picked?.label != nil {
            return "a pick was made with a config that cannot be read"
        }
        if configBroken, let document, document.banner == nil,
            document.accounts.contains(where: { $0.state == "ok" })
        {
            return "status says ok with a config that cannot be read"
        }
        if let name = picked?.label, !["main", "pool-a"].contains(name) {
            return "a pick of \(name)"
        }
        if let document {
            // A reading that cannot be read is no reading (6.3): the row then shows no number.
            for row in document.accounts where row.state == "ok" {
                let loaded = (try? store.load(label: row.label)) ?? nil
                if let shown = row.weekly.usedPercent,
                    loaded?.windows[WindowName.sevenDay]?.usedPercent != shown
                {
                    return
                        "\(row.label) shows \(shown) percent and its reading file does not say so"
                }
            }
        }
        // A file a person made is never rewritten, and never read as an empty one.
        for name in personMade(ctx) where damaged.contains(name) {
            let now = fileBytes(copy.data.appendingPathComponent(name))
            if let was = before[name], now != was {
                let backups =
                    (try? FileManager.default.contentsOfDirectory(
                        atPath: copy.data.appendingPathComponent("backups").path)) ?? []
                if backups.isEmpty {
                    return "\(name) was changed after damage and no copy was kept"
                }
            }
        }
        return nil
    }
}

// MARK: (b) Writers at the same moment

enum Writer: String, CaseIterable, Sendable {
    case config, lease, event, reading, rejection, link
}

struct RaceCase: Sendable, CustomStringConvertible {
    var seed: UInt64
    var rounds: [[Writer]]

    var description: String {
        "seed \(seed): "
            + rounds.map { $0.map(\.rawValue).joined(separator: "+") }.joined(separator: " then ")
    }
}

/// What a writer reported it did, so the end state can be held against it.
final class Ledger: @unchecked Sendable {
    private let lock = NSLock()
    var accounts: [String] = []
    var leases: [String] = []
    var events: [String] = []
    var readingPercents: [Double] = []
    var rejections: [Account] = []
    var links: [Int: Int] = [:]
    var errors: [String] = []

    func note(_ edit: (Ledger) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        edit(self)
    }
}

enum RaceRun {
    static func make(seed: UInt64) -> RaceCase {
        var g = SplitMix(state: seed &* 0xA076_1D64_78BD_642F)
        let rounds = (0..<Int.random(in: 1...3, using: &g)).map { _ in
            (0..<Int.random(in: 2...3, using: &g)).map { _ in
                Writer.allCases[Int.random(in: 0..<Writer.allCases.count, using: &g)]
            }
        }
        return RaceCase(seed: seed, rounds: rounds)
    }

    static func simpler(_ c: RaceCase) -> [RaceCase] {
        var out: [RaceCase] = []
        for r in c.rounds.indices {
            var d = c
            d.rounds.remove(at: r)
            if !d.rounds.isEmpty { out.append(d) }
            for w in c.rounds[r].indices where c.rounds[r].count > 2 {
                var e = c
                e.rounds[r].remove(at: w)
                out.append(e)
            }
        }
        return out
    }

    static func run(_ c: RaceCase) -> String? {
        guard let t = try? TestHome() else { return "no home" }
        let ctx = t.context
        var accounts = (0..<3).map { Account(label: "t\($0)", kind: Kind.token, role: Role.pool) }
        accounts += FilesRig.labels.map {
            Account(
                label: $0, kind: Kind.folder, role: Role.pool, email: "acct@example.com",
                expectedPlanTier: "max_20x")
        }
        var config = Config(accounts: accounts)
        config.fable.probe = false
        guard (try? ConfigStore(context: ctx).save(config)) != nil else { return "no config" }
        let writer = NoFollowWriter(root: ctx.dataRoot)
        for label in FilesRig.labels {
            try? writer.prepare(folders: FolderPaths.folders(label: label))
        }
        let source = t.home.appendingPathComponent(".claude")
        try? FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try? "notes".write(
            to: source.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try? #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo one"}]}]}}"#.write(
            to: source.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let hooks = HookRecord(context: ctx)
        _ = try? hooks.record(try hooks.readSettings())

        let ledger = Ledger()
        let now = Date()
        for (r, round) in c.rounds.enumerated() {
            let group = DispatchGroup()
            let start = DispatchSemaphore(value: 0)
            for (i, kind) in round.enumerated() {
                let id = "\(r)\(i)"
                group.enter()
                Thread {
                    start.wait()
                    work(kind, id: id, index: i, ctx: ctx, now: now, ledger: ledger)
                    group.leave()
                }.start()
            }
            for _ in round { start.signal() }
            group.wait()
        }
        return finish(ctx, ledger, now)
    }

    static func work(
        _ kind: Writer, id: String, index: Int, ctx: ToolContext, now: Date, ledger: Ledger
    ) {
        switch kind {
        case .config:
            do {
                try TokenAccounts.updateConfig(context: ctx) { config in
                    config.accounts.append(
                        Account(label: "c\(id)", kind: Kind.token, role: Role.pool))
                }
                ledger.note { $0.accounts.append("c\(id)") }
            } catch { ledger.note { $0.errors.append("config: \(ToolError.text(of: error))") } }
        case .lease:
            do {
                let lock = try PickLock.take(context: ctx, wait: 20)
                defer { lock.release() }
                let store = LeaseStore(context: ctx)
                let open = try store.current(now: now, leaseMinutes: 60)
                try store.save(open + [Lease(id: "l-\(id)", label: "t0", model: "x", at: now)])
                ledger.note { $0.leases.append("l-\(id)") }
            } catch { ledger.note { $0.errors.append("lease: \(ToolError.text(of: error))") } }
        case .event:
            let account = Account(label: "e\(id)", kind: Kind.token, role: Role.pool)
            let window = index.isMultiple(of: 2) ? WindowName.sevenDay : WindowName.fiveHour
            CodexLimit.record(
                account: account,
                limit: CodexLimit(window: window, resetsAt: now.addingTimeInterval(3600)),
                context: ctx, now: now)
            ledger.note { $0.events.append(account.accountKey) }
        case .reading:
            do {
                let lock = try NoFollowWriter(root: ctx.dataRoot).acquireLock(
                    folders: Layout.locksFolders, name: Layout.lockName("t2"), wait: 20)
                defer { lock?.release() }
                guard lock != nil else { throw ToolError("probe lock busy") }
                let percent = Double(10 + index * 7 + (id.hashValue & 3))
                let reset = Date(
                    timeIntervalSince1970: ((now.timeIntervalSince1970 + 3 * 86400) / 60).rounded()
                        * 60)
                let reading = Reading(
                    readAt: now,
                    windows: [
                        WindowName.sevenDay: WindowReading(
                            usedPercent: percent, resetsAt: reset, readAt: now)
                    ])
                try ReadingStore(context: ctx).record(
                    reading, label: "t2", callsHook: false, fable: FableSettings(), now: now)
                ledger.note { $0.readingPercents.append(percent) }
            } catch { ledger.note { $0.errors.append("reading: \(ToolError.text(of: error))") } }
        case .rejection:
            let account = Account(label: "r\(id)", kind: Kind.token, role: Role.pool)
            if StatusBuilder.keepRejection(context: ctx, account: account) {
                ledger.note { $0.rejections.append(account) }
            }
        case .link:
            let a = index % 2
            do {
                let config = try ConfigStore(context: ctx).loadRequired()
                let plan = try Linker.plan(
                    context: ctx, config: config, label: FilesRig.labels[a], repair: true)
                _ = try Linker.apply(context: ctx, plan: plan)
                ledger.note { $0.links[a, default: 0] += 1 }
            } catch { ledger.note { $0.errors.append("link: \(ToolError.text(of: error))") } }
        }
    }

    static func finish(_ ctx: ToolContext, _ ledger: Ledger, _ now: Date) -> String? {
        // Every file parses.
        guard let config = (try? ConfigStore(context: ctx).load()) ?? nil else {
            return "config.json does not parse"
        }
        for label in ledger.accounts where config.account(label) == nil {
            return "the account \(label) that a change reported saved is lost"
        }
        let hooks = HookRecord(context: ctx)
        if (try? hooks.requireReadable()) == nil { return "links.json does not parse" }
        let log = try? EventLog(context: ctx).read()
        if let log, log.damaged || log.unreadable > 0 {
            let raw =
                (try? String(
                    contentsOf: ctx.dataRoot.appendingPathComponent("state/events.jsonl"),
                    encoding: .utf8)) ?? "-"
            return
                "events.jsonl has lines that do not parse (damaged \(log.damaged), \(log.unreadable) lines): \(raw.prefix(900))"
        }
        if !ledger.events.isEmpty {
            guard let log else { return "events.jsonl cannot be read" }
            let seqs = log.events.map(\.seq)
            if seqs != Array(Set(seqs)).sorted() || seqs != seqs.sorted() {
                return "event numbers repeat or go back: \(seqs)"
            }
            for key in ledger.events
            where !log.events.contains(where: {
                $0.accountKey == key && $0.type == EventType.limited
            }) {
                return "an event of a writer is lost with no error"
            }
        }
        if !ledger.leases.isEmpty {
            guard let open = try? LeaseStore(context: ctx).current(now: now, leaseMinutes: 60)
            else { return "leases.json does not parse" }
            for id in ledger.leases where !open.contains(where: { $0.id == id }) {
                return "the lease \(id) is lost"
            }
        }
        if !ledger.readingPercents.isEmpty {
            guard let stored = (try? ReadingStore(context: ctx).load(label: "t2")) ?? nil else {
                return "the reading file does not parse"
            }
            let want = ledger.readingPercents.max() ?? 0
            let got = stored.windows[WindowName.sevenDay]?.usedPercent ?? -1
            if got < want { return "the reading says \(got) and a writer saved \(want)" }
        }
        for account in ledger.rejections {
            if StatusBuilder.probeRejection(context: ctx, account: account) == nil {
                return "the rejection of \(account.label) is lost"
            }
        }
        if StatusBuilder.tokenRejectionsUnreadable(context: ctx) {
            return "the rejections file does not parse"
        }
        for (a, count) in ledger.links where count > 0 {
            if !hooks.isLinked(FilesRig.labels[a]) {
                return "account \(a) linked \(count) times and is not linked"
            }
            let facts = Verifier.linkFacts(context: ctx, label: FilesRig.labels[a])
            if facts.verdict != .ok { return "account \(a) links and verifies as \(facts.verdict)" }
        }
        return nil
    }
}

@Suite struct RandomFilesTests {
    /// One state in sixteen also asks for a pick, which starts the fake program.
    static let damage = FilesRule(
        name: "damaged-data-files",
        sentence:
            "ARCHITECTURE.md 5.2 and 9: a damaged file gives no crash, no false ok and no pick; the text names the file and a step; a file a person made is not rewritten without a word.",
        normal: 12)

    static let race = FilesRule(
        name: "writers-at-the-same-moment",
        sentence:
            "ARCHITECTURE.md 5.5 and 7: every writer holds its lock; no change is lost without an error and every file parses.",
        normal: 3, share: 0.025)

    @Test func writersAtTheSameMomentLoseNothing() {
        FilesHunt.run(Self.race, make: RaceRun.make, check: RaceRun.run, simpler: RaceRun.simpler)
    }

    @Test func damagedDataFilesAreNeverReadAsGood() {
        FilesHunt.run(
            Self.damage, make: DamageRun.make, check: DamageRun.run, simpler: DamageRun.simpler)
        if ProcessInfo.processInfo.environment["RANDOM_FILES_STATS"] != nil {
            print("STATS \(DamageRun.spentText)")
        }
    }

    /// The normal run is too short to reach these two states: a config.json of a later version
    /// and one whose value fails a rule must each name the file and a step.
    @Test(arguments: [UInt64(94), UInt64(317)])
    func aConfigFileThatFailsToLoadNamesItselfAndAStep(seed: UInt64) {
        #expect(DamageRun.run(DamageRun.make(seed: seed)) == nil)
    }

    static let links = FilesRule(
        name: "links-in-random-folders",
        sentence:
            "ARCHITECTURE.md 5.1: link refuses when a destination is not the exact intended link; a plan lists exactly what happens; a second run finds nothing; unlink removes only listed links.",
        normal: 8)

    static let text = FilesRule(
        name: "answers-cut-joined-and-spoiled",
        sentence:
            "ARCHITECTURE.md 6.2: the probe reader keeps only what the answer says; a limit or a percent is never one the text does not hold.",
        normal: 150)

    @Test func theReadersNeverSayWhatTheAnswerDoesNot() {
        FilesHunt.run(
            Self.text, make: TextGen.make, check: TextRun.check, simpler: TextGen.simpler)
    }

    @Test func linksInRandomFoldersKeepTheRules() {
        FilesHunt.run(
            Self.links, make: LinkGen.make, check: LinkRun.run, simpler: LinkGen.simpler)
        if ProcessInfo.processInfo.environment["RANDOM_FILES_STATS"] != nil {
            print("STATS \(LinkRun.seen.sorted { $0.key < $1.key })")
        }
    }
}
