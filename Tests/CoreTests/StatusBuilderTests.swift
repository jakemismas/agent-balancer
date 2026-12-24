import Foundation
import Testing

@testable import Core

/// The status document, pinned by golden files for each error and warning code of
/// docs/ARCHITECTURE.md section 9 that exists in this version.
/// The texts name local times, so the golden files are written for UTC.
@Suite(.localZone("UTC")) struct StatusBuilderTests {
    static let now = ISO8601DateFormatter().date(from: "2026-11-09T21:10:00Z") ?? Date()
    let now = StatusBuilderTests.now
    static let goldenFolder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/golden")

    func account(
        _ label: String = "main", kind: String = Kind.login, role: String = Role.pool,
        email: String? = nil, key: String? = nil, endingSoon: Bool? = nil, endsAt: String? = nil
    ) -> Account {
        Account(
            label: label, kind: kind, role: role, email: email ?? "\(label)@example.com",
            expectedPlanTier: "max_20x", accountKey: key ?? "key-\(label)", endsAt: endsAt,
            endingSoon: endingSoon)
    }

    func reading(
        weekly: Double = 22, five: Double? = 9, fable: FableReading? = nil, ageMinutes: Double = 4
    ) -> Reading {
        let at = now.addingTimeInterval(-ageMinutes * 60)
        var windows = [
            WindowName.sevenDay: WindowReading(
                usedPercent: weekly, resetsAt: now.addingTimeInterval(2 * 86_400), readAt: at)
        ]
        if let five {
            windows[WindowName.fiveHour] = WindowReading(
                usedPercent: five, resetsAt: now.addingTimeInterval(9_000), readAt: at)
        }
        return Reading(readAt: at, windows: windows, fable: fable)
    }

    func build(
        _ accounts: [Account], readings: [String: Reading] = [:],
        previous: CurrentFile = CurrentFile(), observations: StatusObservations = .init(),
        sessions: SessionsSnapshot = .empty, tokens: [String: TokenInfo] = [:],
        launchExists: @escaping (LaunchRef) -> Bool = { _ in true },
        launchUnchecked: @escaping (LaunchRef) -> Bool = { _ in false },
        launchIsLoginPick: @escaping (LaunchRef) -> Bool = { _ in false },
        openLeases: [String: Int] = [:], tune: (inout Config) -> Void = { _ in }
    ) -> StatusBuild {
        var config = Config(accounts: accounts)
        tune(&config)
        return StatusBuilder.build(
            config: config, readings: readings, previous: previous, observations: observations,
            sessions: sessions, tokens: tokens, launchExists: launchExists,
            launchUnchecked: launchUnchecked, launchIsLoginPick: launchIsLoginPick, now: now,
            openLeases: openLeases,
            settingsFile: statusFileShown)
    }

    func golden(_ name: String, _ document: StatusDocument) throws {
        let data = try StatusDocument.encoder().encode(document) + Data([0x0A])
        let url = Self.goldenFolder.appendingPathComponent("status-\(name).json")
        guard let saved = FileManager.default.contents(atPath: url.path) else {
            try data.write(to: url)
            Issue.record("Recorded the golden file status-\(name).json. Review it and run again.")
            return
        }
        #expect(
            String(decoding: saved, as: UTF8.self) == String(decoding: data, as: UTF8.self),
            "golden status-\(name).json")
    }

    func authError(_ code: StateCode, _ text: String) -> StatusObservations {
        StatusObservations(auth: [
            "main": AuthObservation(
                error: Issue(code, .error, text), planTier: "max_20x", loginExpiresAt: nil,
                signedIn: code != .loginRejected)
        ])
    }

    func row(_ built: StatusBuild, _ index: Int = 0) -> AccountStatus {
        built.document.accounts[index]
    }

    // MARK: The healthy row

    @Test func anOkRowCarriesTheStableFields() throws {
        let a = account(role: Role.main)
        var obs = StatusObservations()
        obs.auth["main"] = AuthObservation(
            error: nil, planTier: "max_20x", loginExpiresAt: now.addingTimeInterval(30 * 86_400),
            signedIn: true)
        let built = build([a], readings: ["main": reading()], observations: obs)
        let r = row(built)
        #expect(r.state == "ok" && r.error == nil && r.limited == nil)
        #expect(r.role == "main" && r.kind == "login" && r.fullLogin)
        #expect(r.configDir == nil && r.linked == nil && r.accountKey == "key-main")
        #expect(r.weekly.usedPercent == 22 && r.weekly.source == "probe")
        #expect(r.fable.source == "estimate" && r.fable.usedPercent == nil)
        #expect(r.fable.guaranteedLeftPercentOfCap == 56 && r.fable.possibleLeftPercentOfCap == 100)
        #expect(r.reserve != nil)
        #expect(r.loginExpiresSource == "auth" && r.planTier == "max_20x")
        #expect(r.inUse.count == 0)
        try golden("ok-main", built.document)
    }

    @Test func aProbeFableReadingReplacesTheEstimate() throws {
        let fable = FableReading(
            source: ReadingSource.probe, usedPercent: 30, resetsAt: now.addingTimeInterval(3_600),
            readAt: now, weeklyUsedPercentAtRead: 22)
        let built = build([account()], readings: ["main": reading(fable: fable)])
        let f = row(built).fable
        #expect(f.source == "probe" && f.usedPercent == 30)
        #expect(f.guaranteedLeftPercentOfCap == nil && f.possibleLeftPercentOfCap == nil)
    }

    @Test func anAccountWithNoReadingShowsNoneAndNoSince() throws {
        let built = build([account()])
        let r = row(built)
        #expect(r.weekly == .none && r.fiveHour == nil && r.stateSince == nil)
        #expect(r.fable.source == "none" && r.readingsAge == nil)
    }

    // MARK: One golden file per code

    @Test func loginRejected() throws {
        let built = build(
            [account()], readings: ["main": reading()],
            observations: authError(.loginRejected, "Login rejected."))
        #expect(row(built).error?.code == "login_rejected" && row(built).state == "error")
        try golden("login-rejected", built.document)
    }

    @Test func wrongAccount() throws {
        let built = build(
            [account()], readings: ["main": reading()],
            observations: authError(.wrongAccount, "Folder is logged in as another account."))
        #expect(row(built).error?.code == "wrong_account")
        try golden("wrong-account", built.document)
    }

    @Test func aMainAccountBesideAPoolAccountOfOneEmailStaysAndOnlyThePoolAccountIsLeftOut() throws
    {
        let built = build(
            [
                account("main", role: Role.main, email: "same@example.com"),
                account("pool-a", kind: Kind.token, email: "SAME@example.com"),
            ], tokens: ["pool-a": TokenInfo(usable: true, modified: now)])
        #expect(row(built, 0).error?.code != "duplicate_login")
        #expect(row(built, 1).error?.code == "duplicate_login")
        #expect(
            row(built, 1).error?.text == Messages.duplicateEmailMainStays("pool-a", main: "main"))
        try golden("duplicate-login", built.document)
    }

    @Test func twoPoolAccountsOfOneEmailAreBothLeftOut() throws {
        let built = build(
            [
                account("pool-a", kind: Kind.token, email: "same@example.com"),
                account("pool-b", kind: Kind.token, email: "SAME@example.com"),
            ],
            tokens: [
                "pool-a": TokenInfo(usable: true, modified: now),
                "pool-b": TokenInfo(usable: true, modified: now),
            ])
        #expect(row(built, 0).error?.text == Messages.duplicateEmail("pool-a", other: "pool-b"))
        #expect(row(built, 1).error?.text == Messages.duplicateEmail("pool-b", other: "pool-a"))
    }

    @Test func aSharedEmailNamesTheMainAccountWhereverItStands() throws {
        let built = build(
            [
                account("pool-a", kind: Kind.token, email: "same@example.com"),
                account("pool-b", kind: Kind.token, email: "same@example.com"),
                account("main", role: Role.main, email: "same@example.com"),
            ],
            tokens: [
                "pool-a": TokenInfo(usable: true, modified: now),
                "pool-b": TokenInfo(usable: true, modified: now),
            ])
        for (index, label) in ["pool-a", "pool-b"].enumerated() {
            #expect(
                row(built, index).error?.text
                    == Messages.duplicateEmailMainStays(label, main: "main"))
        }
        #expect(row(built, 2).error?.code != "duplicate_login")
    }

    @Test func settingsChangedShowsOneBanner() throws {
        var obs = StatusObservations()
        obs.settings = SettingsObservation(issue: "missing", carriesKey: false)
        let built = build(
            [account("main"), account("pool-a", kind: Kind.token)],
            readings: ["main": reading()], observations: obs,
            tokens: ["pool-a": TokenInfo(usable: true, modified: now)])
        #expect(built.document.banner?.code == "settings_changed")
        #expect(built.document.banner?.text == Messages.hookRecordMissing)
        #expect(row(built, 0).error?.text == Messages.hookRecordMissing)
        #expect(row(built, 1).error?.code == "settings_changed")
        // One error event per affected account.
        #expect(built.events.filter { $0.code == "settings_changed" }.count == 2)
        try golden("settings-changed-missing", built.document)

        obs.settings = SettingsObservation(issue: "changed", carriesKey: false)
        let changed = build([account()], readings: ["main": reading()], observations: obs)
        #expect(row(changed).error?.text == Messages.settingsChanged)
        try golden("settings-changed", changed.document)
    }

    @Test func planChanged() throws {
        var changed = account()
        changed.expectedPlanTier = "max_5x"
        // A row stored before the text named its fix gets today's words.
        let built = build(
            [changed], readings: ["main": reading()],
            observations: authError(.planChanged, "Plan differs from the expected tier."))
        #expect(row(built).error?.code == "plan_changed")
        #expect(row(built).error?.text == Messages.planChanged)
        #expect(Messages.planChanged.contains("`agent-balancer config set <label> plan <plan>`"))
        try golden("plan-changed", built.document)
    }

    /// A check that began before a person accepted the plan can store its error after the change.
    @Test func aStoredPlanChangeEndsWhenTheRecordedPlanIsTheOneItSaw() {
        func built(_ seen: String?) -> StatusBuild {
            var accepted = account()
            accepted.expectedPlanTier = "max_5x"
            let obs = StatusObservations(auth: [
                "main": AuthObservation(
                    error: Issue(.planChanged, .error, Messages.planChanged), planTier: seen,
                    loginExpiresAt: nil, signedIn: true)
            ])
            return build([accepted], readings: ["main": reading()], observations: obs)
        }
        let same = built("max_5x")
        #expect(row(same).state == "ok" && row(same).error == nil)
        #expect(same.events.filter { $0.type == "error" }.isEmpty)
        for (seen, text) in [("pro", Messages.planChanged), (nil, Messages.planNotRead)] {
            let error = row(built(seen)).error
            #expect(error?.code == "plan_changed", "\(seen ?? "no plan")")
            #expect(error?.text == text, "\(seen ?? "no plan")")
        }
    }

    @Test func checkFailed() throws {
        var obs = StatusObservations()
        obs.probe["main"] = ProbeObservation(
            error: Issue(.checkFailed, .error, "Check failed: probe timed out after 60 s."))
        let built = build([account()], readings: ["main": reading()], observations: obs)
        #expect(row(built).error?.code == "check_failed")
        try golden("check-failed", built.document)
    }

    @Test func anUnreadableProbeLeavesAYoungReadingInNextAsAPickTakesIt() {
        let failed = "Check failed: the probe reply could not be read."
        func built(_ error: Core.Issue, age: Double = 4, auth: Bool = false) -> StatusBuild {
            var obs = StatusObservations()
            if auth {
                obs.auth["main"] = AuthObservation(
                    error: error, planTier: "max_20x", loginExpiresAt: nil, signedIn: true)
            } else {
                obs.probe["main"] = ProbeObservation(error: error)
            }
            return build(
                [account(), account("spare")],
                readings: ["main": reading(ageMinutes: age), "spare": reading(weekly: 60)],
                observations: obs)
        }
        let unreadable = built(Issue(.checkFailed, .error, failed))
        #expect(row(unreadable).error?.code == "check_failed")
        #expect(unreadable.document.next.all.label == "main")
        #expect(unreadable.document.next.fable.label == "main")
        // A reading older than the age limit is not served without a check, so the account stays out.
        let old = built(Issue(.checkFailed, .error, failed), age: 20)
        #expect(old.document.next.all.label == "spare")
        // A refused sign-in and a failed sign-in check stay out as before.
        let refused = built(Issue(.loginRejected, .error, Messages.probeLoginRejected))
        #expect(refused.document.next.all.label == "spare")
        let authFailed = built(Issue(.checkFailed, .error, failed), auth: true)
        #expect(authFailed.document.next.all.label == "spare")
        // A folder that a pick refuses stays out, though its probe failed with the same code.
        var obs = StatusObservations()
        obs.probe["main"] = ProbeObservation(error: Core.Issue(.checkFailed, .error, failed))
        let folder = StatusBuilder.build(
            config: Config(accounts: [account(kind: Kind.folder), account("spare")]),
            readings: ["main": reading(), "spare": reading(weekly: 60)], previous: CurrentFile(),
            observations: obs, sessions: .empty, tokens: [:], launchExists: { _ in true },
            now: now,
            folders: [
                "main": FolderInfo(
                    facts: FolderFacts(
                        verdict: .refused("Check failed: the folder is refused."),
                        sharesSettings: false),
                    display: "~/x", sessions: .off)
            ], settingsFile: statusFileShown)
        #expect(folder.document.next.all.label == "spare")
    }

    @Test func accountEndedByDate() throws {
        let built = build([account(endsAt: "2026-11-01")], readings: ["main": reading()])
        #expect(row(built).state == "ended" && row(built).error?.code == "account_ended")
        try golden("account-ended", built.document)
    }

    @Test func limitedNamesTheWindowWithTheLatestReset() throws {
        let built = build([account()], readings: ["main": reading(weekly: 97, five: 96)])
        let r = row(built)
        #expect(r.state == "limited" && r.error == nil)
        #expect(r.limited?.window == "weekly")
        #expect(r.limited?.until == now.addingTimeInterval(2 * 86_400))
        #expect(r.limited?.since == now)
        try golden("limited", built.document)
        #expect(built.events.map(\.type) == ["account_added", "limited"])
    }

    @Test func fableLimitedIsAWarningOnAnOkRow() throws {
        let fable = FableReading(
            source: ReadingSource.probe, usedPercent: 97, resetsAt: now.addingTimeInterval(7_200),
            readAt: now, weeklyUsedPercentAtRead: 22)
        let built = build([account()], readings: ["main": reading(fable: fable)])
        let r = row(built)
        #expect(r.state == "ok" && r.warnings.map(\.code) == ["fable_limited"])
        try golden("fable-limited", built.document)
    }

    @Test func loginExpiringWarnsWithinFourteenDays() throws {
        var obs = StatusObservations()
        obs.auth["main"] = AuthObservation(
            error: nil, planTier: "max_20x", loginExpiresAt: now.addingTimeInterval(3 * 86_400),
            signedIn: true)
        let built = build([account()], readings: ["main": reading()], observations: obs)
        #expect(row(built).warnings.map(\.code) == ["login_expiring"])
        #expect(built.events.last?.type == "login_expiring")
        try golden("login-expiring", built.document)
    }

    /// A sign-in end that comes after the account's own last day asks for nothing.
    func signInEnding(accountEnds: String, at moment: String) -> AccountStatus {
        let when = ISO8601DateFormatter().date(from: moment) ?? now
        var obs = StatusObservations()
        obs.auth["main"] = AuthObservation(
            error: nil, planTier: "max_20x",
            loginExpiresAt: ISO8601DateFormatter().date(from: "2027-01-18T00:00:00Z"),
            signedIn: true,
            signInEndsFirst: ISO8601DateFormatter().date(from: "2027-01-11T00:00:00Z"))
        let built = StatusBuilder.build(
            config: Config(accounts: [account(endsAt: accountEnds)]), readings: [:],
            previous: CurrentFile(), observations: obs, sessions: .empty, tokens: [:],
            launchExists: { _ in true }, now: when, settingsFile: statusFileShown)
        return row(built)
    }

    @Test func aSignInThatEndsAfterTheAccountAsksForNothing() throws {
        for (moment, state) in [("2026-12-29T12:00:00Z", "ok"), ("2027-01-20T12:00:00Z", "ended")] {
            let found = signInEnding(accountEnds: "2027-01-04", at: moment)
            #expect(found.state == state, "\(moment)")
            #expect(found.signIn?.level == "ok" && found.signIn?.command == nil, "\(moment)")
            #expect(!found.warnings.contains { $0.code == "login_expiring" }, "\(moment)")
        }
    }

    @Test func aRejectedSignInOnAnAccountThatEndsFirstKeepsItsCommand() throws {
        var obs = StatusObservations()
        obs.auth["main"] = AuthObservation(
            error: nil, planTier: "max_20x",
            loginExpiresAt: ISO8601DateFormatter().date(from: "2027-01-18T00:00:00Z"),
            signedIn: true,
            signInEndsFirst: ISO8601DateFormatter().date(from: "2027-01-11T00:00:00Z"))
        obs.probe["main"] = ProbeObservation(
            error: Issue(.loginRejected, .error, "Sign-in rejected."))
        let built = StatusBuilder.build(
            config: Config(accounts: [account(endsAt: "2027-01-04")]), readings: [:],
            previous: CurrentFile(), observations: obs, sessions: .empty, tokens: [:],
            launchExists: { _ in true },
            now: ISO8601DateFormatter().date(from: "2026-12-29T12:00:00Z") ?? now,
            settingsFile: statusFileShown)
        let found = row(built)
        #expect(found.error?.code == "login_rejected")
        #expect(found.signIn?.command == "claude auth login")
    }

    @Test func aSignInThatEndsBeforeTheAccountStillAsksForARenewal() throws {
        let found = signInEnding(accountEnds: "2027-02-01", at: "2027-01-09T12:00:00Z")
        #expect(found.signIn?.level == "warning")
        #expect(found.signIn?.command == "claude auth login")
        #expect(found.warnings.contains { $0.code == "login_expiring" })
    }

    // MARK: A check and a failed probe are ordered by the time each began

    /// Folds each step into one account's entry, in the order the commands got to write.
    enum Late {
        case check(newSignIn: Bool = false, at: Double)
        case probe(StateCode, at: Double)
        /// A Fable probe rejected, folded as a refresh result brings it.
        case fableRejection(at: Double)
    }

    func folded(_ steps: [Late]) -> CurrentEntry {
        let folder = account("spare", kind: Kind.folder)
        let base = now.addingTimeInterval(-3_600)
        var entry: CurrentEntry?
        for step in steps {
            var auth: AuthObservation?
            var probe: ProbeObservation?
            switch step {
            case .check(let newSignIn, let at):
                var seen = AuthObservation(
                    error: nil, planTier: "max_20x", loginExpiresAt: nil, signedIn: true)
                seen.newSignIn = newSignIn
                seen.checkedAt = base.addingTimeInterval(at)
                auth = seen
            case .probe(let code, let at):
                probe = ProbeObservation(
                    error: Issue(code, .error, "x"), failedAt: base.addingTimeInterval(at))
            case .fableRejection(let at):
                var seen = StatusObservations()
                var result = AccountRefresh(
                    label: "spare", status: .notStarted,
                    fable: .failed(Issue(.loginRejected, .error, "x")))
                result.fableFailedAt = base.addingTimeInterval(at)
                seen.add([result])
                probe = seen.probe(for: folder)
            }
            entry = Transitions.observed(
                entry, account: folder, auth: auth, probe: probe, now: now)
        }
        return entry
            ?? CurrentEntry(
                accountKey: "", state: "ok", code: nil, since: now, endedByPlan: false)
    }

    /// A probe that saw the folder signed in as another account at second 30, and a check that
    /// began at second 20 and found the expected account.
    @Test func anOlderCheckDoesNotEraseANewerWrongAccount() {
        for order in [
            [Late.probe(.wrongAccount, at: 30), .check(at: 20)],
            [.check(at: 20), .probe(.wrongAccount, at: 30)],
        ] {
            #expect(folded(order).probeError?.code == "wrong_account", "\(order)")
        }
    }

    @Test func aNewerCheckEndsAnOlderWrongAccountInEitherOrder() {
        for order in [
            [Late.probe(.wrongAccount, at: 20), .check(at: 30)],
            [.check(at: 30), .probe(.wrongAccount, at: 20)],
        ] {
            #expect(folded(order).probeError == nil, "\(order)")
        }
    }

    /// A probe that began after the sign-in check of a `login` found the sign-in rejected for
    /// real, and one that began before it saw only the old sign-in.
    @Test func aProbeRejectionOlderThanANewSignInIsGoneInEitherOrder() {
        for order in [
            [Late.probe(.loginRejected, at: 10), .check(newSignIn: true, at: 20)],
            [.check(newSignIn: true, at: 20), .probe(.loginRejected, at: 10)],
        ] {
            #expect(folded(order).probeError == nil, "\(order)")
        }
    }

    @Test func aProbeRejectionNewerThanTheNewSignInStandsInEitherOrder() {
        for order in [
            [Late.probe(.loginRejected, at: 30), .check(newSignIn: true, at: 20)],
            [.check(newSignIn: true, at: 20), .probe(.loginRejected, at: 30)],
        ] {
            #expect(folded(order).probeError?.code == "login_rejected", "\(order)")
        }
    }

    /// A probe at second 10 was rejected, a probe that began at second 30, after the check of a
    /// `login` that began at second 20, was rejected too and folds first, and the check folds last.
    @Test func aSecondRejectionNewerThanTheNewSignInStandsOverAnOlderOne() {
        let entry = folded([
            .probe(.loginRejected, at: 10), .probe(.loginRejected, at: 30),
            .check(newSignIn: true, at: 20),
        ])
        #expect(entry.probeError?.code == "login_rejected")
        #expect(entry.probeErrorAt != nil)
    }

    /// The check of a `login` that began at second 20 folds after a plain check that began at
    /// second 50, and the rejection it replaces is older than it.
    @Test func aNewSignInCheckOlderThanAPlainCheckStillEndsAnOlderRejection() {
        let entry = folded([
            .probe(.loginRejected, at: 10), .check(at: 50), .check(newSignIn: true, at: 20),
        ])
        #expect(entry.probeError == nil)
        #expect(entry.newSignInAt != nil)
    }

    @Test func aNewSignInCheckOlderThanAPlainCheckLeavesANewerRejectionStanding() {
        let entry = folded([
            .probe(.loginRejected, at: 30), .check(at: 50), .check(newSignIn: true, at: 20),
        ])
        #expect(entry.probeError?.code == "login_rejected")
    }

    /// Every order in which a Fable rejection, a plain rejection and the check of a `login` can
    /// end. A rejection that began after the check stands; one that began before it is gone.
    @Test func aFableRejectionIsOrderedAgainstChecksAndPlainRejectionsByItsStart() {
        func permutations(_ steps: [Late]) -> [[Late]] {
            guard steps.count > 1 else { return [steps] }
            return steps.indices.flatMap { index -> [[Late]] in
                var rest = steps
                let head = rest.remove(at: index)
                return permutations(rest).map { [head] + $0 }
            }
        }
        for fableAt in [10.0, 30.0] {
            for order in permutations([
                .fableRejection(at: fableAt), .probe(.loginRejected, at: 5),
                .check(newSignIn: true, at: 20),
            ]) {
                let entry = folded(order)
                // The plain rejection at 5 is older than the check in every order.
                if fableAt > 20 {
                    #expect(entry.probeError?.code == "login_rejected", "\(fableAt) \(order)")
                } else {
                    #expect(entry.probeError == nil, "\(fableAt) \(order)")
                }
            }
        }
    }

    @Test func keyInSettingsIsAWarningWithNoEvent() throws {
        var obs = StatusObservations()
        obs.settings = SettingsObservation(issue: nil, carriesKey: true)
        let built = build([account()], readings: ["main": reading()], observations: obs)
        #expect(row(built).warnings.map(\.code) == ["key_in_settings"])
        #expect(built.events.map(\.type) == ["account_added"])
        #expect(built.document.next.all.label == nil && built.document.next.fable.label == nil)
        #expect(built.document.next.all.reason.contains("API key"))
        #expect(built.document.banner?.code == "key_in_settings")
        #expect(built.document.banner?.text.contains("agent-balancer doctor") == true)
        #expect(built.current.accounts["main"]?.state == "ok")
        try golden("key-in-settings", built.document)
    }

    @Test func twoAccountsWithOneKeyWriteNoEventOnTheSecondBuild() throws {
        let main = account("main", key: "shared")
        let spare = account("spare", key: "shared")
        let readings = ["main": reading(weekly: 97), "spare": reading(weekly: 10)]
        let first = build([main, spare], readings: readings)
        let second = build([main, spare], readings: readings, previous: first.current)
        #expect(second.events.isEmpty)
        let swapped = build([spare, main], readings: readings, previous: first.current)
        #expect(swapped.events.isEmpty)
    }

    @Test func aRenamedAccountStillFollowsItsKey() throws {
        let first = build([account("old", key: "k")], readings: ["old": reading(weekly: 97)])
        let second = build(
            [account("new", key: "k")], readings: ["new": reading(weekly: 97)],
            previous: first.current)
        #expect(second.events.isEmpty)
    }

    @Test func staleWarnsWhenTheReadingIsOlderThanTwiceTheRefreshInterval() throws {
        let built = build([account()], readings: ["main": reading(ageMinutes: 190)])
        #expect(row(built).warnings.map(\.code) == ["stale"])
        #expect(row(built).warnings.first?.text == "Last read 3 h ago.")
        #expect(row(built).readingsAge == 190 * 60)
        try golden("stale", built.document)
    }

    @Test func aMissingLaunchFileIsACountOnTheLabel() throws {
        let ref = LaunchRef(label: "pool-a", leaseId: "l-0a0a0a0a")
        let sessions = SessionsSnapshot(
            clean: true, live: [LiveSession(id: "s-1", name: "w1", refs: [ref])], named: [ref])
        let built = build(
            [account("pool-a", kind: Kind.token)], sessions: sessions,
            tokens: ["pool-a": TokenInfo(usable: true, modified: now)], launchExists: { _ in false }
        )
        let r = row(built)
        #expect(r.state == "ok" && r.warnings.map(\.code) == ["launch_file_missing"])
        #expect(r.warnings.first?.text == "1 live session names a launch file that is gone.")
        #expect(built.events.map(\.type) == ["account_added"])
        try golden("launch-file-missing", built.document)
    }

    @Test func aLaunchFileThatCannotBeCheckedIsItsOwnCountOnTheLabelAndNeverMissing() throws {
        let hidden = LaunchRef(label: "pool-a", leaseId: "l-0b0b0b0b")
        let gone = LaunchRef(label: "pool-a", leaseId: "l-0a0a0a0a")
        let token = ["pool-a": TokenInfo(usable: true, modified: now)]
        let one = SessionsSnapshot(
            clean: true, live: [LiveSession(id: "s-1", name: "w1", refs: [hidden])],
            named: [hidden])
        let built = build(
            [account("pool-a", kind: Kind.token)], sessions: one, tokens: token,
            launchExists: { _ in false }, launchUnchecked: { $0 == hidden })
        let r = row(built)
        #expect(r.state == "ok" && r.warnings.map(\.code) == ["launch_file_unchecked"])
        #expect(
            r.warnings.first?.text
                == "1 live session names a launch file that cannot be checked. Run `agent-balancer doctor` in Terminal."
        )
        #expect(built.events.map(\.type) == ["account_added"])
        try golden("launch-file-unchecked", built.document)

        // Each session counts once for each reason its launch files give, however many files of
        // the label it names: a count of the files would say 3.
        let other = LaunchRef(label: "pool-a", leaseId: "l-0c0c0c0c")
        let two = SessionsSnapshot(
            clean: true,
            live: [
                LiveSession(id: "s-1", name: "w1", refs: [hidden, other, gone]),
                LiveSession(id: "s-2", name: "w2", refs: [hidden]),
            ], named: [hidden, other, gone])
        let both = row(
            build(
                [account("pool-a", kind: Kind.token)], sessions: two, tokens: token,
                launchExists: { _ in false }, launchUnchecked: { $0 != gone }))
        #expect(both.warnings.map(\.code) == ["launch_file_missing", "launch_file_unchecked"])
        #expect(both.warnings.first?.text == "1 live session names a launch file that is gone.")
        #expect(
            both.warnings.last?.text
                == "2 live sessions name a launch file that cannot be checked. Run `agent-balancer doctor` in Terminal."
        )
    }

    // MARK: Ending soon

    @Test func anEndingSoonAccountWhosePlanDropsIsEndedNotPlanChanged() throws {
        let a = account(endingSoon: true)
        let obs = StatusObservations(auth: [
            "main": AuthObservation(
                error: Issue(.planChanged, .error, "Plan differs from the expected tier."),
                planTier: "pro", loginExpiresAt: nil, signedIn: true)
        ])
        let built = build([a], readings: ["main": reading()], observations: obs)
        #expect(row(built).state == "ended" && row(built).error?.code == "account_ended")
        // It stays ended on a later cached rebuild, until the mark is turned off.
        let again = build([a], readings: ["main": reading()], previous: built.current)
        #expect(row(again).state == "ended")
        // With the mark off the account is no longer ended; the plan mismatch is a plain error.
        let cleared = build([account()], readings: ["main": reading()], previous: again.current)
        #expect(row(cleared).state == "error" && row(cleared).error?.code == "plan_changed")
        #expect(cleared.events.last?.type == "error")
        try golden("account-ended-ending-soon", built.document)
    }

    @Test func aMissingPlanTierEndsAnEndingSoonAccount() throws {
        let obs = StatusObservations(auth: [
            "main": AuthObservation(
                error: Issue(.planChanged, .error, "Plan differs from the expected tier."),
                planTier: nil, loginExpiresAt: nil, signedIn: true)
        ])
        let built = build(
            [account(endingSoon: true)], readings: ["main": reading()], observations: obs)
        #expect(row(built).error?.code == "account_ended")
    }

    @Test func aRejectedLoginOnAnEndingSoonAccountStaysLoginRejectedWithBothCases() throws {
        let built = build(
            [account(endingSoon: true)], readings: ["main": reading()],
            observations: authError(.loginRejected, "Login rejected."))
        #expect(row(built).error?.code == "login_rejected")
        let text = row(built).error?.text ?? ""
        #expect(text.contains("Login rejected") && text.contains("plan has ended"))
        try golden("login-rejected-ending-soon", built.document)
    }

    // MARK: Token accounts

    @Test func aTokenRowIsEstimatedAndNeverHoldsAPlanTier() throws {
        let a = account("pool-a", kind: Kind.token, email: "note@example.com")
        let modified = now.addingTimeInterval(-100 * 86_400)
        let built = build(
            [a], readings: ["pool-a": reading()],
            tokens: ["pool-a": TokenInfo(usable: true, modified: modified)])
        let r = row(built)
        #expect(r.fullLogin == false && r.planTier == nil && r.email == "note@example.com")
        #expect(r.loginExpiresSource == "estimate")
        #expect(r.loginExpiresAt == modified.addingTimeInterval(365 * 86_400))
        try golden("token-ok", built.document)
    }

    @Test func aTokenAccountWithNoUsableTokenShowsTokenMissing() throws {
        let built = build(
            [account("pool-a", kind: Kind.token)], readings: ["pool-a": reading()],
            tokens: ["pool-a": TokenInfo(usable: false, modified: nil)])
        let r = row(built)
        #expect(r.error?.code == "token_missing" && r.state == "error")
        try golden("token-missing", built.document)
    }

    @Test func aKeptDuplicateTokenShowsPossibleDuplicateOnTheAccountThatFoundIt() throws {
        let accounts = [
            account("pool-a", kind: Kind.token), account("pool-b", kind: Kind.token),
        ]
        var observations = StatusObservations()
        observations.add([
            AccountRefresh(
                label: "pool-a", status: .probed(reading()), fable: .notRun,
                duplicate: .sameAs("pool-b"), accountKey: accounts[0].accountKey)
        ])
        let usable = TokenInfo(usable: true, modified: now)
        let built = build(
            accounts, readings: ["pool-a": reading(), "pool-b": reading()],
            observations: observations, tokens: ["pool-a": usable, "pool-b": usable])
        #expect(row(built, 0).warnings.map(\.code) == ["possible_duplicate"])
        #expect(row(built, 0).error == nil && row(built, 1).warnings.isEmpty)
        try golden("possible-duplicate", built.document)
    }

    @Test func aTokenWithinFourteenDaysOfItsEstimatedEndWarns() throws {
        let a = account("pool-a", kind: Kind.token)
        let modified = now.addingTimeInterval(-355 * 86_400)
        let built = build(
            [a], readings: ["pool-a": reading()],
            tokens: ["pool-a": TokenInfo(usable: true, modified: modified)])
        #expect(row(built).warnings.map(\.code) == ["login_expiring"])
    }

    // MARK: Next

    @Test func nextFollowsThePickerRulesWithoutLeasesOrAges() throws {
        let a = account("pool-a", kind: Kind.token)
        let b = account("pool-b", kind: Kind.token)
        var soon = reading(weekly: 30)
        soon.windows[WindowName.sevenDay]?.resetsAt = now.addingTimeInterval(3_600)
        let built = build(
            [a, b], readings: ["pool-a": reading(ageMinutes: 600), "pool-b": soon],
            tokens: [
                "pool-a": TokenInfo(usable: true, modified: now),
                "pool-b": TokenInfo(usable: true, modified: now),
            ])
        #expect(built.document.next.all.label == "pool-b")
        #expect(built.document.next.fable.label == "pool-b")
        #expect(!built.document.next.all.reason.isEmpty)
    }

    @Test func nextCountsTheOpenPicksLikeAPickDoes() throws {
        let (accounts, tokens) = tokenAccounts("pool-a", "pool-b")
        let readings = [
            "pool-a": reading(weekly: 10, five: 5), "pool-b": reading(weekly: 40, five: 5),
        ]
        let none = build(accounts, readings: readings, tokens: tokens)
        #expect(none.document.next.all.label == "pool-a")
        let busy = build(accounts, readings: readings, tokens: tokens, openLeases: ["pool-a": 9])
        #expect(busy.document.next.all.label == "pool-b")
        #expect(busy.document.next.fable.label == "pool-b")
    }

    /// A reading whose window reset a minute ago, with the use it had before the reset.
    func resetReading(weekly: Double = 50, five: Double = 40, weeklyResetPassed: Bool = false)
        -> Reading
    {
        var r = reading(weekly: weekly, five: five)
        r.windows[WindowName.fiveHour]?.resetsAt = now.addingTimeInterval(-60)
        if weeklyResetPassed {
            r.windows[WindowName.sevenDay]?.resetsAt = now.addingTimeInterval(-60)
        }
        return r
    }

    func tokenAccounts(_ labels: String...) -> ([Account], [String: TokenInfo]) {
        (
            labels.map { account($0, kind: Kind.token) },
            Dictionary(
                uniqueKeysWithValues: labels.map { ($0, TokenInfo(usable: true, modified: now)) })
        )
    }

    @Test func nextCountsAWindowThatHasResetAsEmpty() throws {
        let (accounts, tokens) = tokenAccounts("pool-a", "pool-b")
        var other = reading(weekly: 30, five: 10)
        other.windows[WindowName.sevenDay]?.resetsAt = now.addingTimeInterval(4 * 86_400)
        let built = build(
            accounts, readings: ["pool-a": resetReading(), "pool-b": other], tokens: tokens)
        #expect(built.document.next.all.label == "pool-a")
        let a = row(built)
        #expect(a.fiveHour?.usedPercent == 40)
        #expect(a.fiveHour?.resetsAt == now.addingTimeInterval(-60))
    }

    @Test func nextNamesTheOnlyAccountAfterEitherWindowReset() throws {
        let (accounts, tokens) = tokenAccounts("pool-a")
        let five = build(
            accounts, readings: ["pool-a": resetReading(five: 97)], tokens: tokens)
        #expect(five.document.next.all.label == "pool-a")
        let week = build(
            accounts,
            readings: ["pool-a": resetReading(weekly: 97, five: 10, weeklyResetPassed: true)],
            tokens: tokens)
        #expect(week.document.next.all.label == "pool-a")
        let plain = build(accounts, readings: ["pool-a": resetReading(five: 10)], tokens: tokens)
        #expect(plain.document.next.all.label == "pool-a")
    }

    @Test func nextKeepsAFullWindowWhoseResetIsAhead() throws {
        let (accounts, tokens) = tokenAccounts("pool-a")
        let built = build(
            accounts, readings: ["pool-a": reading(weekly: 22, five: 97)], tokens: tokens)
        #expect(built.document.next.all.label == nil)
    }

    /// One token account whose Fable probe was read at weekly 50 and 13 hours ago.
    func fableNext(
        weekly: Double = 1, fable: Double = 40, resetMinutes: Double = -20,
        readHoursAgo: Double = 13
    ) -> StatusBuild {
        let (accounts, tokens) = tokenAccounts("pool-a")
        let readAt = now.addingTimeInterval(-readHoursAgo * 3_600)
        let probe = FableReading(
            source: ReadingSource.probe, usedPercent: fable,
            resetsAt: now.addingTimeInterval(resetMinutes * 60), readAt: readAt,
            weeklyUsedPercentAtRead: 50)
        return build(
            accounts, readings: ["pool-a": reading(weekly: weekly, fable: probe)], tokens: tokens)
    }

    @Test func nextFableNamesAnAccountWhoseFableResetPassedAndReadingIsOld() throws {
        let built = fableNext()
        #expect(built.document.next.fable.label == "pool-a")
    }

    @Test func nextFableNamesAnAccountWhoseWeekRoseFivePointsSinceTheRead() throws {
        let built = fableNext(weekly: 56, resetMinutes: 600, readHoursAgo: 1)
        #expect(built.document.next.fable.label == "pool-a")
    }

    @Test func aFullFableWindowThatHasResetIsNoWarningAndNoLimit() throws {
        let built = fableNext(fable: 100)
        #expect(built.document.next.fable.label == "pool-a")
        #expect(!row(built).warnings.contains { $0.code == StateCode.fableLimited.rawValue })
    }

    @Test func aFullFableWindowWhoseResetIsAheadStaysOutWithItsWarning() throws {
        let built = fableNext(fable: 100, resetMinutes: 600, readHoursAgo: 1)
        #expect(built.document.next.fable.label == nil)
        #expect(row(built).warnings.contains { $0.code == StateCode.fableLimited.rawValue })
    }

    /// Three accounts with room and an empty Fable window. A pick would read each window again, for
    /// a reason of its own: its reset passed, the week rose 14 points since, or it is a day old.
    @Test(arguments: [["main"], ["pool-a"], ["pool-b"], ["main", "pool-a", "pool-b"]])
    func nextFableNamesAnAccountWhenEveryFableReadingIsOld(labels: [String]) throws {
        func window(_ used: Double, resetHours: Double, readHoursAgo: Double) -> WindowReading {
            WindowReading(
                usedPercent: used, resetsAt: now.addingTimeInterval(resetHours * 3_600),
                readAt: now.addingTimeInterval(-readHoursAgo * 3_600))
        }
        func fable(resetHours: Double, readHoursAgo: Double, week: Double) -> FableReading {
            FableReading(
                source: ReadingSource.probe, usedPercent: 0,
                resetsAt: now.addingTimeInterval(resetHours * 3_600),
                readAt: now.addingTimeInterval(-readHoursAgo * 3_600),
                weeklyUsedPercentAtRead: week)
        }
        let readings = [
            "main": Reading(
                readAt: now.addingTimeInterval(-500),
                windows: [
                    WindowName.fiveHour: window(13, resetHours: 0.85, readHoursAgo: 0.14),
                    WindowName.sevenDay: window(1, resetHours: 166.5, readHoursAgo: 0.5),
                ],
                fable: fable(resetHours: -1.5, readHoursAgo: 10, week: 93)),
            "pool-a": Reading(
                readAt: now.addingTimeInterval(-940),
                windows: [WindowName.sevenDay: window(64, resetHours: 132.5, readHoursAgo: 0.26)],
                fable: fable(resetHours: 132.5, readHoursAgo: 9, week: 50)),
            "pool-b": Reading(
                readAt: now.addingTimeInterval(-500),
                windows: [
                    WindowName.fiveHour: window(0, resetHours: 2.85, readHoursAgo: 2),
                    WindowName.sevenDay: window(19, resetHours: 24.5, readHoursAgo: 10),
                ],
                fable: fable(resetHours: 24.5, readHoursAgo: 25, week: 19)),
        ]
        var observations = StatusObservations()
        for label in labels {
            observations.auth[label] = AuthObservation(
                error: nil, planTier: "max_20x",
                loginExpiresAt: now.addingTimeInterval(30 * 86_400), signedIn: true)
        }
        let built = build(
            labels.map { account($0, kind: $0 == "main" ? Kind.login : Kind.folder) },
            readings: readings.filter { labels.contains($0.key) }, observations: observations)
        // The account whose week ends first, as for a launch with any other model.
        #expect(built.document.next.fable.label == labels.last)
        #expect(built.document.next.all.label == labels.last)
    }

    @Test func nextSkipsAnAccountInError() throws {
        let built = build(
            [account()], readings: ["main": reading()],
            observations: authError(.loginRejected, "Login rejected."))
        #expect(built.document.next.all.label == nil)
        #expect(built.document.next.all.reason.contains("main"))
    }

    @Test func statusNextRefusesAMainAccountWithNoFiveHourReading() throws {
        let missing = "No 5-hour reading, which the main account needs."
        let main = account(role: Role.main)
        var obs = StatusObservations()
        obs.auth["main"] = AuthObservation(
            error: nil, planTier: "max_20x", loginExpiresAt: now.addingTimeInterval(30 * 86_400),
            signedIn: true)
        let noFive = reading(weekly: 10, five: nil)
        let alone = build([main], readings: ["main": noFive], observations: obs)
        #expect(row(alone).fiveHour == nil)
        #expect(row(alone).reserve?.launchAllowed == true)
        for choice in [alone.document.next.all, alone.document.next.fable] {
            #expect(choice.label == nil)
            #expect(choice.reason == "No account has room. main: " + missing)
        }
        let pool = account("pool-a", kind: Kind.token)
        var known = reading()
        known.windows[WindowName.sevenDay]?.resetsAt = now.addingTimeInterval(3 * 86_400)
        let both = build(
            [main, pool], readings: ["main": noFive, "pool-a": known], observations: obs,
            tokens: ["pool-a": TokenInfo(usable: true, modified: now)])
        #expect(both.document.next.all.label == "pool-a")
        #expect(both.document.next.fable.label == "pool-a")
        let resets = Picker.shortTime(now.addingTimeInterval(3 * 86_400))
        #expect(both.document.next.all.reason == "Soonest weekly reset: resets \(resets).")
    }

    @Test func nextFableLeavesOutAMainAccountWithNoFableKey() throws {
        var obs = StatusObservations()
        obs.auth["main"] = AuthObservation(
            error: nil, planTier: "max_20x", loginExpiresAt: now.addingTimeInterval(30 * 86_400),
            signedIn: true)
        let pool = account("pool-a", kind: Kind.token)
        var later = reading()
        later.windows[WindowName.sevenDay]?.resetsAt = now.addingTimeInterval(3 * 86_400)
        func next(_ fable: AccountFable?) -> (all: NextChoice, fable: NextChoice) {
            var main = account(role: Role.main)
            main.fable = fable
            let built = build(
                [main, pool], readings: ["main": reading(), "pool-a": later], observations: obs,
                tokens: ["pool-a": TokenInfo(usable: true, modified: now)])
            return (built.document.next.all, built.document.next.fable)
        }
        for fable in [nil, AccountFable(allowLaunches: false)] {
            #expect(next(fable).all.label == "main")
            #expect(next(fable).fable.label == "pool-a")
        }
        let allowed = next(AccountFable(allowLaunches: true))
        #expect(allowed.all.label == "main")
        #expect(allowed.fable.label == "main")
    }

    // MARK: The reserve answer at its edges

    func launchAllowed(points: [ReservePoint], margin: Int, weekly: Double) -> Bool? {
        var main = account(role: Role.main)
        main.reserve = Reserve(points: points, marginPercent: margin)
        let built = build([main], readings: ["main": reading(weekly: weekly)])
        return row(built).reserve?.launchAllowed
    }

    @Test func anEmptyReservePointsListNeverAllowsALaunchAtZeroUseAndNoMargin() {
        #expect(launchAllowed(points: [], margin: 0, weekly: 0) == false)
    }

    @Test func anEmptyReservePointsListNeverAllowsALaunchWithAMargin() {
        #expect(launchAllowed(points: [], margin: 5, weekly: 0) == false)
        #expect(launchAllowed(points: [], margin: 5, weekly: 40) == false)
    }

    @Test func aNonEmptyReserveKeepsItsAnswerOnEachSideOfTheLine() {
        let points = [ReservePoint(daysLeft: 5, maxUsedPercent: 50)]
        #expect(launchAllowed(points: points, margin: 5, weekly: 45) == true)
        #expect(launchAllowed(points: points, margin: 5, weekly: 45.1) == false)
        #expect(launchAllowed(points: points, margin: 0, weekly: 0) == true)
    }

    // MARK: The log

    /// Both lines are written under the history lock, so each moves a log it would take past its
    /// cap: one about a damaged rejections file, one about a records lock that stayed held.
    @Test(arguments: [true, false])
    func aLineWrittenUnderTheHistoryLockMovesAFullLogFirst(damaged: Bool) throws {
        let t = try TestHome()
        try ConfigStore(context: t.context).save(Config(accounts: [account()]))
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let full = Data(repeating: 0x2E, count: NoFollowWriter.logCap)
        try writer.put(full, folders: Layout.logsFolders, name: Layout.logName)
        var held: FileLock?
        if damaged {
            try writer.put(
                Data("not json".utf8), folders: Layout.stateFolders,
                name: StatusBuilder.rejectionsName)
        } else {
            held = try writer.acquireLock(
                folders: Layout.locksFolders, name: StatusBuilder.recordsLockName, wait: 1)
        }
        defer { held?.release() }
        let document = try StatusBuilder.rebuild(context: t.context, now: now, lockWait: 0.1)
        #expect((document != nil) == damaged)
        let reader = NoFollowReader(root: t.context.dataRoot)
        let copy = try reader.read(
            folders: Layout.logsFolders, name: NoFollowWriter.olderCopy(of: Layout.logName))
        #expect(copy == full)
        let log = try #require(try reader.read(folders: Layout.logsFolders, name: Layout.logName))
        let line = damaged ? "token-rejections.json could not be read" : "lock stayed held"
        #expect(log.count < 1_000 && String(decoding: log, as: UTF8.self).contains(line))
    }

    // MARK: In use

    @Test func inUseCountsASessionByIdTowardTheLabelItsLaunchFileNames() throws {
        let ref = LaunchRef(label: "pool-a", leaseId: "l-0a0a0a0a")
        let sessions = SessionsSnapshot(
            clean: true,
            live: [
                LiveSession(id: "11111111-aaaa", name: "w1", refs: [ref]),
                LiveSession(id: "22222222-bbbb", name: "w2", refs: [ref]),
                LiveSession(id: "33333333-cccc", name: "mine", refs: []),
            ], named: [ref])
        let built = build(
            [account("main"), account("pool-a", kind: Kind.token)], sessions: sessions,
            tokens: ["pool-a": TokenInfo(usable: true, modified: now)])
        #expect(row(built, 1).inUse.count == 2)
        #expect(row(built, 1).inUse.sessions.map(\.id) == ["11111111", "22222222"])
        #expect(
            row(built, 0).inUse.count == 1 && row(built, 0).inUse.sessions.first?.name == "mine")
    }

    @Test func inUseIsUnknownWhenTheRecordsCannotBeRead() throws {
        let built = build([account()], sessions: .unreadable)
        #expect(row(built).inUse == .unknownValue)
        let data = try StatusDocument.encoder().encode(built.document)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"unknown\" : true"))
    }

    @Test func aRenamedLoginAccountKeepsTheCountOfChatsStartedUnderItsOldLabel() throws {
        let ref = LaunchRef(label: "main", leaseId: "l-0123abcd")
        let sessions = SessionsSnapshot(
            clean: true, live: [LiveSession(id: "s-1", name: "chat", refs: [ref])], named: [ref])
        // The launch file of a login account's pick holds no token, so the chat is the login's.
        let built = build(
            [account("personal")], sessions: sessions, launchIsLoginPick: { _ in true })
        #expect(row(built).inUse.count == 1)
        // A launch file with a token, or one that cannot be read, is not.
        #expect(row(build([account("personal")], sessions: sessions)).inUse.count == 0)
        // A label that an account still holds keeps its own count.
        let held = LaunchRef(label: "pool-a", leaseId: "l-0a0a0a0a")
        let both = SessionsSnapshot(
            clean: true, live: [LiveSession(id: "s-2", name: "w", refs: [held])], named: [held])
        let other = build(
            [account("personal"), account("pool-a", kind: Kind.token)], sessions: both,
            tokens: ["pool-a": TokenInfo(usable: true, modified: now)],
            launchIsLoginPick: { _ in true })
        #expect(row(other, 0).inUse.count == 0 && row(other, 1).inUse.count == 1)
    }

    @Test func aSessionNamingAnUnconfiguredLabelCountsNowhere() throws {
        let ref = LaunchRef(label: "gone", leaseId: "l-0a0a0a0a")
        let sessions = SessionsSnapshot(
            clean: true, live: [LiveSession(id: "s-1", name: "x", refs: [ref])], named: [ref])
        let built = build([account()], sessions: sessions)
        #expect(row(built).inUse.count == 0)
    }

    // MARK: Leaks

    @Test func noFieldHoldsATokenOrAPathOfOne() throws {
        let a = account("pool-a", kind: Kind.token)
        let built = build(
            [a], readings: ["pool-a": reading()],
            tokens: ["pool-a": TokenInfo(usable: true, modified: now)])
        let text = String(
            decoding: try StatusDocument.encoder().encode(built.document), as: UTF8.self)
        #expect(!text.contains(TokenPaths.folders[0] + "/"))
        let launchFolder = LaunchFiles.rootURL(context: try TestHome().context).lastPathComponent
        #expect(!text.contains(launchFolder + "/"))
        #expect(!text.contains("sk-" + "ant"))
    }

    @Test func errorTextsAreScrubbedOfEmailsAndTokens() throws {
        let email = Canaries.email()
        let token = Canaries.oauth()
        let built = build(
            [account()], readings: ["main": reading()],
            observations: authError(.checkFailed, "Check failed for \(email) with \(token)."))
        let text = String(
            decoding: try StatusDocument.encoder().encode(built.document), as: UTF8.self)
        #expect(!text.contains(email) && !text.contains(token))
    }
}

