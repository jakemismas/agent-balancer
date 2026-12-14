import Foundation
import Testing

@testable import Core

/// The protocol side of the MCP server, in process: the handshake, the revisions it answers, its
/// error codes, the tool list and the checks on tool inputs. No test here starts a pick or reads
/// a status; the tools' work runs in the CLI tests against the built tool.
@Suite struct MCPServerTests {
    /// A server whose home has no data folder, so a tool that ran would only refuse.
    static func server() throws -> (MCPServer, TestHome) {
        let home = try TestHome()
        return (MCPServer(context: home.context), home)
    }

    /// The reply to `line`, parsed, or nil when there is none.
    static func reply(_ server: MCPServer, _ line: String) throws -> [String: Any]? {
        guard let text = server.reply(to: Data(line.utf8)) else { return nil }
        #expect(!text.contains("\n"), "a reply holds a line break")
        return try #require(
            try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    static func request(
        _ method: String, id: String = "1", params: String? = nil
    ) -> String {
        let tail = params.map { ",\"params\":" + $0 } ?? ""
        return "{\"jsonrpc\":\"2.0\",\"id\":\(id),\"method\":\"\(method)\"\(tail)}"
    }

    static func code(_ reply: [String: Any]?) -> Int? {
        (reply?["error"] as? [String: Any])?["code"] as? Int
    }

    static func call(_ server: MCPServer, _ tool: String, _ arguments: String) throws
        -> [String: Any]?
    {
        try reply(
            server,
            request("tools/call", params: "{\"name\":\"\(tool)\",\"arguments\":\(arguments)}"))
    }

    // MARK: The tool list

    /// What is wrong with a `tools/list` answer: a tool other than status and pick, a missing one,
    /// a schema that takes inputs it does not name, or a pick input that is not a flag of `pick`.
    static func toolProblems(_ tools: [[String: Any]]) -> [String] {
        var out: [String] = []
        let names = tools.compactMap { $0["name"] as? String }
        if names != ["status", "pick"] { out.append("tools are \(names)") }
        let flags: [String: String] = [
            "model": "--model", "settings": "--settings", "fullLogin": "--full-login",
            "exclude": "--exclude", "dryRun": "--dry-run", "engine": "--engine", "task": "--task",
        ]
        for tool in tools {
            let name = tool["name"] as? String ?? "?"
            guard let schema = tool["inputSchema"] as? [String: Any],
                schema["type"] as? String == "object",
                schema["additionalProperties"] as? Bool == false,
                let properties = schema["properties"] as? [String: Any]
            else {
                out.append("\(name): no closed object schema")
                continue
            }
            if (tool["description"] as? String ?? "").isEmpty {
                out.append("\(name): no description")
            }
            if name == "status" && !properties.isEmpty { out.append("status takes inputs") }
            for input in properties.keys.sorted() where name != "status" && flags[input] == nil {
                out.append("\(name): input \(input) is no flag of pick")
            }
        }
        return out
    }

    @Test func theToolListIsExactlyStatusAndPick() throws {
        let (server, home) = try Self.server()
        _ = home
        let answer = try #require(try Self.reply(server, Self.request("tools/list")))
        let tools = try #require((answer["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(Self.toolProblems(tools).isEmpty, "\(Self.toolProblems(tools))")
        #expect(MCPTool.allCases.map(\.rawValue) == ["status", "pick"])
        let pick = try #require(tools.last?["inputSchema"] as? [String: Any])
        let properties = try #require(pick["properties"] as? [String: Any])
        #expect(Set(properties.keys) == Set(PickInputs.names))
        #expect(PickInputs.names.count == 7)
    }

    @Test func aThirdToolAWriteInputOrAnOpenSchemaFailsTheListCheck() {
        // Planted violations, each built from the real list, so the check cannot pass blind.
        let real = MCPTool.allCases.map(\.definition)
        let third =
            real + [
                [
                    "name": "start", "description": "x",
                    "inputSchema": [
                        "type": "object", "properties": [String: Any](),
                        "additionalProperties": false,
                    ],
                ]
            ]
        #expect(Self.toolProblems(third) == ["tools are [\"status\", \"pick\", \"start\"]"])
        var writer = real
        var schema = writer[1]["inputSchema"] as? [String: Any] ?? [:]
        var properties = schema["properties"] as? [String: Any] ?? [:]
        properties["writeConfig"] = ["type": "boolean"]
        schema["properties"] = properties
        writer[1]["inputSchema"] = schema
        #expect(Self.toolProblems(writer) == ["pick: input writeConfig is no flag of pick"])
        var open = real
        var statusSchema = open[0]["inputSchema"] as? [String: Any] ?? [:]
        statusSchema["additionalProperties"] = true
        open[0]["inputSchema"] = statusSchema
        #expect(Self.toolProblems(open) == ["status: no closed object schema"])
        #expect(Self.toolProblems(Array(real.prefix(1))) == ["tools are [\"status\"]"])
    }

    // MARK: The handshake

    @Test func initializeAnswersTheRevisionAskedForWhenTheServerSpeaksIt() throws {
        let (server, home) = try Self.server()
        _ = home
        #expect(MCPServer.revisions == ["2025-11-25", "2025-06-18", "2024-11-05"])
        let asked = MCPServer.revisions + ["2026-07-28", "2024-10-07", "", "2025-11-25 "]
        for revision in asked {
            let params =
                "{\"protocolVersion\":\"\(revision)\",\"capabilities\":{},"
                + "\"clientInfo\":{\"name\":\"t\",\"version\":\"1\"}}"
            let answer = try #require(
                try Self.reply(server, Self.request("initialize", params: params)))
            let result = try #require(answer["result"] as? [String: Any])
            let expected = MCPServer.revisions.contains(revision) ? revision : "2025-11-25"
            #expect(result["protocolVersion"] as? String == expected, "\(revision)")
            let tools = (result["capabilities"] as? [String: Any])?["tools"] as? [String: Any]
            #expect(tools?["listChanged"] as? Bool == false)
            let info = try #require(result["serverInfo"] as? [String: Any])
            #expect(info["name"] as? String == "agent-balancer")
            #expect(info["version"] as? String == Version.current)
            #expect(answer["id"] as? Int == 1 && answer["jsonrpc"] as? String == "2.0")
        }
        let bare = try #require(try Self.reply(server, Self.request("initialize")))
        #expect((bare["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-11-25")
        // 2025-03-26 asks a server to take batches, which this one refuses, so it gets the default.
        let batches = "{\"protocolVersion\":\"2025-03-26\",\"capabilities\":{}}"
        let old = try #require(try Self.reply(server, Self.request("initialize", params: batches)))
        #expect((old["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-11-25")
    }

