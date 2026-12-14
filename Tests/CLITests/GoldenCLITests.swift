import Core
import Foundation
import Testing

/// The output of the commands as they are today, with times masked, so a later change that moves
/// Claude onto a provider layer can show it changed no byte. Every run is the built tool under a
/// temporary home with the fake `claude`.
@Suite struct GoldenCLITests {
    static let zone = ["TZ": "UTC"]

    func world(
        tune: (inout Config) -> Void = { _ in }, withToken: Bool = true
    ) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        let context = ToolContext(home: cli.home, ambient: [:])
        var accounts = [
            Account(
                label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                expectedPlanTier: "max_20x", accountKey: "key-main")
        ]
        if withToken {
            accounts.append(
                Account(
                    label: "pool-a", kind: Kind.token, role: Role.pool, accountKey: "key-pool-a"))
            let file = try TokenPaths.fileURL(context: context, label: "pool-a")
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            let secret = "sk-" + "ant-" + "oat01-" + String(repeating: "a1", count: 20)
            try "{\"env\":{\"\(ProtectedEnv.tokenVariable)\":\"\(secret)\"}}".write(
                to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        var config = Config(accounts: accounts)
        config.fable.probe = false
        tune(&config)
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        return cli
    }

    func masked(_ cli: CLIHome, _ text: String) -> String { Golden.mask(text, home: cli.home) }

    func file(_ cli: CLIHome, _ relative: String) -> String {
        let text = cli.read(relative)
        return text.isEmpty ? "<absent or empty>\n" : masked(cli, text)
    }

    func run(_ cli: CLIHome, _ args: [String]) throws -> Support.Output {
        try cli.run(args, env: Self.zone)
    }

    // MARK: The fake is the one that runs

    @Test func theRunnerResolvesTheFakeUnderTheTemporaryHome() throws {
        let cli = try world()
        defer { cli.cleanup() }
        let out = try run(cli, ["doctor"])
        let text = String(decoding: out.stdout, as: UTF8.self)
        #expect(text.contains("claude: ~/.local/bin/claude") || text.contains(cli.fakePath.path))
        #expect(cli.fakeRecord("args.log").contains("--version"))
        #expect(FileManager.default.isExecutableFile(atPath: cli.fakePath.path))
        #expect(cli.fakePath.path.hasPrefix(cli.home.path))
    }

    // MARK: status

    @Test func statusJsonWithoutCachedAndWithIt() throws {
        let cli = try world()
        defer { cli.cleanup() }
        let none = try run(cli, ["status", "--json", "--cached"])
        Golden.check("status-json-cached-no-readings", Golden.transcript(none, home: cli.home))
        let live = try run(cli, ["status", "--json"])
        Golden.check("status-json-live", Golden.transcript(live, home: cli.home))
        _ = try run(cli, ["refresh"])
        let cached = try run(cli, ["status", "--json", "--cached"])
        Golden.check("status-json-cached", Golden.transcript(cached, home: cli.home))
        let table = try run(cli, ["status", "--cached"])
        Golden.check("status-table-cached", Golden.transcript(table, home: cli.home))
    }

    @Test func theNextBlockOfTheStatusDocument() throws {
        let cli = try world()
        defer { cli.cleanup() }
        _ = try run(cli, ["refresh"])
        let out = try run(cli, ["status", "--json", "--cached"])
        let document = try #require(
            JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
        let next = try #require(document["next"])
        let data = try JSONSerialization.data(
            withJSONObject: next, options: [.prettyPrinted, .sortedKeys])
        Golden.check("next", masked(cli, String(decoding: data, as: UTF8.self)) + "\n")
    }

    // MARK: pick

    @Test func pickTypedLauncherDryRunAndPlain() throws {
        let cli = try world()
        defer { cli.cleanup() }
        let dry = try run(cli, ["pick", "--dry-run", "--json"])
        Golden.check("pick-dry-run-json", Golden.transcript(dry, home: cli.home))
        let typed = try run(cli, ["pick", "--json"])
        Golden.check("pick-typed-json", Golden.transcript(typed, home: cli.home))
        let launcher = try run(cli, ["pick", "--caller", "launcher", "--json"])
        Golden.check("pick-launcher-json", Golden.transcript(launcher, home: cli.home))
        let plain = try run(cli, ["pick"])
        Golden.check("pick-plain", Golden.transcript(plain, home: cli.home))
        Golden.check("pick-picks-log", file(cli, "state/picks.log"))
    }

    @Test func pickWithNoRoomExitsTwo() throws {
        let cli = try world(tune: { $0.picker.limitedAtPercent = 40 })
        defer { cli.cleanup() }
        let json = try run(cli, ["pick", "--json"])
        #expect(json.status == 2)
        Golden.check("pick-exit-2-json", Golden.transcript(json, home: cli.home))
        let plain = try run(cli, ["pick"])
        #expect(plain.status == 2)
        Golden.check("pick-exit-2-plain", Golden.transcript(plain, home: cli.home))
    }

    // MARK: doctor

    @Test func doctor() throws {
        let cli = try world()
        defer { cli.cleanup() }
        let out = try run(cli, ["doctor"])
        Golden.check("doctor", Golden.transcript(out, home: cli.home))
    }

    // MARK: refresh

    @Test func refreshOutputAndTheBytesItWrites() throws {
        let cli = try world()
        defer { cli.cleanup() }
        let out = try run(cli, ["refresh"])
        Golden.check("refresh-stdout", Golden.transcript(out, home: cli.home))
        Golden.check("refresh-reading-main", file(cli, "state/readings/main.json"))
        Golden.check("refresh-reading-pool-a", file(cli, "state/readings/pool-a.json"))
        Golden.check("refresh-config-json", file(cli, "config.json"))
        Golden.check("refresh-events", file(cli, "state/events.jsonl"))
        Golden.check("refresh-picks-log", file(cli, "state/picks.log"))
        // The two accounts probe at the same time, so the lines are sorted.
        let calls = cli.fakeRecord("args.log").split(separator: "\n").map(String.init).sorted()
        Golden.check("refresh-probe-argv", masked(cli, calls.joined(separator: "\n") + "\n"))
        let again = try run(cli, ["refresh"])
        Golden.check("refresh-again-stdout", Golden.transcript(again, home: cli.home))
    }

    // MARK: run

    @Test func runArgvAndEnvironmentNames() throws {
        let cli = try world()
        defer { cli.cleanup() }
        try cli.fake("default.exit", "0")
        // A reader saves the verdict that `run` relies on.
        _ = try HookRecord(context: ToolContext(home: cli.home, ambient: [:])).readSettings()
        let printed = try run(cli, ["run", "--print-command", "main", "--", "--model", "sonnet"])
        Golden.check("run-print-command", Golden.transcript(printed, home: cli.home))
        let ran = try run(cli, ["run", "main", "--", "--model", "sonnet"])
        Golden.check("run-stdout", Golden.transcript(ran, home: cli.home))
        let argv = cli.fakeRecord("args.log").split(separator: "\n").map(String.init)
        Golden.check("run-argv-log", masked(cli, argv.joined(separator: "\n") + "\n"))
        Golden.check("run-env-names", cli.fakeRecord("env-names.txt"))
        Golden.check("run-config-dir", masked(cli, cli.fakeRecord("config-dir.txt")))
        let token = try run(cli, ["run", "pool-a", "--", "--model", "sonnet"])
        Golden.check("run-token-stdout", Golden.transcript(token, home: cli.home))
        Golden.check("run-token-env-names", cli.fakeRecord("env-names.txt"))
        Golden.check("run-token-argv-last", masked(cli, cli.fakeRecord("args.log")))
    }
}
