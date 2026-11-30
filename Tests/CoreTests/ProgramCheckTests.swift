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
        #expect(
            runner.clearCommand(path, ownerIsUser: false)
                == check.clearCommand(path, ownerIsUser: false))
        #expect(runner.homeIdentity == check.homeIdentity)
        #expect(runner.typed(path) == check.typed(path))
        #expect(runner.typed(path) == "~/bin/tool")
    }
}
