import Foundation
import Testing

@testable import Core

/// JSON text nested to a known depth, for the depth check and the readers behind it. Deep text
/// reaches a parser only through `BoundedJSON`: a parser without the check can run out of stack on
/// it and end the whole test process.
enum DeepJSON {
    static let limit = BoundedJSON.maxDepth

    /// A value nested exactly `depth` levels deep: `{"d":{"d":0}}` and `[[0]]` are 2.
    static func value(_ depth: Int, object: Bool = true) -> String {
        object
            ? String(repeating: #"{"d":"#, count: depth) + "0"
                + String(repeating: "}", count: depth)
            : String(repeating: "[", count: depth) + "0" + String(repeating: "]", count: depth)
    }

    /// `document`, a JSON object, with a value nested `depth` levels deep as its first member, so
    /// the whole document is `depth + 1` levels deep.
    static func planted(_ document: String, depth: Int, object: Bool = true) -> String {
        #"{"deep":"# + value(depth, object: object) + "," + document.drop { $0 != "{" }.dropFirst()
    }

    /// A document at the limit; the ones past it (one level past, as an object and as an array,
    /// and 600 levels deep, as an array and as an object); and the document cut short.
    struct Variants {
        var atLimit: String
        var past: [String]
        var truncated: String
    }

    static func variants(of document: String) -> Variants {
        let trimmed = document.trimmingCharacters(in: .whitespacesAndNewlines)
        return Variants(
            atLimit: planted(document, depth: limit - 1),
            past: [
                planted(document, depth: limit), planted(document, depth: limit, object: false),
                planted(document, depth: 600, object: false), planted(document, depth: 600),
            ],
            truncated: String(trimmed.dropLast()))
    }
}

/// The depth check and the two doors that run it before a parser.
@Suite struct BoundedJSONTests {
    static let limit = BoundedJSON.maxDepth

    static func fits(_ text: String) -> Bool { BoundedJSON.fits(Data(text.utf8)) }

