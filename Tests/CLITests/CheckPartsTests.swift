import Foundation
import Testing

/// The tests step of `scripts/check.sh` runs the tests in parts. A part that is lost, or a test
/// that two parts run, must fail here and not only in the gate.
@Suite struct CheckPartsTests {
    struct Part {
        var name: String
        var filters: [String]
        var skips: [String]
    }

    /// One test of each kind: a Core test, the leak matrix, the app surface, and others that only
    /// the last part holds. The last one has the name of the Core bundle inside another module.
    static let ids = [
        "CoreTests.RefresherTests/aLockStillHeld()",
        "CLITests.LeakMatrixTests/noCanaryLeaks(engine:)",
        "CLITests.AppSurfaceTests/theMenuHasRows()",
        "CLITests.GoldenCLITests/statusJson()",
        "CLITests.CoreTestsLookalike/other()",
    ]

    static func script() throws -> String {
        try String(
            contentsOf: Support.root.appendingPathComponent("scripts/check.sh"), encoding: .utf8)
    }

    /// The parts of the tests step in the order they run, with each pattern spelled out.
    static func parts(of script: String) throws -> [Part] {
        var patterns: [String: String] = [:]
        for match in script.matches(of: /(?m)^([A-Z_]+_PART)='(.*)'$/) {
            patterns[String(match.output.1)] = String(match.output.2)
        }
        func pattern(_ name: Substring) throws -> String {
            try #require(patterns[String(name)], "no pattern named \(name)")
        }
        var parts: [Part] = []
        for match in script.matches(of: /(?m)^run_part (\w+)(.*)$/) {
            var part = Part(name: String(match.output.1), filters: [], skips: [])
            for option in match.output.2.matches(of: /--(filter|skip) "\$([A-Z_]+)"/) {
                let text = try pattern(option.output.2)
                if option.output.1 == "filter" {
                    part.filters.append(text)
                } else {
                    part.skips.append(text)
                }
            }
            parts.append(part)
        }
        return parts
    }

    static func matches(_ pattern: String, _ id: String) throws -> Bool {
        let expression = try NSRegularExpression(pattern: pattern)
        return expression.firstMatch(in: id, range: NSRange(id.startIndex..., in: id)) != nil
    }

    /// What the parts get wrong, one line each; empty when every test id runs in exactly one.
    static func faults(in script: String) throws -> [String] {
        let parts = try parts(of: script)
        var faults: [String] = []
        if parts.count < 2 { faults.append("fewer than two parts") }
        if let last = parts.last, !last.filters.isEmpty {
            faults.append("the last part has a filter, so it does not take the rest")
        }
        for id in ids {
            var runIn: [String] = []
            for part in parts {
                let wanted =
                    try part.filters.isEmpty || part.filters.contains { try matches($0, id) }
                let left = try part.skips.contains { try matches($0, id) }
                if wanted && !left { runIn.append(part.name) }
            }
            if runIn.count != 1 { faults.append("\(id) runs in \(runIn.count) parts: \(runIn)") }
        }
        return faults
    }

    @Test func everyTestRunsInExactlyOnePart() throws {
        #expect(try Self.faults(in: Self.script()) == [])
    }

    @Test func aLostPartIsFound() throws {
        let lines = try Self.script().components(separatedBy: "\n")
        let names = try Self.parts(of: Self.script()).map(\.name)
        #expect(names.count >= 3, "\(names)")
        for name in names {
            let without = lines.filter { !$0.hasPrefix("run_part \(name) ") }
            #expect(
                try !Self.faults(in: without.joined(separator: "\n")).isEmpty,
                "the gate does not notice that part \(name) is gone")
        }
    }

    @Test func aSkipThatIsLeftOutMakesTwoPartsRunATest() throws {
        let lines = try Self.script().components(separatedBy: "\n")
        let edited = lines.map {
            $0.hasPrefix("run_part rest ") ? "run_part rest --skip \"$CORE_PART\"" : $0
        }
        #expect(try !Self.faults(in: edited.joined(separator: "\n")).isEmpty)
    }

    @Test func theStepFailsWhenTheCountsDoNotAddUp() throws {
        let text = try Self.script()
        let step = try #require(text.range(of: "step \"tests\"")).upperBound
        let rest = String(text[step...])
        #expect(rest.contains("swift test list --skip-build --force-resolved-versions"))
        #expect(rest.contains("\"$tests_ran\" -ne \"$listed\""))
        #expect(rest.contains("tests_failed=1"))
        #expect(rest.contains("exit 1"))
        #expect(rest.contains("$((SECONDS - started))"))
    }
}
