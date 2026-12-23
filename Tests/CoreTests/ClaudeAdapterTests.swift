import Foundation
import Testing

@testable import Core

/// Claude Code on the provider layer: every argument vector and environment name of a launch or
/// probe is pinned, and the one place that builds the runner is the only one that does.
@Suite struct ClaudeAdapterTests {
    static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources")

    static func text(_ path: String) throws -> String {
        try String(contentsOf: sources.appendingPathComponent(path), encoding: .utf8)
    }

    let home = URL(fileURLWithPath: "/tmp/ab-adapter-home")
    var folder: URL { home.appendingPathComponent(".agent-balancer/folders/work") }

    func context(_ ambient: [String: String] = [:]) -> ToolContext {
        ToolContext(home: home, ambient: ambient)
    }

    // MARK: Argument vectors

    @Test func everyClaudeProbeAndLaunchVectorIsPinned() {
        let plain = [
            "-p", "Reply with the single word OK.", "--model", "haiku", "--tools", "",
            "--disallowedTools", "mcp__*", "--strict-mcp-config", "--max-turns", "1",
            "--no-session-persistence", "--max-budget-usd", "0.05", "--output-format",
            "stream-json", "--verbose",
        ]
        let config = Config(accounts: [])
        let provider = ClaudeProvider(context: context(), config: config)
        #expect(
            provider.probeArguments(fable: false, config: config, extra: [])
                == plain + ["--safe-mode"])
        #expect(
            provider.probeArguments(
                fable: false, config: config, extra: ["--settings", "/t/x.json"])
                == plain + ["--safe-mode", "--settings", "/t/x.json"])
        var off = config
        off.probe.safeMode = false
        #expect(provider.probeArguments(fable: false, config: off, extra: []) == plain)
        let fable = provider.probeArguments(fable: true, config: config, extra: [])
        #expect(fable.contains("fable") && !fable.contains("haiku"))
        #expect(fable.suffix(1) == ["--safe-mode"])
        #expect(EngineTable.ClaudeCommands.version == ["--version"])
        #expect(EngineTable.ClaudeCommands.authStatusJSON == ["auth", "status", "--json"])
        #expect(EngineTable.ClaudeCommands.authStatusText == ["auth", "status", "--text"])
        #expect(EngineTable.ClaudeCommands.authLogin == ["auth", "login"])
        #expect(EngineTable.ClaudeCommands.setupToken == ["setup-token"])
    }

    @Test func noClaudeCallSiteSpellsItsOwnArgumentList() throws {
        for path in [
            "Core/Readers/AuthStatusReader.swift", "agent-balancer/Commands/Doctor.swift",
            "agent-balancer/Commands/Login.swift", "Core/Runner/ClaudeRunner.swift",
        ] {
            let source = try Self.text(path)
            for literal in [
                "[\"auth\", \"status\"", "[\"--version\"]", "[\"setup-token\"]",
                "[\"auth\", \"login\"]",
            ] {
                #expect(!source.contains(literal), "\(path) \(literal)")
            }
        }
    }

    @Test func aRecipeCarriesExactlyOneSettingsArgumentAndNoOther() throws {
        let file = URL(fileURLWithPath: "/tmp/ab-adapter-home/.agent-balancer/files/a/l-1.json")
        let provider = ClaudeProvider(context: context(), config: nil).with(launchFile: file)
        for kind in [Kind.login, Kind.token] {
            let account = Account(label: "a", kind: kind, role: Role.pool)
            let recipe = try provider.recipe(for: account, caller: nil)
            #expect(recipe.program == .claude)
            #expect(recipe.arguments == ["--settings", file.path])
            #expect(recipe.environment.isEmpty)
        }
        let none = ClaudeProvider(context: context())
        #expect(throws: ToolError.self) {
            _ = try none.recipe(
                for: Account(label: "a", kind: Kind.login, role: Role.pool), caller: nil)
        }
    }

    @Test func aFolderAccountsRecipeSetsOnlyItsFolderVariable() throws {
        let file = URL(fileURLWithPath: "/tmp/ab-adapter-home/.agent-balancer/files/w/l-1.json")
        let ctx = context(["CLAUDE_CONFIG_DIR": "/ambient", "ANTHROPIC_API_KEY": "k"])
        let provider = ClaudeProvider(context: ctx).with(launchFile: file)
        let account = Account(label: "w", kind: Kind.folder, role: Role.pool)
        let dir = try FolderPaths.configDir(context: ctx, label: "w")
        let recipe = try provider.recipe(for: account, caller: nil)
        #expect(recipe.environment == ["CLAUDE_CONFIG_DIR": dir.path])
        #expect(recipe.arguments == ["--settings", file.path])
        #expect(!recipe.unsetNames.contains("CLAUDE_CONFIG_DIR"))
        #expect(recipe.unsetNames.contains("ANTHROPIC_API_KEY"))
        #expect(provider.homeFolder(of: account) == dir)
        let login = Account(label: "w", kind: Kind.login, role: Role.pool)
        #expect(provider.homeFolder(of: login) == nil)
    }

    // MARK: Environment names

    func names(_ env: [String: String]) -> Set<String> { Set(env.keys) }

    @Test func theProbeEnvironmentNamesAreTheAllowlistPlusOnlyTheFolderVariable() {
        let ambient = [
            "USER": "u", "LOGNAME": "u", "LANG": "C", "TMPDIR": "/tmp", "LC_ALL": "C",
            "HTTPS_PROXY": "p", "ANTHROPIC_API_KEY": "k", "CODEX_HOME": "/c", "SECRET": "s",
            ProtectedEnv.configDirVariable: "/ambient",
        ]
        let base: Set<String> = ["PATH", "HOME", "USER", "LOGNAME", "LANG", "TMPDIR", "LC_ALL"]
        let bin = URL(fileURLWithPath: "/opt/homebrew/bin")
        let login = ChildEnvironment.probe(
            spec: EngineTable.claude, context: context(ambient), programFolder: bin,
            configDir: nil, passProxyEnv: false)
        #expect(names(login) == base)
        let proxied = ChildEnvironment.probe(
            spec: EngineTable.claude, context: context(ambient), programFolder: bin,
            configDir: nil, passProxyEnv: true)
        #expect(names(proxied) == base.union(["HTTPS_PROXY"]))
        let own = ChildEnvironment.probe(
            spec: EngineTable.claude, context: context(ambient), programFolder: bin,
            configDir: folder, passProxyEnv: false)
        #expect(names(own) == base.union(["CLAUDE_CONFIG_DIR"]))
        #expect(own["CLAUDE_CONFIG_DIR"] == folder.path)
        let standard = ChildEnvironment.probe(
            spec: EngineTable.claude, context: context(ambient), programFolder: bin,
            configDir: context().defaultClaudeFolder, passProxyEnv: false)
        #expect(names(standard) == base)
    }

    @Test func theSpecAndTheOldEntryPointsGiveTheSameEnvironments() {
        let ambient = ["USER": "u", "TERM": "xterm", "LC_ALL": "C", "FOO": "1"]
        let ctx = context(ambient)
        let bin = URL(fileURLWithPath: "/usr/local/bin")
        for dir in [nil, folder, ctx.defaultClaudeFolder] {
            #expect(
                ChildEnvironment.probe(
                    context: ctx, programFolder: bin, configDir: dir, passProxyEnv: true)
                    == ChildEnvironment.probe(
                        spec: EngineTable.claude, context: ctx, programFolder: bin,
                        configDir: dir, passProxyEnv: true))
            #expect(
                ChildEnvironment.person(context: ctx, configDir: dir)
                    == ChildEnvironment.person(
                        spec: EngineTable.claude, context: ctx, configDir: dir))
        }
        let person = ChildEnvironment.person(context: ctx, configDir: folder)
        #expect(
            names(person) == ["USER", "LOGNAME", "TERM", "LC_ALL", "FOO", "CLAUDE_CONFIG_DIR"])
    }

    @Test func anEngineGetsAtMostItsOwnHomeVariable() throws {
        let ctx = context(["USER": "u"])
        let bin = URL(fileURLWithPath: "/usr/local/bin")
        let codex = try #require(EngineTable.spec(for: Engine.codex))
        let agy = try #require(EngineTable.spec(for: Engine.antigravity))
        let forCodex = ChildEnvironment.probe(
            spec: codex, context: ctx, programFolder: bin, configDir: folder, passProxyEnv: false)
        #expect(forCodex["CODEX_HOME"] == folder.path && forCodex["CLAUDE_CONFIG_DIR"] == nil)
        let standard = ChildEnvironment.probe(
            spec: codex, context: ctx, programFolder: bin,
            configDir: home.appendingPathComponent(".codex"), passProxyEnv: false)
        #expect(standard["CODEX_HOME"] == nil)
        let forAgy = ChildEnvironment.probe(
            spec: agy, context: ctx, programFolder: bin, configDir: folder, passProxyEnv: false)
        #expect(names(forAgy) == ["PATH", "HOME", "USER", "LOGNAME"])
    }

    // MARK: Program check

    @Test func theProgramCheckTakesItsFolderListFromTheTable() {
        let ctx = context()
        #expect(
            ProgramCheck(context: ctx, program: .claude).searchPaths.map(\.path) == [
                home.path + "/.local/bin/claude", "/opt/homebrew/bin/claude",
                "/usr/local/bin/claude",
            ])
        #expect(ProgramCheck(context: ctx).searchPaths.isEmpty)
        #expect(
            Program.codex.searchPaths(home: home).map(\.path) == [
                home.path + "/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
            ])
        #expect(
            Program.agy.searchPaths(home: home).map(\.path) == [
                home.path + "/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy",
            ])
    }

    @Test func claudesChecksAreTheSameWhetherTheRunnerOrTheCheckAsks() throws {
        let t = try TestHome()
        let tool = t.home.appendingPathComponent("bin/tool")
        try FileManager.default.createDirectory(
            at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\n".write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: tool.path)
        let runner = ClaudeRunner(context: t.context)
        let check = ProgramCheck(context: t.context, program: .claude)
        func refusal(_ body: () throws -> Any?) -> String? {
            do {
                _ = try body()
                return nil
            } catch { return (error as? ToolError)?.message }
        }
        let viaRunner = refusal { try runner.lookUpProgram(tool, shown: "~/bin/tool") }
        let viaCheck = refusal { try check.lookUpProgram(tool, shown: "~/bin/tool") }
        #expect(viaRunner != nil && viaRunner == viaCheck)
    }

    // MARK: One place builds the runner

    @Test func theSeamHoldsTheRunnerAndTheKindSeam() {
        let ctx = context()
        let seam = ProviderSeam.make(context: ctx)
        #expect(seam.runner.context.home == home)
        #expect(seam.provider.spec.engine == Engine.claude)
        #expect(seam.handler(for: Kind.login)?.kind == Kind.login)
        #expect(seam.handler(for: Kind.folder)?.kind == Kind.folder)
        #expect(seam.handler(for: Kind.token) == nil)
    }

    @Test func refresherPickServiceAndStatusBuilderAllReachTheSeam() throws {
        for path in [
            "Core/Readings/Refresher.swift", "Core/Picker/PickService.swift",
            "Core/Status/StatusBuilder.swift", "Core/Picker/RunService.swift",
        ] {
            #expect(try Self.text(path).contains("ProviderSeam.make("), "\(path)")
        }
    }

    @Test func onlyTheSeamBuildsAClaudeRunnerInSources() throws {
        let walker = try #require(
            FileManager.default.enumerator(
                at: Self.sources, includingPropertiesForKeys: nil))
        var holders: [String] = []
        for case let url as URL in walker where url.pathExtension == "swift" {
            let source = try String(contentsOf: url, encoding: .utf8)
            if source.contains("ClaudeRunner(context") { holders.append(url.lastPathComponent) }
        }
        #expect(holders == ["ProviderSeam.swift"])
    }

    // MARK: Wrapped reader

    @Test func theProviderGivesTheProbeReadersAnswerUnchanged() throws {
        let t = try TestHome()
        let provider = ClaudeProvider(context: t.context, config: Config(accounts: []))
        let at = Date(timeIntervalSince1970: 1_800_000_000.7)
        for name in ["ok.jsonl", "auth_error.jsonl", "no_event.jsonl", "out_of_range.jsonl"] {
            let url = Self.fixtures.appendingPathComponent(name)
            let out = try String(contentsOf: url, encoding: .utf8)
            let output = RunOutput(
                status: 0, stdout: out, stderr: "", timedOut: false, truncated: false)
            #expect(
                provider.probeResult(output, readAt: at)
                    == ProbeReader.parse(out, readAt: Date(timeIntervalSince1970: 1_800_000_000)),
                "\(name)")
        }
    }

    @Test func aFailedProbeKeepsNoWordOfTheChildsError() throws {
        let t = try TestHome()
        let provider = ClaudeProvider(context: t.context, config: Config(accounts: []))
        let stderr =
            "Plan Zeta"
            + "Nine of person@example.com is not allowed. Organization: Acme Corp Ltd (id 4711)\nmore"
        let output = RunOutput(
            status: 1, stdout: "", stderr: stderr, timedOut: false, truncated: false)
        guard case .failed(let issue) = provider.probeResult(output, readAt: Date()) else {
            Issue.record("expected a failure")
            return
        }
        for word in ["Zeta", "person", "not allowed", "Acme", "4711", "more"] {
            #expect(!issue.text.contains(word), "the text holds \(word)")
        }
    }

    @Test func aFullDiskStillShowsInAFailedProbe() throws {
        let t = try TestHome()
        let provider = ClaudeProvider(context: t.context, config: Config(accounts: []))
        let output = RunOutput(
            status: 1, stdout: "", stderr: "ENOSPC: no space left on device, write\n",
            timedOut: false, truncated: false)
        guard case .failed(let issue) = provider.probeResult(output, readAt: Date()) else {
            Issue.record("expected a failure")
            return
        }
        #expect(issue.text == ProbeReader.diskFull)
    }

    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/probe")
}
