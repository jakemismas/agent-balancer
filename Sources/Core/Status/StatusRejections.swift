import Foundation

extension StatusBuilder {
    struct RejectionRecord: Codable, Equatable {
        var accountKey: String
        var at: Date
        /// The stamp of the token file the label had when the rejection was recorded, as in
        /// `CurrentEntry.rejectedTokenStamp`; nil when not known.
        var tokenStamp: String? = nil
    }

    struct RejectionsFile: Codable {
        var schemaVersion = 1
        var tokens: [String: RejectionRecord] = [:]
    }
}
