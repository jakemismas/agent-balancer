import Foundation
import Testing

@testable import Core

/// The refresh of a Codex account: a fake `codex app-server` in a temporary home, the reading it
/// stores, and the pick that follows. Each failure of the read leaves no reading, so the account
/// cannot be picked.
@Suite struct CodexReaderTests {
    struct World {
        let home: TestHome
        let context: ToolContext
        let account: Account
        var config: Config
        let store: ReadingStore

        init(fake: Bool = true, ambient: [String: String] = [:], label: String = "cx") throws {
            home = try TestHome()
            context = home.context(ambient: ambient)
            var account = Account(label: label, kind: Kind.login, role: Role.pool)
            account.engine = Engine.codex
            self.account = account
            config = Config(accounts: [account])
            config.fable.probe = false
            try ConfigStore(context: context).save(config)
            store = ReadingStore(context: context)
            if fake {
                _ = try FakeEngineTests.fake(.codex, in: home.home)
                try stage()
            }
        }

        func stage(
            version: String = "codex-cli 0.177.4", limits: String? = nil,
            account: String = CodexReplies.account, allowed: String = "true"
        ) throws {
            try home.fake(
                "codex-reply-limits.json",
                limits
                    ?? CodexReplies.limits(CodexReplies.windows(now: Date()), allowed: allowed))
            try home.fake("codex-reply-account.json", account)
            try home.fake("codex-reply-initialize.json", CodexReplies.initialize)
            try home.fake("codex-version.txt", version + "\n")
        }

        /// The one place a program may sit: the home's own folder, so no test reaches a folder
        /// outside its temporary home.
        var candidates: [URL] { [home.home.appendingPathComponent(".local/bin/codex")] }

        func reader(_ clock: @escaping @Sendable () -> Date = { Date() }) -> CodexReader {
            var reader = CodexReader(
                context: context, config: config, store: nil, candidates: candidates)
            reader.clock = clock
            return reader
        }

        func refresh(force: Bool = true) -> CodexRefresh {
            reader().refresh(account: account, force: force)
        }

        func pick() throws -> PickResult {
            try PickService(context: context).pick(PickRequest(dryRun: true, engine: Engine.codex))
        }

        func startsOfTheProgram() -> Int {
            home.fakeLines("codex-args.log").filter { $0 == "app-server" }.count
        }
    }

    static func stored(_ w: World) throws -> Reading? { try w.store.load(label: "cx") }

    // MARK: the reading

    @Test func aRefreshStoresTwoWindowsTheVersionAndNothingPersonal() throws {
        let w = try World()
        let result = w.refresh()
        guard case .read(let reading) = result.status else {
            Issue.record("not read: \(result.line)")
            return
        }
        #expect(reading.vendorVersion == "0.177.4" && reading.engine == Engine.codex)
        let kept = try #require(try Self.stored(w))
        #expect(kept == reading)
        #expect(kept.fiveHour != nil && kept.sevenDay != nil)
        let file = try String(
            contentsOf: w.context.dataRoot.appendingPathComponent("state/readings/cx.json"),
            encoding: .utf8)
        for secret in [
            CodexReplies.accountId, CodexReplies.userId, CodexReplies.email, CodexReplies.plan,
            CodexReplies.folder,
        ] {
            #expect(!file.contains(secret))
        }
        #expect(result.line.hasPrefix("read (5 hour 12.0%"))
    }

    @Test func aFreshReadingIsKeptWithoutStartingTheProgramUnlessForced() throws {
        let w = try World()
        _ = w.refresh()
        #expect(w.startsOfTheProgram() == 1)
        let again = w.refresh(force: false)
        guard case .fresh = again.status else {
            Issue.record("not fresh: \(again.line)")
            return
        }
        #expect(w.startsOfTheProgram() == 1)
        _ = w.refresh(force: true)
        #expect(w.startsOfTheProgram() == 2)
    }

