import Foundation
import Testing

@testable import Core

private final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Bool] = []

    func add(_ ok: Bool) {
        lock.lock()
        defer { lock.unlock() }
        results.append(ok)
    }

    var wins: Int {
        lock.lock()
        defer { lock.unlock() }
        return results.filter { $0 }.count
    }
}

/// The caller's session folder through `pick`, a terminal check with a stand-in, and changes
/// that are refused when the record moved after the person was shown it.
extension FolderAccountsTests {
    func token(_ label: String = "tok") -> Account {
        Account(label: label, kind: Kind.token, role: Role.pool)
    }

    // MARK: Ambient session folder, through pick

    @Test func aJobFolderThatIsNotTheDefaultOneSkipsLoginAndTokenThroughPick() throws {
        let (t, _) = try setUp(extra: [login(), token()], settings: nil)
        defer { withExtendedLifetime(t) {} }
        _ = try t.makeTokenFile(label: "tok", secret: Canaries.oauthRealShape())
        _ = try link(t.context)
        let home = t.home.path
        let values = [
            try accountFolder(t.context).path + "/jobs/abc", home + "/.claude/jobs/../x",
            "relative/jobs/abc", home + "/.claude/jobs/a/b", home + "/.claude/jobs",
        ]
        // Each pick takes a lease, so the variants are few: every value in a plain shell, then one
        // value in a chat shell, then a launcher.
        var runs = values.map { ($0, false) }
        runs.append((values[0], true))
        for (value, chat) in runs {
            var env = ["CLAUDE_JOB_DIR": value]
            if chat { env["CLAUDE_CODE_CHILD_SESSION"] = "1" }
            let context = t.context(ambient: env)
            let result = try pick(context)
            #expect(result.label == "spare", "\(value) chat \(chat)")
            #expect((result.launchPrefix ?? "").hasPrefix("CLAUDE_CONFIG_DIR='"), "\(value)")
            let reasons = Dictionary(
                uniqueKeysWithValues: result.candidates.map { ($0.label, $0.reason) })
            #expect(reasons["main"] == "ambient session folder not default", "\(value)")
            #expect(reasons["tok"] == "ambient session folder not default", "\(value)")
        }
        let context = t.context(ambient: ["CLAUDE_JOB_DIR": values[0]])
        let launcher = try pick(context, PickRequest(caller: .launcher, exclude: ["spare", "tok"]))
        #expect(launcher.label == "main")
    }

    // MARK: Unreadable sessions folder

