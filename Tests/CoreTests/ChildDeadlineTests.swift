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

    /// A check that is ended while it renews the sign-in gets time to save the new one: Claude
    /// Code writes it only at the end, and a child killed before then leaves the account signed out.
    @Test func aCheckThatRenewsItsSignInIsGivenTimeToSaveIt() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fake("renew-auth", "60")
        let began = Date()
        let result = AuthStatusReader.read(runner: t.runner, timeout: 3)
        guard case .failed(let issue) = result else {
            Issue.record("a check that ran out of time did not fail")
            return
        }
        #expect(issue.text.contains("timed out"))
        #expect(t.fakeRecord("renewal.log") == "terminated\nsaved\n")
        // The renewal took 6 seconds against a limit of 3, longer than the 2 seconds of the
        // plain kill wait: the check was not cut short. The saved
        // line above shows the wait for the end was long enough, so a busy Mac sets no upper bound.
        let took = Date().timeIntervalSince(began)
        #expect(took >= 5.5, "took \(took)")
    }

    /// A program that is not a sign-in check keeps the short time between the two signals.
    @Test func anotherProgramIsKilledTwoSecondsAfterTheTerminateSignal() throws {
        let t = try TestHome()
        let file = t.home.appendingPathComponent("slow.log")
        let home = t.home
        let began = Date()
        let out = Self.bounded(20) {
            try? ChildProcess.run(
                executable: URL(fileURLWithPath: "/bin/sh"), program: "sh",
                arguments: [
                    "-c",
                    "trap 'echo terminated >> \(file.path)' TERM; n=0; "
                        + "while [ $n -lt 100 ]; do sleep 0.1; n=$((n + 1)); done; "
                        + "echo saved >> \(file.path)",
                ],
                environment: ["PATH": "/usr/bin:/bin"], workingDirectory: home, timeout: 1,
                outputCap: 1_024, inheritInput: false, rawOutput: nil)
        }
        let took = Date().timeIntervalSince(began)
        let result = try #require(out ?? nil, "the run did not end")
        #expect(result.timedOut)
        #expect(took >= 2.8 && took < 6, "took \(took)")
        let log = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        #expect(log == "terminated\n")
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

    /// When each step of the terminate signal happened, from any thread.
    final class Moments: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [String: Date] = [:]

        func mark(_ name: String) {
            lock.lock()
            seen[name] = Date()
            lock.unlock()
        }

        subscript(_ name: String) -> Date? {
            lock.lock()
            defer { lock.unlock() }
            return seen[name]
        }
    }

    /// The terminate signal ends the children before it waits for a write in progress, so a slow
    /// write cannot keep one running until the sender's kill signal; the process still ends only
    /// after that write.
    @Test func theTerminateSignalEndsTheChildrenBeforeItWaitsForAWrite() throws {
        let gate = TerminateGate()
        // The gate keeps its lock for good, as it would in the process it ends.
        _ = Unmanaged.passRetained(gate)
        let registry = ChildRegistry()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["20"]
        try registry.start(child)
        let moments = Moments()
        let writing = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            gate.recording {
                writing.signal()
                usleep(1_800_000)
                moments.mark("written")
            }
        }
        writing.wait()
        let signalled = Date()
        gate.end(
            stopChildren: {
                registry.stopAll(grace: 1.5)
                moments.mark("children")
            }, endProcess: { moments.mark("end") })
        #expect(!child.isRunning)
        let children = try #require(moments["children"])
        let written = try #require(moments["written"])
        let end = try #require(moments["end"])
        let stopped = children.timeIntervalSince(signalled)
        #expect(stopped < 1, "children ended \(stopped) seconds after the signal")
        #expect(children < written && written <= end)
    }

    // MARK: A child that outlives the kill signal

    /// What a call on another thread gave, once it returned.
    final class Outcome<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: T?

        var value: T? {
            get {
                lock.lock()
                defer { lock.unlock() }
                return stored
            }
            set {
                lock.lock()
                stored = newValue
                lock.unlock()
            }
        }
    }

    /// Runs `body` on its own thread and waits for it at most `seconds`; nil when it has not
    /// returned by then, so a run that hangs fails the test instead of holding it.
    static func bounded<T: Sendable>(_ seconds: Double, _ body: @escaping @Sendable () -> T) -> T? {
        let outcome = Outcome<T>()
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            outcome.value = body()
            done.signal()
        }
        guard done.wait(timeout: .now() + seconds) == .success else { return nil }
        return outcome.value
    }

    /// A shell line for a child that writes its pid to `file`, ignores the terminate signal and,
    /// once its input ends, sleeps on. With `answer`, it first answers request 1 of an exchange.
    static func stuck(pidFile file: URL, answer: Bool) -> [String] {
        let reply = answer ? #"*'"id":1'*) printf '{"id":1,"result":{}}\n' ;; "# : ""
        return [
            "-c",
            "echo $$ > '\(file.path)'; trap '' TERM; "
                + "while IFS= read -r line; do case \"$line\" in \(reply)*) ;; esac; done; "
                + "exec /bin/sleep 600",
        ]
    }

    /// The pid `file` holds, once the child wrote it.
    static func pid(_ file: URL) -> pid_t? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// A child that outlives even the kill signal, as one stuck in input or output the kernel
    /// cannot break off does, is waited for a bounded time and then left running: the run ends
    /// as a timeout. A kill signal of 0 stands in for one the child survives.
    @Test func aRunWhoseChildOutlivesTheKillSignalLeavesItAndEndsAsATimeout() throws {
        let t = try TestHome()
        let file = t.home.appendingPathComponent("stuck.pid")
        let home = t.home
        let start = Date()
        let out = Self.bounded(20) {
            try? ChildProcess.run(
                executable: URL(fileURLWithPath: "/bin/sh"), program: "sh",
                arguments: Self.stuck(pidFile: file, answer: false),
                environment: ["PATH": "/usr/bin:/bin"], workingDirectory: home, timeout: 1,
                outputCap: 1_024, inheritInput: false, rawOutput: nil, killSignal: 0)
        }
        let took = Date().timeIntervalSince(start)
        let pid = try #require(Self.pid(file))
        let left = kill(pid, 0) == 0
        kill(pid, SIGKILL)
        let result = try #require(out ?? nil, "the run did not end")
        #expect(result.timedOut && result.status == -1)
        #expect(left, "the child was not left running")
        #expect(took >= 4.5 && took < 15, "took \(took)")
    }

    /// The same for an exchange, whether the child answered first or never did: the exchange
    /// ends as a timeout, so an answer from a child that could not be ended is never used.
    @Test(arguments: [true, false])
    func anExchangeWhoseChildOutlivesTheKillSignalLeavesItAndEndsAsATimeout(answer: Bool) throws {
        let t = try TestHome()
        let file = t.home.appendingPathComponent("stuck.pid")
        let home = t.home
        let start = Date()
        let out = Self.bounded(20) {
            try? ChildExchange.run(
                executable: URL(fileURLWithPath: "/bin/sh"), program: "sh",
                arguments: Self.stuck(pidFile: file, answer: answer),
                environment: ["PATH": "/usr/bin:/bin"], workingDirectory: home,
                requests: [Data(#"{"method":"ask","id":1}"#.utf8)], responseID: 1, timeout: 2,
                outputCap: 65_536, closeGrace: 0.5, killSignal: 0)
        }
        let took = Date().timeIntervalSince(start)
        let pid = try #require(Self.pid(file))
        let left = kill(pid, 0) == 0
        kill(pid, SIGKILL)
        let result = try #require(out ?? nil, "the exchange did not end")
        #expect(result.timedOut && result.status == -1, "answer \(answer)")
        #expect(left, "the child was not left running")
        #expect(took >= 4 && took < 15, "took \(took)")
    }

    // MARK: the read of `run --report-limit` has one decider at its deadline

    private func settled(_ verdict: LimitReport.Verdict, at offset: TimeInterval) -> String {
        let end = Date(timeIntervalSince1970: 1_000)
        switch LimitReport.outcome(of: verdict, end: end, now: end.addingTimeInterval(offset)) {
        case .timedOut: return "timed out"
        case .interrupted: return "interrupted"
        case .read(let kept): return "\(kept)"
        }
    }

    @Test func aReadThatReturnsNoVerdictAtItsDeadlineIsTimedOutWhateverItsOwnFailure() {
        for reason in [LimitReport.Reason.readFailed, .notRead, .readTimedOut] {
            #expect(settled(.unknown(reason), at: 0) == "timed out", "\(reason) at the end")
            #expect(settled(.unknown(reason), at: 0.2) == "timed out", "\(reason) after it")
            #expect(settled(.unknown(reason), at: -0.2) == "timed out", "\(reason) just before")
        }
    }

    @Test func aReadThatFailsWellBeforeItsDeadlineKeepsItsReasonAndAVerdictAlwaysStands() {
        #expect(settled(.unknown(.readFailed), at: -5) != "timed out")
        #expect(settled(.notHit, at: 3) == "\(LimitReport.Verdict.notHit)")
        #expect(settled(.hit(window: nil, resetsAt: nil), at: 3).hasPrefix("hit"))
    }

    @Test func theWaitAroundTheReadOutlastsTheGraceOfASignInRenewal() {
        // The read's cut-off settles first, and the child's whole grace fits before this wait ends.
        #expect(LimitReport.outerWaitSeconds > LimitReport.deadlineSlack)
        #expect(
            LimitReport.outerWaitSeconds > ChildProcess.signInGrace + ChildProcess.killWait)
    }
}
