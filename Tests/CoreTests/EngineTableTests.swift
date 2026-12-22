import Foundation
import Testing

@testable import Core

/// The engine table is constants only. These pin the program set and every argument list, so a
/// change to either is a visible edit of this file.
@Suite struct EngineTableTests {
    @Test func theProgramSetIsClaudeCodexAndAgy() {
        #expect(Set(Program.allCases.map(\.rawValue)) == ["claude", "codex", "agy"])
        #expect(Program.allCases.count == 3)
    }

    @Test func theEngineNamesAreClaudeCodexAndAntigravity() {
        #expect(Engine.all == ["claude", "codex", "antigravity"])
        #expect(EngineTable.specs.map(\.engine) == Engine.all)
    }

    @Test func eachProgramsArgumentListsArePinned() {
        #expect(
            EngineTable.commands(of: .claude) == [
                "version": ["--version"],
                "authStatusJSON": ["auth", "status", "--json"],
                "authStatusText": ["auth", "status", "--text"],
                "authLogin": ["auth", "login"],
                "setupToken": ["setup-token"],
                "trustReport": [
                    "--setting-sources", "user", "workspace-trust", "--json", "--trust-only",
                ],
                "trustExchange": [
                    "-p", "--output-format", "stream-json", "--input-format", "stream-json",
                    "--verbose", "--setting-sources", "user", "--strict-mcp-config",
                    "--no-session-persistence", "--safe-mode",
                ],
            ])
        #expect(
            EngineTable.commands(of: .codex) == [
                "version": ["--version"], "appServer": ["app-server"], "login": ["login"],
                "logout": ["logout"],
            ])
        #expect(
            EngineTable.commands(of: .agy) == [
                "version": ["--version"], "usage": ["usage", "--json"],
            ])
    }

    @Test func noArgumentCarriesAPathAPlaceholderOrASettingsFlag() {
        for program in Program.allCases {
            for (name, arguments) in EngineTable.commands(of: program) {
                for argument in arguments {
                    #expect(!argument.contains("/"), "\(program) \(name)")
                    #expect(!argument.contains("$"), "\(program) \(name)")
                    #expect(argument != "--settings", "\(program) \(name)")
                }
            }
        }
    }

    @Test func theUsageReadsAreTheOnlyOnesThatCostAnything() {
        // agy usage runs only on a person's Refresh.
        #expect(EngineTable.spec(for: Engine.antigravity)?.readPolicy == .personOnly)
        #expect(
            EngineTable.spec(for: Engine.claude)?.readPolicy == .background(minAgeMinutes: 60))
        #expect(
            EngineTable.spec(for: Engine.codex)?.readPolicy == .background(minAgeMinutes: 60))
    }

    @Test func eachEnginesProgramHomeVariableAndKinds() throws {
        let claude = try #require(EngineTable.spec(for: Engine.claude))
        #expect(claude.program == .claude && claude.homeVariable == "CLAUDE_CONFIG_DIR")
        #expect(claude.kinds == ["login", "token", "folder"])
        let codex = try #require(EngineTable.spec(for: Engine.codex))
        #expect(codex.program == .codex && codex.homeVariable == "CODEX_HOME")
        #expect(codex.kinds == ["login", "folder"])
        let agy = try #require(EngineTable.spec(for: Engine.antigravity))
        #expect(agy.program == .agy && agy.homeVariable == nil)
        #expect(agy.kinds == ["login"])
    }

    @Test func theClaudeHomeVariableIsTheOneTheEnvironmentRulesProtect() {
        #expect(
            EngineTable.spec(for: Engine.claude)?.homeVariable == ProtectedEnv.configDirVariable)
    }

    @Test func everyEngineNamesItsOwnProgramAndAVendorPageWithoutAScheme() {
        #expect(Set(EngineTable.specs.map(\.program)) == Set(Program.allCases))
        for spec in EngineTable.specs {
            #expect(!spec.sourceDoc.isEmpty && !spec.sourceDoc.contains(":"), "\(spec.engine)")
        }
    }

    @Test func aNameTheTableDoesNotListHasNoEntry() {
        #expect(EngineTable.spec(for: "grok") == nil)
        #expect(EngineTable.spec(for: "") == nil)
        #expect(EngineTable.spec(for: "Claude") == nil)
    }

    @Test func versionsCompareByNumberNotByText() throws {
        let nine = try #require(VendorVersion("2.1.9"))
        let ten = try #require(VendorVersion("2.1.10"))
        #expect(nine < ten)
        #expect(VendorVersion("2.1") == VendorVersion("2.1.0"))
        #expect(VendorVersion("2.x") == nil)
        #expect(VendorVersion("") == nil)
        #expect(VendorVersion("1.2.3.4.5") == nil)
        #expect(VendorVersion("-1.0") == nil)
    }

    @Test func theClaudeWindowHoldsTheTestedVersionsAndNoOthers() throws {
        let window = try #require(EngineTable.spec(for: Engine.claude)?.testedVersions)
        #expect(window.contains(try #require(VendorVersion("2.1.0"))))
        #expect(window.contains(try #require(VendorVersion("2.1.341"))))
        #expect(!window.contains(try #require(VendorVersion("2.0.99"))))
        #expect(!window.contains(try #require(VendorVersion("2.2.0"))))
    }

    /// Both trust calls are undocumented, so their window opens at the version they were seen in.
    @Test func theTrustCallsHaveANarrowerWindowThanClaude() throws {
        let window = try #require(EngineTable.claudeTrustTested)
        for (version, inside) in [
            ("2.1.352", false), ("2.1.353", true), ("2.1.354", true), ("2.1.999", true),
            ("2.0.999", false), ("2.2.0", false), ("3.0.0", false),
        ] {
            #expect(window.contains(try #require(VendorVersion(version))) == inside, "\(version)")
        }
    }
}
