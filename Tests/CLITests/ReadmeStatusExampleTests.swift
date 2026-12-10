import Foundation
import Testing

/// The status example in the README's quick start is what the tool prints for the hero fixture of
/// scripts/readme-fixture.sh, the accounts of the README's first picture: the main login account
/// and two token accounts, each with a fresh reading from the fixture's fake claude, and no
/// session in use. The capture script writes the example's reset times from the run that made the
/// pictures, so both sides read each reset time as one placeholder; the order of the resets, which
/// decides the next launch, is the fixture's.
@Suite struct ReadmeStatusExampleTests {
    /// The example's lines after its prompt line, as the README shows them.
    static func example() throws -> [String] {
        let readme = try ReadmeTests.read("README.md")
        let quick = try ReadmeTests.section("Quick start", of: readme)
        let block = try #require(quick.firstMatch(of: /```text\n([\s\S]*?)\n *```/))
        let lines = block.output.1.split(separator: "\n").map {
            String($0.drop { $0 == " " })
        }
        #expect(lines.first == "$ agent-balancer status --cached")
        return Array(lines.dropFirst())
    }

    static func timeless(_ lines: [String]) -> [String] {
        lines.map {
            $0.replacing(/resets [A-Z][a-z]{2} [0-9]{1,2}:[0-9]{2} [AP]M/, with: "resets <time>")
        }
    }

    @Test func theReadmeStatusExampleIsWhatTheToolPrints() throws {
        let shown = try Self.example()
        let printed = try ReadmeFixtureTests.refreshed("hero").printed.split(separator: "\n")
            .map(String.init)
        #expect(Self.timeless(printed) == Self.timeless(shown))
        // No reset time is left out of the comparison: the example shows one on each row.
        #expect(shown.filter { $0.contains(" resets ") }.count == 3)
    }

    /// Each value the example shows is the one the hero fixture's status document holds, the
    /// document the app draws the first picture from.
    @Test func theReadmeStatusExampleIsTheFirstPicturesAccounts() throws {
        let document = try ReadmeFixtureTests.refreshed("hero").document
        let rows = try #require(document["accounts"] as? [[String: Any]])
        func used(_ row: [String: Any], _ window: String) throws -> String {
            let reading = try #require(row[window] as? [String: Any], "\(window)")
            let percent = try #require(reading["usedPercent"] as? Double, "\(window)")
            return String(format: "%.1f", percent) + "%"
        }
        var pictured: [String] = []
        for row in rows {
            let label = try #require(row["label"] as? String)
            let kind = try #require(row["kind"] as? String)
            let role = try #require(row["role"] as? String)
            let state = try #require(row["state"] as? String)
            let inUse = try #require((row["inUse"] as? [String: Any])?["count"] as? Int)
            pictured.append(
                "\(label) [\(kind), \(role)] \(state) week \(try used(row, "weekly")) "
                    + "5h \(try used(row, "fiveHour")) resets <time> in use \(inUse)")
        }
        let next = try #require(document["next"] as? [String: Any])
        for (key, line) in [("all", "next"), ("fable", "next for fable")] {
            let label = try #require((next[key] as? [String: Any])?["label"] as? String)
            pictured.append("\(line): \(label)")
        }
        #expect(pictured.count == 5)
        #expect(Self.timeless(try Self.example()) == pictured)
    }
}