/// The token account's expiry estimate and its sign-in error.
extension StatusBuilderTests {
    func tokenAccount(createdDaysAgo days: Double?) -> Account {
        var a = Account(
            label: "tok", kind: Kind.token, role: Role.pool, accountKey: "key-tok")
        if let days {
            a.tokenCreatedAt = ISO8601DateFormatter().string(
                from: now.addingTimeInterval(-days * 86_400))
        }
        return a
    }

    func tokenBuild(
        _ a: Account, previous: CurrentFile = CurrentFile(),
        observations: StatusObservations = .init()
    ) -> StatusBuild {
        build(
            [a], readings: ["tok": reading()], previous: previous, observations: observations,
            tokens: ["tok": TokenInfo(usable: true, modified: now)])
    }

    @Test func aTokenEstimateCountsAYearAndSaysEstimate() {
        let built = tokenBuild(tokenAccount(createdDaysAgo: 10))
        let r = row(built)
        #expect(r.loginExpiresSource == "estimate")
        let expected = now.addingTimeInterval(355 * 86_400)
        let at = r.loginExpiresAt
        #expect(abs((at ?? .distantPast).timeIntervalSince(expected)) < 2)
        #expect(r.warnings.isEmpty)
    }

    @Test func aTokenWarnsFourteenDaysBeforeItsYearEnds() {
        #expect(
            row(tokenBuild(tokenAccount(createdDaysAgo: 351))).warnings.map(\.code) == [
                "login_expiring"
            ])
        #expect(
            row(tokenBuild(tokenAccount(createdDaysAgo: 360))).warnings.map(\.code) == [
                "login_expiring"
            ])
        #expect(
            row(tokenBuild(tokenAccount(createdDaysAgo: 351.5))).warnings.map(\.code) == [
                "login_expiring"
            ])
        #expect(row(tokenBuild(tokenAccount(createdDaysAgo: 350))).warnings.isEmpty)
        #expect(row(tokenBuild(tokenAccount(createdDaysAgo: 100))).warnings.isEmpty)
    }

    @Test func aLoginAccountWarnsOnlyWithinFourteenDays() {
        var obs = StatusObservations()
        obs.auth["main"] = AuthObservation(
            error: nil, planTier: "max_20x", loginExpiresAt: now.addingTimeInterval(15 * 86_400),
            signedIn: true)
        let built = build([account()], readings: ["main": reading()], observations: obs)
        #expect(row(built).warnings.isEmpty)
    }

    @Test func theTokenExpiringEventIsWrittenOncePerExpiryDate() {
        let a = tokenAccount(createdDaysAgo: 355)
        let first = tokenBuild(a)
        #expect(first.events.filter { $0.type == "login_expiring" }.count == 1)
        let again = tokenBuild(a, previous: first.current)
        #expect(again.events.filter { $0.type == "login_expiring" }.isEmpty)
        // A replaced token moves the date; a new year then warns again once it is close.
        var renewed = a
        renewed.tokenCreatedAt = ISO8601DateFormatter().string(
            from: now.addingTimeInterval(-352 * 86_400))
        let moved = tokenBuild(renewed, previous: first.current)
        #expect(moved.events.filter { $0.type == "login_expiring" }.count == 1)
    }

    @Test func aRejectedTokenShowsLoginRejected() {
        var obs = StatusObservations()
        obs.probe["tok"] = ProbeObservation(
            error: Issue(.loginRejected, .error, "Login rejected."))
        let built = tokenBuild(tokenAccount(createdDaysAgo: 10), observations: obs)
        let r = row(built)
        #expect(r.state == "error")
        #expect(r.error?.code == "login_rejected")
        #expect(built.events.contains { $0.type == "error" })
    }

    // MARK: Documented edges

    @Test func aWeeklyResetInThePastGivesNoReserveDaysLeft() throws {
        var past = reading()
        past.windows[WindowName.sevenDay]?.resetsAt = now.addingTimeInterval(-2 * 86_400)
        let built = build([account(role: Role.main)], readings: ["main": past])
        #expect(row(built).reserve != nil)
        #expect(row(built).reserve?.daysLeft == nil)
    }

    @Test func aMainAccountIsJudgedOnTheSameReadingNextLaunchUses() throws {
        var past = reading(weekly: 90)
        past.windows[WindowName.sevenDay]?.resetsAt = now.addingTimeInterval(-1)
        var obs = StatusObservations()
        obs.auth["main"] = AuthObservation(
            error: nil, planTier: "max_20x", loginExpiresAt: now.addingTimeInterval(30 * 86_400),
            signedIn: true)
        let built = build([account(role: Role.main)], readings: ["main": past], observations: obs)
        #expect(built.document.next.all.label == "main")
        #expect(row(built).reserve?.launchAllowed == true)
        #expect(row(built).weekly.usedPercent == 90)
    }

    @Test func aReadingStampedInTheFutureGivesReadingsAgeZero() throws {
        var future = reading()
        future.readAt = now.addingTimeInterval(600)
        let built = build([account()], readings: ["main": future])
        #expect(row(built).readingsAge == 0)
    }
}