    @Test func aVersionRunThatPrintsNothingIsNoMoveOfAnUntestedVersion() throws {
        let w = try World()
        try w.stage(version: "codex-cli 0.176.0")
        _ = w.refresh()
        #expect(try Self.stored(w)?.vendorVersion == "0.176.0")
        // The version run answers with no number, as one that timed out or did not start does.
        try w.stage(version: "no number")
        let again = w.refresh(force: false)
        guard case .fresh = again.status else {
            Issue.record("not fresh: \(again.line)")
            return
        }
        #expect(w.startsOfTheProgram() == 1)
        // A version that moved still reads again.
        try w.stage(version: "codex-cli 0.176.1")
        guard case .read = w.refresh(force: false).status else {
            Issue.record("a moved version was not read again")
            return
        }
    }

    @Test func aReadingWhoseResetHasPassedIsNotFresh() throws {
        let w = try World()
        let start = Date()
        let at = Int(start.timeIntervalSince1970)
        let nearEnd = [
            CodexReplies.window(96, minutes: 300, reset: at + 120),
            CodexReplies.window(34, minutes: 10080, reset: at + 400_000),
        ]
        try w.stage(limits: CodexReplies.limits(nearEnd))
        let first = w.reader { start }.refresh(account: w.account, force: false)
        guard case .read = first.status else {
            Issue.record("not read: \(first.line)")
            return
        }
        try w.stage(
            limits: CodexReplies.limits(
                [
                    CodexReplies.window(12, minutes: 300, reset: at + 18_000),
                    CodexReplies.window(34, minutes: 10080, reset: at + 400_000),
                ]))
        // Before the reset the stored reading is still fresh.
        let before = w.reader { start.addingTimeInterval(60) }
            .refresh(account: w.account, force: false)
        guard case .fresh = before.status else {
            Issue.record("not fresh: \(before.line)")
            return
        }
        let after = w.reader { start.addingTimeInterval(180) }
            .refresh(account: w.account, force: false)
        guard case .read(let reading) = after.status else {
            Issue.record("not read: \(after.line)")
            return
        }
        #expect(reading.fiveHour?.usedPercent == 12)
        #expect(w.startsOfTheProgram() == 2)
    }

    @Test func aReadingAgesByTheClockAndAClockSetBackIsNotFresh() throws {
        let w = try World()
        let start = Date()
        let first = w.reader { start }.refresh(account: w.account, force: false)
        guard case .read = first.status else {
            Issue.record("not read: \(first.line)")
            return
        }
        let maxAge = Double(w.config.picker.maxReadingAgeMinutes) * 60
        let cases: [(TimeInterval, Bool)] = [
            (maxAge - 1, true), (maxAge, false), (maxAge + 1, false), (-30, true), (-61, false),
            (-86_400, false),
        ]
        for (offset, fresh) in cases {
            let at = start.addingTimeInterval(offset)
            let result = w.reader { at }.refresh(account: w.account, force: false)
            if case .fresh = result.status {
                #expect(fresh, "offset \(offset) read as fresh")
            } else {
                #expect(!fresh, "offset \(offset) was not read as fresh")
            }
            // Put back the reading the clock of the first read made.
            _ = w.reader { start }.refresh(account: w.account, force: true)
        }
    }

    @Test func ordinaryUsageAllowedFalseIsKeptAndANullNeverClearsIt() throws {
        let w = try World()
        try w.stage(allowed: "false")
        _ = w.refresh()
        #expect(try Self.stored(w)?.allowed == false)
        try w.stage(allowed: "null")
        _ = w.refresh()
        #expect(try Self.stored(w)?.allowed == false)
        try w.stage(allowed: "true")
        _ = w.refresh()
        #expect(try Self.stored(w)?.allowed == true)
        try w.stage(allowed: "null")
        _ = w.refresh()
        #expect(try Self.stored(w)?.allowed == nil)
    }

