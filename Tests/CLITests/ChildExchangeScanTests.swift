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

    /// The words of the two undocumented trust calls and the start of any exchange, with the only
    /// files of `Sources` that may hold each. Another file that spells one could ask for trust past
    /// the runner's own check. The way to them counts too: one file asks and records, and only
    /// `trust ensure` and `run` reach it, so no pick does.
    static let trustWords: [String: Set<String>] = {
        let table = "Core/Providers/EngineTable.swift"
        let runner = "Core/Runner/ClaudeRunner.swift"
        let carry = "Core/Trust/TrustCarry.swift"
        let service = "Core/Picker/RunService.swift"
        return [
            ".trustReport(": [carry], ".recordTrust(": [carry],
            "TrustCarry(": ["agent-balancer/Commands/Trust.swift", service],
            // A call inside the type that holds it needs no receiver, so the word has no dot.
            "carryTrust(": [service],
            "\"workspace-trust\"": [table], "\"workspaceTrust\"": [runner],
            "\"workspace_trust_recorded\"": [runner], "\"trustExchange\"": [table],
            ".trustExchange": [table, runner], "TrustForm.arguments": [table],
            "TrustForm.request(": [runner],
            "ChildExchange.run(": [runner, "Core/Runner/CodexRunner.swift"],
        ]
    }()

    /// Those words in `texts`, which is by file name, with the files that hold each.
    static func trustWordHolders(_ texts: [String: String]) -> [String: Set<String>] {
        var holders: [String: Set<String>] = [:]
        for (name, text) in texts {
            for word in trustWords.keys where text.contains(word) {
                holders[word, default: []].insert(name)
            }
        }
        return holders
    }

    @Test func theWordsOfTheTrustCallsStayInTheirFiles() throws {
        let sources = Support.root.appendingPathComponent("Sources")
        var texts: [String: String] = [:]
        for file in ChildProcessEnvironmentTests.swiftFiles(under: sources) {
            texts[file.pathComponents.suffix(3).joined(separator: "/")] = try String(
                contentsOf: file, encoding: .utf8)
        }
        #expect(Self.trustWordHolders(texts) == Self.trustWords)
    }

    /// Every way another file could start the exchange or build its request, one line each. The file
    /// is in no list, so one word found there fails the test above.
    @Test func aTrustCallPastTheRunnersCheckIsFound() {
        let name = "Core/Trust/Trust.swift"
        for line in [
            "let list = [\"workspace-trust\", \"--json\"]", "let body = [\"workspaceTrust\": [:]]",
            "let key = \"workspace_trust_recorded\"", "arguments: TrustForm.arguments,",
            "requests: [try TrustForm.request(folder: folder)],",
            "arguments: EngineTable.ClaudeCommands.trustExchange,",
            "let list = Commands.trustExchange",
            "let list = EngineTable.commands(of: .claude)[\"trustExchange\"]",
            "let output = try ChildExchange.run(",
            "let report = try runner.trustReport(of: folder, configDir: home)",
            "_ = try seam.runner.recordTrust(from: report, configDir: home)",
            "let carry = TrustCarry(context: context, config: config)",
            "let line = service.carryTrust(to: label)", "_ = carryTrust(to: label, config: config)",
        ] {
            #expect(Self.trustWordHolders([name: line]).values.contains([name]), "\(line)")
        }
    }

    /// The file that holds the copy of `run` calls it once, in `prepareRun`.
    @Test func onlyPrepareRunCopiesTrust() throws {
        let service = "Sources/Core/Picker/RunService.swift"
        let text = try String(
            contentsOf: Support.root.appendingPathComponent(service), encoding: .utf8)
        let uses = text.components(separatedBy: "carryTrust(").count - 1
        #expect(uses == 2, "the declaration and one call")
        let from = try #require(text.range(of: "private func prepareRun(")).upperBound
        let body = text[from...].components(separatedBy: "\n    }\n")[0]
        #expect(body.contains(" carryTrust("))
    }
}
