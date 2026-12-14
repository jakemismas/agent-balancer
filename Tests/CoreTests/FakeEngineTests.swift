import Foundation
import Testing

@testable import Core

/// Fake `codex` and `agy` sit beside the fake `claude`, in a temporary home only. No test starts a
/// vendor's program: each one starts a fake, and these tests assert which file the lookup chose.
@Suite struct FakeEngineTests {
    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    /// Names a shell adds to its own environment, which no caller sets.
    static let shellNames: Set<String> = ["PWD", "SHLVL", "_", "OLDPWD"]

    /// Every name a vendor program or the tool could inherit that must never reach a child.
    static let plantedNames = [
        "CLAUDE_CONFIG_DIR", "CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY", "GEMINI_API_KEY",
        "GOOGLE_API_KEY", "XAI_API_KEY", "ANTHROPIC_API_KEY", "CLAUDE_CODE" + "_OAUTH_TOKEN",
    ]

    static func fake(_ program: Program, in home: URL) throws -> URL {
        let bin = home.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(
            at: bin, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = bin.appendingPathComponent(program.rawValue)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(
            at: fixtures.appendingPathComponent("bin/\(program.rawValue)"), to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        return target
    }

    static func record(_ home: URL, _ name: String) -> [String] {
        let text =
            (try? String(
                contentsOf: home.appendingPathComponent(".ab-fake/\(name)"), encoding: .utf8))
            ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    /// The path by the system's own resolution, which keeps `/private` where Foundation drops it.
    static func real(_ url: URL) -> String {
        guard let resolved = realpath(url.path, nil) else { return url.path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// The programs the table gives no search folders yet, so no runner resolves them. A change
    /// that gives one search folders must take it out of this set, and from then on the resolution
    /// test below resolves its planted fake first.
    static let withoutSearchFolders: Set<Program> = [.codex, .agy]

    /// What the runner's lookup finds for `program`: the first of its fixed folders that holds a
    /// program passing the check, as `ClaudeRunner` and every later runner walk them.
    static func resolve(_ program: Program, context: ToolContext) throws -> URL? {
        let check = ProgramCheck(context: context, program: program)
        for candidate in check.searchPaths
        where try check.lookUpProgram(candidate, shown: program.rawValue) != nil {
            return candidate
        }
        return nil
    }

    static func identityLog(_ program: Program) -> String {
        program == .claude ? "claude-identity.log" : "\(program.rawValue)-identity.log"
    }

    static func envNamesFile(_ program: Program) -> String {
        program == .claude ? "env-names.txt" : "\(program.rawValue)-env-names.txt"
    }

    /// Runs the fake of `program` the way the runner starts a child, with the probe environment
    /// of its engine over an ambient that holds every planted name.
    static func start(
        _ program: Program, spec: EngineSpec, context: ToolContext, exe: URL, account: URL?
    ) throws -> RunOutput {
        let env = ChildEnvironment.probe(
            spec: spec, context: context, programFolder: exe.deletingLastPathComponent(),
            configDir: account, passProxyEnv: false)
        return try ChildProcess.run(
            executable: exe, program: program.rawValue, arguments: ["--version"],
            environment: env, workingDirectory: context.home, timeout: 20, outputCap: 65536,
            inheritInput: false, rawOutput: nil)
    }

    @Test(arguments: Program.allCases)
    func theRunnerResolvesTheFakeInTheTemporaryHomeAndNoRealProgram(program: Program) throws {
        let t = try TestHome()
        let exe = try Self.fake(program, in: t.home)
        let context = t.context
        let check = ProgramCheck(context: context, program: program)
        let paths = check.searchPaths
        #expect(
            Self.withoutSearchFolders.contains(program) == paths.isEmpty,
            "\(program): the set of programs without search folders is out of date")
        let resolved = try Self.resolve(program, context: context)
        if paths.isEmpty {
            // Nothing resolves while the program has no folders, fake planted or not.
            #expect(resolved == nil, "\(program) resolved with no search folders")
        } else {
            // The fake is the first place the lookup tries, so no host program can come before it.
            #expect(paths.first?.path == exe.path, "\(program): the home folder is not first")
            #expect(resolved?.path == exe.path, "\(program) did not resolve its fake")
        }
        let facts = try #require(try check.lookUpProgram(exe, shown: program.rawValue))
        let home = Self.real(t.home)
        #expect(facts.realPath.hasPrefix(home + "/"), "outside: \(facts.realPath) vs \(home)")
        if program == .claude {
            #expect(try ClaudeRunner(context: context).locate().path == exe.path)
        }
        let spec = try #require(EngineTable.specs.first { $0.program == program })
        let out = try Self.start(program, spec: spec, context: context, exe: exe, account: nil)
        #expect(out.status == 0, "\(out.stderr)")
        let ran = Self.record(t.home, Self.identityLog(program))
        #expect(ran.count == 1)
        let started = try #require(ran.first)
        // The path the fake was started by is the one in the temporary home.
        #expect(Self.real(URL(fileURLWithPath: started)) == Self.real(exe))
        let marker = program == .claude ? "Claude Code" : "fake"
        #expect(out.stdout.contains(marker))
    }

    @Test func aProgramFoundOutsideTheFixedFoldersIsNeverRun() throws {
        let t = try TestHome()
        // The decoys sit outside the temporary home, as a real program in a host folder would,
        // and the ambient path points at them.
        let decoyFolder = TestHome.temporaryFolder
            .appendingPathComponent("ab-decoy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: decoyFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: decoyFolder) }
        let marker = decoyFolder.appendingPathComponent("decoy-ran")
        let context = t.context(ambient: ["PATH": decoyFolder.path])
        #expect(!Self.real(decoyFolder).hasPrefix(Self.real(t.home) + "/"))
        for program in Program.allCases {
            let decoy = decoyFolder.appendingPathComponent(program.rawValue)
            try "#!/bin/sh\ntouch '\(marker.path)'\n".write(
                to: decoy, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: decoy.path)
            let paths = program.searchPaths(home: t.home).map(\.path)
            #expect(!paths.contains(decoy.path), "\(program)")
            for path in paths {
                let allowed = [
                    t.home.appendingPathComponent(".local/bin/").path, "/opt/homebrew/bin/",
                    "/usr/local/bin/",
                ]
                #expect(allowed.contains { path.hasPrefix($0) }, "\(program)")
            }
            // With the fake planted first in the home, or no folders at all, the lookup ends at
            // the fake or at nothing: never at a decoy, and never at a host program.
            let fake = try Self.fake(program, in: t.home)
            let found = try Self.resolve(program, context: context)
            let expected: String? = paths.isEmpty ? nil : fake.path
            #expect(found?.path == expected, "\(program)")
        }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test(arguments: Program.allCases)
    func aFakeGetsOnlyTheAllowlistAndItsOwnEnginesHomeVariable(program: Program) throws {
        let t = try TestHome()
        let exe = try Self.fake(program, in: t.home)
        let spec = try #require(EngineTable.specs.first { $0.program == program })
        var ambient = ["USER": "someone", "LANG": "C"]
        for name in Self.plantedNames { ambient[name] = "planted-value" }
        let context = t.context(ambient: ambient)
        let account = t.home.appendingPathComponent(".agent-balancer/engines/\(spec.engine)/a")
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: true)
        let out = try Self.start(program, spec: spec, context: context, exe: exe, account: account)
        #expect(out.status == 0)
        let received = Set(Self.record(t.home, Self.envNamesFile(program))).subtracting(
            Self.shellNames)
        var expected: Set<String> = ["HOME", "PATH", "USER", "LANG"]
        if let variable = spec.homeVariable { expected.insert(variable) }
        #expect(received == expected, "\(received.sorted())")
        // The one home variable it got names the account's folder, never the planted value.
        if spec.homeVariable != nil {
            let fileName = program == .claude ? "config-dir.txt" : "\(program.rawValue)-home.txt"
            if program == .claude || program == .codex {
                #expect(Self.record(t.home, fileName).first == account.path)
            }
        }
    }

    @Test func eachFakeAnswersTheReplyTheTestStagedAndNothingElse() throws {
        let t = try TestHome()
        let reads: [(Program, [String])] = [
            (.codex, EngineTable.CodexCommands.appServer), (.agy, EngineTable.AgyCommands.usage),
        ]
        for (program, arguments) in reads {
            let exe = try Self.fake(program, in: t.home)
            try FileManager.default.createDirectory(
                at: t.home.appendingPathComponent(".ab-fake"), withIntermediateDirectories: true)
            try "staged-reply\n".write(
                to: t.home.appendingPathComponent(".ab-fake/\(program.rawValue)-stdout.txt"),
                atomically: true, encoding: .utf8)
            let spec = try #require(EngineTable.specs.first { $0.program == program })
            var env = ChildEnvironment.probe(
                spec: spec, context: t.context, programFolder: exe.deletingLastPathComponent(),
                configDir: nil, passProxyEnv: false)
            env["HOME"] = t.home.path
            let version = try ChildProcess.run(
                executable: exe, program: program.rawValue, arguments: ["--version"],
                environment: env, workingDirectory: t.home, timeout: 20, outputCap: 65536,
                inheritInput: false, rawOutput: nil)
            #expect(version.stdout.contains("fake") && !version.stdout.contains("staged-reply"))
            let other = try ChildProcess.run(
                executable: exe, program: program.rawValue,
                arguments: arguments,
                environment: env, workingDirectory: t.home, timeout: 20, outputCap: 65536,
                inheritInput: false, rawOutput: nil)
            #expect(other.stdout.contains("staged-reply"))
        }
    }
}
