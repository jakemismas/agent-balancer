import Foundation
import Testing

/// The safety script and the one-shot exchange: `ChildExchange.swift` may build a child and send
/// it a request, and nothing else widens. Each guard has a planted violation that fails it.
@Suite struct ChildExchangeScanTests {
    static let exchange = "Sources/Core/Runner/ChildExchange.swift"
    static let make = "let p = Pro" + "cess()\np.environment = e\n"
    /// The one line that sends a request to a child's standard input.
    static let send = "    try inPipe.fileHandleForWriting.write(contents" + "Of: line)\n"

    func run(_ plants: [SafetyScriptTests.Plant]) throws -> (status: Int32, text: String) {
        let root = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        for plant in plants { try SafetyScriptTests.write(plant, into: root) }
        let result = try SafetyScriptTests.runScript(root: root)
        return (result.status, String(decoding: result.stdout, as: UTF8.self))
    }

    @Test func theExchangeMayBuildAChildAndSendARequestToIt() throws {
        let found = try run([
            SafetyScriptTests.Plant(rule: "none", path: Self.exchange, body: Self.make + Self.send)
        ])
        #expect(found.status == 0, "\(found.text)")
    }

    @Test func aChildBuiltInAnotherRunnerFileFails() throws {
        for name in ["CodexRunner", "CLIRunner", "ChildEnvironment"] {
            let found = try run([
                SafetyScriptTests.Plant(
                    rule: "process", path: "Sources/Core/Runner/\(name).swift", body: Self.make)
            ])
            #expect(
                found.status == 1 && found.text.contains("FAIL process"), "\(name): \(found.text)")
        }
    }

    @Test func aChildTheExchangeBuildsWithoutItsEnvironmentFails() throws {
        let kind = "Pro" + "cess"
        for body in [
            "let p = \(kind)()\np.arguments = []\n", "try \(kind)().run()\n",
            "let p = \(kind)()\n" + String(repeating: "x\n", count: 8) + "p.environment = e\n",
        ] {
            let found = try run([
                SafetyScriptTests.Plant(rule: "processenv", path: Self.exchange, body: body)
            ])
            #expect(
                found.status == 1 && found.text.contains("FAIL processenv"),
                "\(body): \(found.text)")
        }
    }

    @Test func theSendLineIsExemptOnlyInTheExchange() throws {
        for path in [
            "Sources/Core/Runner/ChildProcess.swift", "Sources/Core/Runner/CodexRunner.swift",
            "Sources/Core/A/A.swift",
        ] {
            let found = try run([
                SafetyScriptTests.Plant(rule: "write", path: path, body: Self.make + Self.send)
            ])
            #expect(found.status == 1, "\(path): \(found.text)")
            #expect(found.text.contains("FAIL write"), "\(path): \(found.text)")
        }
    }

    @Test func anyOtherWriteInTheExchangeFails() throws {
        let bodies = [
            "    try other.fileHandleForWriting.write(contents" + "Of: line)\n",
            "    try inPipe.fileHandleForWriting.write(contents" + "Of: line + line)\n",
            "    try data.write(to: url)\n", "    try inPipe.fileHandleForWriting.write(line)\n",
            "    FileManager.default.create" + "File(atPath: p, contents: nil)\n",
            "    let h = File" + "Handle(forWritingAtPath: p)\n",
            "    try String(contents" + "OfFile: p)\n",
        ]
        for body in bodies {
            let found = try run([
                SafetyScriptTests.Plant(
                    rule: "write", path: Self.exchange, body: Self.make + body)
            ])
            #expect(found.status == 1, "\(body): \(found.text)")
            #expect(
                found.text.contains("FAIL write") || found.text.contains("FAIL fileread"),
                "\(body): \(found.text)")
        }
    }

    @Test func theRealExchangeHoldsTheSendLineExactlyOnce() throws {
        let text = try String(
            contentsOf: Support.root.appendingPathComponent(Self.exchange), encoding: .utf8)
        let count =
            text.components(
                separatedBy: Self.send.trimmingCharacters(in: .newlines).trimmingCharacters(
                    in: .whitespaces)
            ).count - 1
        #expect(count == 1)
        let spawns = text.components(separatedBy: "Pro" + "cess()").count - 1
        #expect(spawns == 1)
    }
}
