import Foundation
import Testing

/// Where scripts/capture-readme.sh puts a run's pictures, read from the script as written: only a
/// whole README set reaches docs/media and design/screenshots, so `--only` and `--set next` write
/// neither folder, and each of the design reference's seven pictures is a copy of the run's
/// picture of the same view in the same appearance.
@Suite struct CaptureCopyTests {
    static let script = "scripts/capture-readme.sh"

    /// Each picture in design/screenshots and the picture of the README set it is a copy of.
    static let designPictures = [
        "manage-folders-light": "manage-folders-light",
        "manage-folders-dark": "manage-folders-dark",
        "manage-tokens-light": "manage-tokens-light",
        "manage-tokens-dark": "manage-tokens-dark",
        "render-light": "menu-light",
        "render-dark": "menu-dark",
        "render-full-light": "hero-light",
    ]

    /// The test that a run made the whole README set, and the two copies that only it runs.
    static let wholeSet = #"if [ "$SET" = readme ] && [ -z "$ONLY" ]; then"#
    static let mediaCopy =
        #"while read -r name _; do cp "$RUN/pictures/$name.png" "docs/media/$name.png"; done <<EOF"#
    static let designCopy =
        #"while read -r shot name; do cp "$RUN/pictures/$name.png" "design/screenshots/$shot.png"; done <<EOF"#

    /// The rows of the here-document that `line` opens, each split into its words.
    static func table(openedBy line: String, in lines: [String]) throws -> [[String]] {
        let start = try #require(lines.firstIndex(of: line), "\(line)")
        return lines[(start + 1)...].prefix { $0 != "EOF" }
            .map { $0.split(separator: " ").map(String.init) }
    }

    /// The names of the README set's pictures, the first word of each row of its table.
    static func readmeSet(_ lines: [String]) throws -> [String] {
        let start = try #require(lines.firstIndex(of: "readme)"))
        return lines[(start + 1)...].prefix { $0 != ";;" }
            .map {
                $0.replacingOccurrences(of: #"PICTURES=""#, with: "")
                    .replacingOccurrences(of: "\"", with: "").split(separator: " ")
            }
            .filter { $0.count == 6 }.map { String($0[0]) }
    }

    /// The light or dark at the end of a picture's name.
    static func look(_ name: String) -> String? {
        name.split(separator: "-").last.map(String.init)
    }

    /// Each of the seven pictures, once, from the README set's picture of its view in the same
    /// look; design/screenshots holds no other picture, so each picture there comes from the
    /// running app.
    @Test func eachDesignPictureIsACopyOfTheReadmePictureOfItsView() throws {
        let lines = try CaptureGuardTests.lines(Self.script)
        let rows = try Self.table(openedBy: Self.designCopy, in: lines)
        #expect(rows.count == Self.designPictures.count, "\(rows)")
        var copied: [String: String] = [:]
        for row in rows {
            try #require(row.count == 2, "\(row)")
            #expect(copied.updateValue(row[1], forKey: row[0]) == nil, "\(row[0]) twice")
        }
        #expect(copied == Self.designPictures)
        let set = try Self.readmeSet(lines)
        #expect(set.count == 8, "\(set)")
        for (shot, picture) in copied.sorted(by: { $0.key < $1.key }) {
            #expect(set.contains(picture), "\(shot) from \(picture)")
            #expect(Self.look(shot) != nil && Self.look(shot) == Self.look(picture), "\(shot)")
        }
        let folder = Support.root.appendingPathComponent("design/screenshots")
        let held = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { !$0.hasPrefix(".") }
        #expect(held.sorted() == Self.designPictures.keys.map { $0 + ".png" }.sorted())
    }

    /// Both copies run in the one block a run reaches only after its loop has made every
    /// picture, and only with the README set and no `--only`; no other line of code names
    /// either folder, so `--only` and `--set next` write neither.
    @Test func onlyAWholeReadmeSetReachesEitherFolder() throws {
        let lines = try CaptureGuardTests.lines(Self.script)
        let loop = lines.firstIndex(of: "while read -r name target fixture look width account; do")
        let made = loop.flatMap { start in lines[start...].firstIndex(of: "done <<EOF") }
        let whole = lines.firstIndex(of: Self.wholeSet)
        let end = whole.flatMap { start in lines[start...].firstIndex(of: "fi") }
        let order = [
            made, whole, lines.firstIndex(of: Self.mediaCopy),
            lines.firstIndex(of: Self.designCopy), end,
        ]
        #expect(CaptureGuardTests.inOrder(order), "\(order)")
        #expect(lines.filter { $0 == Self.wholeSet }.count == 1)
        for (index, line) in lines.enumerated() where !line.hasPrefix("#") {
            guard line.contains("docs/media") || line.contains("design/screenshots") else {
                continue
            }
            let inside = whole.map { $0 < index } == true && end.map { index < $0 } == true
            #expect(inside, "line \(index + 1): \(line)")
        }
    }

    /// The header says where the README set goes and that `--only` leaves both folders alone,
    /// the message a whole set ends with names both, and so does the layout's row of the script.
    @Test func theHeaderTheClosingMessageAndTheLayoutNameBothFolders() throws {
        let lines = try CaptureGuardTests.lines(Self.script)
        let header = lines.dropFirst().prefix { $0.hasPrefix("#") }
            .map { $0.drop { $0 == "#" || $0 == " " } }.joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for phrase in [
            "Makes the README pictures in docs/media, and seven of them in design/screenshots",
            "--set readme the eight README pictures, copied into docs/media, and seven of them into design/screenshots",
            "--only makes one picture of the set into the run folder and leaves docs/media and design/screenshots alone",
        ] {
            #expect(header.contains(phrase), "\(phrase)")
        }
        let whole = try #require(lines.firstIndex(of: Self.wholeSet))
        let messages = lines[whole...].prefix { $0 != "fi" }.filter { $0.hasPrefix("echo ") }
        #expect(
            messages.contains { $0.contains("docs/media") && $0.contains("design/screenshots") },
            "\(messages)")
        let row = try ContractAndArchitectureTextTests.layoutRow(Self.script)
        #expect(row.contains("docs/media/") && row.contains("design/screenshots/"), "\(row)")
    }
}
