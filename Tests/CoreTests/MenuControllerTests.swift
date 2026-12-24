import Foundation
import Observation
import Testing

@testable import Core

/// The menu controller against a fake agent-balancer: launch refresh, timers, errors.
@Suite(.serialized) struct MenuControllerTests {
    /// A temporary home with a fake tool that logs each call and obeys a few files.
    final class Fake {
        /// What the fake's refresh does before it prints its error and exits.
        enum Step {
            case none
            /// Moves a valid config.json into place, as an `init` that ends during the run.
            case setUp
            /// Sleeps 30 seconds before it prints or exits, past the refresh timeouts the tests set.
            case hang
            /// Once config.json is there, waits for `release()` and then succeeds.
            case holdOnceSetUp
        }

        let home: URL
        let tool: URL
        let log: URL

        /// A held command waits for its release, in 0.05-second steps, as long as a test may.
        static let holdSteps = Int(MainActorWait.ceiling / 0.05)

        init(
            refreshExit: Int = 0, refreshOutput: String? = nil, refreshError: String? = nil,
            mode: Int = 0o755, first step: Step = .none
        ) throws {
            home = FileManager.default.temporaryDirectory
                .appendingPathComponent("ab-menu-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            tool = home.appendingPathComponent("bin/agent-balancer")
            log = home.appendingPathComponent("calls.log")
            try FileManager.default.createDirectory(
                at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
            let root = context.dataRoot.path
            let first: String
            switch step {
            case .none: first = ""
            case .setUp: first = "mv '\(root)/staged.json' '\(root)/config.json'"
            case .hang: first = "exec sleep 30"
            case .holdOnceSetUp:
                // Bounded, and over once the home is gone, so a failed test leaves no fake behind.
                first = """
                    if [ -e '\(root)/config.json' ]; then
                      n=0
                      while [ -d '\(home.path)' ] && [ ! -e '\(home.path)/go' ] && [ $n -lt \(Self.holdSteps) ]; do
                        sleep 0.05
                        n=$((n + 1))
                      done
                      exit 0
                    fi
                    """
            }
            let out = refreshOutput.map { "echo '\($0)'" } ?? ""
            let err = refreshError.map { "echo '\($0)' >&2" } ?? ""
            let script = """
                #!/bin/sh
                echo "$*" >> "\(log.path)"
                env | cut -d= -f1 | sort > "\(home.path)/env-names.txt"
                if [ "$1" = "config" ] && [ -f '\(home.path)/onconfig' ]; then
                  cp '\(home.path)/onconfig' '\(root)/state/status.json'
                fi
                if [ "$1" = "signin-noted" ]; then
                  n=0
                  while [ -f '\(home.path)/notedhold' ] && [ ! -f '\(home.path)/notedgo' ] && [ $n -lt \(Self.holdSteps) ]; do
                    sleep 0.05
                    n=$((n + 1))
                  done
                fi
                if [ "$1" = "signin-noted" ] && [ -f "\(home.path)/notedfail" ]; then
                  echo "could not record" >&2
                  exit 1
                fi
                if [ "$1" = "signin-check" ]; then
                  n=0
                  while [ -f '\(home.path)/checkhold' ] && [ ! -f '\(home.path)/checkgo' ] && [ $n -lt \(Self.holdSteps) ]; do
                    sleep 0.05
                    n=$((n + 1))
                  done
                  if [ -f '\(home.path)/checkhold' ]; then echo "signin-check-done" >> "\(log.path)"; fi
                  if [ -f '\(home.path)/checkfail' ]; then
                    echo "check failed" >&2
                    exit 1
                  fi
                fi
                if [ "$1" = "status" ] && [ -f '\(home.path)/statusfail' ]; then
                  echo "Error: ~/.agent-balancer/config.json is not valid JSON. Fix the file. \(Messages.configBackupAdvice)" >&2
                  exit 1
                fi
                if [ "$1" = "refresh" ]; then
                  n=0
                  while [ -f '\(home.path)/refreshhold' ] && [ ! -f '\(home.path)/refreshgo' ] && [ $n -lt \(Self.holdSteps) ]; do
                    sleep 0.05
                    n=$((n + 1))
                  done
                  if [ -f '\(home.path)/refreshok' ]; then exit 0; fi
                  \(first)
                  \(out)
                  \(err)
                  exit \(refreshExit)
                fi
                exit 0
                """
            try script.write(to: tool, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: mode], ofItemAtPath: tool.path)
            if step == .setUp { try writeConfig(name: "staged.json") }
        }

        deinit { try? FileManager.default.removeItem(at: home) }

        var context: ToolContext { ToolContext(home: home, ambient: ["SECRET_KEY": "x"]) }
        var runner: CLIRunner { CLIRunner(context: context, candidates: [tool]) }

        /// The calls made, without the version checks of launch and of each command.
        func calls() -> [String] {
            ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
                .split(separator: "\n").map(String.init).filter { $0 != "--version" }
        }

        /// A valid config.json that registers the one account the status lists, as `init` and
        /// `config set-main` leave it, or `data` in its place.
        func writeConfig(_ data: Data? = nil, name: String = "config.json") throws {
            let writer = NoFollowWriter(root: context.dataRoot)
            let registered = Config(accounts: [
                Account(label: "main", kind: Kind.login, role: Role.main, email: "main@example.com")
            ])
            try writer.put(data ?? JSONEncoder().encode(registered), folders: [], name: name)
        }

        /// The config and status files `init` leaves, without the `state/current.json` it also writes.
        func writeConfigAndStatus() throws {
            try writeConfig()
            try writeStatus(generatedAt: Date())
        }

        /// Makes `signin-noted` fail, or succeed again.
        func noteFails(_ fails: Bool) throws {
            let flag = home.appendingPathComponent("notedfail")
            if fails {
                try Data().write(to: flag)
            } else {
                try? FileManager.default.removeItem(at: flag)
            }
        }

        /// Puts `text` in place of the status file when the tool runs a `config` command, as the
        /// tool's own rebuild does.
        func rebuildOnConfig(_ text: String) throws {
            try Data(text.utf8).write(to: home.appendingPathComponent("onconfig"))
        }

        /// Makes `signin-check` exit 1, or succeed again.
        func checkFails(_ fails: Bool) throws { try flag("checkfail", fails) }

        /// Makes `signin-check` wait (bounded) until `releaseCheck()`.
        func holdCheck(_ hold: Bool) throws {
            try flag("checkhold", hold)
            try flag("checkgo", false)
        }

        /// Makes `signin-noted` wait (bounded) until `releaseNoted()`.
        func holdNoted(_ hold: Bool) throws {
            try flag("notedhold", hold)
            try flag("notedgo", false)
        }

        func releaseNoted() throws { try flag("notedgo", true) }

        /// Makes every later `refresh` exit 0, after a wait (bounded) until `releaseRefresh()`
        /// when `held`.
        func refreshSucceeds(held: Bool = false) throws {
            try flag("refreshok", true)
            try flag("refreshhold", held)
            try flag("refreshgo", false)
        }

        /// Makes every later `refresh` wait (bounded) until `releaseRefresh()`, then end as it
        /// otherwise would.
        func holdRefresh() throws {
            try flag("refreshhold", true)
            try flag("refreshgo", false)
        }

        func releaseRefresh() throws { try flag("refreshgo", true) }

        func releaseCheck() throws { try flag("checkgo", true) }

        /// Makes `status --cached` exit 1 with the tool's line for a config that cannot be read.
        func statusFails(_ fails: Bool) throws { try flag("statusfail", fails) }

        private func flag(_ name: String, _ on: Bool) throws {
            let url = home.appendingPathComponent(name)
            if on {
                try Data().write(to: url)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }

        func release() throws {
            try Data().write(to: home.appendingPathComponent("go"))
        }

        func writeStatus(generatedAt: Date, used: Int = 10) throws {
            let writer = NoFollowWriter(root: context.dataRoot)
            let stamp = ISO8601DateFormatter().string(from: generatedAt)
            let text = """
                { "schemaVersion": 1, "generatedAt": "\(stamp)", "banner": null,
                  "next": { "all": { "label": null, "reason": "r" }, "fable": { "label": null, "reason": "r" } },
                  "accounts": [ { "label": "main", "role": "main", "state": "ok",
                    "weekly": { "usedPercent": \(used), "resetsAt": "2030-01-01T00:00:00Z", "source": "probe" } } ] }
                """
            try writer.put(Data(text.utf8), folders: ["state"], name: "status.json")
        }
    }

    @MainActor static func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    /// The launch refresh starts in the refresh loop's first turn on the main actor, before the
    /// loop waits for anything, so the app adds no delay inside the five seconds; then the tool's
    /// `refresh` runs. How fast a loaded machine starts the tool's process is not timed.
    @Test @MainActor func firstRefreshRunsWithinFiveSecondsOfLaunchWhenStatusIsMissing()
        async throws
    {
        let fake = try Fake()
        try fake.writeConfig()
        let controller = MenuController(context: fake.context, runner: fake.runner)
        defer { controller.stop() }
        controller.start()
        // The main actor runs jobs in the order they were queued, so this one runs after the
        // first turn of every loop that start() queued.
        let startedAtOnce = await Task { controller.refreshState == .running }.value
        try #require(startedAtOnce, "the launch refresh waited before it started")
        #expect(await Self.waitFor(MainActorWait.ceiling) { fake.calls().contains("refresh") })
    }

    @Test @MainActor func launchRefreshRunsWhenStatusIsOld() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: Date().addingTimeInterval(-3 * 3600))
        let controller = MenuController(context: fake.context, runner: fake.runner)
        controller.start()
        let saw = await Self.waitFor(MainActorWait.ceiling) { fake.calls().contains("refresh") }
        controller.stop()
        #expect(saw)
    }

