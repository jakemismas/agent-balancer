import Foundation

/// How near a sign-in's end is, as the status shows it.
public enum SignInLevel: String, CaseIterable, Sendable {
    case ok
    case notice
    case warning
    case error
}

/// Where an account's earliest sign-in end came from.
public enum SignInEndsSource: String, Sendable {
    /// The first date of the "Sign-in ends: between" line of `claude auth status --text`.
    case authText = "auth-text"
    /// `loginExpiresAt` of `claude auth status --json`, when the text line gave nothing.
    case authJSON = "auth-json"
    /// A token's creation plus its one-year life.
    case tokenEstimate = "token-estimate"
}

/// The per-row `signIn` object of the status.
public struct SignInStatus: Encodable, Equatable, Sendable {
    /// Nil only for a rejected or signed-out sign-in with no end known.
    public var endsAt: Date?
    public var latestEndsAt: Date?
    /// Nil exactly when `endsAt` is nil.
    public var endsSource: String?
    public var level: String
    public var command: String?
    /// The end the last notice was given for (`state/signin-notices.json`), or nil for none.
    public var notifiedEndsAt: Date? = nil

    private enum CodingKeys: String, CodingKey {
        case endsAt, latestEndsAt, endsSource, level, command, notifiedEndsAt
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeNullable(endsAt, forKey: .endsAt)
        try c.encodeNullable(latestEndsAt, forKey: .latestEndsAt)
        try c.encodeNullable(endsSource, forKey: .endsSource)
        try c.encode(level, forKey: .level)
        try c.encodeNullable(command, forKey: .command)
        try c.encodeNullable(notifiedEndsAt, forKey: .notifiedEndsAt)
    }
}

/// The one rule for how near a sign-in end is, for login, folder and token accounts.
public enum SignIn {
    /// Days before the earliest end that a notice starts.
    public static let noticeDays = 14.0
    /// Days before the earliest end that a warning starts.
    public static let warningDays = 3.0

    /// An error once `now` reaches the latest end (the earliest when there is no later one), or
    /// when Claude Code reports the sign-in ended or rejected; else a warning from 3 days before
    /// the earliest end, a notice from 14 days before, and ok before that.
    public static func level(
        earliest: Date, latest: Date?, ended: Bool, rejected: Bool, now: Date
    ) -> SignInLevel {
        if ended || rejected || now >= (latest ?? earliest) { return .error }
        let remaining = earliest.timeIntervalSince(now)
        if remaining <= warningDays * 86_400 { return .warning }
        if remaining <= noticeDays * 86_400 { return .notice }
        return .ok
    }

    /// The command that signs the account in again. A login account is the default folder's own
    /// sign-in, which `agent-balancer login` refuses, so it uses Claude Code's own command; a
    /// folder account and a token account sign in through `agent-balancer login`.
    public static func command(kind: String, label: String) -> String {
        kind == Kind.login ? "claude auth login" : "agent-balancer login \(label)"
    }

    /// The `signIn` object for one account, or nil when no end is known and the sign-in is not
    /// ended or rejected. A rejected or signed-out sign-in with no end is an error with its
    /// command and no dates. A token account passes
    /// `tokenEnds`; the others pass the two ends `claude auth status` gave.
    public static func status(
        kind: String, label: String, tokenEnds: Date?, textEnds: Date?, loginExpiresAt: Date?,
        ended: Bool, rejected: Bool, now: Date
    ) -> SignInStatus? {
        let earliest: Date
        var latest: Date?
        let source: SignInEndsSource
        if kind == Kind.token, let tokenEnds {
            earliest = tokenEnds
            source = .tokenEstimate
        } else if kind != Kind.token, let textEnds, loginExpiresAt != nil {
            earliest = textEnds
            latest = loginExpiresAt
            source = .authText
        } else if kind != Kind.token, let loginExpiresAt {
            earliest = loginExpiresAt
            source = .authJSON
        } else if ended || rejected {
            return SignInStatus(
                endsAt: nil, latestEndsAt: nil, endsSource: nil, level: SignInLevel.error.rawValue,
                command: command(kind: kind, label: label))
        } else {
            return nil
        }
        let level = level(
            earliest: earliest, latest: latest, ended: ended, rejected: rejected, now: now)
        return SignInStatus(
            endsAt: earliest, latestEndsAt: latest, endsSource: source.rawValue,
            level: level.rawValue, command: level == .ok ? nil : command(kind: kind, label: label))
    }

    /// The zone a sign-in's first end is shown in. The date of Claude Code's text line is a day,
    /// stored as 00:00 UTC, so it reads as that day everywhere; any other end is an instant.
    public static func firstEndZone(_ source: String?) -> TimeZone {
        source == SignInEndsSource.authText.rawValue ? TimeFormat.utc : LocalTime.zone
    }

    /// The day of a sign-in's first end, such as "Jan 16".
    static func firstEndDay(_ end: Date, source: String?) -> String {
        TimeFormat.string(end, "MMM d", in: firstEndZone(source))
    }

    /// The text of a row's `login_expiring` warning, or nil at level ok.
    public static func warningText(_ status: SignInStatus, now: Date) -> String? {
        switch SignInLevel(rawValue: status.level) ?? .ok {
        case .ok: return nil
        case .notice, .warning:
            guard let ends = status.endsAt else { return nil }
            return "Login expires \(firstEndDay(ends, source: status.endsSource))."
        case .error:
            guard let end = status.latestEndsAt ?? status.endsAt else { return nil }
            return now >= end ? "Login ended \(LoginKind.shortDate(end))." : "Login ended."
        }
    }
}
