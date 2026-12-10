import Foundation
import Testing

@testable import Core

/// `config set menu.showFable`, and what `config show` prints for it.
@Suite struct MenuShowFableCLITests {
    func setUp() throws -> CLIHome {
        let cli = try CLIHome()
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(
            accounts: [
                Account(
                    label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com")
            ])
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        return cli
    }

    func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    func saved(_ cli: CLIHome) throws -> [String: Any] {
        let data = Data(cli.read("config.json").utf8)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func shown(_ cli: CLIHome) throws -> String {
        let out = try cli.run(["config", "show"])
        #expect(out.status == 0)
        return text(out.stdout)
    }

    @Test func showListsTheKeyWithItsDefault() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try shown(cli).contains("menu.showFable: false (default false)\n"))
    }

    @Test func setTrueThenFalseChangesShowAndTheFile() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let on = try cli.run(["config", "set", "menu.showFable", "true"])
        #expect(on.status == 0)
        #expect(text(on.stdout) == "menu.showFable is true.\n")
        #expect(text(on.stderr).isEmpty)
        #expect(try shown(cli).contains("menu.showFable: true (default false)\n"))
        #expect((try saved(cli)["menu"] as? [String: Any])?["showFable"] as? Bool == true)
        let off = try cli.run(["config", "set", "menu.showFable", "false"])
        #expect(off.status == 0)
        #expect(text(off.stdout) == "menu.showFable is false.\n")
        #expect(try shown(cli).contains("menu.showFable: false (default false)\n"))
    }

    @Test func settingTheSameValueTwiceSucceeds() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        for _ in 0..<2 {
            #expect(try cli.run(["config", "set", "menu.showFable", "true"]).status == 0)
        }
    }

    @Test(arguments: [
        "yes", "no", "1", "0", "True", "FALSE", "TRUE", "null", "none", "", " true", "true ",
        "on", "off", "2", "1.0", "[true]", "\"true\"",
    ])
    func badValuesAreRefusedAndNothingChanges(value: String) throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let before = cli.read("config.json")
        let out = try cli.run(["config", "set", "menu.showFable", value])
        #expect(out.status == 1, "\(value)")
        #expect(text(out.stderr).contains("menu.showFable must be true or false."), "\(value)")
        #expect(text(out.stdout).isEmpty, "\(value)")
        #expect(cli.read("config.json") == before, "\(value)")
    }

    @Test func aMissingValueIsAUsageError() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let before = cli.read("config.json")
        let out = try cli.run(["config", "set", "menu.showFable"])
        #expect(out.status == 1)
        #expect(text(out.stderr).contains("config set menu.showFable true|false"))
        #expect(cli.read("config.json") == before)
    }

    @Test(arguments: [
        ["menu.showFable", "true", "extra"], ["menu.showFable", "false", "extra"],
        ["menu.showFable", "maybe", "extra"], ["menu.showFable", "true", "extra", "more"],
        ["refresh.backgroundMinutes", "5", "extra"], ["menu.showFable", "", ""],
    ])
    func anExtraArgumentAfterAGlobalSettingGetsTheUsageLine(words: [String]) throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let before = cli.read("config.json")
        let out = try cli.run(["config", "set"] + words)
        #expect(out.status == 1, "\(words)")
        #expect(text(out.stderr).contains("Usage: config set <label>"), "\(words)")
        #expect(text(out.stderr).contains("config set menu.showFable true|false"), "\(words)")
        #expect(!text(out.stderr).contains("No account is labelled"), "\(words)")
        #expect(text(out.stdout).isEmpty, "\(words)")
        #expect(cli.read("config.json") == before, "\(words)")
    }

    @Test func theAccountFormsKeepTheirAnswersAfterTheUsageCheck() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let missing = try cli.run(["config", "set", "nobody", "ends", "none"])
        #expect(missing.status == 1)
        #expect(text(missing.stderr).contains("No account is labelled 'nobody'."))
        let extra = try cli.run(["config", "set", "main", "ends", "none", "extra"])
        #expect(extra.status == 1)
        #expect(text(extra.stderr).contains("Usage: config set <label>"))
        #expect(try cli.run(["config", "set", "main", "ends", "none"]).status == 0)
        #expect(try cli.run(["config", "set", "refresh.backgroundMinutes", "5"]).status == 0)
        #expect(try cli.run(["config", "set", "menu.showFable", "true"]).status == 0)
    }

    @Test func aMisspelledKeyIsRefused() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        for key in ["menu.showfable", "menu.showFables", "menu.Fable", "showFable"] {
            #expect(try cli.run(["config", "set", key, "true"]).status == 1, "\(key)")
        }
        #expect(try shown(cli).contains("menu.showFable: false (default false)\n"))
    }

    @Test func aSetKeepsEveryOtherKeyAndBacksUp() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        var before = try saved(cli)
        #expect(try cli.run(["config", "set", "menu.showFable", "true"]).status == 0)
        var after = try saved(cli)
        before.removeValue(forKey: "menu")
        after.removeValue(forKey: "menu")
        #expect(NSDictionary(dictionary: before).isEqual(to: after))
        let folder = cli.dataRoot.appendingPathComponent("backups").path
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: folder))?.count ?? 0) == 1)
    }

    @Test func anOldConfigWithoutTheKeyShowsFalseAndTakesASet() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        try NoFollowWriter(root: cli.dataRoot).put(
            Data("{\"schemaVersion\":1,\"accounts\":[]}\n".utf8), folders: [], name: "config.json")
        #expect(try shown(cli).contains("menu.showFable: false (default false)\n"))
        #expect(try cli.run(["config", "set", "menu.showFable", "true"]).status == 0)
        #expect(try shown(cli).contains("menu.showFable: true (default false)\n"))
    }

    @Test func aChatShellIsRefusedLikeEveryOtherSet() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let before = cli.read("config.json")
        let out = try cli.runOnTerminal(
            ["config", "set", "menu.showFable", "true"], env: ["CLAUDE_CODE_CHILD_SESSION": ""],
            typing: "")
        #expect(out.status == 1)
        #expect(cli.read("config.json") == before)
    }

    @Test func validateStillPassesWithEitherValue() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        for value in ["true", "false"] {
            #expect(try cli.run(["config", "set", "menu.showFable", value]).status == 0)
            #expect(try cli.run(["config", "validate"]).status == 0)
        }
    }
}
