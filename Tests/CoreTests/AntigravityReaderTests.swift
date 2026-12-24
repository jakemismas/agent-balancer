import Foundation
import Testing

@testable import Core

/// The Antigravity reader against a fake `agy` in a temporary home, its provider, and the pick
/// that follows. A registry with a tested window stands in for the one a recorded reply will give
/// the table; the table itself has none yet, so the tool never picks Antigravity.
@Suite struct AntigravityReaderTests {
    /// A window the table will hold once a reply from a real account is recorded.
    static let window: ClosedRange<VendorVersion> = {
        let low = VendorVersion("1.5.0")!
        let high = VendorVersion("1.5.999")!
        return low...high
    }()

    static let windowed = EngineSpec(
        engine: Engine.antigravity, program: .agy, homeVariable: nil, kinds: [Kind.login],
        readPolicy: .personOnly, testedVersions: window,
        sourceDoc: EngineTable.antigravity.sourceDoc)

    static func account(_ label: String = "ag", group: String? = nil) -> Account {
        var account = Account(label: label, kind: Kind.login, role: Role.pool)
        account.engine = Engine.antigravity
        account.freePersonal = true
        account.modelGroup = group
        return account
    }

    struct World {
        let home: TestHome
        let context: ToolContext
        var config: Config
        let store: ReadingStore

        init(
            accounts: [Account] = [AntigravityReaderTests.account()], on: Bool = true,
            tasks: [String: [String]] = [:], fake: Bool = true, ambient: [String: String] = [:]
        ) throws {
            home = try TestHome()
            context = home.context(ambient: ambient)
            config = Config(accounts: accounts, tasks: tasks)
            config.fable.probe = false
            config.antigravity.enabled = on
            try ConfigStore(context: context).save(config)
            store = ReadingStore(context: context)
            if fake {
                _ = try FakeEngineTests.fake(.agy, in: home.home)
                try stage()
            }
        }

        /// Stages the fake's version and its reply, the doc-derived fixture by default.
        func stage(reply: String? = nil, version: String = "agy 1.5.22", exit: Int = 0) throws {
            try home.fake("agy-stdout.txt", try reply ?? Self.docReply())
            try home.fake("agy-version.txt", version + "\n")
            try home.fake("agy-exit", "\(exit)")
        }

        static func docReply(now: Date = Date()) throws -> String {
            try String(contentsOf: AntigravityShapeTests.fixture, encoding: .utf8)
                .replacingOccurrences(
                    of: "@RESET_5H@", with: AntigravityShapeTests.isoAt(now, 10_000)
                )
                .replacingOccurrences(
                    of: "@RESET_7D@", with: AntigravityShapeTests.isoAt(now, 400_000))
        }

        var candidates: [URL] { [home.home.appendingPathComponent(".local/bin/agy")] }

        /// A reader with the test's window by default, as the table will hold one once a reply
        /// from a real account is recorded.
        func reader(
            kill: TimeInterval = AntigravityReader.killSeconds,
            window: ClosedRange<VendorVersion>? = AntigravityReaderTests.window
        ) throws -> AntigravityReader {
            var reader = try AntigravityReader(
                context: context, config: config, store: nil, candidates: candidates,
                window: window)
            reader.kill = kill
            return reader
        }

        func refresh(
            kill: TimeInterval = AntigravityReader.killSeconds,
            window: ClosedRange<VendorVersion>? = AntigravityReaderTests.window
        ) throws -> AntigravityRefresh {
            let account = try #require(config.account("ag"))
            return try reader(kill: kill, window: window).refresh(account: account)
        }

        /// A pick service that judges Antigravity with a tested window, and finds `agy` only in
        /// this home.
        func service(windowed: Bool = true) -> PickService {
            var service = PickService(context: context)
            service.agyCandidates = candidates
            service.codexCandidates = [home.home.appendingPathComponent(".local/bin/codex")]
            if windowed {
                service.registry = EngineRegistry(
                    specs: [
                        EngineTable.claude, EngineTable.codex, AntigravityReaderTests.windowed,
                    ],
                    providers: [
                        Engine.codex: CodexProvider(), Engine.antigravity: AntigravityProvider(),
                    ])
            }
            return service
        }