    /// Arrays and objects in turn, `depth` levels: `[{"a":[0]}]` is 3.
    static func alternating(_ depth: Int) -> String {
        let opens = (0..<depth).map { $0 % 2 == 0 ? "[" : #"{"a":"# }
        let closes = (0..<depth).reversed().map { $0 % 2 == 0 ? "]" : "}" }
        return opens.joined() + "0" + closes.joined()
    }

    static func thrown(_ body: () throws -> Any) -> (any Error)? {
        do {
            _ = try body()
            return nil
        } catch {
            return error
        }
    }

    // MARK: The check

    @Test(arguments: [BoundedJSON.maxDepth - 1, BoundedJSON.maxDepth, BoundedJSON.maxDepth + 1])
    func theCheckPassesUpToTheLimitAndFailsPastIt(_ depth: Int) {
        let fits = depth <= Self.limit
        #expect(Self.fits(DeepJSON.value(depth)) == fits)
        #expect(Self.fits(DeepJSON.value(depth, object: false)) == fits)
        #expect(Self.fits(Self.alternating(depth)) == fits)
        #expect(Self.fits(DeepJSON.planted(#"{"a":1}"#, depth: depth - 1)) == fits)
    }

    @Test func scalarsAndShallowDocumentsPass() {
        for text in ["", "0", #""x""#, "null", "{}", "[]", #"{"a":[1,{"b":null}],"c":"d"}"#] {
            #expect(Self.fits(text), "\(text)")
        }
    }

    @Test func siblingsDoNotAddUp() {
        let siblings = "[" + Array(repeating: "{}", count: 10_000).joined(separator: ",") + "]"
        #expect(Self.fits(siblings))
        let below = DeepJSON.value(Self.limit - 1)
        #expect(Self.fits("[" + below + "," + below + "]"))
        #expect(!Self.fits("[" + below + "," + DeepJSON.value(Self.limit) + "]"))
    }

    @Test func closersBeforeAnyOpenerGiveNoRoom() {
        let closers = String(repeating: "]}", count: 50)
        #expect(Self.fits(closers + DeepJSON.value(Self.limit)))
        #expect(!Self.fits(closers + DeepJSON.value(Self.limit + 1)))
    }

    @Test func bracketsInsideStringsDoNotCount() {
        let brackets = String(repeating: "{[", count: 1_000)
        #expect(Self.fits(#"{"s":""# + brackets + #""}"#))
        #expect(Self.fits(#"{""# + brackets + #"":1}"#))
        #expect(Self.fits(#"[""# + String(repeating: "]", count: 1_000) + #"",["# + "0]]"))
        #expect(!Self.fits(#"{"s":"# + brackets))
    }

    @Test func escapedQuotesInsideStringsDoNotEndThem() {
        let brackets = String(repeating: "[", count: 1_000)
        // An escaped quote keeps the string open, so the brackets after it are text.
        #expect(Self.fits(#"{"s":"a\""# + brackets + #""}"#))
        // An escaped backslash then a quote: the quote ends the string and the brackets count.
        #expect(!Self.fits(#"{"s":"a\\","t":"# + DeepJSON.value(Self.limit) + "}"))
        #expect(Self.fits(#"{"s":"a\\","t":"# + DeepJSON.value(Self.limit - 1) + "}"))
        // A backslash, then an escaped quote: still inside.
        #expect(Self.fits(#"{"s":"a\\\""# + brackets + #""}"#))
        // A quote written as a \u escape is text too.
        #expect(Self.fits(#"{"s":""# + "\\" + "u0022" + brackets + #""}"#))
    }

    @Test func truncatedInputStaysUnparsable() throws {
        let whole = Data(
            DeepJSON.planted(#"{"a":[1,2,{"b":"c\"d[{"}],"e":true}"#, depth: Self.limit - 1).utf8)
        #expect(BoundedJSON.fits(whole))
        #expect((try BoundedJSON.object(whole)) is [String: Any])
        for cut in Array(stride(from: 1, to: whole.count, by: 5)) + [whole.count - 1] {
            let part = whole.prefix(cut)
            #expect(BoundedJSON.fits(part), "cut at \(cut)")
            #expect(Self.thrown { try BoundedJSON.object(part) } != nil, "cut at \(cut)")
        }
        // Deep input cut short, and one cut inside an escape, never reach the parser.
        let open = Data(String(repeating: #"{"d":"#, count: 600).utf8)
        #expect(!BoundedJSON.fits(open))
        #expect(Self.thrown { try BoundedJSON.object(open) } != nil)
        #expect(Self.thrown { try BoundedJSON.object(Data(#"{"s":"\"#.utf8)) } != nil)
    }

    @Test func aZeroByteFailsTheCheck() {
        #expect(!BoundedJSON.fits(Data([0x7B, 0x7D, 0x00])))
        #expect(!BoundedJSON.fits(Data(#"{"a":1}"#.utf8) + Data([0x00])))
        #expect(!BoundedJSON.fits(Data([0x00])))
    }

    /// The parser reads UTF-16 too. There a character can carry a quote in one of its two bytes:
    /// U+4E22 is 22 4E, so a byte scan would leave the string early and then miss every opener
    /// after it. Such text has zero bytes, so it fails the check before any of that matters.
    @Test func aUTF16TextThatHidesAQuoteInACharacterFailsTheCheck() throws {
        let shallow = try #require(#"{"a":1}"#.data(using: .utf16LittleEndian))
        #expect((try JSONSerialization.jsonObject(with: shallow)) is [String: Any])
        let hidden = #"{"a":"\#u{4E22}","b":"# + DeepJSON.value(600) + "}"
        let data = try #require(hidden.data(using: .utf16LittleEndian))
        #expect(!BoundedJSON.fits(data))
        #expect(Self.thrown { try BoundedJSON.object(data) } != nil)
    }

    /// Every bound holds on a mebibyte of brackets in one pass.
    @Test func aMebibyteOfBracketsTakesOnePass() {
        let size = 1 << 20
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            #expect(!BoundedJSON.fits(Data(repeating: 0x5B, count: size)))
            #expect(Self.fits(#"""# + String(repeating: "[{", count: size / 2) + #"""#))
            #expect(Self.fits("[" + String(repeating: "[],", count: size / 3) + "0]"))
        }
        #expect(elapsed < .seconds(10))
    }

    // MARK: The doors

    @Test func theObjectDoorParsesAtTheLimitAndThrowsTheParsersErrorPastIt() throws {
        let at = Data(DeepJSON.value(Self.limit).utf8)
        #expect((try BoundedJSON.object(at)) is [String: Any])
        #expect((try BoundedJSON.object(Data("7".utf8), options: .fragmentsAllowed)) as? Int == 7)
        let parser = try #require(
            Self.thrown { try JSONSerialization.jsonObject(with: Data(#"{"a":"#.utf8)) })
        for past in [DeepJSON.value(Self.limit + 1), DeepJSON.value(600, object: false)] {
            let ours = try #require(Self.thrown { try BoundedJSON.object(Data(past.utf8)) })
            #expect(Swift.type(of: ours) is NSError.Type)
            #expect(Swift.type(of: parser) is NSError.Type)
            #expect((ours as NSError).domain == (parser as NSError).domain)
            #expect((ours as NSError).code == (parser as NSError).code)
            #expect(ours.localizedDescription == parser.localizedDescription)
        }
    }

    struct Shape: Decodable, Equatable { var a: Int }

    @Test func theDecodeDoorDecodesAtTheLimitAndThrowsTheDecodersErrorPastIt() throws {
        let decoder = JSONDecoder()
        let at = Data(DeepJSON.planted(#"{"a":1}"#, depth: Self.limit - 1).utf8)
        #expect(try BoundedJSON.decode(Shape.self, from: at, using: decoder) == Shape(a: 1))
        let real = try #require(
            Self.thrown { try decoder.decode(Shape.self, from: Data(#"{"a":1"#.utf8)) })
        guard case .dataCorrupted(let theirs) = real as? DecodingError else {
            Issue.record("the decoder threw \(real)")
            return
        }
        for depth in [Self.limit, 600] {
            let past = Data(DeepJSON.planted(#"{"a":1}"#, depth: depth).utf8)
            let ours = try #require(
                Self.thrown { try BoundedJSON.decode(Shape.self, from: past, using: decoder) })
            guard case .dataCorrupted(let context) = ours as? DecodingError else {
                Issue.record("the door threw \(ours)")
                continue
            }
            #expect(context.codingPath.isEmpty && theirs.codingPath.isEmpty)
            #expect(context.debugDescription == theirs.debugDescription)
            #expect(ours.localizedDescription == real.localizedDescription)
        }
    }

    /// A zero byte fails the check whatever the depth, so the doors' debug text for it names no
    /// cause, and nesting alone is named as nesting. The text the tool prints, the error's
    /// description, is the parser's either way.
    @Test func aZeroByteGetsADebugTextThatNamesNoCause() throws {
        func debugText(_ error: (any Error)?) -> String? {
            error.flatMap { ($0 as NSError).userInfo[NSDebugDescriptionErrorKey] as? String }
        }
        let parser = try #require(
            Self.thrown { try JSONSerialization.jsonObject(with: Data(#"{"a":"#.utf8)) })
        let deep = Data(DeepJSON.value(Self.limit + 1).utf8)
        let neutral = "The given data was not valid JSON."
        let cases: [(Data, String)] = [
            (Data(#"{"a":1}"#.utf8) + Data([0x00]), neutral),
            (Data([0x00]) + deep, neutral),
            (deep, "Too many nested arrays or dictionaries."),
        ]
        for (index, (data, text)) in cases.enumerated() {
            let ours = try #require(Self.thrown { try BoundedJSON.object(data) })
            #expect(debugText(ours) == text, "case \(index)")
            #expect(ours.localizedDescription == parser.localizedDescription, "case \(index)")
            let decoded = try #require(
                Self.thrown { try BoundedJSON.decode(Shape.self, from: data, using: JSONDecoder()) }
            )
            guard case .dataCorrupted(let context) = decoded as? DecodingError else {
                Issue.record("the door threw \(decoded), case \(index)")
                continue
            }
            #expect(debugText(context.underlyingError) == text, "case \(index)")
        }
    }

    // MARK: The limit

    /// The deepest nesting in `data`, brackets inside strings not counted: the measure, apart
    /// from the check it judges.
    static func depth(_ data: Data) -> Int {
        var deepest = 0
        var level = 0
        var inString = false
        var escaped = false
        for byte in data {
            if inString {
                if escaped {
                    escaped = false
                } else if byte == 0x5C {
                    escaped = true
                } else if byte == 0x22 {
                    inString = false
                }
            } else if byte == 0x22 {
                inString = true
            } else if byte == 0x5B || byte == 0x7B {
                level += 1
                deepest = max(deepest, level)
            } else if byte == 0x5D || byte == 0x7D {
                level = max(0, level - 1)
            }
        }
        return deepest
    }

    /// The recorded vendor replies and probe streams, the vendor's reply schema, and the tool's own
    /// status, history, events and pick outputs: the deepest is 8 levels, the schema's.
    @Test func theLimitIsEightTimesTheDeepestDocumentInTheFixtures() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures")
        let walker = try #require(
            FileManager.default.enumerator(at: fixtures, includingPropertiesForKeys: nil))
        var deepest = 0
        var measured = 0
        for case let url as URL in walker
        where ["json", "jsonl", "txt"].contains(url.pathExtension) {
            deepest = max(deepest, Self.depth(try Data(contentsOf: url)))
            measured += 1
        }
        #expect(measured > 80)
        #expect(deepest == 8)
        #expect(deepest * 8 == BoundedJSON.maxDepth)
    }

    // MARK: One door

    /// Spellings that hand bytes to a JSON parser past the door: a `jsonObject(` call, or a
    /// `decode(` that takes `from:` and is not `BoundedJSON.decode(`.
    static func rawParses(in text: String) -> [String] {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let regex = try! NSRegularExpression(
            pattern: #"jsonObject\(|(?<!BoundedJSON)\.decode\( ?[^()]*?from:"#)
        return regex.matches(in: flat, range: NSRange(flat.startIndex..., in: flat)).compactMap {
            Range($0.range, in: flat).map { String(flat[$0]) }
        }
    }

    @Test func theScanFindsEverySpellingOfARawParse() {
        let raw = [
            "let o = try JSONSerialization.jsonObject(with: data)",
            "let o = try? JSONSerialization.jsonObject(\n    with: data, options: [])",
            "let f = try JSONDecoder().decode(File.self, from: data)",
            "let f = try? decoder.decode(\n    File.self, from: Data(text.utf8))",
            "let f = try EventLog.decoder().decode([String: Int].self, from: data)",
        ]
        for text in raw { #expect(Self.rawParses(in: text).count == 1, "\(text)") }
        let clean = [
            "let o = try BoundedJSON.object(data)",
            "let f = try BoundedJSON.decode(\n    File.self, from: data, using: decoder)",
            "let n = try c.decode(Int.self, forKey: .schemaVersion)",
            "let s = try decoder.singleValueContainer().decode(String.self)",
        ]
        for text in clean { #expect(Self.rawParses(in: text).isEmpty, "\(text)") }
    }

    /// Every JSON parse in the sources, of the CLI and the app too, goes through the door.
    @Test func noSourceFileParsesJSONPastTheDoor() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
                "Sources")
        let walker = try #require(FileManager.default.enumerator(atPath: sources.path))
        var scanned = 0
        var found: [String] = []
        for case let path as String in walker
        where path.hasSuffix(".swift") && path != "Core/Models/BoundedJSON.swift" {
            let text = try String(
                contentsOf: sources.appendingPathComponent(path), encoding: .utf8)
            scanned += 1
            found += Self.rawParses(in: text).map { "\(path): \($0)" }
        }
        #expect(scanned > 100)
        #expect(found.isEmpty, "\(found)")
    }
}
