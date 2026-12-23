import Foundation
import Testing

@testable import Core

/// The sections CONTRACT.md and ORCHESTRATORS.md gain for the pick across engines name the keys
/// the encoders write and the flags `--help` lists, and nothing else.
@Suite struct EnginePickDocTests {
    static let title = "Pick across engines"

    static func section(_ page: String) throws -> String {
        try ReadmeTests.section(title, of: ReadmeTests.read(page))
    }

    /// The first-column names of the table rows of `text`, with the code marks off.
    static func names(_ text: String) -> [String] {
        text.matches(of: /\n\| `([^`]+)` \|/).map { String($0.output.1) }
    }

    static func scopedKeys() throws -> (answer: Set<String>, candidate: Set<String>) {
        var result = PickResult(
            pickedAt: Date(), model: "x", label: "lab", env: [:], args: [], launchPrefix: "",
            launchArgs: "", unsetEnv: nil, backgroundOnly: false, reason: "",
            candidates: [
                CandidateResult(label: "lab", eligible: true, reason: "", engine: "codex")
            ],
            dryRun: false)
        result.schema = PickResult.engineSchema
        result.engine = "codex"
        result.program = "codex"
        let object = try #require(
            try JSONSerialization.jsonObject(with: PickResult.encoder().encode(result))
                as? [String: Any])
        let candidate = try #require((object["candidates"] as? [[String: Any]])?.first)
        return (Set(object.keys), Set(candidate.keys))
    }

    @Test func bothPagesHaveTheSectionAndItsFieldsAreKeysTheSchemaTwoAnswerWrites() throws {
        let keys = try Self.scopedKeys()
        for page in ["docs/CONTRACT.md", "docs/ORCHESTRATORS.md"] {
            let section = try Self.section(page)
            let rows = Self.names(section).filter { !$0.hasPrefix("engines") && $0 != "tasks" }
            #expect(rows.contains("engine") && rows.contains("program"), "\(page)")
            for row in rows {
                if row == "candidates" || row == "candidates[].engine" {
                    #expect(keys.candidate.contains("engine"), "\(page) \(row)")
                } else {
                    #expect(keys.answer.contains(row), "\(page) \(row)")
                }
            }
            #expect(section.contains("`schemaVersion`"), "\(page)")
        }
    }

    @Test func theContractsStatusRowsAreKeysTheStatusEncoderWrites() throws {
        let section = try Self.section("docs/CONTRACT.md")
        let row = EngineAccountStatus(
            label: "a", kind: "login", signIn: "ok", windows: [], allowed: nil, plan: nil,
            vendorVersion: nil, unavailable: EngineUnavailable(code: "c", command: "d"))
        let encoded = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any])
        let prefix = "engines.<engine>.accounts[]."
        let fields = Self.names(section).filter { $0.hasPrefix(prefix) }.map {
            String($0.dropFirst(prefix.count))
        }
        // Only an Antigravity row, whose engine reports per model group, has these two.
        let groupFields: Set<String> = ["modelGroup", "modelGroups"]
        // A row that is not limited does not write `limited`.
        let optionalFields = groupFields.union(["limited"])
        #expect(Set(fields).subtracting(optionalFields) == Set(encoded.keys))
        var grouped = row
        grouped.modelGroup = "g"
        grouped.modelGroups = [EngineGroupStatus(name: "g", windows: [])]
        grouped.limited = EngineLimitedStatus(window: "weekly", resetsAt: nil)
        let groupedKeys = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(grouped))
                as? [String: Any]
        ).keys
        #expect(Set(fields) == Set(groupedKeys))
        let unavailable = try #require(encoded["unavailable"] as? [String: Any])
        #expect(Set(unavailable.keys) == ["code", "command"])
        let document = StatusDocument(
            generatedAt: Date(), banner: nil, accounts: [],
            next: NextStatus(
                all: NextChoice(label: nil, reason: ""), fable: NextChoice(label: nil, reason: "")),
            engines: ["codex": EngineEntryStatus(accounts: [row])], tasks: ["t": ["codex"]])
        let top = try #require(
            try JSONSerialization.jsonObject(with: StatusDocument.encoder().encode(document))
                as? [String: Any])
        #expect(top["engines"] != nil && top["tasks"] != nil)
        #expect(Self.names(section).contains("engines") && Self.names(section).contains("tasks"))
    }

    @Test func theCommandsOfTheSectionsUseFlagsAndKeysTheToolHas() throws {
        let help = try OrchestratorsDocTests.help(["pick"])
        #expect(OrchestratorsDocTests.lists(help, "--engine <engine>"))
        #expect(OrchestratorsDocTests.lists(help, "--task <task>"))
        let setHelp = try OrchestratorsDocTests.help(["config", "set"])
        #expect(setHelp.contains("config set task.<name> claude,codex"))
        for page in ["docs/CONTRACT.md", "docs/ORCHESTRATORS.md"] {
            let section = try Self.section(page)
            #expect(section.contains("pick --json"), "\(page)")
            #expect(section.contains("config set task."), "\(page)")
            #expect(section.contains("--engine") && section.contains("--task"), "\(page)")
        }
    }

    @Test func theSectionsNameTheSevenProtectedVariablesTheRecipeRemoves() throws {
        let contract = try Self.section("docs/CONTRACT.md")
        for name in EnginePick.protectedNames {
            #expect(contract.contains("`\(name)`"), "\(name)")
        }
    }
}
