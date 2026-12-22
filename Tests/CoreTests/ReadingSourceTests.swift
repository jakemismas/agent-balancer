import Foundation
import Testing

@testable import Core

/// The tool log's lines under `t`'s data folder.
private func logLines(_ t: TestHome) -> [String] {
    let url = t.context.dataRoot.appendingPathComponent("logs/agent-balancer.log")
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
    return text.split(separator: "\n").map(String.init)
}

/// `reading` written as `label`'s stored file with `source` as its whole source, past the store.
private func writeWhole(_ t: TestHome, _ reading: Reading, source: String, label: String) throws {
    var whole = reading
    whole.source = source
    try NoFollowWriter(root: t.context.dataRoot).put(
        try Reading.encoder().encode(whole) + Data([0x0A]), folders: Layout.readingsFolders,
        name: Layout.readingName(label))
}

/// Only a source a reader writes makes a stored file a reading, and a reader's save over any other
/// file says so once in the tool log.
extension ReadingStoreTests {
    @Test func aWholeEstimateReadingLoadsAsNoReadingAndEachReaderSourceLoads() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        let now = Date()
        let fresh = reading(week: 10, at: now, resets: now.addingTimeInterval(86_400))
        #expect(fresh.isFresh(now: now, maxAgeMinutes: PickerSettings().maxReadingAgeMinutes))
        try writeWhole(t, fresh, source: ReadingSource.estimate, label: "pool-a")
        #expect(try store.load(label: "pool-a") == nil)
        for source in [ReadingSource.probe, ReadingSource.usageCommand] {
            try writeWhole(t, fresh, source: source, label: "pool-a")
            #expect(try store.load(label: "pool-a")?.source == source)
        }
        var codex = fresh
        codex.engine = Engine.codex
        try writeWhole(t, codex, source: ReadingSource.appServer, label: "pool-a")
        let read = try #require(try store.load(label: "pool-a"))
        #expect(read.source == ReadingSource.appServer && read.engine == Engine.codex)
        // The Fable fallback stays a Fable reading's source.
        var estimated = fresh
        estimated.fable = FableReading.estimate(weeklyUsedPercent: 10, capPercentOfWeekly: 40)
        try writeWhole(t, estimated, source: ReadingSource.probe, label: "pool-a")
        #expect(try store.load(label: "pool-a")?.fable?.source == ReadingSource.estimate)
        try writeWhole(t, fresh, source: "manual", label: "pool-a")
        #expect(try store.load(label: "pool-a") == nil)
        // Reading such files logs nothing.
        #expect(logLines(t).isEmpty)
    }

    @Test func aSaveOverAFileThatIsNotAReadingLogsOneLineAndOverAReadingNone() throws {
        #expect(
            ReadingStore.replacedText("pool-a")
                == "replaced the stored reading of pool-a, which was not a reading this tool writes"
        )
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        let now = Date()
        // Over no file and over a reading, nothing is logged.
        try store.saveFromReader(reading(week: 10, at: now), label: "pool-a")
        try store.saveFromReader(reading(week: 11, at: now), label: "pool-a")
        #expect(logLines(t).isEmpty)
        // A reader saving over the estimate file logs one line; the next save is over a reading.
        try writeWhole(
            t, reading(week: 10, at: now), source: ReadingSource.estimate, label: "pool-a")
        _ = try store.record(
            reading(week: 12, at: now), label: "pool-a", callsHook: false, fable: fable, now: now)
        try store.saveFromReader(reading(week: 13, at: now), label: "pool-a")
        var lines = logLines(t)
        #expect(lines.count == 1)
        #expect(lines.first?.hasSuffix(" " + ReadingStore.replacedText("pool-a")) == true)
        // So does one over a file that does not decode.
        try NoFollowWriter(root: t.context.dataRoot).put(
            Data("garbage".utf8), folders: Layout.readingsFolders,
            name: Layout.readingName("pool-a"))
        try store.saveFromReader(reading(week: 14, at: now), label: "pool-a")
        lines = logLines(t)
        #expect(lines.count == 2)
        #expect(lines.last?.hasSuffix(" " + ReadingStore.replacedText("pool-a")) == true)
        #expect(try store.load(label: "pool-a")?.sevenDay?.usedPercent == 14)
        // And one that cannot be read at all.
        let url = t.context.dataRoot.appendingPathComponent("state/readings/pool-a.json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        try store.saveFromReader(reading(week: 15, at: now), label: "pool-a")
        #expect(logLines(t).count == 3)
        #expect(try store.load(label: "pool-a")?.sevenDay?.usedPercent == 15)
    }

    /// The line is a reader's alone: a plain save and a rename that moves a reading over a file
    /// that is not one log nothing.
    @Test func aRenameOrAPlainSaveOverAFileThatIsNotAReadingLogsNothing() throws {
        let t = try TestHome()
        let context = t.context
        try FileManager.default.createDirectory(
            at: context.dataRoot, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let main = Account(
            label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
            expectedPlanTier: "max_20x", accountKey: "key-main")
        try ConfigStore(context: context).save(Config(accounts: [main]))
        try HookRecord(context: context).record(.empty)
        let store = ReadingStore(context: context)
        let now = Date()
        let replaced = { logLines(t).filter { $0.contains("replaced the stored reading") } }
        try writeWhole(
            t, reading(week: 10, at: now), source: ReadingSource.estimate, label: "pool-a")
        try store.save(reading(week: 11, at: now), label: "pool-a")
        try NoFollowWriter(root: context.dataRoot).put(
            Data("garbage".utf8), folders: Layout.readingsFolders,
            name: Layout.readingName("pool-a"))
        try store.save(reading(week: 12, at: now), label: "pool-a")
        #expect(try store.load(label: "pool-a")?.sevenDay?.usedPercent == 12)
        #expect(replaced().isEmpty)
        // A rename moves the reading over a stray estimate file under the new label.
        try store.save(reading(week: 20, at: now), label: "main")
        try writeWhole(
            t, reading(week: 10, at: now), source: ReadingSource.estimate, label: "primary")
        _ = try TokenAccounts.changeAccount(context: context, label: "main") { config in
            config.accounts[0].label = "primary"
        }
        #expect(try store.load(label: "primary")?.sevenDay?.usedPercent == 20)
        #expect(try store.load(label: "main") == nil)
        #expect(replaced().isEmpty)
        // A reader's save over the same kind of file is the one that logs.
        try writeWhole(
            t, reading(week: 10, at: now), source: ReadingSource.estimate, label: "pool-a")
        try store.saveFromReader(reading(week: 13, at: now), label: "pool-a")
        #expect(replaced().count == 1)
    }
}

