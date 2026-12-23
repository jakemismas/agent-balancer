import Foundation
import Testing

@testable import Core

@Suite struct ClaudeRunnerTests {
    @Test func resolvesTheFakeInLocalBin() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_in")
        let located = try t.runner.locate()
        #expect(located.path == t.fakePath.path)
        let out = try t.runner.run(arguments: ["--version"])
        #expect(out.status == 0)
        #expect(out.stdout.contains("Claude Code"))
        #expect(t.fakeRecord("args.log").contains("--version"))
    }

    @Test func missingBinaryIsCheckFailed() throws {
        let t = try TestHome()
        let runner = ClaudeRunner(context: t.context, candidates: [t.fakePath])
        #expect(throws: ToolError.self) { try runner.locate() }
        do {
            _ = try runner.run(arguments: ["--version"])
            Issue.record("expected a throw")
        } catch let error as ToolError {
            #expect(error.code == .checkFailed)
            #expect(
                error.message
                    == "The claude program was not found in ~/.local/bin, /opt/homebrew/bin or /usr/local/bin. Install Claude Code, or link it into ~/.local/bin, then run this command again."
            )
        }
        for program in [Program.codex, .agy] {
            let other = ClaudeRunner(context: t.context, candidates: [t.fakePath], program: program)
            #expect(throws: ToolError.self) { try other.locate() }
            do { _ = try other.locate() } catch let error as ToolError {
                #expect(
                    error.message.hasSuffix(
                        "Install \(program.rawValue), or link it into ~/.local/bin, then run this command again."
                    ))
            }
        }
    }

    @Test func missingCodexNamesOneInstallSentenceAndTheCommandToRun() throws {
        let t = try TestHome()
        let runner = CodexRunner(context: t.context, candidates: [t.fakePath])
        do {
            _ = try runner.locate()
            Issue.record("expected a throw")
        } catch let error as ToolError {
            #expect(error.message.components(separatedBy: "Install").count == 2)
            #expect(!error.message.contains("link it into"))
            #expect(!error.message.contains("this command again"))
            #expect(error.message.contains("`agent-balancer refresh`"))
            #expect(error.message.hasPrefix("The codex program was not found in ~/.local/bin"))
        }
    }

    /// Given agy's lookup, this runner finds the program but starts it for nothing: a run and an
    /// attached start each refuse before anything starts, whatever the arguments.
    @Test func neverStartsAgyThroughItsLookup() throws {
        let t = try TestHome()
        let agy = t.home.appendingPathComponent(".local/bin/agy")
        try FileManager.default.createDirectory(
            at: agy.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try FileManager.default.copyItem(at: t.fixtures.appendingPathComponent("bin/agy"), to: agy)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agy.path)
        // The test's own home, so a start that slipped through would record itself there.
        let context = t.context(ambient: ["HOME": t.home.path])
        let runner = ClaudeRunner.locating(.agy, context: context, candidates: [agy])
        #expect(try runner.locate().path == agy.path)
        #expect(throws: ToolError.self) {
            try runner.run(arguments: EngineTable.AgyCommands.usage, timeout: 5)
        }
        #expect(throws: ToolError.self) {
            try runner.launchAttached(spec: EngineTable.antigravity, arguments: [], configDir: nil)
        }
        #expect(t.fakeLines("agy-args.log").isEmpty)
    }

    /// A program that passes the lookup and cannot be started: the text names its path and the
    /// system's reason, and the next step.
    @Test func aStartThatFailsNamesThePathTheReasonAndTheNextStep() throws {
        let t = try TestHome()
        try t.installFake()
        try Data("#!/nonexistent/interpreter\n".utf8).write(to: t.fakePath)
        do {
            _ = try t.runner.launchAttached(arguments: [])
            Issue.record("expected a throw")
        } catch let error as ToolError {
            #expect(error.code == .checkFailed)
            #expect(error.message.hasPrefix("Could not start claude."))
            #expect(error.message.contains(t.fakePath.path))
            #expect(error.message.contains("`claude --version`"))
            #expect(error.message.contains("`claude update`"))
        }
    }

    /// The two ways a check starts a program give the text of `run`: the path, the system's reason
    /// and the next step.
    @Test func aCheckThatCannotStartItsProgramSaysWhatRunSays() throws {
        let t = try TestHome()
        try t.installFake()
        try Data("#!/nonexistent/interpreter\n".utf8).write(to: t.fakePath)
        let expected = Messages.couldNotStart(
            "claude", path: t.fakePath.path,
            reason: "The operation couldn\u{2019}t be completed. No such file or directory")
        func said(_ body: () throws -> Void) -> String {
            do {
                try body()
                return "no throw"
            } catch let error as ToolError {
                return error.message
            } catch {
                return "\(error)"
            }
        }
        let env = ["HOME": t.home.path, "PATH": "/usr/bin:/bin"]
        let single = said {
            _ = try ChildProcess.run(
                executable: t.fakePath, program: "claude", arguments: [], environment: env,
                workingDirectory: t.home, timeout: 5, outputCap: 1_024, inheritInput: false,
                rawOutput: nil)
        }
        let exchange = said {
            _ = try ChildExchange.run(
                executable: t.fakePath, program: "claude", arguments: [], environment: env,
                workingDirectory: t.home, requests: [Data("{}".utf8)],
                responseID: .control("r1"), timeout: 5, outputCap: 1_024)
        }
        let start = "Could not start claude. The file at \(t.fakePath.path) did not start: "
        #expect(single.hasPrefix(start))
        #expect(single.contains("`claude --version`"))
        #expect(single == exchange)
        #expect(single == expected, "\(single)")
    }

    /// Eight copies of the tool above a check stop it with a text that names the program; seven
    /// do not.
    @Test func aCheckBelowEightCopiesOfTheToolIsRefusedAndNamesTheProgram() throws {
        let t = try TestHome()
        try t.installFake()
        try ClaudeRunner.refuseNested(t.fakePath, above: 7)
        do {
            try ClaudeRunner.refuseNested(t.fakePath, above: 8)
            Issue.record("expected a throw")
        } catch let error as ToolError {
            #expect(error.code == .checkFailed)
            #expect(error.message.contains(t.fakePath.path))
            #expect(error.message.contains("starts agent-balancer again"))
            #expect(error.message.contains("by its full path"))
            #expect(error.message.contains("~/.local/bin/claude"))
        }
    }

    @Test func refusesAGroupWritableBinary() throws {
        let t = try TestHome()
        try t.installFake()
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o775], ofItemAtPath: t.fakePath.path)
        do {
            _ = try t.runner.locate()
            Issue.record("expected a refusal")
        } catch let error as ToolError {
            #expect(error.code == .checkFailed)
        }
    }

    @Test func refusesAWritableLocalBinFolder() throws {
        let t = try TestHome()
        try t.installFake()
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o777],
            ofItemAtPath: t.home.appendingPathComponent(".local/bin").path)
        #expect(throws: ToolError.self) { try t.runner.locate() }
    }

    /// A mode that group or others can write names group and the `chmod` that clears it.
    @Test(arguments: [0o775, 0o757]) func aWritableBinaryIsRefusedWithItsFix(mode: Int) throws {
        let t = try TestHome()
        try t.installFake()
        try FileManager.default.setAttributes(
            [.posixPermissions: mode], ofItemAtPath: t.fakePath.path)
        do {
            _ = try t.runner.locate()
            Issue.record("expected a refusal")
        } catch let error as ToolError {
            #expect(error.message.contains("not writable by group or others"))
            #expect(error.message.contains("Run `chmod go-w "))
            #expect(error.message.contains("~/.local/bin/claude"))
            #expect(error.message.hasSuffix("in Terminal."))
        }
    }

    @Test func aWritableLocalBinFolderIsRefusedWithItsFix() throws {
        let t = try TestHome()
        try t.installFake()
        let folder = t.home.appendingPathComponent(".local/bin")
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: folder.path)
        do {
            _ = try t.runner.locate()
            Issue.record("expected a refusal")
        } catch let error as ToolError {
            #expect(error.message.contains("not writable by group or others"))
            #expect(error.message.contains("Run `chmod go-w ~/.local/bin`"))
        }
    }

    @Test func aSymlinkedFakeMayChangeTargetBetweenRunsWithoutAFailure() throws {
        let t = try TestHome()
        try t.installFake()
        let real1 = t.home.appendingPathComponent("v1/claude")
        let real2 = t.home.appendingPathComponent("v2/claude")
        for real in [real1, real2] {
            try FileManager.default.createDirectory(
                at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: t.fakePath, to: real)
        }
        try FileManager.default.removeItem(at: t.fakePath)
        try FileManager.default.createSymbolicLink(at: t.fakePath, withDestinationURL: real1)
        let first = try t.runner.run(arguments: ["--version"])
        try FileManager.default.removeItem(at: t.fakePath)
        try FileManager.default.createSymbolicLink(at: t.fakePath, withDestinationURL: real2)
        let second = try t.runner.run(arguments: ["--version"])
        #expect(first.status == 0 && second.status == 0)
        #expect(try t.runner.locate().path == t.fakePath.path)
    }

    @Test func childSeesOnlyAllowlistedNames() throws {
        let t = try TestHome()
        try t.installFake()
        var ambient: [String: String] = [
            "CLAUDE_CONFIG_DIR": "/ambient", ProtectedEnv.tokenVariable: Canaries.oauth(),
            "ANTHROPIC_API_KEY": Canaries.apiKey(), "ANTHROPIC_BASE_URL": "u",
            "CLAUDE_CODE_USE_BEDROCK": "1", "CLAUDE_CODE_USE_VERTEX": "1",
            "AB_CANARY": Canaries.oauth(), "HTTPS_PROXY": "p", "SSH_AUTH_SOCK": "/s",
            "EDITOR": "vi", "PATH": "/evil",
        ]
        ambient["USER"] = "me"
        let runner = ClaudeRunner(context: t.context(ambient: ambient))
        _ = try runner.run(arguments: ["--version"])
        let seen = Set(
            t.fakeRecord("env-names.txt").split(separator: "\n").map(String.init))
        // The shell the fake runs in adds these on its own.
        let shellAdded: Set<String> = ["PWD", "SHLVL", "_", "OLDPWD"]
        let allowed: Set<String> = ["PATH", "HOME", "USER", "LOGNAME", "LANG", "TMPDIR"]
        #expect(seen.subtracting(shellAdded).isSubset(of: allowed), "saw \(seen)")
        #expect(seen.isSuperset(of: ["USER", "LOGNAME"]), "saw \(seen)")
        #expect(
            t.fakeRecord("config-dir.txt").trimmingCharacters(in: .whitespacesAndNewlines)
                == "unset")
    }

    @Test func configDirIsSetOnlyForANonDefaultFolder() throws {
        let t = try TestHome()
        try t.installFake()
        let other = t.home.appendingPathComponent("acct/.claude")
        _ = try t.runner.run(arguments: ["--version"], configDir: other)
        #expect(
            t.fakeRecord("config-dir.txt").trimmingCharacters(in: .whitespacesAndNewlines)
                == other.path)
        _ = try t.runner.run(arguments: ["--version"], configDir: t.context.defaultClaudeFolder)
        #expect(
            t.fakeRecord("config-dir.txt").trimmingCharacters(in: .whitespacesAndNewlines)
                == "unset")
    }

    @Test func personEnvironmentDropsProtectedNamesAndKeepsTerm() throws {
        let t = try TestHome()
        try t.installFake()
        let ambient = [
            "HOME": t.home.path, "PATH": "/usr/bin:/bin", "TERM": "xterm", "SSH_AUTH_SOCK": "/s",
            "ANTHROPIC_API_KEY": Canaries.apiKey(),
            "CLAUDE_CONFIG_DIR": "/ambient",
        ]
        let runner = ClaudeRunner(context: t.context(ambient: ambient))
        _ = try runner.run(arguments: ["--version"], environment: .person)
        let seen = Set(t.fakeRecord("env-names.txt").split(separator: "\n").map(String.init))
        #expect(seen.contains("TERM") && seen.contains("SSH_AUTH_SOCK"))
        #expect(!seen.contains("ANTHROPIC_API_KEY") && !seen.contains("CLAUDE_CONFIG_DIR"))
    }

    @Test func aClaudeRunChildGetsExactlyTheNamesTheRuleAllows() throws {
        let t = try TestHome()
        try t.installFake()
        var ambient = [
            "HOME": t.home.path, "PATH": "/usr/bin:/bin", "TERM": "xterm", "EDITOR": "vi",
            "ANTHROPIC_API_KEY": Canaries.apiKey(), "ANTHROPIC_AUTH_TOKEN": "planted",
            ProtectedEnv.tokenVariable: Canaries.oauth(),
        ]
        for name in ChildEnvironmentTests.sevenNames { ambient[name] = "planted" }
        let runner = ClaudeRunner(context: t.context(ambient: ambient))
        _ = try runner.run(arguments: ["--version"], environment: .person)
        let seen = Set(t.fakeRecord("env-names.txt").split(separator: "\n").map(String.init))
        let shellAdded: Set<String> = ["PWD", "SHLVL", "_", "OLDPWD"]
        // Another vendor's keys pass; Claude's credentials and every ambient home variable do not.
        #expect(
            seen.subtracting(shellAdded) == [
                "HOME", "PATH", "USER", "LOGNAME", "TERM", "EDITOR", "OPENAI_API_KEY",
                "CODEX_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY",
            ], "saw \(seen)")
    }

    @Test func timeoutEndsTheChild() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fake("delay", "10")
        let started = Date()
        let out = try t.runner.run(arguments: ["--version"], timeout: 1)
        #expect(out.timedOut)
        #expect(Date().timeIntervalSince(started) < 8)
    }

    @Test func outputIsCappedAndScrubbedAsAWholeBuffer() throws {
        let t = try TestHome()
        try t.installFake()
        let secret = Canaries.oauth()
        let padding = String(repeating: "x ", count: 2040)
        try t.fake("auth.json", padding + secret + "\n" + String(repeating: "y", count: 5000))
        let out = try t.runner.run(arguments: ["auth", "status"], outputCap: 4200)
        #expect(out.truncated)
        #expect(out.stdout.utf8.count <= 4300)
        #expect(!out.stdout.contains(secret))
        #expect(!out.stdout.contains("sk-" + "ant-"))
    }

    @Test func stderrGetsBothScrubPasses() throws {
        let t = try TestHome()
        try t.installFake()
        let mail = Canaries.email()
        let secret = Canaries.apiKey()
        try t.fake("stderr.txt", "oops \(mail) \(secret) \(Canaries.homePath())\n")
        let out = try t.runner.run(arguments: ["--version"])
        #expect(!out.stderr.contains(mail))
        #expect(!out.stderr.contains(secret))
        #expect(!out.stderr.contains("/Users/pat"))
    }

    @Test func probeFormCarriesSafeModeOnlyWhenOn() {
        #expect(ProbeForm.arguments(safeMode: true).contains("--safe-mode"))
        #expect(!ProbeForm.arguments(safeMode: false).contains("--safe-mode"))
        #expect(ProbeForm.arguments(safeMode: false).contains("--strict-mcp-config"))
    }

    @Test func unknownOptionIsCheckFailedWithScrubbedText() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fake("unknown-option", "1")
        let out = try t.runner.run(arguments: ProbeForm.arguments(safeMode: true))
        let issue = ProbeForm.failure(for: out)
        #expect(issue?.code == .checkFailed)
        #expect(issue?.text.contains("unknown option") == true)
    }

    @Test func noCodePathBuildsAShellCommand() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/Core/Runner/ClaudeRunner.swift"),
            encoding: .utf8)
        #expect(!source.contains("/bin/sh"))
        #expect(!source.contains("/bin/bash"))
        #expect(!source.contains("\"-c\""))
        #expect(source.contains("proc.arguments = arguments"))
    }
}
