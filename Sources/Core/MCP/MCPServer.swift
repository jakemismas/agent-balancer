import Foundation

/// The MCP server `agent-balancer mcp` runs: newline-delimited JSON-RPC 2.0 on standard input and
/// output, serving the two tools of `MCPTool` and no other. It answers one message at a time, in
/// the order they came, and never sends a request of its own (docs/CONTRACT.md, "Serve status and
/// pick over MCP").
public struct MCPServer: Sendable {
    /// The protocol revisions the server answers, newest first. 2025-03-26 is left out: a server
    /// of that revision must take batches, which this one refuses.
    public static let revisions = ["2025-11-25", "2025-06-18", "2024-11-05"]
    /// The longest message line, in bytes. A longer one is answered with an error and never parsed.
    public static let maxMessageBytes = 1_048_576
    /// The key of `params._meta` under which a request names the revision it speaks.
    static let revisionKey = "io.modelcontextprotocol/protocolVersion"

    /// The JSON-RPC and MCP error codes the server answers with.
    enum Code: Int {
        case parseError = -32700
        case invalidRequest = -32600
        case methodNotFound = -32601
        case invalidParams = -32602
        case internalError = -32603
        case unsupportedRevision = -32022
    }

    let tools: MCPTools

    public init(context: ToolContext) {
        tools = MCPTools(context: context)
    }

    /// Answers every line `lines` reads, in order, until its input ends. `emit` gets each reply:
    /// one JSON-RPC message with no line break in it.
    public func serve(_ lines: MCPLineReader, emit: (String) -> Void) {
        while let line = lines.next() {
            // No run loop drains a pool on this thread, so each message drains its own, or the
            // pipes of every child a pick starts stay open for the whole session.
            autoreleasepool {
                switch line {
                case .tooLong:
                    emit(
                        Self.error(
                            id: NSNull(), .invalidRequest,
                            "Invalid request: the message is longer than \(Self.maxMessageBytes) bytes."
                        ))
                case .text(let data):
                    if let reply = reply(to: data) { emit(reply) }
                }
            }
        }
    }