        func starts() -> [String] { home.fakeLines("agy-args.log") }
    }

    /// A reading of two groups: `Gemini models` with room, `Claude and GPT models` near its limit.
    static func twoGroups(now: Date, version: String? = "1.5.22") -> Reading {
        func window(_ used: Double, _ reset: TimeInterval) -> WindowReading {
            WindowReading(
                usedPercent: used, resetsAt: now.addingTimeInterval(reset), readAt: now)
        }
        var reading = Reading(source: ReadingSource.usageCommand, readAt: now)
        reading.engine = Engine.antigravity
        reading.vendorVersion = version
        reading.groups = [
            "Gemini models": [
                WindowName.fiveHour: window(10, 10_000), WindowName.sevenDay: window(20, 300_000),
            ],
            "Claude and GPT models": [
                WindowName.fiveHour: window(10, 10_000), WindowName.sevenDay: window(97, 300_000),
            ],
        ]
        return reading
    }

    // MARK: the provider

    @Test func theReadIsTheTablesUsageCommandForTheLoginAccountAlone() {
        let provider = AntigravityProvider()
        #expect(
            provider.readCommand(for: Self.account()) == .run(.agy, arguments: ["usage", "--json"]))
        for kind in [Kind.token, Kind.folder] {
            var other = Self.account()
            other.kind = kind
            #expect(provider.readCommand(for: other) == nil, "\(kind)")
        }
        #expect(provider.spec.readPolicy == .personOnly)
        #expect(provider.spec.homeVariable == nil)
    }

    @Test func theRecipeIsTheProgramAloneWithNoSettingsNoCredentialAndNoHome() throws {
        let recipe = try AntigravityProvider().recipe(for: Self.account(), caller: nil)
        #expect(recipe.program == .agy && recipe.arguments.isEmpty && recipe.environment.isEmpty)
        #expect(
            recipe.unsetNames == [
                "CLAUDE_CONFIG_DIR", "CODEX_HOME", "GEMINI_API_KEY", "GOOGLE_API_KEY",
            ])
        try EnginePick.checkRecipe(recipe, spec: EngineTable.antigravity)
        var token = Self.account()
        token.kind = Kind.token
        #expect(throws: ToolError.self) {
            try AntigravityProvider().recipe(for: token, caller: nil)
        }
    }

    @Test func healthIsOkOnlyForAReadingAndSignedOutOnlyForASignedOutRead() {
        let provider = AntigravityProvider()
        #expect(provider.health(from: .reading(Reading(readAt: Date()))) == .ok)
        #expect(provider.health(from: .unavailable(.signedOut)) == .signedOut)
        for other: Unavailable in [
            .timeout, .notInstalled, .personOnly, .versionUntested("1"),
            .vendorChanged(field: "rows"),
        ] {
            #expect(provider.health(from: .unavailable(other)) == .unknown, "\(other)")
        }
    }

    // MARK: the group a pick judges

    @Test func thePickJudgesTheNamedGroupOrElseTheMostUsedOne() {
        let now = Date()
        let reading = Self.twoGroups(now: now)
        let provider = AntigravityProvider()
        let most = provider.judged(reading, for: Self.account())
        #expect(most.windows[WindowName.sevenDay]?.usedPercent == 97)
        let named = provider.judged(reading, for: Self.account(group: "Gemini models"))
        #expect(named.windows[WindowName.sevenDay]?.usedPercent == 20)
        // A name in another letter case still names the one group it matches.
        let cased = provider.judged(reading, for: Self.account(group: "gemini MODELS"))
        #expect(cased.windows[WindowName.sevenDay]?.usedPercent == 20)
        // A group the reading lacks gives no window, so nothing is judged on another group.
        let missing = provider.judged(reading, for: Self.account(group: "Gemini Ultra"))
        #expect(missing.windows.isEmpty)
        #expect(AntigravityProvider.judgedGroup(reading, named: "Gemini Ultra") == nil)
        // Everything but the windows is the stored reading's.
        #expect(named.readAt == reading.readAt && named.vendorVersion == reading.vendorVersion)
        #expect(named.groups == reading.groups)
        // Another engine's provider leaves a reading as it is.
        #expect(CodexProvider().judged(reading, for: Self.account()) == reading)
    }

    @Test func twoGroupsThatDifferOnlyInCaseLeaveACasedNameUnmatched() {
        var reading = Self.twoGroups(now: Date())
        let gemini = reading.groups?["Gemini models"]
        reading.groups?["GEMINI MODELS"] = gemini
        #expect(AntigravityProvider.judgedGroup(reading, named: "gemini models") == nil)
        #expect(AntigravityProvider.judgedGroup(reading, named: "GEMINI MODELS") == "GEMINI MODELS")
    }

    /// The most used group is the one with the highest use in any window; a tie goes to the
    /// higher weekly use, then to the name that sorts first.
    @Test func theMostUsedGroupGrid() {
        func groups(_ rows: [(String, Double, Double)]) -> [String: [String: WindowReading]] {
            var out: [String: [String: WindowReading]] = [:]
            for (name, five, week) in rows {
                out[name] = [
                    WindowName.fiveHour: WindowReading(
                        usedPercent: five, resetsAt: nil, readAt: Date()),
                    WindowName.sevenDay: WindowReading(
                        usedPercent: week, resetsAt: nil, readAt: Date()),
                ]
            }
            return out
        }
        // Around the edge of the highest use: one step below, at it, one step past.
        let cases: [([(String, Double, Double)], String)] = [
            ([("A", 10, 59.9), ("B", 60, 20)], "B"),
            ([("A", 10, 60), ("B", 60, 20)], "A"),
            ([("A", 10, 60.1), ("B", 60, 20)], "A"),
            ([("A", 60, 10), ("B", 60, 20)], "B"),
            ([("A", 60, 20), ("B", 60, 20)], "A"),
            ([("B", 0, 0), ("A", 0, 0)], "A"),
            ([("Only", 0, 0)], "Only"),
        ]
        for (rows, expected) in cases {
            #expect(AntigravityProvider.mostUsed(groups(rows)) == expected, "\(rows)")
        }
        #expect(AntigravityProvider.mostUsed([:]) == nil)
    }

    // MARK: the read

    @Test func aReadStoresEachGroupAndTheVersion() throws {
        let w = try World()
        let result = try w.refresh()
        guard case .read(let reading) = result.status else {
            Issue.record("not read: \(result.line)")
            return
        }
        #expect(reading.vendorVersion == "1.5.22" && reading.engine == Engine.antigravity)
        #expect(try w.store.load(label: "ag") == reading)
        #expect(reading.groups?.count == 2 && reading.windows.isEmpty)
        // The version first, then the one usage read, each with the table's arguments.
        #expect(w.starts() == ["--version", "usage --json"])
        #expect(
            result.line
                == "read (Claude and GPT models: week 5.0%, 5 hour 0.0%; Gemini models: week 34.0%, 5 hour 12.0%)"
        )
    }

    /// An uninstall in the middle of a read removes the data folder before the read takes its
    /// lock. The lock then makes no folder, and no program starts.
    @Test func aReadWhoseDataFolderWentBeforeItsLockMakesNoFolderAndStartsNoProgram() throws {
        let w = try World()
        let root = w.context.dataRoot
        let removed = Box<Bool>()
        var reader = try w.reader()
        reader.beforeLock = {
            removed.value = true
            try? UninstallScene.take(root)
        }
        let result = reader.refresh(account: try #require(w.config.account("ag")))
        #expect(removed.value == true)
        #expect(
            result.status
                == .unavailable(.vendorChanged(field: "folder"), note: Messages.refreshNotChecked))
        #expect(result.line == Messages.refreshNotChecked)
        #expect(UninstallScene.holds(root))
        #expect(w.starts().isEmpty)
    }

    /// An uninstall that ends while the program answers takes the data folder. Neither a reading
    /// nor the end of a failed read makes the folder again.
    @Test(arguments: [true, false])
    func aReadWhoseDataFolderWentWhileTheProgramAnsweredMakesNoFolder(readable: Bool) throws {
        let w = try World()
        if !readable { try w.stage(reply: "[{\"model_group\":\"x\"}]") }
        let root = w.context.dataRoot
        let calls = Box<Int>()
        var reader = try w.reader()
        reader.clock = {
            calls.value = (calls.value ?? 0) + 1
            try? UninstallScene.take(root)
            return Date()
        }
        let result = reader.refresh(account: try #require(w.config.account("ag")))
        #expect(calls.value == 1)
        #expect(w.starts() == ["--version", "usage --json"])
        #expect(
            result.status
                == .unavailable(.vendorChanged(field: "folder"), note: Messages.refreshNotChecked))
        #expect(UninstallScene.holds(root))
    }

    /// A removal that ends while the program answers takes the account. No reading comes back
    /// under its label, and a failed read says the same.
    @Test(arguments: [true, false])
    func aReadWhoseAccountWasRemovedWhileTheProgramAnsweredSavesNothing(readable: Bool) throws {
        let w = try World()
        if !readable { try w.stage(reply: "[{\"model_group\":\"x\"}]") }
        let context = w.context
        var reader = try w.reader()
        reader.clock = {
            try? ConfigStore(context: context).save(Config(accounts: []))
            return Date()
        }
        let result = reader.refresh(account: try #require(w.config.account("ag")))
        #expect(w.starts() == ["--version", "usage --json"])
        #expect(try ConfigStore(context: context).load()?.accounts.isEmpty == true)
        #expect(
            result.status
                == .unavailable(.vendorChanged(field: "folder"), note: Messages.refreshNotChecked))
        #expect(try w.store.load(label: "ag") == nil)
    }

    /// The child gets the allowlist and no profile variable: no Gemini or Google key, no other
    /// engine's home and no credential reaches it.
    @Test func theChildGetsTheAllowlistAndNoProfileVariableOrKey() throws {
        var ambient = ["USER": "someone", "LANG": "C", "TERM": "xterm"]
        for name in FakeEngineTests.plantedNames { ambient[name] = "planted-value" }
        let w = try World(ambient: ambient)
        _ = try w.refresh()
        let received = Set(w.home.fakeLines("agy-env-names.txt")).subtracting(
            FakeEngineTests.shellNames)
        #expect(received == ["HOME", "PATH", "USER", "LOGNAME", "LANG"], "\(received.sorted())")
    }

    @Test func aFailedReadRemovesTheStoredReading() throws {
        let w = try World()
        _ = try w.refresh()
        #expect(try w.store.load(label: "ag") != nil)
        try w.stage(reply: "[{\"model_group\":\"x\"}]")
        let result = try w.refresh()
        guard case .unavailable(.vendorChanged, _) = result.status else {
            Issue.record("not unavailable: \(result.line)")
            return
        }
        #expect(try w.store.load(label: "ag") == nil)
        #expect(
            result.line.hasPrefix("unavailable (the reply did not match what this tool reads: "))
    }

    @Test func aGeminiAPIKeySignInIsUnavailableAsSignedOut() throws {
        let w = try World()
        _ = try w.refresh()
        try w.stage(
            reply: "The agy usage command isn't available when you sign in with a Gemini API key.",
            exit: 1)
        let result = try w.refresh()
        #expect(result.status == .unavailable(.signedOut, note: nil))
        #expect(result.line.contains("Gemini API key") && result.line.contains("agy login"))
        #expect(try w.store.load(label: "ag") == nil)
    }

    /// The kill: one read, both children together, ends within its bound, and the account it
    /// leaves has no reading, so a pick passes it by.
    @Test func aProgramThatNeverAnswersIsKilledAndTheAccountIsNotPickable() throws {
        let w = try World(tasks: ["agy": [Engine.antigravity]])
        _ = try w.refresh()
        let before = try w.service().pick(PickRequest(dryRun: true, task: "agy"))
        #expect(before.label == "ag", "\(before.reason)")
        try w.home.fake("agy-hang-usage", "1")
        let start = Date()
        // A safety net far past the bound: a read that ignored its bound would end here instead.
        let result = try ChildDeadline.within(until: Date().addingTimeInterval(25)) {
            try w.refresh(kill: 2)
        }
        let took = Date().timeIntervalSince(start)
        #expect(took < 12, "\(took)")
        #expect(result.status == .unavailable(.timeout, note: nil))
        #expect(try w.store.load(label: "ag") == nil)
        let after = try w.service().pick(PickRequest(dryRun: true, task: "agy"))
        #expect(after.label == nil)
        #expect(after.candidates.allSatisfy { !$0.eligible })
        // The child was ended, and none outlives the read.
        #expect(w.home.fakeLines("agy-life.log").contains { $0.hasPrefix("term") })
        for line in w.home.fakeLines("agy-pids.log") {
            #expect(ChildExchangeTests.gone(Int32(line) ?? 0))
        }
    }

    /// A full disk is the cause when the reading cannot be written, not a reply that did not match.
    @Test func aReadingThatCannotBeWrittenOnAFullDiskSaysSo() throws {
        // Its own label, so a stand-in for this file reaches no other test.
        let own = AntigravityReaderTests.account("agfull")
        let w = try World(accounts: [own])
        NoFollowWriter.writeCall.seam.set("agfull.json") { _, _, _ in
            errno = ENOSPC
            return -1
        }
        defer { NoFollowWriter.writeCall.seam.set("agfull.json", nil) }
        let line = try w.reader().refresh(account: own).line
        #expect(line.contains(Messages.diskFull), "\(line)")
        #expect(!line.contains("did not match"), "\(line)")
    }

    @Test func theKillIsThirtySeconds() {
        #expect(AntigravityReader.killSeconds == 30)
    }

    /// The reader the tool makes keeps the table's window, none yet, and the 30-second kill.
    @Test func theToolsReaderHasTheTablesWindowAndTheThirtySecondKill() throws {
        let w = try World()
        let reader = try AntigravityReader(context: w.context, config: w.config)
        #expect(reader.kill == 30)
        #expect(reader.window == EngineTable.antigravity.testedVersions)
        #expect(reader.window == nil)
        #expect(w.starts().isEmpty)
    }

    /// With no tested window nothing starts, not even for the version, the line says it waits,
    /// and a stored reading is removed, so nothing is picked on it.
    @Test func withNoTestedWindowTheReadStartsNothingAndWaits() throws {
        let w = try World()
        _ = try w.refresh()
        #expect(try w.store.load(label: "ag") != nil)
        let before = w.starts()
        let result = try w.refresh(window: nil)
        #expect(result.status == .unavailable(.noTestedVersion, note: nil))
        #expect(result.line == "Antigravity waits for a tested agy version.")
        #expect(result.failed)
        #expect(w.starts() == before)
        #expect(try w.store.load(label: "ag") == nil)
    }

    /// Only a version inside the window is asked for its usage: each edge, one step before the
    /// low one and one past the high one, and a version line that holds no version.
    @Test func onlyAVersionInsideTheWindowIsAskedForItsUsage() throws {
        let cases: [(line: String, inside: Bool)] = [
            ("agy 1.4.999", false), ("agy 1.5.0", true), ("agy 1.5.999", true),
            ("agy 1.5.1000", false), ("agy dev", false),
        ]
        for (line, inside) in cases {
            let w = try World()
            try w.stage(version: line)
            let result = try w.refresh()
            if inside {
                guard case .read = result.status else {
                    Issue.record("\(line) was not read: \(result.line)")
                    continue
                }
                #expect(w.starts() == ["--version", "usage --json"], "\(line)")
            } else {
                let version = String(line.dropFirst(4))
                let reason: Unavailable =
                    version == "dev" ? .vendorChanged(field: "version") : .versionUntested(version)
                #expect(result.status == .unavailable(reason, note: nil), "\(line)")
                #expect(w.starts() == ["--version"], "\(line)")
                #expect(try w.store.load(label: "ag") == nil, "\(line)")
            }
        }
    }

    /// A debug build's tests may stand a window in through one variable, in one form: anything
    /// but `low...high` with low at most high gives none, and without it the table's holds.
    @Test func aTestWindowComesOnlyFromItsOneVariableInItsOneForm() throws {
        let home = try TestHome()
        func window(_ value: String?) -> ClosedRange<VendorVersion>? {
            let ambient = value.map { [AntigravityReader.testWindowName: $0] } ?? [:]
            return AntigravityReader.testedWindow(home.context(ambient: ambient))
        }
        #expect(AntigravityReader.testWindowName == "AGENT_BALANCER_TEST_AGY_WINDOW")
        #expect(window(nil) == EngineTable.antigravity.testedVersions)
        #expect(window("1.5.0...1.5.999") == Self.window)
        #expect(window("1.5.0...1.5.0") == VendorVersion("1.5.0")!...VendorVersion("1.5.0")!)
        for bad in [
            "", "1.5.0", "1.5.999...1.5.0", "1.5.0..1.5.999", "1.5.0...x", "1.5.0...1.5.9...2",
        ] {
            #expect(window(bad) == nil, "\(bad)")
        }
    }

    @Test func noProgramIsUnavailableAsNotInstalledWithTheInstallHint() throws {
        let w = try World(fake: false)
        let result = try w.refresh()
        guard case .unavailable(.notInstalled, let note?) = result.status else {
            Issue.record("not unavailable: \(result.line)")
            return
        }
        #expect(note.contains("antigravity.google/cli/install.sh"))
        #expect(note.contains("brew install --cask antigravity-cli"))
        #expect(try w.store.load(label: "ag") == nil)
    }

    /// No reader exists while Antigravity is off, so nothing can start `agy`.
    @Test func noReaderExistsWhileAntigravityIsOff() throws {
        let w = try World(on: false)
        #expect(throws: ToolError(Messages.antigravityOff)) {
            _ = try AntigravityReader(context: w.context, config: w.config)
        }
        #expect(w.starts().isEmpty)
    }

    // MARK: the pick

    @Test func antigravityIsPickedOnlyForATaskThatListsIt() throws {
        var codex = Account(label: "cx", kind: Kind.login, role: Role.pool)
        codex.engine = Engine.codex
        let w = try World(
            accounts: [codex, Self.account()],
            tasks: [
                "both": [Engine.codex, Engine.antigravity], "codex": [Engine.codex],
                "agy": [Engine.antigravity],
            ])
        try w.store.save(Self.twoGroups(now: Date()), label: "ag")
        var named = w.config
        named.accounts[1].modelGroup = "Gemini models"
        try ConfigStore(context: w.context).save(named)
        let service = w.service()
        let both = try service.pick(PickRequest(dryRun: true, task: "both"))
        #expect(both.label == "ag" && both.engine == Engine.antigravity, "\(both.reason)")
        let alone = try service.pick(PickRequest(dryRun: true, task: "agy"))
        #expect(alone.label == "ag")
        let codexOnly = try service.pick(PickRequest(dryRun: true, task: "codex"))
        #expect(codexOnly.label == nil)
        #expect(!codexOnly.candidates.contains { $0.label == "ag" })
        // Naming the engine is not listing it for a task.
        #expect(throws: ToolError(PickService.antigravityTaskOnly)) {
            try service.pick(PickRequest(dryRun: true, engine: Engine.antigravity))
        }
        // Not one start of the program: a pick judges what is stored.
        #expect(w.starts().isEmpty)
    }

    @Test func thePickJudgesTheNamedGroupOrTheMostUsedOne() throws {
        let w = try World(tasks: ["agy": [Engine.antigravity]])
        try w.store.save(Self.twoGroups(now: Date()), label: "ag")
        let most = try w.service().pick(PickRequest(dryRun: true, task: "agy"))
        #expect(most.label == nil)
        #expect(most.candidates.first?.reason.hasPrefix("Limited until") == true)
        for (group, picked) in [
            ("Gemini models", true), ("Claude and GPT models", false), ("Gemini Ultra", false),
        ] {
            var config = w.config
            config.accounts[0].modelGroup = group
            try ConfigStore(context: w.context).save(config)
            let pick = try w.service().pick(PickRequest(dryRun: true, task: "agy"))
            #expect((pick.label == "ag") == picked, "\(group): \(pick.reason)")
        }
    }

    /// The table records no tested version yet, so the tool's own pick never offers Antigravity.
    @Test func theTablesPickNeverOffersAntigravityBeforeAVersionIsTested() throws {
        let w = try World(tasks: ["agy": [Engine.antigravity]])
        try w.store.save(Self.twoGroups(now: Date()), label: "ag")
        var config = w.config
        config.accounts[0].modelGroup = "Gemini models"
        try ConfigStore(context: w.context).save(config)
        let pick = try w.service(windowed: false).pick(PickRequest(dryRun: true, task: "agy"))
        #expect(pick.label == nil)
        #expect(
            pick.candidates.map(\.reason) == [
                "no tested version window is recorded for this engine"
            ])
        #expect(EngineTable.antigravity.testedVersions == nil)
    }

    /// While Antigravity is off, nothing of it is judged, and a task that lists it with another
    /// engine names nothing of it. A task that lists only it says that it is off, with the command
    /// that turns it on.
    @Test func whileOffAPickNamesNothingOfAntigravity() throws {
        var codex = Account(label: "cx", kind: Kind.login, role: Role.pool)
        codex.engine = Engine.codex
        let w = try World(
            accounts: [codex, Self.account()], on: false,
            tasks: ["both": [Engine.codex, Engine.antigravity], "agy": [Engine.antigravity]])
        try w.store.save(Self.twoGroups(now: Date()), label: "ag")
        let service = w.service()
        for task in ["both", "agy"] {
            let pick = try service.pick(PickRequest(dryRun: true, task: task))
            #expect(pick.label == nil, "\(task)")
            #expect(!pick.candidates.contains { $0.label == "ag" }, "\(task)")
            if task == "agy" {
                #expect(
                    pick.reason.contains(
                        "Engine antigravity is off: turn it on with "
                            + "`agent-balancer config set antigravity.enabled true`."),
                    "\(task): \(pick.reason)")
            } else {
                let reason = pick.reason.lowercased()
                #expect(!reason.contains("antigravity"), "\(task): \(reason)")
            }
        }
        #expect(throws: ToolError("--engine must be one of: claude, codex.")) {
            try service.pick(PickRequest(dryRun: true, engine: Engine.antigravity))
        }
    }

    // MARK: the status row

    @Test func theStatusRowShowsTheJudgedGroupAndEveryGroup() throws {
        let now = Date()
        let reading = Self.twoGroups(now: now)
        // The table holds no window yet, so every row waits, read or not, with a command that runs.
        for stored in [nil, reading] as [Reading?] {
            let waiting = EngineStatus.row(
                Self.account(), reading: stored, spec: EngineTable.antigravity,
                provider: AntigravityProvider())
            #expect(
                waiting.unavailable
                    == EngineUnavailable(
                        code: "no_tested_version", command: "agent-balancer doctor"))
        }
        // With the window a recorded reply will give it:
        let row = EngineStatus.row(
            Self.account(group: "Gemini models"), reading: reading,
            spec: Self.windowed, provider: AntigravityProvider())
        #expect(row.modelGroup == "Gemini models")
        #expect(row.modelGroups?.map(\.name) == ["Claude and GPT models", "Gemini models"])
        #expect(row.windows.first { $0.name == WindowName.sevenDay }?.usedPercent == 20)
        #expect(row.signIn == "ok" && row.unavailable == nil)
        let most = EngineStatus.row(
            Self.account(), reading: reading, spec: Self.windowed,
            provider: AntigravityProvider())
        #expect(most.modelGroup == "Claude and GPT models")
        // A named group the reading lacks judges none, and the row says how to judge another.
        let missing = EngineStatus.row(
            Self.account(group: "Gemini Ultra"), reading: reading, spec: Self.windowed,
            provider: AntigravityProvider())
        #expect(missing.modelGroup == nil && missing.windows.isEmpty)
        #expect(
            missing.unavailable
                == EngineUnavailable(
                    code: "model_group_missing",
                    command: "agent-balancer config set ag model-group none"))
        let json = String(decoding: try StatusDocument.encoder().encode(most), as: UTF8.self)
        #expect(json.contains("\"modelGroup\"") && json.contains("\"modelGroups\""))
        // A Codex row keeps the bytes it had: neither key.
        var cx = Account(label: "cx", kind: Kind.login, role: Role.pool)
        cx.engine = Engine.codex
        var codexReading = Reading(source: ReadingSource.appServer, readAt: now)
        codexReading.engine = Engine.codex
        let codexRow = EngineStatus.row(
            cx, reading: codexReading, spec: EngineTable.codex, provider: CodexProvider())
        let codexJSON = String(
            decoding: try StatusDocument.encoder().encode(codexRow), as: UTF8.self)
        #expect(!codexJSON.contains("modelGroup"))
    }

    @Test func whileOffTheStatusHasNoEngineSectionForAntigravity() {
        var config = Config(accounts: [Self.account()], tasks: ["agy": [Engine.antigravity]])
        let reading = Self.twoGroups(now: Date())
        #expect(
            EngineStatus.build(config: config, readings: ["ag": reading], registry: .standard)
                == nil)
        config.antigravity.enabled = true
        let built = EngineStatus.build(
            config: config, readings: ["ag": reading], registry: .standard)
        #expect(built?.engines[Engine.antigravity]?.accounts.map(\.label) == ["ag"])
        #expect(built?.tasks == ["agy": [Engine.antigravity]])
    }
}

