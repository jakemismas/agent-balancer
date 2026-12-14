import Foundation
import Testing

@testable import Core

/// `LocalTime.zone` is the machine's zone unless a task binds its own, and suites of both test
/// targets run at once in one process. A suite whose expectations depend on local times takes
/// this trait: each of its tests runs with the zone bound to its task, so one suite's zone never
/// reaches another's. Tests never assign `LocalTime.zone`. CoreTests holds its own copy, since test
/// targets share no code; that copy also keeps its suites running one at a time, as they did.
struct LocalZone: SuiteTrait, TestTrait, TestScoping {
    let zone: TimeZone
    var isRecursive: Bool { true }

    /// Once per test function; its test cases run inside that scope.
    func scopeProvider(for test: Test, testCase: Test.Case?) -> LocalZone? {
        test.isSuite || testCase != nil ? nil : self
    }

    func provideScope(
        for test: Test, testCase: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        try await LocalTime.$taskZone.withValue(zone) { try await function() }
    }
}

extension Trait where Self == LocalZone {
    static func localZone(_ identifier: String) -> LocalZone {
        LocalZone(zone: TimeZone(identifier: identifier) ?? .gmt)
    }
}

@Suite(.localZone("Asia/Tokyo")) struct LocalZoneTests {
    @Test func eachTestAndTheTasksItStartsReadItsZone() async {
        #expect(LocalTime.zone.identifier == "Asia/Tokyo")
        async let child = LocalTime.zone.identifier
        #expect(await child == "Asia/Tokyo")
    }

    /// Each Swift file under `folder`, relative to the root, as code with its comments and string
    /// text blanked out.
    static func code(under folder: String) throws -> [(path: String, code: String)] {
        let dir = Support.root.appendingPathComponent(folder)
        let walker = try #require(FileManager.default.enumerator(atPath: dir.path))
        var out: [(path: String, code: String)] = []
        for case let path as String in walker where path.hasSuffix(".swift") {
            let text = try String(contentsOf: dir.appendingPathComponent(path), encoding: .utf8)
            out.append((folder + "/" + path, NoScreenTests.code(text)))
        }
        return out
    }

    static func lines(_ files: [(path: String, code: String)], matching pattern: String) throws
        -> [String]
    {
        let regex = try NSRegularExpression(pattern: pattern)
        var hits: [String] = []
        for file in files {
            for (number, line) in file.code.split(separator: "\n", omittingEmptySubsequences: false)
                .enumerated()
            {
                let text = String(line)
                let range = NSRange(text.startIndex..., in: text)
                if regex.firstMatch(in: text, range: range) != nil {
                    hits.append("\(file.path):\(number + 1)")
                }
            }
        }
        return hits
    }

    /// The shipped code never binds a task's zone, so the app always shows the machine's zone.
    @Test func noShippedCodeBindsATasksZone() throws {
        let sources = try Self.code(under: "Sources")
        #expect(sources.count > 50)
        let hits = try Self.lines(sources, matching: #"[$_]taskZone\b"#)
        #expect(hits == [])
    }

    /// No test assigns the process's zone, which every test that binds none reads at once.
    @Test func noTestAssignsTheZone() throws {
        let tests = try Self.code(under: "Tests")
        #expect(tests.count > 100)
        let hits = try Self.lines(tests, matching: #"\bLocalTime\s*\.\s*zone\s*=(?!=)"#)
        #expect(hits == [])
    }
}
