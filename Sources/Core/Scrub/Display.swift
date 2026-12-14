import Foundation

/// Makes an externally derived string safe to print on a terminal.
public enum Display {
    public static let defaultLimit = 120

    /// A percentage with one decimal place and a percent sign, such as `42.5%`.
    public static func percent1(_ value: Double) -> String {
        String(format: "%.1f%%", value)
    }

    /// Replaces every control, format, line and paragraph separator scalar with a visible
    /// `\u{XX}` escape, then caps the length.
    public static func safe(_ text: String, limit: Int = defaultLimit) -> String {
        var out = ""
        var count = 0
        for scalar in text.unicodeScalars {
            if count >= limit {
                out += "..."
                break
            }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate,
                .privateUse, .unassigned:
                out += "\\u{" + String(scalar.value, radix: 16) + "}"
            default:
                out.unicodeScalars.append(scalar)
            }
            count += 1
        }
        return out
    }
}

/// The time zone the short times in texts are written in. It is the person's own zone; tests bind
/// one fixed zone so golden files do not depend on the machine. With nothing bound or set it
/// follows the system zone, so a running process reads a zone change at its next read.
public enum LocalTime {
    nonisolated(unsafe) private static var own: TimeZone?

    /// A zone for one task and the tasks it starts, so tests in different zones run side by side.
    /// Only tests bind it.
    @TaskLocal package static var taskZone: TimeZone?

    public static var zone: TimeZone {
        get { taskZone ?? own ?? TimeZone.current }
        set { own = newValue }
    }
}