    @Test func aLimitedAccountIsNotPickedAndAnOpenOneIs() throws {
        let w = try World()
        try w.stage(allowed: "false")
        _ = w.refresh()
        let limited = try w.pick()
        #expect(limited.label == nil)
        #expect(limited.candidates.first?.reason.hasPrefix("Limited until") == true)
        try w.stage(allowed: "true")
        _ = w.refresh()
        let open = try w.pick()
        #expect(open.label == "cx" && open.engine == Engine.codex)
        // The recipe itself, as a pick that is not a dry run hands it out.
        let real = try PickService(context: w.context).pick(PickRequest(engine: Engine.codex))
        #expect(real.label == "cx" && real.program == "codex")
        #expect(real.args == [] && real.env == [:])
    }

    // MARK: each failure leaves no pickable account

    struct Failure: Sendable, CustomStringConvertible {
        let name: String
        let expect: Unavailable
        let stage: @Sendable (World) throws -> Void
        var description: String { name }
    }

    static let at = Int(Date().timeIntervalSince1970)

    static let failures: [Failure] = [
        Failure(name: "a missing field", expect: .vendorChanged(field: "rateLimits")) {
            try $0.stage(limits: "{\"ordinaryUsageAllowed\":true}")
        },
        Failure(name: "no weekly window", expect: .vendorChanged(field: "seven_day")) {
            try $0.stage(
                limits: CodexReplies.limits([
                    CodexReplies.window(1, minutes: 300, reset: at + 100)
                ]))
        },
        Failure(name: "an out-of-range use", expect: .vendorChanged(field: "primary.usedPercent")) {
            try $0.stage(
                limits: CodexReplies.limits([
                    CodexReplies.window(500, minutes: 10080, reset: at + 100_000)
                ]))
        },
        Failure(name: "a mistyped use", expect: .vendorChanged(field: "primary.usedPercent")) {
            try $0.stage(
                limits: CodexReplies.limits([
                    "{\"usedPercent\":\"9\",\"windowDurationMins\":10080,\"resetsAt\":\(at + 100_000)}"
                ]))
        },
        Failure(name: "an out-of-range reset", expect: .vendorChanged(field: "primary.resetsAt")) {
            try $0.stage(
                limits: CodexReplies.limits([
                    CodexReplies.window(5, minutes: 10080, reset: 4_000_000_000)
                ]))
        },
        Failure(name: "a result of the wrong shape", expect: .vendorChanged(field: "rateLimits")) {
            try $0.home.fake("codex-raw-limits.txt", "{\"id\":3,\"result\":\"nope\"}\n")
        },
        Failure(name: "an error answer", expect: .vendorChanged(field: "rateLimits")) {
            try $0.home.fake("codex-error-limits.json", "{\"code\":-1,\"message\":\"nope\"}")
        },
        Failure(name: "an initialize error", expect: .vendorChanged(field: "initialize")) {
            try $0.home.fake("codex-error-initialize.json", "{\"code\":-1,\"message\":\"nope\"}")
        },
        Failure(name: "a signed-out account", expect: .signedOut) {
            try $0.stage(account: "{\"account\":null,\"userId\":null,\"requiresOpenaiAuth\":true}")
        },
    ]

    @Test(arguments: failures)
    func aFailedReadIsUnavailableLeavesNoReadingAndCannotBePicked(failure: Failure) throws {
        let w = try World()
        // A good reading first, which a failed read must take away.
        _ = w.refresh()
        #expect(try Self.stored(w) != nil)
        #expect(try w.pick().label == "cx")
        try failure.stage(w)
        let result = w.refresh()
        guard case .unavailable(let reason, _) = result.status else {
            Issue.record("\(failure.name): read as \(result.line)")
            return
        }
        #expect(reason == failure.expect, "\(failure.name)")
        #expect(result.failed)
        #expect(try Self.stored(w) == nil, "\(failure.name) left a reading")
        let pick = try w.pick()
        #expect(pick.label == nil, "\(failure.name) was picked")
        #expect(pick.candidates.allSatisfy { !$0.eligible })
        #expect(!result.line.contains(CodexReplies.accountId))
    }

