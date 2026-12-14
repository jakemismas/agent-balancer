import Foundation
import Testing

/// Every place that builds a child process hands it an environment of its own making, so the
/// child never inherits the caller's.
@Suite struct ChildProcessEnvironmentTests {
    /// The 1-based lines that build a child process (also `Foundation.Process()` and
    /// `Process.init()`) with no `<name>.environment =` in the 8 lines that follow, or that bind
    /// it to no name, as a chained call does.
    static func lacking(_ text: String) -> [Int] {
        builders(text).filter { !$0.sets }.map(\.line)
    }

    static func builders(_ text: String) -> [(line: Int, sets: Bool)] {
        let lines = text.components(separatedBy: "\n")
        let maker = try! NSRegularExpression(
            pattern: "(?<![A-Za-z0-9_])(Foundation\\.)?Pro" + "cess(\\.init)?\\(")
        let bound = try! NSRegularExpression(
            pattern: "(let|var)[ \\t]+([A-Za-z_][A-Za-z0-9_]*)[ \\t]*(:[^=]*)?=[ \\t]*$")
        var found: [(line: Int, sets: Bool)] = []
        for (index, line) in lines.enumerated() {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
            let whole = NSRange(line.startIndex..., in: line)
            guard let made = maker.firstMatch(in: line, range: whole) else { continue }
            let head = String(line[..<Range(made.range, in: line)!.lowerBound])
            let headRange = NSRange(head.startIndex..., in: head)
            var sets = false
            if let name = bound.firstMatch(in: head, range: headRange),
                let nameRange = Range(name.range(at: 2), in: head)
            {
                let setter = try! NSRegularExpression(
                    pattern: "(^|[^A-Za-z0-9_.])" + head[nameRange]
                        + "\\.environment[ \\t]*=([^=]|$)")
                let window = lines[(index + 1)..<min(lines.count, index + 9)]
                sets = window.contains {
                    setter.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil
                }
            }
            found.append((index + 1, sets))
        }
        return found
    }

    static func swiftFiles(under folder: URL) -> [URL] {
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        return (walker?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
    }

    @Test func everyChildProcessInSourcesSetsItsEnvironment() throws {
        var builders = 0
        for file in Self.swiftFiles(under: Support.root.appendingPathComponent("Sources")) {
            let text = try String(contentsOf: file, encoding: .utf8)
            builders += Self.builders(text).count
            #expect(Self.lacking(text).isEmpty, "\(file.lastPathComponent) leaves one unset")
        }
        #expect(builders == 2)
    }

    @Test func theCheckFindsAProcessWithNoEnvironment() {
        let plain = "let p = Pro" + "cess()\np.arguments = []\n"
        #expect(Self.lacking(plain) == [1])
        #expect(Self.lacking("let p = Pro" + "cess()\np.environment = env\n").isEmpty)
        // An environment set on another object does not count.
        #expect(Self.lacking("let p = Pro" + "cess()\nq.environment = env\n") == [1])
        // One set far below the construction does not count.
        let far =
            "let p = Pro" + "cess()\n" + String(repeating: "x\n", count: 9) + "p.environment = e\n"
        #expect(Self.lacking(far) == [1])
    }

    @Test func theCheckFindsTheOtherWaysToBuildAProcess() {
        let kind = "Pro" + "cess"
        for build in ["Foundation.\(kind)()", "\(kind).init()"] {
            #expect(Self.lacking("let p = \(build)\np.arguments = []\n") == [1], "\(build)")
            #expect(Self.lacking("let p = \(build)\np.environment = e\n").isEmpty, "\(build)")
        }
        // No spaces around the equals sign, and a type on the name.
        #expect(Self.lacking("let p=\(kind)()\np.arguments = []\n") == [1])
        #expect(Self.lacking("let p=\(kind)()\np.environment = e\n").isEmpty)
        #expect(Self.lacking("var p: \(kind) = \(kind)()\np.environment = e\n").isEmpty)
        // A chained or unnamed one has no name to set an environment on.
        #expect(Self.lacking("try \(kind)().run()\n") == [1])
        #expect(Self.lacking("run(\(kind)())\np.environment = e\n") == [1])
        // A comment line and a longer name are not a build.
        #expect(Self.lacking("// let p = \(kind)()\n").isEmpty)
        #expect(Self.lacking("let p = My\(kind)()\n").isEmpty)
    }
}
