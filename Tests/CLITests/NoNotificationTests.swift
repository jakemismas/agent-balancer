import Foundation
import Testing

/// No test and no CLI source touches the system's notification center or the real pasteboard:
/// an unbundled test process can crash on the first, and the second would write the owner's
/// clipboard. Both are reached only through the seams the app wires in.
@Suite struct NoNotificationTests {
    static let banned: [(name: String, pattern: String)] = [
        ("the notification center", #"\bUNUserNotificationCenter\b"#),
        ("the real pasteboard", #"\bNSPasteboard\s*\.\s*general\b"#),
    ]

    private func sources(under folder: String) throws -> [(String, String)] {
        let dir = Support.root.appendingPathComponent(folder)
        let walker = try #require(FileManager.default.enumerator(atPath: dir.path))
        var out: [(String, String)] = []
        for case let path as String in walker where path.hasSuffix(".swift") {
            out.append(
                (
                    folder + "/" + path,
                    try String(contentsOf: dir.appendingPathComponent(path), encoding: .utf8)
                ))
        }
        return out
    }

    @Test func noTestSourceNamesTheNotificationCenterOrTheRealPasteboard() throws {
        let files = try sources(under: "Tests")
        #expect(files.count > 50)
        for (path, text) in files {
            let found = NoScreenTests.violations(in: text, patterns: Self.banned)
            #expect(found.isEmpty, "\(path): \(found)")
        }
    }

    @Test func theCLIAndTheCoreNeverNameThemEither() throws {
        for folder in ["Sources/agent-balancer", "Sources/Core"] {
            let files = try sources(under: folder)
            #expect(!files.isEmpty, "\(folder)")
            for (path, text) in files {
                let found = NoScreenTests.violations(in: text, patterns: Self.banned)
                #expect(found.isEmpty, "\(path): \(found)")
            }
        }
    }

    @Test func theAppNamesTheNotificationCenterOnlyInItsOneNotifierFile() throws {
        var named: [String] = []
        for (path, text) in try sources(under: "Sources/AgentBalancerBar") {
            let found = NoScreenTests.violations(
                in: text, patterns: [Self.banned[0]])
            if !found.isEmpty { named.append(path) }
        }
        #expect(named == ["Sources/AgentBalancerBar/SignInNotifier.swift"])
    }

    @Test func theGuardSeesEachNameAndNothingInsideStringsOrComments() {
        let calls = [
            "let c = UNUserNotificationCenter.current()", "let b = NSPasteboard.general",
            "NSPasteboard . general.clearContents()", "UNUserNotificationCenter.current().add(r)",
        ]
        for call in calls {
            #expect(!NoScreenTests.violations(in: call, patterns: Self.banned).isEmpty, "\(call)")
        }
        let quiet = [
            #"let a = "UNUserNotificationCenter""#, "// NSPasteboard.general",
            "/* UNUserNotificationCenter.current() */", "let b = #\"NSPasteboard.general\"#",
            "let c = \"\"\"\nNSPasteboard.general\n\"\"\"", "let d = MyNSPasteboard.generalish",
            "let e = NSPasteboard.withUniqueName()",
        ]
        for text in quiet {
            #expect(NoScreenTests.violations(in: text, patterns: Self.banned).isEmpty, "\(text)")
        }
        #expect(
            NoScreenTests.violations(in: "let a = 1\nNSPasteboard.general", patterns: Self.banned)
                == ["the real pasteboard at line 2"])
    }
}
