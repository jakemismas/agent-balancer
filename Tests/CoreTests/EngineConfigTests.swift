import Foundation
import Testing

@testable import Core

/// The `tasks` registry key and the engine of an account: shape, bounds and the bytes a registry
/// without tasks keeps.
@Suite struct EngineConfigTests {
    func saved(_ config: Config) throws -> (TestHome, ConfigStore) {
        let t = try TestHome()
        let store = ConfigStore(context: t.context)
        try store.save(config)
        return (t, store)
    }

    func fileText(_ t: TestHome) throws -> String {
        try String(
            contentsOf: t.context.dataRoot.appendingPathComponent("config.json"), encoding: .utf8)
    }

    @Test func aRegistryWithNoTasksWritesNoTasksKey() throws {
        let (t, _) = try saved(
            Config(accounts: [Account(label: "a", kind: Kind.login, role: Role.pool)]))
        #expect(!(try fileText(t)).contains("tasks"))
    }

    @Test func tasksSurviveAWriteAndARead() throws {
        let (t, store) = try saved(Config(tasks: ["review": ["claude", "codex"]]))
        #expect(try fileText(t).contains("\"tasks\""))
        #expect(try store.loadRequired().tasks == ["review": ["claude", "codex"]])
        var cleared = try store.loadRequired()
        cleared.tasks = [:]
        try store.save(cleared)
        #expect(!(try fileText(t)).contains("tasks"))
    }

    @Test func aConfigFromBeforeTasksDecodesWithNone() throws {
        let json = #"{"schemaVersion":1,"accounts":[]}"#
        let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        #expect(config.tasks.isEmpty)
    }

    @Test(
        arguments: [
            ["Bad": ["claude"]], ["1x": ["claude"]], ["": ["claude"]], ["ok": []],
            ["ok": ["claude", "claude"]], ["ok": ["Claude"]], ["ok": ["a b"]],
            ["ok": (0..<9).map { "e\($0)" }],
            ["ok": [String(repeating: "x", count: 33)]],
            [String(repeating: "x", count: 33): ["claude"]],
        ] as [[String: [String]]])
    func aTaskThatIsNotShapedRightIsRefused(tasks: [String: [String]]) {
        #expect(throws: ToolError.self) {
            try ConfigValidator.validate(Config(tasks: tasks))
        }
    }

    @Test func aTaskMayListAnEngineNameTheTableDoesNotHold() throws {
        // The shape is checked here; the engine names are checked where a task is set.
        try ConfigValidator.validate(Config(tasks: ["ok": ["fakea", "claude"]]))
    }

    @Test func theNumberOfTasksIsBounded() throws {
        var tasks: [String: [String]] = [:]
        for i in 0..<ConfigValidator.maxTasks { tasks["t\(i)"] = ["claude"] }
        try ConfigValidator.validate(Config(tasks: tasks))
        tasks["over"] = ["claude"]
        #expect(throws: ToolError.self) { try ConfigValidator.validate(Config(tasks: tasks)) }
    }

    @Test func theBoundsAreExactly32TasksAnd8EnginesPerTask() throws {
        #expect(ConfigValidator.maxTasks == 32 && ConfigValidator.maxEnginesPerTask == 8)
        // One step before, at and past each bound.
        for (count, ok) in [(31, true), (32, true), (33, false)] {
            let tasks = Dictionary(uniqueKeysWithValues: (0..<count).map { ("t\($0)", ["claude"]) })
            if ok {
                try ConfigValidator.validate(Config(tasks: tasks))
            } else {
                #expect(throws: ToolError.self) {
                    try ConfigValidator.validate(Config(tasks: tasks))
                }
            }
        }
        for (count, ok) in [(7, true), (8, true), (9, false)] {
            let tasks = ["ok": (0..<count).map { "e\($0)" }]
            if ok {
                try ConfigValidator.validate(Config(tasks: tasks))
            } else {
                #expect(throws: ToolError.self) {
                    try ConfigValidator.validate(Config(tasks: tasks))
                }
            }
        }
    }

    @Test func aHugeTaskListIsRefusedWithoutWork() {
        var tasks: [String: [String]] = [:]
        for i in 0..<40_000 { tasks["t\(i)"] = ["claude"] }
        let started = Date()
        #expect(throws: ToolError.self) { try ConfigValidator.validate(Config(tasks: tasks)) }
        #expect(Date().timeIntervalSince(started) < 2)
        let wide = ["ok": (0..<40_000).map { "e\($0)" }]
        #expect(throws: ToolError.self) { try ConfigValidator.validate(Config(tasks: wide)) }
    }

    @Test func oneLoginAccountPerEngineIsAllowedAndOnlyClaudeCountsTowardTheLimit() throws {
        var other = Account(label: "codex-a", kind: Kind.login, role: Role.pool)
        other.engine = "codex"
        let claude = Account(label: "main", kind: Kind.login, role: Role.pool)
        try ConfigValidator.validate(Config(accounts: [claude, other]))
        var second = Account(label: "second", kind: Kind.login, role: Role.pool)
        second.engine = "claude"
        #expect(throws: ToolError.self) {
            try ConfigValidator.validate(Config(accounts: [claude, second]))
        }
    }

    @Test func anEngineNameThatIsNotShapedRightIsRefused() {
        var account = Account(label: "a", kind: Kind.login, role: Role.pool)
        account.engine = "Co dex"
        #expect(throws: ToolError.self) {
            try ConfigValidator.validate(Config(accounts: [account]))
        }
    }

    @Test func claudeOnlyKeepsClaudesAccountsAndEnabledEnginesCountsAccounts() {
        var other = Account(label: "codex-a", kind: Kind.login, role: Role.pool)
        other.engine = "codex"
        let claude = Account(label: "main", kind: Kind.token, role: Role.pool)
        let config = Config(accounts: [claude, other])
        #expect(config.claudeOnly.accounts.map(\.label) == ["main"])
        #expect(config.enabledEngines == ["claude", "codex"])
        #expect(config.hasOtherEngine)
        #expect(!Config(accounts: [claude]).hasOtherEngine)
    }
}