    @Test func aNotificationOrAClientResponseGetsNoReply() throws {
        let (server, home) = try Self.server()
        _ = home
        for line in [
            "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}",
            "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/cancelled\",\"params\":{\"requestId\":1}}",
            "{\"jsonrpc\":\"2.0\",\"method\":\"no/such\"}",
            "{\"method\":\"no/such\"}",
            "{\"jsonrpc\":\"2.0\",\"id\":5,\"result\":{}}",
            "{\"jsonrpc\":\"2.0\",\"id\":5,\"error\":{\"code\":1,\"message\":\"x\"}}",
            "", "   ", "\t\r",
        ] {
            #expect(server.reply(to: Data(line.utf8)) == nil, "\(line)")
        }
    }

    @Test func pingAnswersAnEmptyResultWithTheRequestsId() throws {
        let (server, home) = try Self.server()
        _ = home
        for id in ["7", "\"abc\"", "0", "-3"] {
            let answer = try #require(try Self.reply(server, Self.request("ping", id: id)))
            #expect((answer["result"] as? [String: Any])?.isEmpty == true, "\(id)")
            let echoed = try JSONSerialization.data(
                withJSONObject: ["id": try #require(answer["id"])], options: .sortedKeys)
            #expect(String(decoding: echoed, as: UTF8.self) == "{\"id\":\(id)}")
        }
    }

    // MARK: Errors

    @Test func eachMalformedMessageGetsItsErrorCode() throws {
        let (server, home) = try Self.server()
        _ = home
        let cases: [(String, Int, Bool)] = [
            ("{not json", -32700, true),
            ("[{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}]", -32600, true),
            ("42", -32600, true),
            ("{\"jsonrpc\":\"2.0\",\"id\":1}", -32600, false),
            ("{\"jsonrpc\":\"1.0\",\"id\":1,\"method\":\"ping\"}", -32600, false),
            ("{\"id\":1,\"method\":\"ping\"}", -32600, false),
            ("{\"jsonrpc\":\"2.0\",\"id\":null,\"method\":\"ping\"}", -32600, true),
            ("{\"jsonrpc\":\"2.0\",\"id\":1.5,\"method\":\"ping\"}", -32600, true),
            ("{\"jsonrpc\":\"2.0\",\"id\":true,\"method\":\"ping\"}", -32600, true),
            ("{\"jsonrpc\":\"2.0\",\"id\":{},\"method\":\"ping\"}", -32600, true),
            ("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\",\"params\":[1]}", -32602, false),
            ("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"server/discover\"}", -32601, false),
            ("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"resources/list\"}", -32601, false),
            ("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":7}", -32600, false),
        ]
        for (line, code, nullId) in cases {
            let answer = try Self.reply(server, line)
            #expect(Self.code(answer) == code, "\(line)")
            if nullId {
                #expect(answer?["id"] is NSNull, "\(line)")
            } else {
                #expect(answer?["id"] as? Int == 1, "\(line)")
            }
            #expect(answer?["result"] == nil, "\(line)")
        }
    }

    @Test func aRevisionOutsideTheListInMetaGetsUnsupportedProtocolVersion() throws {
        let (server, home) = try Self.server()
        _ = home
        for method in ["tools/list", "ping", "initialize", "tools/call", "server/discover"] {
            for revision in ["2026-07-28", "2024-01-01", "x"] {
                let meta =
                    "{\"_meta\":{\"io.modelcontextprotocol/protocolVersion\":\"\(revision)\"}}"
                let answer = try #require(
                    try Self.reply(server, Self.request(method, params: meta)))
                #expect(Self.code(answer) == -32022, "\(method) \(revision)")
                let error = try #require(answer["error"] as? [String: Any])
                #expect(error["message"] as? String == "Unsupported protocol version")
                let data = try #require(error["data"] as? [String: Any])
                #expect(data["supported"] as? [String] == MCPServer.revisions)
                #expect(data["requested"] as? String == revision)
            }
            for revision in MCPServer.revisions {
                let meta =
                    "{\"_meta\":{\"io.modelcontextprotocol/protocolVersion\":\"\(revision)\"}}"
                let answer = try Self.reply(server, Self.request(method, params: meta))
                #expect(Self.code(answer) != -32022, "\(method) \(revision)")
            }
            let wrong = "{\"_meta\":{\"io.modelcontextprotocol/protocolVersion\":2025}}"
            #expect(
                Self.code(try Self.reply(server, Self.request(method, params: wrong))) == -32602,
                "\(method)")
        }
        // A long revision is answered cut to a bound, never echoed whole.
        let long = String(repeating: "9", count: 40_000)
        let meta = "{\"_meta\":{\"io.modelcontextprotocol/protocolVersion\":\"\(long)\"}}"
        let answer = try #require(try Self.reply(server, Self.request("ping", params: meta)))
        let data = (answer["error"] as? [String: Any])?["data"] as? [String: Any]
        #expect((data?["requested"] as? String)?.count == 67)
    }

