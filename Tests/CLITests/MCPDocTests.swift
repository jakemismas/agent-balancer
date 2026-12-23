import Foundation
import Testing

@testable import Core

/// CONTRACT.md and ORCHESTRATORS.md describe the MCP server as the code has it: the setup block
/// is the text `mcp --print-config` prints for Homebrew's path, the tools are the two the server
/// lists, each pick input is one its schema names, with the flag it stands for, and the
/// revisions, error codes and limit are the server's.
@Suite struct MCPDocTests {
    static let sections = [
        ("docs/CONTRACT.md", "Serve status and pick over MCP"),
        ("docs/ORCHESTRATORS.md", "Use the MCP server"),
    ]

    static let flags = [
        "model": "--model", "settings": "--settings", "fullLogin": "--full-login",
        "exclude": "--exclude", "dryRun": "--dry-run", "engine": "--engine", "task": "--task",
    ]

    static func section(_ page: String, _ title: String) throws -> String {
        try ReadmeTests.section(title, of: ReadmeTests.read(page))
    }

    @Test func bothPagesShowTheSetupTheToolPrintsForHomebrewsPath() throws {
        let block = "```\n" + MCPSetup.text(program: CLIRunner.fixedPaths[0]) + "```\n"
        for (page, title) in Self.sections {
            let section = try Self.section(page, title)
            #expect(section.contains(block), "\(page)")
            #expect(
                section.contains("run the line once more for each, with CLAUDE_CONFIG_DIR="),
                "\(page)")
            #expect(section.contains("`agent-balancer mcp --print-config` prints the setup"))
            #expect(ReadmeTests.flat(section).contains("writes nothing"), "\(page)")
        }
    }

    /// The pairs of input and flag each page states, in its own form: a list in the contract and
    /// one sentence in the orchestrator page.
    static func statedInputs(_ page: String, _ section: String) -> [String: String] {
        let pairs =
            page.hasSuffix("CONTRACT.md")
            ? section.matches(of: /\n *- `([A-Za-z]+)`: [^`\n]*`(--[a-z-]+)`/).map {
                (String($0.output.1), String($0.output.2))
            }
            : ReadmeTests.flat(section).matches(of: /`([A-Za-z]+)`( \([^)]*\))? for `(--[a-z-]+)`/)
                .map { (String($0.output.1), String($0.output.3)) }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    @Test func bothPagesNameEveryPickInputWithTheFlagItStandsFor() throws {
        #expect(Set(Self.flags.keys) == Set(PickInputs.names))
        for (page, title) in Self.sections {
            let section = try Self.section(page, title)
            #expect(Self.statedInputs(page, section) == Self.flags, "\(page)")
            let flat = ReadmeTests.flat(section)
            #expect(flat.contains("exactly two tools") || flat.contains("exactly these two tools"))
            #expect(flat.contains("`status` takes no input"), "\(page)")
            #expect(flat.contains("`agent-balancer pick --json --caller launcher`"), "\(page)")
            #expect(flat.contains("`isError` true"), "\(page)")
            #expect(flat.contains("never runs a recipe"), "\(page)")
        }
    }

    @Test func aMissingOrWrongInputFailsTheInputCheck() {
        // Planted violations: a page that drops an input, or maps one to another flag.
        let good = "\n- `model`: a string, as `--model`.\n- `task`: a string, as `--task`."
        #expect(
            Self.statedInputs("docs/CONTRACT.md", good) == ["model": "--model", "task": "--task"])
        let wrong = "\n- `model`: a string, as `--task`."
        #expect(Self.statedInputs("docs/CONTRACT.md", wrong) != ["model": "--model"])
        let sentence = "`model` for `--model`, `settings` (a JSON object) for `--settings`"
        #expect(
            Self.statedInputs("docs/ORCHESTRATORS.md", sentence)
                == ["model": "--model", "settings": "--settings"])
    }

    /// The MCP module's entry in the module list of docs/ARCHITECTURE.md: its bullet and the
    /// indented lines under it.
    static func moduleEntry() throws -> String {
        let lines = try ReadmeTests.read("docs/ARCHITECTURE.md").components(separatedBy: "\n")
        let start = try #require(lines.firstIndex { $0.hasPrefix("- **MCP**") })
        let end = lines[(start + 1)...].firstIndex { !$0.hasPrefix("  ") } ?? lines.endIndex
        return lines[start..<end].joined(separator: "\n")
    }

    /// The pick tool's text and each page say that a pick runs the sign-in checks and usage
    /// probes of the `pick` command and that the server never runs the recipe. The tool's text has
    /// the caller start the program the answer names, since a Codex pick names codex, and none of
    /// its text says to start claude.
    @Test func thePickToolAndThePagesSayWhatAPickStartsAndThatTheRecipeNeverRuns() throws {
        let tool = MCPTool.pick.definition
        let description = try #require(tool["description"] as? String)
        let schema = try #require(tool["inputSchema"] as? [String: Any])
        let inputs = try #require(schema["properties"] as? [String: [String: Any]])
        let texts = [description] + inputs.values.compactMap { $0["description"] as? String }
        #expect(texts.count == 1 + PickInputs.names.count)
        #expect(description.contains("Start the program the answer names"))
        for text in texts {
            #expect(!text.lowercased().contains("start claude"), "\(text)")
        }
        var said = [("the pick tool", description)]
        for (page, title) in Self.sections {
            said.append((page, ReadmeTests.flat(try Self.section(page, title))))
        }
        said.append(("docs/ARCHITECTURE.md", ReadmeTests.flat(try Self.moduleEntry())))
        for (place, text) in said {
            #expect(text.contains("runs the same sign-in checks and usage probes"), "\(place)")
            let never =
                text.contains("never runs the recipe") || text.contains("never runs a recipe")
            #expect(never, "\(place)")
        }
    }

    /// A server that runs through an upgrade answers with the rules of its old version, so the
    /// guide's upgrade paragraph and both sections say to restart what uses it.
    @Test func thePagesSayToRestartWhatUsesTheServerAfterAnUpgrade() throws {
        let restart =
            "A running MCP server keeps the version it started with: after an upgrade, restart each chat or client that uses it."
        let install = try Self.section(ReadmeTests.guide, "Install")
        let paragraphs = install.components(separatedBy: "\n\n").map(ReadmeTests.flat)
        let upgrade = try #require(
            paragraphs.first { $0.contains("`brew upgrade agent-balancer`") })
        #expect(upgrade.contains(restart), "\(ReadmeTests.guide)")
        for (page, title) in Self.sections {
            #expect(ReadmeTests.flat(try Self.section(page, title)).contains(restart), "\(page)")
        }
    }

    @Test func theContractNamesTheServersRevisionsCodesAndLimit() throws {
        let section = ReadmeTests.flat(try Self.section("docs/CONTRACT.md", Self.sections[0].1))
        let revisions = MCPServer.revisions
        let listed =
            revisions.dropLast().joined(separator: ", ") + " or " + (revisions.last ?? "")
        #expect(section.contains("when it is \(listed), and with \(revisions[0]) otherwise"))
        #expect(section.contains("`\(MCPServer.revisionKey)`"))
        #expect(section.contains("\"Unsupported protocol version\""))
        #expect(section.contains("longer than \(MCPServer.maxMessageBytes) bytes"))
        let named = Set(section.matches(of: /-32[0-9]{3}/).map { Int(String($0.output)) ?? 0 })
        let codes: [MCPServer.Code] = [
            .parseError, .invalidRequest, .methodNotFound, .invalidParams, .unsupportedRevision,
        ]
        #expect(named == Set(codes.map(\.rawValue)))
        for (code, words) in [
            (-32601, "An unknown method gets -32601"),
            (-32602, "the tool's schema does not allow, gets -32602"),
            (
                -32700,
                "a line that is not JSON, or that nests arrays or objects more than "
                    + "\(BoundedJSON.maxDepth) deep, gets -32700"
            ),
        ] {
            #expect(section.contains(words), "\(code)")
        }
        #expect(section.contains("exits 0 when its input closes"))
        #expect(section.contains("never a vendor home, a config file or another tool's settings"))
    }

    /// The lines name the first fixed path that holds the tool and passes the test of a binary,
    /// and Homebrew's path when none does.
    @Test func theSetupNamesTheFirstFixedPathThatHoldsTheTool() throws {
        let home = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let context = ToolContext(home: home, ambient: [:])
        let missing = home.appendingPathComponent("none/agent-balancer")
        let tool = home.appendingPathComponent("bin/agent-balancer")
        try FileManager.default.createDirectory(
            at: tool.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o755])
        try "#!/bin/sh\n".write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let found = MCPSetup.program(CLIRunner(context: context, candidates: [missing, tool]))
        #expect(found == tool.path)
        let none = MCPSetup.program(CLIRunner(context: context, candidates: [missing]))
        #expect(none == CLIRunner.fixedPaths[0])
        #expect(CLIRunner.fixedPaths[0] == "/opt/homebrew/bin/agent-balancer")
    }

    /// A fixed path whose tool fails the test of a binary is passed over, in either order, and
    /// Homebrew's path stands when no tool passes.
    @Test func theSetupPassesOverARefusedToolInEitherOrder() throws {
        let home = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let context = ToolContext(home: home, ambient: [:])
        func tool(_ folder: String, mode: Int) throws -> URL {
            let url = home.appendingPathComponent("\(folder)/agent-balancer")
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o755])
            try "#!/bin/sh\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
            return url
        }
        let good = try tool("good", mode: 0o755)
        let other = try tool("other", mode: 0o755)
        // Writable by its group, so the test of a binary refuses it.
        let refused = try tool("refused", mode: 0o775)
        func runner(_ paths: [URL]) -> CLIRunner { CLIRunner(context: context, candidates: paths) }
        #expect(runner([refused, good]).lookup().refusal != nil, "the planted tool passed")
        #expect(MCPSetup.program(runner([refused, good])) == good.path)
        #expect(MCPSetup.program(runner([good, refused])) == good.path)
        #expect(MCPSetup.program(runner([good, other])) == good.path)
        #expect(MCPSetup.program(runner([refused])) == CLIRunner.fixedPaths[0])
    }
}
