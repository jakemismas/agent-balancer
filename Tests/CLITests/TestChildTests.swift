import Foundation
import Testing

@testable import Core

/// The helper every CLI test starts its children through. A pipe holds at most 64 KiB, and only
/// 512 bytes once the machine's pipe memory runs short under load, so each exchange here moves far
/// more than a pipe through the pipe the test is not reading at that moment: the child never
/// waits on it, its input goes in as it reads, and a child that does not end is ended at its
/// deadline with what it printed.
@Suite struct TestChildTests {
    static let env = ["PATH": "/usr/bin:/bin"]
    static let megabyte = 1 << 20
    /// Far more than any of these exchanges needs, and far less than the default.
    static let deadline: TimeInterval = 120

    static func shell(_ script: String) -> (URL, [String]) {
        (URL(fileURLWithPath: "/bin/sh"), ["-c", script])
    }

    @Test func aChildThatAnswersAsItReadsTakesAMegabyteAndGivesItAllBack() throws {
        let input = Data((0..<Self.megabyte).map { UInt8(truncatingIfNeeded: $0 % 251) })
        let out = try Support.run(
            URL(fileURLWithPath: "/bin/cat"), [], env: Self.env, stdin: input,
            deadline: Self.deadline)
        #expect(out.status == 0)
        #expect(out.stdout == input)
        #expect(out.stderr.isEmpty)
    }

    @Test func aChildThatFillsStandardErrorBeforeItWritesStandardOutputEnds() throws {
        let (exe, args) = Self.shell("head -c \(Self.megabyte) /dev/zero >&2; echo done")
        let out = try Support.run(exe, args, env: Self.env, deadline: Self.deadline)
        #expect(out.status == 0)
        #expect(String(decoding: out.stdout, as: UTF8.self) == "done\n")
        #expect(out.stderr.count == Self.megabyte)
    }

    /// 6,000 pings in one session: the requests and the replies each fill a pipe several times, so
    /// the session ends only when the helper feeds the server as it reads and reads as it writes.
    @Test func anMCPSessionLargerThanAPipeEachWayIsAnsweredInFull() throws {
        let cli = try MCPWorld.make([MCPWorld.login()])
        defer { cli.cleanup() }
        let count = 6_000
        let session = MCPWire.session((1...count).map { MCPWire.request($0, "ping") })
        #expect(session.utf8.count > 3 * 65_536)
        let out = try Support.run(
            cli.exe, ["mcp"], env: ["HOME": cli.home.path, "PATH": "/usr/bin:/bin", "TZ": "UTC"],
            stdin: Data(session.utf8), deadline: Self.deadline)
        #expect(out.status == 0 && out.stderr.isEmpty)
        #expect(out.stdout.count > 3 * 65_536)
        #expect(MCPWire.protocolProblems(out.stdout, ids: [0] + Array(1...count)) == [])
    }

