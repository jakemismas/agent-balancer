import Foundation
import Testing

@testable import Core

/// The one-shot exchange with `codex app-server`, against the fake in a temporary home: what it
/// sends, what it keeps, how long it waits and how it ends the child. No test starts a real
/// `codex`: the fake sits in the home's own `.local/bin`, the first folder the lookup tries.
@Suite struct ChildExchangeTests {
    struct World {
        let home: TestHome
        let runner: CodexRunner
        let exe: URL

        init(ambient: [String: String] = [:]) throws {
            home = try TestHome()
            exe = try FakeEngineTests.fake(.codex, in: home.home)
            runner = CodexRunner(
                context: home.context(ambient: ambient), candidates: [exe])
            try stageGood()
        }

        func stageGood(now: Date = Date()) throws {
            try home.fake(
                "codex-reply-limits.json",
                CodexReplies.limits(CodexReplies.windows(now: now)))
            try home.fake("codex-reply-account.json", CodexReplies.account)
            try home.fake("codex-reply-initialize.json", CodexReplies.initialize)
            try home.fake("codex-version.txt", "codex-cli 0.177.4\n")
        }

        func exchange(timeout: TimeInterval = 20) throws -> RunOutput {
            let command = try #require(CodexProvider().readCommand(for: ChildExchangeTests.account))
            return try runner.exchange(command, passProxyEnv: false, timeout: timeout)
        }

        /// The pids the fake recorded for its app-server starts.
        func pids() -> [Int32] {
            home.fakeLines("codex-pids.log").compactMap { Int32($0) }
        }

        /// The seconds of each lifecycle mark the fake wrote, by mark.
        func life() -> [String: [Int]] {
            var out: [String: [Int]] = [:]
            for line in home.fakeLines("codex-life.log") {
                let parts = line.split(separator: " ")
                if parts.count == 2, let at = Int(parts[1]) {
                    out[String(parts[0]), default: []].append(at)
                }
            }
            return out
        }
    }

    static let account: Account = {
        var account = Account(label: "cx", kind: Kind.login, role: Role.pool)
        account.engine = Engine.codex
        return account
    }()