extension AntigravityShapeTests {
    static func isoAt(_ now: Date, _ offset: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(offset))
    }
}

extension AntigravityReaderTests {
    /// The wait for a held lock ends with the command's children, never at its own longer bound,
    /// and the read then ends as a timeout that starts nothing and keeps the stored reading.
    @Test func aHeldLockIsWaitedForOnlyUntilTheCommandsEnd() throws {
        let w = try World()
        _ = try w.refresh()
        let stored = try #require(try w.store.load(label: "ag"))
        let starts = w.starts()
        let writer = NoFollowWriter(root: w.context.dataRoot)
        // Under load a just-released lock can stay held for a moment, so wait briefly.
        let held = try #require(
            try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.lockName("ag"), wait: 5))
        defer { held.release() }
        let start = Date()
        let result = try ChildDeadline.within(until: start.addingTimeInterval(1)) {
            try w.refresh()
        }
        let took = Date().timeIntervalSince(start)
        #expect(result.status == .unavailable(.timeout, note: nil))
        #expect(took >= 0.9 && took < 3, "took \(took)")
        #expect(w.starts() == starts)
        #expect(try w.store.load(label: "ag") == stored)
    }

    /// Past the command's end no read waits or starts: it ends as a timeout at once and keeps the
    /// stored reading.
    @Test func pastTheCommandsEndAReadIsATimeoutThatKeepsTheStoredReading() throws {
        let w = try World()
        _ = try w.refresh()
        let stored = try #require(try w.store.load(label: "ag"))
        let starts = w.starts()
        let start = Date()
        let result = try ChildDeadline.within(until: start.addingTimeInterval(-1)) {
            try w.refresh()
        }
        #expect(result.status == .unavailable(.timeout, note: nil))
        #expect(Date().timeIntervalSince(start) < 1)
        #expect(w.starts() == starts)
        #expect(try w.store.load(label: "ag") == stored)
    }
}
