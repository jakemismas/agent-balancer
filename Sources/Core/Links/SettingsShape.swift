import Foundation

/// The two ways a settings file that parses here is read differently by Claude Code: a comma
/// before a closing brace or bracket, which it refuses, and a repeated key, of which it keeps the
/// last value where the system parser keeps the first. Both leave the hooks that this tool
/// checked out of effect, so the file counts as unreadable.
enum SettingsShape {
    struct Refusal: Error {}

    private enum Place {
        case top
        case tracked
        case other
    }

    private struct Frame {
        var place: Place
        var isObject: Bool
        var keys: Set<String> = []
        var expectKey: Bool
        var childPlace: Place = .other
    }

    /// Keys of the top level that the check reads, so a repeat changes what it finds.
    private static let readKeys: Set<String> = ["hooks", "env", "disableAllHooks", "apiKeyHelper"]

    /// Throws `Refusal` for bytes that hold such a comma or key. It looks at strings only to skip
    /// them, so a hook command may hold `,}` in its own text. Bytes that do not parse at all are
    /// left to the parser.
    static func check(_ data: Data) throws {
        var stack: [Frame] = []
        var lastWasComma = false
        var index = data.startIndex
        let end = data.endIndex
        while index < end {
            let byte = data[index]
            switch byte {
            case 0x20, 0x09, 0x0A, 0x0D:
                break
            case UInt8(ascii: "\""):
                var close = index + 1
                while close < end, data[close] != UInt8(ascii: "\"") {
                    close += data[close] == UInt8(ascii: "\\") ? 2 : 1
                }
                if close >= end { return }
                // Changed in place: a copy of the frame would share the key set and copy it on
                // every insert.
                if let top = stack.indices.last, stack[top].isObject, stack[top].expectKey {
                    let key = decode(data[(index + 1)..<close])
                    let place = stack[top].place
                    if place == .tracked || (place == .top && readKeys.contains(key)) {
                        if !stack[top].keys.insert(key).inserted { throw Refusal() }
                    }
                    stack[top].childPlace =
                        place == .tracked || (place == .top && ["hooks", "env"].contains(key))
                        ? .tracked : .other
                    stack[top].expectKey = false
                }
                index = close
                lastWasComma = false
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                let isObject = byte == UInt8(ascii: "{")
                var place = Place.other
                if let parent = stack.last {
                    place = parent.isObject ? parent.childPlace : parent.place
                } else if isObject {
                    place = .top
                }
                stack.append(Frame(place: place, isObject: isObject, expectKey: isObject))
                lastWasComma = false
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                if lastWasComma { throw Refusal() }
                if !stack.isEmpty { stack.removeLast() }
                lastWasComma = false
            case UInt8(ascii: ","):
                if var frame = stack.last, frame.isObject {
                    frame.expectKey = true
                    stack[stack.count - 1] = frame
                }
                lastWasComma = true
            default:
                lastWasComma = false
            }
            index += 1
        }
    }

    /// A key with its escapes decoded, so `"h\u006foks"` and `"hooks"` are one key.
    private static func decode(_ raw: Data) -> String {
        let quoted = Data([UInt8(ascii: "\"")]) + raw + Data([UInt8(ascii: "\"")])
        if let value = try? BoundedJSON.object(quoted, options: [.fragmentsAllowed])
            as? String
        {
            return value
        }
        return String(decoding: raw, as: UTF8.self)
    }
}
