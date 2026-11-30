import Foundation
import Testing

@testable import Core

/// The token pass builds its pattern from a list of known secret prefixes and redacts the same
/// bytes as the one fixed pattern it replaced.
@Suite struct ScrubberPrefixTests {
    static let prefix = "sk-" + "ant-"

    @Test func theScrubberKnowsOneSecretPrefix() {
        #expect(Scrubber.secretPrefixes == [Self.prefix])
    }

    @Test func theTokenPassRedactsWhatTheFixedPatternRedacted() throws {
        let fixed = try NSRegularExpression(pattern: Self.prefix + "[A-Za-z0-9_-]*")
        let samples = [
            "key " + Self.prefix + "abc end",
            "before " + Canaries.oauth() + " after",
            Canaries.apiKey(),
            Self.prefix + "x",
            Self.prefix,
            "x" + Self.prefix + "oat!tail",
            "a " + Self.prefix + "1 b " + Self.prefix + "2",
            "sk-" + "ant word",
            "SK-" + "ANT-abc",
            "plain text with no secret",
            "{\"email\":\"main@example.com\"}",
        ]
        for sample in samples {
            let whole = NSRange(sample.startIndex..., in: sample)
            let expected = fixed.stringByReplacingMatches(
                in: sample, range: whole, withTemplate: Scrubber.redacted)
            #expect(Scrubber.tokenPass(sample) == expected)
        }
    }

    @Test func theRedactedTextsKeepTheirBytes() {
        #expect(Scrubber.tokenPass("key " + Self.prefix + "abc end") == "key [redacted] end")
        #expect(Scrubber.tokenPass("x" + Self.prefix + "oat!tail") == "x[redacted]!tail")
        #expect(Scrubber.tokenPass("sk-" + "ant word") == "sk-" + "ant word")
    }
}
