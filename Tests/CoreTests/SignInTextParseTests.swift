import Foundation
import Testing

@testable import Core

/// The "Sign-in ends: between <date> and <date>" line of `claude auth status --text`.
@Suite struct SignInTextParseTests {
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/auth")

    func recorded(_ name: String) throws -> String {
        try String(contentsOf: Self.folder.appendingPathComponent(name), encoding: .utf8)
    }

    func day(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text + "T00:00:00Z") ?? .distantPast
    }

    let latest = AuthStatusReader.date("2027-01-07T02:29:01.365Z")

    func parse(_ text: String, latest: Date? = nil) -> Date? {
        AuthStatusReader.parseSignInEnds(text, loginExpiresAt: latest ?? self.latest)
    }

    func line(_ middle: String) -> String {
        "Login method: Claude Ultra account\nEmail: a@example.com\n" + middle + "\n"
    }

    @Test func theRecordedFilesGiveTheEarlierEndAndTheJSONGivesTheLaterOne() throws {
        let status = try #require(
            AuthStatusReader.parse(try recorded("signin_json_2_1_341.json")))
        #expect(status.loginExpiresAt == latest)
        let ends = AuthStatusReader.parseSignInEnds(
            try recorded("signin_text_2_1_341.txt"), loginExpiresAt: status.loginExpiresAt)
        #expect(ends == day("2027-01-04"))
        #expect(try #require(ends) < #require(status.loginExpiresAt))
    }

    @Test func theLineWithNoParenthesisedDateAlsoParses() {
        #expect(
            parse(line("Sign-in ends: between 2027-01-04 and 2027-01-07")) == day("2027-01-04"))
    }

    @Test func aMissingLineGivesNil() {
        #expect(parse("Login method: Claude Ultra account\nEmail: a@example.com\n") == nil)
        #expect(parse("") == nil)
    }

    @Test func everyOtherShapeGivesNilRatherThanAGuess() {
        let refused = [
            "Sign-in ends: between 2027-01-04",
            "Sign-in ends: 2027-01-07",
            "Sign-in ends: between 2027-01-04 and",
            "Sign-in ends: between  2027-01-04 and 2027-01-07",
            "Sign-in ends: between 2027-01-04  and 2027-01-07",
            "Sign-in ends:  between 2027-01-04 and 2027-01-07",
            "Sign-in ends: between 2027-01-04 and 2027-01-07 ",
            "Sign-in ends: between 2027-01-04 and 2027-01-07 (2027-01-07T02:29:01.365Z) extra",
            "sign-in ends: between 2027-01-04 and 2027-01-07",
            "Sign-in ends: between 4 Jan 2027 and 7 Jan 2027",
            "Sign-in ends: between janvier 4 2027 and janvier 7 2027",
            "Sign-in ends: entre 2027-01-04 y 2027-01-07",
            "Sign-in ends: between 2027-1-4 and 2027-1-7",
            "Sign-in ends: between 2027/01/04 and 2027/01/07",
            "Sign-in ends: between \u{0662}\u{0660}2027-01-04 and 2027-01-07",
            "Sign-in ends: between 2027-02-30 and 2027-03-01",
            "Sign-in ends: between 2027-13-01 and 2027-13-02",
            "Sign-in ends: between 1999-12-30 and 1999-12-31",
        ]
        for text in refused { #expect(parse(line(text)) == nil, Comment(rawValue: text)) }
    }

    @Test func reversedDatesGiveNil() {
        #expect(parse(line("Sign-in ends: between 2027-01-07 and 2027-01-04")) == nil)
    }

    @Test func aLineThatDisagreesWithTheJSONEndGivesNil() {
        // The stated moment is not the JSON end, so the text is not of this sign-in.
        #expect(
            parse(
                line("Sign-in ends: between 2027-01-04 and 2027-01-07 (2027-01-08T02:29:01.365Z)"))
                == nil)
        // The later day is after the JSON end.
        #expect(parse(line("Sign-in ends: between 2027-01-04 and 2027-01-08")) == nil)
        // The earlier day is after the JSON end.
        #expect(parse(line("Sign-in ends: between 2027-01-09 and 2027-01-10")) == nil)
        #expect(
            parse(line("Sign-in ends: between 2027-01-04 and 2027-01-07 (not a date)")) == nil)
    }

    @Test func noJSONEndGivesNil() {
        #expect(
            AuthStatusReader.parseSignInEnds(
                line("Sign-in ends: between 2027-01-04 and 2027-01-07"), loginExpiresAt: nil) == nil
        )
    }

    @Test func twoLinesAreAmbiguousAndGiveNil() {
        let one = "Sign-in ends: between 2027-01-04 and 2027-01-07"
        #expect(parse(line(one + "\n" + one)) == nil)
    }

    @Test func aWindowsLineEndingStillParses() {
        #expect(
            parse("Email: a@example.com\r\nSign-in ends: between 2027-01-04 and 2027-01-07\r\n")
                == day("2027-01-04"))
    }

    @Test func aLeapDayIsReal() {
        let end = AuthStatusReader.date("2028-03-01T00:00:00Z")
        #expect(
            parse(line("Sign-in ends: between 2028-02-29 and 2028-03-01"), latest: end)
                == day("2028-02-29"))
        #expect(
            parse(line("Sign-in ends: between 2027-02-29 and 2027-03-01"), latest: end) == nil)
    }
}
