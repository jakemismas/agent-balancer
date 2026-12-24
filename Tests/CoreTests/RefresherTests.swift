import Foundation
import Testing

@testable import Core

@Suite struct RefresherTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    func login() -> Account {
        Account(label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com")
    }

    func token(_ label: String) -> Account {
        Account(label: label, kind: Kind.token, role: Role.pool)
    }

    /// A refresher that waits for an account's lock as the tool does, unless `lockWait` is given.
    func refresher(
        _ t: TestHome, accounts: [Account], clock: ClockBox, hook: HookCalls? = nil,
        lockWait: TimeInterval? = nil, tune: (inout Config) -> Void = { _ in }
    ) -> Refresher {
        var config = Config(accounts: accounts)
        tune(&config)
        var store = ReadingStore(context: t.context)
        if let hook { store.afterProbe = { label, _ in hook.add(label) } }
        var r = Refresher(context: t.context, config: config, store: store)
        r.clock = { clock.now }
        // A child another test is starting can hold a lock let go here for a moment, so only a
        // test that holds the lock itself asks for a short wait.
        if let lockWait { r.lockWaitSeconds = lockWait }
        return r
    }

    func setUp(probe: String = "ok.jsonl") throws -> TestHome {
        let t = try TestHome()
        try t.installFake()
        try t.fakeProbe(probe, now: Self.start)
        return t
    }

    /// An uninstall in the middle of a pick removes the data folder before the check takes its
    /// probe lock. The lock then makes no folder, and no probe starts.
    @Test func aCheckWhoseDataFolderWentBeforeItsLockMakesNoFolderAndStartsNoProbe() throws {
        let t = try setUp()
        var config = Config(accounts: [login()])
        config.fable.probe = false
        let root = t.context.dataRoot
        try ConfigStore(context: t.context).save(config)
        let removed = Box<Bool>()
        var r = Refresher(context: t.context, config: config)
        r.clock = {
            if removed.value == nil {
                removed.value = true
                try? UninstallScene.take(root)
            }
            return Self.start
        }
        let result = r.refresh(account: login(), force: true)
        #expect(removed.value == true)
        guard case .notStarted = result.status else {
            Issue.record("expected no check, got \(result.status)")
            return
        }
        #expect(UninstallScene.holds(root))
        #expect(!t.fakeLines("args.log").contains { $0.hasPrefix("-p") })
    }

    /// An uninstall that ends while a probe runs takes the data folder away. What the probe read is
    /// not saved, and no file or folder of the tool is made again.
    @Test func aProbeThatEndsAfterTheDataFolderWentSavesNothingAndMakesNoFolder() throws {
        let t = try setUp()
        let pool = token("pool-a")
        var config = Config(accounts: [pool])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        config.fable.probe = false
        let root = t.context.dataRoot
        try ConfigStore(context: t.context).save(config)
        try t.fake("hold-pool-a", "")
        defer { try? t.fake("go-pool-a", "") }
        let ended = DispatchSemaphore(value: 0)
        let result = Box<AccountRefresh>()
        let context = t.context
        Thread {
            var r = Refresher(context: context, config: config)
            r.clock = { Self.start }
            result.value = r.refresh(account: pool, force: true)
            ended.signal()
        }.start()
        let mark = t.home.appendingPathComponent(".ab-fake/held-pool-a").path
        var waited = 0
        while !FileManager.default.fileExists(atPath: mark) && waited < 300 {
            Thread.sleep(forTimeInterval: 0.05)
            waited += 1
        }
        try #require(FileManager.default.fileExists(atPath: mark))
        try UninstallScene.take(root)
        try t.fake("go-pool-a", "")
        #expect(ended.wait(timeout: .now() + 30) == .success)
        guard let got = result.value, case .notStarted = got.status else {
            Issue.record("expected no result, got \(String(describing: result.value?.status))")
            return
        }
        #expect(UninstallScene.holds(root))
    }

