import Foundation

/// The text `status --json` prints, in one place, so the MCP server's `status` tool answers with
/// the bytes `status --json --cached` prints.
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
}