    @Test func aProgramThatNeverAnswersIsUnavailableAsATimeout() throws {
        var w = try World()
        w.config.probe.timeoutSeconds = 2
        _ = w.refresh()
        try w.home.fake("codex-hang-limits", "1")
        let start = Date()
        let result = w.refresh()
        #expect(Date().timeIntervalSince(start) < 10)
        guard case .unavailable(.timeout, _) = result.status else {
            Issue.record("not a timeout: \(result.line)")
            return
        }
        #expect(try Self.stored(w) == nil)
        #expect(try w.pick().label == nil)
        for line in w.home.fakeLines("codex-pids.log") {
            #expect(ChildExchangeTests.gone(Int32(line) ?? 0))
        }
    }

    // MARK: the program and its version

    @Test func aVersionOutsideTheWindowIsKeptButNeverPicked() throws {
        for version in ["codex-cli 0.176.9", "codex-cli 0.178.0", "codex-cli 1.0.0", "no number"] {
            let w = try World()
            try w.stage(version: version)
            let result = w.refresh()
            guard case .read(let reading) = result.status else {
                Issue.record("\(version): \(result.line)")
                continue
            }
            let inside =
                reading.vendorVersion.flatMap(VendorVersion.init)
                .map { EngineTable.codex.testedVersions?.contains($0) ?? false } ?? false
            #expect(!inside, "\(version)")
            #expect(try w.pick().label == nil, "\(version) was picked")
        }
    }

    @Test func theWindowEdgesAreTheMinorLineOfTheRecordedRelease() throws {
        for (version, picked) in [
            ("0.176.999", false), ("0.177.0", true), ("0.177.3", true), ("0.177.4", true),
            ("0.177.999", true), ("0.178.0", false),
        ] {
            let w = try World()
            try w.stage(version: "codex-cli " + version)
            _ = w.refresh()
            #expect((try w.pick().label == "cx") == picked, "\(version)")
        }
    }

    @Test func noProgramIsUnavailableAsNotInstalledWithTheInstallHint() throws {
        let w = try World(fake: false)
        let result = w.refresh()
        guard case .unavailable(.notInstalled, let note?) = result.status else {
            Issue.record("not unavailable: \(result.line)")
            return
        }
        #expect(note.contains("brew install --cask codex"))
        #expect(note.contains("chatgpt.com/codex/install.sh"))
        #expect(try Self.stored(w) == nil)
    }

