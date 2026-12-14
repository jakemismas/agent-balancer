import Foundation
import Testing

@testable import Core

/// The bound every child shares inside `ChildDeadline.within` (nested waits never outlast the
/// outer one) and the list of live children the terminate signal ends.
@Suite struct ChildDeadlineTests {
    func hungHome() throws -> TestHome {
        let t = try TestHome()
        try t.installFake()
        try t.fake("hang-auth", "30")
        return t
    }

    @Test func threeHungChecksTogetherNeverOutlastTheSharedEnd() throws {
        let t = try hungHome()
        let began = Date()
        let results = ChildDeadline.within(until: began.addingTimeInterval(1.5)) {
            (0..<3).map { _ in AuthStatusReader.read(runner: t.runner, timeout: 60) }
        }
        // Each check asks for 60 seconds; the three together get 1.5.
        #expect(Date().timeIntervalSince(began) < 5)
        for result in results {
            guard case .failed = result else {
                Issue.record("a hung check did not fail")
                continue
            }
        }
        // The first started a child; the rest found the end passed and started none.
        #expect(t.fakeRecord("hang-auth.pids").split(separator: "\n").count == 1)
    }

    @Test func aNestedScopeNeverLengthensTheOuterOne() throws {
        let t = try hungHome()
        let began = Date()
        ChildDeadline.within(until: began.addingTimeInterval(1)) {
            ChildDeadline.within(until: began.addingTimeInterval(100)) {
                _ = AuthStatusReader.read(runner: t.runner, timeout: 60)
            }
        }
        #expect(Date().timeIntervalSince(began) < 5)
    }

    @Test func aScopeNeverLengthensAChildsOwnTimeout() throws {
        let t = try hungHome()
        let began = Date()
        ChildDeadline.within(until: began.addingTimeInterval(100)) {
            _ = AuthStatusReader.read(runner: t.runner, timeout: 1)
        }
        #expect(Date().timeIntervalSince(began) < 5)
    }

    @Test func allowedWaitIsTheSmallerOfTheAskAndWhatIsLeft() {
        let now = Date()
        #expect(ChildDeadline.allowed(60, now: now) == 60)
        ChildDeadline.within(until: now.addingTimeInterval(10)) {
            #expect(ChildDeadline.allowed(60, now: now) == 10)
            #expect(ChildDeadline.allowed(3, now: now) == 3)
            #expect(ChildDeadline.allowed(60, now: now.addingTimeInterval(20)) == 0)
        }
    }

    @Test func stopAllEndsAListedChildAndStartsNoOther() throws {
        let registry = ChildRegistry()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["20"]
        try registry.start(child)
        #expect(child.isRunning)
        let began = Date()
        registry.stopAll(grace: 1.5)
        #expect(!child.isRunning)
        #expect(Date().timeIntervalSince(began) < 5)
        let late = Process()
        late.executableURL = URL(fileURLWithPath: "/bin/sleep")
        late.arguments = ["20"]
        #expect(throws: ToolError.self) { try registry.start(late) }
        #expect(!late.isRunning)
    }

    @Test func stopAllKillsAChildThatIgnoresTheTerminateSignal() throws {
        let registry = ChildRegistry()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "trap '' TERM; while :; do sleep 1; done"]
        try registry.start(child)
        usleep(300_000)
        let began = Date()
        registry.stopAll(grace: 0.5)
        child.waitUntilExit()
        #expect(Date().timeIntervalSince(began) < 5)
        #expect(child.terminationReason == .uncaughtSignal)
        #expect(child.terminationStatus == SIGKILL)
    }
}