/// The log lines the seam saw added under `root`, each with whether the step running then
/// declared that change in its plan.
private func loggedChanges(_ root: URL) -> [Bool] {
    var steps: [[NoFollowWriter.Target]] = []
    var declared: [Bool] = []
    for event in NoFollowWriter.trace.events(root) {
        switch event {
        case .began(_, let targets): steps.append(targets)
        case .ended: _ = steps.popLast()
        case .file(let path, let change) where path == "logs/agent-balancer.log":
            declared.append(steps.last.map { SeamRules.declares($0, path, change) } ?? false)
        default: break
        }
    }
    return declared
}

extension ReadingStoreTests {
    /// A check that saves over a file that is not a reading adds its log line inside its step,
    /// and the step's plan declares it: the Claude probe's check and the Codex read's.
    @Test func aCheckThatReplacesAFileThatIsNotAReadingDeclaresItsLogLine() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_in")
        try t.fakeProbe("ok.jsonl")
        let account = Account(label: "pool-a", kind: Kind.token, role: Role.pool)
        var config = Config(accounts: [account])
        config.fable.probe = false
        try ConfigStore(context: t.context).save(config)
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try writeWhole(
            t, reading(week: 10, at: Date()), source: ReadingSource.estimate, label: "pool-a")
        let root = t.context.dataRoot
        NoFollowWriter.trace.watch(root)
        defer { NoFollowWriter.trace.stop(root) }
        let probed = Refresher(context: t.context, config: config).refresh(
            account: account, force: true, fable: .none)
        guard case .probed = probed.status else {
            Issue.record("expected a probe, got \(probed.status)")
            return
        }
        let rootChanges = loggedChanges(root)
        #expect(!rootChanges.isEmpty && !rootChanges.contains(false))
        #expect(logLines(t).count == 1)

