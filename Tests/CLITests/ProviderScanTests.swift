import Foundation
import Testing

/// The provider layer starts no child itself: a `Process` planted in a provider file fails the
/// scan, and the provider files as they are pass it.
@Suite struct ProviderScanTests {
    @Test func aProcessPlantedInAProviderFileFailsTheScan() throws {
        let root = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["ClaudeProvider", "ProviderSeam"] {
            let plant = SafetyScriptTests.Plant(
                rule: "process", path: "Sources/Core/Providers/\(name).swift",
                body: "let p = Pro" + "cess()\n")
            try SafetyScriptTests.write(plant, into: root)
        }
        let result = try SafetyScriptTests.runScript(root: root)
        let text = String(decoding: result.stdout, as: UTF8.self)
        #expect(result.status == 1, "\(text)")
        #expect(text.contains("FAIL process"), "\(text)")
    }

    @Test func theProviderFilesAsTheyAreNameNoProcess() throws {
        let root = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["ClaudeProvider", "ProviderSeam", "Provider", "EngineTable"] {
            let source = try String(
                contentsOf: Support.root.appendingPathComponent(
                    "Sources/Core/Providers/\(name).swift"),
                encoding: .utf8)
            try SafetyScriptTests.write(
                SafetyScriptTests.Plant(
                    rule: "none", path: "Sources/Core/Providers/\(name).swift", body: source),
                into: root)
        }
        let result = try SafetyScriptTests.runScript(root: root)
        let text = String(decoding: result.stdout, as: UTF8.self)
        #expect(!text.contains("FAIL process"), "\(text)")
    }
}