    func unreadable(_ url: URL) -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: url.path)) == nil
    }

    @Test func anUnreadableSessionsFolderSkipsLoginAndTokenAndKeepsFolderAccounts() throws {
        let (t, _) = try setUp(extra: [login(), token()], settings: nil)
        defer { withExtendedLifetime(t) {} }
        _ = try t.makeTokenFile(label: "tok", secret: Canaries.oauthRealShape())
        let own = t.home.appendingPathComponent(".claude/sessions")
        let theirs = try accountFolder(t.context).appendingPathComponent("sessions")
        for folder in [own, theirs] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try "{}".write(
            to: own.appendingPathComponent("4242.json"), atomically: true, encoding: .utf8)
        _ = try link(t.context)
        defer {
            chmod(own.path, 0o700)
            chmod(theirs.path, 0o700)
        }
        let chat = t.context(ambient: ["CLAUDE_CODE_CHILD_SESSION": "1", "CLAUDE_PID": "4242"])
        let notConfirmed = "chat folder not confirmed default"

        func expectSkipped(_ note: String) throws {
            #expect(SessionFolder.prefixlessReason(context: chat) == notConfirmed, "\(note)")
            let result = try pick(chat)
            #expect(result.label == "spare", "\(note)")
            #expect((result.launchPrefix ?? "").hasPrefix("CLAUDE_CONFIG_DIR='"), "\(note)")
            let reasons = Dictionary(
                uniqueKeysWithValues: result.candidates.map { ($0.label, $0.reason) })
            #expect(reasons["main"] == notConfirmed, "\(note)")
            #expect(reasons["tok"] == notConfirmed, "\(note)")
        }

        // Readable, the entry is found by name and the chat is confirmed.
        #expect(!unreadable(own) && !unreadable(theirs))
        #expect(SessionFolder.prefixlessReason(context: chat) == nil)

        // The default folder's sessions cannot be listed.
        chmod(own.path, 0o000)
        #expect(unreadable(own))
        try expectSkipped("default folder sessions")
        chmod(own.path, 0o700)
        #expect(SessionFolder.prefixlessReason(context: chat) == nil)

        // A configured folder account's sessions cannot be listed.
        chmod(theirs.path, 0o000)
        #expect(unreadable(theirs))
        try expectSkipped("folder account sessions")
        chmod(theirs.path, 0o700)
        #expect(SessionFolder.prefixlessReason(context: chat) == nil)
    }

    // MARK: The terminal check

    @Test func theTerminalCheckAsksTheInjectedClosureAndRefusesBeforeAnyPrompt() {
        #expect(throws: Never.self) { try ConsentTerminal.require(isTerminal: { true }) }
        do {
            try ConsentTerminal.require(isTerminal: { false })
            Issue.record("a missing terminal passed")
        } catch let error as ToolError {
            #expect(error.message == Messages.terminalRequired)
        } catch {
            Issue.record("unexpected error")
        }
        #expect(Messages.terminalRequired.contains("own terminal"))
        // Each command that needs the terminal types something else: the text names all three.
        for typed in ["the label", "`accept`", "`uninstall`", "the token"] {
            #expect(Messages.terminalRequired.contains(typed), "\(typed)")
        }
    }

    // MARK: The programs above the tool

    @Test func theFilesOfEnginesAreChatProgramsAndOthersAreNot() {
        for path in [
            "/Users/x/.local/share/claude/versions/2.1.353", "/opt/homebrew/bin/codex",
            "/Applications/Claude.app/Contents/MacOS/Claude", "/a/native-binary/claude",
            "/a/ClaudeCode.app/Contents/claude.app/Contents/MacOS/other", "/a/claude.exe",
            "/a/codex-aarch64-apple-darwin", "/a/agy", "/a/antigravity",
            "/Applications/Antigravity.app/Contents/Helpers/node", "/Applications/Codex.app/x",
            "/A/CLAUDE",
        ] {
            #expect(ConsentCaller.isChatProgram(path), "\(path)")
        }
        for path in [
            "/bin/zsh", "/opt/homebrew/bin/node", "/a/bun", "/usr/bin/login", "/usr/bin/screen",
            "/Applications/Visual Studio Code.app/Contents/MacOS/Code", "/a/agent-balancer",
            "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal",
            "/a/claude-code-tools/run", "/a/claude-nest.app/x", "/a/claude/other/2.1.353",
            "/Applications/AgentBalancerBar.app/Contents/MacOS/AgentBalancerBar", "",
        ] {
            #expect(!ConsentCaller.isChatProgram(path), "\(path)")
        }
    }

    @Test func aCallerIsJudgedByEveryProgramAboveAndTheAppByTheFirst() {
        let app = "/Users/x/Apps/AgentBalancerBar 2.app/Contents/MacOS/AgentBalancerBar"
        #expect(ConsentCaller.judge([app]) == .menuApp)
        #expect(ConsentCaller.judge([app, "/bin/zsh"]) == .menuApp)
        #expect(ConsentCaller.judge(["/bin/zsh", app]) == .other)
        #expect(ConsentCaller.judge(["/a/AgentBalancerBar"]) == .other)
        #expect(ConsentCaller.judge([]) == .other)
        #expect(ConsentCaller.judge([app, "/bin/zsh", "/a/codex"]) == .chat)
        #expect(ConsentCaller.judge(nil) == .unknown)
    }

    @Test func theWalkGoesUpToTheFirstProgramAndGivesNoHalfAnswer() {
        let parents: [pid_t: pid_t] = [50: 40, 40: 30, 30: 1]
        let files: [pid_t: String] = [40: "/a/one", 30: "/a/two"]
        func walk(
            _ parent: (pid_t) -> pid_t?, _ file: (pid_t) -> String? = { files[$0] }
        ) -> [String]? {
            ConsentCaller.programs(of: 50, parent: parent, file: file)
        }
        #expect(walk { parents[$0] } == ["/a/one", "/a/two"])
        #expect(walk { _ in 1 } == [] && walk { _ in 0 } == [])
        // A parent the kernel does not name, or whose file is gone, is no answer.
        #expect(walk { $0 == 40 ? nil : parents[$0] } == nil)
        #expect(walk({ parents[$0] }, { $0 == 30 ? nil : files[$0] }) == nil)
        // The parent ended between the two reads, so its id may name another program.
        var reads = 0
        func changing(_ times: Int) -> [String]? {
            reads = 0
            return walk { pid in
                if pid == 50 { reads += 1 }
                return pid == 50 && reads.isMultiple(of: 2) && reads <= 2 * times
                    ? 30 : parents[pid]
            }
        }
        #expect(changing(1) == ["/a/one", "/a/two"])
        #expect(changing(3) == nil && reads == 6)
        // A chain with no end.
        #expect(walk({ $0 + 1 }, { _ in "/a/one" }) == nil)
        // The kernel's own answer. What is above the test run differs from one start to the next,
        // so the walk over real programs is tested on a chain the command line tests start.
        #expect(ConsentCaller.programs(of: 1) == [])
    }

    @Test func theAgentBalancersAboveAreCountedByTheLastPartOfTheProgramPath() {
        let parents: [pid_t: pid_t] = [50: 40, 40: 30, 30: 20, 20: 10, 10: 1]
        let files: [pid_t: String] = [
            40: "/a/agent-balancer", 30: "/bin/sh", 20: "/Users/x/other/agent-balancer",
            10: "/a/agent-balancer-old",
        ]
        func count(
            _ parent: @escaping (pid_t) -> pid_t? = { parents[$0] },
            _ file: @escaping (pid_t) -> String? = { files[$0] }
        ) -> Int {
            ConsentCaller.agentBalancersAbove(of: 50, parent: parent, file: file)
        }
        // A copy in another place counts; a longer name does not.
        #expect(count() == 2)
        #expect(ConsentCaller.agentBalancersAbove(of: 1) == 0)
        // A parent that cannot be read ends the walk and counts what it saw, with no failure.
        #expect(count({ $0 == 30 ? nil : parents[$0] }) == 1)
        #expect(count({ parents[$0] }, { $0 == 20 ? nil : files[$0] }) == 1)
        // A chain with no end is counted as far as the walk goes.
        #expect(count({ $0 + 1 }, { _ in "/a/agent-balancer" }) == 64)
    }

    // MARK: A change made from a plan the record has moved past

    func recordBytes(_ context: ToolContext) throws -> Data {
        try Data(contentsOf: context.dataRoot.appendingPathComponent("links.json"))
    }

    func plan(_ context: ToolContext, repair: Bool = false) throws -> LinkPlan {
        try Linker.plan(
            context: context, config: try ConfigStore(context: context).loadRequired(),
            label: "spare", repair: repair)
    }

    @Test func aPlanTheRecordMovedPastIsRefusedAndWritesNothing() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let first = try plan(context)
        let second = try plan(context)
        let applied = try Linker.apply(context: context, plan: first)
        #expect(applied.created > 0)
        let bytes = try recordBytes(context)
        let links = try FileManager.default.contentsOfDirectory(atPath: accountFolder(context).path)
        #expect(throws: ToolError.self) { _ = try Linker.apply(context: context, plan: second) }
        #expect(try recordBytes(context) == bytes)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: accountFolder(context).path)
                == links)
        #expect(HookRecord(context: context).isLinked("spare"))
    }

    @Test func unlinkingFromAListTheRecordMovedPastRemovesNothing() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let hooks = HookRecord(context: context)
        let shown = hooks.linkState(for: "spare")
        _ = try link(context)
        let bytes = try recordBytes(context)
        #expect(throws: ToolError.self) {
            _ = try Linker.removeLinks(context: context, label: "spare", expecting: shown)
        }
        #expect(try recordBytes(context) == bytes)
        #expect(try destination(context, "CLAUDE.md") != nil)
        let current = hooks.linkState(for: "spare")
        let result = try Linker.removeLinks(context: context, label: "spare", expecting: current)
        #expect(result.removed > 0)
        #expect(try destination(context, "CLAUDE.md") == nil)
    }

    @Test func aHookRecordTheRecordMovedPastIsNotOverwritten() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let hooks = HookRecord(context: context)
        let seen = hooks.snapshot()
        let facts = try hooks.readSettings()
        try hooks.record(.empty)
        let bytes = try recordBytes(context)
        #expect(throws: ToolError.self) { try hooks.record(facts, ifRecordIs: seen) }
        #expect(try recordBytes(context) == bytes)
        try hooks.record(facts, ifRecordIs: hooks.snapshot())
        #expect(hooks.recorded()?.hooks == facts.hooks)
    }

    @Test func twoLinkRunsForOneLabelApplyOnceAndLoseNoEntry() throws {
        for round in 0..<5 {
            let (t, context) = try setUp()
            defer { withExtendedLifetime(t) {} }
            let first = try plan(context)
            let second = try plan(context)
            let gate = DispatchSemaphore(value: 0)
            let done = DispatchGroup()
            let tally = Tally()
            for stalePlan in [first, second] {
                done.enter()
                onOwnThread {
                    gate.wait()
                    let ok = (try? Linker.apply(context: context, plan: stalePlan)) != nil
                    tally.add(ok)
                    done.leave()
                }
            }
            gate.signal()
            gate.signal()
            #expect(done.wait(timeout: .now() + 60) == .success, "round \(round)")
            #expect(tally.wins == 1, "round \(round)")
            let hooks = HookRecord(context: context)
            let names = Set(
                hooks.entries(for: "spare").map { URL(fileURLWithPath: $0.path).lastPathComponent })
            #expect(names == ["CLAUDE.md", "settings.json"], "round \(round)")
            #expect(hooks.isLinked("spare"), "round \(round)")
            #expect(try destination(context, "CLAUDE.md") != nil)
        }
    }
}
