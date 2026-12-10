import Foundation

/// The `login` kind: the login Claude Code already stores for the default folder.
public struct LoginKind: AccountKindHandler {
    public let kind = Kind.login

    public init() {}

    public func check(account: Account, runner: ClaudeRunner, now: Date) -> AccountCheck {
        switch AuthStatusReader.read(runner: runner) {
        case .failed(let issue):
            return AccountCheck(issues: [issue], emailDigest: account.emailDigest)
        case .status(let status):
            return Self.evaluate(status, account: account, now: now)
        }
    }

    /// Maps a reading to the codes of docs/ARCHITECTURE.md section 9 for a login account.
    public static func evaluate(_ status: AuthStatus, account: Account, now: Date) -> AccountCheck {
        // `refresh` records a check and probes a probe's rejection again; `doctor` records none.
        guard status.loggedIn else {
            return AccountCheck(
                issues: [
                    Issue(
                        .loginRejected, .error,
                        Messages.loginAccountRejected
                    )
                ], emailDigest: account.emailDigest)
        }
        var check = AccountCheck(
            planTier: status.planTier, loginExpiresAt: status.loginExpiresAt, signedIn: true,
            emailDigest: account.emailDigest, signInEndsFirst: status.signInEndsFirst)
        // A stored claude.ai sign-in reports its email, so an expected email is always compared:
        // a missing one fails like a different one.
        // An account with no recorded email cannot be told from another sign-in, so it fails.
        if account.email == nil {
            check.issues.append(Issue(.checkFailed, .error, Messages.emailNotRecorded))
        }
        if let expected = account.email {
            if let actual = status.email {
                if expected.lowercased() != actual.lowercased() {
                    check.issues.append(Issue(.wrongAccount, .error, Messages.wrongAccount))
                }
            } else {
                check.issues.append(Issue(.checkFailed, .error, Messages.signInEmailMissing))
            }
        }
        if let expected = account.expectedPlanTier, status.planTier != expected {
            let actual = status.planTier ?? "unknown"
            check.issues.append(
                Issue(
                    .planChanged, .error,
                    "Plan is \(Display.safe(actual, limit: 40)), expected \(Display.safe(expected, limit: 40))."
                ))
        }
        if let sign = SignIn.status(
            kind: account.kind, label: account.label, tokenEnds: nil,
            textEnds: status.signInEndsFirst, loginExpiresAt: status.loginExpiresAt,
            ended: false, rejected: false, now: now),
            let text = SignIn.warningText(sign, now: now)
        {
            check.issues.append(Issue(.loginExpiring, .warning, text))
        }
        return check
    }

    public static func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d"
        formatter.timeZone = LocalTime.zone
        return formatter.string(from: date)
    }
}