    @Test func toolsCallChecksTheToolAndItsInputsBeforeAnythingRuns() throws {
        let (server, home) = try Self.server()
        _ = home
        let invalid = [
            "{\"arguments\":{}}",
            "{\"name\":7}",
            "{\"name\":\"start\"}",
            "{\"name\":\"run\",\"arguments\":{}}",
            "{\"name\":\"status\",\"arguments\":[]}",
            "{\"name\":\"status\",\"arguments\":{\"label\":\"a\"}}",
            "{\"name\":\"pick\",\"arguments\":{\"caller\":\"typed\"}}",
            "{\"name\":\"pick\",\"arguments\":{\"model\":5}}",
            "{\"name\":\"pick\",\"arguments\":{\"model\":null}}",
            "{\"name\":\"pick\",\"arguments\":{\"fullLogin\":1}}",
            "{\"name\":\"pick\",\"arguments\":{\"fullLogin\":\"true\"}}",
            "{\"name\":\"pick\",\"arguments\":{\"dryRun\":0}}",
            "{\"name\":\"pick\",\"arguments\":{\"exclude\":\"a\"}}",
            "{\"name\":\"pick\",\"arguments\":{\"exclude\":[\"a\",2]}}",
            "{\"name\":\"pick\",\"arguments\":{\"settings\":\"{}\"}}",
            "{\"name\":\"pick\",\"arguments\":{\"engine\":[\"codex\"]}}",
            "{\"name\":\"pick\",\"arguments\":{\"task\":false}}",
        ]
        for params in invalid {
            let answer = try Self.reply(server, Self.request("tools/call", params: params))
            #expect(Self.code(answer) == -32602, "\(params)")
        }
        // Nothing ran: the home has no data folder.
        #expect(!FileManager.default.fileExists(atPath: home.context.dataRoot.path))
        // The unknown name is not echoed back.
        let named = String(repeating: "z", count: 40_000)
        let answer = try Self.reply(
            server, Self.request("tools/call", params: "{\"name\":\"\(named)\"}"))
        let message = (answer?["error"] as? [String: Any])?["message"] as? String ?? ""
        #expect(!message.contains("zzz") && message.count < 100)
    }

