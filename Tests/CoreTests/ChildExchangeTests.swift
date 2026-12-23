import Foundation
import Testing

@testable import Core

/// The one-shot exchange with `codex app-server` and with Claude Code, against a fake in a
/// temporary home: what it sends, what it keeps, how long it waits and how it ends the child. No
/// test starts a real program: the fake sits in the home's own `.local/bin`, the first folder the
/// lookup tries.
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
        #expect(received == ["HOME", "PATH", "USER", "LOGNAME", "LANG"], "\(received.sorted())")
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
            workingDirectory: w.home.home, requests: requests, responseID: .number(responseID),
            timeout: 20, outputCap: 1_048_576, closeGrace: 1)
        let took = Date().timeIntervalSince(start)
        #expect(!out.timedOut)
        #expect(Self.lines(out).count == 3)
        // Without the end the child lives on until the limit of 20 seconds.
        #expect(took >= 1 && took < 15, "took \(took)")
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
        for (request, name) in [
            (#"{"type":"control_request","request_id":"a"}"#, ExchangeID.control("a")),
            (#"{"type":"control_request","request_id":"a","id":4}"#, .control("a")),
            (#"{"type":"control_request","request_id":7}"#, nil),
            (#"{"type":"control_request","id":4}"#, nil),
            (#"{"type":"user","request_id":"a"}"#, nil),
        ] {
            #expect(ChildExchange.requestID(Data(request.utf8)) == name, "\(request)")
        }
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

    // MARK: Claude Code's answers

    /// A home with the shared fake `claude`, which answers the two trust calls the way Claude Code
    /// does, and a folder for them to be about.
    struct ControlWorld {
        let home: TestHome
        let runner: ClaudeRunner
        /// The folder the calls are about, by its real path.
        let project: URL

        init(ambient: [String: String] = [:]) throws {
            home = try TestHome()
            try home.installFake()
            try home.fake("control-reply.json", Self.reply)
            let folder = home.home.appendingPathComponent("work/app")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            project = URL(fileURLWithPath: FakeEngineTests.real(folder))
            runner = ClaudeRunner(context: home.context(ambient: ambient))
        }

        func account(_ label: String) -> URL {
            home.home.appendingPathComponent(".agent-balancer/accounts/\(label)/.claude")
        }

        /// A limit for the calls that are meant to succeed: a busy machine can answer later than the
        /// tool's own.
        static let patience: TimeInterval = 60

        /// The report of `configDir` when Claude Code prints `text`.
        func report(_ text: String, configDir: URL? = nil) throws -> TrustReport? {
            try home.fake("trust-report.txt", text + "\n")
            return try runner.trustReport(
                of: project, configDir: configDir, timeout: Self.patience)
        }

        func record(_ report: TrustReport, configDir: URL?) throws -> Bool {
            try runner.recordTrust(from: report, configDir: configDir, timeout: Self.patience)
        }

        func trusted() throws -> TrustReport {
            try #require(try report(#"{"trusted":true,"directory":"/x"}"#))
        }

        func exchange(timeout: TimeInterval = 20) throws -> RunOutput {
            try ChildExchange.run(
                executable: home.fakePath, program: "claude",
                arguments: EngineTable.ClaudeCommands.trustExchange,
                environment: ["HOME": home.home.path, "PATH": "/usr/bin:/bin"],
                workingDirectory: home.home,
                requests: [Data(#"{"type":"control_request","request_id":"r1"}"#.utf8)],
                responseID: .control("r1"), timeout: timeout, outputCap: 1_048_576)
        }

        func pids() -> [Int32] {
            home.fakeLines("control-pids.log").compactMap { Int32($0) }
        }

        /// Claude Code describes the account beside the one field the tool reads.
        static let reply =
            #"{"account":{"email":"someone@example.com"},"models":[],"workspace_trust_recorded":true}"#
        static let answer =
            #"{"type":"control_response","response":{"subtype":"success","request_id":"r1","response":\#(reply)}}"#
    }

    @Test func anAnswerThatRepeatsTheRequestIDIsWaitedFor() throws {
        let w = try ControlWorld()
        try w.home.fake("control-delay", "1")
        let start = Date()
        let out = try w.exchange()
        #expect(Date().timeIntervalSince(start) >= 1)
        #expect(!out.timedOut && !out.truncated && out.status == 0)
        #expect(Self.lines(out) == [ControlWorld.answer])
        #expect(w.home.fakeLines("control-life.log") == ["eof"])
        for pid in w.pids() { #expect(Self.gone(pid)) }
    }

    /// Claude Code prints other lines around its answer, requests of its own among them. None of
    /// them ends the wait and none is kept.
    @Test func onlyTheControlAnswerToTheRequestIsKept() throws {
        let w = try ControlWorld()
        try w.home.fake(
            "control-noise.txt",
            [
                #"{"type":"system","subtype":"init","email":"someone@example.com"}"#,
                #"{"type":"control_request","request_id":"r1","request":{"subtype":"hook"}}"#,
                #"{"type":"control_cancel_request","request_id":"r1"}"#,
                #"{"type":"control_response","request_id":"r1"}"#,
                #"{"type":"control_response","response":{"subtype":"success","request_id":"r2"}}"#,
                #"{"type":"control_response","response":{"subtype":"success","request_id":1}}"#,
                #"{"type":"control_response","response":"r1"}"#,
                #"{"id":"r1","result":{}}"#, "not json", "",
            ].joined(separator: "\n") + "\n")
        try w.home.fake("control-delay", "0.3")
        #expect(Self.lines(try w.exchange()) == [ControlWorld.answer])
    }

    @Test func aRequestIsAnsweredOnlyInTheWayItWasAsked() {
        let number = #"{"id":1,"result":{}}"#
        let text = #"{"id":"1","result":{}}"#
        let control = #"{"type":"control_response","response":{"request_id":"1"}}"#
        let both = #"{"id":1,"type":"control_response","response":{"request_id":"1"}}"#
        for (wanted, line, found) in [
            (ExchangeID.number(1), number, true), (.number(1), text, false),
            (.number(1), control, false), (.number(1), both, true),
            (.control("1"), number, false), (.control("1"), text, false),
            (.control("1"), control, true), (.control("1"), both, true),
        ] {
            let lines = ExchangeLines(wanted: [wanted], totalCap: 4096, lineCap: 4096)
            lines.feed(Data((line + "\n").utf8))
            #expect(lines.collected(order: [wanted]).lines.count == (found ? 1 : 0), "\(line)")
        }
    }

    @Test func aControlRequestThatGetsNoAnswerTimesOutAndTheChildIsEnded() throws {
        let w = try ControlWorld()
        let consent = try w.trusted()
        try w.home.fake("control-hang", "60")
        let start = Date()
        // An end of its own: without one, a child that hangs keeps the whole 20 seconds.
        let recorded = try ChildDeadline.within(until: start.addingTimeInterval(5)) {
            try w.runner.recordTrust(from: consent, configDir: w.account("work"), timeout: 3)
        }
        let took = Date().timeIntervalSince(start)
        #expect(!recorded)
        #expect(took >= 4.9 && took < 12, "took \(took)")
        #expect(w.pids().count == 1)
        for pid in w.pids() { #expect(Self.gone(pid), "pid \(pid) outlived the exchange") }
    }

    /// The answer lists what the person has installed, so it can be longer than a Codex line may be.
    @Test func aLongAnswerIsReadWholeAndOnePastTheCapIsRefused() throws {
        let w = try ControlWorld()
        let consent = try w.trusted()
        for (size, recorded) in [(ChildExchange.lineCap * 2, true), (TrustForm.outputCap, false)] {
            let filler = String(repeating: "a", count: size)
            try w.home.fake(
                "control-reply.json",
                #"{"commands":""# + filler + #"","workspace_trust_recorded":true}"#)
            let found = try w.record(consent, configDir: w.account("work"))
            #expect(found == recorded, "\(size)")
        }
        for pid in w.pids() { #expect(Self.gone(pid)) }
    }

    /// Claude Code can be saving a renewed sign-in after its answer, so a child that stays gets what
    /// is left of the whole copy, and only then the terminate signal.
    @Test func aChildThatStaysAfterItsAnswerGetsTheRestOfTheCopy() throws {
        let w = try ControlWorld()
        let consent = try w.trusted()
        try w.home.fake("control-ignore-eof", "1")
        let start = Date()
        let recorded = try ChildDeadline.within(until: start.addingTimeInterval(8)) {
            try w.record(consent, configDir: w.account("work"))
        }
        let took = Date().timeIntervalSince(start)
        #expect(recorded)
        #expect(took >= 8 && took < 28, "took \(took)")
        #expect(w.pids().count == 1)
        for pid in w.pids() { #expect(Self.gone(pid), "pid \(pid) outlived the exchange") }
    }

    /// One that is slow to answer, or whose output cannot be read, can be renewing the sign-in just as
    /// well. This one ends 3 seconds after its input closed, and nothing stops it.
    @Test func aChildThatGaveNoAnswerGetsTheRestOfTheCopyToo() throws {
        for (note, output) in [
            ("no answer", ""), ("past the cap", String(repeating: "a", count: TrustForm.outputCap)),
        ] {
            let w = try ControlWorld()
            let consent = try w.trusted()
            try w.home.fake("control-raw.txt", output + "\n")
            try w.home.fake("control-linger", "3")
            let recorded = try ChildDeadline.within(until: Date().addingTimeInterval(15)) {
                try w.runner.recordTrust(from: consent, configDir: w.account("work"), timeout: 1)
            }
            #expect(!recorded, "\(note)")
            #expect(w.home.fakeLines("control-life.log") == ["eof", "saved"], "\(note)")
        }
    }

    /// An answer can come when the copy has no time left. The child still gets a moment to end.
    @Test func theGraceAfterTheAnswerIsNeverShorterThanItsFloor() {
        // A whole second, so the sums below are exact.
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        #expect(TrustForm.graceLeft(now: now) == TrustForm.carrySeconds)
        ChildDeadline.within(until: now.addingTimeInterval(12)) {
            #expect(TrustForm.graceLeft(now: now) == 12)
            #expect(TrustForm.graceLeft(now: now.addingTimeInterval(9)) == 3)
            for late: TimeInterval in [11, 12, 60] {
                let left = TrustForm.graceLeft(now: now.addingTimeInterval(late))
                #expect(left == TrustForm.closeGrace, "\(late) seconds in")
            }
        }
    }

    // MARK: The trust report

    @Test func theReportAsksInTheFolderAndReadsTheTrustedValueAndTheRoot() throws {
        let w = try ControlWorld()
        let work = w.account("work")
        let inside = try #require(
            try w.report(
                #"{"trusted":true,"directory":"/other","root":"/main/checkout","may_renew_sign_in":false}"#,
                configDir: work))
        #expect(inside.trusted && inside.root.path == "/main/checkout")
        #expect(inside.folder == w.project)
        let outside = try #require(try w.report(#"{"trusted":false,"directory":"/other"}"#))
        #expect(!outside.trusted && outside.root == w.project)
        let arguments = EngineTable.ClaudeCommands.trustReport.joined(separator: " ")
        #expect(w.home.fakeLines("args.log") == [arguments, arguments])
        #expect(w.home.fakeLines("trust-cwd.log") == [w.project.path, w.project.path])
        #expect(w.home.fakeLines("config-dirs.log") == [work.path, "unset"])
        #expect(w.pids().isEmpty)
    }

    /// Claude Code keeps trust by the real path, so a folder reached through a link is asked about
    /// and named by its real path. A missing one starts nothing.
    @Test func aLinkIsResolvedAndAMissingFolderStartsNothing() throws {
        let w = try ControlWorld()
        try w.home.fake("trust-report.txt", #"{"trusted":true}"# + "\n")
        let link = w.home.home.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: w.project)
        let report = try #require(
            try w.runner.trustReport(
                of: link, configDir: nil, timeout: ControlWorld.patience))
        #expect(report.folder.path == w.project.path && report.root.path == w.project.path)
        #expect(throws: ToolError.self) {
            _ = try w.runner.trustReport(
                of: w.project.appendingPathComponent("gone"), configDir: nil)
        }
        #expect(w.home.fakeLines("args.log").count == 1)
    }

    /// The scrubber replaces a long, varied name in what a child prints. The root has to stay the
    /// real path: two such repositories in one folder must not read as the same one.
    @Test func aLongFolderNameInTheRootComesBackWhole() throws {
        let w = try ControlWorld()
        for name in [
            "customer-portal-backend-service-v2", "Acme-Marketing-Cloud-Integration-2025",
        ] {
            let root = "/main/\(name)"
            #expect(Scrubber.tokenPass(root) != root, "\(name) no longer shows the case")
            let found = try #require(
                try w.report(#"{"trusted":true,"directory":"\#(root)/sub","root":"\#(root)"}"#))
            #expect(found.trusted && found.root.path == root)
        }
    }

    /// Anything but a report line of the known shape gives no report, and a failed run is never a
    /// positive one.
    @Test func aReportOfAnotherShapeIsNoReport() throws {
        func read(
            _ text: String, error: String = "", status: Int32 = 0, timedOut: Bool = false,
            cut: Bool = false
        ) -> (trusted: Bool, root: URL?)? {
            TrustForm.report(
                RunOutput(
                    status: status, stdout: Scrubber.tokenPass(text), stderr: error,
                    timedOut: timedOut, truncated: cut), raw: Data(text.utf8))
        }
        for text in [
            "", "trusted", "[]", "true", #"{"root":"/x"}"#, #"{"trusted":1}"#,
            #"{"trusted":"true"}"#, #"{"trusted":null}"#, #"{"trusted":true,"root":5}"#,
            #"{"trusted":true,"root":"main"}"#, #"{"trusted":true,"root":""}"#,
            #"{"report":{"trusted":true}}"#,
        ] {
            #expect(read(text) == nil, "\(text)")
        }
        let good = #"{"trusted":true,"root":"/x"}"#
        #expect(read(good)?.trusted == true && read(good)?.root?.path == "/x")
        #expect(read(#"{"trusted":true,"root":null}"#)?.trusted == true)
        // A run that says trusted and then fails contradicts itself, so it is no answer.
        #expect(read(good, status: 1) == nil)
        #expect(read(#"{"trusted":false}"#, status: 1)?.trusted == false)
        #expect(read(good, status: -1, timedOut: true) == nil)
        #expect(read(good, cut: true) == nil)
        #expect(read(good + "\n" + #"{"trusted":false}"# + "\nnote")?.trusted == false)
        // What the program says on standard error is no report, however it looks, and a note there
        // does not hide the report on standard output, whether or not that ends with a line break.
        #expect(read(" ", error: good) == nil)
        #expect(read(good, error: "note\n")?.trusted == true)
        #expect(read("", error: good) == nil)
        #expect(read("note\n", error: good + "\n") == nil)
        #expect(read("note", error: good) == nil)
        #expect(read(#"{"trusted":false}"# + "\n", error: good + "\n")?.trusted == false)
        #expect(read(#"{"trusted":false}"#, error: good + "\n")?.trusted == false)
        #expect(read(good + "\n", error: "note\n" + #"{"trusted":false}"#)?.trusted == true)
    }

    @Test func aFailedReportCommandIsNeverTrusted() throws {
        let w = try ControlWorld()
        try w.home.fake("trust-report.exit", "1")
        #expect(try w.report(#"{"trusted":true}"#) == nil)
        #expect(try w.report("error: unknown command") == nil)
        try w.home.fake("trust-report.exit", "0")
        try w.home.fake("trust-report-stderr.txt", #"{"trusted":true}"# + "\n")
        #expect(try w.report("note") == nil)
        #expect(try w.report(#"{"trusted":false}"#)?.trusted == false)
    }

    /// Claude Code may print its answer with no line break, and a warning beside it must not turn
    /// it into no answer.
    @Test func aReportWithNoLineBreakAndAWarningBesideItIsTrusted() throws {
        let w = try ControlWorld()
        try w.home.fake("trust-report.txt", #"{"trusted":true,"root":"/x"}"#)
        try w.home.fake("trust-report-stderr.txt", "warning: something is old\n")
        let found = try w.runner.trustReport(
            of: w.project, configDir: nil, timeout: ControlWorld.patience)
        #expect(found?.trusted == true)
    }

    // MARK: The trust exchange

    /// The child starts in the folder, for the target account alone, and gets one line that names
    /// the folder and not its main checkout. No prompt and no name of the caller's environment goes
    /// with it.
    @Test func theExchangeSendsOneRequestThatNamesTheFolder() throws {
        var ambient = ["USER": "someone", "LANG": "C"]
        for name in FakeEngineTests.plantedNames { ambient[name] = "planted-value" }
        let w = try ControlWorld(ambient: ambient)
        let consent = try #require(try w.report(#"{"trusted":true,"root":"/main/checkout"}"#))
        #expect(try w.record(consent, configDir: w.account("work")))
        #expect(
            w.home.fakeLines("control-requests.log") == [
                #"{"request":{"subtype":"initialize","workspaceTrust":{"accepted":true,"directory":"\#(w.project.path)"}},"request_id":"trust","type":"control_request"}"#
            ])
        #expect(
            w.home.fakeLines("args.log").last
                == EngineTable.ClaudeCommands.trustExchange.joined(separator: " "))
        #expect(w.home.fakeLines("trust-cwd.log").last == w.project.path)
        #expect(w.home.fakeLines("config-dirs.log") == ["unset", w.account("work").path])
        let received = Set(w.home.fakeLines("env-names.txt")).subtracting(
            FakeEngineTests.shellNames)
        let probe = ChildEnvironment.probe(
            context: w.runner.context, programFolder: w.home.fakePath.deletingLastPathComponent(),
            configDir: w.account("work"), passProxyEnv: false)
        #expect(received == Set(probe.keys), "\(received.sorted())")
        #expect(w.home.fakeLines("control-life.log") == ["eof"])
        for pid in w.pids() { #expect(Self.gone(pid)) }
    }

    @Test func theRequestKeepsAPathOfAnyCharactersOnOneLine() throws {
        let w = try ControlWorld()
        let folder = w.project.appendingPathComponent("a \"b\"\\c\nd/\u{e9}\u{1F600}")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try w.home.fake("trust-report.txt", #"{"trusted":true}"# + "\n")
        let consent = try #require(
            try w.runner.trustReport(
                of: folder, configDir: nil, timeout: ControlWorld.patience))
        #expect(try w.record(consent, configDir: w.account("work")))
        let sent = w.home.fakeLines("control-requests.log")
        #expect(sent.count == 1)
        let line = Data(try #require(sent.first).utf8)
        let object = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
        let request = try #require(object["request"] as? [String: Any])
        let trust = try #require(request["workspaceTrust"] as? [String: Any])
        #expect(trust["directory"] as? String == FakeEngineTests.real(folder))
    }

    /// Trust is only carried from one account to another: without a positive report of another
    /// account, nothing starts.
    @Test func noTrustIsRecordedWithoutAPositiveReportOfAnotherAccount() throws {
        let w = try ControlWorld()
        let work = w.account("work")
        let untrusted = try #require(try w.report(#"{"trusted":false}"#))
        let ofWork = try #require(try w.report(#"{"trusted":true}"#, configDir: work))
        let ofMain = try w.trusted()
        for (note, report, target) in [
            ("not trusted", untrusted, work as URL?), ("the same folder account", ofWork, work),
            ("the main account twice", ofMain, nil),
            ("the main account by its path", ofMain, w.home.home.appendingPathComponent(".claude")),
        ] {
            #expect(throws: ToolError.self, "\(note)") {
                _ = try w.runner.recordTrust(from: report, configDir: target)
            }
        }
        #expect(w.pids().isEmpty)
        #expect(try w.record(ofWork, configDir: nil))
        #expect(try w.record(ofMain, configDir: work))
        #expect(w.pids().count == 2)
    }

    /// A report is about the folder that was there, not about whatever its path names later. A link
    /// to another folder in its place, or another folder of the same name, gets no trust on it.
    @Test func aFolderPutInPlaceOfTheReportedOneGetsNoTrust() throws {
        let w = try ControlWorld()
        let consent = try w.trusted()
        let files = FileManager.default
        let aside = w.project.deletingLastPathComponent().appendingPathComponent("aside")
        let work = w.account("work")
        try files.moveItem(at: w.project, to: aside)
        try files.createSymbolicLink(at: w.project, withDestinationURL: aside)
        #expect(throws: ToolError.self, "a link") { _ = try w.record(consent, configDir: work) }
        try files.removeItem(at: w.project)
        #expect(throws: ToolError.self, "nothing") { _ = try w.record(consent, configDir: work) }
        try files.createDirectory(at: w.project, withIntermediateDirectories: false)
        #expect(throws: ToolError.self, "another") { _ = try w.record(consent, configDir: work) }
        #expect(w.pids().isEmpty)
        try files.removeItem(at: w.project)
        try files.moveItem(at: aside, to: w.project)
        #expect(try w.record(consent, configDir: work))
    }

    /// The same while Claude Code looks at the folder: its answer may be about the other one.
    @Test func aFolderReplacedDuringItsReportGivesNoReport() throws {
        for swap in ["ln -s \"$HOME/work/aside\" \"$HOME/work/app\"", "mkdir \"$HOME/work/app\""] {
            let w = try ControlWorld()
            #expect(try w.report(#"{"trusted":true}"#)?.trusted == true)
            try w.home.fake(
                "during-trust-report.sh", "mv \"$HOME/work/app\" \"$HOME/work/aside\"\n\(swap)\n")
            #expect(try w.report(#"{"trusted":true}"#) == nil, "\(swap)")
        }
    }

    @Test func onlyAnAnswerThatSaysRecordedCounts() throws {
        let w = try ControlWorld()
        let consent = try w.trusted()
        func recorded() throws -> Bool {
            try w.record(consent, configDir: w.account("work"))
        }
        for reply in [
            #"{"workspace_trust_recorded":false}"#, #"{"workspace_trust_recorded":1}"#,
            #"{"workspace_trust_recorded":"true"}"#, #"{"commands":[]}"#, "null", "true",
        ] {
            try w.home.fake("control-reply.json", reply)
            #expect(try !recorded(), "\(reply)")
        }
        for raw in [
            #"{"type":"control_response","response":{"subtype":"error","request_id":"trust","error":"no"}}"#,
            #"{"type":"control_response","response":{"subtype":"error","request_id":"trust","response":{"workspace_trust_recorded":true}}}"#,
            #"{"type":"control_response","response":{"subtype":"success","request_id":"trust","workspace_trust_recorded":true}}"#,
        ] {
            try w.home.fake("control-raw.txt", raw + "\n")
            #expect(try !recorded(), "\(raw)")
        }
    }

    /// The answer also holds free text. The scrubber replaces a long, varied word after a line break
    /// together with the end of the escape before it, which not every parser takes. The one the
    /// answer goes through passes over a text it does not read.
    @Test func anAnswerWhoseTextTheScrubberChangesStillCounts() throws {
        let w = try ControlWorld()
        let consent = try w.trusted()
        let reply =
            #"{"about":"see\ncustomer-portal-backend-service-v2","workspace_trust_recorded":true}"#
        let scrubbed = Data(Scrubber.tokenPass(reply).utf8)
        #expect(throws: (any Error).self) { try JSONSerialization.jsonObject(with: scrubbed) }
        try w.home.fake("control-reply.json", reply)
        #expect(try w.record(consent, configDir: w.account("work")))
    }

    /// The most time a carry can take: its limit, then the graces of an exchange that ended last
    /// and the 2 seconds its output may take to drain.
    @Test func aCarryThatFailsEndsWithinThirtySeconds() {
        let tail = TrustForm.closeGrace + ChildExchange.killGrace + ChildProcess.killWait + 2
        #expect(TrustForm.carrySeconds + tail <= 30)
        #expect(TrustForm.reportSeconds + TrustForm.exchangeSeconds < TrustForm.carrySeconds)
    }

    /// Past the end of the whole carry nothing more starts, so a late step cannot stretch it.
    @Test func noTrustCallStartsPastTheEndOfTheCarry() throws {
        let w = try ControlWorld()
        let consent = try w.trusted()
        let (report, recorded) = try ChildDeadline.within(until: Date().addingTimeInterval(-1)) {
            (
                try w.runner.trustReport(of: w.project, configDir: nil),
                try w.runner.recordTrust(from: consent, configDir: w.account("work"))
            )
        }
        #expect(report == nil && !recorded)
        #expect(w.home.fakeLines("args.log").count == 1 && w.pids().isEmpty)
    }
}
