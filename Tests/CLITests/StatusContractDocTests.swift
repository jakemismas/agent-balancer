import Foundation
import Testing

@testable import Core

/// The fields docs/CONTRACT.md lists for `status --json` and the recorded status files agree in
/// both directions, so a field cannot be documented and missing, or written and undocumented.
@Suite struct StatusContractDocTests {
    /// The prefixes of the fields the contract's table documents.
    static let documented = [
        "settings", "accounts[].windows", "accounts[].signIn",
        "accounts[].fiveHourSuggestion", "accounts[].noLimitDetected",
        "accounts[].noLimitDetectedSince",
    ]

    /// The paths of the table's first column, as written, such as `accounts[].signIn.level`.
    static func tablePaths() throws -> [String] {
        let doc = try String(
            contentsOf: Support.root.appendingPathComponent("docs/CONTRACT.md"), encoding: .utf8)
        let start = try #require(
            doc.range(of: "### Usage, sign-in state and settings in one document"))
        let rest = doc[start.upperBound...]
        let end = rest.range(of: "\n## ")?.lowerBound ?? rest.endIndex
        return rest[..<end].split(separator: "\n").compactMap { line in
            line.firstMatch(of: /^\| `([A-Za-z\[\]\.]+)` \|/).map { String($0.output.1) }
        }
    }

    /// Every path of one JSON value: objects add `.key`, lists add `[]`.
    static func paths(_ value: Any, prefix: String, into out: inout Set<String>) {
        if let object = value as? [String: Any] {
            for (key, inner) in object {
                let path = prefix.isEmpty ? key : prefix + "." + key
                out.insert(path)
                paths(inner, prefix: path, into: &out)
            }
        } else if let list = value as? [Any] {
            for item in list { paths(item, prefix: prefix + "[]", into: &out) }
        }
    }

    static func recordedPaths() throws -> Set<String> {
        let folder = Support.root.appendingPathComponent("Tests/Fixtures/golden")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("status-") && $0.hasSuffix(".json") }
        var out: Set<String> = []
        for name in names {
            let data = try Data(contentsOf: folder.appendingPathComponent(name))
            paths(try JSONSerialization.jsonObject(with: data), prefix: "", into: &out)
        }
        return out
    }

    @Test func everyDocumentedFieldIsInARecordedStatus() throws {
        let table = try Self.tablePaths()
        #expect(table.count >= 15)
        let recorded = try Self.recordedPaths()
        for path in table { #expect(recorded.contains(path), "\(path)") }
    }

    @Test func everyRecordedNewFieldIsDocumented() throws {
        let table = Set(try Self.tablePaths())
        for path in try Self.recordedPaths()
        where Self.documented.contains(where: {
            path == $0 || path.hasPrefix($0 + ".") || path.hasPrefix($0 + "[]")
        }) {
            #expect(table.contains(path), "\(path)")
        }
    }

    @Test func theNoticedEndIsRecordedBothAsADateAndAsNull() throws {
        let folder = Support.root.appendingPathComponent("Tests/Fixtures/golden")
        var values: [Any] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
        where name.hasPrefix("status-") {
            let data = try Data(contentsOf: folder.appendingPathComponent(name))
            let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            for row in root["accounts"] as? [[String: Any]] ?? [] {
                // Every object has the key, so a caller never has to test for it.
                if let sign = row["signIn"] as? [String: Any] {
                    let value = try #require(sign["notifiedEndsAt"], "\(name)")
                    values.append(value)
                }
            }
        }
        #expect(values.contains { $0 is NSNull })
        #expect(values.contains { ($0 as? String)?.hasSuffix("Z") == true })
    }

    @Test func theTablesTypesMatchTheRecordedValues() throws {
        // A field the table calls "or null" is null somewhere or a value elsewhere; one it does
        // not is never null in a recorded status.
        let doc = try String(
            contentsOf: Support.root.appendingPathComponent("docs/CONTRACT.md"), encoding: .utf8)
        var nullable: [String: Bool] = [:]
        for line in doc.split(separator: "\n") {
            if let m = line.firstMatch(of: /^\| `([A-Za-z\[\]\.]+)` \| ([^|]*) \|/),
                m.output.1.hasPrefix("accounts[].") || m.output.1.hasPrefix("settings")
            {
                nullable[String(m.output.1)] = m.output.2.contains("or null")
            }
        }
        let folder = Support.root.appendingPathComponent("Tests/Fixtures/golden")
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
        where name.hasPrefix("status-contract-") {
            let data = try Data(contentsOf: folder.appendingPathComponent(name))
            let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            for row in try #require(root["accounts"] as? [[String: Any]]) {
                if let sign = row["signIn"] as? [String: Any] {
                    for (key, value) in sign where value is NSNull {
                        #expect(nullable["accounts[].signIn.\(key)"] == true, "\(name) \(key)")
                    }
                }
                for window in row["windows"] as? [[String: Any]] ?? [] {
                    for (key, value) in window where value is NSNull {
                        #expect(nullable["accounts[].windows[].\(key)"] == true, "\(name) \(key)")
                    }
                }
            }
        }
    }
}