    @Test func theProbeRunsExactlyTheDocumentedFlagsFromAFreshFolder() throws {
        let t = try setUp()
        let clock = ClockBox(Self.start)
        var config = Config(accounts: [login()])
        config.fable.probe = false
        var r = Refresher(context: t.context, config: config)
        r.clock = { Self.start }
        let result = r.refresh(account: login(), force: false)
        guard case .probed = result.status else {
            Issue.record("expected a probe, got \(result.status)")
            return
        }
        _ = clock
        let line = try #require(t.fakeLines("args.log").first { $0.hasPrefix("-p") })
        #expect(
            line
                == "-p Reply with the single word OK. --model haiku --tools  --disallowedTools "
                + "mcp__* --strict-mcp-config --max-turns 1 --no-session-persistence "
                + "--max-budget-usd 0.05 --output-format stream-json --verbose --safe-mode")
        #expect(!line.contains("--bare"))
        let cwd = try #require(t.fakeLines("cwd.log").first)
        #expect(cwd.contains("/.agent-balancer/probe/p-"))
        #expect(!FileManager.default.fileExists(atPath: cwd))
        #expect(t.fakeLines("cwd-mode.log").first == "700")
        #expect(
            t.fakeRecord("config-dir.txt").trimmingCharacters(in: .whitespacesAndNewlines)
                == "unset")
        let probeFolder = t.context.dataRoot.appendingPathComponent("probe").path
        #expect(try FileManager.default.contentsOfDirectory(atPath: probeFolder).isEmpty)
    }

    @Test func safeModeIsAddedOnlyWhenTheConfigSaysSo() throws {
        let t = try setUp()
        var config = Config(accounts: [login()])
        config.fable.probe = false
        config.probe.safeMode = false
        _ = Refresher(context: t.context, config: config).refresh(account: login(), force: false)
        let line = try #require(t.fakeLines("args.log").first { $0.hasPrefix("-p") })
        #expect(!line.contains("--safe-mode"))
    }

    @Test func anUnknownOptionIsCheckFailedWithScrubbedText() throws {
        let t = try setUp()
        try t.fake("unknown-option", "1")
        try t.fake("stderr.txt", "error: unknown option '--safe-mode'\n")
        var config = Config(accounts: [login()])
        config.fable.probe = false
        let result = Refresher(context: t.context, config: config)
            .refresh(account: login(), force: false)
        guard case .failed(let issue) = result.status else {
            Issue.record("expected a failure")
            return
        }
        #expect(issue.code == .checkFailed)
        #expect(issue.text.contains("unknown option"))
        #expect(try ReadingStore(context: t.context).load(label: "main") == nil)
    }

    @Test func aTokenProbeAddsOneSettingsPathAndNothingElse() throws {
        let t = try setUp()
        let secret = Canaries.oauth()
        let file = try t.makeTokenFile(label: "pool-a", secret: secret)
        let hook = HookCalls()
        let r = refresher(
            t, accounts: [token("pool-a")], clock: ClockBox(Self.start), hook: hook
        ) { $0.fable.probe = false }
        let result = r.refresh(account: token("pool-a"), force: false)
        guard case .probed = result.status else {
            Issue.record("expected a probe, got \(result.status)")
            return
        }
        let line = try #require(t.fakeLines("args.log").first { $0.hasPrefix("-p") })
        #expect(line.components(separatedBy: "--settings").count == 2)
        #expect(line.hasSuffix("--settings " + file.path))
        #expect(!line.contains(secret))
        #expect(
            t.fakeRecord("config-dir.txt").trimmingCharacters(in: .whitespacesAndNewlines)
                == "unset")
        let names = t.fakeRecord("env-names.txt")
        #expect(!names.contains(ProtectedEnv.tokenVariable))
        #expect(!names.contains("ANTHROPIC"))
        #expect(!names.contains("CLAUDE_CONFIG_DIR"))
        #expect(hook.labels == ["pool-a"])
        #expect(!t.allText(skipping: file).contains(secret))
    }

    @Test func theAfterProbeHookRunsTheDuplicateCheckOnEveryTokenProbe() throws {
        let t = try setUp()
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        _ = try t.makeTokenFile(label: "pool-b", secret: Canaries.oauth())
        let accounts = [token("pool-a"), token("pool-b"), login()]
        let hook = HookCalls()
        let r = refresher(t, accounts: accounts, clock: ClockBox(Self.start), hook: hook) {
            $0.fable.probe = false
        }
        // pool-b has no reading yet, so the first probe finds no match.
        let first = r.refresh(account: token("pool-a"), force: true)
        #expect(first.duplicate == .clear)
        // The same stream answers pool-b, so both reset times equal pool-a's.
        let second = r.refresh(account: token("pool-b"), force: true)
        #expect(second.duplicate == .sameAs("pool-a"))
        #expect(second.duplicate.issue?.code == .possibleDuplicate)
        #expect(second.duplicate.issue?.severity == .warning)
        // A hook the caller set still runs, once per probe.
        #expect(hook.labels == ["pool-a", "pool-b"])

        // A reading that is fresh runs no probe, and a login account never runs the check.
        #expect(r.refresh(account: token("pool-b"), force: false).duplicate == .notRun)
        #expect(r.refresh(account: login(), force: true).duplicate == .notRun)

        // Other reset times on the next probe clear it. The stored reading goes first, so the
        // merge reads the probe as new.
        try t.fakeProbe("ok.jsonl", now: Self.start.addingTimeInterval(600))
        try ReadingStore(context: t.context).delete(label: "pool-b")
        #expect(r.refresh(account: token("pool-b"), force: true).duplicate == .clear)
    }

    @Test func theHookIsNotCalledForALoginAccount() throws {
        let t = try setUp()
        let hook = HookCalls()
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start), hook: hook) {
            $0.fable.probe = false
        }
        _ = r.refresh(account: login(), force: false)
        #expect(hook.labels.isEmpty)
    }

    @Test func aTokenAccountWithoutAFileIsTokenMissing() throws {
        let t = try setUp()
        let r = refresher(t, accounts: [token("pool-a")], clock: ClockBox(Self.start))
        let result = r.refresh(account: token("pool-a"), force: false)
        guard case .failed(let issue) = result.status else {
            Issue.record("expected a failure")
            return
        }
        #expect(issue.code == .tokenMissing)
        #expect(t.fakeLines("args.log").isEmpty)
    }

    @Test func anAuthErrorIsLoginRejectedAndStoresNothing() throws {
        let t = try setUp(probe: "auth_error.jsonl")
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start))
        guard case .failed(let issue) = r.refresh(account: login(), force: false).status else {
            Issue.record("expected a failure")
            return
        }
        #expect(issue.code == .loginRejected)
        #expect(try ReadingStore(context: t.context).load(label: "main") == nil)
    }

    @Test func aFableProbeRunsOncePerDayWithItsOwnBudgetAndModel() throws {
        let t = try setUp()
        try t.fakeProbe("fable.jsonl", model: ProbeForm.fableModel, now: Self.start)
        let clock = ClockBox(Self.start)
        let r = refresher(t, accounts: [login()], clock: clock)

        let first = r.refresh(account: login(), force: false)
        #expect(first.fable == .probed)
        let models = t.fakeLines("models.log")
        #expect(models == ["haiku", ProbeForm.fableModel])
        let fableLine = try #require(
            t.fakeLines("args.log").last { $0.hasPrefix("-p") })
        #expect(fableLine.contains("--max-budget-usd 0.50"))
        let stored = try #require(try ReadingStore(context: t.context).load(label: "main"))
        #expect(stored.fable?.source == "probe")
        #expect(stored.fable?.usedPercent == 31.0)

        clock.advance(60)
        let forced = r.refresh(account: login(), force: true)
        #expect(forced.fable == .notRun)
        #expect(t.fakeLines("models.log") == ["haiku", ProbeForm.fableModel, "haiku"])

        clock.advance(24 * 3600)
        try t.fakeProbe("ok.jsonl", now: clock.now)
        try t.fakeProbe("fable.jsonl", model: ProbeForm.fableModel, now: clock.now)
        let next = r.refresh(account: login(), force: false)
        #expect(next.fable == .probed)
        #expect(t.fakeLines("models.log").suffix(2) == ["haiku", ProbeForm.fableModel])
    }

    @Test func aFableProbeTimeThatCannotBeWrittenLeavesTheTakenFableResultStanding() throws {
        let t = try setUp()
        try t.fakeProbe("fable.jsonl", model: ProbeForm.fableModel, now: Self.start)
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start))
        let folder = Layout.readingsFolders.reduce(t.context.dataRoot) {
            $0.appendingPathComponent($1, isDirectory: true)
        }
        // The result is heard right before its Fable time is noted, so the note meets the folder.
        let result = r.refresh(account: login(), force: false) { _ in
            _ = Darwin.chmod(folder.path, 0o500)
        }
        _ = Darwin.chmod(folder.path, 0o700)
        guard case .probed = result.status else {
            Issue.record("\(result.status)")
            return
        }
        #expect(result.fable == .probed)
        let stored = try #require(try ReadingStore(context: t.context).load(label: "main"))
        #expect(stored.fable?.usedPercent == 31.0)
    }

    @Test func noFableProbeRunsWhenTheSwitchIsFalseAndTheEstimateStands() throws {
        let t = try setUp()
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start)) {
            $0.fable.probe = false
        }
        let result = r.refresh(account: login(), force: false)
        #expect(result.fable == .notRun)
        #expect(t.fakeLines("models.log") == ["haiku"])
        let stored = try #require(try ReadingStore(context: t.context).load(label: "main"))
        #expect(stored.fable?.source == "estimate")
        #expect(stored.fable?.guaranteedRoomPercentOfCap == 8.8)
    }

    @Test func aFailedFableProbeKeepsTheEstimateAndStillCountsForTheDay() throws {
        let t = try setUp()
        try t.fake("probe-\(ProbeForm.fableModel).jsonl", "not stream json\n")
        let clock = ClockBox(Self.start)
        let r = refresher(t, accounts: [login()], clock: clock)
        let steps = RefreshSteps(t)
        let first = steps.run { r.refresh(account: login(), force: false) }
        guard case .failed = first.fable else {
            Issue.record("expected a Fable failure; \(steps.text)")
            return
        }
        let store = ReadingStore(context: t.context)
        guard let stored = steps.read({ try store.load(label: "main") }) else { return }
        #expect(stored.fable?.source == "estimate", "\(steps.text)")
        clock.advance(3600)
        _ = steps.run { r.refresh(account: login(), force: true) }
        #expect(
            t.fakeLines("models.log") == ["haiku", ProbeForm.fableModel, "haiku"], "\(steps.text)")
    }

    @Test func aRejectedFableProbeIsDatedWhenItBegan() throws {
        let t = try setUp()
        try t.fakeProbe("auth_error.jsonl", model: ProbeForm.fableModel, now: Self.start)
        let ticks = ClockBox(Self.start)
        var config = Config(accounts: [login()])
        config.fable.probe = true
        var r = Refresher(context: t.context, config: config)
        r.clock = {
            ticks.advance(10)
            return ticks.now
        }
        let result = r.refresh(account: login(), force: false)
        guard case .failed(let issue) = result.fable else {
            Issue.record("expected a Fable failure, got \(result.fable)")
            return
        }
        #expect(issue.code == .loginRejected)
        let began = try #require(result.fableFailedAt)
        let counted = try #require(
            try ReadingStore(context: t.context).load(label: "main")?.fableProbedAt)
        #expect(began == counted)
    }

    @Test func aFreshReadingSkipsTheProbeUnlessForced() throws {
        let t = try setUp()
        let clock = ClockBox(Self.start)
        let r = refresher(t, accounts: [login()], clock: clock) { $0.fable.probe = false }
        _ = r.refresh(account: login(), force: false)
        clock.advance(14 * 60)
        guard case .fresh = r.refresh(account: login(), force: false).status else {
            Issue.record("expected a skip")
            return
        }
        #expect(t.fakeLines("models.log").count == 1)
        guard case .probed = r.refresh(account: login(), force: true).status else {
            Issue.record("expected a probe")
            return
        }
        #expect(t.fakeLines("models.log").count == 2)
        clock.advance(16 * 60)
        guard case .probed = r.refresh(account: login(), force: false).status else {
            Issue.record("expected a probe after the age limit")
            return
        }
        #expect(t.fakeLines("models.log").count == 3)
    }

    @Test func theAgeLimitComesFromConfig() throws {
        let t = try setUp()
        let clock = ClockBox(Self.start)
        let r = refresher(t, accounts: [login()], clock: clock) {
            $0.fable.probe = false
            $0.picker.maxReadingAgeMinutes = 2
        }
        _ = r.refresh(account: login(), force: false)
        clock.advance(3 * 60)
        guard case .probed = r.refresh(account: login(), force: false).status else {
            Issue.record("expected a probe")
            return
        }
    }

    @Test func aHeldLockMakesTheCallerUseTheStoredReading() throws {
        let t = try setUp()
        let clock = ClockBox(Self.start)
        let r = refresher(t, accounts: [login()], clock: clock, lockWait: 0.3) {
            $0.fable.probe = false
        }
        _ = r.refresh(account: login(), force: false)
        let writer = NoFollowWriter(root: t.context.dataRoot)
        // The refresh just let this lock go, and a child another test is starting can hold it for
        // a moment, so the test takes it with a command's wait.
        let held = try #require(
            try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.lockName("main"),
                wait: TokenAccounts.probeLockWait(nil)))
        defer { held.release() }
        clock.advance(3600)
        let started = Date()
        let result = r.refresh(account: login(), force: false)
        guard case .usedStored(let reading) = result.status else {
            Issue.record("expected the stored reading, got \(result.status)")
            return
        }
        #expect(reading.sevenDay?.usedPercent == 45.6)
        #expect(Date().timeIntervalSince(started) >= 0.25)
        #expect(t.fakeLines("models.log").count == 1)
    }

    @Test func theWaitForAHeldLockEndsByTheAwakeTimeAndNotByTheWallClock() throws {
        let t = try setUp()
        let clock = ClockBox(Self.start)
        var r = refresher(t, accounts: [login()], clock: clock, lockWait: 30) {
            $0.fable.probe = false
        }
        _ = r.refresh(account: login(), force: false)
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let held = try #require(
            try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.lockName("main"),
                wait: TokenAccounts.probeLockWait(nil)))
        defer { held.release() }
        clock.advance(3600)
        // The awake time runs on 100 seconds for each look, so the wait of 30 ends at the second look.
        let looks = LookCounter()
        r.awakeTime = { TimeInterval(looks.next() * 100) }
        let started = Date()
        let result = r.refresh(account: login(), force: false)
        guard case .usedStored = result.status else {
            Issue.record("expected the stored reading, got \(result.status)")
            return
        }
        #expect(looks.count <= 4, "looks \(looks.count)")
        #expect(Date().timeIntervalSince(started) < 10)
    }

    /// Holds the account's lock while `save` stores a newer reading a second in, and returns how
    /// long the refresh with a wait of `wait` seconds took and what it gave.
    private func refreshWhileAReadingIsSavedUnderAHeldLock(
        _ t: TestHome, saved: Reading, wait: TimeInterval
    ) throws -> (result: AccountRefresh, seconds: TimeInterval) {
        let clock = ClockBox(Self.start)
        let r = refresher(t, accounts: [login()], clock: clock, lockWait: wait) {
            $0.fable.probe = false
        }
        _ = r.refresh(account: login(), force: false)
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let held = try #require(
            try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.lockName("main"),
                wait: TokenAccounts.probeLockWait(nil)))
        defer { held.release() }
        clock.advance(3600)
        let store = ReadingStore(context: t.context)
        var newer = saved
        newer.readAt = clock.now
        let later = newer
        // A thread of its own, because blocked tests can leave the shared queues without one.
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 1)
            try? store.save(later, label: "main")
        }
        let started = Date()
        let result = r.refresh(account: login(), force: false)
        return (result, Date().timeIntervalSince(started))
    }

    @Test func aWaitingCallerTakesTheReadingSavedWhileTheLockStaysHeld() throws {
        let t = try setUp()
        var saved = Reading(readAt: Self.start)
        saved.windows[WindowName.sevenDay] = WindowReading(
            usedPercent: 12, resetsAt: Self.start.addingTimeInterval(400_000),
            readAt: Self.start.addingTimeInterval(3600))
        let (result, seconds) = try refreshWhileAReadingIsSavedUnderAHeldLock(
            t, saved: saved, wait: 15)
        guard case .fresh(let reading) = result.status else {
            Issue.record("expected the new reading, got \(result.status)")
            return
        }
        #expect(reading.sevenDay?.usedPercent == 12)
        #expect(seconds < 10)
        #expect(t.fakeLines("models.log").count == 1)
    }

    /// Holds the account's lock while another caller's probe fails a second in, then lets it go.
    /// Returns what a refresh that waited for that lock gave and how many probes it started. A
    /// stored failure that stood before the call is `failedBefore`.
    private func refreshWhileAProbeFailsUnderAHeldLock(
        _ t: TestHome, force: Bool, fable: FableMode, failedBefore: Bool = false,
        reprobe: Bool = false
    ) throws -> (result: AccountRefresh, probes: Int) {
        let clock = ClockBox(Self.start)
        let store = ReadingStore(context: t.context)
        let old = Self.start.addingTimeInterval(-7_200)
        try store.save(
            Reading(
                readAt: old,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 40, resetsAt: Self.start.addingTimeInterval(3 * 86_400),
                        readAt: old)
                ]), label: "main")
        if failedBefore { try store.noteFailedCheck(label: "main", at: Self.start) }
        let r = refresher(t, accounts: [login()], clock: clock, lockWait: 15) {
            $0.fable.probe = false
        }
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let held = try #require(
            try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.lockName("main"),
                wait: TokenAccounts.probeLockWait(nil)))
        defer { held.release() }
        // A thread of its own, because blocked tests can leave the shared queues without one.
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 1)
            try? store.noteFailedCheck(label: "main", at: Self.start)
            held.release()
        }
        let result =
            reprobe
            ? r.refresh(
                accounts: [login()], force: force, fable: fable,
                reprobe: ["main": old])[0]
            : r.refresh(account: login(), force: force, fable: fable)
        let probes = t.fakeLines("args.log").filter { $0.hasPrefix("-p") }.count
        return (result, probes)
    }

    @Test func aPickWithAnEarlyProbeAskedForTakesTheFailureItWaitedForToo() throws {
        let t = try setUp()
        let (result, probes) = try refreshWhileAProbeFailsUnderAHeldLock(
            t, force: false, fable: .none, reprobe: true)
        guard case .usedStored = result.status else {
            Issue.record("expected the stored reading to stand, got \(result.status)")
            return
        }
        #expect(probes == 0)
    }

    @Test func aPickThatWaitedForTheLockUsesTheFailureItFoundInsteadOfProbingAgain() throws {
        let t = try setUp()
        let (result, probes) = try refreshWhileAProbeFailsUnderAHeldLock(
            t, force: false, fable: .none)
        guard case .usedStored = result.status else {
            Issue.record("expected the stored reading to stand, got \(result.status)")
            return
        }
        #expect(probes == 0)
    }

    @Test func aRefreshThatAsksToProbeARejectedSignInAgainProbesAfterAFailureItWaitedFor() throws {
        let t = try setUp()
        let (result, probes) = try refreshWhileAProbeFailsUnderAHeldLock(
            t, force: false, fable: .daily, reprobe: true)
        guard case .probed = result.status else {
            Issue.record("expected a probe, got \(result.status)")
            return
        }
        #expect(probes == 1)
    }

    @Test func aMenuRefreshAForceAndALonePickStillProbeAfterAFailure() throws {
        for (force, fable, before) in [
            (false, FableMode.daily, false), (true, FableMode.none, false),
            (false, FableMode.none, true),
        ] {
            let t = try setUp()
            let (result, probes) = try refreshWhileAProbeFailsUnderAHeldLock(
                t, force: force, fable: fable, failedBefore: before)
            guard case .probed = result.status else {
                Issue.record("expected a probe for \(force) \(fable) \(before): \(result.status)")
                continue
            }
            #expect(probes == 1)
        }
    }

    @Test func aWaitingCallerKeepsWaitingWhenTheRegistryNoLongerHoldsTheAccount() throws {
        let t = try setUp()
        var other = login()
        other.email = "other@example.com"
        try ConfigStore(context: t.context).save(Config(accounts: [other]))
        var saved = Reading(readAt: Self.start)
        saved.windows[WindowName.sevenDay] = WindowReading(
            usedPercent: 12, resetsAt: Self.start.addingTimeInterval(400_000),
            readAt: Self.start.addingTimeInterval(3600))
        let (result, seconds) = try refreshWhileAReadingIsSavedUnderAHeldLock(
            t, saved: saved, wait: 3)
        if case .fresh = result.status { Issue.record("took a reading of another account") }
        #expect(seconds >= 2.5)
    }

    /// The Mac sleeps while the probe runs: the clock is eight hours on when `claude` ends, but
    /// the probe ran for a moment. The answer is dated at its start plus that moment.
    @Test func aReadingIsDatedByTheRunningTimeWhenTheClockJumpsDuringTheProbe() throws {
        let t = try setUp()
        var config = Config(accounts: [login()])
        config.fable.probe = false
        var r = Refresher(context: t.context, config: config)
        let log = t.home.appendingPathComponent(".ab-fake/models.log").path
        r.clock = {
            FileManager.default.fileExists(atPath: log)
                ? Self.start.addingTimeInterval(8 * 3600) : Self.start
        }
        let result = r.refresh(account: login(), force: false)
        guard case .probed(let reading) = result.status else {
            Issue.record("expected a probe, got \(result.status)")
            return
        }
        #expect(reading.readAt >= Self.start)
        #expect(reading.readAt < Self.start.addingTimeInterval(60))
        #expect(reading.fiveHour?.readAt == reading.readAt)
    }

    @Test func aHeldLockWithNothingStoredFails() throws {
        let t = try setUp()
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start), lockWait: 0.3)
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let held = try #require(
            try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.lockName("main"), wait: 1))
        defer { held.release() }
        guard case .failed(let issue) = r.refresh(account: login(), force: false).status else {
            Issue.record("expected a failure")
            return
        }
        #expect(issue.code == .checkFailed)
    }

    /// A lock the account's last probe let go can stay held for a moment while a child another
    /// test is starting still has it. A refresh waits that out, as the tool does, and probes.
    @Test func aLockStillHeldForAMomentAfterItsReleaseIsWaitedFor() throws {
        let t = try setUp()
        let steps = RefreshSteps(t)
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start)) {
            $0.fable.probe = false
        }
        let held = try #require(
            try NoFollowWriter(root: t.context.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: Layout.lockName("main"), wait: 1))
        // A thread of its own: on a full run no thread of the shared pool is free for minutes.
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.3)
            held.release()
        }
        let result = steps.run { r.refresh(account: login(), force: false) }
        guard case .probed = result.status else {
            Issue.record("expected the refresh to wait for the lock; \(steps.text)")
            return
        }
        #expect(t.fakeLines("models.log") == ["haiku"], "\(steps.text)")
    }

    /// Polls `condition` for at most two minutes.
    func waitUntil(_ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(120)
        while Date() < end {
            if condition() { return true }
            usleep(20_000)
        }
        return condition()
    }

    /// True once the fake `claude` holds a probe of `label` until the test lets it go.
    func held(_ t: TestHome, _ label: String) -> Bool {
        FileManager.default.fileExists(
            atPath: t.home.appendingPathComponent(".ab-fake/held-\(label)").path)
    }

    @Test func twoAccountsAreProbedAtTheSameTime() throws {
        let t = try setUp()
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        _ = try t.makeTokenFile(label: "pool-b", secret: Canaries.oauth())
        // Both probes are let go only once both wait, so no timing decides whether they overlap.
        try t.fake("hold-pool-a", "")
        try t.fake("hold-pool-b", "")
        defer {
            try? t.fake("go-pool-a", "")
            try? t.fake("go-pool-b", "")
        }
        let accounts = [token("pool-a"), token("pool-b")]
        let r = refresher(t, accounts: accounts, clock: ClockBox(Self.start)) {
            $0.fable.probe = false
            // No probe timeout ends a held probe.
            $0.probe.timeoutSeconds = 600
        }
        let refresh = RefreshInBackground { r.refresh(accounts: accounts, force: false) }
        let bothHeld = waitUntil { held(t, "pool-a") && held(t, "pool-b") }
        try t.fake("go-pool-a", "")
        try t.fake("go-pool-b", "")
        let results = try #require(refresh.wait(), "the refresh still ran after five minutes")
        #expect(bothHeld, "the two probes did not wait at the same time within two minutes")
        #expect(results.map(\.label) == ["pool-a", "pool-b"])
        #expect(results.allSatisfy { if case .probed = $0.status { true } else { false } })
        #expect(t.fakeLines("models.log").count == 2)
        // The fake writes each probe's start and end in the order they happen: the two probes
        // overlap when each one started before the other ended.
        let order = t.fakeLines("spans.log")
        let startA = try #require(order.firstIndex(of: "start pool-a"))
        let endA = try #require(order.firstIndex(of: "end pool-a"))
        let startB = try #require(order.firstIndex(of: "start pool-b"))
        let endB = try #require(order.firstIndex(of: "end pool-b"))
        #expect(startA < endB && startB < endA)
    }

    /// The probes' start and end records from the fake, in the order they happened.
    func spans(_ t: TestHome) -> [(event: String, name: String)] {
        t.fakeLines("spans.log").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }
    }

    /// The most probes that were running at one time.
    func mostAtOnce(_ t: TestHome) -> Int {
        var running = 0
        var most = 0
        for span in spans(t) {
            running += span.event == "start" ? 1 : -1
            most = max(most, running)
        }
        return most
    }

    func manyTokenAccounts(_ t: TestHome) throws -> [Account] {
        let accounts = (0..<(Refresher.maxProbesAtOnce + 2)).map { token("pool-\($0)") }
        for account in accounts {
            _ = try t.makeTokenFile(label: account.label, secret: Canaries.oauth())
        }
        return accounts
    }

    @Test func moreAccountsThanTheCapAreAllProbedWithNoMoreThanTheCapAtOnce() throws {
        let t = try setUp()
        try t.fake("delay", "1")
        let accounts = try manyTokenAccounts(t)
        let r = refresher(t, accounts: accounts, clock: ClockBox(Self.start)) {
            $0.fable.probe = false
        }
        let results = r.refresh(accounts: accounts, force: false)
        #expect(results.map(\.label) == accounts.map(\.label))
        #expect(results.allSatisfy { if case .probed = $0.status { true } else { false } })
        let started = spans(t).filter { $0.event == "start" }.map(\.name)
        #expect(started.sorted() == accounts.map(\.label).sorted())
        // The cap section 6.4 states, and every slot in use while enough accounts wait.
        #expect(Refresher.maxProbesAtOnce == 8)
        #expect(mostAtOnce(t) == 8)
    }

    @Test func anAccountWhoseProbeHasNotBegunAtTheDeadlineIsNotStartedAndNothingIsObserved()
        throws
    {
        let t = try setUp()
        try t.fake("delay", "2")
        let accounts = try manyTokenAccounts(t)
        var r = refresher(t, accounts: accounts, clock: ClockBox(Self.start)) {
            $0.fable.probe = false
        }
        // The refresh starts at the third account, whose lock another probe holds past the
        // deadline; the two before it wait for a thread.
        r.firstAccount = { _ in 2 }
        r.lockWaitSeconds = 3
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let held = try #require(
            try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.lockName("pool-2"), wait: 1))
        defer { held.release() }
        let results = r.refresh(accounts: accounts, force: false, deadline: 1)
        // The lock frees after the deadline while that account's thread still waits for it.
        held.release()
        let names = accounts.map(\.label)
        let probed = Array(names[3...])
        #expect(results.filter { $0.status == .notStarted }.map(\.label) == Array(names[0...2]))
        #expect(results.filter(\.failed).map(\.label) == probed)
        var observations = StatusObservations()
        observations.add(results)
        #expect(observations.probe.keys.sorted() == probed.sorted())
        // Let every probe that began end: none began after the deadline.
        let until = Date().addingTimeInterval(20)
        while Date() < until {
            let records = spans(t)
            let starts = records.filter { $0.event == "start" }.count
            if starts >= probed.count && records.count == 2 * starts { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        Thread.sleep(forTimeInterval: 0.5)
        let started = Set(spans(t).filter { $0.event == "start" }.map(\.name))
        #expect(started == Set(probed))
    }

    @Test func anAccountStillWaitingForASlotAtTheDeadlineIsNotTouchedAfterIt() throws {
        let t = try setUp()
        try t.fake("delay", "2")
        let accounts = try manyTokenAccounts(t)
        var r = refresher(t, accounts: accounts, clock: ClockBox(Self.start)) {
            $0.fable.probe = false
        }
        r.firstAccount = { _ in 0 }
        let results = r.refresh(accounts: accounts, force: false, deadline: 1)
        let waiting = Array(accounts.map(\.label).suffix(2))
        #expect(results.filter { $0.status == .notStarted }.map(\.label) == waiting)
        // Let every probe that began end, then give the threads time to take another account.
        let until = Date().addingTimeInterval(20)
        while Date() < until {
            let records = spans(t)
            let starts = records.filter { $0.event == "start" }.count
            if starts >= Refresher.maxProbesAtOnce && records.count == 2 * starts { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        Thread.sleep(forTimeInterval: 1)
        // No account is handed out after the deadline, so not even its lock is taken.
        let locks = t.context.dataRoot.appendingPathComponent("locks")
        for label in waiting {
            let lock = locks.appendingPathComponent(Layout.lockName(label))
            #expect(!FileManager.default.fileExists(atPath: lock.path), "\(label)")
        }
        #expect(Set(spans(t).map(\.name)).isDisjoint(with: waiting))
    }

    /// A fresh plain reading whose Fable probe is due, stored for `label`.
    func storeFreshWithFableDue(_ t: TestHome, _ label: String) throws {
        try ReadingStore(context: t.context).save(
            Reading(
                readAt: Self.start,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 10, resetsAt: Self.start.addingTimeInterval(3 * 86_400),
                        readAt: Self.start),
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 5, resetsAt: Self.start.addingTimeInterval(3_600),
                        readAt: Self.start),
                ]), label: label)
    }

    /// A Fable probe costs cents, and a Fable pick skips an account that may take no Fable launch
    /// whatever its Fable reading says. `refresh` keeps the daily reading for every account.
    @Test func aFablePickProbesFableOnlyForAnAccountThatMayTakeTheLaunch() throws {
        let cases: [(role: String, allowed: Bool?, probed: Bool)] = [
            (Role.main, nil, false), (Role.main, false, false), (Role.pool, false, false),
            (Role.main, true, true), (Role.pool, nil, true),
        ]
        for (role, allowed, probed) in cases {
            let name = "\(role) \(String(describing: allowed))"
            let t = try setUp()
            try t.fakeProbe("fable.jsonl", model: ProbeForm.fableModel, now: Self.start)
            var account = login()
            account.role = role
            account.fable = allowed.map { AccountFable(allowLaunches: $0) }
            func fableProbes() -> Int {
                t.fakeLines("models.log").filter { $0 == ProbeForm.fableModel }.count
            }
            let r = refresher(t, accounts: [account], clock: ClockBox(Self.start))
            // With nothing stored, both probes are due.
            let pick = r.refresh(account: account, force: false, fable: .forPick)
            #expect(!pick.failed, "\(name)")
            #expect(pick.fable == (probed ? .probed : .notRun), "\(name)")
            #expect(t.fakeLines("models.log").count == (probed ? 2 : 1), "\(name)")
            #expect(fableProbes() == (probed ? 1 : 0), "\(name)")
            _ = r.refresh(account: account, force: false)
            #expect(fableProbes() == 1, "\(name)")
        }
    }

    @Test func noFableProbeBeginsAfterTheDeadlineForAnAccountStillWaitingForItsLock() throws {
        let t = try setUp()
        try t.fakeProbe("fable.jsonl", model: ProbeForm.fableModel, now: Self.start)
        let account = login()
        try storeFreshWithFableDue(t, account.label)
        var r = refresher(t, accounts: [account], clock: ClockBox(Self.start))
        r.lockWaitSeconds = 4
        let held = try #require(
            try NoFollowWriter(root: t.context.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: Layout.lockName(account.label), wait: 1))
        defer { held.release() }
        let results = r.refresh(accounts: [account], force: false, fable: .forPick, deadline: 1)
        #expect(results.map(\.status) == [.notStarted])
        // The lock frees after the deadline while the account's thread still waits for it.
        held.release()
        let store = ReadingStore(context: t.context)
        func fableTried() -> Bool {
            t.fakeLines("models.log").contains(ProbeForm.fableModel)
                || (try? store.load(label: account.label))?.fableProbedAt != nil
        }
        let until = Date().addingTimeInterval(2)
        while Date() < until && !fableTried() { Thread.sleep(forTimeInterval: 0.05) }
        #expect(!fableTried())
        #expect(t.fakeLines("models.log").isEmpty)
    }

    @Test(arguments: ["a fresh plain reading", "a plain probe", "a token account's plain probe"])
    func aFableProbeStillRunningAtTheDeadlineLeavesThePlainResultToStand(_ plain: String)
        throws
    {
        let t = try setUp()
        try t.fakeProbe("fable.jsonl", model: ProbeForm.fableModel, now: Self.start)
        try t.fake("delay-\(ProbeForm.fableModel)", "3")
        let plainFresh = plain == "a fresh plain reading"
        let tokenAccount = plain == "a token account's plain probe"
        let account = tokenAccount ? token("pool-a") : login()
        var accounts: [Account] = [account]
        if tokenAccount {
            _ = try t.makeTokenFile(label: account.label, secret: Canaries.oauth())
            // Another account already holds the reset times this account's plain probe reads.
            accounts.append(token("pool-b"))
            let same = ProbeReader.parse(
                try t.probeFixture("ok.jsonl", now: Self.start), readAt: Self.start)
            guard case .reading(let twin) = same else {
                Issue.record("expected a reading for pool-b")
                return
            }
            try ReadingStore(context: t.context).save(twin, label: "pool-b")
        }
        if plainFresh { try storeFreshWithFableDue(t, account.label) }
        let r = refresher(t, accounts: accounts, clock: ClockBox(Self.start))
        let results = r.refresh(accounts: [account], force: false, fable: .forPick, deadline: 2)
        // At the deadline only the Fable probe runs, after a fresh reading or a plain probe.
        switch (plainFresh, results.first?.status) {
        case (true, .fresh?), (false, .probed?): break
        default: Issue.record("expected the plain step, got \(String(describing: results.first))")
        }
        // What the plain probe's duplicate check found stands with it.
        let duplicate: DuplicateCheck = tokenAccount ? .sameAs("pool-b") : .notRun
        #expect(results.first?.duplicate == duplicate)
        var observations = StatusObservations()
        observations.add(results)
        let observed = observations.probe[account.label]
        #expect(plainFresh ? observed == nil : observed != nil && observed?.error == nil)
        let warned: DuplicateCheck? = tokenAccount ? .sameAs("pool-b") : nil
        #expect(observations.duplicates[account.label] == warned)
        // The Fable probe ends on its own and saves what it read.
        let store = ReadingStore(context: t.context)
        func fableSaved() -> Bool {
            (try? store.load(label: account.label))?.fable?.source == ReadingSource.probe
        }
        let until = Date().addingTimeInterval(10)
        while Date() < until && !fableSaved() { Thread.sleep(forTimeInterval: 0.05) }
        #expect(fableSaved())
    }

    @Test func aFableReplyIsMergedByTheClockAfterItsProbe() throws {
        let t = try setUp()
        let account = login()
        try storeFreshWithFableDue(t, account.label)
        // A Fable reply whose windows carry no reset time.
        try t.fake(
            "probe-\(ProbeForm.fableModel).jsonl",
            stream(
                "\"five_hour\":{\"utilization\":0.2},\"seven_day\":{\"utilization\":0.5},"
                    + "\"\(WindowName.fable)\":{\"utilization\":0.3}"))
        // The clock is set 400 days ahead while the Fable probe runs.
        let ahead = Self.start.addingTimeInterval(400 * 86_400)
        let models = t.home.appendingPathComponent(".ab-fake/models.log")
        var r = refresher(t, accounts: [account], clock: ClockBox(Self.start))
        r.clock = {
            let ran = (try? String(contentsOf: models, encoding: .utf8)) ?? ""
            return ran.contains(ProbeForm.fableModel) ? ahead : Self.start
        }
        // The clock was set, the Mac did not sleep: the awake time moves with it.
        r.awakeTime = {
            let ran = (try? String(contentsOf: models, encoding: .utf8)) ?? ""
            return ran.contains(ProbeForm.fableModel) ? ahead.timeIntervalSince(Self.start) : 0
        }
        #expect(r.refresh(account: account, force: false, fable: .forPick).fable == .probed)
        // Both stored reset times had passed when the reply was read, so the reply's windows
        // replace them, and the reading keeps no reset time that would let it move the prune
        // cutoff.
        let stored = try #require(try ReadingStore(context: t.context).load(label: account.label))
        #expect(stored.readAt == ahead)
        #expect(stored.fiveHour?.resetsAt == nil && stored.sevenDay?.resetsAt == nil)
        try ConfigStore(context: t.context).save(Config(accounts: [account]))
        try HookRecord(context: t.context).record(.empty)
        let h = ReadingHistory(context: t.context)
        let before = Reading(
            readAt: Self.start,
            windows: [
                WindowName.sevenDay: WindowReading(
                    usedPercent: 10, resetsAt: Self.start.addingTimeInterval(86_400),
                    readAt: Self.start)
            ])
        try h.append(
            StatusBuilder.historyLine(account: account, reading: before, state: "ok"),
            label: account.label)
        try StatusBuilder.rebuild(context: t.context, now: ahead)
        #expect(try h.read(label: account.label).first?.at == Self.start)
    }

    /// Two picks probe one account: the earlier one fails, a later one works, and the earlier one
    /// writes its result last, after the pick lock.
    @Test(arguments: [true, false]) func aFailureOlderThanTheStoredReadingChangesNothing(
        failsAfterLoginRejected: Bool
    ) throws {
        let t = try setUp(probe: failsAfterLoginRejected ? "auth_error.jsonl" : "no_event.jsonl")
        let account = login()
        let clock = ClockBox(Self.start)
        let r = refresher(t, accounts: [account], clock: clock) { $0.fable.probe = false }
        let failed = r.refresh(account: account, force: true)
        #expect(failed.failed)
        clock.advance(60)
        try t.fakeProbe("ok.jsonl", now: clock.now)
        let worked = r.refresh(account: account, force: true)
        guard case .probed = worked.status else {
            Issue.record("expected a probe, got \(worked.status)")
            return
        }
        try ConfigStore(context: t.context).save(Config(accounts: [account]))
        try HookRecord(context: t.context).record(.empty)
        var first = StatusObservations()
        first.add([worked])
        try StatusBuilder.rebuild(context: t.context, observations: first, now: clock.now)
        var late = StatusObservations()
        late.add([failed])
        let document = try StatusBuilder.rebuild(
            context: t.context, observations: late, now: clock.now.addingTimeInterval(5))
        let row = try #require(document?.accounts.first)
        // A rejection stays: it is dated by the stored reading's own rule, not this one.
        #expect(row.error?.code == (failsAfterLoginRejected ? "login_rejected" : nil))
        #expect(row.state == (failsAfterLoginRejected ? "error" : "ok"))
    }

    @Test func aFailureNewerThanTheStoredReadingStillShows() throws {
        let t = try setUp()
        let account = login()
        let clock = ClockBox(Self.start)
        let r = refresher(t, accounts: [account], clock: clock) { $0.fable.probe = false }
        let worked = r.refresh(account: account, force: true)
        clock.advance(60)
        try t.fakeProbe("no_event.jsonl", now: clock.now)
        let failed = r.refresh(account: account, force: true)
        #expect(failed.failed)
        try ConfigStore(context: t.context).save(Config(accounts: [account]))
        try HookRecord(context: t.context).record(.empty)
        for result in [worked, failed] {
            var seen = StatusObservations()
            seen.add([result])
            try StatusBuilder.rebuild(context: t.context, observations: seen, now: clock.now)
        }
        let document = try StatusBuilder.rebuild(context: t.context, now: clock.now)
        #expect(document?.accounts.first?.error?.code == "check_failed")
    }

    @Test func aPlainReplyIsMergedByTheClockAfterItsProbe() throws {
        let t = try setUp()
        let account = login()
        let old = Self.start.addingTimeInterval(-7_200)
        try ReadingStore(context: t.context).save(
            Reading(
                readAt: old,
                windows: [
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 10, resetsAt: Self.start.addingTimeInterval(3 * 3_600),
                        readAt: old),
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 20, resetsAt: Self.start.addingTimeInterval(3 * 86_400),
                        readAt: old),
                ]), label: account.label)
        // A plain reply whose windows carry no reset time.
        try t.fake(
            "probe.jsonl",
            stream("\"five_hour\":{\"utilization\":0.2},\"seven_day\":{\"utilization\":0.5}"))
        // The clock is set 400 days ahead while the plain probe runs.
        let ahead = Self.start.addingTimeInterval(400 * 86_400)
        let models = t.home.appendingPathComponent(".ab-fake/models.log")
        var r = refresher(t, accounts: [account], clock: ClockBox(Self.start))
        r.clock = {
            let ran = (try? String(contentsOf: models, encoding: .utf8)) ?? ""
            return ran.contains("haiku") ? ahead : Self.start
        }
        r.awakeTime = {
            let ran = (try? String(contentsOf: models, encoding: .utf8)) ?? ""
            return ran.contains("haiku") ? ahead.timeIntervalSince(Self.start) : 0
        }
        let result = r.refresh(account: account, force: false, fable: .none)
        #expect(!result.failed)
        // Both stored reset times had passed when the reply was read, so the reply's windows
        // replace them, and the reading keeps no reset time that would let it move the prune
        // cutoff.
        let stored = try #require(try ReadingStore(context: t.context).load(label: account.label))
        #expect(stored.readAt == ahead)
        #expect(stored.fiveHour?.resetsAt == nil && stored.sevenDay?.resetsAt == nil)
        try ConfigStore(context: t.context).save(Config(accounts: [account]))
        try HookRecord(context: t.context).record(.empty)
        let h = ReadingHistory(context: t.context)
        let before = Reading(
            readAt: Self.start,
            windows: [
                WindowName.sevenDay: WindowReading(
                    usedPercent: 10, resetsAt: Self.start.addingTimeInterval(86_400),
                    readAt: Self.start)
            ])
        try h.append(
            StatusBuilder.historyLine(account: account, reading: before, state: "ok"),
            label: account.label)
        try StatusBuilder.rebuild(context: t.context, now: ahead)
        #expect(try h.read(label: account.label).first?.at == Self.start)
    }

    @Test(arguments: ["plain", "Fable"])
    func aClockSetBackBetweenTheReadingsTimeAndItsMergeKeepsTheBound(_ probe: String) throws {
        let t = try setUp()
        let account = login()
        let fable = probe == "Fable"
        // Stored reset times still ahead of the real clock: a fresh reading whose Fable probe is
        // due, or a stale one the plain probe replaces.
        if fable {
            try storeFreshWithFableDue(t, account.label)
        } else {
            let old = Self.start.addingTimeInterval(-3_600)
            try ReadingStore(context: t.context).save(
                Reading(
                    readAt: old,
                    windows: [
                        WindowName.fiveHour: WindowReading(
                            usedPercent: 5, resetsAt: Self.start.addingTimeInterval(3_600),
                            readAt: old),
                        WindowName.sevenDay: WindowReading(
                            usedPercent: 10, resetsAt: Self.start.addingTimeInterval(3 * 86_400),
                            readAt: old),
                    ]), label: account.label)
        }
        // A reply whose windows carry no reset time.
        let windows = "\"five_hour\":{\"utilization\":0.2},\"seven_day\":{\"utilization\":0.3}"
        if fable {
            try t.fake(
                "probe-\(ProbeForm.fableModel).jsonl",
                stream(windows + ",\"\(WindowName.fable)\":{\"utilization\":0.4}"))
        } else {
            try t.fake("probe.jsonl", stream(windows))
        }
        // The clock reads 400 days ahead once, when the probe ends, and is set back right after.
        let lead: TimeInterval = 400 * 86_400
        let ahead = Self.start.addingTimeInterval(lead)
        let models = t.home.appendingPathComponent(".ab-fake/models.log")
        let model = fable ? ProbeForm.fableModel : "haiku"
        let once = FirstClaim()
        var r = refresher(t, accounts: [account], clock: ClockBox(Self.start))
        r.clock = {
            let ran = (try? String(contentsOf: models, encoding: .utf8)) ?? ""
            return ran.contains(model) && once.claim() ? ahead : Self.start
        }
        r.awakeTime = {
            let ran = (try? String(contentsOf: models, encoding: .utf8)) ?? ""
            return ran.contains(model) ? lead : 0
        }
        let result = r.refresh(account: account, force: false, fable: fable ? .forPick : .none)
        #expect(!result.failed)
        // The merge judged the stored reset times at the reading's own time, when both had
        // passed, so the reply's windows replace them and the reading keeps no reset time.
        let stored = try #require(try ReadingStore(context: t.context).load(label: account.label))
        #expect(stored.readAt == ahead)
        #expect(stored.fiveHour?.resetsAt == nil && stored.sevenDay?.resetsAt == nil)

        // Lines of 50 days, 20 days, 2 days and 1 hour, another account's reading taken at the
        // real time, then a rebuild while the clock is ahead again.
        let other = token("other")
        try ReadingStore(context: t.context).save(
            Reading(
                readAt: Self.start,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 20, resetsAt: Self.start.addingTimeInterval(3 * 86_400),
                        readAt: Self.start)
                ]), label: other.label)
        try ConfigStore(context: t.context).save(Config(accounts: [account, other]))
        try HookRecord(context: t.context).record(.empty)
        let h = ReadingHistory(context: t.context)
        let log = EventLog(context: t.context)
        let ages: [TimeInterval] = [50 * 86_400, 20 * 86_400, 2 * 86_400, 3_600]
        for (index, ago) in ages.enumerated() {
            let at = Self.start.addingTimeInterval(-ago)
            let line = Reading(
                readAt: at,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: Double(10 + index), resetsAt: at.addingTimeInterval(86_400),
                        readAt: at)
                ])
            try h.append(
                StatusBuilder.historyLine(account: account, reading: line, state: "ok"),
                label: account.label)
            try log.append(
                [
                    EventDraft(
                        label: account.label, accountKey: account.accountKey,
                        type: EventType.limited, code: nil, window: "weekly", resetsAt: nil,
                        notBefore: nil, text: "Limited.")
                ], now: at)
        }
        try StatusBuilder.rebuild(context: t.context, now: ahead.addingTimeInterval(60))
        // Retention counts back from the other account's reading: only the line and the event
        // older than 35 days go.
        let left = try h.read(label: account.label).map { Self.start.timeIntervalSince($0.at) }
        #expect(left == Array(ages.dropFirst()) + [-lead])
        let seqs = try log.answer(EventsQuery(), now: Self.start).events.map(\.seq)
        #expect(Array(seqs.prefix(3)) == [2, 3, 4])
    }

    @Test(arguments: ["plain", "Fable"])
    func aStoredResetTimeThatPassedAMinuteBeforeTheReplyIsNotKept(_ probe: String) throws {
        let t = try setUp()
        let account = login()
        let fable = probe == "Fable"
        // Both stored reset times passed a minute before the reply's own time. The plain case's
        // reading is stale; the Fable case's is fresh, with its Fable probe due, and its reset
        // times pass while that probe runs.
        let at = Self.start.addingTimeInterval(fable ? -120 : -7_200)
        let passed = Self.start.addingTimeInterval(-60)
        try ReadingStore(context: t.context).save(
            Reading(
                readAt: at,
                windows: [
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 5, resetsAt: passed, readAt: at),
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 10, resetsAt: passed, readAt: at),
                ]), label: account.label)
        // A reply whose windows carry no reset time.
        let windows = "\"five_hour\":{\"utilization\":0.2},\"seven_day\":{\"utilization\":0.3}"
        if fable {
            try t.fake(
                "probe-\(ProbeForm.fableModel).jsonl",
                stream(windows + ",\"\(WindowName.fable)\":{\"utilization\":0.4}"))
        } else {
            try t.fake("probe.jsonl", stream(windows))
        }
        var r = refresher(t, accounts: [account], clock: ClockBox(Self.start))
        if fable {
            let models = t.home.appendingPathComponent(".ab-fake/models.log").path
            r.clock = {
                FileManager.default.fileExists(atPath: models)
                    ? Self.start : Self.start.addingTimeInterval(-90)
            }
            r.awakeTime = { FileManager.default.fileExists(atPath: models) ? 90 : 0 }
        }
        let result = r.refresh(account: account, force: false, fable: fable ? .forPick : .none)
        #expect(!result.failed)
        #expect(t.fakeLines("models.log").count == 1)
        if fable { #expect(result.fable == .probed) }
        // The merge judged both stored reset times at the reply's own time, when they had passed,
        // so the reply's windows replace them.
        let stored = try #require(try ReadingStore(context: t.context).load(label: account.label))
        #expect(stored.readAt == Self.start)
        #expect(stored.fiveHour?.resetsAt == nil && stored.sevenDay?.resetsAt == nil)
    }

    /// A reading two minutes old whose `window` reset a minute before `start`, the other ahead.
    func storeAReadingPastItsReset(_ t: TestHome, _ label: String, window: String) throws {
        let at = Self.start.addingTimeInterval(-120)
        func reset(_ name: String) -> Date {
            Self.start.addingTimeInterval(name == window ? -60 : 3_600)
        }
        try ReadingStore(context: t.context).save(
            Reading(
                readAt: at,
                windows: [
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 97, resetsAt: reset(WindowName.fiveHour), readAt: at),
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 97, resetsAt: reset(WindowName.sevenDay), readAt: at),
                ]), label: label)
    }

    @Test(arguments: [WindowName.fiveHour, WindowName.sevenDay])
    func aYoungReadingWhoseResetPassedIsProbedOnceByAPickAndByARefresh(window: String) throws {
        for mode in [FableMode.none, .daily] {
            let t = try setUp()
            let account = login()
            try storeAReadingPastItsReset(t, account.label, window: window)
            let r = refresher(t, accounts: [account], clock: ClockBox(Self.start)) {
                $0.fable.probe = false
            }
            let first = r.refresh(accounts: [account], force: false, fable: mode).first
            guard case .probed(let reading) = first?.status else {
                Issue.record("expected a probe, got \(String(describing: first?.status))")
                continue
            }
            #expect(
                r.refresh(accounts: [account], force: false, fable: mode).first?.status
                    == .fresh(reading))
            #expect(t.fakeLines("models.log").count == 1)
        }
    }

    /// Several picks find the same passed reset time and wait for one account. The first one's
    /// probe serves the others, and only `--force` probes again.
    @Test func aPickThatWaitedUsesTheReadingStoredMeanwhileAfterAReset() throws {
        for force in [false, true] {
            let t = try setUp()
            let account = login()
            try storeAReadingPastItsReset(t, account.label, window: WindowName.fiveHour)
            let store = ReadingStore(context: t.context)
            let ahead = Self.start.addingTimeInterval(3_600)
            let newer = Reading(
                readAt: Self.start,
                windows: [
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 1, resetsAt: ahead, readAt: Self.start),
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 20, resetsAt: ahead, readAt: Self.start),
                ])
            var r = refresher(t, accounts: [account], clock: ClockBox(Self.start)) {
                $0.fable.probe = false
            }
            // The clock is read before the wait for the lock and again once it is held, just
            // before the reading is loaded again. The second read stands for the wait.
            let reads = HookCalls()
            r.clock = {
                reads.add("read")
                if reads.labels.count == 2 { try? store.save(newer, label: account.label) }
                return Self.start
            }
            let result = try #require(
                r.refresh(accounts: [account], force: force, fable: .none).first)
            if force {
                guard case .probed = result.status else {
                    Issue.record("expected a probe, got \(result.status)")
                    continue
                }
                #expect(t.fakeLines("models.log").count == 1)
            } else {
                #expect(result.status == .fresh(newer))
                #expect(t.fakeLines("models.log").isEmpty)
            }
        }
    }

    @Test func eachResultIsHeardBeforeTheAccountsProbeLockIsLetGo() throws {
        let t = try setUp()
        let account = login()
        let r = refresher(t, accounts: [account], clock: ClockBox(Self.start)) {
            $0.fable.probe = false
        }
        let context = t.context
        @Sendable func lockIsHeld() -> Bool {
            guard
                let lock = try? NoFollowWriter(root: context.dataRoot).acquireLock(
                    folders: Layout.locksFolders, name: Layout.lockName(account.label), wait: 0)
            else { return true }
            lock.release()
            return false
        }
        var heardHeld: Bool?
        let one = r.refresh(account: account, force: true) { _ in heardHeld = lockIsHeld() }
        #expect(one.status != .notStarted)
        #expect(heardHeld == true)
        let watched = Box<Bool>()
        let watch = RefreshWatch(onResult: { _ in watched.value = lockIsHeld() })
        _ = r.refresh(accounts: [account], force: true, watch: watch)
        #expect(watched.value == true)
        // Free again once the refresh has returned, though a child another test is starting can
        // hold it for a moment.
        let free = try NoFollowWriter(root: context.dataRoot).acquireLock(
            folders: Layout.locksFolders, name: Layout.lockName(account.label),
            wait: TokenAccounts.probeLockWait(nil))
        #expect(free != nil)
        free?.release()
        #expect(t.fakeLines("models.log") == ["haiku", "haiku"])
    }

    @Test func aFableProbeOfARefreshWithNoWatchCountsAsTriedOnceItEnds() throws {
        let t = try setUp()
        try t.fakeProbe("fable.jsonl", model: ProbeForm.fableModel, now: Self.start)
        let account = login()
        let r = refresher(t, accounts: [account], clock: ClockBox(Self.start))
        let results = r.refresh(accounts: [account], force: false)
        #expect(results.first?.fable == .probed)
        let stored = try #require(try ReadingStore(context: t.context).load(label: account.label))
        #expect(stored.fableProbedAt == Self.start)
    }

    @Test func eachRefreshStartsAtAnAccountChosenAtRandom() throws {
        let t = try TestHome()
        let r = refresher(t, accounts: [], clock: ClockBox(Self.start))
        var seen = Set<Int>()
        for _ in 0..<300 { seen.insert(r.firstAccount(10)) }
        #expect(seen == Set(0..<10))
    }

    @Test func aFableSaveThatFailsForAnotherReasonFailsTheWholeRefresh() throws {
        let t = try setUp()
        try t.fakeProbe("fable.jsonl", model: ProbeForm.fableModel, now: Self.start)
        // A label of its own: the write hook is keyed by file name across the whole run.
        let account = Account(
            label: "fable-save-fails", kind: Kind.login, role: Role.pool,
            email: "main@example.com")
        let r = refresher(t, accounts: [account], clock: ClockBox(Self.start))
        // The plain reading is saved; the Fable reading's save fails.
        let name = Layout.readingName(account.label)
        let writes = Counter()
        NoFollowWriter.beforeRename.set(name) {
            writes.add()
            if writes.value == 2 { throw ToolError("Could not write \(name).") }
        }
        defer { NoFollowWriter.beforeRename.set(name, nil) }
        let result = r.refresh(account: account, force: false)
        NoFollowWriter.beforeRename.set(name, nil)
        #expect(writes.value == 2)
        // The Fable probe ran first, so the write that failed is the save of its reading.
        #expect(t.fakeLines("models.log") == ["haiku", ProbeForm.fableModel])
        guard case .failed(let issue) = result.status else {
            Issue.record("expected the whole refresh to fail, got \(result.status)")
            return
        }
        #expect(issue.text.contains("Could not write"))
        #expect(result.fable == .notRun)
    }

    @Test func aStrayEntryInTheProbeFolderRefusesTheProbe() throws {
        let t = try setUp()
        let probe = t.context.dataRoot.appendingPathComponent("probe")
        try FileManager.default.createDirectory(
            at: probe, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try "x".write(
            to: probe.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start))
        guard case .failed(let issue) = r.refresh(account: login(), force: false).status else {
            Issue.record("expected a refusal")
            return
        }
        #expect(issue.code == .checkFailed)
        #expect(issue.text.contains("it holds `notes.txt`, which is not a probe folder"))
        #expect(t.fakeLines("models.log").isEmpty)
    }

    @Test func aFinderFileOfTheUsersInTheProbeFolderIsPassedOverAndKept() throws {
        let t = try setUp()
        let probe = t.context.dataRoot.appendingPathComponent("probe")
        try FileManager.default.createDirectory(
            at: probe, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let finder = probe.appendingPathComponent(".DS_Store")
        try "x".write(to: finder, atomically: true, encoding: .utf8)
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start)) {
            $0.fable.probe = false
        }
        guard case .probed = r.refresh(account: login(), force: false).status else {
            Issue.record("expected a probe")
            return
        }
        #expect(try String(contentsOf: finder, encoding: .utf8) == "x")
    }

    @Test func onlyARegularFileNamedExactlyDSStoreIsPassedOver() throws {
        let kept = FileManager.default
        for (name, make) in [
            (
                ".mcp.json",
                { (url: URL) in try "x".write(to: url, atomically: true, encoding: .utf8) }
            ),
            (
                ".claude",
                { (url: URL) in
                    try kept.createDirectory(at: url, withIntermediateDirectories: false)
                }
            ),
            (
                ".DS_Store",
                { (url: URL) in
                    try kept.createDirectory(at: url, withIntermediateDirectories: false)
                }
            ),
            (
                ".DS_Store ",
                { (url: URL) in try "x".write(to: url, atomically: true, encoding: .utf8) }
            ),
            (
                ".ds_store",
                { (url: URL) in try "x".write(to: url, atomically: true, encoding: .utf8) }
            ),
            (
                ".DS_Store",
                { (url: URL) in
                    try "x".write(
                        to: url.deletingLastPathComponent().deletingLastPathComponent()
                            .appendingPathComponent("target"), atomically: true, encoding: .utf8)
                    try kept.createSymbolicLink(
                        at: url,
                        withDestinationURL: url.deletingLastPathComponent()
                            .deletingLastPathComponent().appendingPathComponent("target"))
                }
            ),
        ] as [(String, (URL) throws -> Void)] {
            let t = try setUp()
            let probe = t.context.dataRoot.appendingPathComponent("probe")
            try kept.createDirectory(
                at: probe, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try make(probe.appendingPathComponent(name))
            let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start))
            guard case .failed(let issue) = r.refresh(account: login(), force: false).status else {
                Issue.record("expected a refusal for \(name)")
                continue
            }
            #expect(issue.code == .checkFailed, "\(name)")
            #expect(issue.text.contains("it holds `\(name)`, which"), "\(name): \(issue.text)")
            #expect(t.fakeLines("models.log").isEmpty, "\(name)")
        }
    }

    @Test func aLongOrOddForeignNameIsShownShortAndSafe() throws {
        let t = try setUp()
        let probe = t.context.dataRoot.appendingPathComponent("probe")
        try FileManager.default.createDirectory(
            at: probe, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let name = String(repeating: "n", count: 200) + "\u{1b}[2J"
        try "x".write(
            to: probe.appendingPathComponent(name), atomically: true, encoding: .utf8)
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start))
        guard case .failed(let issue) = r.refresh(account: login(), force: false).status else {
            Issue.record("expected a refusal")
            return
        }
        #expect(!issue.text.contains("\u{1b}"))
        #expect(issue.text.count < 400, "\(issue.text.count)")
    }

    @Test func anOldProbeFolderIsRemovedAndANewOneIsKept() throws {
        let t = try setUp()
        let probe = t.context.dataRoot.appendingPathComponent("probe")
        try FileManager.default.createDirectory(
            at: probe, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let old = probe.appendingPathComponent("p-" + String(repeating: "a", count: 16))
        let young = probe.appendingPathComponent("p-" + String(repeating: "b", count: 16))
        for url in [old, young] {
            try FileManager.default.createDirectory(
                at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try "x".write(to: url.appendingPathComponent("f"), atomically: true, encoding: .utf8)
        }
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: old.path)
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start)) {
            $0.fable.probe = false
        }
        guard case .probed = r.refresh(account: login(), force: false).status else {
            Issue.record("expected a probe")
            return
        }
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: young.path))
    }

    @Test func aMissingEventIsCheckFailed() throws {
        let t = try setUp(probe: "no_event.jsonl")
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start))
        guard case .failed(let issue) = r.refresh(account: login(), force: false).status else {
            Issue.record("expected a failure")
            return
        }
        #expect(issue.code == .checkFailed)
    }

    @Test func aSymlinkInPlaceOfTheLockFileIsRefused() throws {
        let t = try setUp()
        let locks = t.context.dataRoot.appendingPathComponent("locks")
        try FileManager.default.createDirectory(
            at: locks, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = t.home.appendingPathComponent("elsewhere")
        try "x".write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: locks.appendingPathComponent("probe-main.lock"), withDestinationURL: target)
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start))
        guard case .failed = r.refresh(account: login(), force: false).status else {
            Issue.record("expected a refusal")
            return
        }
        #expect(t.fakeLines("models.log").isEmpty)
    }

    @Test func aFarFutureStoredResetDoesNotBlockTheNextGoodProbe() throws {
        let t = try setUp()
        let store = ReadingStore(context: t.context)
        let pinned = Reading(
            readAt: Self.start.addingTimeInterval(-3600),
            windows: [
                WindowName.fiveHour: WindowReading(
                    usedPercent: 99, resetsAt: Date(timeIntervalSince1970: 9_000_000_000),
                    readAt: Self.start.addingTimeInterval(-3600))
            ])
        try store.save(pinned, label: "main")
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start)) {
            $0.fable.probe = false
        }
        guard case .probed(let reading) = r.refresh(account: login(), force: true).status else {
            Issue.record("expected a probe")
            return
        }
        #expect(reading.fiveHour?.usedPercent == 12.3)
        #expect(try store.load(label: "main")?.fiveHour?.usedPercent == 12.3)
    }

    @Test func aStoredFileThatDoesNotDecodeIsReplacedByTheNextGoodProbe() throws {
        let t = try setUp()
        let store = ReadingStore(context: t.context)
        try store.save(
            Reading(
                readAt: Self.start.addingTimeInterval(-3600),
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 10, resetsAt: nil, readAt: Self.start)
                ]), label: "main")
        let url = t.context.dataRoot.appendingPathComponent("state/readings/main.json")
        try Data("{ not json".utf8).write(to: url)
        #expect(try store.load(label: "main") == nil)
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start)) {
            $0.fable.probe = false
        }
        guard case .probed = r.refresh(account: login(), force: false).status else {
            Issue.record("expected a probe")
            return
        }
        #expect(try store.load(label: "main")?.sevenDay?.usedPercent == 45.6)

        // One value that does not decode leaves the rest of the file in force: the next good
        // probe replaces only that window, and the weekly use stored for the same window holds.
        let earlier = Self.start.addingTimeInterval(-3600)
        let weekReset = try #require(
            ProbeReader.minute(Self.start.addingTimeInterval(400_000)))
        try store.save(
            Reading(
                readAt: earlier,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 90, resetsAt: weekReset, readAt: earlier),
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 99, resetsAt: Self.start.addingTimeInterval(7200),
                        readAt: earlier),
                ]), label: "main")
        let text = try String(contentsOf: url, encoding: .utf8)
        let fiveHourReset = "\"2027-01-15T10:00:00Z\""
        #expect(text.components(separatedBy: fiveHourReset).count == 2)
        try Data(
            text.replacingOccurrences(of: fiveHourReset, with: "\"-4712-01-01T00:00:00Z\"").utf8
        ).write(to: url)
        guard case .probed = r.refresh(account: login(), force: true).status else {
            Issue.record("expected a probe")
            return
        }
        let after = try #require(try store.load(label: "main"))
        #expect(after.sevenDay?.usedPercent == 90)
        #expect(after.fiveHour?.usedPercent == 12.3)
    }

    // A probe reading must carry the weekly use, and the 5-hour use when one is stored.

    var start: Int { Int(Self.start.timeIntervalSince1970) }

    func stream(_ windows: String) -> String {
        "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"unifiedWindows\":{\(windows)}}}\n"
    }

    var fiveHourText: String { "\"five_hour\":{\"utilization\":0.2,\"resetsAt\":\(start + 3_600)}" }
    var sevenDayText: String {
        "\"seven_day\":{\"utilization\":0.3,\"resetsAt\":\(start + 86_400)}"
    }

    /// A failed probe saves no reading, only the time it failed beside the stored one.
    static func sameUse(_ a: Data, _ b: Data) -> Bool {
        func withoutNote(_ data: Data) -> Reading? {
            var reading = ReadingStore.reading(in: data)
            reading?.plainFailedAt = nil
            return reading
        }
        return withoutNote(a) == withoutNote(b) && withoutNote(a) != nil
    }

    func readingFile(_ t: TestHome) -> URL {
        t.context.dataRoot.appendingPathComponent("state/readings/main.json")
    }

    @Test func aReplyWithoutTheWeeklyUseFailsAndLeavesTheStoredReadingAsItWas() throws {
        let t = try setUp()
        let earlier = Self.start.addingTimeInterval(-7_200)
        try ReadingStore(context: t.context).save(
            Reading(
                readAt: earlier,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 40, resetsAt: Self.start.addingTimeInterval(3 * 86_400),
                        readAt: earlier)
                ]), label: "main")
        let before = try Data(contentsOf: readingFile(t))
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start)) {
            $0.fable.probe = false
        }
        let missingKey = ",\"seven_day\":{\"resetsAt\":\(start + 86_400)}"
        for weekly in ["", missingKey] {
            try t.fake("probe.jsonl", stream(fiveHourText + weekly))
            guard case .failed(let issue) = r.refresh(account: login(), force: false).status else {
                Issue.record("expected a failure for \(weekly.isEmpty ? "no window" : "no value")")
                continue
            }
            #expect(issue.code == .checkFailed)
            #expect(issue.text == ProbeReader.noWeekly)
            #expect(try Self.sameUse(Data(contentsOf: readingFile(t)), before))
        }
    }

    /// The failure is dated when the probe began, as a sign-in check is, so a probe and a check
    /// order the same way; the note that keeps picks from asking again keeps the time it ended.
    @Test func aFailedProbeIsDatedWhenItBeganAndTheNoteWhenItEnded() throws {
        let t = try setUp()
        let earlier = Self.start.addingTimeInterval(-7_200)
        let store = ReadingStore(context: t.context)
        try store.save(
            Reading(
                readAt: earlier,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 40, resetsAt: Self.start.addingTimeInterval(3 * 86_400),
                        readAt: earlier)
                ]), label: "main")
        var config = Config(accounts: [login()])
        config.fable.probe = false
        var r = Refresher(context: t.context, config: config, store: store)
        let ticks = ClockBox(Self.start)
        r.clock = {
            ticks.advance(10)
            return ticks.now
        }
        try t.fake("probe.jsonl", stream(fiveHourText))
        let result = r.refresh(account: login(), force: false)
        guard case .failed = result.status else {
            Issue.record("expected a failure, got \(result.status)")
            return
        }
        let began = try #require(result.failedAt)
        let noted = try #require(try store.load(label: "main")?.plainFailedAt)
        #expect(began < noted, "\(began) \(noted)")
    }

    /// The second identity check of a probe runs after the probe, so a switch it finds is dated
    /// when that check ran and not when the probe began.
    @Test func anAccountSwitchFoundAfterTheProbeIsDatedWhenTheCheckRan() throws {
        let t = try setUp()
        var config = Config(accounts: [login()])
        config.fable.probe = false
        var r = Refresher(context: t.context, config: config)
        let calls = t.home.appendingPathComponent(".ab-fake/args.log")
        let auth = t.home.appendingPathComponent(".ab-fake/auth.json")
        let switched =
            #"{"loggedIn":true,"email":"other@example.com","planTier":"max_20x","subscriptionType":"max"}"#
        r.clock = {
            let seen = (try? String(contentsOf: calls, encoding: .utf8)) ?? ""
            guard seen.split(separator: "\n").contains(where: { $0.hasPrefix("-p") }) else {
                return Self.start
            }
            // Another account signs in to the folder while the probe runs.
            try? switched.write(to: auth, atomically: true, encoding: .utf8)
            return Self.start.addingTimeInterval(100)
        }
        let result = r.refresh(account: login(), force: true)
        guard case .failed(let issue) = result.status else {
            Issue.record("expected a failure, got \(result.status)")
            return
        }
        #expect(issue.code == .wrongAccount)
        #expect(result.failedAt == Self.start.addingTimeInterval(100))
    }

    @Test func aReplyWithoutFiveHourFailsWhileOneIsStoredAndPassesWhenNoneIs() throws {
        let t = try setUp()
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start)) {
            $0.fable.probe = false
        }
        let steps = RefreshSteps(t)
        try t.fake("probe.jsonl", stream(sevenDayText))
        let weeklyOnly = steps.run { r.refresh(account: login(), force: false) }
        guard case .probed(let first) = weeklyOnly.status else {
            Issue.record(
                "expected a weekly-only reply to be read when no five_hour is stored; \(steps.text)"
            )
            return
        }
        #expect(first.fiveHour == nil, "\(steps.text)")
        // Once a five_hour is stored, a reply without it is refused and changes nothing.
        try t.fakeProbe("ok.jsonl", now: Self.start)
        guard case .probed = steps.run({ r.refresh(account: login(), force: true) }).status else {
            Issue.record("expected a probe; \(steps.text)")
            return
        }
        guard let before = steps.read({ try Data(contentsOf: readingFile(t)) }) else { return }
        try t.fake("probe.jsonl", stream(sevenDayText))
        let refused = steps.run { r.refresh(account: login(), force: true) }
        guard case .failed(let issue) = refused.status else {
            Issue.record("expected a failure; \(steps.text)")
            return
        }
        #expect(issue.text == ReadingStore.noFiveHourText, "\(steps.text)")
        guard let after = steps.read({ try Data(contentsOf: readingFile(t)) }) else { return }
        #expect(Self.sameUse(after, before), "\(steps.text)")

        // The same reply is read once a person has said that the plan has no such limit.
        var set = login()
        set.noLimit = [WindowName.fiveHour]
        let taken = steps.run { r.refresh(account: set, force: true) }
        guard case .probed(let reading) = taken.status else {
            Issue.record("expected a probe with the setting; \(steps.text)")
            return
        }
        #expect(reading.fiveHour == nil, "\(steps.text)")
    }

    @Test func aReplyTheStoreRefusesNotesTheFailedCheckLikeAFailedProbe() throws {
        let t = try setUp()
        let earlier = Self.start.addingTimeInterval(-7_200)
        func window(_ used: Double, _ reset: TimeInterval) -> WindowReading {
            WindowReading(
                usedPercent: used, resetsAt: Self.start.addingTimeInterval(reset), readAt: earlier)
        }
        try ReadingStore(context: t.context).save(
            Reading(
                readAt: earlier,
                windows: [
                    WindowName.sevenDay: window(40, 3 * 86_400),
                    WindowName.fiveHour: window(10, 3_600),
                ]), label: "main")
        try t.fake("probe.jsonl", stream(sevenDayText))
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start)) {
            $0.fable.probe = false
        }
        let result = r.refresh(account: login(), force: false)
        guard case .failed(let issue) = result.status else {
            Issue.record("expected a failure, got \(result.status)")
            return
        }
        #expect(issue.code == .checkFailed && issue.text == ReadingStore.noFiveHourText)
        #expect(result.failedAt == Self.start)
        let stored = try ReadingStore(context: t.context).load(label: "main")
        #expect(stored?.plainFailedAt == Self.start)
        #expect(stored?.fiveHour?.usedPercent == 10)
    }

    @Test func aFableReplyTheStoreRefusesFailsOnlyTheFableProbe() throws {
        let t = try setUp()
        let fable = "\"\(WindowName.fable)\":{\"utilization\":0.31,\"resetsAt\":\(start + 86_400)}"
        try t.fake("probe-\(ProbeForm.fableModel).jsonl", stream(sevenDayText + "," + fable))
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start))
        let result = r.refresh(account: login(), force: false)
        guard case .probed(let reading) = result.status else {
            Issue.record("expected the plain probe to stand, got \(result.status)")
            return
        }
        #expect(reading.fiveHour?.usedPercent == 12.3)
        #expect(
            result.fable
                == .failed(Issue(.checkFailed, .error, ReadingStore.noFiveHourText)))
        #expect(try ReadingStore(context: t.context).load(label: "main")?.fable?.source != "probe")
    }

    /// Only the Fable probe runs over a fresh reading, so its reply must know the setting too.
    @Test func aFableReplyWithoutFiveHourIsReadForAnAccountWithNoSuchLimit() throws {
        let t = try setUp()
        let store = ReadingStore(context: t.context)
        let reset = Self.start.addingTimeInterval(86_400)
        try store.save(
            Reading(
                readAt: Self.start,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 10, resetsAt: reset, readAt: Self.start),
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 10, resetsAt: Self.start.addingTimeInterval(3_600),
                        readAt: Self.start),
                ]), label: "main")
        let fable = "\"\(WindowName.fable)\":{\"utilization\":0.31,\"resetsAt\":\(start + 86_400)}"
        try t.fake("probe-\(ProbeForm.fableModel).jsonl", stream(sevenDayText + "," + fable))
        var set = login()
        set.noLimit = [WindowName.fiveHour]
        let r = refresher(t, accounts: [set], clock: ClockBox(Self.start))
        let result = r.refresh(account: set, force: false)
        guard case .fresh = result.status else {
            Issue.record("expected only the Fable probe to run, got \(result.status)")
            return
        }
        #expect(result.fable == .probed)
        let saved = try #require(try store.load(label: "main"))
        #expect(saved.fable?.source == ReadingSource.probe)
        #expect(saved.fiveHour == nil)
    }

    @Test func noWindowIsEvictedAfterAFailedProbeOrWhenOnlyTheFableProbeTimeIsSaved() throws {
        let t = try setUp()
        let store = ReadingStore(context: t.context)
        try store.save(
            Reading(
                readAt: Self.start,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 10, resetsAt: Self.start.addingTimeInterval(86_400),
                        readAt: Self.start),
                    "monthly_extra": WindowReading(
                        usedPercent: 5, resetsAt: nil,
                        readAt: Self.start.addingTimeInterval(-40 * 86_400)),
                ]), label: "main")
        // The reading is fresh, so only the Fable probe runs; it fails, and only its time is saved.
        try t.fake("probe-\(ProbeForm.fableModel).jsonl", "not stream json\n")
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start))
        let fableOnly = r.refresh(account: login(), force: false)
        guard case .fresh = fableOnly.status, case .failed = fableOnly.fable else {
            Issue.record("expected only a failed Fable probe, got \(fableOnly)")
            return
        }
        let saved = try #require(try store.load(label: "main"))
        #expect(saved.fableProbedAt == Self.start)
        #expect(saved.windows["monthly_extra"] != nil)
        // A plain probe that fails saves nothing at all.
        try t.fake("probe.jsonl", "not stream json\n")
        let before = try Data(contentsOf: readingFile(t))
        guard case .failed = r.refresh(account: login(), force: true).status else {
            Issue.record("expected a failure")
            return
        }
        #expect(try Self.sameUse(Data(contentsOf: readingFile(t)), before))
    }

    @Test func aFableProbeTimeAheadOfTheClockStillLetsTheProbeRun() throws {
        let t = try setUp()
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start))
        var stored = Reading(readAt: Self.start)
        stored.fableProbedAt = Self.start.addingTimeInterval(30 * 86_400)
        #expect(r.fableDue(stored, now: Self.start))
        stored.fableProbedAt = Self.start.addingTimeInterval(30)
        #expect(!r.fableDue(stored, now: Self.start))
    }

    @Test func aPickProbesAFableReadingADayOldOrMissingTenMinutesAfterTheLastTry() throws {
        let t = try setUp()
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start))
        var stored = Reading(readAt: Self.start)
        stored.fable = FableReading(
            source: ReadingSource.probe, usedPercent: 10, resetsAt: nil,
            readAt: Self.start.addingTimeInterval(-25 * 3_600), weeklyUsedPercentAtRead: 5)
        stored.fableProbedAt = Self.start.addingTimeInterval(-1_200)
        #expect(r.fableDue(stored, now: Self.start, mode: .forPick))
        #expect(!r.fableDue(stored, now: Self.start, mode: .daily))
        stored.fableProbedAt = Self.start.addingTimeInterval(-300)
        #expect(!r.fableDue(stored, now: Self.start, mode: .forPick))
        // No Fable reading at all counts as one that is older than a day.
        stored.fable = nil
        stored.fableProbedAt = Self.start.addingTimeInterval(-1_200)
        #expect(r.fableDue(stored, now: Self.start, mode: .forPick))
        #expect(!r.fableDue(stored, now: Self.start, mode: .daily))
        // A reading from the last day is not probed again.
        stored.fable = FableReading(
            source: ReadingSource.probe, usedPercent: 10, resetsAt: nil,
            readAt: Self.start.addingTimeInterval(-3_600), weeklyUsedPercentAtRead: 5)
        #expect(!r.fableDue(stored, now: Self.start, mode: .forPick))
    }

    /// A reply with the week at 50 and, when `fable` is given, the Fable window.
    private func replyText(fable: Double?, at now: Date) -> String {
        let reset = Int(now.timeIntervalSince1970) + 400_000
        var windows =
            "\"five_hour\":{\"utilization\":0.2,\"resetsAt\":\(Int(now.timeIntervalSince1970) + 10_000)},"
            + "\"seven_day\":{\"utilization\":0.5,\"resetsAt\":\(reset)}"
        if let fable {
            windows +=
                ",\"seven_day_overage_included\":{\"utilization\":\(fable),"
                + "\"resetsAt\":\(reset)}"
        }
        return
            "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"unifiedWindows\":{\(windows)}}}\n"
            + "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"OK\"}\n"
    }

    /// The Fable limit alone resets: the first lower reply is held, and the refresh that comes
    /// five minutes later reads the Fable meter again instead of waiting for the next day.
    @Test func aFableOnlyResetIsConfirmedByTheNextRefreshAfterTheGap() throws {
        let t = try setUp()
        let clock = ClockBox(Self.start)
        let r = refresher(t, accounts: [login()], clock: clock)
        let reset = Self.start.addingTimeInterval(400_000)
        let old = Self.start.addingTimeInterval(-25 * 3_600)
        let store = ReadingStore(context: t.context)
        try store.save(
            Reading(
                readAt: Self.start,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 50, resetsAt: reset, readAt: Self.start),
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 20, resetsAt: Self.start.addingTimeInterval(10_000),
                        readAt: Self.start),
                ],
                fable: FableReading(
                    source: ReadingSource.probe, usedPercent: 100, resetsAt: reset, readAt: old,
                    weeklyUsedPercentAtRead: 50), fableProbedAt: old), label: "main")
        try t.fake("probe.jsonl", replyText(fable: nil, at: Self.start))
        try t.fake("probe-\(ProbeForm.fableModel).jsonl", replyText(fable: 0.03, at: Self.start))
        func fableLines() -> Int {
            t.fakeLines("models.log").filter { $0 == ProbeForm.fableModel }.count
        }

        let first = r.refresh(account: login(), force: false)
        #expect(first.fable == .probed)
        #expect(try store.load(label: "main")?.fable?.usedPercent == 100)
        #expect(fableLines() == 1)

        clock.advance(3_600)
        let second = r.refresh(account: login(), force: false)
        #expect(second.fable == .probed)
        #expect(try store.load(label: "main")?.fable?.usedPercent == 3)
        #expect(fableLines() == 2)

        clock.advance(3_600)
        let third = r.refresh(account: login(), force: false)
        #expect(third.fable == .notRun)
        #expect(fableLines() == 2)
    }

    @Test func oneLowFableReadingIsAskedAgainOnlyOnceAndOnlyAfterTheGap() throws {
        let t = try setUp()
        let r = refresher(t, accounts: [login()], clock: ClockBox(Self.start))
        var stored = Reading(readAt: Self.start)
        stored.fable = FableReading(
            source: ReadingSource.probe, usedPercent: 100, resetsAt: nil,
            readAt: Self.start.addingTimeInterval(-3_600), weeklyUsedPercentAtRead: 50)
        stored.fable?.lowerSince = Self.start.addingTimeInterval(-3_600)
        stored.fableProbedAt = Self.start.addingTimeInterval(-7_200)
        #expect(r.fableDue(stored, now: Self.start, mode: .daily))
        // A failed second probe moves the try past the low reading, so it is not asked again.
        stored.fableProbedAt = Self.start.addingTimeInterval(-60)
        #expect(!r.fableDue(stored, now: Self.start, mode: .daily))
        // Inside the gap the first low reading is not yet confirmable.
        stored.fable?.lowerSince = Self.start.addingTimeInterval(-60)
        stored.fableProbedAt = Self.start.addingTimeInterval(-120)
        #expect(!r.fableDue(stored, now: Self.start, mode: .daily))
    }

    /// Checks the token account `pool` with its probe of `model` held, saves `registry` while it
    /// is held, and returns what the check gave.
    func checkWhileTheRegistryChanges(
        _ t: TestHome, _ pool: Account, holding model: String, registry: Config
    ) throws -> AccountRefresh {
        _ = try t.makeTokenFile(label: pool.label, secret: Canaries.oauth())
        let config = Config(accounts: [pool])
        try ConfigStore(context: t.context).save(config)
        try t.fake("hold-pool-a-\(model)", "")
        defer { try? t.fake("go-pool-a-\(model)", "") }
        let ended = DispatchSemaphore(value: 0)
        let result = Box<AccountRefresh>()
        let context = t.context
        Thread {
            var r = Refresher(context: context, config: config)
            r.clock = { Self.start }
            // As `refresh` and `pick` set it.
            r.keepsRejections = true
            result.value = r.refresh(account: pool, force: true)
            ended.signal()
        }.start()
        let mark = t.home.appendingPathComponent(".ab-fake/held-pool-a-\(model)").path
        var waited = 0
        while !FileManager.default.fileExists(atPath: mark) && waited < 300 {
            Thread.sleep(forTimeInterval: 0.05)
            waited += 1
        }
        try #require(FileManager.default.fileExists(atPath: mark))
        try ConfigStore(context: t.context).save(registry)
        try t.fake("go-pool-a-\(model)", "")
        #expect(ended.wait(timeout: .now() + 30) == .success)
        return try #require(result.value)
    }

    /// An account removed while its probe runs gets no reading, no history line and no Fable
    /// reading.
    @Test(arguments: ["haiku", ProbeForm.fableModel])
    func aProbeOfAnAccountRemovedMeanwhileSavesNothing(model: String) throws {
        let t = try setUp()
        try t.fakeProbe("fable.jsonl", model: ProbeForm.fableModel, now: Self.start)
        let result = try checkWhileTheRegistryChanges(
            t, token("pool-a"), holding: model, registry: Config(accounts: []))
        let stored = try ReadingStore(context: t.context).load(label: "pool-a")
        #expect(result.fable == .notRun)
        if model == ProbeForm.fableModel {
            // The plain reading was saved while the account was there; no probed Fable reading is.
            guard case .probed = result.status else {
                Issue.record("expected the plain result, got \(result.status)")
                return
            }
            #expect(stored != nil && stored?.fable?.usedPercent == nil)
        } else {
            #expect(result.status == .notStarted)
            #expect(stored == nil)
            #expect(try ReadingHistory(context: t.context).labels().isEmpty)
        }
    }

    /// The email of a token account can change beside its check, and what the check found stays
    /// true: a reading is saved and a refusal is recorded.
    @Test(arguments: [false, true])
    func aCheckBesideANewEmailOfItsTokenAccountKeepsWhatItFound(refused: Bool) throws {
        let t = try setUp()
        if refused { try t.fakeProbe("auth_error.jsonl", model: "haiku", now: Self.start) }
        let pool = token("pool-a")
        var edited = pool
        edited.email = "new@example.com"
        let result = try checkWhileTheRegistryChanges(
            t, pool, holding: "haiku", registry: Config(accounts: [edited]))
        let stored = try ReadingStore(context: t.context).load(label: "pool-a")
        let records = t.context.dataRoot.appendingPathComponent(
            "state/" + StatusBuilder.rejectionsName)
        #expect(FileManager.default.fileExists(atPath: records.path) == refused)
        #expect((stored != nil) == !refused)
        #expect(result.failed == refused)
        #expect(result.status != .notStarted)
    }

    /// The refusal of a token whose account was removed meanwhile leaves no record of it.
    @Test func aRefusedTokenOfAnAccountRemovedMeanwhileLeavesNoRecord() throws {
        let t = try setUp()
        try t.fakeProbe("auth_error.jsonl", model: "haiku", now: Self.start)
        let result = try checkWhileTheRegistryChanges(
            t, token("pool-a"), holding: "haiku", registry: Config(accounts: []))
        #expect(result.status == .notStarted)
        let records = t.context.dataRoot.appendingPathComponent(
            "state/" + StatusBuilder.rejectionsName)
        #expect(!FileManager.default.fileExists(atPath: records.path))
    }
}

