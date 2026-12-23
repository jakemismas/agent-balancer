import Foundation
import Testing

@testable import Core

/// The one level rule for login, folder and token accounts, over a grid of times around each
/// boundary.
@Suite(.localZone("UTC")) struct SignInLevelTests {
    static let earliest = ISO8601DateFormatter().date(from: "2027-01-04T00:00:00Z") ?? Date()
    static let latest = ISO8601DateFormatter().date(from: "2027-01-07T02:29:01Z") ?? Date()
    static let day = 86_400.0

    /// Seconds around each boundary: one second before, on it, one second after.
    static let offsets: [Double] = [-1, 0, 1]

    /// Every instant of the grid, relative to the earliest end and the latest end.
    static func grid() -> [Date] {
        var out: [Date] = []
        for base in [
            earliest.addingTimeInterval(-14 * day), earliest.addingTimeInterval(-3 * day), earliest,
            latest,
        ] {
            for off in offsets { out.append(base.addingTimeInterval(off)) }
        }
        out.append(earliest.addingTimeInterval(-60 * day))
        out.append(earliest.addingTimeInterval(day))
        return out
    }

    /// The rule written out again, plainly, as the oracle.
    static func expected(_ now: Date, latest: Date?) -> SignInLevel {
        let end = latest ?? earliest
        if now >= end { return .error }
        if now >= earliest.addingTimeInterval(-3 * day) { return .warning }
        if now >= earliest.addingTimeInterval(-14 * day) { return .notice }
        return .ok
    }

    @Test func theConstantsAre14And3() {
        #expect(SignIn.noticeDays == 14 && SignIn.warningDays == 3)
    }

    @Test(arguments: [true, false]) func theMappingMatchesTheRuleAcrossTheGrid(hasLater: Bool) {
        for now in Self.grid() {
            let later = hasLater ? Self.latest : nil
            let got = SignIn.level(
                earliest: Self.earliest, latest: later, ended: false, rejected: false, now: now)
            #expect(got == Self.expected(now, latest: later), "\(now)")
        }
    }

    @Test func eachBoundaryChangesTheLevelAtItsInstant() {
        func at(_ base: Date, _ off: Double, later: Date? = nil) -> SignInLevel {
            SignIn.level(
                earliest: Self.earliest, latest: later, ended: false, rejected: false,
                now: base.addingTimeInterval(off))
        }
        let e = Self.earliest
        #expect(at(e.addingTimeInterval(-14 * Self.day), -1) == .ok)
        #expect(at(e.addingTimeInterval(-14 * Self.day), 0) == .notice)
        #expect(at(e.addingTimeInterval(-3 * Self.day), -1) == .notice)
        #expect(at(e.addingTimeInterval(-3 * Self.day), 0) == .warning)
        #expect(at(e, -1) == .warning)
        #expect(at(e, 0) == .error)
        // With a later end, the earliest end alone is still a warning until the later one.
        #expect(at(e, 0, later: Self.latest) == .warning)
        #expect(at(Self.latest, -1, later: Self.latest) == .warning)
        #expect(at(Self.latest, 0, later: Self.latest) == .error)
    }

    @Test func levelsNeverDecreaseAsTimePasses() {
        var last = SignInLevel.ok
        let order = SignInLevel.allCases
        var t = Self.earliest.addingTimeInterval(-20 * Self.day)
        while t < Self.latest.addingTimeInterval(Self.day) {
            let now = SignIn.level(
                earliest: Self.earliest, latest: Self.latest, ended: false, rejected: false, now: t)
            #expect(order.firstIndex(of: now)! >= order.firstIndex(of: last)!)
            last = now
            t = t.addingTimeInterval(3_600)
        }
        #expect(last == .error)
    }

    @Test func anEndedOrRejectedSignInIsAnErrorAtAnyTime() {
        for now in Self.grid() {
            for flags in [(true, false), (false, true), (true, true)] {
                #expect(
                    SignIn.level(
                        earliest: Self.earliest, latest: Self.latest, ended: flags.0,
                        rejected: flags.1, now: now) == .error)
            }
        }
    }

    @Test func theCommandForEachKind() {
        #expect(SignIn.command(kind: Kind.login, label: "main") == "claude auth login")
        #expect(
            SignIn.command(kind: Kind.folder, label: "spare") == "agent-balancer login spare")
        #expect(SignIn.command(kind: Kind.token, label: "pool-a") == "agent-balancer login pool-a")
    }

    // MARK: The status object, for each kind

    func status(
        _ kind: String, text: Date? = nil, json: Date? = nil, token: Date? = nil,
        ended: Bool = false, rejected: Bool = false, now: Date
    ) -> SignInStatus? {
        SignIn.status(
            kind: kind, label: "acct", tokenEnds: token, textEnds: text, loginExpiresAt: json,
            ended: ended, rejected: rejected, now: now)
    }

    @Test func eachKindGivesItsSourceEndsAndLevelAcrossTheGrid() throws {
        for now in Self.grid() {
            let want = Self.expected(now, latest: Self.latest).rawValue
            let wantAlone = Self.expected(now, latest: nil).rawValue
            for kind in [Kind.login, Kind.folder] {
                let text = try #require(
                    status(kind, text: Self.earliest, json: Self.latest, now: now))
                #expect(text.endsSource == "auth-text" && text.level == want)
                #expect(text.endsAt == Self.earliest && text.latestEndsAt == Self.latest)
                let plain = try #require(status(kind, json: Self.earliest, now: now))
                #expect(plain.endsSource == "auth-json" && plain.latestEndsAt == nil)
                #expect(plain.endsAt == Self.earliest && plain.level == wantAlone)
            }
            let token = try #require(status(Kind.token, token: Self.earliest, now: now))
            #expect(token.endsSource == "token-estimate" && token.latestEndsAt == nil)
            #expect(token.level == wantAlone)
            for s in [token] {
                #expect((s.command == nil) == (s.level == "ok"))
            }
        }
    }

    @Test func noKnownEndGivesNoObject() {
        for kind in Kind.all {
            #expect(status(kind, now: Self.earliest) == nil)
        }
        #expect(status(Kind.login, text: Self.earliest, now: Self.earliest) == nil)
    }

    @Test func aTokenIgnoresTheLoginDates() {
        #expect(
            status(Kind.token, text: Self.earliest, json: Self.latest, now: Self.earliest) == nil)
    }

    @Test func theWarningTextFollowsTheLevel() throws {
        let now = Self.earliest.addingTimeInterval(-5 * Self.day)
        let notice = try #require(
            status(Kind.login, text: Self.earliest, json: Self.latest, now: now))
        #expect(SignIn.warningText(notice, now: now) == "Login expires Jan 4.")
        let ended = try #require(
            status(Kind.login, text: Self.earliest, json: Self.latest, now: Self.latest))
        #expect(SignIn.warningText(ended, now: Self.latest) == "Login ended Jan 7.")
        let rejected = try #require(
            status(Kind.login, text: Self.earliest, json: Self.latest, rejected: true, now: now))
        #expect(SignIn.warningText(rejected, now: now) == "Login ended.")
        let fine = try #require(
            status(
                Kind.login, text: Self.earliest, json: Self.latest,
                now: Self.earliest.addingTimeInterval(-60 * Self.day)))
        #expect(SignIn.warningText(fine, now: now) == nil)
    }

    /// West of UTC, 00:00 UTC of the day Claude Code prints is still the day before.
    @Test func theFirstEndShowsTheDayClaudePrintsAndEveryOtherEndItsLocalDay() throws {
        try LocalTime.$taskZone.withValue(TimeZone(identifier: "America/Los_Angeles")) {
            let parse = { (t: String) in ISO8601DateFormatter().date(from: t) }
            let json = try #require(parse("2027-01-19T18:00:00Z"))
            let line = "Sign-in ends: between 2027-01-16 and 2027-01-19 (2027-01-19T18:00:00Z)\n"
            let first = try #require(AuthStatusReader.parseSignInEnds(line, loginExpiresAt: json))
            let now = try #require(parse("2027-01-10T18:00:00Z"))
            func panelDay(_ s: SignInStatus) throws -> String {
                let row = SignInFixtures.account(
                    level: s.level, endsAt: ISO8601DateFormatter().string(from: s.endsAt ?? now),
                    source: try #require(s.endsSource))
                return ManageBuilder.expires(SignInFixtures.status([row]).accounts[0]).value
            }
            let text = try #require(status(Kind.folder, text: first, json: json, now: now))
            #expect(SignIn.warningText(text, now: now) == "Login expires Jan 16.")
            #expect(try panelDay(text) == "Jan 16, 2027")
            // The end an account's JSON or its token's age gives is an instant, shown in local time.
            let plain = try #require(status(Kind.folder, json: first, now: now))
            #expect(SignIn.warningText(plain, now: now) == "Login expires Jan 15.")
            #expect(try panelDay(plain) == "Jan 15, 2027")
            let token = try #require(status(Kind.token, token: first, now: now))
            #expect(SignIn.warningText(token, now: now) == "Login expires Jan 15.")
            #expect(try panelDay(token) == "Jan 15, 2027, estimated")
            // The later end stays an instant too.
            let ended = try #require(
                status(
                    Kind.folder, text: first, json: json.addingTimeInterval(-15 * 3_600), now: json)
            )
            #expect(SignIn.warningText(ended, now: json) == "Login ended Jan 18.")
        }
    }
}
