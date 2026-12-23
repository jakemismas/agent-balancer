import Foundation
import Testing

@testable import Core

/// A rejected or signed-out sign-in whose end was never read still carries its level and command.
@Suite(.localZone("UTC")) struct SignInNoEndTests {
    static let now = ISO8601DateFormatter().date(from: "2026-12-09T12:00:00Z") ?? Date()
    let now = SignInNoEndTests.now

    func build(kind: String, auth: Core.Issue?, probe: Core.Issue?, tokenUsable: Bool)
        -> AccountStatus
    {
        let account = Account(
            label: "acct", kind: kind, role: Role.pool, email: "acct@example.com",
            accountKey: "key-acct")
        var observations = StatusObservations()
        if let auth {
            observations.auth["acct"] = AuthObservation(
                error: auth, planTier: nil, loginExpiresAt: nil, signedIn: false)
        }
        if let probe { observations.probe["acct"] = ProbeObservation(error: probe) }
        let tokens: [String: TokenInfo] =
            kind == Kind.token ? ["acct": TokenInfo(usable: tokenUsable, modified: now)] : [:]
        return StatusBuilder.build(
            config: Config(accounts: [account]), readings: [:], previous: CurrentFile(),
            observations: observations, sessions: .empty, tokens: tokens,
            launchExists: { _ in true }, now: now, settingsFile: statusFileShown
        ).document.accounts[0]
    }

    static let rejection = Core.Issue(.loginRejected, .error, "Login rejected.")

    @Test func aSignedOutAccountWithNoEndGivesAnErrorAndItsCommand() throws {
        for (kind, command) in [
            (Kind.login, "claude auth login"), (Kind.folder, "agent-balancer login acct"),
        ] {
            let sign = try #require(
                build(kind: kind, auth: Self.rejection, probe: nil, tokenUsable: false).signIn,
                "\(kind)")
            #expect(sign.level == "error" && sign.command == command, "\(kind)")
            #expect(
                sign.endsAt == nil && sign.latestEndsAt == nil && sign.endsSource == nil,
                "\(kind)")
        }
    }

    @Test(arguments: [Kind.login, Kind.folder, Kind.token]) func aProbeRejectionWithNoEnd(
        kind: String
    ) throws {
        let row = build(kind: kind, auth: nil, probe: Self.rejection, tokenUsable: false)
        let sign = try #require(row.signIn)
        #expect(sign.level == "error" && sign.command != nil)
        #expect(sign.endsAt == nil && sign.latestEndsAt == nil && sign.endsSource == nil)
        // No date means no expiry warning; the row's own rejection says it.
        #expect(!row.warnings.map { $0.code }.contains("login_expiring"))
    }

    @Test func aTokenCommandNamesItsLabel() throws {
        let sign = try #require(
            build(kind: Kind.token, auth: nil, probe: Self.rejection, tokenUsable: false).signIn)
        #expect(sign.command == "agent-balancer login acct")
    }

    @Test(arguments: [Kind.login, Kind.folder, Kind.token]) func noEndAndNoRejectionIsNull(
        kind: String
    ) {
        #expect(build(kind: kind, auth: nil, probe: nil, tokenUsable: false).signIn == nil)
    }

    @Test func theThreeDatesEncodeAsNullNotAbsent() throws {
        let sign = try #require(
            build(kind: Kind.login, auth: Self.rejection, probe: nil, tokenUsable: false).signIn)
        let data = try StatusDocument.encoder().encode(sign)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["endsAt", "latestEndsAt", "endsSource"] {
            #expect(object[key] is NSNull, "\(key)")
        }
        #expect(object["level"] as? String == "error")
        #expect(object["command"] as? String == "claude auth login")
    }

    @Test func aKnownEndKeepsItsDatesWhenTheSignInIsRejected() throws {
        let account = Account(
            label: "acct", kind: Kind.login, role: Role.pool, email: "acct@example.com",
            accountKey: "key-acct")
        var good = StatusObservations()
        good.auth["acct"] = AuthObservation(
            error: nil, planTier: nil,
            loginExpiresAt: now.addingTimeInterval(30 * 86_400), signedIn: true)
        let first = StatusBuilder.build(
            config: Config(accounts: [account]), readings: [:], previous: CurrentFile(),
            observations: good, sessions: .empty, tokens: [:], launchExists: { _ in true },
            now: now, settingsFile: statusFileShown)
        var bad = StatusObservations()
        bad.auth["acct"] = AuthObservation(
            error: Self.rejection, planTier: nil, loginExpiresAt: nil, signedIn: false)
        let sign = try #require(
            StatusBuilder.build(
                config: Config(accounts: [account]), readings: [:], previous: first.current,
                observations: bad, sessions: .empty, tokens: [:], launchExists: { _ in true },
                now: now, settingsFile: statusFileShown
            ).document.accounts[0].signIn)
        #expect(sign.level == "error" && sign.endsAt != nil && sign.endsSource == "auth-json")
    }
}

/// What `signin-check` makes of each account's answer, and how it exits.
@Suite struct SignInCheckReportTests {
    static let good = AuthObservation(
        error: nil, planTier: "max_20x", loginExpiresAt: Date(), signedIn: true)
    static let signedOut = AuthObservation(
        error: Core.Issue(.loginRejected, .error, "Login rejected."), planTier: nil,
        loginExpiresAt: nil, signedIn: false)
    static let failed = AuthObservation(
        error: Core.Issue(.checkFailed, .error, "Check failed: auth status timed out after 60 s."),
        planTier: nil, loginExpiresAt: nil, signedIn: false)

    @Test func eachAnswerIsTold() {
        #expect(SignInCheckReport.failure(Self.good) == nil)
        #expect(SignInCheckReport.failure(Self.signedOut) == nil)
        #expect(SignInCheckReport.signedOut(Self.signedOut))
        #expect(
            !SignInCheckReport.signedOut(Self.failed) && !SignInCheckReport.signedOut(Self.good))
        #expect(SignInCheckReport.failure(Self.failed) == "auth status timed out after 60 s.")
    }

    @Test func aSignedInAnswerWithANoteIsNotAFailedCheck() {
        let wrong = AuthObservation(
            error: Core.Issue(.wrongAccount, .error, "Other account."), planTier: nil,
            loginExpiresAt: nil, signedIn: true)
        #expect(SignInCheckReport.failure(wrong) == nil)
    }

    @Test func theExitIsOneExactlyWhenAnyAccountFailed() {
        // Every combination of good, signed out and failed answers for up to four accounts.
        let kinds = [Self.good, Self.signedOut, Self.failed]
        var checked = 0
        for count in 0...4 {
            var combos: [[AuthObservation]] = [[]]
            for _ in 0..<count { combos = combos.flatMap { c in kinds.map { c + [$0] } } }
            for combo in combos {
                let failedCount = combo.filter { SignInCheckReport.failure($0) != nil }.count
                let any = combo.contains { $0.error?.code == .checkFailed }
                #expect(SignInCheckReport.exitCode(failedCount: failedCount) == (any ? 1 : 0))
                checked += 1
            }
        }
        #expect(checked == 1 + 3 + 9 + 27 + 81)
    }
}
