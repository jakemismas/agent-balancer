import Foundation

/// The one door from bytes to a JSON parser. Foundation's parsers descend one call per level of
/// nesting, so a few kilobytes of brackets in a file, a child's line or a request line can run a
/// thread out of stack and end the process. Bytes nested deeper than `maxDepth` never reach a
/// parser: they fail as bytes that do not parse fail.
public enum BoundedJSON {
    /// Eight times the deepest JSON in the test fixtures (8 levels; the tool's own files reach 6),
    /// and far below the about 500 levels that ended a reader.
    public static let maxDepth = 64

    /// True when no array or object in `data` is nested more than `maxDepth` levels deep. Brackets
    /// inside strings do not count. A zero byte never occurs in UTF-8 JSON and marks another
    /// encoding, which this byte scan cannot follow, so it fails too. One pass, no recursion.
    public static func fits(_ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            var depth = 0
            var inString = false
            var escaped = false
            for byte in bytes {
                if byte == 0 { return false }
                if inString {
                    if escaped {
                        escaped = false
                    } else if byte == 0x5C {
                        escaped = true
                    } else if byte == 0x22 {
                        inString = false
                    }
                    continue
                }
                switch byte {
                case 0x22:
                    inString = true
                case 0x5B, 0x7B:
                    depth += 1
                    if depth > maxDepth { return false }
                case 0x5D, 0x7D:
                    if depth > 0 { depth -= 1 }
                default:
                    break
                }
            }
            return true
        }
    }

    /// Foundation's words for bytes that are not JSON, which name no cause.
    static let notJSON = "The given data was not valid JSON."

    /// The kind of error `JSONSerialization` throws for bytes that do not parse. A zero byte fails
    /// the check whatever the depth, so bytes that hold one get the debug text that names no cause.
    static func unparsable(_ data: Data) -> NSError {
        NSError(
            domain: NSCocoaErrorDomain, code: NSPropertyListReadCorruptError,
            userInfo: [
                NSDebugDescriptionErrorKey: data.contains(0)
                    ? notJSON : "Too many nested arrays or dictionaries."
            ])
    }

    /// `JSONSerialization.jsonObject(with:options:)` for bytes that fit; other bytes throw as bytes
    /// that do not parse do.
    public static func object(
        _ data: Data, options: JSONSerialization.ReadingOptions = []
    ) throws -> Any {
        guard fits(data) else { throw unparsable(data) }
        return try JSONSerialization.jsonObject(with: data, options: options)
    }

    /// `decoder.decode(type, from: data)` for bytes that fit; other bytes throw as bytes that do not
    /// parse do.
    public static func decode<T: Decodable>(
        _ type: T.Type, from data: Data, using decoder: JSONDecoder
    ) throws -> T {
        guard fits(data) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: [], debugDescription: notJSON, underlyingError: unparsable(data)))
        }
        return try decoder.decode(type, from: data)
    }
}
