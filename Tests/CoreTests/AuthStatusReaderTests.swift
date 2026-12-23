import Foundation
import Testing

@testable import Core

@Suite struct AuthStatusReaderTests {
    func fixture(_ name: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Fixtures/auth/\(name).json"), encoding: .utf8)
    }

    let account = Account(
        label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
        expectedPlanTier: "max_20x")

    @Test func mapsEveryField() throws {
        let status = try #require(AuthStatusReader.parse(try fixture("logged_in")))
        #expect(status.loggedIn)
        #expect(status.email == "main@example.com")
        #expect(status.planTier == "max_20x")
        #expect(status.subscriptionType == "max")
        #expect(status.loginExpiresAt != nil)
        #expect(status.configDirectory == "/home/example/.claude")
    }

    @Test func fixturesKeepOnlyMappedFields() throws {
        let mapped: Set<String> = [
            "loggedIn", "email", "planTier", "subscriptionType", "loginExpiresAt",
            "configDirectory",
        ]
        for name in ["logged_in", "logged_out", "wrong_account", "plan_changed"] {
            let object = try #require(
                try JSONSerialization.jsonObject(with: Data(try fixture(name).utf8))
                    as? [String: Any])
            #expect(Set(object.keys).isSubset(of: mapped), "\(name)")
        }
    }

    @Test func notJSONGivesNil() {
        #expect(AuthStatusReader.parse("not json") == nil)
        #expect(AuthStatusReader.parse("[1,2]") == nil)
        #expect(AuthStatusReader.parse("{\"email\":\"a@example.com\"}") == nil)
    }

    @Test func parsesEpochMilliseconds() {
        let status = AuthStatusReader.parse("{\"loggedIn\":true,\"loginExpiresAt\":4102444800000}")
        #expect(status?.loginExpiresAt == Date(timeIntervalSince1970: 4_102_444_800))
    }

    @Test func aDateOutsideTheYears2000To2200IsUnknown() {
        for bad in ["1e300", "-1e300", "1e999", "-5", "0", "99999999999", "1e20", "true", "false"] {
            let text = "{\"loggedIn\":true,\"loginExpiresAt\":\(bad)}"
            #expect(AuthStatusReader.parse(text)?.loginExpiresAt == nil, Comment(rawValue: bad))
        }
        for bad in ["9999-12-31T00:00:00Z", "1900-01-01T00:00:00Z", "soon"] {
            let text = "{\"loggedIn\":true,\"loginExpiresAt\":\"\(bad)\"}"
            #expect(AuthStatusReader.parse(text)?.loginExpiresAt == nil, Comment(rawValue: bad))
        }
    }

    @Test func theEdgesOfTheDateRangeAreAccepted() {
        #expect(AuthStatusReader.date(946_684_800 as NSNumber) != nil)
        #expect(AuthStatusReader.date(946_684_799 as NSNumber) == nil)
        #expect(AuthStatusReader.date(7_258_118_400 as NSNumber) != nil)
        #expect(AuthStatusReader.date(7_258_118_401 as NSNumber) == nil)
        #expect(AuthStatusReader.date(Double.nan as NSNumber) == nil)
        #expect(AuthStatusReader.date(Double.infinity as NSNumber) == nil)
    }

    func read(_ t: TestHome) -> AuthReadResult { AuthStatusReader.read(runner: t.runner) }

    @Test func loggedInReads() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_in")
        guard case .status(let s) = read(t) else {
            Issue.record("expected status")
            return
        }
        #expect(s.loggedIn && s.planTier == "max_20x")
        let check = LoginKind.evaluate(s, account: account, now: Date())
        #expect(check.issues.isEmpty && check.signedIn)
    }

    @Test func exitOneWithJSONIsLoggedOutNotCheckFailed() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_out", exit: 1)
        guard case .status(let s) = read(t) else {
            Issue.record("expected status")
            return
        }
        #expect(!s.loggedIn)
        let check = LoginKind.evaluate(s, account: account, now: Date())
        #expect(check.issues.map(\.code) == [.loginRejected])
    }

    /// Nothing of either stream is kept: the text has fixed words and the command that shows the
    /// program's own message.
    @Test func outputThatIsNotJSONKeepsNoWordOfEitherStreamAndNamesTheCommand() throws {
        let t = try TestHome()
        try t.installFake()
        let secret = Canaries.apiKey()
        let said = "org 3f2a9c1e-77b4 Zeta" + "TierNine person@example.com \(secret)"
        try t.fake("auth.json", said + "\n")
        try t.fake("auth.exit", "1")
        try t.fake("stderr.txt", "dyld: Library not loaded \(said)\nsecond line\n")
        guard case .failed(let issue) = read(t) else {
            Issue.record("expected a failed check")
            return
        }
        #expect(
            issue.text.hasPrefix("Check failed: auth status gave output that is not JSON (exit 1).")
        )
        for word in ["dyld", "second line", "ZetaTierNine", "3f2a9c1e", "person@", secret] {
            #expect(
                !issue.text.contains(word), "the text holds \(word == secret ? "a token" : word)")
        }
        #expect(issue.text.contains("`claude auth status`"))
        #expect(issue.text.contains("`claude --version`"))
        #expect(issue.text.contains("`claude update`"))
    }

    /// With nothing on standard error the text is the same and adds the next step.
    @Test func outputThatIsNotJSONWithNoErrorLineStillNamesTheNextStep() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fake("auth.json", "this is not a status\n")
        try t.fake("auth.exit", "0")
        guard case .failed(let issue) = read(t) else {
            Issue.record("expected a failed check")
            return
        }
        let start = "Check failed: auth status gave output that is not JSON (exit 0)."
        #expect(issue.text.hasPrefix(start))
        #expect(issue.text.contains("`claude --version`"))
    }

    @Test func signedOutWithNoUserRecordAndNoUserIsACheckFailureThatNamesUser() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_out", exit: 1)
        let bare = ToolContext(
            home: t.home, ambient: t.context.ambient.filter { $0.key != "USER" })
        let runner = ClaudeRunner(context: bare)
        guard case .failed(let issue) = AuthStatusReader.read(runner: runner, user: nil) else {
            Issue.record("expected a failed check")
            return
        }
        #expect(issue.code == .checkFailed)
        #expect(issue.text.contains("USER"))
        // A record, or USER in the context, keeps the signed-out answer.
        let record = Env.UserRecord(name: "pat", home: "/Users/pat")
        guard case .status(let withRecord) = AuthStatusReader.read(runner: runner, user: record)
        else {
            Issue.record("expected status with a record")
            return
        }
        #expect(!withRecord.loggedIn)
        let named = ToolContext(
            home: t.home, ambient: t.context.ambient.merging(["USER": "pat"]) { $1 })
        guard
            case .status(let withUser) = AuthStatusReader.read(
                runner: ClaudeRunner(context: named), user: nil)
        else {
            Issue.record("expected status with USER")
            return
        }
        #expect(!withUser.loggedIn)
    }

    @Test func wrongAccountAndPlanChanged() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "wrong_account")
        guard case .status(let a) = read(t) else {
            Issue.record("expected status")
            return
        }
        #expect(
            LoginKind.evaluate(a, account: account, now: Date()).issues.map(\.code) == [
                .wrongAccount
            ])
        try t.fakeFixture(auth: "plan_changed")
        guard case .status(let b) = read(t) else {
            Issue.record("expected status")
            return
        }
        let issues = LoginKind.evaluate(b, account: account, now: Date()).issues
        #expect(issues.map(\.code) == [.planChanged])
        let text = issues.first?.text ?? ""
        #expect(text.hasPrefix("Plan differs from the expected tier. "))
        #expect(text.contains("`agent-balancer config set <label> plan <plan>`"))
        #expect(!text.contains("max_5x") && !text.contains("max_20x"), "the issue names a plan")
    }

    /// The text names the accept command only where that command would take the plan.
    @Test func aPlanNobodyCanAcceptNamesNoAcceptCommand() {
        func text(plan: String?, ending: Bool) -> String? {
            var checked = account
            checked.endingSoon = ending ? true : nil
            let status = AuthStatus(loggedIn: true, email: "main@example.com", planTier: plan)
            let issues = LoginKind.evaluate(status, account: checked, now: Date()).issues
            #expect(issues.map(\.code) == [.planChanged])
            return issues.first?.text
        }
        #expect(
            text(plan: nil, ending: false)
                == "Plan differs from the expected tier. The last check read no plan. If the account still has its plan, run in your own terminal, outside a chat: `agent-balancer config set <label> plan none`."
        )
        for plan in ["max_5x", nil] {
            #expect(text(plan: plan, ending: true) == "Plan differs from the expected tier.")
        }
    }

    @Test func loginExpiringWithinFourteenDays() {
        let now = Date()
        let soon = AuthStatus(
            loggedIn: true, email: "main@example.com", planTier: "max_20x",
            loginExpiresAt: now.addingTimeInterval(6 * 86_400))
        let later = AuthStatus(
            loggedIn: true, email: "main@example.com", planTier: "max_20x",
            loginExpiresAt: now.addingTimeInterval(15 * 86_400))
        let a = LoginKind.evaluate(soon, account: account, now: now)
        #expect(a.issues.map(\.code) == [.loginExpiring])
        #expect(a.issues.first?.severity == .warning)
        #expect(LoginKind.evaluate(later, account: account, now: now).issues.isEmpty)
    }

    @Test func timeoutIsCheckFailed() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_in")
        try t.fake("delay", "10")
        guard case .failed(let issue) = AuthStatusReader.read(runner: t.runner, timeout: 1) else {
            Issue.record("expected a failure")
            return
        }
        #expect(issue.code == .checkFailed)
    }

    @Test func aTimeoutNamesItsSecondsWhenNothingCutTheWait() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_in")
        try t.fake("delay", "10")
        guard case .failed(let issue) = AuthStatusReader.read(runner: t.runner, timeout: 1) else {
            Issue.record("expected a failure")
            return
        }
        #expect(issue.text == "Check failed: auth status timed out after 1 s.")
    }

    @Test func aTimeoutCutByASharedDeadlineNamesNoFalseNumber() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_in")
        try t.fake("delay", "10")
        let result = ChildDeadline.within(until: Date().addingTimeInterval(0.5)) {
            AuthStatusReader.read(runner: t.runner, timeout: 60)
        }
        guard case .failed(let issue) = result else {
            Issue.record("expected a failure")
            return
        }
        #expect(issue.text == "Check failed: auth status was stopped at the command's time limit.")
        #expect(!issue.text.contains("60"))
    }

    @Test func missingBinaryIsCheckFailed() throws {
        let t = try TestHome()
        let runner = ClaudeRunner(context: t.context, candidates: [t.fakePath])
        guard case .failed(let issue) = AuthStatusReader.read(runner: runner) else {
            Issue.record("expected a failure")
            return
        }
        #expect(issue.code == .checkFailed)
    }

    @Test func nonJSONOutputIsCheckFailed() throws {
        let t = try TestHome()
        try t.installFake()
        try t.fake("auth.json", "Welcome to the thing\n")
        guard case .failed(let issue) = read(t) else {
            Issue.record("expected a failure")
            return
        }
        #expect(issue.code == .checkFailed)
    }

    @Test func extraFieldsAreDropped() throws {
        let canary = Canaries.oauth()
        let status = AuthStatusReader.parse(
            "{\"loggedIn\":true,\"orgName\":\"\(canary)\",\"extra\":\"\(canary)\"}")
        #expect(!String(describing: status).contains(canary))
    }

    // MARK: Accepting a changed plan

    /// What the last checks of `account` recorded.
    func entry(
        _ account: Account, plan: String?, auth: StateCode? = nil, probe: StateCode? = nil
    ) -> CurrentEntry {
        func record(_ code: StateCode?) -> IssueRecord? {
            code.map { IssueRecord(Issue($0, .error, "text")) }
        }
        var entry = CurrentEntry(
            accountKey: account.accountKey, state: "error", code: nil,
            since: Date(timeIntervalSince1970: 0), endedByPlan: false)
        entry.authError = record(auth)
        entry.probeError = record(probe)
        entry.planTier = plan
        entry.emailDigest = account.emailDigest
        return entry
    }

    func refusal(_ shown: String, _ account: Account, _ seen: CurrentEntry?) -> String? {
        do {
            try PlanChange.requireSeen(shown, for: account, in: seen)
            return nil
        } catch {
            return ToolError.text(of: error)
        }
    }

    @Test func theSeenPlanIsAcceptedForALoginAndAFolderAccount() {
        for kind in Kind.signInChecked {
            var changed = account
            changed.kind = kind
            // A failed probe says nothing about the plan the sign-in check saw.
            for probe in [nil, StateCode.checkFailed] {
                let seen = entry(changed, plan: "max_5x", auth: .planChanged, probe: probe)
                #expect(refusal("max_5x", changed, seen) == nil, "\(kind)")
                #expect(PlanChange.seen(for: changed, in: seen) == "max_5x", "\(kind)")
            }
        }
    }

    @Test func aPlanNobodySawOrNobodyWasShownIsRefused() {
        let seen = entry(account, plan: "max_5x", auth: .planChanged)
        // The plan the person was shown is not the one the check saw last.
        #expect(refusal("pro", account, seen)?.contains("saw another plan") == true)
        #expect(refusal("MAX_5X", account, seen)?.contains("saw another plan") == true)
        // The seen plan went back to the recorded one, whatever the person was shown.
        let back = entry(account, plan: "max_20x")
        for shown in ["max_20x", "max_5x"] {
            #expect(refusal(shown, account, back)?.contains("has not changed") == true)
        }
        #expect(PlanChange.seen(for: account, in: back) == nil)
        for none in [nil, entry(account, plan: nil, auth: .planChanged)] {
            #expect(refusal("max_5x", account, none)?.contains("gave no plan") == true)
        }
        var moved = account
        moved.email = "other@example.com"
        #expect(refusal("max_5x", moved, seen)?.contains("gave no plan") == true)
    }

    func notReadRefusal(_ account: Account, _ seen: CurrentEntry?) -> String? {
        do {
            try PlanChange.requireNotRead(for: account, in: seen)
            return nil
        } catch {
            return ToolError.text(of: error)
        }
    }

    /// A missing plan alone is not enough: a check that timed out leaves none either.
    @Test func aPlanIsForgottenOnlyAfterAPlanChangeThatReadNone() {
        #expect(notReadRefusal(account, entry(account, plan: nil, auth: .planChanged)) == nil)
        #expect(notReadRefusal(account, entry(account, plan: nil, probe: .planChanged)) == nil)
        #expect(
            notReadRefusal(account, entry(account, plan: nil))?.contains("did not find") == true)
        #expect(
            notReadRefusal(account, entry(account, plan: nil, auth: .checkFailed))?
                .contains("did not find") == true)
        #expect(notReadRefusal(account, nil)?.contains("did not find") == true)
        #expect(
            notReadRefusal(account, entry(account, plan: "max_5x", auth: .planChanged))?
                .contains("read a plan") == true)
        #expect(
            notReadRefusal(account, entry(account, plan: nil, auth: .wrongAccount))?
                .contains("another account") == true)
        var ending = account
        ending.endingSoon = true
        #expect(
            notReadRefusal(ending, entry(ending, plan: nil, auth: .planChanged))?
                .contains("ending soon") == true)
        var none = account
        none.expectedPlanTier = nil
        #expect(
            notReadRefusal(none, entry(none, plan: nil, auth: .planChanged))?
                .contains("No plan is recorded") == true)
    }

    @Test func aSignInOfAnotherEmailOrARejectedOneIsRefused() {
        let cases: [(StateCode, String)] = [
            (.wrongAccount, "found another account signed in"),
            (.loginRejected, "was rejected at its last check"),
        ]
        for (code, text) in cases {
            for seen in [
                entry(account, plan: nil, auth: code),
                entry(account, plan: "max_5x", auth: .planChanged, probe: code),
            ] {
                #expect(refusal("max_5x", account, seen)?.contains(text) == true, "\(code)")
                #expect(PlanChange.seen(for: account, in: seen) == nil, "\(code)")
            }
        }
    }

    @Test func anAccountWithNoPlanToCompareIsRefused() {
        var token = account
        token.kind = Kind.token
        #expect(refusal("max_5x", token, nil)?.contains("is a token account") == true)
        var codex = account
        codex.engine = Engine.codex
        #expect(
            refusal("max_5x", codex, nil) == "plan applies only to Claude Code accounts.")
        var unset = account
        unset.expectedPlanTier = nil
        #expect(
            refusal("max_5x", unset, entry(unset, plan: "max_5x"))?.contains("No plan is recorded")
                == true)
        var ending = account
        ending.endingSoon = true
        #expect(
            refusal("max_5x", ending, entry(ending, plan: "max_5x"))?.contains(
                "`agent-balancer config set main ending-soon false`") == true)
    }

    /// The window shows the first 240 characters of a refusal, and no refusal names a plan or an
    /// email.
    @Test func aRefusalFitsTheWindowAndNamesNoPlanAndNoEmail() {
        var long = account
        long.label = String(repeating: "a", count: 32)
        long.email = "long@example.com"
        var ending = long
        ending.endingSoon = true
        var token = long
        token.kind = Kind.token
        var unset = long
        unset.expectedPlanTier = nil
        let texts = [
            refusal("pro", long, entry(long, plan: "max_5x")),
            refusal("max_5x", long, entry(long, plan: "max_20x")),
            refusal("max_5x", long, entry(long, plan: nil)),
            refusal("max_5x", long, entry(long, plan: nil, auth: .wrongAccount)),
            refusal("max_5x", long, entry(long, plan: nil, auth: .loginRejected)),
            refusal("max_5x", ending, nil), refusal("max_5x", token, nil),
            refusal("max_5x", unset, nil),
        ]
        for text in texts {
            let line = "Error: " + (text ?? "")
            #expect(text != nil && Display.firstLine(line) == line, "\(line)")
            for name in ["max_5x", "max_20x", "pro ", "@"] {
                #expect(!line.contains(name), "\(line)")
            }
        }
    }
}
