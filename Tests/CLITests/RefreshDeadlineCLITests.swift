import Core
import Foundation
import Testing

@testable import Core

/// `refresh` ends its sign-in checks before the menu's timeout so the status rebuild at its end
/// still runs, the commands the menu ends stop their child processes first, and a rebuild that
/// saved nothing prints a warning. Every case runs the CLI under a temporary home with the fake
/// `claude`, and signals only the process it started.
@Suite struct RefreshDeadlineCLITests {
    func setUp(probe: String = "ok.jsonl") throws -> CLIHome {
        let cli = try CLIHome()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe(probe)
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: [
            Account(
                label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                expectedPlanTier: "max_20x")
        ])
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        return cli
    }

    func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    // MARK: Deadline

    @Test func hungSignInChecksEndAtTheDeadlineAndTheRebuildStillRecordsThem() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fake("hang-auth-after", "4 30")
        let began = Date()
        let out = try cli.run(["refresh"], env: ["AGENT_BALANCER_TEST_DEADLINE_SECONDS": "2"])
        let elapsed = Date().timeIntervalSince(began)
        // The hung check would hold the command for 30 seconds without the shared end.
        #expect(elapsed < 15)
        #expect(out.status == 0)
        #expect(text(out.stdout).contains("main: read (5 hour"))
        // Only the rebuild at the end of the command records the sign-in check's result.
        let events = try cli.run(["events", "--json"])
        #expect(text(events.stdout).contains("check_failed"))
        #expect(cli.fakeRecord("hang-auth.pids").split(separator: "\n").count == 1)
    }

    @Test func aDeadlineThatPassedBeforeTheChecksSkipsThemAndSaysSo() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        // The fake probe takes longer than the deadline, so no check starts.
        try cli.fake("delay", "1.5")
        try cli.fake("hang-auth-after", "4 30")
        let out = try cli.run(["refresh"], env: ["AGENT_BALANCER_TEST_DEADLINE_SECONDS": "1"])
        #expect(out.status == 0)
        #expect(text(out.stdout).contains("Warning: The sign-in check of main was not finished"))
        #expect(cli.fakeRecord("hang-auth.pids").isEmpty)
        // A skipped check records nothing, so the status keeps the last result it has.
        let events = try cli.run(["events", "--json"])
        #expect(!text(events.stdout).contains("check_failed"))
        #expect(!cli.read("state/status.json").isEmpty)
    }

    @Test func signInCheckEndsAtItsDeadlineAndRebuildsTheStatus() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fake("hang-auth", "30")
        let began = Date()
        let out = try cli.run(
            ["signin-check"], env: ["AGENT_BALANCER_TEST_DEADLINE_SECONDS": "2"])
        #expect(Date().timeIntervalSince(began) < 15)
        #expect(out.status == 1)
        #expect(text(out.stdout).contains("main: sign-in check failed"))
        #expect(!cli.read("state/status.json").isEmpty)
    }

    @Test func aLongerTestDeadlineNeverLengthensTheBound() {
        let context = ToolContext(
            home: URL(fileURLWithPath: "/tmp"),
            ambient: ["AGENT_BALANCER_TEST_DEADLINE_SECONDS": "100000"])
        let started = Date()
        let end = CommandDeadline.end(
            context: context, started: started, seconds: CommandDeadline.refreshSignInSeconds)
        #expect(end.timeIntervalSince(started) == CommandDeadline.refreshSignInSeconds)
        #expect(CommandDeadline.refreshSignInSeconds < 300)
        #expect(CommandDeadline.signInCheckSeconds < 120)
    }

    // MARK: Terminate signal

    /// Starts the CLI, waits until `marker` returns the pid of a child the command started, sends
    /// the terminate signal to the CLI only, and returns how the CLI ended and the child's pid.
    func endWithTerminate(
        _ cli: CLIHome, _ args: [String], marker: () -> String
    ) throws -> (signal: Int32, child: Int32, seconds: TimeInterval) {
        let task = Process()
        task.executableURL = cli.exe
        task.arguments = args
        task.environment = ["HOME": cli.home.path, "PATH": "/usr/bin:/bin"]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        var child: Int32?
        let limit = Date().addingTimeInterval(30)
        while child == nil, Date() < limit {
            child = marker().split(separator: "\n").last.flatMap {
                Int32($0.split(separator: " ").last ?? "")
            }
            if child == nil { usleep(50_000) }
        }
        guard let child else {
            task.terminate()
            task.waitUntilExit()
            throw MissingChild()
        }
        let sent = Date()
        task.terminate()
        task.waitUntilExit()
        let seconds = Date().timeIntervalSince(sent)
        let ended = task.terminationReason == .uncaughtSignal ? task.terminationStatus : 0
        return (ended, child, seconds)
    }

    struct MissingChild: Error {}

    /// True once no process has `pid`, within five seconds.
    func gone(_ pid: Int32) -> Bool {
        let limit = Date().addingTimeInterval(5)
        while Date() < limit {
            if kill(pid, 0) == -1 && errno == ESRCH { return true }
            usleep(50_000)
        }
        return false
    }

    @Test func noChildOutlivesRefreshAfterTheTerminateSignal() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fake("hang-auth-after", "4 30")
        let result = try endWithTerminate(cli, ["refresh"]) { cli.fakeRecord("hang-auth.pids") }
        #expect(result.signal == SIGTERM)
        #expect(result.seconds < 5)
        #expect(gone(result.child))
    }

    @Test func noChildOutlivesSignInCheckAfterTheTerminateSignal() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fake("hang-auth", "30")
        let result = try endWithTerminate(cli, ["signin-check"]) {
            cli.fakeRecord("hang-auth.pids")
        }
        #expect(result.signal == SIGTERM)
        #expect(gone(result.child))
    }

    @Test func noChildOutlivesPickAfterTheTerminateSignal() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        // The probe waits for a file that never comes; the fake gives up after five minutes.
        try cli.fake("hold-default", "")
        // Lets a probe that outlived the command end by itself.
        defer { try? cli.fake("go-default", "") }
        let result = try endWithTerminate(cli, ["pick", "--json"]) {
            cli.fakeRecord("spans.log").split(separator: "\n")
                .last(where: { $0.hasPrefix("start ") }).map(String.init) ?? ""
        }
        #expect(result.signal == SIGTERM)
        #expect(gone(result.child))
    }

    // MARK: Skipped rebuild

    @Test func refreshWarnsWhenTheStatusLockStaysHeld() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let lock = try #require(
            try NoFollowWriter(root: cli.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: StatusBuilder.lockName, wait: 5))
        defer { lock.release() }
        let out = try cli.run(["refresh"], env: ["AGENT_BALANCER_TEST_STATUS_LOCK_SECONDS": "1"])
        #expect(out.status == 0)
        #expect(text(out.stdout).contains("Warning: " + Messages.statusNotRebuilt))
    }

    @Test func refreshPrintsNoWarningWhenTheRebuildSaves() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(["refresh"])
        #expect(out.status == 0)
        #expect(!text(out.stdout).contains("Warning"))
    }

    @Test func pickJsonCarriesAWarningWhenTheStatusLockStaysHeld() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let lock = try #require(
            try NoFollowWriter(root: cli.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: StatusBuilder.lockName, wait: 5))
        defer { lock.release() }
        let env = ["AGENT_BALANCER_TEST_STATUS_LOCK_SECONDS": "1"]
        let out = try cli.run(["pick", "--json"], env: env)
        // The exit code and the recipe are what they are without the lock.
        #expect(out.status == 0)
        let answer = try #require(
            try JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
        #expect(answer["warnings"] as? [String] == [Messages.statusNotRebuilt])
        #expect(answer["label"] as? String == "main")
        let plain = try cli.run(["pick"], env: env)
        #expect(plain.status == 0)
        #expect(text(plain.stdout).contains("Warning: " + Messages.statusNotRebuilt))
    }

    @Test func pickPrintsNoWarningWhenTheRebuildSaves() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(["pick", "--json"])
        #expect(out.status == 0)
        #expect(!text(out.stdout).contains("Warning"))
        let answer = try #require(
            try JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
        #expect(answer["warnings"] == nil)
    }
}
