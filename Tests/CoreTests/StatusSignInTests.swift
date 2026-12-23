import Foundation
import Testing

@testable import Core

/// The `signIn` object of a status row and the warnings that follow it, for each account kind
/// and level.
@Suite(.localZone("UTC")) struct StatusSignInTests {
    static let now = ISO8601DateFormatter().date(from: "2026-12-09T12:00:00Z") ?? Date()
    let now = StatusSignInTests.now
    static let day = 86_400.0
    static let goldenFile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/golden/signin-rows.json")

    func account(_ kind: String) -> Account {
        Account(
            label: "acct", kind: kind, role: Role.pool, email: "acct@example.com",
            expectedPlanTier: "max_20x", accountKey: "key-acct")
    }

    /// The row of one account whose earliest end is `days` away from now. A token's end is its
    /// file's change time plus a year. A login or folder row gets a text end `days` away and a
    /// JSON end two days after it, or only the JSON end.
    func row(
        _ kind: String, days: Double, text: Bool = true, rejected: Bool = false,
        previous: CurrentFile = CurrentFile()
    ) -> (row: AccountStatus, build: StatusBuild) {
        let end = now.addingTimeInterval(days * Self.day)
        var observations = StatusObservations()
        var tokens: [String: TokenInfo] = [:]
        if kind == Kind.token {
            tokens["acct"] = TokenInfo(
                usable: true, modified: end.addingTimeInterval(-365 * Self.day))
        } else if rejected {
            observations.auth["acct"] = AuthObservation(
                error: Issue(.loginRejected, .error, "Login rejected."), planTier: nil,
                loginExpiresAt: nil, signedIn: false)
        } else {
            observations.auth["acct"] = AuthObservation(
                error: nil, planTier: "max_20x",
                loginExpiresAt: end.addingTimeInterval(text ? 2 * Self.day : 0), signedIn: true,
                signInEndsFirst: text ? end : nil)
        }
        let built = StatusBuilder.build(
            config: Config(accounts: [account(kind)]), readings: [:], previous: previous,
            observations: observations, sessions: .empty, tokens: tokens,
            launchExists: { _ in true }, now: now, settingsFile: statusFileShown)
        return (built.document.accounts[0], built)
    }

    /// The rule written out plainly: `days` is the earliest end, `later` the days to the latest.
    static func oracle(days: Double, later: Double?) -> String {
        if (later ?? days) <= 0 { return "error" }
        if days <= 3 { return "warning" }
        if days <= 14 { return "notice" }
        return "ok"
    }

    @Test(arguments: [Kind.login, Kind.folder, Kind.token]) func eachLevelForEachKind(
        kind: String
    ) throws {
        // A login or folder account has a text end `days` away and a JSON end two days later.
        let later: Double? = kind == Kind.token ? nil : 2
        for days in [30, 15, 14.01, 13.99, 13, 8, 3.01, 2.99, 1, 0.01, 0, -1, -1.99, -2, -3] {
            let r = row(kind, days: days).row
            let sign = try #require(r.signIn, "\(kind) \(days)")
            #expect(
                sign.level == Self.oracle(days: days, later: later.map { days + $0 }),
                "\(kind) \(days)")
            #expect((sign.command == nil) == (sign.level == "ok"), "\(kind) \(days)")
            #expect(
                r.warnings.map(\.code).contains("login_expiring") == (sign.level != "ok"),
                "\(kind) \(days)")
        }
    }

    @Test func theWarningsStartFourteenDaysBeforeTheEarliestEndForEveryKind() {
        for kind in [Kind.login, Kind.folder, Kind.token] {
            for (days, want) in [(15.0, false), (14.01, false), (13.99, true), (8.0, true)] {
                let r = row(kind, days: days).row
                #expect(
                    r.warnings.map(\.code).contains("login_expiring") == want, "\(kind) \(days)")
            }
        }
    }

    @Test func loginExpiresAtKeepsItsMeaningAsTheLaterEnd() throws {
        let r = row(Kind.login, days: 10).row
        let sign = try #require(r.signIn)
        #expect(r.loginExpiresAt == sign.latestEndsAt)
        #expect(r.loginExpiresAt == now.addingTimeInterval(12 * Self.day))
        #expect(sign.endsAt == now.addingTimeInterval(10 * Self.day))
        #expect(r.loginExpiresSource == "auth")
    }

    @Test func theTextEndIsStoredAndComesBackAfterARoundTrip() throws {
        let first = row(Kind.login, days: 10).build
        let entry = try #require(first.current.accounts["acct"])
        #expect(entry.signInEndsFirst == now.addingTimeInterval(10 * Self.day))
        let data = try JSONEncoder().encode(first.current)
        let back = try JSONDecoder().decode(CurrentFile.self, from: data)
        #expect(back.accounts["acct"]?.signInEndsFirst == entry.signInEndsFirst)
        #expect(back.accounts["acct"]?.loginExpiresAt == entry.loginExpiresAt)
        // A rebuild with no new check keeps what was stored.
        let again = StatusBuilder.build(
            config: Config(accounts: [account(Kind.login)]), readings: [:], previous: back,
            observations: StatusObservations(), sessions: .empty, tokens: [:],
            launchExists: { _ in true }, now: now, settingsFile: statusFileShown)
        #expect(again.document.accounts[0].signIn?.endsSource == "auth-text")
        #expect(again.document.accounts[0].signIn?.endsAt == entry.signInEndsFirst)
    }

    @Test func aStoredEntryFromAnEarlierVersionStillReadsAndFallsBackToTheJSONEnd() throws {
        let first = row(Kind.login, days: 10, text: false).build
        var object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(first.current))
                as? [String: Any])
        var accounts = try #require(object["accounts"] as? [String: Any])
        var entry = try #require(accounts["acct"] as? [String: Any])
        entry["signInEndsFirst"] = nil
        accounts["acct"] = entry
        object["accounts"] = accounts
        let back = try JSONDecoder().decode(
            CurrentFile.self, from: JSONSerialization.data(withJSONObject: object))
        let sign = try #require(
            StatusBuilder.build(
                config: Config(accounts: [account(Kind.login)]), readings: [:], previous: back,
                observations: StatusObservations(), sessions: .empty, tokens: [:],
                launchExists: { _ in true }, now: now, settingsFile: statusFileShown
            ).document.accounts[0].signIn)
        #expect(sign.endsSource == "auth-json" && sign.latestEndsAt == nil)
    }

    @Test func aMissingTextLineFallsBackToTheJSONEnd() throws {
        let sign = try #require(row(Kind.login, days: 10, text: false).row.signIn)
        #expect(sign.endsSource == "auth-json" && sign.latestEndsAt == nil)
        #expect(sign.endsAt == now.addingTimeInterval(10 * Self.day))
    }

    @Test func aRejectedSignInIsAnErrorWhateverTheDates() throws {
        let kept = row(Kind.login, days: 60).build
        let r = row(Kind.login, days: 60, rejected: true, previous: kept.current).row
        let sign = try #require(r.signIn)
        #expect(sign.level == "error" && sign.command == "claude auth login")
        // The row's own error says it; no second warning is added for the flag.
        #expect(r.warnings.isEmpty && r.error?.code == "login_rejected")
    }

    @Test(arguments: [Kind.login, Kind.token]) func aProbeRejectionIsAnErrorWhateverTheDates(
        kind: String
    ) throws {
        let kept = row(kind, days: 60).build
        var observations = StatusObservations()
        observations.probe["acct"] = ProbeObservation(
            error: Issue(.loginRejected, .error, "Login rejected."))
        let built = StatusBuilder.build(
            config: Config(accounts: [account(kind)]), readings: [:], previous: kept.current,
            observations: observations, sessions: .empty,
            tokens: kind == Kind.token
                ? ["acct": TokenInfo(usable: true, modified: now.addingTimeInterval(-5 * Self.day))]
                : [:], launchExists: { _ in true }, now: now, settingsFile: statusFileShown)
        let sign = try #require(built.document.accounts[0].signIn)
        #expect(sign.level == "error" && sign.command != nil)
    }

    @Test func noKnownEndGivesNull() {
        #expect(
            StatusBuilder.build(
                config: Config(accounts: [account(Kind.login)]), readings: [:],
                previous: CurrentFile(), observations: StatusObservations(), sessions: .empty,
                tokens: [:], launchExists: { _ in true }, now: now, settingsFile: statusFileShown
            ).document.accounts[0].signIn == nil)
        let token = StatusBuilder.build(
            config: Config(accounts: [account(Kind.token)]), readings: [:],
            previous: CurrentFile(), observations: StatusObservations(), sessions: .empty,
            tokens: ["acct": TokenInfo(usable: false, modified: now)], launchExists: { _ in true },
            now: now, settingsFile: statusFileShown)
        #expect(token.document.accounts[0].signIn == nil)
    }

    @Test func theCommandIsSetWheneverTheLevelIsNotOk() throws {
        for (kind, command) in [
            (Kind.login, "claude auth login"), (Kind.folder, "agent-balancer login acct"),
            (Kind.token, "agent-balancer login acct"),
        ] {
            #expect(try #require(row(kind, days: 5).row.signIn).command == command)
            #expect(try #require(row(kind, days: 60).row.signIn).command == nil)
        }
    }

    @Test func theJSONOfEveryKindAndLevelMatchesTheRecordedFile() throws {
        var out: [String: Any] = [:]
        for kind in [Kind.login, Kind.folder, Kind.token] {
            for (days, level) in [
                (60.0, "ok"), (10.0, "notice"), (2.0, "warning"), (-5.0, "error"),
            ] {
                let sign = try #require(row(kind, days: days).row.signIn)
                #expect(sign.level == level, "\(kind) \(days)")
                let data = try StatusDocument.encoder().encode(sign)
                out["\(kind)-\(level)"] = try JSONSerialization.jsonObject(with: data)
            }
        }
        let data =
            try JSONSerialization.data(
                withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) + Data([0x0A])
        guard let saved = FileManager.default.contents(atPath: Self.goldenFile.path) else {
            try data.write(to: Self.goldenFile)
            Issue.record("Recorded signin-rows.json. Review it and run again.")
            return
        }
        #expect(String(decoding: saved, as: UTF8.self) == String(decoding: data, as: UTF8.self))
    }

    @Test func theRowAlwaysCarriesTheSignInKey() throws {
        let r = row(Kind.login, days: 60).row
        let data = try StatusDocument.encoder().encode(r)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["signIn"] != nil)
        let bare = StatusBuilder.build(
            config: Config(accounts: [account(Kind.login)]), readings: [:],
            previous: CurrentFile(), observations: StatusObservations(), sessions: .empty,
            tokens: [:], launchExists: { _ in true }, now: now, settingsFile: statusFileShown
        ).document.accounts[0]
        let bareObject = try #require(
            JSONSerialization.jsonObject(with: StatusDocument.encoder().encode(bare))
                as? [String: Any])
        #expect(bareObject["signIn"] is NSNull)
    }
}
