import Foundation
import Testing

@testable import Core

/// The test of a binary lives in `ProgramCheck`, which names no program, and the runner's own
/// names for it give the same answers.
@Suite struct ProgramCheckTests {
    static let runnerFolder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/Core/Runner")

    func source(_ name: String) throws -> String {
        try String(contentsOf: Self.runnerFolder.appendingPathComponent(name), encoding: .utf8)
    }

    @Test func theMenuAppsLookupBuildsNoClaudeRunner() throws {
        let text = try source("CLIRunner.swift")
        #expect(!text.contains("ClaudeRunner"))
        #expect(text.contains("ProgramCheck(context: context)"))
    }

    @Test func theTestOfABinaryNamesNoProgram() throws {
        #expect(!(try source("ProgramCheck.swift")).lowercased().contains("claude"))
    }

    @Test func theRunnersNamesGiveTheChecksAnswers() throws {
        let t = try TestHome()
        let tool = t.home.appendingPathComponent("bin/tool")
        try FileManager.default.createDirectory(
            at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\n".write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        guard case .found(let facts) = FileFacts.look(tool) else {
            Issue.record("the tool file was not found")
            return
        }
        let runner = ClaudeRunner(context: t.context)
        let check = ProgramCheck(context: t.context)
        let path = tool.path
        #expect(try runner.lookUpProgram(tool, shown: "x")?.realPath == facts.realPath)
        #expect(try check.lookUpProgram(tool, shown: "x")?.realPath == facts.realPath)
        #expect(runner.clearFix(facts) == check.clearFix(facts))
        #expect(runner.modeFix(facts) == check.modeFix(facts))
        #expect(runner.clearFix(facts) != runner.modeFix(facts))
        let id = facts.identity
        #expect(
            runner.clearSentence(path, id, ownerIsUser: true, unlocking: ["uchg"])
                == check.clearSentence(path, id, ownerIsUser: true, unlocking: ["uchg"]))
        for ofFolder in [false, true] {
            #expect(
                runner.uncheckedText("~/bin/tool", .unknown(path: path), ofFolder: ofFolder)
                    == check.uncheckedText("~/bin/tool", .unknown(path: path), ofFolder: ofFolder))
        }
        #expect(
            runner.uncheckedText("~/bin/tool", .policy(path: path), what: "its folder")
                == check.uncheckedText("~/bin/tool", .policy(path: path), what: "its folder"))
        #expect(runner.homeIdentity == check.homeIdentity)
        #expect(runner.typed(path) == check.typed(path))
        #expect(runner.typed(path) == "~/bin/tool")
    }

    /// The runner's names hand every argument on: an owner who is not the user, each lock and the
    /// identity of a file or of the home folder each change the sentence, and the runner's
    /// sentence changes with them.
    @Test func theRunnersNamesHandEveryArgumentOnToTheCheck() throws {
        let t = try TestHome()
        let tool = t.home.appendingPathComponent("bin/tool")
        try FileManager.default.createDirectory(
            at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\n".write(to: tool, atomically: true, encoding: .utf8)
        guard case .found(let facts) = FileFacts.look(tool) else {
            Issue.record("the tool file was not found")
            return
        }
        let runner = ClaudeRunner(context: t.context)
        let check = ProgramCheck(context: t.context)
        let path = tool.path
        let file = facts.identity
        let home = try #require(runner.homeIdentity)
        func both(_ identity: FileFacts.Identity?, _ owner: Bool, _ locks: [String]) -> String {
            let ran = runner.clearSentence(path, identity, ownerIsUser: owner, unlocking: locks)
            #expect(
                ran == check.clearSentence(path, identity, ownerIsUser: owner, unlocking: locks))
            return ran
        }
        let plain = both(file, true, [])
        #expect(plain != both(file, false, []))
        #expect(plain != both(file, true, ["uchg"]))
        #expect(both(file, true, ["uchg"]) != both(file, true, ["uappnd"]))
        #expect(plain != both(home, true, []))
        #expect(plain.contains("chmod -N") && !plain.contains("chflags"))
    }

    /// Each program of the engine table, `agy` included, is looked for only in its three fixed
    /// folders, in order: the install script's and the Homebrew cask's.
    @Test(arguments: Program.allCases)
    func eachProgramIsLookedForOnlyInItsFixedFolders(program: Program) throws {
        let t = try TestHome()
        let name = program.rawValue
        #expect(
            ProgramCheck(context: t.context, program: program).searchPaths.map(\.path) == [
                t.home.path + "/.local/bin/\(name)", "/opt/homebrew/bin/\(name)",
                "/usr/local/bin/\(name)",
            ])
    }

    /// A table of places an `agy` may sit: only a fixed folder is one the lookup tries, and a copy
    /// anywhere else is never found, whatever the path says. The lookup here walks the home's own
    /// fixed folder alone, so it reaches no host folder.
    @Test(
        arguments: [
            (".local/bin/agy", true), ("bin/agy", false), (".npm-global/bin/agy", false),
            ("Downloads/agy", false), ("Applications/Antigravity.app/Contents/MacOS/agy", false),
            (".local/bin/sub/agy", false), (".gemini/antigravity-cli/agy", false),
        ] as [(String, Bool)])
    func agyIsFoundOnlyInAFixedFolder(place: String, fixed: Bool) throws {
        let t = try TestHome()
        let copy = t.home.appendingPathComponent(place)
        try FileManager.default.createDirectory(
            at: copy.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try FileManager.default.copyItem(
            at: t.fixtures.appendingPathComponent("bin/agy"), to: copy)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copy.path)
        let context = t.context(ambient: ["PATH": copy.deletingLastPathComponent().path])
        let searched = ProgramCheck(context: context, program: .agy).searchPaths.map(\.path)
        #expect(searched.contains(copy.path) == fixed, "\(place)")
        let own = [t.home.appendingPathComponent(".local/bin/agy")]
        let found = try? AgyRunner(context: context, candidates: own).locate()
        #expect((found?.path == copy.path) == fixed, "\(place)")
        // A lookup starts nothing.
        #expect(t.fakeLines("agy-args.log").isEmpty)
    }
}