/// A rebuild whose shared end has passed waits for no lock, at the read and at the save of the
/// token records.
extension StatusBuilderTests {
    @Test func theRecordsLockReturnsAtTheReadWhenTheSharedEndHasPassed() throws {
        let t = try TestHome()
        try ConfigStore(context: t.context).save(Config(accounts: [account()]))
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let held = try #require(
            try writer.acquireLock(
                folders: Layout.locksFolders, name: StatusBuilder.recordsLockName, wait: 1))
        defer { held.release() }
        let started = Date()
        for _ in 0..<50 {
            #expect(try StatusBuilder.rebuild(context: t.context, now: now, lockWait: 0) == nil)
        }
        #expect(Date().timeIntervalSince(started) < 5)
    }

    @Test func theRecordsLockReturnsAtTheSaveWhenTheSharedEndHasPassed() throws {
        let t = try TestHome()
        try ConfigStore(context: t.context).save(Config(accounts: [account()]))
        let writer = NoFollowWriter(root: t.context.dataRoot)
        let started = Date()
        for _ in 0..<20 {
            var held: FileLock?
            defer { held?.release() }
            let built = try StatusBuilder.rebuilt(
                context: t.context, observations: StatusObservations(), now: now, lockWait: 0.2,
                afterRecordsRead: {
                    held = try? writer.acquireLock(
                        folders: Layout.locksFolders, name: StatusBuilder.recordsLockName, wait: 1)
                    Thread.sleep(forTimeInterval: 0.3)
                })
            #expect(held != nil)
            #expect(built?.savedState == false)
        }
        #expect(Date().timeIntervalSince(started) < 30)
    }

    /// The text a rebuild throws, or nil when it does not throw.
    private func refusal(_ context: ToolContext, wasSetUp: Bool) -> String? {
        do {
            _ = try StatusBuilder.rebuild(context: context, now: now, wasSetUp: wasSetUp)
            return nil
        } catch {
            return ToolError.text(of: error)
        }
    }

    @Test func aRebuildWhoseDataFolderIsGoneMakesNoLockAndNamesTheRemoval() throws {
        let t = try TestHome()
        try ConfigStore(context: t.context).save(Config(accounts: [account()]))
        try UninstallScene.take(t.context.dataRoot)
        #expect(refusal(t.context, wasSetUp: true) == Messages.setupRemoved)
        // With no folder at the start, it is setup that has not run.
        #expect(refusal(t.context, wasSetUp: false) == Messages.notSetUp)
        // A quiet rebuild has nothing to say, and its log line would make the folder.
        #expect(StatusBuilder.rebuildOutcome(context: t.context) == .failed)
        #expect(UninstallScene.holds(t.context.dataRoot))
    }
}
