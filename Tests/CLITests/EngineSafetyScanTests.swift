import Core
import Foundation
import Testing

/// The scans behind the credential and documented-source constraints. Each one fails on a
/// violation built here at run time, from halves, so this file holds no whole forbidden name.
@Suite struct EngineSafetyScanTests {
    /// The fragments the documented-source scan refuses in `Sources/`.
    static let vendorFragments: [String] = [
        "rollo" + "ut-", "unifi" + "ed.jsonl", "transcr" + "ipt", "cloudcode" + "-pa",
        "cli-chat" + "-proxy", "wh" + "am/", "oauth" + "_creds",
    ]

    struct Verdict: Sendable {
        let status: Int32
        let text: String
    }

    static func verdict(_ plants: [SafetyScriptTests.Plant]) throws -> Verdict {
        let root = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        for plant in plants { try SafetyScriptTests.write(plant, into: root) }
        let result = try SafetyScriptTests.runScript(root: root)
        return Verdict(status: result.status, text: String(decoding: result.stdout, as: UTF8.self))
    }

    static func plant(_ rule: String, _ path: String, _ line: String) -> SafetyScriptTests.Plant {
        SafetyScriptTests.Plant(rule: rule, path: path, body: line + "\n")
    }

    // MARK: credential-file scan

    @Test(arguments: CredentialDenylist.names)
    func eachDenylistNameFailsTheCredentialFileScan(name: String) throws {
        let result = try Self.verdict([
            Self.plant("credfile", "Sources/Core/A/A.swift", "let n = \"\(name)\"")
        ])
        #expect(result.status == 1, "\(result.text)")
        #expect(result.text.contains("FAIL credfile: Sources/Core/A/A.swift"), "\(result.text)")
    }

    @Test func aDenylistNameFailsInEveryFolderOfSourcesExceptTheDenylistFile() throws {
        let name = try #require(CredentialDenylist.names.first)
        for path in [
            "Sources/Core/Paths/Other.swift", "Sources/Core/Paths/CredentialDenylist.swift.c",
            "Sources/Core/A/CredentialDenylist.swift", "Sources/agent-balancer/Commands/Add.swift",
        ] {
            let result = try Self.verdict([Self.plant("credfile", path, "let n = \"\(name)\"")])
            #expect(result.status == 1, "\(path): \(result.text)")
            #expect(result.text.contains("FAIL credfile: \(path)"), "\(path): \(result.text)")
        }
    }

    @Test func onlyTheDenylistFileMayHoldAWholeDenylistName() throws {
        let body = CredentialDenylist.names.map { "let n = \"\($0)\"" }.joined(separator: "\n")
        let result = try Self.verdict([
            Self.plant("none", "Sources/Core/Paths/CredentialDenylist.swift", body)
        ])
        #expect(!result.text.contains("FAIL credfile"), "\(result.text)")
    }

    @Test func theDenylistFileInTheRepoHoldsNoWholeName() throws {
        let text = try String(
            contentsOf: Support.root.appendingPathComponent(
                "Sources/Core/Paths/CredentialDenylist.swift"),
            encoding: .utf8)
        for name in CredentialDenylist.names {
            #expect(!text.contains("\"" + name + "\""), "a whole name sits in the denylist file")
        }
    }

    @Test func theDenylistHoldsTheVendorSignInNames() {
        #expect(CredentialDenylist.names.count == 5)
        #expect(Set(CredentialDenylist.names).count == CredentialDenylist.names.count)
        for name in CredentialDenylist.names {
            #expect(CredentialDenylist.isCredentialName(name))
            #expect(CredentialDenylist.isCredentialName(name.uppercased()))
            #expect(!CredentialDenylist.isCredentialName("x" + name))
            #expect(!CredentialDenylist.isCredentialName(name + "x"))
        }
        #expect(!CredentialDenylist.isCredentialName("settings.json"))
        #expect(!CredentialDenylist.isCredentialName(""))
    }

    // MARK: documented-source scan

    @Test(arguments: EngineSafetyScanTests.vendorFragments)
    func eachVendorFragmentFailsTheDocumentedSourceScan(fragment: String) throws {
        let result = try Self.verdict([
            Self.plant("vendorsource", "Sources/Core/A/A.swift", "let p = \"x/\(fragment)y\"")
        ])
        #expect(result.status == 1, "\(result.text)")
        #expect(
            result.text.contains("FAIL vendorsource: Sources/Core/A/A.swift"), "\(result.text)")
    }

    @Test func aVendorFragmentFailsInTheAppAndTheCommandsToo() throws {
        let fragment = try #require(Self.vendorFragments.first)
        for path in [
            "Sources/AgentBalancerBar/A.swift", "Sources/agent-balancer/Commands/A.swift",
            "Sources/Core/Paths/CredentialDenylist.swift",
        ] {
            let result = try Self.verdict([
                Self.plant("vendorsource", path, "let p = \"\(fragment)\"")
            ])
            #expect(result.text.contains("FAIL vendorsource: \(path)"), "\(path): \(result.text)")
        }
    }

    @Test func theBareSessionsFragmentIsNotScanned() throws {
        let result = try Self.verdict([
            Self.plant("none", "Sources/Core/Readers/SessionsReader.swift", "let p = \"sessions/\"")
        ])
        #expect(result.status == 0, "\(result.text)")
        #expect(!result.text.contains("FAIL vendorsource"), "\(result.text)")
    }

    @Test func aFragmentOutsideSourcesIsNotScanned() throws {
        let fragment = try #require(Self.vendorFragments.first)
        let result = try Self.verdict([
            Self.plant("none", "docs/x.md", "the \(fragment) name"),
            Self.plant("none", "Tests/CoreTests/T.swift", "let p = \"\(fragment)\""),
        ])
        #expect(!result.text.contains("FAIL vendorsource"), "\(result.text)")
    }

    @Test func theRepoSourcesHoldNoVendorFragmentAndNoCredentialName() throws {
        let result = try SafetyScriptTests.runScript(root: Support.root)
        let text = String(decoding: result.stdout, as: UTF8.self)
        #expect(!text.contains("FAIL vendorsource"), "\(text)")
        #expect(!text.contains("FAIL credfile"), "\(text)")
    }
}