/// A refresh run on a thread of its own, so the test can let its held probes go while it runs.
private final class RefreshInBackground: @unchecked Sendable {
    private let lock = NSLock()
    private let ended = DispatchSemaphore(value: 0)
    private var results: [AccountRefresh]?

    init(_ body: @escaping @Sendable () -> [AccountRefresh]) {
        let thread = Thread { [self] in
            let out = body()
            lock.lock()
            results = out
            lock.unlock()
            ended.signal()
        }
        thread.stackSize = 1 << 20
        thread.start()
    }

    /// The results once the refresh has ended, or nil when it still runs after five minutes.
    func wait() -> [AccountRefresh]? {
        guard ended.wait(timeout: .now() + 300) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return results
    }
}

/// Each refresh a test runs, with its status and time, and what a refresh of the account depends
/// on besides the probe's reply, so a failure says which status came back and why.
private final class RefreshSteps {
    private let t: TestHome
    private let label: String
    private var steps: [String] = []

    init(_ t: TestHome, label: String = "main") {
        self.t = t
        self.label = label
    }

    func run(_ refresh: () -> AccountRefresh) -> AccountRefresh {
        let started = Date()
        let result = refresh()
        let seconds = String(format: "%.2f", Date().timeIntervalSince(started))
        var fable = "\(result.fable)"
        if case .failed(let issue) = result.fable { fable = "failed \(issue.text)" }
        steps.append(
            "refresh \(steps.count + 1): \(Self.name(result.status)), fable \(fable), \(seconds) s")
        return result
    }

