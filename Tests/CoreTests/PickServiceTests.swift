import Foundation
import Testing

@testable import Core

@Suite struct PickServiceTests {
    func login(role: String = Role.pool) -> Account {
        Account(
            label: "main", kind: Kind.login, role: role, email: "main@example.com",
            expectedPlanTier: "max_20x")
    }

    func token(_ label: String) -> Account {
        Account(label: label, kind: Kind.token, role: Role.pool)
    }

    /// A home with the fake claude, a saved config, a hook record and a probe that reads 45.6
    /// percent of the week.
    func setUp(
        _ accounts: [Account], ambient: [String: String] = [:], hookRecord: Bool = true,
        tune: (inout Config) -> Void = { _ in }
    ) throws -> (TestHome, PickService) {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_in")
        try t.fakeProbe("ok.jsonl")
        var config = Config(accounts: accounts)
        config.fable.probe = false
        tune(&config)
        let context = t.context(ambient: ambient)
        try ConfigStore(context: context).save(config)
        if hookRecord { try HookRecord(context: context).record(.empty) }
        return (t, PickService(context: context))
    }

    func launchFiles(_ t: TestHome) -> [URL] {
        let root = LaunchFiles.rootURL(context: t.context)
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        else { return [] }
        return walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "json" }
    }

    func mode(_ url: URL) -> Int {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    func json(_ url: URL) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    // MARK: Recipes

    @Test func aLoginPickWritesALaunchFileAndALease() throws {
        let (t, service) = try setUp([login()])
        let result = try service.pick(PickRequest())
        #expect(result.label == "main")
        #expect(result.env == [:])
        let path = try #require(result.args).last ?? ""
        #expect(result.args?.first == "--settings")
        #expect(result.launchPrefix == "")
        #expect(result.launchArgs == "--settings '\(path)'")
        #expect(result.unsetEnv == nil)
        #expect(!result.backgroundOnly)
        #expect(result.candidates.map(\.label) == ["main"])
        #expect(mode(URL(fileURLWithPath: path)) == 0o600)
        let env = try #require(json(URL(fileURLWithPath: path))["env"] as? [String: String])
        #expect(env == ["AGENT_BALANCER_ACCOUNT": "main"])
        #expect(path.hasPrefix(LaunchFiles.rootURL(context: t.context).path + "/main/l-"))
        let leases = t.context.dataRoot.appendingPathComponent("state/leases.json")
        #expect(mode(leases) == 0o600)
        let log = try String(
            contentsOf: t.context.dataRoot.appendingPathComponent("state/picks.log"),
            encoding: .utf8)
        #expect(log.contains(" default main l-"))
    }

    @Test func aTokenPickCopiesTheTokenOnlyIntoItsLaunchFile() throws {
        let (t, service) = try setUp([token("pool-a")])
        let secret = Canaries.oauth()
        let tokenFile = try t.makeTokenFile(label: "pool-a", secret: secret)
        let result = try service.pick(PickRequest(model: "sonnet"))
        #expect(result.label == "pool-a")
        let path = URL(fileURLWithPath: try #require(result.args).last ?? "")
        let env = try #require(json(path)["env"] as? [String: String])
        #expect(env[ProtectedEnv.tokenVariable] == secret)
        #expect(env[LaunchFiles.accountVariable] == "pool-a")
        #expect(mode(path) == 0o600)

        let answer = String(
            decoding: try PickResult.encoder().encode(result), as: UTF8.self)
        #expect(!answer.contains(secret))
        #expect(!answer.contains(ProtectedEnv.tokenVariable))
        let text = t.allText(skipping: tokenFile).replacingOccurrences(
            of: try String(contentsOf: path, encoding: .utf8), with: "")
        #expect(!text.contains(secret))
        // The probe child got the token only as the path of the token file.
        #expect(!t.fakeRecord("env-names.txt").contains(ProtectedEnv.tokenVariable))
        #expect(!t.fakeRecord("args.log").contains(secret))
    }

    @Test func aLauncherPickFillsUnsetEnvAndNoTypedStrings() throws {
        let (t, service) = try setUp([login()], ambient: [ProtectedEnv.configDirVariable: "/x"])
        let result = try service.pick(PickRequest(caller: .launcher))
        #expect(result.label == "main")
        #expect(result.launchPrefix == nil)
        #expect(result.launchArgs == nil)
        #expect(result.unsetEnv == Recipe.unsetNames)
        #expect(result.unsetEnv?.contains("CLAUDE_CONFIG_DIR") == true)
        #expect(result.args?.count == 2)
        #expect(!result.backgroundOnly)
        withExtendedLifetime(t) {}
    }

    /// The docs say a dry run carries no recipe at all, for either caller.
    @Test(arguments: [PickCaller.typed, PickCaller.launcher])
    func aDryRunPickCarriesNoRecipeFieldForEitherCaller(caller: PickCaller) throws {
        let (t, service) = try setUp([login()])
        let result = try service.pick(PickRequest(caller: caller, dryRun: true))
        #expect(result.label == "main")
        #expect(result.dryRun)
        #expect(result.env == nil)
        #expect(result.args == nil)
        #expect(result.launchPrefix == nil)
        #expect(result.launchArgs == nil)
        #expect(result.unsetEnv == nil)
        withExtendedLifetime(t) {}
    }

    @Test func theCallersSettingsAreMergedAfterTheAllowlist() throws {
        let (t, service) = try setUp([login()]) { $0.launch.envNames = ["MY_FLAG"] }
        let result = try service.pick(PickRequest(settings: "{\"env\":{\"MY_FLAG\":\"1\"}}"))
        let path = URL(fileURLWithPath: try #require(result.args).last ?? "")
        let env = try #require(json(path)["env"] as? [String: String])
        #expect(env == ["AGENT_BALANCER_ACCOUNT": "main", "MY_FLAG": "1"])
        withExtendedLifetime(t) {}
    }

    @Test func refusedSettingsExitOneAndWriteNothing() throws {
        let (t, service) = try setUp([login()])
        let secret = Canaries.oauth()
        for bad in [
            "{\"hooks\":{}}", "{\"env\":{\"MY_FLAG\":\"\(secret)\"}}", "[]",
            "{\"env\":{\"PATH\":\"/x\"}}",
        ] {
            do {
                _ = try service.pick(PickRequest(settings: bad))
                Issue.record("expected a refusal for \(bad)")
            } catch let e as ToolError {
                #expect(!e.message.contains(secret))
            }
        }
        #expect(launchFiles(t).isEmpty)
        let root = t.context.dataRoot
        #expect(
            !FileManager.default.fileExists(
                atPath: root.appendingPathComponent("state/leases.json").path))
        #expect(
            !FileManager.default.fileExists(
                atPath: root.appendingPathComponent("state/picks.log").path))
        #expect(t.fakeRecord("args.log").isEmpty)
    }

    @Test func badFlagsExitOne() throws {
        let (t, service) = try setUp([login()])
        #expect(throws: ToolError.self) { try service.pick(PickRequest(model: "a b")) }
        #expect(throws: ToolError.self) { try service.pick(PickRequest(exclude: ["../x"])) }
        withExtendedLifetime(t) {}
    }

    // MARK: Ambient rule

    @Test func anAmbientConfigDirSkipsLoginAndTokenForATypedCaller() throws {
        let (t, service) = try setUp(
            [login(), token("pool-a")], ambient: [ProtectedEnv.configDirVariable: "/x"])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(result.env == nil && result.args == nil && result.launchArgs == nil)
        #expect(result.candidates.allSatisfy { $0.reason == "ambient CLAUDE_CONFIG_DIR set" })
        #expect(launchFiles(t).isEmpty)
        #expect(t.fakeRecord("args.log").isEmpty)
    }

    @Test func anUnreadableLeaseFileFailsThePickInsteadOfReadingAsNoLeases() throws {
        let (t, service) = try setUp([login()])
        let leases = t.context.dataRoot.appendingPathComponent("state/leases.json")
        try FileManager.default.createDirectory(
            at: leases.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "not json".write(to: leases, atomically: true, encoding: .utf8)
        #expect(throws: ToolError.self) { try service.pick(PickRequest()) }
        #expect(try String(contentsOf: leases, encoding: .utf8) == "not json")
    }

    @Test func anAmbientProviderVariableCountsAsAnAmbientKey() throws {
        for name in ["CLAUDE_CODE_USE_FOUNDRY", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_OAUTH_REFRESH"] {
            #expect(PickService.AmbientState([name: "x"]).key, "\(name)")
        }
        #expect(!PickService.AmbientState(["PATH": "/bin"]).key)
    }

    @Test func aLauncherUnsetsEveryProtectedNameTheCallerHolds() {
        let names = Recipe.unsetNames(
            env: [:], ambient: ["CLAUDE_CODE_USE_FOUNDRY": "1", "ANTHROPIC_CUSTOM_HEADERS": "x"])
        #expect(names.contains("ANTHROPIC_CUSTOM_HEADERS"))
        #expect(names.contains("CLAUDE_CODE_USE_FOUNDRY"))
        #expect(names.contains("CLAUDE_CODE_SIMPLE"))
        #expect(
            !Recipe.unsetNames(env: [ProtectedEnv.configDirVariable: "/x"])
                .contains(ProtectedEnv.configDirVariable))
    }

    /// Another engine's home variable could point the child elsewhere, so a launcher removes it;
    /// other vendors' keys serve the person's own tools inside Claude, so it never removes them.
    @Test func aLauncherRecipeOfClaudeUnsetsAnAmbientCodexHomeAndNeverTheFiveKeys() throws {
        var ambient = ["CODEX_HOME": "/elsewhere"]
        for name in ChildEnvironmentTests.fiveKeys { ambient[name] = "planted" }
        let (t, service) = try setUp([login()], ambient: ambient)
        for request in [
            PickRequest(caller: .launcher), PickRequest(caller: .launcher, engine: Engine.claude),
        ] {
            let result = try service.pick(request)
            #expect(result.label == "main")
            let unset = try #require(result.unsetEnv)
            #expect(
                unset == ProtectedEnv.baselineUnset + ["CODEX_HOME"]
                    + ChildEnvironmentTests.namedClaudeNames, "\(unset)")
            for name in ChildEnvironmentTests.fiveKeys {
                #expect(!unset.contains(name), "\(name)")
            }
        }
        withExtendedLifetime(t) {}
    }

    /// An MCP pick runs in the server's environment, which its client may have stripped, so a
    /// launcher's list names every home variable and every listed credential and sign-in name a
    /// Claude child loses, whatever that holds.
    @Test func aLauncherRecipeOfClaudeNamesEveryOtherHomeWithNothingInherited() throws {
        let (t, service) = try setUp([login()], ambient: [:])
        for request in [
            PickRequest(caller: .launcher), PickRequest(caller: .launcher, engine: Engine.claude),
        ] {
            let result = try service.pick(request)
            #expect(result.label == "main")
            let unset = try #require(result.unsetEnv)
            #expect(
                unset == ProtectedEnv.baselineUnset + ["CODEX_HOME"]
                    + ChildEnvironmentTests.namedClaudeNames, "\(unset)")
            for name in ChildEnvironment.strippedNames(for: EngineTable.claude)
                + ChildEnvironmentTests.namedClaudeNames
            {
                #expect(unset.contains(name), "\(name)")
            }
        }
        withExtendedLifetime(t) {}
    }

    // MARK: The editor's file checkpoint switch

    static let checkpointName = "CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING"

    /// Names of the same family, two of them one step away from the kept one.
    static let droppedCodeNames = [
        "CLAUDE_CODE_ANY_OTHER", "CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTIN",
        "CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING_DIR", "CLAUDE_CODE_ENABLE_SDK_FILE_OTHER",
        "CLAUDE_CODE_ENTRYPOINT",
    ]

    /// The editor turns file checkpoints on with this one name, so a launcher's child keeps it
    /// for an account of any kind, and every other name of the family still goes.
    @Test(arguments: [Kind.login, Kind.token, Kind.folder])
    func aLauncherPickKeepsTheCheckpointSwitchAndDropsEveryOtherCodeName(kind: String) throws {
        var ambient = [Self.checkpointName: "true"]
        for name in Self.droppedCodeNames + ["CLAUDE_CODE_SESSION_ACCESS_TOKEN"] {
            ambient[name] = "x"
        }
        let home: TestHome
        let result: PickResult
        if kind == Kind.folder {
            let folders = FolderAccountsTests()
            let (t, context) = try folders.setUp(ambient: ambient)
            _ = try folders.link(context)
            home = t
            result = try folders.pick(context, PickRequest(caller: .launcher))
        } else {
            let (t, service) = try setUp(
                [kind == Kind.token ? token("pool-a") : login()], ambient: ambient)
            if kind == Kind.token {
                _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
            }
            home = t
            result = try service.pick(PickRequest(caller: .launcher))
        }
        defer { withExtendedLifetime(home) {} }
        #expect(result.label != nil)
        let env = try #require(result.env)
        #expect((env[ProtectedEnv.configDirVariable] != nil) == (kind == Kind.folder))
        #expect(env[Self.checkpointName] == nil)
        // The fixed list comes first, then the held names it does not hold, in name order.
        let unset = try #require(result.unsetEnv)
        #expect(!unset.contains(Self.checkpointName))
        #expect(
            unset == Recipe.unsetNames.filter { env[$0] == nil } + Self.droppedCodeNames.sorted(),
            "\(unset)")
    }

    /// The fixed list never held the switch, so keeping it takes no name off that list, with
    /// either position of the table's switch and whatever value the environment gives it.
    @Test func theCheckpointSwitchChangesNoFixedList() {
        #expect(
            Recipe.unsetNames == ProtectedEnv.baselineUnset + ["CODEX_HOME"]
                + ChildEnvironmentTests.namedClaudeNames)
        for stripAll in [false, true] {
            let fixed = Recipe.unsetNames(env: [:], stripAll: stripAll)
            #expect(!fixed.contains(Self.checkpointName))
            for value in ["true", "0", ""] {
                let held = Recipe.unsetNames(
                    env: [:], ambient: [Self.checkpointName: value], stripAll: stripAll)
                #expect(held == fixed, "\(value)")
            }
        }
    }

    /// Only a launcher's child keeps the switch: a session `run` starts, a sign-in and a probe
    /// lose it with the rest of the family.
    @Test func runTheSignInsAndTheProbesStillDropTheCheckpointSwitch() throws {
        let t = try TestHome()
        try t.installFake()
        var ambient = ["HOME": t.home.path, "PATH": "/usr/bin:/bin", "USER": "me", "TERM": "xterm"]
        for name in Self.droppedCodeNames + [Self.checkpointName] { ambient[name] = "true" }
        let context = t.context(ambient: ambient)
        let runner = ClaudeRunner(context: context)
        let folder = t.home.appendingPathComponent("acct/.claude")
        let children: [(String, () throws -> Void)] = [
            ("run", { _ = try runner.launchAttached(arguments: ["--version"]) }),
            (
                "folder sign-in",
                {
                    _ = try runner.launchAttached(
                        arguments: EngineTable.ClaudeCommands.authLogin, configDir: folder)
                }
            ),
            (
                "token sign-in",
                { _ = try runner.runSetupToken(timeout: 60, rawOutput: { _ in }) }
            ),
            ("probe", { _ = try runner.run(arguments: ["--version"]) }),
            (
                "probe with proxies",
                { _ = try runner.run(arguments: ["--version"], passProxyEnv: true) }
            ),
        ]
        for (child, start) in children {
            try t.fake("env-names.txt", "")
            try start()
            let seen = t.fakeLines("env-names.txt")
            #expect(seen.contains("USER"), "\(child)")
            #expect(!seen.contains { $0.hasPrefix(ProtectedEnv.codePrefix) }, "\(child): \(seen)")
        }
        for spec in EngineTable.specs {
            let person = ChildEnvironment.person(spec: spec, context: context, configDir: nil)
            let probe = ChildEnvironment.probe(
                spec: spec, context: context, programFolder: folder, configDir: nil,
                passProxyEnv: true)
            #expect(person[Self.checkpointName] == nil && person["USER"] != nil, "\(spec.engine)")
            #expect(probe[Self.checkpointName] == nil && probe["USER"] != nil, "\(spec.engine)")
        }
    }

    /// A caller's settings and the launch file's list of names still refuse the switch, and it
    /// stays out of every list that lets a name of the family pass.
    @Test func noSettingsOrLaunchFileMayCarryTheCheckpointSwitch() throws {
        let name = Self.checkpointName
        let refusal = CallerSettingsTests().refusal("{\"env\":{\"\(name)\":\"true\"}}")
        #expect(refusal?.contains("'\(name)' is never allowed") == true)
        var config = Config(accounts: [login()])
        config.launch.envNames = [name]
        #expect(
            ConfigTests().message(config)
                == "launch.envNames holds a name that is never allowed.")
        #expect(ProtectedEnv.isProtected(name))
        #expect(!ProtectedEnv.hooksStayOnNames.contains(name))
        #expect(!ChildEnvironment.launchPassCodeNames.contains(name))
    }

    // MARK: The editor's entry point

    static let entryPointName = "CLAUDE_CODE_ENTRYPOINT"
    static let editorValue = "claude-vscode"

    /// Values other programs give the name, and values one step away from the editor's.
    static let otherEntryPoints = [
        "cli", "sdk-cli", "sdk-ts", "sdk-py", "mcp", "remote", "claude-desktop", "true", "",
        "Claude-VSCode", "claude-vscod", "claude-vscode-2", "claude-vscode ", " claude-vscode",
        "claude-vscode\n", "claude_vscode",
    ]

    /// Claude Code records a chat without the editor's value as one a script started, so a
    /// launcher's child keeps that value for an account of any kind. Another value still goes, and
    /// so does every other name of the family.
    @Test(arguments: [Kind.login, Kind.token, Kind.folder])
    func aLauncherPickKeepsTheEntryPointOnlyWithTheEditorsValue(kind: String) throws {
        let others =
            Self.droppedCodeNames.filter { $0 != Self.entryPointName }
            + ["CLAUDE_CODE_ENTRYPOIN", "CLAUDE_CODE_ENTRYPOINT_2"]
        for value in [Self.editorValue, "cli"] {
            var ambient = [Self.entryPointName: value, Self.checkpointName: "true"]
            for name in others + ["CLAUDE_CODE_SESSION_ACCESS_TOKEN"] {
                ambient[name] = Self.editorValue
            }
            let home: TestHome
            let result: PickResult
            if kind == Kind.folder {
                let folders = FolderAccountsTests()
                let (t, context) = try folders.setUp(ambient: ambient)
                _ = try folders.link(context)
                home = t
                result = try folders.pick(context, PickRequest(caller: .launcher))
            } else {
                let (t, service) = try setUp(
                    [kind == Kind.token ? token("pool-a") : login()], ambient: ambient)
                if kind == Kind.token {
                    _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
                }
                home = t
                result = try service.pick(PickRequest(caller: .launcher))
            }
            defer { withExtendedLifetime(home) {} }
            let env = try #require(result.env)
            #expect((env[ProtectedEnv.configDirVariable] != nil) == (kind == Kind.folder))
            #expect(env[Self.entryPointName] == nil)
            let listed = value == Self.editorValue ? others : others + [Self.entryPointName]
            let unset = try #require(result.unsetEnv)
            #expect(
                unset == Recipe.unsetNames.filter { env[$0] == nil } + listed.sorted(),
                "\(value): \(unset)")
        }
    }

    /// Only the exact value keeps the name. The fixed list never holds it, with either position of
    /// the table's switch.
    @Test func everyOtherEntryPointIsStillListed() {
        for stripAll in [false, true] {
            let fixed = Recipe.unsetNames(env: [:], stripAll: stripAll)
            #expect(!fixed.contains(Self.entryPointName))
            func held(_ value: String) -> [String] {
                Recipe.unsetNames(
                    env: [:], ambient: [Self.entryPointName: value], stripAll: stripAll)
            }
            #expect(held(Self.editorValue) == fixed)
            for value in Self.otherEntryPoints {
                #expect(held(value) == fixed + [Self.entryPointName], "'\(value)'")
            }
        }
    }

    /// Only a launcher's child keeps the editor's value: a session `run` starts, a sign-in and a
    /// probe lose the name.
    @Test func runTheSignInsAndTheProbesStillDropTheEditorsEntryPoint() throws {
        let t = try TestHome()
        try t.installFake()
        let context = t.context(ambient: [
            "HOME": t.home.path, "PATH": "/usr/bin:/bin", "USER": "me", "TERM": "xterm",
            Self.entryPointName: Self.editorValue,
        ])
        let runner = ClaudeRunner(context: context)
        let folder = t.home.appendingPathComponent("acct/.claude")
        let children: [(String, () throws -> Void)] = [
            ("run", { _ = try runner.launchAttached(arguments: ["--version"]) }),
            (
                "folder sign-in",
                {
                    _ = try runner.launchAttached(
                        arguments: EngineTable.ClaudeCommands.authLogin, configDir: folder)
                }
            ),
            ("token sign-in", { _ = try runner.runSetupToken(timeout: 60, rawOutput: { _ in }) }),
            ("probe", { _ = try runner.run(arguments: ["--version"]) }),
        ]
        for (child, start) in children {
            try t.fake("env-names.txt", "")
            try start()
            let seen = t.fakeLines("env-names.txt")
            #expect(seen.contains("USER"), "\(child)")
            #expect(!seen.contains(Self.entryPointName), "\(child)")
        }
        for spec in EngineTable.specs {
            let person = ChildEnvironment.person(spec: spec, context: context, configDir: nil)
            let probe = ChildEnvironment.probe(
                spec: spec, context: context, programFolder: folder, configDir: nil,
                passProxyEnv: true)
            #expect(person[Self.entryPointName] == nil && person["USER"] != nil, "\(spec.engine)")
            #expect(probe[Self.entryPointName] == nil && probe["USER"] != nil, "\(spec.engine)")
        }
    }

    /// A caller's settings and the launch file's list of names refuse the name with the editor's
    /// value too.
    @Test func noSettingsOrLaunchFileMayCarryTheEntryPoint() throws {
        let name = Self.entryPointName
        let refusal = CallerSettingsTests().refusal(
            "{\"env\":{\"\(name)\":\"\(Self.editorValue)\"}}")
        #expect(refusal?.contains("'\(name)' is never allowed") == true)
        var config = Config(accounts: [login()])
        config.launch.envNames = [name]
        #expect(
            ConfigTests().message(config)
                == "launch.envNames holds a name that is never allowed.")
        #expect(ProtectedEnv.isProtected(name))
        #expect(!ChildEnvironment.launchPassCodeNames.contains(name))
    }

    /// The rows of the environment case table (docs/ARCHITECTURE.md section 4A.3).
    static let keyRows: [[String: String]] = [
        [ProtectedEnv.tokenVariable: "x"], ["ANTHROPIC_API_KEY": "x"],
        ["ANTHROPIC_AUTH_TOKEN": "x"],
        [ProtectedEnv.tokenVariable: "x", "ANTHROPIC_AUTH_TOKEN": "x"],
    ]

    @Test(arguments: PickServiceTests.keyRows)
    func anInheritedKeyMakesEveryTypedPickBackgroundOnly(ambient: [String: String]) throws {
        let (t, service) = try setUp([login()], ambient: ambient)
        let typed = try service.pick(PickRequest())
        #expect(typed.label == "main")
        #expect(typed.backgroundOnly)
        #expect(typed.launchPrefix == "")
        let launcher = try service.pick(PickRequest(caller: .launcher))
        #expect(launcher.label == "main")
        #expect(!launcher.backgroundOnly)
        #expect(launcher.unsetEnv == Recipe.unsetNames)
        #expect(launcher.launchArgs == nil)
        withExtendedLifetime(t) {}
    }

    @Test(arguments: PickServiceTests.keyRows)
    func aKeyTogetherWithAConfigDirSkipsTypedAndNotLauncher(ambient: [String: String]) throws {
        var both = ambient
        both[ProtectedEnv.configDirVariable] = "/x"
        let (t, service) = try setUp([login()], ambient: both)
        let typed = try service.pick(PickRequest())
        #expect(typed.label == nil)
        #expect(typed.candidates.allSatisfy { $0.reason == "ambient CLAUDE_CONFIG_DIR set" })
        let launcher = try service.pick(PickRequest(caller: .launcher))
        #expect(launcher.label == "main")
        #expect(!launcher.backgroundOnly)
        #expect(launcher.unsetEnv == Recipe.unsetNames)
        withExtendedLifetime(t) {}
    }

    @Test func nothingInheritedLetsEveryKindCompete() throws {
        let (t, service) = try setUp([login(), token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let typed = try service.pick(PickRequest(dryRun: true))
        #expect(typed.candidates.allSatisfy { $0.eligible })
        #expect(!typed.backgroundOnly)
        let launcher = try service.pick(PickRequest(caller: .launcher, dryRun: true))
        #expect(launcher.candidates.allSatisfy { $0.eligible })
    }

    @Test func aLauncherInsideATokenSessionSkipsNothingAndUnsetsTheToken() throws {
        let (t, service) = try setUp(
            [login(), token("pool-a")],
            ambient: [ProtectedEnv.tokenVariable: "x", ProtectedEnv.configDirVariable: "/x"])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let result = try service.pick(PickRequest(caller: .launcher))
        #expect(result.label != nil)
        #expect(result.candidates.allSatisfy { $0.eligible })
        #expect(result.unsetEnv?.contains(ProtectedEnv.tokenVariable) == true)
        #expect(result.unsetEnv?.contains(ProtectedEnv.configDirVariable) == true)
        #expect(!result.backgroundOnly)
    }

    // MARK: Fail closed per kind

    @Test func aMissingOrChangedHookRecordFailsLoginAndTokenAccounts() throws {
        let (t, service) = try setUp([login(), token("pool-a")], hookRecord: false)
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let missing = try service.pick(PickRequest())
        #expect(missing.label == nil)
        #expect(missing.candidates.allSatisfy { $0.reason == Messages.hookRecordMissing })

        let hooks = HookRecord(context: t.context)
        try hooks.record(.empty)
        let claude = t.home.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try "{\"disableAllHooks\":true}".write(
            to: claude.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let changed = try service.pick(PickRequest())
        #expect(changed.label == nil)
        let off = Messages.hooksOff(
            HooksOff(flag: true, envNames: []), file: "~/.claude/settings.json")
        #expect(changed.candidates.allSatisfy { $0.reason == off })
    }

    @Test(arguments: [
        "\"apiKeyHelper\":\"/bin/helper PLANTED\"",
        "\"env\":{\"ANTHROPIC_API_KEY\":\"PLANTED\"}",
        "\"env\":{\"ANTHROPIC_AUTH_TOKEN\":\"PLANTED\"}",
        "\"env\":{\"\(ProtectedEnv.tokenVariable)\":\"PLANTED\"}",
    ])
    func keyNamesInSettingsSkipEveryAccountKind(member: String) throws {
        let (t, service) = try setUp([login(), token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let planted = Canaries.apiKey()
        let claude = t.home.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try "{\(member.replacingOccurrences(of: "PLANTED", with: planted))}".write(
            to: claude.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        let reasons = Dictionary(
            uniqueKeysWithValues: result.candidates.map { ($0.label, $0.reason) })
        #expect(reasons["pool-a"] == "settings carry an API key or key helper")
        #expect(reasons["main"] == "settings carry an API key or key helper")
        let answer = String(decoding: try PickResult.encoder().encode(result), as: UTF8.self)
        #expect(!answer.contains(planted))
        let written = try launchFiles(t).map { try String(contentsOf: $0, encoding: .utf8) }
        #expect(written.allSatisfy { !$0.contains(planted) })
        let log = try String(
            contentsOf: t.context.dataRoot.appendingPathComponent("state/picks.log"),
            encoding: .utf8)
        #expect(!log.contains(planted))
        #expect(!t.fakeRecord("args.log").contains(planted))
        let state = t.allText().replacingOccurrences(
            of: try String(contentsOf: claude.appendingPathComponent("settings.json")),
            with: "")
        #expect(!state.contains(planted))
    }

    func writeDefaultSettings(_ t: TestHome, _ body: String) throws {
        let claude = t.home.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try body.write(
            to: claude.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
    }

    @Test(arguments: [
        "ANTHROPIC_BASE_URL", "ANTHROPIC_PROFILE", "ANTHROPIC_CONFIG_DIR",
        "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_OAUTH_REFRESH_TOKEN",
        "CLAUDE_CODE_API_KEY_FILE_DESCRIPTOR", "CLAUDE_SECURESTORAGE_CONFIG_DIR",
        "CLAUDE_SESSION_INGRESS_TOKEN_FILE", "CLAUDE_CONFIG_DIR",
        "CLAUDE_CODE_OAUTH_" + String(repeating: "X", count: 50),
    ])
    func aCredentialNameInSettingsEnvSkipsLoginAndTokenAccounts(name: String) throws {
        let (t, service) = try setUp([login(), token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try writeDefaultSettings(t, "{\"env\":{\"\(name)\":\"v\"}}")
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        let reasons = Dictionary(
            uniqueKeysWithValues: result.candidates.map { ($0.label, $0.reason) })
        #expect(reasons["main"] == "settings carry an API key or key helper", "\(name)")
        #expect(reasons["pool-a"] == "settings carry an API key or key helper", "\(name)")
        #expect(launchFiles(t).isEmpty)
    }

    @Test(
        arguments: [
            "CLAUDE_CODE_SUBAGENT_MODEL", "ANTHROPIC_MODEL", "CLAUDE_CODE_MAX_OUTPUT_TOKENS",
            "CLAUDE_CODE_NEW_NAME_X",
        ] + ChildEnvironmentTests.namesThatLeaveHooksOn)
    func aHarmlessNameInSettingsEnvSkipsNoAccount(name: String) throws {
        let (t, service) = try setUp([login(), token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try writeDefaultSettings(t, "{\"env\":{\"\(name)\":\"v\"}}")
        let dry = try service.pick(PickRequest(dryRun: true))
        #expect(dry.candidates.count == 2)
        #expect(dry.candidates.allSatisfy { $0.eligible }, "\(name)")
        let result = try service.pick(PickRequest())
        #expect(result.label != nil, "\(name)")
        #expect(!result.backgroundOnly)
    }

    /// The text of hooks switched off by `names` in the default settings `env`.
    static func hooksOff(_ names: [String]) -> String {
        Messages.hooksOff(HooksOff(flag: false, envNames: names), file: "~/.claude/settings.json")
    }

    @Test func aSettingsSourceNameInSettingsEnvSkipsEveryAccountAsHooksOff() throws {
        let (t, service) = try setUp([login(), token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try writeDefaultSettings(t, "{\"env\":{\"CLAUDE_CODE_REMOTE_SETTINGS_PATH\":\"/x\"}}")
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        let off = Self.hooksOff(["CLAUDE_CODE_REMOTE_SETTINGS_PATH"])
        #expect(result.candidates.allSatisfy { $0.reason == off })
    }

    @Test(arguments: [
        "CLAUDE_CODE_NEW_HOOKS_X", "CLAUDE_CODE_DISABLE_PERMISSION_PROMPT_NOTIFY_HOOKS",
    ])
    func aWordedUnlistedNameInSettingsEnvSkipsEveryAccountAsHooksOff(name: String) throws {
        let (t, service) = try setUp([login(), token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try writeDefaultSettings(t, "{\"env\":{\"\(name)\":\"1\"}}")
        for request in [PickRequest(), PickRequest(caller: .launcher)] {
            let result = try service.pick(request)
            #expect(result.label == nil, "\(name)")
            #expect(result.candidates.count == 2)
            #expect(result.candidates.allSatisfy { $0.reason == Self.hooksOff([name]) })
        }
        #expect(launchFiles(t).isEmpty)
    }

    /// A name over 64 characters gets one rule in the shell and in the settings `env`: worded, it
    /// refuses a typed line and every account; without a word, it does neither.
    @Test(arguments: [65, 69])
    func aLongNameIsJudgedAlikeInTheShellAndInTheSettingsEnv(length: Int) throws {
        for worded in [true, false] {
            let name = HookRecordTests.longName(length, worded: worded)
            let (s, shell) = try setUp([login()], ambient: [name: "1"])
            var typedRefused = false
            do {
                _ = try shell.pick(PickRequest())
            } catch let error as ToolError {
                typedRefused = error.message.contains("may switch hooks off")
            }
            let (t, service) = try setUp([login(), token("pool-a")])
            _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
            try writeDefaultSettings(t, "{\"env\":{\"\(name)\":\"1\"}}")
            let result = try service.pick(PickRequest(caller: .launcher))
            let skipsAll =
                result.label == nil
                && result.candidates.allSatisfy { $0.reason == Self.hooksOff([name]) }
            #expect(typedRefused == worded, "\(length) \(worded)")
            #expect(skipsAll == worded, "\(length) \(worded)")
            withExtendedLifetime(s) {}
            withExtendedLifetime(t) {}
        }
    }

    @Test(arguments: ChildEnvironmentTests.namesThatLeaveHooksOn)
    func theSixNamesThatLeaveHooksOnGiveATypedLine(name: String) throws {
        let (t, service) = try setUp([login()], ambient: [name: "1"])
        let typed = try service.pick(PickRequest())
        #expect(typed.label == "main", "\(name)")
        #expect(!typed.backgroundOnly)
        #expect(typed.launchArgs != nil)
        withExtendedLifetime(t) {}
    }

    @Test func harmlessNamesAChatShellCarriesChangeNoTypedAnswer() throws {
        let ambient = [
            "CLAUDE_CODE_SUBAGENT_MODEL": "sonnet", "ANTHROPIC_MODEL": "opus",
            "CLAUDE_CODE_ENTRYPOINT": "cli", "CLAUDE_CODE_SESSION_ID": "s-1",
            "CLAUDE_CODE_MESSAGING_SOCKET": "/tmp/m.sock", "CLAUDE_CODE_MESSAGING_TOKEN": "m",
        ]
        let (t, service) = try setUp([login()], ambient: ambient)
        let typed = try service.pick(PickRequest())
        #expect(typed.label == "main")
        #expect(!typed.backgroundOnly)
        #expect(!PickService.AmbientState(ambient).key)
        withExtendedLifetime(t) {}
    }

    @Test(arguments: ProtectedEnv.storeNames)
    func aNameThatChoosesTheStoredLoginRefusesATypedPickAndWritesNothing(name: String) throws {
        let (t, service) = try setUp([login(), token("pool-a")], ambient: [name: ""])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        for request in [PickRequest(), PickRequest(dryRun: true)] {
            do {
                _ = try service.pick(request)
                Issue.record("a typed pick was not refused under \(name)")
            } catch let error as ToolError {
                #expect(error.message.contains(name))
            }
        }
        #expect(launchFiles(t).isEmpty)
        let state = t.context.dataRoot.appendingPathComponent("state")
        for file in ["leases.json", "picks.log"] {
            let path = state.appendingPathComponent(file).path
            #expect(!FileManager.default.fileExists(atPath: path))
        }
        // A launcher removes the name from the child, so its pick goes ahead.
        let launcher = try service.pick(PickRequest(caller: .launcher))
        #expect(launcher.label != nil)
        #expect(launcher.unsetEnv?.contains(name) == true)
    }

    @Test(
        arguments: ProtectedEnv.behaviorNames + ProtectedEnv.settingsSourceNames + [
            "CLAUDE_CODE_NEW_HOOKS_X"
        ])
    func aSettingsSourceNameRefusesATypedPickAndALauncherUnsetsIt(name: String) throws {
        let (t, service) = try setUp([login()], ambient: [name: "/elsewhere"])
        do {
            _ = try service.pick(PickRequest())
            Issue.record("a typed pick was not refused under \(name)")
        } catch let error as ToolError {
            #expect(error.message.hasPrefix("\(name) is set in this shell"), "\(name)")
            #expect(!error.message.contains("/elsewhere"))
        }
        #expect(launchFiles(t).isEmpty)
        let launcher = try service.pick(PickRequest(caller: .launcher))
        #expect(launcher.label == "main")
        #expect(launcher.unsetEnv?.contains(name) == true)
    }

    /// A name of 100 characters, with enough variety that the scrubber would hide it as a token.
    static let longHooksOffName =
        "CLAUDE_CODE_HOOKS_ABCDEFGHIJKLMNOPQRSTUVWXYZ_0123456789_QWERTYUIOPASDFGHJKLZXCVBNM_9876543210"

    @Test func aLongHooksOffNameIsToldWholeInTheRefusalOfATypedPick() throws {
        let name = Self.longHooksOffName
        #expect(name.count > 64 && name.count <= 128)
        let (t, service) = try setUp([login()], ambient: [name: "/elsewhere"])
        defer { withExtendedLifetime(t) {} }
        do {
            _ = try service.pick(PickRequest())
            Issue.record("a typed pick was not refused under \(name)")
        } catch let error as ToolError {
            #expect(error.message.hasPrefix("\(name) is set in this shell"), "\(error.message)")
        }
    }

    @Test func theDesignsExampleLaunchListsLoadAndAPickWithThemReturnsARecipe() throws {
        let (t, service) = try setUp([login()]) {
            $0.launch.settingsKeys = ["env", "crossSessionInbound"]
            $0.launch.envNames = ["CLAUDE_ROLE", "CLAUDE_CLIENT"]
        }
        let loaded = try ConfigStore(context: t.context).loadRequired()
        #expect(loaded.launch.envNames == ["CLAUDE_ROLE", "CLAUDE_CLIENT"])
        let settings =
            #"{"crossSessionInbound":"accept","env":{"CLAUDE_ROLE":"build-worker","CLAUDE_CLIENT":"card-1"}}"#
        let result = try service.pick(PickRequest(settings: settings))
        #expect(result.label == "main")
        #expect(result.launchArgs?.hasPrefix("--settings '") == true)
        let file = try json(URL(fileURLWithPath: try #require(result.args).last ?? ""))
        #expect(file["crossSessionInbound"] as? String == "accept")
        let env = try #require(file["env"] as? [String: String])
        #expect(
            env == [
                "AGENT_BALANCER_ACCOUNT": "main", "CLAUDE_ROLE": "build-worker",
                "CLAUDE_CLIENT": "card-1",
            ])
    }

    @Test func aTokenThatReadsLikeTheMainAccountIsStillOfferedAndOnlyWarned() throws {
        let (t, service) = try setUp([login(role: Role.main), token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        // The main account's reading is stored first, so the token's probe has one to match.
        let config = try ConfigStore(context: t.context).loadRequired()
        let main = try #require(config.account("main"))
        _ = Refresher(context: t.context, config: config).refresh(account: main, force: true)
        let result = try service.pick(PickRequest(model: "sonnet"))
        let pool = try #require(result.candidates.first { $0.label == "pool-a" })
        #expect(pool.eligible)
        #expect(!pool.reason.contains("main account"))
        let document = try #require(try StatusBuilder.rebuild(context: t.context))
        let warnings = document.accounts.first { $0.label == "pool-a" }?.warnings ?? []
        #expect(warnings.contains { $0.code == "possible_duplicate" })
    }

    @Test func aTokenFileThatIsOpenOrMissingIsRefused() throws {
        let (t, service) = try setUp([token("pool-a"), token("pool-b")])
        let file = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(result.candidates.allSatisfy { $0.reason == Messages.tokenMissing($0.label) })
        #expect(launchFiles(t).isEmpty)
    }

    @Test func aMissingTokenFileIsRefused() throws {
        let (t, service) = try setUp([token("pool-a")])
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(result.candidates.first?.reason == Messages.tokenMissing("pool-a"))
        #expect(launchFiles(t).isEmpty)
    }

    @Test func aTokenFileThatIsALinkIsRefused() throws {
        let (t, service) = try setUp([token("pool-a")])
        let file = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let real = t.home.appendingPathComponent("real-token.json")
        try FileManager.default.moveItem(at: file, to: real)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: real)
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(result.candidates.first?.reason == Messages.tokenMissing("pool-a"))
        #expect(launchFiles(t).isEmpty)
    }

    @Test func aTokenFileOwnedByAnotherUserIsNotPrivate() {
        let other = TokenPaths.Facts(
            exists: true, isRegularFile: true, ownedByUser: false, mode: 0o600)
        #expect(!other.isPrivate)
        let mine = TokenPaths.Facts(
            exists: true, isRegularFile: true, ownedByUser: true, mode: 0o600)
        #expect(mine.isPrivate)
    }

    @Test func aTokenAccountWhoseLastProbeEndedInAnAuthErrorIsSkipped() throws {
        let (t, service) = try setUp([token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try t.fakeProbe("auth_error.jsonl")
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(result.candidates.first?.eligible == false)
        #expect(launchFiles(t).isEmpty)
    }

    @Test func aTokenFileWithoutATokenIsRefusedWhenTheLaunchFileIsWritten() throws {
        let (t, service) = try setUp([token("pool-a"), token("pool-b")])
        let a = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try "{\"env\":{}}".write(to: a, atomically: true, encoding: .utf8)
        _ = try t.makeTokenFile(label: "pool-b", secret: Canaries.oauth())
        let result = try service.pick(PickRequest())
        #expect(result.label == "pool-b")
        #expect(launchFiles(t).count == 1)
    }

    @Test func aRejectedLoginIsSkipped() throws {
        let (t, service) = try setUp([login()])
        try t.fakeFixture(auth: "logged_out")
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(result.candidates.first?.reason.hasPrefix("Login rejected") == true)
        #expect(launchFiles(t).isEmpty)
    }

    @Test func aFailedRefreshSkipsTheAccountAndNeverUsesZero() throws {
        let (t, service) = try setUp([token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try t.fake("probe.jsonl", "garbage\n")
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(result.candidates.first?.reason == "no weekly reading")
    }

    @Test func fullLoginLeavesTokenAccountsOut() throws {
        let (t, service) = try setUp([login(), token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let result = try service.pick(PickRequest(fullLogin: true))
        #expect(result.label == "main")
        #expect(
            result.candidates.first { $0.label == "pool-a" }?.reason
                == "token sessions have no connectors")
    }

    @Test func excludeLeavesALabelOut() throws {
        let (t, service) = try setUp([login(), token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let result = try service.pick(PickRequest(exclude: ["main"]))
        #expect(result.label == "pool-a")
        #expect(
            result.candidates.first { $0.label == "main" }?.reason == "excluded by caller")
    }

    // MARK: Leases and the lock

    @Test func twoPicksSecondsApartSpreadOverTwoAccounts() throws {
        let (t, service) = try setUp([token("pool-a"), token("pool-b")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        _ = try t.makeTokenFile(label: "pool-b", secret: Canaries.oauth())
        let first = try service.pick(PickRequest())
        let second = try service.pick(PickRequest())
        #expect(first.label == "pool-a")
        #expect(second.label == "pool-b")
        #expect(launchFiles(t).count == 2)
    }

    /// Pool accounts `labels`, each with a token file and a fresh reading at 86 percent of its
    /// week, which one open lease takes past the least room. The earlier label resets sooner.
    func nearTheirLimit(_ labels: [String]) throws -> (TestHome, PickService) {
        let (t, service) = try setUp(labels.map(token))
        for (index, label) in labels.enumerated() {
            _ = try t.makeTokenFile(label: label, secret: Canaries.oauth())
            try store(t, label, week: 86, resetDays: Double(index + 1))
        }
        return (t, service)
    }

    /// A fresh probe reading for `label`, so a pick judges it and probes nothing.
    func store(
        _ t: TestHome, _ label: String, week: Double, resetDays: Double = 1, five: Double = 10
    ) throws {
        let now = Date()
        try ReadingStore(context: t.context).save(
            Reading(
                readAt: now,
                windows: [
                    WindowName.fiveHour: WindowReading(
                        usedPercent: five, resetsAt: now.addingTimeInterval(3_600), readAt: now),
                    WindowName.sevenDay: WindowReading(
                        usedPercent: week, resetsAt: now.addingTimeInterval(resetDays * 86_400),
                        readAt: now),
                ]), label: label)
    }

    static let fourPercentLeft =
        "Only 4.0% of the week is left, and 5% is needed (use 86.0% plus 5 points for 1 open pick). Open picks count; try again in a few minutes."

    @Test func fourLauncherPicksInARowGetTheOneAccountTheirExclusionsLeave() throws {
        let (t, service) = try nearTheirLimit(["pool-a", "pool-b", "pool-c"])
        let alone = PickRequest(caller: .launcher, exclude: ["pool-a", "pool-c"])
        for turn in 1...4 {
            let result = try service.pick(alone)
            #expect(result.label == "pool-b", "pick \(turn): \(result.reason)")
            #expect(result.args?.count == 2, "pick \(turn)")
        }
        // Each pick still holds its lease and its launch file.
        #expect(try openLeases(t).map(\.label) == Array(repeating: "pool-b", count: 4))
        #expect(launchFiles(t).count == 4)
        var dry = alone
        dry.dryRun = true
        #expect(try service.pick(dry).label == "pool-b")
        // A typed pick with the same exclusions counts them.
        let typed = try service.pick(PickRequest(exclude: alone.exclude))
        #expect(typed.label == nil)
        #expect(
            typed.candidates.first { $0.label == "pool-b" }?.reason
                == "Only 0.0% of the week is left, and 5% is needed (use 86.0% plus 20 points for 4 open picks). Open picks count; try again in a few minutes."
        )
    }

    @Test func aMainAccountLeftAloneIsNotRefusedByItsLeasesEither() throws {
        let (t, service) = try setUp([login(role: Role.main), token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        // 84 percent sits under the standard line, 90 less a margin of 5, until one lease counts.
        try store(t, "main", week: 84)
        let alone = PickRequest(model: "sonnet", caller: .launcher, exclude: ["pool-a"])
        for turn in 1...4 {
            #expect(try service.pick(alone).label == "main", "pick \(turn)")
        }
        #expect(try openLeases(t).count == 4)
    }

    @Test func aLauncherWithTwoAccountsLeftCountsOpenLeasesAndSpreads() throws {
        let (t, service) = try nearTheirLimit(["pool-a", "pool-b", "pool-c"])
        // The lease of a pick that had one account left counts here too.
        let alone = PickRequest(caller: .launcher, exclude: ["pool-b", "pool-c"])
        #expect(try service.pick(alone).label == "pool-a")
        let two = PickRequest(caller: .launcher, exclude: ["pool-c"])
        #expect(try service.pick(two).label == "pool-b")
        let none = try service.pick(two)
        #expect(none.label == nil)
        #expect(
            none.candidates.filter { $0.label != "pool-c" }.map(\.reason)
                == [Self.fourPercentLeft, Self.fourPercentLeft])
        // With nothing excluded the leases count as well.
        #expect(try service.pick(PickRequest(caller: .launcher)).label == "pool-c")
        #expect(try service.pick(PickRequest(caller: .launcher)).label == nil)
        #expect(try openLeases(t).map(\.label) == ["pool-a", "pool-b", "pool-c"])
    }

    /// Exclusions left nothing out here, so ten workers started in a row still stop at the limit.
    @Test(arguments: [[], ["pool-z"]])
    func aLauncherWhoseExclusionsLeaveNothingOutCountsTheLeasesOfItsOnlyAccount(
        exclude: [String]
    ) throws {
        let (t, service) = try nearTheirLimit(["pool-a"])
        // A label to exclude must name an account; this one is of another engine, so no Claude
        // pick judges it.
        if !exclude.isEmpty {
            let store = ConfigStore(context: t.context)
            var config = try #require(try store.load())
            var other = Account(label: "pool-z", kind: Kind.login, role: Role.pool)
            other.engine = Engine.codex
            config.accounts.append(other)
            try store.save(config)
        }
        let request = PickRequest(caller: .launcher, exclude: exclude)
        #expect(try service.pick(request).label == "pool-a")
        let second = try service.pick(request)
        #expect(second.label == nil)
        #expect(second.candidates.map(\.reason) == [Self.fourPercentLeft])
        #expect(try openLeases(t).count == 1)
    }

    @Test func theOneAccountLeftIsStillJudgedByItsOwnLimits() throws {
        let rows: [(role: String, week: Double, five: Double, reason: String)] = [
            (Role.pool, 91, 10, "Only 4.0% of the week is left, and 5% is needed."),
            (Role.pool, 96, 10, "Limited until "),
            (Role.pool, 20, 96, "Limited until "),
            (Role.main, 86, 10, "Weekly use 86.0% is above the reserve line of 90.0%"),
            (Role.main, 20, 91, "5-hour use 91.0% leaves no room for a run."),
        ]
        for row in rows {
            let (t, service) = try setUp([login(role: row.role), token("pool-a")])
            _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
            try store(t, "main", week: row.week, five: row.five)
            let result = try service.pick(
                PickRequest(model: "sonnet", caller: .launcher, exclude: ["pool-a"]))
            #expect(result.label == nil, "\(row)")
            let reason = result.candidates.first { $0.label == "main" }?.reason ?? ""
            #expect(reason.hasPrefix(row.reason), "\(row): \(reason)")
            withExtendedLifetime(t) {}
        }
    }

    /// The accounts of every engine a task lists are the ones left, so another engine's account
    /// keeps the leases counting until it is excluded too.
    @Test func aTaskPickCountsTheAccountsOfEveryEngineItLists() throws {
        let w = try taskWorld()
        try w.read("main", source: ReadingSource.probe, weekly: 86)
        try w.read("a1", weekly: 96)
        try w.read("a2", weekly: 96)
        let two = PickRequest(caller: .launcher, exclude: ["a2"], task: "review")
        #expect(try w.service.pick(two).label == "main")
        let refused = try w.service.pick(two)
        #expect(refused.label == nil)
        #expect(
            refused.candidates.first { $0.label == "main" }?.reason == Self.fourPercentLeft)
        let alone = PickRequest(caller: .launcher, exclude: ["a1", "a2"], task: "review")
        for turn in 1...2 {
            #expect(try w.service.pick(alone).label == "main", "pick \(turn)")
        }
    }

    @Test func aTaskPickDoesNotCountTheLeasesOfTheOneAccountLeftOfAnotherEngine() throws {
        let w = try taskWorld()
        try w.read("main", source: ReadingSource.probe, weekly: 96)
        try w.read("a1", weekly: 86)
        try w.read("a2", weekly: 96)
        let alone = PickRequest(caller: .launcher, exclude: ["main", "a2"], task: "review")
        for turn in 1...4 {
            let result = try w.service.pick(alone)
            #expect(result.label == "a1", "pick \(turn): \(result.reason)")
        }
        #expect(w.leaseLabels() == Array(repeating: "a1", count: 4))
        // With main left too, they count.
        let two = PickRequest(caller: .launcher, exclude: ["a2"], task: "review")
        #expect(try w.service.pick(two).label == nil)
        // A pick that judges no account of `claude` leaves a1 alone the same way, and counts the
        // leases when no exclusion leaves one account.
        let engine = PickRequest(caller: .launcher, exclude: ["a2"], engine: "fakea")
        for turn in 1...2 {
            #expect(try w.service.pick(engine).label == "a1", "engine pick \(turn)")
        }
        let both = PickRequest(caller: .launcher, engine: "fakea")
        #expect(try w.service.pick(both).label == nil)
    }

    /// A task that lists `claude` and another engine, with one account and two.
    func taskWorld() throws -> EngineWorld {
        try EngineWorld(
            accounts: [login()] + ["a1", "a2"].map { EngineWorld.account($0, engine: "fakea") },
            engines: [FakeEngine("fakea")], tasks: ["review": ["claude", "fakea"]], claude: true)
    }

    @Test func aDryRunWritesNoLeaseAndNoLaunchFile() throws {
        let (t, service) = try setUp([login()])
        let result = try service.pick(PickRequest(dryRun: true))
        #expect(result.label == "main")
        #expect(result.args == nil && result.launchArgs == nil && result.env == nil)
        #expect(result.dryRun)
        #expect(launchFiles(t).isEmpty)
        let state = t.context.dataRoot.appendingPathComponent("state")
        #expect(
            !FileManager.default.fileExists(
                atPath: state.appendingPathComponent("leases.json").path))
        #expect(
            !FileManager.default.fileExists(atPath: state.appendingPathComponent("picks.log").path))
        let data = try PickResult.encoder().encode(result)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["dryRun"] as? Bool == true)
    }

    @Test func aPickReasonIsScrubbedBeforeThePickLogKeepsIt() throws {
        let t = try TestHome()
        let reason =
            "Picked for pat.example@example.com, j\u{F6}s\u{E9}@example.com and pat@mailhost."
        PickService(context: t.context).logPick(
            time: Date(), model: "default", label: "pool-a", leaseId: "l-0a0b0c0d", reason: reason,
            writer: NoFollowWriter(root: t.context.dataRoot))
        let log = try String(
            contentsOf: t.context.dataRoot.appendingPathComponent("state/picks.log"),
            encoding: .utf8)
        #expect(log.contains(" default pool-a l-0a0b0c0d Picked for [email], [email] and [email]."))
        #expect(!log.contains("@"))
    }

    /// Both passes run before the 300-scalar cap: a token-shaped run is redacted, and an address
    /// the cap would cut leaves no piece of itself.
    @Test func aPickReasonIsScrubbedBeforeItIsCut() throws {
        let t = try TestHome()
        let token = Canaries.oauth()
        let filler = String(repeating: "x", count: 290)
        let reasons = ["Picked with \(token) in its text.", filler + " pat.example@example.com"]
        for reason in reasons {
            PickService(context: t.context).logPick(
                time: Date(), model: "default", label: "pool-a", leaseId: nil, reason: reason,
                writer: NoFollowWriter(root: t.context.dataRoot))
        }
        let log = try String(
            contentsOf: t.context.dataRoot.appendingPathComponent("state/picks.log"),
            encoding: .utf8)
        let lines = log.split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines.first?.hasSuffix(" pool-a - Picked with [redacted] in its text.") == true)
        #expect(lines.last?.hasSuffix(" pool-a - \(filler) [email]") == true)
        #expect(!log.contains(token))
        #expect(!log.contains("pat"))
    }

    @Test func aHeldPickLockGivesPickBusy() throws {
        let (t, service) = try setUp([login()])
        var quick = service
        quick.lockWaitSeconds = 0.2
        let held = try #require(
            try NoFollowWriter(root: t.context.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: Layout.pickLockName, wait: 1))
        defer { held.release() }
        do {
            _ = try quick.pick(PickRequest())
            Issue.record("expected pick busy")
        } catch let e as ToolError {
            #expect(e.message == Messages.pickBusy)
        }
        #expect(launchFiles(t).isEmpty)
        let state = t.context.dataRoot.appendingPathComponent("state")
        for name in ["leases.json", "picks.log"] {
            #expect(
                !FileManager.default.fileExists(atPath: state.appendingPathComponent(name).path))
        }
    }

    /// The MCP pick tool waits the pick's own 30 seconds, then answers with the one busy text as
    /// an error, and writes nothing.
    @Test func theMCPPickToolAnswersAHeldPickLockWithTheOneBusyText() throws {
        let (t, _) = try setUp([login()])
        let held = try #require(
            try NoFollowWriter(root: t.context.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: Layout.pickLockName, wait: 1))
        defer { held.release() }
        let outcome = MCPTools(context: t.context).call(.pick, arguments: [:])
        #expect(outcome == .answer(text: Messages.pickBusy, isError: true))
        #expect(launchFiles(t).isEmpty)
        let leases = t.context.dataRoot.appendingPathComponent("state/leases.json")
        #expect(!FileManager.default.fileExists(atPath: leases.path))
    }

    /// A reading of a Codex account serves a pick for 75 minutes, so a lease that ended keeps its
    /// place in the file that long, and for 15 minutes when no account has such an engine.
    @Test(arguments: [true, false])
    func anEndedLeaseStaysInTheFileForAsLongAsAReadingOfItsEngineMayServe(codex: Bool) throws {
        var accounts = [token("pool-a")]
        if codex {
            var other = token("cx")
            other.engine = Engine.codex
            accounts.append(other)
        }
        let (t, _) = try setUp(accounts)
        let start = Date()
        let store = LeaseStore(context: t.context)
        try store.save([
            Lease(
                id: "l-00000001", label: "pool-a", model: "x", at: start.addingTimeInterval(-1_200))
        ])
        // The first save reads it as ended, and the next one must keep it when a reading can use it.
        _ = try store.current(now: start, leaseMinutes: 10)
        try store.save([])
        #expect((store.newestTime() != nil) == codex)
    }

    /// The ended leases a pick counts were chosen against the reading it saw first. A probe by a
    /// pick at the same moment may have stored a newer one since, which shows what those launches
    /// used, so the reading needs no second probe.
    @Test func aReadingStoredSinceTheEndedLeasesWereChosenIsNotProbedAgain() throws {
        let (t, service) = try setUp([token("pool-a")])
        let now = Date()
        let lease = Lease(
            id: "l-00000001", label: "pool-a", model: "x", at: now.addingTimeInterval(-700))
        let reading = Reading(readAt: now, windows: [:])
        try ReadingStore(context: t.context).save(reading, label: "pool-a")
        var later = service
        later.clock = { now }
        let due = later.dueEarly(
            [token("pool-a")], store: ReadingStore(context: t.context), within: 75,
            picker: PickerSettings(), ended: [lease])
        #expect(due.isEmpty)
        // A launch made after that reading still asks for a newer one.
        let after = Lease(id: "l-00000002", label: "pool-a", model: "x", at: now)
        let asked = later.dueEarly(
            [token("pool-a")], store: ReadingStore(context: t.context), within: 75,
            picker: PickerSettings(), ended: [after])
        #expect(Array(asked.keys) == ["pool-a"])
    }

    @Test func aLeaseDatedInTheFutureIsDropped() throws {
        let (t, service) = try setUp([token("pool-a"), token("pool-b")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        _ = try t.makeTokenFile(label: "pool-b", secret: Canaries.oauth())
        let future = Lease(
            id: "l-00000000", label: "pool-a", model: "x", at: Date().addingTimeInterval(3_600))
        try LeaseStore(context: t.context).save([future])
        let result = try service.pick(PickRequest())
        #expect(result.label == "pool-a")
        let kept = try LeaseStore(context: t.context).current(
            now: Date().addingTimeInterval(7_200), leaseMinutes: 600)
        #expect(kept.map(\.label) == ["pool-a"])
    }

    /// Launches made after a reading are missing from it, so their leases count until the account
    /// is read again, past `leaseMinutes`. Their unclaimed launch files still go after it, and a
    /// `run` in between, which saves the lease file too, loses none of them.
    @Test(arguments: [(Role.pool, 3), (Role.main, 2)])
    func aLeaseCountsUntilItsAccountIsReadAgain(role: String, room: Int) throws {
        let (t, base) = try setUp([login(role: role), token("pool-b")])
        _ = try t.makeTokenFile(label: "pool-b", secret: Canaries.oauth())
        let read = Date()
        try store(t, "main", week: 30, five: 80)
        try store(t, "pool-b", week: 10, resetDays: 6)
        let only = PickRequest(model: "sonnet", caller: .launcher)
        func pick(after seconds: TimeInterval) throws -> PickResult {
            var service = base
            service.clock = { read.addingTimeInterval(seconds) }
            return try service.pick(only)
        }
        func mainFiles() -> Int {
            launchFiles(t).filter { $0.path.contains("/main/") }.count
        }
        // The main account is taken only when nothing else fits, so fill the other one for it.
        if role == Role.main { try store(t, "pool-b", week: 96) }
        for turn in 1...room {
            #expect(try pick(after: 60).label == "main", "pick \(turn)")
        }
        let other = role == Role.main ? nil : "pool-b"
        #expect(try pick(after: 61).label == other)
        #expect(mainFiles() == room)

        // Another command saves the lease file once those leases are older than `leaseMinutes`.
        var runs = base
        runs.clock = { read.addingTimeInterval(720) }
        _ = try runs.prepareRun(label: "pool-b", arguments: [])
        // Such a lease is worth a new reading, and still counts when that probe fails. The next
        // probe waits a minute after it.
        try t.fake("probe.exit", "1")
        try t.fake("probe.jsonl", "")
        let late = try pick(after: 750)
        #expect(late.label == other, "\(late.reason)")
        #expect(!t.fakeLines("models.log").isEmpty)
        #expect(mainFiles() == 0)

        // The next reading shows what those launches used, so they count no longer.
        try FileManager.default.removeItem(
            at: t.home.appendingPathComponent(".ab-fake/probe.exit"))
        // A reply moves the stored reset day, and the main account's reserve line follows it, so
        // the reply's week use stays well under that line.
        try t.fake(
            "probe.jsonl",
            try t.probeFixture("ok.jsonl", now: read).replacingOccurrences(
                of: "\"utilization\":0.456", with: "\"utilization\":0.35"))
        #expect(try pick(after: 820).label == "main")
        // The file keeps each lease while a reading as old as it can count, and no longer.
        func ages(at seconds: TimeInterval) throws -> [Int] {
            let data = try Data(
                contentsOf: t.context.dataRoot.appendingPathComponent("state/leases.json"))
            return try Reading.decoder().decode(LeaseFile.self, from: data).leases.map {
                Int((read.addingTimeInterval(seconds).timeIntervalSince($0.at)).rounded())
            }
        }
        #expect(try ages(at: 820).filter { $0 > 690 }.count == (other == nil ? room : room + 1))
        #expect(try pick(after: 970).label == "main")
        #expect(try ages(at: 970).allSatisfy { $0 < 300 })
    }

    /// An account of another engine keeps its leases counted the same way, in a task pick and in a
    /// pick that judges no Claude account.
    @Test(arguments: ["task", "engine"])
    func aPickCountsALeaseOfAnotherEngineUntilTheNextReading(scope: String) throws {
        let w = try taskWorld()
        try w.read("main", source: ReadingSource.probe, weekly: 96)
        try w.read("a1", weekly: 86, age: 800)
        try w.read("a2", weekly: 96)
        func save(_ age: TimeInterval) throws {
            try LeaseStore(context: w.context).save([
                Lease(
                    id: "l-00000001", label: "a1", model: "default",
                    at: w.now.addingTimeInterval(-age))
            ])
        }
        let request =
            scope == "task"
            ? PickRequest(caller: .launcher, dryRun: true, task: "review")
            : PickRequest(caller: .launcher, dryRun: true, engine: "fakea")
        // One lease older than the reading, one newer; both are older than `leaseMinutes`.
        try save(820)
        #expect(try w.service.pick(request).label == "a1")
        try save(700)
        #expect(try w.service.pick(request).label == nil)
    }

    // MARK: Time in a pick

    /// A pick that waits for its lock judges its readings later than it checked their age, so it
    /// probes one that would turn too old meanwhile. A reading that has time left gets no probe,
    /// and nor does one whose reset is near: the answer would name the same reset time.
    @Test func aReadingThatWouldTurnTooOldInTheWaitIsProbedFirst() throws {
        let rows: [(maxAge: Int, age: Double, reset: Double, probes: Int)] = [
            (15, 780, 3_600, 0), (15, 890, 3_600, 1), (15, 60, 20, 0),
            // A short age limit never puts every fresh reading inside the margin.
            (1, 20, 3_600, 0), (1, 40, 3_600, 1),
        ]
        for row in rows {
            let (t, base) = try setUp([token("pool-a")]) {
                $0.picker.maxReadingAgeMinutes = row.maxAge
            }
            _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
            let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
            try t.fakeProbe("ok.jsonl", now: now)
            try storeAged(t, "pool-a", at: now.addingTimeInterval(-row.age), reset: row.reset)
            var service = base
            service.clock = { now }
            let result = try service.pick(PickRequest(dryRun: true))
            #expect(result.label == "pool-a", "\(row): \(result.reason)")
            #expect(t.fakeLines("models.log").count == row.probes, "\(row)")
        }
    }

    /// An early probe that fails takes nothing from a reading that is still young enough when the
    /// pick decides: the account stays in the running, and the status records the failure.
    @Test func anEarlyProbeThatFailsLeavesTheStoredReadingInUse() throws {
        let (t, base) = try setUp([token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try t.fake("probe.exit", "1")
        try t.fake("probe.jsonl", "")
        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        try storeAged(t, "pool-a", at: now.addingTimeInterval(-870))
        var service = base
        service.clock = { now }
        let result = try service.pick(PickRequest(dryRun: true))
        #expect(result.label == "pool-a", "\(result.reason)")
        #expect(!t.fakeLines("models.log").isEmpty)
        let status = try String(
            contentsOf: t.context.dataRoot.appendingPathComponent("state/status.json"),
            encoding: .utf8)
        #expect(status.contains("check_failed"))
    }

    /// A pick whose only probes read a young reading again waits for them at most
    /// `earlyProbeSeconds`, since its caller gives up soon; one that has an account to read for the
    /// first time keeps its whole deadline.
    @Test(arguments: [false, true])
    func aPickWithOnlyEarlyProbesWaitsNoLongerThanTheEarlyLimit(unread: Bool) throws {
        let (t, base) = try setUp([token("pool-a"), token("pool-b")])
        for label in ["pool-a", "pool-b"] {
            _ = try t.makeTokenFile(label: label, secret: Canaries.oauth())
        }
        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        try t.fakeProbe("ok.jsonl", now: now)
        try t.fake("delay-haiku", "5")
        try storeAged(t, "pool-a", at: now.addingTimeInterval(-870))
        if !unread { try storeAged(t, "pool-b", at: now.addingTimeInterval(-60)) }
        var service = base
        service.clock = { now }
        service.earlyProbeSeconds = 1
        let began = ContinuousClock.now
        let result = try service.pick(PickRequest(dryRun: true))
        let seconds = began.duration(to: .now).components.seconds
        #expect(result.label != nil, "\(result.reason)")
        #expect(unread ? seconds >= 4 : seconds < 4, "\(seconds) s")
    }

    /// A sign-in check the pick stops waiting for in its text form, which alone gives the first end
    /// of the sign-in, changes nothing the status holds of that sign-in.
    @Test func aSignInCheckCutInHalfLeavesTheSignInEndsAsTheyWere() throws {
        let (t, base) = try setUp([login()])
        func answer(_ end: String) throws {
            try t.fake(
                "auth.json",
                #"{"loggedIn":true,"email":"main@example.com","planTier":"max_20x","loginExpiresAt":"\#(end)"}"#
            )
        }
        func firstEnd() throws -> Date? {
            let url = t.context.dataRoot.appendingPathComponent("state/current.json")
            return try EventLog.decoder().decode(CurrentFile.self, from: Data(contentsOf: url))
                .accounts["main"]?.signInEndsFirst
        }
        try store(t, "main", week: 30)
        try answer("2099-01-01T00:00:00Z")
        try t.fake("auth-text.txt", "Sign-in ends: between 2098-12-20 and 2099-01-01\n")
        #expect(try base.pick(PickRequest(dryRun: true)).label == "main")
        let first = try #require(try firstEnd())

        try answer("2099-02-01T00:00:00Z")
        let calls = t.fakeLines("args.log").filter { $0.hasPrefix("auth status") }.count
        try t.fake("hang-auth-after", "\(calls + 1) 600")
        var service = base
        service.signInCheckSeconds = 3
        _ = try service.pick(PickRequest(dryRun: true))
        defer {
            for pid in t.fakeLines("hang-auth.pids").compactMap(Int32.init) { kill(pid, SIGTERM) }
        }
        #expect(try firstEnd() == first)
    }

    /// A reading of `label` read at `at`, whose 5-hour window resets `reset` seconds from now.
    func storeAged(
        _ t: TestHome, _ label: String, at: Date, reset: TimeInterval = 3_600, week: Double = 10
    ) throws {
        try ReadingStore(context: t.context).save(
            Reading(
                readAt: at,
                windows: [
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 10, resetsAt: Date().addingTimeInterval(reset), readAt: at),
                    WindowName.sevenDay: WindowReading(
                        usedPercent: week, resetsAt: Date().addingTimeInterval(86_400), readAt: at),
                ]), label: label)
    }

    /// The clock of a Mac that sleeps for nine hours during the first sign-in check. The sleep is
    /// no time the pick worked, so its probes keep their deadline.
    @Test func aSleepDuringTheFirstSignInCheckLeavesTheProbesTheirTime() throws {
        let (t, base) = try setUp([login()])
        let wake = Date()
        try storeAged(t, "main", at: wake.addingTimeInterval(-10 * 3_600))
        try t.fake("delay-haiku", "3")
        var service = base
        let calls = t.home.appendingPathComponent(".ab-fake/args.log")
        service.clock = {
            let seen = (try? String(contentsOf: calls, encoding: .utf8)) ?? ""
            return seen.contains("auth status") ? wake : wake.addingTimeInterval(-9 * 3_600)
        }
        let result = try service.pick(PickRequest())
        #expect(result.label == "main", "\(result.reason)")
        let status = try String(
            contentsOf: t.context.dataRoot.appendingPathComponent("state/status.json"),
            encoding: .utf8)
        #expect(!status.contains("check_failed"))
    }

    // MARK: Checks that fail

    func failingProbe(_ t: TestHome) throws {
        try t.fakeProbe("http_503.jsonl")
        try t.fake("probe.exit", "1")
    }

    /// An ended lease asks for a new reading, but only when the pick counts leases at all, and a
    /// check that failed a moment ago is not asked again by the next pick.
    func leaseThatEnded(_ t: TestHome, _ label: String, now: Date) throws {
        try LeaseStore(context: t.context).save([
            Lease(id: "l-00000001", label: label, model: "x", at: now.addingTimeInterval(-700))
        ])
    }

    @Test func aPickPassesOverAnAccountWhoseCheckFailedAMinuteAgoWhileAnotherIsFresh() throws {
        let (t, base) = try setUp([token("pool-a"), token("pool-b")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        _ = try t.makeTokenFile(label: "pool-b", secret: Canaries.oauth())
        let start = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        try storeAged(t, "pool-a", at: start.addingTimeInterval(-1_200))
        try storeAged(t, "pool-b", at: start.addingTimeInterval(-30))
        try failingProbe(t)
        func pick(after seconds: TimeInterval) throws -> PickResult {
            var service = base
            service.clock = { start.addingTimeInterval(seconds) }
            return try service.pick(PickRequest(dryRun: true))
        }
        func probes() -> Int { t.fakeLines("models.log").count }
        #expect(try pick(after: 0).label == "pool-b")
        #expect(probes() == 1)
        // Ten seconds later pool-a is passed over, and pool-b still answers.
        let second = try pick(after: 10)
        #expect(second.label == "pool-b", "\(second.reason)")
        #expect(probes() == 1)
        // A minute later it is checked again.
        #expect(try pick(after: 75).label == "pool-b")
        #expect(probes() == 2)
    }

    @Test func aPickAsksAgainWhenTheOnlyFreshAccountIsFull() throws {
        let (t, base) = try setUp([token("pool-a"), token("pool-b")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        _ = try t.makeTokenFile(label: "pool-b", secret: Canaries.oauth())
        let start = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        try storeAged(t, "pool-a", at: start.addingTimeInterval(-1_200))
        try storeAged(t, "pool-b", at: start.addingTimeInterval(-30), week: 98)
        try failingProbe(t)
        func pick(after seconds: TimeInterval) throws -> PickResult {
            var service = base
            service.clock = { start.addingTimeInterval(seconds) }
            return try service.pick(PickRequest(dryRun: true))
        }
        let first = try pick(after: 0)
        #expect(first.label == nil)
        #expect(t.fakeLines("models.log").count == 1)
        // Ten seconds later pool-b has no room, so pool-a is not passed over and says why.
        let second = try pick(after: 10)
        #expect(t.fakeLines("models.log").count == 2)
        #expect(
            second.reason.contains("pool-a: stale reading, refresh failed: the service answered"),
            "\(second.reason)")
    }

    @Test func aPassedOverAccountIsAskedAgainWhenOpenPicksFillTheFreshOne() throws {
        let (t, base) = try setUp([token("pool-a"), token("pool-b")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        _ = try t.makeTokenFile(label: "pool-b", secret: Canaries.oauth())
        let start = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        try storeAged(t, "pool-a", at: start.addingTimeInterval(-1_200))
        try storeAged(t, "pool-b", at: start.addingTimeInterval(-30), week: 85)
        try failingProbe(t)
        var first = base
        first.clock = { start }
        _ = try first.pick(PickRequest(dryRun: true))
        #expect(t.fakeLines("models.log").count == 1)
        // Open launches fill pool-b, so nobody the pick could hand out has room: pool-a is asked.
        try LeaseStore(context: t.context).save(
            (1...3).map {
                Lease(
                    id: "l-0000000\($0)", label: "pool-b", model: "x",
                    at: start.addingTimeInterval(5))
            })
        try FileManager.default.removeItem(
            at: t.home.appendingPathComponent(".ab-fake/probe.exit"))
        try t.fakeProbe("ok.jsonl")
        var second = base
        second.clock = { start.addingTimeInterval(10) }
        let result = try second.pick(PickRequest(dryRun: true))
        #expect(t.fakeLines("models.log").count == 2)
        #expect(result.label == "pool-a", "\(result.reason)")
    }

    @Test func aPassedOverAccountIsReportedAsNotChecked() throws {
        let (t, base) = try setUp([token("pool-a"), token("pool-b")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        _ = try t.makeTokenFile(label: "pool-b", secret: Canaries.oauth())
        let start = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        try storeAged(t, "pool-a", at: start.addingTimeInterval(-1_200))
        try storeAged(t, "pool-b", at: start.addingTimeInterval(-30), week: 85)
        try failingProbe(t)
        var first = base
        first.clock = { start }
        _ = try first.pick(PickRequest(dryRun: true))
        #expect(t.fakeLines("models.log").count == 1)
        // pool-b still has room, so pool-a stays passed over.
        var second = base
        second.clock = { start.addingTimeInterval(10) }
        let result = try second.pick(PickRequest(dryRun: true))
        #expect(t.fakeLines("models.log").count == 1)
        #expect(result.label == "pool-b", "\(result.reason)")
        let skipped = try #require(result.candidates.first { $0.label == "pool-a" })
        #expect(
            skipped.reason.contains(
                "stale reading, refresh failed: its last check failed less than a minute ago"),
            "\(skipped.reason)")
    }

    @Test func aPickChecksAnAccountThatFailedWhenNoOtherHasAFreshReading() throws {
        let (t, base) = try setUp([token("pool-a")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let start = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        try storeAged(t, "pool-a", at: start.addingTimeInterval(-1_200))
        try failingProbe(t)
        for seconds in [0.0, 10, 20] {
            var service = base
            service.clock = { start.addingTimeInterval(seconds) }
            _ = try service.pick(PickRequest(dryRun: true))
        }
        #expect(t.fakeLines("models.log").count == 3)
    }

    @Test func anEarlyProbeThatFailedIsNotRepeatedByTheNextPick() throws {
        let (t, base) = try setUp([token("pool-a")]) { $0.picker.maxReadingAgeMinutes = 60 }
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let start = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        try storeAged(t, "pool-a", at: start.addingTimeInterval(-800))
        try leaseThatEnded(t, "pool-a", now: start)
        try failingProbe(t)
        for seconds in [0.0, 10, 20] {
            var service = base
            service.clock = { start.addingTimeInterval(seconds) }
            let result = try service.pick(PickRequest(dryRun: true))
            #expect(result.label == "pool-a", "\(result.reason)")
        }
        #expect(t.fakeLines("models.log").count == 1)
    }

    @Test func aLeaseThatEndedAsksForNoProbeWhenThePickLeavesOneAccount() throws {
        for exclude in [["pool-b"], []] as [[String]] {
            let (t, base) = try setUp([token("pool-a"), token("pool-b")]) {
                $0.picker.maxReadingAgeMinutes = 60
            }
            _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
            _ = try t.makeTokenFile(label: "pool-b", secret: Canaries.oauth())
            let start = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
            try storeAged(t, "pool-a", at: start.addingTimeInterval(-800))
            try storeAged(t, "pool-b", at: start.addingTimeInterval(-60))
            try leaseThatEnded(t, "pool-a", now: start)
            var service = base
            service.clock = { start }
            _ = try service.pick(PickRequest(caller: .launcher, exclude: exclude, dryRun: true))
            // With no exclusion the leases spread the picks, so the new reading is worth it.
            #expect(t.fakeLines("models.log").count == (exclude.isEmpty ? 1 : 0), "\(exclude)")
        }
    }

    @Test func theSecondReadUnderTheLockRunsNoFableProbeForAnotherModel() throws {
        let (t, base) = try setUp([token("pool-a")]) { $0.fable.probe = true }
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let start = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        try t.fakeProbe("ok.jsonl", now: start)
        try storeAged(t, "pool-a", at: start.addingTimeInterval(-300))
        // The clock runs 12 minutes ahead once the pick holds its lock, so the reading is
        // read again there.
        let lock = t.context.dataRoot.appendingPathComponent("locks/" + Layout.pickLockName)
        var service = base
        service.clock = {
            FileManager.default.fileExists(atPath: lock.path)
                ? start.addingTimeInterval(720) : start
        }
        _ = try service.pick(PickRequest(model: "sonnet", dryRun: true))
        let models = t.fakeLines("models.log")
        #expect(!models.isEmpty)
        #expect(!models.contains("fable"), "\(models)")
    }

    @Test func aPickWhoseChecksFailedDoesNotSayThatNoAccountHasRoom() throws {
        let (t, base) = try setUp([token("pool-a"), token("pool-b")])
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        _ = try t.makeTokenFile(label: "pool-b", secret: Canaries.oauth())
        let start = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        try storeAged(t, "pool-a", at: start.addingTimeInterval(-1_200))
        try storeAged(t, "pool-b", at: start.addingTimeInterval(-1_300))
        try failingProbe(t)
        var service = base
        service.clock = { start }
        let result = try service.pick(PickRequest(dryRun: true))
        #expect(result.label == nil)
        #expect(result.reason.hasPrefix("No account could be checked."), "\(result.reason)")
        #expect(
            result.reason.contains("stale reading, refresh failed: the service answered HTTP 503"))
        #expect(!result.reason.contains("No account has room"))
        #expect(result.reason.count <= 800)

        // An account that is full is refused for its use, and the old words stay.
        try ReadingStore(context: t.context).save(
            Reading(
                readAt: start.addingTimeInterval(-60),
                windows: [
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 10, resetsAt: start.addingTimeInterval(3_600),
                        readAt: start.addingTimeInterval(-60)),
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 99, resetsAt: start.addingTimeInterval(86_400),
                        readAt: start.addingTimeInterval(-60)),
                ]), label: "pool-b")
        let full = try service.pick(PickRequest(dryRun: true))
        #expect(full.reason.hasPrefix("No account has room."), "\(full.reason)")
    }

    @Test func aRunByNameDatesItsLeaseAfterTheSignInCheck() throws {
        let (t, base) = try setUp([login()])
        _ = try HookRecord(context: t.context).readSettings()
        let start = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let calls = t.home.appendingPathComponent(".ab-fake/args.log")
        var service = base
        // Two sign-in checks run before the lock is taken; the one under the lock is the third, so the
        // time moves on only after that one has run.
        service.clock = {
            let seen = (try? String(contentsOf: calls, encoding: .utf8)) ?? ""
            let checks = seen.split(separator: "\n").filter { $0.hasPrefix("auth status") }.count
            return checks >= 3 ? start.addingTimeInterval(40) : start
        }
        _ = try service.prepareRun(label: "main", arguments: [])
        let leases = try LeaseStore(context: t.context).current(
            now: start.addingTimeInterval(40), leaseMinutes: 10)
        #expect(leases.map(\.at) == [start.addingTimeInterval(40)])
    }

    @Test func nothingEligibleExitsTwoShapeWithNoFiles() throws {
        let (t, service) = try setUp([login()]) { $0.picker.limitedAtPercent = 40 }
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(!result.picked)
        let data = try PickResult.encoder().encode(result)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["label", "env", "args", "launchPrefix", "launchArgs", "unsetEnv"] {
            #expect(object[key] is NSNull, "\(key)")
        }
        #expect(object["backgroundOnly"] as? Bool == false)
        #expect(object["schemaVersion"] as? Int == 1)
        #expect(launchFiles(t).isEmpty)
    }

    @Test func aReplyWithoutTheWeeklyUseNeverFreshensTheMainAccount() throws {
        let (t, service) = try setUp([login(role: Role.main)])
        // A stored reading past the age limit, well under the reserve line.
        let now = Date()
        let old = now.addingTimeInterval(-1_200)
        try ReadingStore(context: t.context).save(
            Reading(
                readAt: old,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 40, resetsAt: now.addingTimeInterval(3 * 86_400), readAt: old)
                ]), label: "main")
        // The reply carries the 5-hour use and a weekly entry with no value.
        let seconds = Int(now.timeIntervalSince1970)
        try t.fake(
            "probe.jsonl",
            "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"unifiedWindows\":{"
                + "\"five_hour\":{\"utilization\":0.1,\"resetsAt\":\(seconds + 3_600)},"
                + "\"seven_day\":{\"resetsAt\":\(seconds + 3 * 86_400)}}}}\n")
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(
            result.candidates.map(\.reason).allSatisfy {
                $0.hasPrefix("stale reading, refresh failed")
            })
        #expect(launchFiles(t).isEmpty)
    }

    @Test func aMainAccountWhoseRepliesNeverNameFiveHourIsRefused() throws {
        let (t, service) = try setUp([login(role: Role.main)])
        // Nothing is stored, and the reply carries only the weekly use.
        let seconds = Int(Date().timeIntervalSince1970)
        try t.fake(
            "probe.jsonl",
            "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"status\":\"allowed\","
                + "\"unifiedWindows\":{\"seven_day\":{\"utilization\":0.1,\"resetsAt\":"
                + "\(seconds + 3 * 86_400)}}}}\n")
        let missing = "No 5-hour reading, which the main account needs."
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(result.candidates.map(\.reason) == [missing])
        #expect(result.reason == "No account has room. main: " + missing)
        #expect(launchFiles(t).isEmpty)
        #expect(try LeaseStore(context: t.context).current(now: Date(), leaseMinutes: 600).isEmpty)
        let stored = try #require(try ReadingStore(context: t.context).load(label: "main"))
        #expect(stored.sevenDay?.usedPercent == 10)
        #expect(stored.fiveHour == nil)
    }

    @Test func aPickThatNamesNoPlacedModelSkipsAMainAccountThatRefusesFableLaunches() throws {
        var main = login(role: Role.main)
        main.fable = AccountFable(allowLaunches: false)
        let (t, service) = try setUp([main])
        // Weekly use 10 percent, its reset 3 days out, and a 5-hour window.
        let seconds = Int(Date().timeIntervalSince1970)
        try t.fake(
            "probe.jsonl",
            "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"status\":\"allowed\","
                + "\"unifiedWindows\":{\"five_hour\":{\"utilization\":0.1,\"resetsAt\":"
                + "\(seconds + 3_600)},\"seven_day\":{\"utilization\":0.1,\"resetsAt\":"
                + "\(seconds + 3 * 86_400)}}}}\n")
        let skipped =
            "No account has room. main: Model unknown, and Fable launches not allowed on the main account."
        for request in [PickRequest(dryRun: true), PickRequest(model: "default", dryRun: true)] {
            let result = try service.pick(request)
            #expect(result.label == nil, "\(request.model ?? "none")")
            #expect(result.reason == skipped, "\(request.model ?? "none")")
        }
        let haiku = try service.pick(PickRequest(model: "haiku", dryRun: true))
        #expect(haiku.label == "main")
        #expect(!haiku.reason.contains("Model unknown"))
    }

    @Test func aStoredReadingThatCannotBeReadCountsAsNoFiveHourWindow() throws {
        let missing = "No 5-hour reading, which the main account needs."
        for role in [Role.pool, Role.main] {
            for damage in ["a file that does not decode", "a 5-hour use outside 0 to 100"] {
                let (t, service) = try setUp([login(role: role)])
                let store = ReadingStore(context: t.context)
                let now = Date()
                let weeklyReset = Int(now.timeIntervalSince1970) + 3 * 86_400
                if damage == "a file that does not decode" {
                    try NoFollowWriter(root: t.context.dataRoot).put(
                        Data("{not json".utf8), folders: Layout.readingsFolders,
                        name: Layout.readingName("main"))
                } else {
                    // Stored 20 minutes ago, so the pick probes again.
                    let old = now.addingTimeInterval(-1_200)
                    try store.save(
                        Reading(
                            readAt: old,
                            windows: [
                                WindowName.sevenDay: WindowReading(
                                    usedPercent: 10,
                                    resetsAt: Date(timeIntervalSince1970: Double(weeklyReset)),
                                    readAt: old),
                                WindowName.fiveHour: WindowReading(
                                    usedPercent: 150, resetsAt: now.addingTimeInterval(3_600),
                                    readAt: old),
                            ]), label: "main")
                }
                try t.fake(
                    "probe.jsonl",
                    "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"status\":\"allowed\","
                        + "\"unifiedWindows\":{\"seven_day\":{\"utilization\":0.1,\"resetsAt\":"
                        + "\(weeklyReset)}}}}\n")
                let result = try service.pick(PickRequest(dryRun: true))
                if role == Role.main {
                    #expect(result.label == nil, "\(damage)")
                    #expect(result.candidates.map(\.reason) == [missing], "\(damage)")
                } else {
                    #expect(result.label == "main", "\(damage)")
                    #expect(result.reason.hasSuffix(" 5-hour use unknown."), "\(damage)")
                }
                let stored = try #require(try store.load(label: "main"))
                #expect(stored.fiveHour == nil, "\(damage)")
                #expect(stored.sevenDay?.usedPercent == 10, "\(damage)")
            }
        }
    }

    @Test(arguments: ["null", "6 days out", "2 days out"])
    func aHeldWeeklyWindowNeverKeepsLessUseThanTheReplyGives(weeklyReset: String) throws {
        let (t, service) = try setUp([login(role: Role.main)])
        // Stored 20 minutes ago: 40 percent of the week, resetting in 3 days, well under the
        // reserve line, and 10 percent of the 5 hours.
        let now = Date()
        let seconds = Int(now.timeIntervalSince1970)
        func minute(_ s: Int) -> Date {
            Date(timeIntervalSince1970: (Double(s) / 60).rounded() * 60)
        }
        let old = now.addingTimeInterval(-1_200)
        try ReadingStore(context: t.context).save(
            Reading(
                readAt: old,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 40, resetsAt: minute(seconds + 3 * 86_400), readAt: old),
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 10, resetsAt: minute(seconds + 3_600), readAt: old),
                ]), label: "main")
        // The reply says 95 percent of the week, with no reset time or another one.
        let resets = [
            "null": "null", "6 days out": "\(seconds + 6 * 86_400)",
            "2 days out": "\(seconds + 2 * 86_400)",
        ]
        try t.fake(
            "probe.jsonl",
            "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"unifiedWindows\":{"
                + "\"five_hour\":{\"utilization\":0.1,\"resetsAt\":\(seconds + 3_600)},"
                + "\"seven_day\":{\"utilization\":0.95,\"resetsAt\":\(resets[weeklyReset] ?? "")}}}}\n"
        )
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(result.candidates.first?.reason.hasPrefix("Limited until") == true)
        let stored = try ReadingStore(context: t.context).load(label: "main")
        #expect(stored?.sevenDay?.usedPercent == 95)
        // A reply with no reset time keeps the stored one; another one that is ahead moves it.
        let expected = ["null": 3, "6 days out": 6, "2 days out": 2][weeklyReset] ?? 3
        #expect(stored?.sevenDay?.resetsAt == minute(seconds + expected * 86_400))
        #expect(launchFiles(t).isEmpty)
    }

    /// A probe reply that gives each window its use, from 0 to 1, and its reset time.
    func reply(_ windows: [String: (use: Double, resets: Date)]) -> String {
        let entries = windows.map { name, window in
            "\"\(name)\":{\"utilization\":\(window.use),"
                + "\"resetsAt\":\(Int(window.resets.timeIntervalSince1970))}"
        }
        return "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"unifiedWindows\":{"
            + entries.joined(separator: ",") + "}}}\n"
    }

    /// The service puts the use of a full window back before its reset time, and the replies keep
    /// that time or name a new one.
    @Test(arguments: [WindowName.sevenDay, WindowName.fiveHour], [false, true])
    func aFullAccountThatResetEarlyIsPickedOnlyAtTheSecondLowReply(
        full: String, newReset: Bool
    ) throws {
        var (t, service) = try setUp([login()])
        let start = Date()
        let clock = ClockBox(start)
        service.clock = { clock.now }
        /// A time to the minute, after `part` of the window's length.
        func resets(_ name: String, after part: Double) -> Date {
            let at = start.timeIntervalSince1970 + WindowName.length(of: name) * part
            return Date(timeIntervalSince1970: (at / 60).rounded() * 60)
        }
        let old = start.addingTimeInterval(-1_200)
        var stored = Reading(readAt: old)
        var low: [String: (use: Double, resets: Date)] = [:]
        for name in WindowName.picker {
            stored.windows[name] = WindowReading(
                usedPercent: name == full ? 96 : 20, resetsAt: resets(name, after: 0.5),
                readAt: old)
            low[name] =
                name == full
                ? (0.01, resets(name, after: newReset ? 0.9 : 0.5))
                : (0.2, resets(name, after: 0.5))
        }
        let store = ReadingStore(context: t.context)
        try store.save(stored, label: "main")
        try StatusBuilder.rebuild(context: t.context)
        func limitEvents() throws -> [String] {
            try EventLog(context: t.context).answer(EventsQuery()).events.map(\.type)
                .filter { [EventType.limited, EventType.limitCleared].contains($0) }
        }
        #expect(try limitEvents() == [EventType.limited])
        let before = try store.load(label: "main")?.windows[full]

        try t.fake("probe.jsonl", reply(low))
        let first = try service.pick(PickRequest())
        #expect(first.label == nil)
        #expect(first.candidates.first?.reason.hasPrefix("Limited until") == true)
        let held = try store.load(label: "main")?.windows[full]
        #expect(held?.usedPercent == 96 && held?.resetsAt == before?.resetsAt)
        #expect(held?.readAt == before?.readAt)
        #expect(try limitEvents() == [EventType.limited])

        // The next pick finds that reading too old and probes again.
        clock.advance(1_200)
        let second = try service.pick(PickRequest())
        #expect(second.label == "main", "\(second.reason)")
        let taken = try store.load(label: "main")?.windows[full]
        #expect(taken?.usedPercent == 1 && taken?.resetsAt == low[full]?.resets)
        #expect(try service.pick(PickRequest()).label == "main")
        #expect(try limitEvents() == [EventType.limited, EventType.limitCleared])
    }

    @Test func anAccountWhoseProbeNeverBeganAtTheDeadlineKeepsItsStatus() throws {
        let accounts = (0..<10).map { token("pool-\($0)") }
        let (t, service) = try setUp(accounts) { $0.picker.deadlineSeconds = 1 }
        let store = ReadingStore(context: t.context)
        let old = Date().addingTimeInterval(-7_200)
        for account in accounts {
            _ = try t.makeTokenFile(label: account.label, secret: Canaries.oauth())
            try store.save(
                Reading(
                    readAt: old,
                    windows: [
                        WindowName.sevenDay: WindowReading(
                            usedPercent: 10, resetsAt: Date().addingTimeInterval(86_400 * 3),
                            readAt: old)
                    ]), label: account.label)
        }
        // Every reading is stale and every probe outlasts the deadline, so 8 probes begin and
        // the other 2 accounts wait for a thread until the deadline passes.
        try t.fake("delay", "3")
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(
            result.candidates.allSatisfy { $0.reason.hasPrefix("stale reading, refresh failed") })
        // Let the probes that began end before looking.
        let until = Date().addingTimeInterval(20)
        var starts: [String] = []
        while Date() < until {
            let records = t.fakeLines("spans.log")
            starts = records.filter { $0.hasPrefix("start ") }.map { String($0.dropFirst(6)) }
            if starts.count >= Refresher.maxProbesAtOnce && records.count == 2 * starts.count {
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        let begun = Set(starts)
        #expect(begun.count == Refresher.maxProbesAtOnce)
        // Only a probe that ran is recorded: an error event and check_failed for those, nothing
        // for the accounts whose probe never began.
        let events = try EventLog(context: t.context).answer(EventsQuery()).events
        let errors = Set(events.filter { $0.type == EventType.error }.map(\.label))
        #expect(errors == begun)
        let status = try JSONSerialization.jsonObject(
            with: Data(
                contentsOf: t.context.dataRoot.appendingPathComponent("state/status.json")))
        let rows = (status as? [String: Any])?["accounts"] as? [[String: Any]] ?? []
        #expect(rows.count == accounts.count)
        for row in rows {
            let label = row["label"] as? String ?? ""
            let code = (row["error"] as? [String: Any])?["code"] as? String
            #expect(code == (begun.contains(label) ? "check_failed" : nil), "\(label)")
        }
    }

    @Test func aProbeThatMissesTheDeadlineIsSkippedAsStale() throws {
        let (t, service) = try setUp([token("pool-a"), token("pool-b")]) {
            $0.picker.deadlineSeconds = 1
        }
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        _ = try t.makeTokenFile(label: "pool-b", secret: Canaries.oauth())
        // Both readings are old, so both need a probe, and the fake claude sleeps past the deadline.
        let old = Date().addingTimeInterval(-7_200)
        let store = ReadingStore(context: t.context)
        for label in ["pool-a", "pool-b"] {
            try store.save(
                Reading(
                    readAt: old,
                    windows: [
                        WindowName.sevenDay: WindowReading(
                            usedPercent: 10, resetsAt: Date().addingTimeInterval(86_400 * 3),
                            readAt: old)
                    ]), label: label)
        }
        try t.fake("delay", "4")
        let started = Date()
        let result = try service.pick(PickRequest())
        #expect(Date().timeIntervalSince(started) < 3.5)
        #expect(result.label == nil)
        #expect(result.candidates.count == 2)
        #expect(
            result.candidates.allSatisfy { $0.reason.hasPrefix("stale reading, refresh failed") })
        #expect(launchFiles(t).isEmpty)
    }

    @Test func aLaunchPathThatCannotBeTypedLeavesNoFileAndNoLease() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_in")
        try t.fakeProbe("ok.jsonl")
        var config = Config(accounts: [token("pool-a")])
        config.fable.probe = false
        // A quote in the home folder puts a quote in the launch file path.
        let quoted = t.home.appendingPathComponent("it's")
        try FileManager.default.createDirectory(at: quoted, withIntermediateDirectories: true)
        let context = ToolContext(home: quoted, ambient: [:])
        try FileManager.default.createDirectory(
            at: quoted.appendingPathComponent(".local/bin"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: t.fakePath, to: quoted.appendingPathComponent(".local/bin/claude"))
        try FileManager.default.copyItem(
            at: t.home.appendingPathComponent(".ab-fake"),
            to: quoted.appendingPathComponent(".ab-fake"))
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        let quotedHome = TestHome.wrapping(quoted, fixtures: t.fixtures)
        _ = try quotedHome.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let service = PickService(context: context)
        #expect(throws: ToolError.self) { try service.pick(PickRequest()) }
        #expect(launchFiles(quotedHome).isEmpty)
        let state = context.dataRoot.appendingPathComponent("state")
        #expect(
            !FileManager.default.fileExists(
                atPath: state.appendingPathComponent("leases.json").path))
        // A launcher has no typed string, so the same path works.
        let launcher = try service.pick(PickRequest(caller: .launcher))
        #expect(launcher.label == "pool-a")
    }

    /// The launch file path must pass the folder pattern, as a folder account's folder does, so a
    /// home path with a space, `$(` or a letter outside ASCII gets no typed string. A plain run
    /// passes the path as one argument, so it goes ahead as a launcher pick does.
    @Test(arguments: ["a b", "x$(id)", "caf\u{E9}"])
    func aHomePathOutsideTheFolderPatternGetsNoTypedString(folder: String) throws {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_in")
        try t.fakeProbe("ok.jsonl")
        var config = Config(accounts: [token("pool-a")])
        config.fable.probe = false
        let odd = t.home.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: odd, withIntermediateDirectories: true)
        let context = ToolContext(home: odd, ambient: [:])
        try FileManager.default.createDirectory(
            at: odd.appendingPathComponent(".local/bin"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: t.fakePath, to: odd.appendingPathComponent(".local/bin/claude"))
        try FileManager.default.copyItem(
            at: t.home.appendingPathComponent(".ab-fake"),
            to: odd.appendingPathComponent(".ab-fake"))
        try ConfigStore(context: context).save(config)
        let hooks = HookRecord(context: context)
        try hooks.record(.empty)
        _ = try hooks.readSettings()
        let oddHome = TestHome.wrapping(odd, fixtures: t.fixtures)
        _ = try oddHome.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        let service = PickService(context: context)
        let attempts: [() throws -> Void] = [
            { _ = try service.pick(PickRequest()) },
            { _ = try service.prepareRun(label: "pool-a", arguments: [], printOnly: true) },
        ]
        for attempt in attempts {
            do {
                try attempt()
                Issue.record("a launch path outside the pattern was given out")
            } catch let error as ToolError {
                #expect(error.message.hasPrefix("The launch file path cannot be written safely"))
                #expect(error.message.contains("`agent-balancer run <label>`"), "\(error.message)")
                #expect(error.message.contains("`agent-balancer pick --caller launcher`"))
                #expect(!error.message.contains("Move your home data"))
            }
        }
        #expect(launchFiles(oddHome).isEmpty)
        let state = context.dataRoot.appendingPathComponent("state")
        for file in ["leases.json", "picks.log"] {
            #expect(
                !FileManager.default.fileExists(atPath: state.appendingPathComponent(file).path))
        }
        let run = try service.prepareRun(label: "pool-a", arguments: ["-p", "x"])
        let path = run.arguments.dropFirst().first ?? ""
        #expect(run.arguments == ["--settings", path, "-p", "x"])
        #expect(path.hasPrefix(odd.path + "/") && FileManager.default.fileExists(atPath: path))
        #expect(launchFiles(oddHome).count == 1)
        #expect(run.line.isEmpty)
        let launcher = try service.pick(PickRequest(caller: .launcher))
        #expect(launcher.label == "pool-a")
        #expect(launcher.args?.last?.hasPrefix(odd.path) == true)
    }

    // MARK: Fable

    @Test func aFablePickRunsAFableProbeAndAnotherModelDoesNot() throws {
        let (t, service) = try setUp([token("pool-a")]) { $0.fable.probe = true }
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try t.fakeProbe("ok.jsonl", model: "haiku")
        try t.fakeProbe("fable.jsonl", model: "fable")
        let plain = try service.pick(PickRequest(model: "opus"))
        #expect(plain.label == "pool-a")
        #expect(!t.fakeRecord("models.log").contains("fable"))
        // A model the tool cannot place starts no Fable probe and says the room was not checked.
        for request in [PickRequest(dryRun: true), PickRequest(model: "default", dryRun: true)] {
            let unknown = try service.pick(request)
            #expect(unknown.label == "pool-a", "\(request.model ?? "none")")
            #expect(
                unknown.reason.hasSuffix(" Model unknown, so Fable room not checked."),
                "\(request.model ?? "none")")
            #expect(!t.fakeRecord("models.log").contains("fable"), "\(request.model ?? "none")")
        }
        let fable = try service.pick(PickRequest(model: "fable"))
        #expect(fable.label == "pool-a")
        #expect(t.fakeRecord("models.log").contains("fable"))
        #expect(fable.reason.contains("Fable at least 69% of cap left."))
    }

    @Test func aFableRecheckHappensWhenAllModelsUseRoseByFivePoints() throws {
        let (t, service) = try setUp([token("pool-a")]) { $0.fable.probe = true }
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try t.fakeProbe("ok.jsonl", model: "haiku")
        try t.fakeProbe("fable.jsonl", model: "fable")
        _ = try service.pick(PickRequest(model: "fable"))
        let probes = t.fakeLines("models.log").filter { $0 == "fable" }.count
        #expect(probes == 1)

        let store = ReadingStore(context: t.context)
        var stored = try #require(try store.load(label: "pool-a"))
        // The Fable reading was taken at a lower weekly use, and the last try was 20 minutes ago.
        let weekly = stored.sevenDay?.usedPercent ?? 0
        stored.fable?.weeklyUsedPercentAtRead = weekly - 6
        stored.fableProbedAt = Date().addingTimeInterval(-1_200)
        try store.save(stored, label: "pool-a")
        _ = try service.pick(PickRequest(model: "fable"))
        #expect(t.fakeLines("models.log").filter { $0 == "fable" }.count == 2)
    }

    /// A failed Fable probe counts as the try of the day, but a Fable reading a day old must not
    /// then refuse the account to every Fable pick until tomorrow.
    @Test func aFableReadingADayOldIsProbedAgainTenMinutesAfterAFailedTry() throws {
        let (t, service) = try setUp([token("pool-a")]) { $0.fable.probe = true }
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try t.fakeProbe("ok.jsonl", model: "haiku")
        try t.fakeProbe("fable.jsonl", model: "fable")
        _ = try service.pick(PickRequest(model: "fable"))
        func probes() -> Int { t.fakeLines("models.log").filter { $0 == "fable" }.count }
        #expect(probes() == 1)

        let store = ReadingStore(context: t.context)
        var stored = try #require(try store.load(label: "pool-a"))
        stored.fable?.readAt = Date().addingTimeInterval(-25 * 3_600)
        stored.fableProbedAt = Date().addingTimeInterval(-300)
        stored.fableCheck = FableCheck.failed
        try store.save(stored, label: "pool-a")
        // Tried 5 minutes ago: no probe yet.
        _ = try service.pick(PickRequest(model: "fable"))
        #expect(probes() == 1)

        stored.fableProbedAt = Date().addingTimeInterval(-1_200)
        try store.save(stored, label: "pool-a")
        let again = try service.pick(PickRequest(model: "fable"))
        #expect(again.label == "pool-a", "\(again.reason)")
        #expect(probes() == 2)
    }

    func fableProbes(_ t: TestHome) -> Int {
        t.fakeLines("models.log").filter { $0 == "fable" }.count
    }

    /// A plan whose Fable runs only on usage credits gives no Fable reading, and a worker started
    /// there stops at a question that nobody answers.
    @Test func aFableCheckThatNamesUsageCreditsKeepsTheAccountOutOfFableLaunches() throws {
        let (t, service) = try setUp([token("pool-a")]) { $0.fable.probe = true }
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try t.fakeProbe("low_week.jsonl")
        try t.fakeProbe("usage_credits.jsonl", model: "fable")
        let first = try service.pick(PickRequest(model: "fable"))
        #expect(first.label == nil, "\(first.reason)")
        #expect(first.reason.contains("no Fable reading came back"), "\(first.reason)")
        #expect(fableProbes(t) == 1)
        // The next Fable pick asks nothing again for the rest of the day, and stays out.
        let second = try service.pick(PickRequest(model: "fable"))
        #expect(second.label == nil)
        #expect(fableProbes(t) == 1)
        // Another model never needed Fable.
        #expect(try service.pick(PickRequest(model: "sonnet")).label == "pool-a")
        #expect(fableProbes(t) == 1)

        // A day later the check asks again, and a reading that comes back lets the account in.
        let store = ReadingStore(context: t.context)
        var stored = try #require(try store.load(label: "pool-a"))
        stored.fableProbedAt = Date().addingTimeInterval(-25 * 3_600)
        try store.save(stored, label: "pool-a")
        try t.fakeProbe("fable.jsonl", model: "fable")
        let later = try service.pick(PickRequest(model: "fable"))
        #expect(fableProbes(t) == 2)
        #expect(later.label == "pool-a", "\(later.reason)")
    }

    /// A check that worked and named no Fable limit is the answer of that day. Only a check that
    /// failed is tried again after 10 minutes.
    @Test func aFableCheckThatWorkedWithNoFableLimitIsNotPaidAgainByEveryPick() throws {
        let (t, service) = try setUp([token("pool-a")]) { $0.fable.probe = true }
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try t.fakeProbe("low_week.jsonl")
        try t.fakeProbe("low_week.jsonl", model: "fable")
        let first = try service.pick(PickRequest(model: "fable"))
        #expect(first.label == "pool-a", "\(first.reason)")
        #expect(fableProbes(t) == 1)

        let store = ReadingStore(context: t.context)
        var stored = try #require(try store.load(label: "pool-a"))
        #expect(stored.fable?.source != ReadingSource.probe)
        stored.fableProbedAt = Date().addingTimeInterval(-1_200)
        try store.save(stored, label: "pool-a")
        #expect(try service.pick(PickRequest(model: "fable")).label == "pool-a")
        #expect(fableProbes(t) == 1)
        // The day after it asks again.
        stored.fableProbedAt = Date().addingTimeInterval(-25 * 3_600)
        try store.save(stored, label: "pool-a")
        _ = try service.pick(PickRequest(model: "fable"))
        #expect(fableProbes(t) == 2)
    }

    @Test func aFableCheckThatFailedIsTriedAgainAfterTenMinutesAndKeepsTheEstimate() throws {
        let (t, service) = try setUp([token("pool-a")]) { $0.fable.probe = true }
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try t.fakeProbe("low_week.jsonl")
        try t.fakeProbe("http_503.jsonl", model: "fable")
        let first = try service.pick(PickRequest(model: "fable"))
        #expect(first.label == "pool-a", "\(first.reason)")
        #expect(fableProbes(t) == 1)

        let store = ReadingStore(context: t.context)
        var stored = try #require(try store.load(label: "pool-a"))
        stored.fableProbedAt = Date().addingTimeInterval(-300)
        try store.save(stored, label: "pool-a")
        _ = try service.pick(PickRequest(model: "fable"))
        #expect(fableProbes(t) == 1)
        stored.fableProbedAt = Date().addingTimeInterval(-1_200)
        try store.save(stored, label: "pool-a")
        #expect(try service.pick(PickRequest(model: "fable")).label == "pool-a")
        #expect(fableProbes(t) == 2)
    }

    /// The pick that takes the new week counts no Fable use of the old one, though that reading is
    /// an hour old and not a day. A Fable pick reads the Fable window again, and has the room the
    /// new week guarantees when that probe fails. A pick for another model leaves it unread.
    @Test(arguments: [("fable", true), ("fable", false), ("opus", true)], [false, true])
    func aPickAfterAnEarlyResetCountsNoFableUseOfTheOldWeek(
        pick: (model: String, answers: Bool), newReset: Bool
    ) throws {
        var (t, service) = try setUp([login()]) { $0.fable.probe = true }
        let clock = ClockBox()
        service.clock = { clock.now }
        /// A time to the minute, `seconds` after the start.
        func resets(after seconds: TimeInterval) -> Date {
            let at = clock.now.timeIntervalSince1970 + seconds
            return Date(timeIntervalSince1970: (at / 60).rounded() * 60)
        }
        let old = clock.now.addingTimeInterval(-3_600)
        let (week, five) = (resets(after: 400_000), resets(after: 10_000))
        try ReadingStore(context: t.context).save(
            Reading(
                readAt: old,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 96, resetsAt: week, readAt: old),
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 10, resetsAt: five, readAt: old),
                ],
                fable: FableReading(
                    source: ReadingSource.probe, usedPercent: 100, resetsAt: week, readAt: old,
                    weeklyUsedPercentAtRead: 3), fableProbedAt: old), label: "main")
        let new = newReset ? resets(after: 600_000) : week
        var low: [String: (use: Double, resets: Date)] = [
            WindowName.sevenDay: (0.01, new), WindowName.fiveHour: (0.1, five),
        ]
        try t.fake("probe.jsonl", reply(low))
        low[WindowName.fable] = (0.02, new)
        try t.fake("probe-fable.jsonl", pick.answers ? reply(low) : "not json\n")
        func fableProbes() -> Int { t.fakeLines("models.log").filter { $0 == "fable" }.count }

        #expect(try service.pick(PickRequest(model: "opus")).label == nil)
        #expect(fableProbes() == 0)
        clock.advance(1_200)
        let second = try service.pick(PickRequest(model: pick.model))
        #expect(second.label == "main", "\(second.reason)")
        #expect(fableProbes() == (pick.model == "fable" ? 1 : 0))
        let row = try #require(try StatusBuilder.rebuild(context: t.context)?.accounts.first)
        #expect(!row.warnings.contains { $0.code == StateCode.fableLimited.rawValue })
        if pick.model == "fable" && pick.answers {
            #expect(second.reason.contains("Fable at least 98% of cap left."), "\(second.reason)")
            #expect(row.fable.usedPercent == 2 && row.fable.resetsAt == new)
        } else {
            #expect(row.fable.usedPercent == nil && row.fable.resetsAt == nil)
            #expect(row.fable.guaranteedLeftPercentOfCap == 98)
        }
        if !pick.answers {
            #expect(
                second.reason.contains("Fable room guaranteed at 98% of cap."), "\(second.reason)")
            // The Fable limit stayed full: a pick that finds no Fable reading probes again after
            // the 10 minutes, and the answer then refuses the account.
            clock.advance(660)
            low[WindowName.fable] = (1.0, new)
            try t.fake("probe-fable.jsonl", reply(low))
            let third = try service.pick(PickRequest(model: "fable"))
            #expect(third.label == nil, "\(third.reason)")
            #expect(fableProbes() == 2)
        }
    }

    @Test func aFableReadingFromTheLastDayGetsNoProbeAndAnOlderOneGetsOne() throws {
        let (t, service) = try setUp([token("pool-a")]) { $0.fable.probe = true }
        _ = try t.makeTokenFile(label: "pool-a", secret: Canaries.oauth())
        try t.fakeProbe("ok.jsonl", model: "haiku")
        try t.fakeProbe("fable.jsonl", model: "fable")
        func probes() -> Int { t.fakeLines("models.log").filter { $0 == "fable" }.count }
        // No reading yet: one probe.
        _ = try service.pick(PickRequest(model: "fable"))
        #expect(probes() == 1)
        // A reading from moments ago: no probe.
        _ = try service.pick(PickRequest(model: "fable"))
        #expect(probes() == 1)
        // A reading from two days ago: one probe.
        let store = ReadingStore(context: t.context)
        var stored = try #require(try store.load(label: "pool-a"))
        stored.fableProbedAt = Date().addingTimeInterval(-2 * 86_400)
        try store.save(stored, label: "pool-a")
        _ = try service.pick(PickRequest(model: "fable"))
        #expect(probes() == 2)
    }

    @Test func aNeverLinkedFolderIsSkippedAsNotLinked() throws {
        let folder = Account(label: "f", kind: Kind.folder, role: Role.pool)
        let (t, service) = try setUp([folder])
        let result = try service.pick(PickRequest())
        #expect(result.label == nil)
        #expect(result.candidates.first?.reason == Messages.notLinkedReason("f"))
        #expect(!t.home.path.isEmpty)
    }
}
