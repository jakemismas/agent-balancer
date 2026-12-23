import Foundation
import Testing

@testable import Core

/// The tool's interface number is raised for the verbs, keys and options this release adds, and
/// CONTRACT.md says the same number.
@Suite struct EngineInterfaceTests {
    /// The calls interface 3 added, worked out apart from the rule under test.
    static let newCalls: [[String]] = [
        ["pick", "--engine", "codex"], ["pick", "--json", "--task", "review"],
        ["pick", "--task=review"], ["pick", "--engine=claude", "--dry-run"],
        ["config", "set", "task.review", "claude,codex"], ["config", "set", "task.x", "none"],
    ]

    static let olderCalls: [[String]] = [
        ["pick"], ["pick", "--json", "--caller", "launcher"], ["config", "set", "taskx", "a"],
        ["config", "set", "refresh.backgroundMinutes", "5"], ["status", "--json"],
        ["status", "--cached"], ["config", "set", "lab", "ends", "none"],
    ]

    @Test func eachNewCallNeedsInterface3() {
        for call in Self.newCalls { #expect(ToolInterface.needed(call) == 3, "\(call)") }
        for call in Self.olderCalls { #expect(ToolInterface.needed(call) <= 2, "\(call)") }
    }

    /// Fails when a new verb needs a later interface than the build speaks, or when the build
    /// speaks a later one than any call needs.
    @Test func theInterfaceIsRaisedExactlyForTheNewCalls() {
        let calls =
            Self.newCalls + [["share-sessions", "lab", "on"], ["link", "lab", "--dry-run"]]
        let highest = calls.map(ToolInterface.needed).max() ?? 0
        #expect(ToolInterface.current >= highest)
        #expect(ToolInterface.current == highest)
        #expect(ToolInterface.versionText == "\(Version.current)\ninterface 5")
    }

    @Test func aToolThatSpeaksInterface2IsNotCurrent() {
        #expect(!ToolVersion(release: "1.3.0", interface: 2).isCurrent)
        #expect(ToolVersion(release: "1.4.0", interface: 5).isCurrent)
    }

    @Test func theContractNamesTheInterfaceAndTheCallsItAdded() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(
            contentsOf: root.appendingPathComponent("docs/CONTRACT.md"), encoding: .utf8)
        let section = try #require(text.components(separatedBy: "## Version and interface").last)
        let body = try #require(section.components(separatedBy: "\n## ").first)
        #expect(body.contains("Interface \(ToolInterface.current) adds"))
        #expect(body.contains("Interface 3 adds"))
        for name in [
            "pick --engine", "pick --task", "`refresh --engine`", "config set task.<name>",
            "engines", "`modelGroup` and `modelGroups`",
        ] {
            #expect(body.contains(name), "\(name)")
        }
        let latest = try #require(
            body.components(separatedBy: "Interface 4 adds").dropFirst().first)
        for name in ["`share-sessions`", "`sessionsShared` key of `status --json`"] {
            #expect(latest.contains(name), "\(name)")
        }
    }
}