    /// True once no process has `pid`, waiting up to `seconds` for a child that is still ending.
    static func gone(_ pid: Int32, within seconds: Double = 3) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if kill(pid, 0) == -1 && errno == ESRCH { return true }
            usleep(50_000)
        } while Date() < end
        return false
    }

    static func lines(_ output: RunOutput) -> [String] {
        output.stdout.split(separator: "\n").map(String.init)
    }

    @Test func theExchangeSendsOnlyTheFourRequestsInOrderAndKeepsThreeAnswers() throws {
        let w = try World()
        let out = try w.exchange()
        #expect(!out.timedOut && !out.truncated)
        #expect(Self.lines(out).count == 3)
        let sent = w.home.fakeLines("codex-requests.log")
        #expect(sent == CodexWire.requests.map { String(decoding: $0, as: UTF8.self) })
        #expect(w.home.fakeLines("codex-args.log") == ["app-server"])
        let outcome = CodexProvider().parse(out, for: Self.account, now: Date())
        guard case .reading(let reading) = outcome else {
            Issue.record("no reading")
            return
        }
        #expect(reading.sevenDay?.usedPercent == 34)
    }

    @Test func theFakeThatRanIsTheOneInTheTemporaryHome() throws {
        let w = try World()
        _ = try w.exchange()
        let ran = w.home.fakeLines("codex-identity.log")
        #expect(ran.count == 1)
        let started = try #require(ran.first)
        #expect(FakeEngineTests.real(URL(fileURLWithPath: started)) == FakeEngineTests.real(w.exe))
        #expect(FakeEngineTests.real(w.exe).hasPrefix(FakeEngineTests.real(w.home.home) + "/"))
        #expect(try w.runner.locate().path == w.exe.path)
    }

    @Test func theChildGetsTheAllowlistAndNoHomeVariableForTheDefaultHome() throws {
        var ambient = ["USER": "someone", "LANG": "C"]
        for name in FakeEngineTests.plantedNames { ambient[name] = "planted-value" }
        let w = try World(ambient: ambient)
        _ = try w.exchange()
        let received = Set(w.home.fakeLines("codex-env-names.txt")).subtracting(
            FakeEngineTests.shellNames)
        #expect(received == ["HOME", "PATH", "USER", "LANG"], "\(received.sorted())")
        #expect(w.home.fakeLines("codex-home.txt") == ["unset"])
    }

    @Test func noiseAndAnswersToOtherIdsAreDropped() throws {
        let w = try World()
        try w.home.fake(
            "codex-noise.txt",
            "{\"method\":\"account/rateLimits/updated\",\"params\":{\"x\":1}}\n"
                + "{\"id\":99,\"result\":{\"leak\":\"\(CodexReplies.accountId)\"}}\nnot json\n\n")
        let out = try w.exchange()
        #expect(Self.lines(out).count == 3)
        #expect(!out.stdout.contains("\"id\":99"))
        #expect(!out.stdout.contains("updated"))
    }

    @Test func aChildThatEndsOnItsOwnIsNotTerminated() throws {
        let w = try World()
        let start = Date()
        _ = try w.exchange()
        #expect(Date().timeIntervalSince(start) < 4)
        let life = w.life()
        #expect(life["eof"]?.count == 1 && life["term"] == nil)
        for pid in w.pids() { #expect(Self.gone(pid)) }
    }

    // MARK: time bounds and kill timing

    @Test func aChildThatNeverAnswersTimesOutAndIsEnded() throws {
        let w = try World()
        try w.home.fake("codex-hang-limits", "1")
        let start = Date()
        let out = try w.exchange(timeout: 1.5)
        let took = Date().timeIntervalSince(start)
        #expect(out.timedOut)
        #expect(took >= 1.4 && took < 6, "took \(took)")
        #expect(
            CodexProvider().parse(out, for: Self.account, now: Date()) == .unavailable(.timeout))
        for pid in w.pids() { #expect(Self.gone(pid), "pid \(pid) outlived the exchange") }
    }

    @Test func aChildThatIgnoresTheEndOfItsInputIsTerminatedAfterTheGrace() throws {
        let w = try World()
        try w.home.fake("codex-ignore-eof", "1")
        let command = try #require(CodexProvider().readCommand(for: Self.account))
        guard case .exchange(_, let arguments, let requests, let responseID) = command else {
            Issue.record("not an exchange")
            return
        }
        let start = Date()
        let out = try ChildExchange.run(
            executable: w.exe, program: "codex", arguments: arguments,
            environment: ["HOME": w.home.home.path, "PATH": "/usr/bin:/bin"],
            workingDirectory: w.home.home, requests: requests, responseID: responseID,
            timeout: 20, outputCap: 1_048_576, closeGrace: 1)
        let took = Date().timeIntervalSince(start)
        #expect(!out.timedOut)
        #expect(Self.lines(out).count == 3)
        #expect(took >= 1 && took < 5, "took \(took)")
        let life = w.life()
        let eof = try #require(life["eof"]?.first)
        let term = try #require(life["term"]?.first)
        #expect(term - eof >= 0 && term - eof <= 3)
        for pid in w.pids() { #expect(Self.gone(pid), "pid \(pid) outlived the exchange") }
    }

    @Test func theGraceBetweenClosingTheInputAndTerminatingIsFiveSeconds() throws {
        #expect(ChildExchange.closeGrace == 5)
        let w = try World()
        try w.home.fake("codex-ignore-eof", "1")
        let start = Date()
        let out = try w.exchange()
        let took = Date().timeIntervalSince(start)
        #expect(!out.timedOut && Self.lines(out).count == 3)
        #expect(took >= 5 && took < 40, "took \(took)")
        let life = w.life()
        let eof = try #require(life["eof"]?.first)
        let term = try #require(life["term"]?.first)
        // The marks are whole seconds, so five seconds read as at least four; a loaded machine
        // can stretch the upper side, which only the 5 second floor of `took` binds.
        #expect(term - eof >= 4 && term - eof <= 30, "eof \(eof) term \(term)")
        for pid in w.pids() { #expect(Self.gone(pid), "pid \(pid) outlived the exchange") }
    }

    @Test func aChildThatEndsAtOnceWithNoAnswerGivesNoLinesAndNoWait() throws {
        let w = try World()
        try w.home.fake("codex-raw-initialize.txt", "")
        try w.home.fake("codex-hang-account", "1")
        let start = Date()
        let out = try w.exchange(timeout: 1)
        #expect(out.timedOut || Self.lines(out).count < 3)
        #expect(Date().timeIntervalSince(start) < 8)
    }

    // MARK: adversarial output

    @Test func anOversizeLineIsBoundedAndTheChildIsEnded() throws {
        let w = try World()
        let big = String(repeating: "a", count: 1_048_576)
        try w.home.fake(
            "codex-raw-initialize.txt", "{\"id\":1,\"result\":{\"x\":\"" + big + "\"}}\n")
        let start = Date()
        let out = try w.exchange()
        let took = Date().timeIntervalSince(start)
        #expect(out.truncated && !out.timedOut)
        #expect(out.stdout.utf8.count <= 1_048_576)
        #expect(took < 6, "took \(took)")
        #expect(
            CodexProvider().parse(out, for: Self.account, now: Date())
                == .unavailable(.vendorChanged(field: "reply size")))
        for pid in w.pids() { #expect(Self.gone(pid), "pid \(pid) outlived the exchange") }
    }

    @Test func manySmallLinesPastTheTotalCapAreBoundedToo() throws {
        let w = try World()
        try w.home.fake(
            "codex-raw-initialize.txt", String(repeating: "{\"id\":9}\n", count: 200_000))
        let start = Date()
        let out = try w.exchange()
        let took = Date().timeIntervalSince(start)
        #expect(out.truncated)
        #expect(took < 8, "took \(took)")
    }

    @Test func aLineWithoutAnEndIsBoundedByTheLineCap() throws {
        let w = try World()
        let text = String(repeating: "[", count: ChildExchange.lineCap + 10)
        try w.home.fake("codex-raw-initialize.txt", text)
        let start = Date()
        let out = try w.exchange()
        #expect(out.truncated)
        #expect(Date().timeIntervalSince(start) < 8)
    }

    @Test func standardErrorIsScrubbedAndCapped() throws {
        let w = try World()
        let token = "sk-" + "ant-" + "oat01-" + String(repeating: "Ab3", count: 20)
        try w.home.fake("codex-stderr.txt", "problem \(token) \(CodexReplies.email)\n")
        let out = try w.exchange()
        #expect(!out.stderr.contains(token) && !out.stderr.contains(CodexReplies.email))
    }

    // MARK: requests and refusals

    @Test func requestIDsComeFromTheRequestsOnly() {
        let ids = CodexWire.requests.map { ChildExchange.requestID($0) }
        #expect(ids == [1, nil, 2, 3])
        #expect(ChildExchange.requestID(Data("{\"id\":true}".utf8)) == nil)
        #expect(ChildExchange.requestID(Data("{\"id\":\"1\"}".utf8)) == nil)
        #expect(ChildExchange.requestID(Data("nope".utf8)) == nil)
    }

    @Test func aCommandThatIsNotACodexExchangeIsRefused() throws {
        let w = try World()
        for command in [
            ChildCommand.run(.codex, arguments: ["app-server"]),
            ChildCommand.exchange(.claude, arguments: ["app-server"], requests: [], responseID: 1),
        ] {
            #expect(throws: ToolError.self) {
                _ = try w.runner.exchange(command, passProxyEnv: false, timeout: 5)
            }
        }
        #expect(w.home.fakeLines("codex-args.log").isEmpty)
    }

    /// Only the engine table's app-server list, with the tool's own requests and answer id,
    /// starts `codex`: any other argument list, request list or answer id starts nothing.
    @Test func anExchangeOffTheTableIsRefusedBeforeAnythingStarts() throws {
        let w = try World()
        let table = EngineTable.CodexCommands.appServer
        let requests = CodexWire.requests
        func command(
            _ arguments: [String] = table, _ sent: [Data] = requests,
            answer: Int = CodexWire.rateLimitsID
        ) -> ChildCommand {
            .exchange(.codex, arguments: arguments, requests: sent, responseID: answer)
        }
        let extra = Data(#"{"method":"thread/start","id":4,"params":{}}"#.utf8)
        let refresh = Data(#"{"method":"account/read","id":2,"params":{"refreshToken":true}}"#.utf8)
        for (note, refused) in [
            ("help", command(["--help"])), ("no arguments", command([])),
            ("one more argument", command(table + ["--listen"])),
            ("one more request", command(table, requests + [extra])),
            ("one request less", command(table, Array(requests.dropLast()))),
            (
                "an altered request",
                command(table, [requests[0], requests[1], refresh, requests[3]])
            ),
            ("another order", command(table, Array(requests.reversed()))),
            ("no requests", command(table, [])),
            ("another answer", command(answer: CodexWire.accountID)),
        ] {
            #expect(throws: ToolError.self, "\(note)") {
                _ = try w.runner.exchange(refused, passProxyEnv: false, timeout: 5)
            }
        }
        #expect(w.home.fakeLines("codex-args.log").isEmpty)
        // The table's own exchange still starts and reads.
        #expect(Self.lines(try w.exchange()).count == 3)
        #expect(w.home.fakeLines("codex-args.log") == ["app-server"])
    }
}