    /// What `body` reads, or nil once a failure is recorded that names the refreshes so far, when
    /// the read throws or finds nothing.
    func read<Value>(
        _ body: () throws -> Value?, sourceLocation: SourceLocation = #_sourceLocation
    ) -> Value? {
        do {
            if let value = try body() { return value }
            Issue.record("found nothing; \(text)", sourceLocation: sourceLocation)
        } catch {
            Issue.record(error, "\(text)", sourceLocation: sourceLocation)
        }
        return nil
    }

    /// The refreshes so far, then the account lock, the saved registry, the stored windows, the
    /// calls the fake answered in order, its models log and the load average, as they are now.
    var text: String {
        let lock: String
        do {
            let held = try NoFollowWriter(root: t.context.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: Layout.lockName(label), wait: 0)
            lock = held == nil ? "held" : "free"
            held?.release()
        } catch {
            lock = "not opened (\(ToolError.text(of: error)))"
        }
        let registry: String
        do {
            registry = try ConfigStore(context: t.context).load() == nil ? "none saved" : "saved"
        } catch {
            registry = "unreadable (\(ToolError.text(of: error)))"
        }
        let stored: String
        do {
            stored =
                try ReadingStore(context: t.context).load(label: label).map(Self.windows)
                ?? "none"
        } catch {
            stored = "unreadable (\(ToolError.text(of: error)))"
        }
        let calls = t.fakeLines("args.log").map { line -> String in
            guard line.hasPrefix("-p") else { return line }
            let words = line.split(separator: " ")
            guard let at = words.firstIndex(of: "--model"), at + 1 < words.count else {
                return "probe"
            }
            return "probe " + words[at + 1]
        }
        var load = [Double](repeating: 0, count: 3)
        let loads = getloadavg(&load, 3) == 3 ? String(format: "%.1f", load[0]) : "unknown"
        return steps.joined(separator: "; ")
            + "; lock \(lock); registry \(registry); stored [\(stored)]; calls \(calls); "
            + "models \(t.fakeLines("models.log")); load \(loads); "
            + "home \(t.home.lastPathComponent)"
    }

    static func name(_ status: RefreshStatus) -> String {
        switch status {
        case .probed(let reading): return "probed [\(windows(reading))]"
        case .fresh(let reading): return "fresh [\(windows(reading))]"
        case .usedStored(let reading): return "usedStored [\(windows(reading))]"
        case .failed(let issue): return "failed \(issue.code.rawValue): \(issue.text)"
        case .notStarted: return "notStarted"
        case .notShared: return "notShared"
        }
    }

    static func windows(_ reading: Reading) -> String {
        reading.windows.keys.sorted().joined(separator: ",")
            + ", fable \(reading.fable?.source ?? "none")"
    }
}

/// True for the first caller only, whichever thread it runs on.
private final class FirstClaim: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

private final class LookCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var looks = 0
    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return looks
    }
    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        looks += 1
        return looks
    }
}
