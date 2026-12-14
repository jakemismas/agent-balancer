import Core
import Foundation
import Testing

/// Golden files of what the commands print and write today. A missing file is recorded and the
/// test fails once, so the recorded text gets read before it is kept.
enum Golden {
    static let folder = Support.root.appendingPathComponent("Tests/Fixtures/golden")

    static func check(_ name: String, _ text: String) {
        let url = folder.appendingPathComponent("engine-\(name).txt")
        guard let saved = FileManager.default.contents(atPath: url.path) else {
            try? Data(text.utf8).write(to: url)
            Issue.record("Recorded the golden file engine-\(name).txt. Review it and run again.")
            return
        }
        #expect(String(decoding: saved, as: UTF8.self) == text, "golden engine-\(name).txt")
    }

    /// `text` with every value that changes from run to run replaced by a name: the home folder,
    /// times, ages counted from now and lease ids.
    static func mask(_ text: String, home: URL) -> String {
        var out = text
        for path in [home.path, home.resolvingSymlinksInPath().path] where !path.isEmpty {
            // JSON output writes each slash as an escaped one.
            out = out.replacingOccurrences(
                of: path.replacingOccurrences(of: "/", with: "\\/"), with: "<home>")
            out = out.replacingOccurrences(of: path, with: "<home>")
        }
        let rules: [(String, String)] = [
            (#"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:?\d{2})?"#, "<time>"),
            (#"\d{4}-\d{2}-\d{2}"#, "<date>"),
            (#"(Mon|Tue|Wed|Thu|Fri|Sat|Sun) \d{1,2}:\d{2} [AP]M"#, "<weekday and time>"),
            (#"\d{1,2}:\d{2} [AP]M"#, "<clock>"),
            (#""tokenStamp" : "[^"]*""#, #""tokenStamp" : "<stamp>""#),
            // Counted from now, so it moves when a slow run crosses a minute or a day.
            (#""readingsAge" : \d+"#, #""readingsAge" : <age>"#),
            (#""daysLeft" : \d+(\.\d+)?"#, #""daysLeft" : <days>"#),
            (#"l-[0-9a-f]{8}"#, "<lease>"),
            (#"r-[0-9a-f]{6}"#, "<record>"),
        ]
        for (pattern, name) in rules {
            out = out.replacingOccurrences(
                of: pattern, with: name, options: .regularExpression)
        }
        return out
    }

    /// stdout, then stderr and the exit status, under headings.
    static func transcript(_ out: Support.Output, home: URL) -> String {
        let body =
            "exit \(out.status)\n--- stdout\n" + String(decoding: out.stdout, as: UTF8.self)
            + "--- stderr\n" + String(decoding: out.stderr, as: UTF8.self)
        return mask(body, home: home)
    }
}
