import Foundation

/// The one shape `agy usage --json` is read in, kept here alone so a recorded reply replaces it in
/// one edit. Google documents the command's columns and not its field names: one row per quota
/// limit, with the model group, the limit, how much is left and when it resets, and the models of a
/// group share a weekly limit and a five-hour limit (antigravity.google/docs/cli/commands/usage).
/// The names below are derived from those columns; the reset time takes the name and the form of
/// the `reset_time` field the vendor's status line page documents. Until a reply from a real
/// account is recorded, a reply of any other shape reads as unavailable, never as a guess.
public enum AntigravityShape {
    static let groupKey = "model_group"
    static let limitKey = "limit"
    static let remainingKey = "remaining_percent"
    static let resetKey = "reset_time"
    /// The keys of a row, all required, and no others.
    static let rowKeys: Set<String> = [groupKey, limitKey, remainingKey, resetKey]
    /// The limits every group shares, by the window name a reading keeps each under.
    static let limits: [String: String] = [
        "five_hour": WindowName.fiveHour, "weekly": WindowName.sevenDay,
    ]
    /// The most model groups one reply may name, which bounds what a reading keeps.
    public static let maxGroups = 8
    /// The longest model group name a reading keeps.
    static let maxGroupLength = 48
    /// The longest run of letters, digits and underscores a model group name holds; a longer run
    /// has the shape of an account id or a key, which no output may show.
    static let maxGroupRun = 16

    /// A model group name as a reply may give it and a person may name it: letters, digits,
    /// spaces and `. _ ( ) + / -`, starting with a letter or digit, with no run of more than 16
    /// letters, digits and underscores. An address, an id, a quote or a control character is
    /// never one.
    public static func isGroupName(_ text: String) -> Bool {
        guard (1...maxGroupLength).contains(text.utf8.count) else { return false }
        return text.range(of: #"\A[A-Za-z0-9][A-Za-z0-9 ._()+/-]*\z"#, options: .regularExpression)
            != nil
            && text.range(of: "[A-Za-z0-9_]{\(maxGroupRun + 1)}", options: .regularExpression)
                == nil
    }

    /// What one run of the usage command says: a reading with each group's windows, or why there
    /// is none. A failure names a key of this shape and never holds vendor text.
    static func read(_ output: RunOutput, now: Date) -> ReadOutcome {
        if output.timedOut { return .unavailable(.timeout) }
        if output.truncated { return .unavailable(.vendorChanged(field: "reply size")) }
        // Google documents no exit status, so any failed run reads as signed out.
        guard output.status == 0 else { return .unavailable(.signedOut) }
        // A list of objects nests two deep; a reply nested deeper never reaches the JSON reader.
        guard nesting(output.stdout) <= 2,
            let rows = (try? BoundedJSON.object(Data(output.stdout.utf8)))
                as? [Any], !rows.isEmpty, rows.count <= maxGroups * limits.count
        else { return .unavailable(.vendorChanged(field: "rows")) }
        let readAt = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
        var groups: [String: [String: WindowReading]] = [:]
        for raw in rows {
            switch row(raw, readAt: readAt) {
            case .failure(let drift):
                return .unavailable(drift.reason)
            case .success(let found):
                guard groups[found.group]?[found.window] == nil else {
                    return .unavailable(.vendorChanged(field: limitKey))
                }
                groups[found.group, default: [:]][found.window] = found.reading
            }
        }
        // Each group shares both limits, so a group without one is out of shape.
        guard groups.count <= maxGroups,
            groups.values.allSatisfy({ Set($0.keys) == Set(limits.values) })
        else { return .unavailable(.vendorChanged(field: limitKey)) }
        var reading = Reading(source: ReadingSource.usageCommand, readAt: readAt)
        reading.engine = Engine.antigravity
        reading.groups = groups
        return .reading(reading)
    }

    /// One row: exactly the four keys, each of its type and range.
    static func row(_ raw: Any, readAt: Date) -> Result<
        (group: String, window: String, reading: WindowReading), AntigravityDrift
    > {
        guard let object = raw as? [String: Any] else { return .failure(AntigravityDrift("rows")) }
        for key in rowKeys.sorted() where object[key] == nil {
            return .failure(AntigravityDrift(key))
        }
        guard Set(object.keys) == rowKeys else { return .failure(AntigravityDrift("unknown key")) }
        guard let group = object[groupKey] as? String, isGroupName(group) else {
            return .failure(AntigravityDrift(groupKey))
        }
        guard let limit = object[limitKey] as? String, let window = limits[limit] else {
            return .failure(AntigravityDrift(limitKey))
        }
        guard let left = CodexContract.number(object[remainingKey]), left.isFinite, left >= 0,
            left <= 100
        else { return .failure(AntigravityDrift(remainingKey)) }
        // A reset time far outside its window would pin the window, so it fails.
        guard let text = object[resetKey] as? String, let resets = resetTime(text),
            ResetBounds.contains(resets, window: window, readAt: readAt)
        else { return .failure(AntigravityDrift(resetKey)) }
        let reading = WindowReading(usedPercent: 100 - left, resetsAt: resets, readAt: readAt)
        return .success((group, window, reading))
    }

    /// The deepest nesting of lists and objects in `text`, outside strings, in one pass.
    static func nesting(_ text: String) -> Int {
        var depth = 0
        var deepest = 0
        var inString = false
        var escaped = false
        for byte in text.utf8 {
            if inString {
                if escaped {
                    escaped = false
                } else if byte == UInt8(ascii: "\\") {
                    escaped = true
                } else if byte == UInt8(ascii: "\"") {
                    inString = false
                }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""): inString = true
            case UInt8(ascii: "["), UInt8(ascii: "{"):
                depth += 1
                deepest = max(deepest, depth)
            case UInt8(ascii: "]"), UInt8(ascii: "}"): depth -= 1
            default: break
            }
        }
        return deepest
    }

    /// An ISO 8601 time in UTC or with an offset, whole or fractional seconds, and nothing else.
    static func resetTime(_ text: String) -> Date? {
        guard text.utf8.count <= 40,
            text.range(
                of:
                    #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?(Z|[+-][0-9]{2}:[0-9]{2})\z"#,
                options: .regularExpression) != nil
        else { return nil }
        return SnapshotDates.parse(text)
    }
}

/// Why a reply is out of shape, carried as an error inside the shape's own functions.
struct AntigravityDrift: Error {
    let reason: Unavailable
    init(_ field: String) { reason = .vendorChanged(field: field) }
}