    @Test @MainActor func launchRefreshIsSkippedWhenStatusIsFresh() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: Date())
        var timing = MenuTiming()
        timing.refreshSecondsOverride = 3600
        let controller = MenuController(context: fake.context, runner: fake.runner, timing: timing)
        controller.start()
        try await Task.sleep(for: .seconds(1))
        controller.stop()
        #expect(!fake.calls().contains("refresh"))
    }

    @Test @MainActor func refreshRepeatsOnTheTimerAndStatusCachedRunsOnItsPoll() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        var timing = MenuTiming()
        timing.refreshSecondsOverride = 0.3
        timing.statusPollSeconds = 0.3
        let controller = MenuController(context: fake.context, runner: fake.runner, timing: timing)
        controller.start()
        let saw = await Self.waitFor(MainActorWait.ceiling) {
            fake.calls().filter { $0 == "refresh" }.count >= 2
                && fake.calls().contains("status --cached")
        }
        controller.stop()
        #expect(saw)
    }

    @Test @MainActor func aBrokenConfigShowsTheToolsLineAsTheBanner() async throws {
        let fake = try Fake()
        try fake.writeConfigAndStatus()
        try fake.statusFails(true)
        try fake.writeConfig(Data("{".utf8))
        var timing = MenuTiming()
        timing.statusPollSeconds = 0.05
        timing.refreshSecondsOverride = 3600
        let controller = MenuController(context: fake.context, runner: fake.runner, timing: timing)
        defer { controller.stop() }
        func accounts() -> AccountsScreen? {
            if case .accounts(let a) = controller.screen { return a }
            return nil
        }
        controller.start()
        let shown = await Self.waitFor(MainActorWait.ceiling) {
            accounts()?.banner?.text
                == "Error: ~/.agent-balancer/config.json is not valid JSON. Fix the file. \(Messages.configBackupAdvice)"
        }
        #expect(shown)
        #expect(accounts()?.rows.count == 1)
        #expect(accounts()?.banner?.command == nil)
        #expect(accounts()?.next == nil)
        // The config loads again while the poll still fails: the banner goes.
        try fake.writeConfig()
        let gone = await Self.waitFor(MainActorWait.ceiling) {
            accounts() != nil && accounts()?.banner == nil
        }
        #expect(gone)
        #expect(fake.calls().contains("status --cached"))
    }

    @Test @MainActor func aToolThatGoesAndComesBackKeepsTheRowsAndMovesTheBanner() throws {
        let fake = try Fake()
        try fake.writeConfigAndStatus()
        let controller = MenuController(context: fake.context, runner: fake.runner)
        func accounts() -> AccountsScreen? {
            if case .accounts(let a) = controller.screen { return a }
            return nil
        }
        #expect(accounts()?.banner == nil)
        let away = fake.tool.appendingPathExtension("away")
        try FileManager.default.moveItem(at: fake.tool, to: away)
        controller.reload()
        #expect(accounts()?.rows.count == 1)
        #expect(accounts()?.banner?.text == "agent-balancer not found.")
        try FileManager.default.moveItem(at: away, to: fake.tool)
        controller.reload()
        #expect(accounts()?.rows.count == 1)
        #expect(accounts()?.banner == nil)
    }

    @Test @MainActor func theMenuAndManageAccountsAgreeWhetherTheToolIsPresent() throws {
        /// What each says now: the menu's banner over its rows and the window's off line.
        func says(_ fake: Fake, _ runner: CLIRunner) -> (menu: String?, manage: String?) {
            let controller = MenuController(context: fake.context, runner: runner)
            let window = ManageViewModel(context: fake.context, runner: runner)
            guard case .accounts(let screen) = controller.screen else { return (nil, nil) }
            return (screen.banner?.text, window.offReason)
        }
        // Present: neither says anything.
        let fake = try Fake()
        try fake.writeConfigAndStatus()
        var shown = says(fake, fake.runner)
        #expect(shown.menu == nil && shown.manage == nil)
        // Missing, then back again, with the same status file and its rows.
        let away = fake.tool.appendingPathExtension("away")
        try FileManager.default.moveItem(at: fake.tool, to: away)
        shown = says(fake, fake.runner)
        #expect(shown.menu == "agent-balancer not found.")
        #expect(shown.manage == "Management is off: agent-balancer was not found.")
        try FileManager.default.moveItem(at: away, to: fake.tool)
        shown = says(fake, fake.runner)
        #expect(shown.menu == nil && shown.manage == nil)
        // Refused: both carry the tool's refusal in the same words.
        let refusedFake = try Fake(mode: 0o777)
        try refusedFake.writeConfigAndStatus()
        shown = says(refusedFake, refusedFake.runner)
        let refusal = try #require(shown.menu)
        #expect(refusal.hasPrefix("Refused"))
        #expect(shown.manage == "Management is off: " + refusal)
    }

    @Test @MainActor func refreshNowShowsProgressThenTheRebuiltStatus() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        let controller = MenuController(context: fake.context, runner: fake.runner)
        try fake.writeStatus(generatedAt: Date())
        let task = Task { await controller.refreshNow() }
        _ = await Self.waitFor(60) { controller.refreshState == .running }
        await task.value
        #expect(controller.refreshState == .idle)
        if case .accounts(let a) = controller.screen {
            #expect(a.rows.count == 1)
        } else {
            Issue.record("expected the rebuilt status")
        }
    }

    @Test @MainActor func refreshNowShowsTheToolsErrorText() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: "refresh failed: probe timed out")
        try fake.writeConfig()
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed("refresh failed: probe timed out"))
    }

    /// The lines `refresh` prints for accounts it read. A vendor names its own groups, so a line
    /// of that kind can hold the error word too.
    static let readLines = """
        main: read (5 hour 12.0%, week 40.0%)
        ag: read (Group: Error one: week 1.0%, 5 hour 2.0%)
        """

    /// `refresh` prints one line for each account on standard output, in config order, and nothing
    /// on standard error when an account failed. The line shown is the one that says what failed.
    @Test(arguments: [
        "lab: Error check_failed: The probe timed out.",
        "lab: fable Error login_rejected: Sign in again.",
        "cx: " + CodexRefresh(label: "cx", status: .unavailable(.timeout, note: nil)).line,
        "ag: " + AntigravityRefresh(label: "ag", status: .unavailable(.timeout, note: nil)).line,
    ])
    @MainActor func aFailedAccountShowsItsLineNotThatOfAnAccountThatWasRead(
        failed: String
    ) async throws {
        let later = "pool: Error check_failed: A later one."
        let fake = try Fake(
            refreshExit: 1,
            refreshOutput: "\(Self.readLines)\n\(failed)\n\(later)\nWarning: The status waits.")
        try fake.writeConfig()
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed(failed))
    }

    /// Error text wins over an account's line, and output that names no failure gives its first
    /// line.
    @Test @MainActor func aFailedRefreshShowsItsErrorTextElseTheFirstLineItPrinted() async throws {
        let failed = "lab: Error check_failed: The probe timed out."
        let runs: [(error: String?, output: String, shown: String)] = [
            (Self.probeError, "\(Self.readLines)\n\(failed)", Self.probeError),
            (nil, Self.readLines, "main: read (5 hour 12.0%, week 40.0%)"),
        ]
        for (error, output, shown) in runs {
            let fake = try Fake(refreshExit: 1, refreshOutput: output, refreshError: error)
            try fake.writeConfig()
            let controller = MenuController(context: fake.context, runner: fake.runner)
            await controller.refreshNow()
            #expect(controller.refreshState == .failed(shown))
        }
    }

    /// The first error line of the real tool's `refresh` before `init`.
    static let setupError = "Error: \(Messages.notSetUp)"
    static let probeError = "refresh failed: probe timed out"

    @Test @MainActor func aRefreshThatFailedBeforeSetupClearsAtTheFirstReadThatFindsTheConfig()
        async throws
    {
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError)
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed(Self.setupError))
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: Date())
        controller.reload()
        #expect(controller.refreshState == .idle)
        if case .accounts(let a) = controller.screen {
            #expect(a.rows.map(\.label) == ["main"])
        } else {
            Issue.record("expected the account")
        }
    }

    @Test @MainActor func aRefreshThatFailedWithTheConfigThereStaysFailedAfterARead()
        async throws
    {
        // The setup text alone does not clear it: config.json was there when this refresh began.
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError)
        try fake.writeConfig()
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        try fake.writeStatus(generatedAt: Date())
        controller.reload()
        #expect(controller.refreshState == .failed(Self.setupError))
    }

    @Test @MainActor func aRefreshThatFailedBeforeSetupStaysWhileTheConfigIsMissing()
        async throws
    {
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError)
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        try fake.writeStatus(generatedAt: Date())
        controller.reload()
        #expect(controller.refreshState == .failed(Self.setupError))
    }

    @Test @MainActor func aSetupFailureClearsWithOnlyTheConfigAndTheClearRunsNoTool()
        async throws
    {
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError)
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed(Self.setupError))
        try fake.writeConfig()
        controller.reload()
        #expect(controller.refreshState == .idle)
        // A refresh started from the clear would run in a task, so the main actor gets turns.
        for _ in 0..<100 { await Task.yield() }
        #expect(controller.refreshState == .idle)
        #expect(fake.calls() == ["refresh"])
    }

    @Test @MainActor func aSetupFailureStaysWhileTheConfigDoesNotLoad() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError)
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        try fake.writeConfig(Data("{".utf8))
        controller.reload()
        #expect(controller.refreshState == .failed(Self.setupError))
        try fake.writeConfig()
        controller.reload()
        #expect(controller.refreshState == .idle)
    }

    /// A `config.json` that is JSON but fails the schema or a value check does not clear the
    /// setup failure, so the clear uses the tool's own load.
    @Test(arguments: [
        #"{"schemaVersion": 999, "accounts": []}"#,
        #"{"schemaVersion": 1, "accounts": [{"label": "bad label", "kind": "login", "role": "main"}]}"#,
        #"{"refresh": {"backgroundMinutes": "often"}}"#,
    ]) @MainActor func aSetupFailureStaysWhileTheConfigIsJSONThatDoesNotLoad(
        text: String
    ) async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError)
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        try fake.writeConfig(Data(text.utf8))
        #expect((try? ConfigStore(context: fake.context).load()) == nil)
        controller.reload()
        #expect(controller.refreshState == .failed(Self.setupError))
    }

    /// The setup mark is reset when a refresh starts: a later refresh that times out stays failed
    /// once the config loads, since it did not fail for want of setup.
    @Test @MainActor func aRefreshThatStartsAfterASetupFailureResetsTheSetupMark() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError)
        var timing = MenuTiming()
        timing.refreshTimeoutSeconds = 1
        let controller = MenuController(context: fake.context, runner: fake.runner, timing: timing)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed(Self.setupError))
        try fake.writeConfig(Data("{".utf8))
        try fake.holdRefresh()
        await controller.refreshNow()
        #expect(controller.refreshState == .failed("Refresh timed out."))
        try fake.writeConfig()
        controller.reload()
        #expect(controller.refreshState == .failed("Refresh timed out."))
    }

    /// The screen's stale bound is two intervals of the `config.json` the reload reads, and a new
    /// interval in the file reaches the next reload.
    @Test @MainActor func aReloadGivesTheScreenTheIntervalTheConfigSets() async throws {
        let fake = try Fake()
        let clock = StepClock(Self.failedStart)
        try fake.writeConfig(minutes: 10)
        try fake.writeStatus(
            generatedAt: clock.now, rows: [.init(age: 25 * 60)])
        let controller = Self.controller(fake, clock)
        func dimmed() -> Bool? {
            guard case .accounts(let a) = controller.screen else { return nil }
            return a.rows.first?.dimmed
        }
        #expect(dimmed() == true)
        try fake.writeConfig(minutes: 60)
        controller.reload()
        #expect(dimmed() == false)
        try fake.writeConfig(minutes: 10)
        controller.reload()
        #expect(dimmed() == true)
    }

    @Test @MainActor func aToolNotFoundBeforeSetupStaysOnceAValidConfigIsThere() async throws {
        let fake = try Fake()
        let runner = CLIRunner(
            context: fake.context, candidates: [fake.home.appendingPathComponent("nope")])
        let controller = MenuController(context: fake.context, runner: runner)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed("agent-balancer was not found."))
        try fake.writeConfigAndStatus()
        controller.reload()
        #expect(controller.refreshState == .failed("agent-balancer was not found."))
    }

    @Test @MainActor func aRefusedToolBeforeSetupStaysOnceAValidConfigIsThere() async throws {
        let fake = try Fake(mode: 0o777)
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        let refused = controller.refreshState
        if case .failed(let text) = refused {
            #expect(text.hasPrefix("Refused "))
        } else {
            Issue.record("expected the refusal")
        }
        try fake.writeConfigAndStatus()
        controller.reload()
        #expect(controller.refreshState == refused)
    }

    @Test @MainActor func aRefreshThatTimedOutBeforeSetupStaysOnceAValidConfigIsThere()
        async throws
    {
        let fake = try Fake(first: .hang)
        var timing = MenuTiming()
        timing.refreshTimeoutSeconds = 0.5
        let controller = MenuController(context: fake.context, runner: fake.runner, timing: timing)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed("Refresh timed out."))
        try fake.writeConfigAndStatus()
        controller.reload()
        #expect(controller.refreshState == .failed("Refresh timed out."))
    }

    @Test @MainActor func anotherErrorBeforeSetupStaysOnceAValidConfigIsThere() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.probeError)
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed(Self.probeError))
        try fake.writeConfigAndStatus()
        controller.reload()
        #expect(controller.refreshState == .failed(Self.probeError))
    }

    @Test @MainActor func aSetupMessageUnderAnotherErrorLineStaysOnceAValidConfigIsThere()
        async throws
    {
        let fake = try Fake(refreshExit: 1, refreshError: "Error: crashed\n\(Self.setupError)")
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed("Error: crashed"))
        try fake.writeConfigAndStatus()
        controller.reload()
        #expect(controller.refreshState == .failed("Error: crashed"))
    }

    @Test @MainActor func aRefreshThatOverlappedInitAndFailedForAnotherReasonShowsItsError()
        async throws
    {
        let fake = try Fake(refreshExit: 1, refreshError: Self.probeError, first: .setUp)
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        #expect(StatusReader(context: fake.context).configExists())
        #expect(controller.refreshState == .failed(Self.probeError))
        controller.reload()
        #expect(controller.refreshState == .failed(Self.probeError))
    }

    @Test @MainActor func aSetupErrorFromARefreshThatOverlappedInitClearsAtTheNextRead()
        async throws
    {
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError, first: .setUp)
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        #expect(StatusReader(context: fake.context).configExists())
        #expect(controller.refreshState == .idle)
    }

    @Test @MainActor func aReadDuringARefreshNowAfterASetupFailureAndInitKeepsItRunning()
        async throws
    {
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError, first: .holdOnceSetUp)
        var timing = MenuTiming()
        // As long as the fake holds it, so a busy main actor cannot time the held refresh out.
        timing.refreshTimeoutSeconds = MainActorWait.ceiling
        let controller = MenuController(context: fake.context, runner: fake.runner, timing: timing)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed(Self.setupError))
        try fake.writeConfig()
        let task = Task { await controller.refreshNow() }
        let running = await Self.waitFor(MainActorWait.ceiling) {
            controller.refreshState == .running
        }
        controller.reload()
        #expect(running)
        #expect(controller.refreshState == .running)
        try fake.release()
        await task.value
        #expect(controller.refreshState == .idle)
    }

    @Test @MainActor func aReadDuringAnEngineClickAfterASetupFailureAndInitKeepsItRunning()
        async throws
    {
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError)
        var timing = MenuTiming()
        timing.refreshTimeoutSeconds = MainActorWait.ceiling
        let controller = MenuController(context: fake.context, runner: fake.runner, timing: timing)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed(Self.setupError))
        try fake.writeConfig()
        try fake.refreshSucceeds(held: true)
        let task = Task { await controller.refreshEngine(Engine.antigravity) }
        let running = await Self.waitFor(MainActorWait.ceiling) {
            controller.refreshState == .running
        }
        controller.reload()
        #expect(running)
        #expect(controller.refreshState == .running)
        try fake.releaseRefresh()
        await task.value
        #expect(controller.refreshState == .idle)
    }

    /// An engine click that times out after `init` ran keeps its own red line: the setup mark of
    /// the older failure does not clear it.
    @Test @MainActor func anEngineClickThatTimesOutAfterInitKeepsItsFailure() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError)
        var timing = MenuTiming()
        timing.refreshTimeoutSeconds = 1
        let controller = MenuController(context: fake.context, runner: fake.runner, timing: timing)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed(Self.setupError))
        try fake.writeConfig()
        try fake.holdRefresh()
        await controller.refreshEngine(Engine.antigravity)
        #expect(controller.refreshState == .failed("Refresh timed out."))
        controller.reload()
        #expect(controller.refreshState == .failed("Refresh timed out."))
    }

    /// An engine click that works after `init` clears the setup failure and leaves no kept mark.
    @Test @MainActor func anEngineSuccessAfterInitLeavesNoKeptMark() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError)
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshNow()
        try fake.writeConfig()
        try fake.refreshSucceeds()
        await controller.refreshEngine(Engine.antigravity)
        #expect(controller.refreshState == .idle)
        #expect(controller.refreshKeptFailure == false)
    }

    @Test @MainActor func aStatusFileChangeAndAReloadNotifyAnObserverOfTheScreen() throws {
        let fake = try Fake()
        try fake.writeConfig()
        let controller = MenuController(context: fake.context, runner: fake.runner)
        let changes = Counter()
        withObservationTracking {
            _ = controller.screen
        } onChange: {
            changes.add()
        }
        try fake.writeStatus(generatedAt: Date())
        controller.reload()
        #expect(changes.value == 1)
    }

    @Test @MainActor func aRefreshNowNotifiesAnObserverOfTheRefreshState() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        let controller = MenuController(context: fake.context, runner: fake.runner)
        let changes = Counter()
        withObservationTracking {
            _ = controller.refreshState
        } onChange: {
            changes.add()
        }
        await controller.refreshNow()
        #expect(changes.value == 1)
    }

    @Test @MainActor func refreshNowWithNoToolReportsItAndTheScreenIsACard() async throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("ab-menu-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let context = ToolContext(home: home, ambient: [:])
        let runner = CLIRunner(
            context: context, candidates: [home.appendingPathComponent("nope")])
        let controller = MenuController(context: context, runner: runner)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed("agent-balancer was not found."))
        if case .card(let c) = controller.screen {
            #expect(c.title == "agent-balancer not found")
        } else {
            Issue.record("expected a card")
        }
    }

    /// Only a person's click on the Antigravity section's refresh button runs the refresh that
    /// reads it: the launch refresh, the timer, the status poll and the sign-in check never do,
    /// and no engine the table reads in the background gets a click-only refresh.
    @Test @MainActor func onlyTheSectionsClickRunsTheRefreshThatReadsAntigravity() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        var timing = MenuTiming()
        timing.refreshSecondsOverride = 0.2
        timing.statusPollSeconds = 0.2
        timing.signInPollSeconds = 0.2
        let controller = MenuController(context: fake.context, runner: fake.runner, timing: timing)
        controller.start()
        let saw = await Self.waitFor(MainActorWait.ceiling) {
            fake.calls().filter { $0 == "refresh" }.count >= 3
                && fake.calls().contains("status --cached") && fake.calls().contains("signin-check")
        }
        controller.stop()
        #expect(saw)
        #expect(!fake.calls().contains { $0.contains("--engine") }, "\(fake.calls())")
        _ = await Self.waitFor(MainActorWait.ceiling) { controller.refreshState != .running }
        for engine in [Engine.codex, Engine.claude, "grok"] {
            await controller.refreshEngine(engine)
        }
        #expect(!fake.calls().contains { $0.contains("--engine") }, "\(fake.calls())")
        await controller.refreshEngine(Engine.antigravity)
        #expect(fake.calls().filter { $0 == "refresh --engine antigravity" }.count == 1)
        #expect(controller.refreshState == .idle)
    }

    /// A click on an engine's refresh button during a running refresh waits for it and then runs;
    /// clicks on one engine that pile up make one run.
    @Test @MainActor func anEngineClickDuringARefreshWaitsAndRunsOnce() async throws {
        let fake = try Fake()
        try fake.writeConfig()
        try fake.holdRefresh()
        let controller = MenuController(context: fake.context, runner: fake.runner)
        let full = Task { await controller.refreshNow() }
        _ = await Self.waitFor(MainActorWait.ceiling) { controller.refreshState == .running }
        let clicks = [
            Task { await controller.refreshEngine(Engine.antigravity) },
            Task { await controller.refreshEngine(Engine.antigravity) },
        ]
        _ = await Task { controller.refreshState }.value
        try fake.releaseRefresh()
        await full.value
        for click in clicks { await click.value }
        #expect(
            fake.calls() == ["refresh", "refresh --engine antigravity"], "\(fake.calls())")
        #expect(controller.refreshState == .idle)
    }

    /// An engine's success is no success of the full refresh: a failed refresh keeps its line and
    /// its time, and the next full refresh clears it.
    @Test @MainActor func anEngineSuccessKeepsTheFailureOfAFullRefresh() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.probeError)
        try fake.writeConfig()
        let clock = StepClock(Self.failedStart)
        try fake.writeStatus(generatedAt: clock.now)
        let controller = Self.controller(fake, clock)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed(Self.probeError))
        try fake.refreshSucceeds()
        clock.now += 3 * 60
        await controller.refreshEngine(Engine.antigravity)
        #expect(fake.calls().last == "refresh --engine antigravity")
        #expect(controller.refreshState == .failed(Self.probeError))
        try fake.writeStatus(generatedAt: clock.now)
        controller.reload()
        #expect(Self.title(controller) == "Refresh failed 3 min ago")
        await controller.refreshNow()
        #expect(controller.refreshState == .idle)
        #expect(Self.title(controller) == "Updated just now")
    }

    /// The click that worked puts the older failure back, and says that it did, so the app can
    /// announce an update and not a failure.
    @Test @MainActor func anEngineSuccessThatKeepsAFailureSaysSo() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.probeError)
        try fake.writeConfig()
        let clock = StepClock(Self.failedStart)
        try fake.writeStatus(generatedAt: clock.now)
        let controller = Self.controller(fake, clock)
        await controller.refreshNow()
        #expect(controller.refreshKeptFailure == false)
        try fake.refreshSucceeds()
        await controller.refreshEngine(Engine.antigravity)
        #expect(controller.refreshState == .failed(Self.probeError))
        #expect(controller.refreshKeptFailure == true)
        await controller.refreshNow()
        #expect(controller.refreshState == .idle)
        #expect(controller.refreshKeptFailure == false)
    }

    /// A later click on the engine that worked ends the failure of the click before it, since
    /// only the failure of a full refresh stays.
    @Test @MainActor func anEngineSuccessEndsTheFailureOfAnEarlierEngineClick() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.probeError)
        try fake.writeConfig()
        let clock = StepClock(Self.failedStart)
        try fake.writeStatus(generatedAt: clock.now)
        let controller = Self.controller(fake, clock)
        await controller.refreshEngine(Engine.antigravity)
        #expect(controller.refreshState == .failed(Self.probeError))
        try fake.refreshSucceeds()
        clock.now += 3 * 60
        await controller.refreshEngine(Engine.antigravity)
        #expect(controller.refreshState == .idle)
        #expect(controller.refreshKeptFailure == false)
        try fake.writeStatus(generatedAt: clock.now)
        controller.reload()
        #expect(Self.title(controller) == "Updated just now")
    }

    /// An engine call that fails shows its own failure, as a full refresh does.
    @Test @MainActor func anEngineFailureShowsItsOwnLine() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.probeError)
        try fake.writeConfig()
        let controller = MenuController(context: fake.context, runner: fake.runner)
        await controller.refreshEngine(Engine.antigravity)
        #expect(controller.refreshState == .failed(Self.probeError))
    }

    @Test func toolIsRefusedWhenWritableByOthers() throws {
        let fake = try Fake(mode: 0o777)
        #expect(throws: ToolError.self) { try fake.runner.locate() }
    }

    @Test func toolIsFoundOnlyAtTheTwoFixedPaths() {
        #expect(
            CLIRunner.fixedPaths == [
                "/opt/homebrew/bin/agent-balancer", "/usr/local/bin/agent-balancer",
            ])
        let context = ToolContext(home: URL(fileURLWithPath: "/tmp/ab-none"), ambient: [:])
        #expect(CLIRunner(context: context).triedPaths == CLIRunner.fixedPaths)
    }

    @Test func childEnvironmentIsTheAllowlist() throws {
        let fake = try Fake()
        let out = try fake.runner.run(["status", "--cached"], timeout: 10)
        #expect(out.status == 0)
        let names = Set(
            ((try? String(
                contentsOf: fake.home.appendingPathComponent("env-names.txt"), encoding: .utf8))
                ?? "").split(separator: "\n").map(String.init))
        #expect(names.contains("HOME"))
        #expect(!names.contains("SECRET_KEY"))
        #expect(!names.contains("CLAUDE_CONFIG_DIR"))
    }

    @Test func statusReaderRefusesALinkedStatusFile() throws {
        let fake = try Fake()
        let state = fake.context.dataRoot.appendingPathComponent("state")
        try FileManager.default.createDirectory(
            at: state, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: fake.context.dataRoot.path)
        try FileManager.default.createSymbolicLink(
            atPath: state.appendingPathComponent("status.json").path,
            withDestinationPath: "/etc/hosts")
        let load = StatusReader(context: fake.context).load()
        if case .unreadable = load {} else { Issue.record("a linked status file must be refused") }
    }

    @Test func theAppSourcesNeverStartClaudeOrKeepPreferences() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AgentBalancerBar")
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasSuffix(".swift") }
        #expect(!names.isEmpty)
        for name in names {
            let text = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            for banned in [
                "ClaudeRunner", "TokenStore", "UserDefaults", "AppStorage", "token" + "s/",
            ] {
                #expect(!text.contains(banned), "\(name) mentions \(banned)")
            }
        }
    }

    // MARK: The title after a failed refresh

    static let failedStart = ISO8601DateFormatter().date(from: "2026-11-09T21:13:00Z")!

    /// A status with one Claude account, written at `generatedAt`, as `Fake.writeStatus` writes.
    static func statusText(generatedAt: Date) -> String {
        let stamp = ISO8601DateFormatter().string(from: generatedAt)
        return """
            { "schemaVersion": 1, "generatedAt": "\(stamp)", "banner": null,
              "next": { "all": { "label": null, "reason": "r" }, "fable": { "label": null, "reason": "r" } },
              "accounts": [ { "label": "main", "role": "main", "state": "ok",
                "weekly": { "usedPercent": 10, "resetsAt": "2030-01-01T00:00:00Z", "source": "probe" } } ] }
            """
    }

    /// The panel's title: the accounts screen's `updatedText`, nil on any other screen.
    @MainActor static func title(_ controller: MenuController) -> String? {
        guard case .accounts(let a) = controller.screen else { return nil }
        return a.updatedText
    }

    @MainActor static func controller(
        _ fake: Fake, _ clock: StepClock, timing: MenuTiming = MenuTiming()
    ) -> MenuController {
        MenuController(
            context: fake.context, runner: fake.runner, timing: timing, clock: { clock.now })
    }

    /// While the failed line shows, the title says when the refresh failed, even after the
    /// status poll rebuilds the file with a new time.
    @Test @MainActor func aFailedRefreshTitlesTheMenuWithWhenItFailed() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.probeError)
        try fake.writeConfig()
        let clock = StepClock(Self.failedStart)
        try fake.writeStatus(generatedAt: clock.now)
        let controller = Self.controller(fake, clock)
        #expect(Self.title(controller) == "Updated just now")
        await controller.refreshNow()
        #expect(controller.refreshState == .failed(Self.probeError))
        try fake.writeStatus(generatedAt: clock.now)
        controller.reload()
        #expect(Self.title(controller) == "Refresh failed just now")
        #expect(controller.refreshState == .failed(Self.probeError))
        clock.now += 12 * 60
        try fake.writeStatus(generatedAt: clock.now)
        controller.reload()
        #expect(Self.title(controller) == "Refresh failed 12 min ago")
        #expect(controller.refreshState == .failed(Self.probeError))
    }

    @Test @MainActor func aLaterRefreshThatExitsZeroTitlesUpdatedJustNowAndClearsTheLine()
        async throws
    {
        let fake = try Fake(refreshExit: 1, refreshError: Self.probeError)
        try fake.writeConfig()
        let clock = StepClock(Self.failedStart)
        try fake.writeStatus(generatedAt: clock.now)
        let controller = Self.controller(fake, clock)
        await controller.refreshNow()
        clock.now += 12 * 60
        controller.reload()
        #expect(Self.title(controller) == "Refresh failed 12 min ago")
        try fake.refreshSucceeds()
        // The status the tool's refresh writes as it ends.
        try fake.writeStatus(generatedAt: clock.now)
        await controller.refreshNow()
        #expect(controller.refreshState == .idle)
        #expect(Self.title(controller) == "Updated just now")
        clock.now += 12 * 60
        controller.reload()
        #expect(Self.title(controller) == "Updated 12 min ago")
    }

    /// A refresh that starts after a failure clears its time with its line, so a read while it
    /// runs titles the menu with the status's own time.
    @Test @MainActor func aRefreshThatStartsAfterAFailureTitlesWithTheStatusTime() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.probeError)
        try fake.writeConfig()
        let clock = StepClock(Self.failedStart)
        try fake.writeStatus(generatedAt: clock.now)
        var timing = MenuTiming()
        // As long as the fake holds it, so a busy main actor cannot time the held refresh out.
        timing.refreshTimeoutSeconds = MainActorWait.ceiling
        let controller = Self.controller(fake, clock, timing: timing)
        await controller.refreshNow()
        clock.now += 12 * 60
        controller.reload()
        #expect(Self.title(controller) == "Refresh failed 12 min ago")
        try fake.refreshSucceeds(held: true)
        let task = Task { await controller.refreshNow() }
        let running = await Self.waitFor(MainActorWait.ceiling) {
            controller.refreshState == .running
        }
        controller.reload()
        #expect(running)
        #expect(Self.title(controller) == "Updated 12 min ago")
        try fake.releaseRefresh()
        await task.value
        #expect(controller.refreshState == .idle)
        #expect(Self.title(controller) == "Updated 12 min ago")
    }

    /// A refresh asked while a sign-in check runs waits with the failed line still shown, so the
    /// title keeps the failure until the check ends, even after the status is rebuilt.
    @Test @MainActor func aRefreshWaitingForACheckKeepsTheFailedTitle() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.probeError)
        try fake.writeConfig()
        let clock = StepClock(Self.failedStart)
        try fake.writeStatus(generatedAt: clock.now)
        let controller = Self.controller(fake, clock: clock, checkTimeout: MainActorWait.ceiling)
        await controller.refreshNow()
        #expect(Self.title(controller) == "Refresh failed just now")
        try fake.holdCheck(true)
        let check = Task { await controller.checkSignInsIfDue() }
        #expect(
            await Self.waitFor(MainActorWait.ceiling) {
                fake.calls() == ["refresh", "signin-check"]
            })
        let refresh = Task { await controller.refreshNow() }
        // The main actor runs jobs in the order they were queued, so the refresh waits by now.
        let waiting = await Task { controller.refreshState == .running }.value
        #expect(waiting)
        controller.reload()
        #expect(controller.refreshState == .running)
        #expect(Self.title(controller) == "Refresh failed just now")
        clock.now += 2 * 60
        try fake.writeStatus(generatedAt: clock.now)
        controller.reload()
        #expect(Self.title(controller) == "Refresh failed 2 min ago")
        try fake.releaseCheck()
        await check.value
        await refresh.value
        #expect(fake.calls() == ["refresh", "signin-check", "signin-check-done", "refresh"])
        #expect(controller.refreshState == .failed(Self.probeError))
        #expect(Self.title(controller) == "Refresh failed just now")
    }

    /// A refresh that waited for a check ends in the same state as one that did not: the rebuilt
    /// status, the tool's error text, or the timeout text.
    @Test(arguments: [0, 1, 2]) @MainActor func aRefreshThatWaitedEndsInTheStatesOfOneThatDidNot(
        kind: Int
    ) async throws {
        func run(waiting: Bool) async throws -> RefreshState {
            let fake =
                switch kind {
                case 0: try Fake()
                case 1: try Fake(refreshExit: 1, refreshError: Self.probeError)
                default: try Fake(first: .hang)
                }
            try fake.writeConfig()
            try fake.writeStatus(generatedAt: Date())
            var timing = MenuTiming()
            timing.refreshTimeoutSeconds = 1
            let controller = MenuController(
                context: fake.context, runner: fake.runner, timing: timing)
            guard waiting else {
                await controller.refreshNow()
                return controller.refreshState
            }
            try fake.holdCheck(true)
            let check = Task { await controller.checkSignInsIfDue() }
            #expect(
                await Self.waitFor(MainActorWait.ceiling) { fake.calls() == ["signin-check"] })
            let refresh = Task { await controller.refreshNow() }
            #expect(await Task { controller.refreshState == .running }.value)
            try fake.releaseCheck()
            await check.value
            await refresh.value
            return controller.refreshState
        }
        let direct = try await run(waiting: false)
        let waited = try await run(waiting: true)
        #expect(direct == waited, "\(direct) \(waited)")
        switch kind {
        case 0: #expect(waited == .idle)
        case 1: #expect(waited == .failed(Self.probeError))
        default: #expect(waited == .failed("Refresh timed out."))
        }
    }

    /// The failure time is when the refresh ended, so a refresh that runs for minutes before it
    /// fails titles the menu `just now`, not with the minutes it ran.
    @Test @MainActor func aSlowFailedRefreshTakesItsTimeFromItsEnd() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.probeError)
        try fake.writeConfig()
        let clock = StepClock(Self.failedStart)
        try fake.writeStatus(generatedAt: clock.now)
        var timing = MenuTiming()
        // As long as the fake holds it, so a busy main actor cannot time the held refresh out.
        timing.refreshTimeoutSeconds = MainActorWait.ceiling
        let controller = Self.controller(fake, clock, timing: timing)
        try fake.holdRefresh()
        let task = Task { await controller.refreshNow() }
        #expect(await Self.waitFor(MainActorWait.ceiling) { fake.calls() == ["refresh"] })
        #expect(controller.refreshState == .running)
        clock.now += 5 * 60
        try fake.releaseRefresh()
        await task.value
        #expect(controller.refreshState == .failed(Self.probeError))
        #expect(Self.title(controller) == "Refresh failed just now")
        clock.now += 12 * 60
        controller.reload()
        #expect(Self.title(controller) == "Refresh failed 12 min ago")
    }

    /// A refresh a current tool did not accept titles the menu as a failed one does.
    @Test @MainActor func aRejectedRefreshGivesTheSameTitle() async throws {
        typealias Tool = ToolInterfaceTests.FakeTool
        let tool = try Tool(version: Tool.later, body: "echo '\(Tool.rc1Usage)' >&2\nexit 1")
        let clock = StepClock(Self.failedStart)
        try tool.status(Self.statusText(generatedAt: clock.now))
        let controller = MenuController(
            context: tool.context, runner: tool.runner, clock: { clock.now })
        await controller.refreshNow()
        guard case .rejected = controller.refreshState else {
            Issue.record("expected a rejection")
            return
        }
        #expect(Self.title(controller) == "Refresh failed just now")
        clock.now += 12 * 60
        try tool.status(Self.statusText(generatedAt: clock.now))
        controller.reload()
        #expect(Self.title(controller) == "Refresh failed 12 min ago")
        try tool.install(version: Tool.later, body: Tool.fine)
        await controller.refreshNow()
        #expect(controller.refreshState == .idle)
        #expect(Self.title(controller) == "Updated just now")
    }

    /// The not-set-up failure still shows only the setup, and the first read that finds the
    /// config clears it with its time, so the title is the status's own.
    @Test @MainActor func theNotSetUpFailureClearsWithItsTime() async throws {
        let fake = try Fake(refreshExit: 1, refreshError: Self.setupError)
        let clock = StepClock(Self.failedStart)
        let controller = Self.controller(fake, clock)
        await controller.refreshNow()
        #expect(controller.refreshState == .failed(Self.setupError))
        let checklist = try #require(controller.screen.checklist)
        #expect(SetupChecklist.shownRefresh(controller.refreshState, checklist: checklist) == .idle)
        #expect(Self.title(controller) == nil)
        try fake.writeConfig()
        try fake.writeStatus(generatedAt: clock.now)
        clock.now += 12 * 60
        controller.reload()
        #expect(controller.refreshState == .idle)
        #expect(Self.title(controller) == "Updated 12 min ago")
    }

    /// The title from the inputs alone, for a status written at `written`.
    static func title(now: Date, failedAt: Date?, written: Date) -> String? {
        let status = StatusSnapshot.parse(Data(statusText(generatedAt: written).utf8))
        let screen = MenuBuilder.screen(
            MenuInputs(
                configExists: true, cliFound: true, cliTried: [], status: status, now: now,
                backgroundMinutes: 60, refreshFailedAt: failedAt))
        guard case .accounts(let a) = screen else { return nil }
        return a.updatedText
    }

    /// The time counts seconds: across midnight, both daylight saving changes, a zone change and
    /// a clock set back, the title says what the elapsed time says, read again at each step.
    @Test func theFailedTitleCountsElapsedSecondsAcrossClockSteps() throws {
        let iso = ISO8601DateFormatter()
        let steps: [(failed: String, now: String, title: String)] = [
            // 23:55 to 00:07 in Los Angeles.
            ("2026-11-09T07:55:00Z", "2026-11-09T08:07:00Z", "Refresh failed 12 min ago"),
            // 01:55 daylight time to 01:07 standard time, in the hour that repeats.
            ("2026-11-01T08:55:00Z", "2026-11-01T09:07:00Z", "Refresh failed 12 min ago"),
            // 01:55 standard time to 03:07 daylight time, across the hour that is skipped.
            ("2027-03-14T09:55:00Z", "2027-03-14T10:07:00Z", "Refresh failed 12 min ago"),
            ("2026-11-09T21:13:00Z", "2026-11-09T21:14:29Z", "Refresh failed just now"),
            ("2026-11-09T21:13:00Z", "2026-11-09T21:14:30Z", "Refresh failed 2 min ago"),
            ("2026-11-09T21:13:00Z", "2026-11-09T23:13:00Z", "Refresh failed 2 h ago"),
            // A clock set back an hour reads as just now, never as a time to come.
            ("2026-11-09T21:13:00Z", "2026-11-09T20:13:00Z", "Refresh failed just now"),
        ]
        for zone in ["America/Los_Angeles", "Asia/Kolkata", "Pacific/Chatham"] {
            try LocalTime.$taskZone.withValue(TimeZone(identifier: zone)) {
                for step in steps {
                    let failed = try #require(iso.date(from: step.failed))
                    let now = try #require(iso.date(from: step.now))
                    #expect(
                        Self.title(now: now, failedAt: failed, written: now) == step.title,
                        "\(zone) \(step.failed) \(step.now)")
                }
            }
        }
        let written = try #require(iso.date(from: "2026-11-09T21:13:00Z"))
        #expect(
            Self.title(now: written.addingTimeInterval(720), failedAt: nil, written: written)
                == "Updated 12 min ago")
    }
}