    /// The reply to one message line, or nil for a notification, a client's response and a blank
    /// line, which get none.
    public func reply(to data: Data) -> String? {
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }) { return nil }
        guard let parsed = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        else {
            return Self.error(id: NSNull(), .parseError, "Parse error: the message is not JSON.")
        }
        guard let message = parsed as? [String: Any] else {
            return Self.error(
                id: NSNull(), .invalidRequest, "Invalid request: send one JSON object per line.")
        }
        let id = message["id"]
        guard let method = message["method"] as? String else {
            // The server sends no request, so a response from the client needs no answer.
            if id != nil, message["result"] != nil || message["error"] != nil { return nil }
            return Self.error(
                id: Self.echo(id), .invalidRequest, "Invalid request: the method is missing.")
        }
        // A notification gets no reply, not even an error.
        guard let id else { return nil }
        guard message["jsonrpc"] as? String == "2.0" else {
            return Self.error(
                id: Self.echo(id), .invalidRequest, "Invalid request: jsonrpc must be \"2.0\".")
        }
        guard Self.isValidId(id) else {
            return Self.error(
                id: NSNull(), .invalidRequest,
                "Invalid request: the id must be a string or an integer.")
        }
        var params: [String: Any] = [:]
        if let given = message["params"], !(given is NSNull) {
            guard let object = given as? [String: Any] else {
                return Self.error(
                    id: id, .invalidParams, "Invalid params: params must be an object.")
            }
            params = object
        }
        if let meta = params["_meta"] as? [String: Any], let named = meta[Self.revisionKey] {
            guard let revision = named as? String else {
                return Self.error(
                    id: id, .invalidParams, "Invalid params: the protocol version must be a string."
                )
            }
            guard Self.revisions.contains(revision) else {
                return Self.error(
                    id: id, .unsupportedRevision, "Unsupported protocol version",
                    data: [
                        "supported": Self.revisions, "requested": Display.safe(revision, limit: 64),
                    ]
                )
            }
        }
        switch method {
        case "initialize":
            return Self.result(id: id, Self.initialize(params))
        case "ping":
            return Self.result(id: id, [:])
        case "tools/list":
            return Self.result(id: id, ["tools": MCPTool.allCases.map(\.definition)])
        case "tools/call":
            return call(id: id, params)
        default:
            return Self.error(id: id, .methodNotFound, "Method not found.")
        }
    }

    /// The answer to `initialize`: the revision the client asked for when the server speaks it,
    /// else the newest one, and the one capability, tools.
    static func initialize(_ params: [String: Any]) -> [String: Any] {
        let asked = params["protocolVersion"] as? String
        let revision = asked.flatMap { revisions.contains($0) ? $0 : nil } ?? revisions[0]
        return [
            "protocolVersion": revision,
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": "agent-balancer", "version": Version.current],
        ]
    }

    /// `tools/call`: a tool the server lists, with arguments its input schema allows.
    func call(id: Any, _ params: [String: Any]) -> String {
        guard let name = params["name"] as? String else {
            return Self.error(id: id, .invalidParams, "Invalid params: name must be a string.")
        }
        guard let tool = MCPTool(rawValue: name) else {
            return Self.error(
                id: id, .invalidParams,
                "Invalid params: unknown tool. The tools are status and pick."
            )
        }
        var arguments: [String: Any] = [:]
        if let given = params["arguments"], !(given is NSNull) {
            guard let object = given as? [String: Any] else {
                return Self.error(
                    id: id, .invalidParams, "Invalid params: arguments must be an object.")
            }
            arguments = object
        }
        switch tools.call(tool, arguments: arguments) {
        case .invalid(let reason):
            return Self.error(id: id, .invalidParams, "Invalid arguments: " + reason)
        case .answer(let text, let isError):
            return Self.result(
                id: id, ["content": [["type": "text", "text": text]], "isError": isError])
        }
    }

    /// A request id: a string or an integer, never null, a fraction or a boolean.
    static func isValidId(_ id: Any) -> Bool {
        if id is String { return true }
        guard let number = id as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return false
        }
        return !CFNumberIsFloatType(number)
    }

    /// The id to answer an invalid request with: its own when valid, else null.
    static func echo(_ id: Any?) -> Any {
        guard let id, isValidId(id) else { return NSNull() }
        return id
    }

    static func result(id: Any, _ result: [String: Any]) -> String {
        line(["jsonrpc": "2.0", "id": id, "result": result])
    }

    static func error(id: Any, _ code: Code, _ message: String, data: [String: Any]? = nil)
        -> String
    {
        var error: [String: Any] = ["code": code.rawValue, "message": message]
        if let data { error["data"] = data }
        return line(["jsonrpc": "2.0", "id": id, "error": error])
    }

    /// One message as one line: the encoder writes no line break outside a string, and escapes
    /// any inside one.
    static func line(_ object: [String: Any]) -> String {
        guard
            let data = try? JSONSerialization.data(
                withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else {
            return
                "{\"error\":{\"code\":\(Code.internalError.rawValue),\"message\":\"Internal error.\"},\"id\":null,\"jsonrpc\":\"2.0\"}"
        }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Reads one message line at a time from a byte source and keeps at most one byte more than
/// `MCPServer.maxMessageBytes` of a line, so a longer one costs no more memory than that.
public struct MCPLineReader {
    public enum Line: Equatable, Sendable {
        /// One line without its line break, and without a carriage return before it.
        case text(Data)
        /// A line longer than the limit, read to its end and dropped.
        case tooLong
    }

    private let byte: () -> Int32
    private let limit: Int

    /// `byte` returns the next byte of the input, or a negative number once it has ended.
    public init(limit: Int = MCPServer.maxMessageBytes, byte: @escaping () -> Int32) {
        self.limit = limit
        self.byte = byte
    }

    /// The next line, or nil once the input has ended. A last line with no line break counts.
    public func next() -> Line? {
        var bytes: [UInt8] = []
        var over = false
        var started = false
        while true {
            let value = byte()
            if value < 0 {
                if !started { return nil }
                break
            }
            started = true
            if value == 0x0A { break }
            // One byte past the limit is kept, so a carriage return before the break never counts.
            if bytes.count <= limit {
                bytes.append(UInt8(truncatingIfNeeded: value))
            } else {
                over = true
            }
        }
        if bytes.last == 0x0D { bytes.removeLast() }
        if over || bytes.count > limit { return .tooLong }
        return .text(Data(bytes))
    }
}