    @Test func aDecoyOutsideTheFixedFoldersNeverRuns() throws {
        let decoyFolder = TestHome.temporaryFolder
            .appendingPathComponent("ab-decoy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: decoyFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: decoyFolder) }
        let marker = decoyFolder.appendingPathComponent("decoy-ran")
        let w = try World(fake: false, ambient: ["PATH": decoyFolder.path])
        // The npm layout and a loose download, both outside the folders that are looked in.
        let places = [
            decoyFolder.appendingPathComponent("codex"),
            w.home.home.appendingPathComponent(".npm-global/bin/codex"),
            w.home.home.appendingPathComponent("Downloads/codex"),
        ]
        for place in places {
            try FileManager.default.createDirectory(
                at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "#!/bin/sh\ntouch '\(marker.path)'\n".write(
                to: place, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: place.path)
        }
        let result = w.refresh()
        guard case .unavailable(.notInstalled, let note?) = result.status else {
            Issue.record("not unavailable: \(result.line)")
            return
        }
        #expect(note.contains("install"))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(throws: ToolError.self) {
            try CodexRunner(context: w.context, candidates: w.candidates).locate()
        }
    }

    @Test func aProgramThatFailsTheTestOfABinaryIsRefusedWithItsFix() throws {
        let w = try World()
        let exe = w.home.home.appendingPathComponent(".local/bin/codex")
        try FileManager.default.setAttributes([.posixPermissions: 0o775], ofItemAtPath: exe.path)
        let result = w.refresh()
        guard case .unavailable(_, let note?) = result.status else {
            Issue.record("read: \(result.line)")
            return
        }
        #expect(note.contains("Refused"))
        #expect(w.startsOfTheProgram() == 0)
        #expect(w.home.fakeLines("codex-args.log").isEmpty)
    }

    @Test(arguments: [
        (0, ".local/bin/codex"), (1, "/opt/homebrew/bin/codex"), (2, "/usr/local/bin/codex"),
    ])
    func theFixedFoldersOfCodexAreTheInstallScriptAndTheCask(index: Int, expected: String) {
        let home = URL(fileURLWithPath: "/home-for-test")
        let paths = Program.codex.searchPaths(home: home).map(\.path)
        #expect(paths.count == 3)
        let want = expected.hasPrefix("/") ? expected : home.path + "/" + expected
        #expect(paths[index] == want)
    }

    @Test func theProductionLookupIgnoresThePathAndEveryOverrideVariable() throws {
        let home = try TestHome()
        let decoys = TestHome.temporaryFolder
            .appendingPathComponent("ab-pathdecoy-\(UUID().uuidString)")
        let ambient = [
            "PATH": decoys.path + ":/usr/bin", "CODEX_HOME": decoys.path,
            "CODEX_BIN": decoys.path + "/codex", "CODEX_PATH": decoys.path,
            "AGENT_BALANCER_CODEX": decoys.path + "/codex", "HOMEBREW_PREFIX": decoys.path,
        ]
        let runner = CodexRunner(context: home.context(ambient: ambient))
        #expect(
            runner.searched.map(\.path)
                == Program.codex.searchPaths(home: home.home).map(\.path))
        #expect(
            runner.searched.map(\.path) == [
                home.home.appendingPathComponent(".local/bin/codex").path,
                "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
            ])
    }

    @Test func theLoginAccountOfClaudeCodeIsNeverAnotherEnginesLoginAccount() {
        var codex = Account(label: "cx", kind: Kind.login, role: Role.pool)
        codex.engine = Engine.codex
        let claude = Account(label: "main", kind: Kind.login, role: Role.pool)
        #expect(Config(accounts: [codex, claude]).loginAccount?.label == "main")
        #expect(Config(accounts: [codex]).loginAccount == nil)
        #expect(Config(accounts: [claude, codex]).claudeOnly.accounts.map(\.label) == ["main"])
    }

    // MARK: status rows

    @Test func theStatusRowOfAReadAccountShowsTwoWindowsAndNoPersonalFact() throws {
        let w = try World()
        _ = w.refresh()
        let reading = try #require(try Self.stored(w))
        let built = try #require(
            EngineStatus.build(
                config: w.config, readings: ["cx": reading], registry: .standard))
        let row = try #require(built.engines[Engine.codex]?.accounts.first)
        #expect(row.signIn == "ok" && row.kind == Kind.login)
        #expect(row.windows.map(\.name) == ["five_hour", "seven_day"])
        #expect(row.allowed == true && row.vendorVersion == "0.177.4")
        #expect(row.plan == nil && row.unavailable == nil)
        let json = String(decoding: try JSONEncoder().encode(row), as: UTF8.self)
        for secret in [CodexReplies.accountId, CodexReplies.email, CodexReplies.plan] {
            #expect(!json.contains(secret))
        }
    }

    @Test func theStatusRowOfAnUnreadAccountSaysHowToSignInOrRefresh() throws {
        let w = try World()
        let none = try #require(
            EngineStatus.build(config: w.config, readings: [:], registry: .standard))
        #expect(
            none.engines[Engine.codex]?.accounts.first?.unavailable?.command
                == "agent-balancer refresh")
        try w.stage(version: "codex-cli 0.176.0")
        _ = w.refresh()
        let reading = try #require(try Self.stored(w))
        let built = try #require(
            EngineStatus.build(config: w.config, readings: ["cx": reading], registry: .standard))
        #expect(
            built.engines[Engine.codex]?.accounts.first?.unavailable?.code == "version_untested")
    }

    // MARK: the lock wait

    /// Another read of the account holds its lock at most for its `--version` child, the
    /// exchange and the graces after it, so a read waits that long and 5 seconds more.
    @Test(arguments: [1, 59, 60, 61, 600])
    func theLockWaitFollowsTheProbeTimeout(seconds: Int) {
        var config = Config()
        config.probe.timeoutSeconds = seconds
        #expect(CodexReader.lockWait(config) == Double(20 + seconds + 5 + 2 + 5))
    }

    /// Holds the probe lock of each label, as a read of another command does.
    static func hold(_ w: World, _ labels: [String]) throws -> [FileLock] {
        let writer = NoFollowWriter(root: w.context.dataRoot)
        return try labels.map { label in
            // Under load a just-released lock can stay held for a moment, so wait briefly.
            try #require(
                try writer.acquireLock(
                    folders: Layout.locksFolders, name: Layout.lockName(label), wait: 5))
        }
    }

    /// The wait for a held lock ends with the command's children, never at its own longer bound,
    /// and the read then ends as a timeout that starts nothing and keeps the stored reading.
    @Test func aHeldLockIsWaitedForOnlyUntilTheCommandsEnd() throws {
        let w = try World()
        _ = w.refresh()
        let stored = try #require(try Self.stored(w))
        let starts = w.startsOfTheProgram()
        let held = try Self.hold(w, ["cx"])
        defer { for lock in held { lock.release() } }
        let start = Date()
        let result = ChildDeadline.within(until: start.addingTimeInterval(1)) { w.refresh() }
        let took = Date().timeIntervalSince(start)
        #expect(result.status == .unavailable(.timeout, note: nil))
        #expect(took >= 0.9 && took < 3, "took \(took)")
        #expect(w.startsOfTheProgram() == starts)
        #expect(try Self.stored(w) == stored)
    }

    /// Three accounts whose locks are held share one end: together they wait no longer than it.
    @Test func threeHeldLocksEndTogetherByTheCommandsEnd() throws {
        var w = try World()
        let labels = ["cx", "cy", "cz"]
        w.config.accounts = labels.map {
            var account = Account(label: $0, kind: Kind.login, role: Role.pool)
            account.engine = Engine.codex
            return account
        }
        try ConfigStore(context: w.context).save(w.config)
        let held = try Self.hold(w, labels)
        defer { for lock in held { lock.release() } }
        let start = Date()
        let results = ChildDeadline.within(until: start.addingTimeInterval(2)) {
            w.reader().refresh(accounts: w.config.accounts, force: true)
        }
        let took = Date().timeIntervalSince(start)
        #expect(results.map(\.label) == labels)
        for result in results {
            #expect(result.status == .unavailable(.timeout, note: nil), "\(result.label)")
        }
        #expect(took >= 1.9 && took < 5, "took \(took)")
        #expect(w.startsOfTheProgram() == 0)
    }

    /// Past the command's end no read waits or starts: it ends as a timeout at once and keeps the
    /// stored reading, as a read that found the lock held does.
    @Test func pastTheCommandsEndAReadIsATimeoutThatKeepsTheStoredReading() throws {
        let w = try World()
        _ = w.refresh()
        let stored = try #require(try Self.stored(w))
        let starts = w.startsOfTheProgram()
        let start = Date()
        let result = ChildDeadline.within(until: start.addingTimeInterval(-1)) { w.refresh() }
        #expect(result.status == .unavailable(.timeout, note: nil))
        #expect(Date().timeIntervalSince(start) < 1)
        #expect(w.startsOfTheProgram() == starts)
        #expect(try Self.stored(w) == stored)
    }

    /// An uninstall in the middle of a read removes the data folder before the read takes its
    /// lock. The lock then makes no folder, and no program starts.
    @Test func aReadWhoseDataFolderWentBeforeItsLockMakesNoFolderAndStartsNoProgram() throws {
        let w = try World()
        let root = w.context.dataRoot
        let removed = Box<Bool>()
        let result = w.reader {
            if removed.value == nil {
                removed.value = true
                try? UninstallScene.take(root)
            }
            return Date()
        }.refresh(account: w.account, force: true)
        #expect(removed.value == true)
        #expect(
            result.status
                == .unavailable(.vendorChanged(field: "folder"), note: Messages.refreshNotChecked))
        #expect(result.line == Messages.refreshNotChecked)
        #expect(UninstallScene.holds(root))
        #expect(w.startsOfTheProgram() == 0)
    }

    /// An uninstall that ends while the program answers takes the data folder. Neither a reading,
    /// nor a kept reason, nor a log line makes the folder again.
    @Test(arguments: [true, false])
    func aReadWhoseDataFolderWentWhileTheProgramAnsweredMakesNoFolder(signedOut: Bool) throws {
        let w = try World()
        if signedOut {
            try w.stage(account: "{\"account\":null,\"userId\":null,\"requiresOpenaiAuth\":true}")
        }
        let root = w.context.dataRoot
        let calls = Box<Int>()
        let result = w.reader {
            let seen = (calls.value ?? 0) + 1
            calls.value = seen
            // The first look is before the lock; the next one dates the answer.
            if seen == 2 { try? UninstallScene.take(root) }
            return Date()
        }.refresh(account: w.account, force: true)
        #expect((calls.value ?? 0) >= 2)
        #expect(w.startsOfTheProgram() == 1)
        #expect(
            result.status
                == .unavailable(.vendorChanged(field: "folder"), note: Messages.refreshNotChecked))
        #expect(UninstallScene.holds(root))
    }

    /// A removal that ends while the program answers takes the account. Neither a reading nor a
    /// kept reason comes back under its label.
    @Test(arguments: [true, false])
    func aReadWhoseAccountWasRemovedWhileTheProgramAnsweredSavesNothing(signedOut: Bool) throws {
        let w = try World()
        if signedOut {
            try w.stage(account: "{\"account\":null,\"userId\":null,\"requiresOpenaiAuth\":true}")
        }
        let context = w.context
        let calls = Box<Int>()
        let result = w.reader {
            let seen = (calls.value ?? 0) + 1
            calls.value = seen
            // The first look is before the lock; the next one dates the answer.
            if seen == 2 { try? ConfigStore(context: context).save(Config(accounts: [])) }
            return Date()
        }.refresh(account: w.account, force: true)
        #expect(w.startsOfTheProgram() == 1)
        #expect(try ConfigStore(context: context).load()?.accounts.isEmpty == true)
        #expect(
            result.status
                == .unavailable(.vendorChanged(field: "folder"), note: Messages.refreshNotChecked))
        #expect(try Self.stored(w) == nil)
        #expect(CodexFailure.code(context: context, label: "cx") == nil)
    }

    /// A full disk is the cause when the reading cannot be written, not a reply that did not match.
    @Test func aReadingThatCannotBeWrittenOnAFullDiskSaysSo() throws {
        // Its own label, so a stand-in for this file reaches no other test.
        let w = try World(label: "cxfull")
        NoFollowWriter.writeCall.seam.set("cxfull.json") { _, _, _ in
            errno = ENOSPC
            return -1
        }
        defer { NoFollowWriter.writeCall.seam.set("cxfull.json", nil) }
        let line = w.refresh().line
        #expect(line.contains(Messages.diskFull), "\(line)")
        #expect(!line.contains("did not match"), "\(line)")
    }

    /// The status row of the Codex account `w`, as the status document shows it.
    static func statusRow(_ w: World, now: Date = Date()) throws -> EngineAccountStatus {
        let document = try #require(try StatusBuilder.rebuild(context: w.context, now: now))
        return try #require(document.engines?[Engine.codex]?.accounts.first)
    }

    /// A signed-out account shows the reason and the sign-in step, not "no reading", until a good
    /// read clears it. The code kept holds no number and no text of the program's answer.
    @Test func aSignedOutReadLeavesItsReasonForTheStatusUntilTheNextGoodRead() throws {
        let w = try World(label: "cxout")
        _ = w.refresh()
        try w.stage(account: "{\"account\":null,\"userId\":null,\"requiresOpenaiAuth\":true}")
        let out = w.refresh()
        guard case .unavailable(.signedOut, _) = out.status else {
            Issue.record("not signed out: \(out.line)")
            return
        }
        let row = try Self.statusRow(w)
        #expect(row.signIn == "signed_out")
        #expect(
            row.unavailable == EngineUnavailable(code: "signed_out", command: "codex login"),
            "\(String(describing: row.unavailable))")
        #expect(row.windows.isEmpty)
        #expect(try Self.stored(w) == nil)
        let kept = try String(
            contentsOf: w.context.dataRoot.appendingPathComponent("state/readings/cxout.json"),
            encoding: .utf8)
        #expect(!kept.contains(CodexReplies.accountId) && !kept.contains("requiresOpenaiAuth"))
        // Another kind of failure shows no stale reason, and a good read clears it.
        try w.stage()
        _ = w.refresh()
        let back = try Self.statusRow(w)
        #expect(back.signIn == "ok" && back.unavailable == nil, "\(back)")
    }

    /// The kept note carries the time of its check and counts only while a reading would count.
    @Test func aSignedOutNoteCountsOnlyWhileAReadingWould() throws {
        let w = try World(label: "cxage")
        try w.stage(account: "{\"account\":null,\"userId\":null,\"requiresOpenaiAuth\":true}")
        let at = Date()
        _ = w.reader { at }.refresh(account: w.account, force: true)
        let path = w.context.dataRoot.appendingPathComponent("state/readings/cxage.json")
        let kept = try String(contentsOf: path, encoding: .utf8)
        #expect(kept.contains("\"at\""), "\(kept)")
        let maxAge =
            Double(
                EngineTable.codex.pickAgeMinutes(
                    readingMaxMinutes: w.config.picker.maxReadingAgeMinutes)) * 60
        let young = try Self.statusRow(w, now: at.addingTimeInterval(maxAge - 60))
        #expect(young.signIn == "signed_out" && young.unavailable?.code == "signed_out")
        let old = try Self.statusRow(w, now: at.addingTimeInterval(maxAge + 60))
        #expect(old.signIn == "unknown", "\(old)")
        #expect(old.unavailable?.code == "no_reading", "\(String(describing: old.unavailable))")
        // A note dated ahead of the clock counts as no reading does.
        let ahead = try Self.statusRow(w, now: at.addingTimeInterval(-300))
        #expect(ahead.signIn == "unknown", "\(ahead)")
    }

    /// A note with no time, such as one from before the time was kept, reads as unknown.
    @Test func aSignedOutNoteWithNoTimeReadsAsUnknown() throws {
        let w = try World(label: "cxbare")
        _ = w.refresh()
        let path = w.context.dataRoot.appendingPathComponent("state/readings/cxbare.json")
        try Data("{\"unavailable\":\"signed_out\"}\n".utf8).write(to: path)
        let row = try Self.statusRow(w)
        #expect(row.signIn == "unknown", "\(row)")
        #expect(row.unavailable?.code == "no_reading", "\(String(describing: row.unavailable))")
    }

    @Test func aReadThatFailsForAnotherReasonShowsNoSignOutReason() throws {
        let w = try World(label: "cxslow")
        _ = w.refresh()
        try w.stage(account: "{\"account\":null,\"userId\":null,\"requiresOpenaiAuth\":true}")
        _ = w.refresh()
        try w.stage(version: "codex-cli 9.9.9")
        _ = w.refresh()
        let row = try Self.statusRow(w)
        #expect(row.unavailable?.code != "signed_out", "\(String(describing: row.unavailable))")
    }
}