    /// 1,500 lines that name the tag: the check prints more than a pipe holds to standard error
    /// before it ends, as the errors for one drifted file did once a pipe held 512 bytes.
    @Test func aReleaseCheckWhoseErrorsFillMoreThanAPipeEnds() throws {
        let root = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        try ReleaseScriptTests.copy(to: root)
        let url = root.appendingPathComponent(".github/workflows/release.yml")
        let text = try String(contentsOf: url, encoding: .utf8)
        let notes = "          scripts/release-notes.sh \"$VERSION\" >/dev/null\n"
        let named = "          [ -n \"$tag_commit\" ] || exit 1\n"
        #expect(text.contains(notes))
        try text.replacingOccurrences(
            of: notes, with: notes + String(repeating: named, count: 1_500)
        ).write(to: url, atomically: true, encoding: .utf8)
        let out = try Support.run(
            root.appendingPathComponent("scripts/check-release.sh"), [root.path],
            env: Self.env, deadline: Self.deadline)
        let printed = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1)
        #expect(out.stderr.count > 65_536)
        #expect(printed.components(separatedBy: "names the tag outside").count - 1 == 1_500)
    }

    @Test func aTerminalCommandThatFillsStandardErrorEnds() throws {
        let (exe, args) = Self.shell("head -c \(Self.megabyte) /dev/zero >&2; echo done")
        let out = try Support.runOnTerminal(exe, args, env: Self.env)
        #expect(out.status == 0)
        #expect(String(decoding: out.stdout, as: UTF8.self) == "done\n")
        #expect(out.stderr.count == Self.megabyte)
    }

    @Test func aPromptAfterAFloodOfErrorsIsSeenAndAnswered() throws {
        let (exe, args) = Self.shell(
            "head -c \(Self.megabyte) /dev/zero >&2; printf 'Type it: '; read answer;"
                + " echo \"got $answer\"")
        var between = 0
        let out = try Support.runOnTerminal(
            exe, args, env: Self.env, prompt: "Type it: ", between: { between += 1 },
            input: "yes\n")
        #expect(between == 1)
        #expect(out.status == 0)
        #expect(String(decoding: out.stdout, as: UTF8.self) == "Type it: got yes\n")
        #expect(out.stderr.count == Self.megabyte)
    }

    /// A child that prints and never ends is ended at its deadline, and the error says what it
    /// printed. It sleeps a minute, so a helper with no deadline still returns, and fails here.
    @Test func aChildThatDoesNotEndIsStoppedAtItsDeadlineWithWhatItPrinted() throws {
        let (exe, args) = Self.shell("echo $$; echo waiting >&2; exec sleep 60")
        let started = ContinuousClock.now
        var caught: TestChild.TimedOut?
        do {
            _ = try Support.run(exe, args, env: Self.env, deadline: 5)
        } catch let error as TestChild.TimedOut {
            caught = error
        }
        let took = ContinuousClock.now - started
        let error = try #require(caught)
        #expect(took >= .seconds(5) && took < .seconds(30), "\(took)")
        #expect(error.running)
        #expect(error.description.contains("was still running 5 seconds after it started"))
        #expect(error.description.contains("ending: waiting\n"))
        let printed = String(decoding: error.stdout, as: UTF8.self)
        let pid = try #require(Int32(printed.trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(kill(pid, 0) == -1 && errno == ESRCH, "the child \(pid) still runs")
    }

    /// A child that ends while a process it started holds its output open fails at the deadline
    /// with what it printed, rather than waiting for that process, which the test then ends.
    @Test func anOutputHeldOpenPastTheChildFailsAtTheDeadline() throws {
        let (exe, args) = Self.shell("sleep 60 & echo $!")
        let started = ContinuousClock.now
        var caught: TestChild.TimedOut?
        do {
            _ = try Support.run(exe, args, env: Self.env, deadline: 5)
        } catch let error as TestChild.TimedOut {
            caught = error
        }
        let took = ContinuousClock.now - started
        let error = try #require(caught)
        let printed = String(decoding: error.stdout, as: UTF8.self)
        let holder = try #require(Int32(printed.trimmingCharacters(in: .whitespacesAndNewlines)))
        defer { _ = kill(holder, SIGTERM) }
        #expect(took >= .seconds(5) && took < .seconds(30), "\(took)")
        #expect(!error.running)
        #expect(error.description.contains("had ended but left its output open 5 seconds after"))
    }

    /// A child that exits, or closes its input, with input still unwritten makes the helper's
    /// next write fail. The helper returns what the child printed and raises no broken-pipe
    /// signal, which would end the whole test process, so the exchanges run in one of their own.
    @Test func aChildThatStopsReadingBeforeItsInputEndsRaisesNoBrokenPipe() async {
        await #expect(processExitsWith: .success) {
            let input = Data(count: TestChildTests.megabyte)
            let exited = try Support.run(
                URL(fileURLWithPath: "/usr/bin/true"), [], env: TestChildTests.env,
                stdin: input, deadline: TestChildTests.deadline)
            guard exited.status == 0, exited.stdout.isEmpty, exited.stderr.isEmpty else { exit(1) }
            let (exe, args) = TestChildTests.shell("exec 0<&-; sleep 1; echo done")
            let closed = try Support.run(
                exe, args, env: TestChildTests.env, stdin: input,
                deadline: TestChildTests.deadline)
            guard closed.status == 0, closed.stdout == Data("done\n".utf8) else { exit(2) }
        }
    }

    /// A child that prints more than the helper keeps is still read to its end. Each output
    /// keeps its first `TestChild.kept` bytes whole, and only past them the marker.
    @Test(.serialized, arguments: [-1, 0, 1])
    func eachOutputIsKeptWholeUpToItsBoundAndCutPastIt(past: Int) throws {
        let size = TestChild.kept + past
        let (exe, args) = Self.shell("head -c \(size) /dev/zero; head -c \(size) /dev/zero >&2")
        let out = try Support.run(exe, args, env: Self.env, deadline: Self.deadline)
        #expect(out.status == 0)
        for data in [out.stdout, out.stderr] {
            if past > 0 {
                #expect(data.count == TestChild.kept + TestChild.cut.count)
                #expect(data.suffix(TestChild.cut.count) == TestChild.cut)
            } else {
                #expect(data.count == size)
            }
        }
    }
}