    /// Each input maps to one field of the request, with `--caller` always `launcher`, and a
    /// boolean is a JSON boolean only, at each value.
    @Test func thePickInputsMapToTheRequestTheCommandMakes() throws {
        let empty = try PickInputs.request([:])
        #expect(empty.caller == .launcher && empty.model == nil && empty.settings == nil)
        #expect(!empty.fullLogin && !empty.dryRun && empty.exclude.isEmpty)
        #expect(empty.engine == nil && empty.task == nil)
        let full = try PickInputs.request([
            "model": "sonnet", "settings": ["env": ["K": "v"]], "fullLogin": true,
            "exclude": ["a", "b"], "dryRun": true, "engine": "codex", "task": "review",
        ])
        #expect(full.caller == .launcher && full.model == "sonnet")
        #expect(full.settings == "{\"env\":{\"K\":\"v\"}}")
        #expect(full.fullLogin && full.dryRun && full.exclude == ["a", "b"])
        #expect(full.engine == "codex" && full.task == "review")
        let off = try PickInputs.request(["fullLogin": false, "dryRun": false, "exclude": []])
        #expect(!off.fullLogin && !off.dryRun && off.exclude.isEmpty)
        for value: Any in [NSNumber(value: 1), NSNumber(value: 0), "true", NSNull()] {
            #expect(throws: PickInputs.Invalid.self) {
                try PickInputs.request(["fullLogin": value])
            }
        }
    }

    // MARK: Tool answers that refuse

    @Test func aToolThatRefusesAnswersWithIsErrorAndTheCommandsMessage() throws {
        let (server, home) = try Self.server()
        let missing = try #require(try Self.call(server, "status", "{}"))
        let result = try #require(missing["result"] as? [String: Any])
        #expect(result["isError"] as? Bool == true)
        let content = try #require(result["content"] as? [[String: Any]])
        #expect(content.count == 1 && content[0]["type"] as? String == "text")
        let said = try #require(content[0]["text"] as? String)
        var expected = ""
        do { _ = try ConfigStore(context: home.context).loadRequired() } catch {
            expected = ToolError.text(of: error)
        }
        #expect(!expected.isEmpty && said == expected)
        let pick = try #require(try Self.call(server, "pick", "{\"model\":\"two words\"}"))
        let picked = try #require(pick["result"] as? [String: Any])
        #expect(picked["isError"] as? Bool == true)
        #expect(((picked["content"] as? [[String: Any]])?.first?["text"] as? String) == expected)
    }

    // MARK: Reading lines

    static func reader(_ bytes: [UInt8], limit: Int) -> MCPLineReader {
        let box = ByteBox(bytes)
        return MCPLineReader(limit: limit) { box.next() }
    }

    final class ByteBox {
        private var bytes: [UInt8]
        private var index = 0
        init(_ bytes: [UInt8]) { self.bytes = bytes }
        func next() -> Int32 {
            guard index < bytes.count else { return -1 }
            defer { index += 1 }
            return Int32(bytes[index])
        }
    }

    /// One step under, at and one past the limit, with and without a carriage return.
    @Test func aLineOverTheLimitIsDroppedAndTheNextOneIsRead() {
        let limit = 64
        for (size, kept) in [(limit - 1, true), (limit, true), (limit + 1, false)] {
            let body = [UInt8](repeating: 0x61, count: size)
            let lines = Self.reader(body + [0x0A] + Array("next".utf8), limit: limit)
            #expect(lines.next() == (kept ? .text(Data(body)) : .tooLong), "\(size)")
            #expect(lines.next() == .text(Data("next".utf8)), "\(size)")
            #expect(lines.next() == nil, "\(size)")
            let crlf = Self.reader(body + [0x0D, 0x0A], limit: limit)
            #expect(crlf.next() == (kept ? .text(Data(body)) : .tooLong), "\(size) crlf")
        }
        #expect(Self.reader([], limit: limit).next() == nil)
        let blank = Self.reader([0x0A], limit: limit)
        #expect(blank.next() == .text(Data()))
        #expect(blank.next() == nil)
    }

    @Test func theServerAnswersEveryLineInOrderAndALongLineWithAnError() throws {
        let (server, home) = try Self.server()
        _ = home
        let input =
            Self.request("ping", id: "1") + "\n" + String(repeating: " ", count: 300) + "{}\n"
            + "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}\n"
            + Self.request("tools/list", id: "2")
        var replies: [String] = []
        server.serve(Self.reader(Array(input.utf8), limit: 256)) { replies.append($0) }
        #expect(replies.count == 3)
        let parsed = replies.compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
        #expect(parsed.count == 3)
        #expect(parsed.first?["id"] as? Int == 1)
        #expect(Self.code(parsed.dropFirst().first) == -32600)
        #expect(parsed.dropFirst().first?["id"] is NSNull)
        #expect(parsed.last?["id"] as? Int == 2)
        #expect(MCPServer.maxMessageBytes == 1_048_576)
    }
}