        let w = try CodexReaderTests.World()
        try writeWhole(
            w.home, reading(week: 10, at: Date()), source: ReadingSource.estimate, label: "cx")
        let codexRoot = w.context.dataRoot
        NoFollowWriter.trace.watch(codexRoot)
        defer { NoFollowWriter.trace.stop(codexRoot) }
        let read = w.refresh()
        guard case .read = read.status else {
            Issue.record("expected a read, got \(read.status)")
            return
        }
        let codexRootChanges = loggedChanges(codexRoot)
        #expect(!codexRootChanges.isEmpty && !codexRootChanges.contains(false))
        #expect(logLines(w.home).count == 1)
    }

    /// The Antigravity read saves as the other readers do: over a file that is not a reading it
    /// adds the one line inside its step, and the step's plan declares it.
    @Test func anAntigravityReadThatReplacesAFileThatIsNotAReadingDeclaresItsLogLine() throws {
        let w = try AntigravityReaderTests.World()
        try writeWhole(
            w.home, reading(week: 10, at: Date()), source: ReadingSource.estimate, label: "ag")
        let root = w.context.dataRoot
        NoFollowWriter.trace.watch(root)
        defer { NoFollowWriter.trace.stop(root) }
        let read = try w.refresh()
        guard case .read = read.status else {
            Issue.record("expected a read, got \(read.line)")
            return
        }
        let changes = loggedChanges(root)
        #expect(!changes.isEmpty && !changes.contains(false))
        let lines = logLines(w.home)
        #expect(lines.count == 1)
        #expect(lines.first?.hasSuffix(" " + ReadingStore.replacedText("ag")) == true)
    }
}

extension PickServiceTests {
    /// A hand-made file that names the Fable fallback as its whole source and shows a fresh, unused
    /// week no longer stands for a pool account: the pick probes it and judges what the probe read.
    @Test func aPickOverAWholeEstimateFileProbesThePoolAccountAndJudgesTheProbe() throws {
        let (t, service) = try setUp([token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let now = Date()
        try t.fake(
            "probe.jsonl",
            try t.probeFixture("ok.jsonl", now: now).replacingOccurrences(
                of: "\"utilization\":0.456", with: "\"utilization\":0.99"))
        let unused = Reading(
            readAt: now,
            windows: [
                WindowName.sevenDay: WindowReading(
                    usedPercent: 0, resetsAt: now.addingTimeInterval(3 * 86_400), readAt: now),
                WindowName.fiveHour: WindowReading(
                    usedPercent: 0, resetsAt: now.addingTimeInterval(3_600), readAt: now),
            ])
        try writeWhole(t, unused, source: ReadingSource.estimate, label: "pool-a")
        // The status row shows no reading for it.
        let document = try #require(try StatusBuilder.rebuild(context: t.context))
        #expect(document.accounts.first { $0.label == "pool-a" }?.weekly.source == "none")
        let probes = t.fakeLines("args.log").filter { $0.hasPrefix("-p") }.count
        let result = try service.pick(PickRequest())
        #expect(t.fakeLines("args.log").filter { $0.hasPrefix("-p") }.count == probes + 1)
        #expect(result.label == nil)
        let candidate = try #require(result.candidates.first { $0.label == "pool-a" })
        #expect(!candidate.eligible)
        #expect(candidate.reason.hasPrefix("Limited until "))
        let stored = try #require(try ReadingStore(context: t.context).load(label: "pool-a"))
        #expect(stored.source == ReadingSource.probe && stored.sevenDay?.usedPercent == 99)
        #expect(launchFiles(t).isEmpty)
    }
}
