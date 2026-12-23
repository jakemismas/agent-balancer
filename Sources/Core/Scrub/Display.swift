import Foundation

/// Makes an externally derived string safe to print on a terminal.
public enum Display {
    public static let defaultLimit = 120

    /// A percentage with one decimal place and a percent sign, such as `42.5%`.
    public static func percent1(_ value: Double) -> String {
        let text = String(format: "%.1f%%", value)
        // The format keeps the sign of a value that rounds to zero, such as a saved -0.
        return text == "-0.0%" ? "0.0%" : text
    }

    /// The first line of `text` that is not empty, with tokens cut, through `safe` and cut at 240
    /// characters unless `whole`: the line the menu's refresh error and the Manage accounts bar
    /// show.
    static func firstLine(_ text: String, whole: Bool = false) -> String {
        let line =
            text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        // ChildProcess.run cuts tokens from a run's output; a thrown error's text is cut only here.
        return safe(Scrubber.tokenPass(line), limit: whole ? Int.max : 240)
    }

    /// A name that a person typed: tokens are cut first, so a token typed in the place of a label
    /// is never printed back. Not part of `safe`, which also shows paths and commands to copy.
    public static func typed(_ text: String, limit: Int = defaultLimit) -> String {
        safe(Scrubber.tokenPass(text), limit: limit)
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
        get { taskZone ?? own ?? system }
        set { own = newValue }
    }

    /// The system zone as it is now. Foundation keeps the zone it first found until it is told to
    /// look again, so the menu app or the MCP server, which run for days, would keep the zone they
    /// started in after the Mac moves to another.
    static var system: TimeZone {
        NSTimeZone.resetSystemTimeZone()
        return TimeZone.current
    }
}
