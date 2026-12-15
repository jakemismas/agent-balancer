import Foundation

/// The text `status --json` prints, in one place, so the MCP server's `status` tool answers with
/// the document `status --json --cached` prints, less the fields `mcpText(of:)` leaves out.
extension StatusBuilder {
    /// The document rebuilt with `observations`. Throws `Messages.statusBusy` when the history
    /// lock stayed held, so nothing was built.
    public static func requiredDocument(
        context: ToolContext, observations: StatusObservations
    ) throws -> StatusDocument {
        guard let document = try rebuild(context: context, observations: observations) else {
            throw ToolError(Messages.statusBusy)
        }
        return document
    }

    /// The document as `status --json` prints it, before the line break.
    public static func text(of document: StatusDocument) throws -> String {
        String(decoding: try StatusDocument.encoder().encode(document), as: UTF8.self)
    }

    /// `status --json --cached`: the document rebuilt from saved readings with no observation,
    /// so no child process starts, as the command prints it before the line break.
    public static func cachedText(context: ToolContext) throws -> String {
        _ = try ConfigStore(context: context).loadRequired()
        return try text(
            of: requiredDocument(context: context, observations: StatusObservations()))
    }

    /// The MCP `status` tool's answer: the status document `text` without each account's `email`
    /// and `planTier`, each running session's `name` and each other engine account's `plan`. The
    /// answer goes into the client's model context, and so to that client's vendor. A document of
    /// another shape throws, so nothing is sent unchecked.
    static func mcpText(of text: String) throws -> String {
        let unexpected = ToolError("The status document has an unexpected shape.")
        guard var document = try BoundedJSON.object(Data(text.utf8)) as? [String: Any],
            let accounts = document["accounts"] as? [[String: Any]]
        else { throw unexpected }
        document["accounts"] = try accounts.map { account in
            var row = account.filter { $0.key != "email" && $0.key != "planTier" }
            guard var inUse = row["inUse"] as? [String: Any],
                let sessions = inUse["sessions"] as? [[String: Any]]
            else { throw unexpected }
            inUse["sessions"] = sessions.map { $0.filter { $0.key != "name" } }
            row["inUse"] = inUse
            return row
        }
        if let engines = document["engines"] {
            guard let entries = engines as? [String: [String: Any]] else { throw unexpected }
            document["engines"] = try entries.mapValues { entry in
                guard let rows = entry["accounts"] as? [[String: Any]] else { throw unexpected }
                var kept = entry
                kept["accounts"] = rows.map { $0.filter { $0.key != "plan" } }
                return kept
            }
        }
        let data = try StatusDocument.encoder().encode(ParsedJSON(value: document))
        return String(decoding: data, as: UTF8.self)
    }
}

/// A parsed JSON value, written back by the encoder `status --json` uses, so each number keeps
/// the form the command printed: `41.3`, never `41.299999999999997`.
private struct ParsedJSON: Encodable {
    let value: Any

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch value {
        case is NSNull: try c.encodeNil()
        case let text as String: try c.encode(text)
        case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID():
            try c.encode(number.boolValue)
        case let number as NSNumber where CFNumberIsFloatType(number):
            try c.encode(number.doubleValue)
        case let number as NSNumber: try c.encode(number.int64Value)
        case let list as [Any]: try c.encode(list.map { ParsedJSON(value: $0) })
        case let object as [String: Any]: try c.encode(object.mapValues { ParsedJSON(value: $0) })
        default:
            throw EncodingError.invalidValue(
                value, .init(codingPath: c.codingPath, debugDescription: "Not a JSON value."))
        }
    }
}
