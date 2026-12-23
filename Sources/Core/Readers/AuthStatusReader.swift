import Foundation

/// The fields of `claude auth status` the tool maps. Nothing else is kept.
public struct AuthStatus: Equatable, Sendable {
    public var loggedIn: Bool
    public var email: String?
    public var planTier: String?
    public var subscriptionType: String?
    public var loginExpiresAt: Date?
    /// The earlier end of the sign-in, from the "Sign-in ends: between" line of the text form;
    /// nil when that line is missing or does not parse. `loginExpiresAt` is the later end.
    public var signInEndsFirst: Date?
    public var configDirectory: String?

    public init(
        loggedIn: Bool, email: String? = nil, planTier: String? = nil,
        subscriptionType: String? = nil, loginExpiresAt: Date? = nil,
        signInEndsFirst: Date? = nil, configDirectory: String? = nil
    ) {
        self.signInEndsFirst = signInEndsFirst
        self.loggedIn = loggedIn
        self.email = email
        self.planTier = planTier
        self.subscriptionType = subscriptionType
        self.loginExpiresAt = loginExpiresAt
        self.configDirectory = configDirectory
    }
}

public enum AuthReadResult: Sendable {
    case status(AuthStatus)
    case failed(Issue)
}

public enum AuthStatusReader {
    /// Maps one `auth status` JSON document. Returns nil when the text is not a JSON object or
    /// carries no `loggedIn` flag.
    public static func parse(_ text: String) -> AuthStatus? {
        guard let data = text.data(using: .utf8),
            let object = try? BoundedJSON.object(data) as? [String: Any],
            let loggedIn = object["loggedIn"] as? Bool
        else { return nil }
        func string(_ key: String) -> String? {
            guard let s = object[key] as? String, !s.isEmpty else { return nil }
            return s
        }
        // A plan tier of another shape reads as unknown, like one that is not a string.
        return AuthStatus(
            loggedIn: loggedIn, email: string("email"),
            planTier: string("planTier").flatMap { isPlainTier($0) ? $0 : nil },
            subscriptionType: string("subscriptionType").map { Display.safe($0, limit: 64) },
            loginExpiresAt: date(object["loginExpiresAt"]),
            configDirectory: string("configDirectory"))
    }

    /// The shape a stored and printed plan tier has: 1 to 64 letters, digits, dots, underscores
    /// or hyphens, starting with a letter or digit.
    static func isPlainTier(_ tier: String) -> Bool {
        tier.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._-]{0,63}\z"#, options: .regularExpression) != nil
    }

    /// The calendar range a reported date must fall in. Anything else is unknown, so a huge or
    /// negative number never becomes a date.
    static let plausibleSeconds: ClosedRange<Double> = 946_684_800...7_258_118_400

    /// ISO 8601 text, or a number of seconds or milliseconds since 1970, between the years 2000
    /// and 2200. Anything else gives nil, as does a boolean or a number that is not finite.
    static func date(_ value: Any?) -> Date? {
        if let text = value as? String {
            guard let d = SnapshotDates.parse(text),
                plausibleSeconds.contains(d.timeIntervalSince1970)
            else { return nil }
            return d
        }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let raw = number.doubleValue
            guard raw.isFinite else { return nil }
            let seconds = raw > 100_000_000_000 ? raw / 1000 : raw
            guard plausibleSeconds.contains(seconds) else { return nil }
            return Date(timeIntervalSince1970: seconds)
        }
        return nil
    }

    /// Runs `claude auth status` for a folder (nil is the default folder). Exit 1 with JSON reads
    /// as logged out, not as a failed check.
    public static func read(
        runner: ClaudeRunner, configDir: URL? = nil, timeout: TimeInterval = 60,
        user: Env.UserRecord? = Env.userRecord()
    ) -> AuthReadResult {
        let output: RunOutput
        // A shared deadline can allow less than `timeout`; the text then names no number.
        let cut = ChildDeadline.allowed(timeout) < timeout
        do {
            output = try runner.run(
                arguments: EngineTable.ClaudeCommands.authStatusJSON, configDir: configDir,
                timeout: timeout)
        } catch let error as ToolError {
            return .failed(Issue(.checkFailed, .error, "Check failed: \(error.message)"))
        } catch {
            return .failed(Issue(.checkFailed, .error, "Check failed: claude could not run."))
        }
        if output.timedOut {
            let text =
                cut
                ? "Check failed: auth status was stopped at the command's time limit."
                : "Check failed: auth status timed out after \(Int(timeout)) s."
            return .failed(Issue(.checkFailed, .error, text))
        }
        guard var status = parse(output.stdout) else {
            return .failed(
                Issue(
                    .checkFailed, .error,
                    Messages.authStatusNotJSON(exit: output.status)))
        }
        if output.status != 0 { status.loggedIn = false }
        // Without a user name Claude Code calls a signed-in account signed out; do not guess one.
        if !status.loggedIn, user == nil, (runner.context.ambient["USER"] ?? "").isEmpty {
            return .failed(Issue(.checkFailed, .error, Messages.signedOutWithNoUserName))
        }
        if status.loggedIn, status.loginExpiresAt != nil {
            status.signInEndsFirst = readSignInEnds(
                runner: runner, configDir: configDir, timeout: timeout,
                loginExpiresAt: status.loginExpiresAt)
        }
        return .status(status)
    }

    /// Runs `claude auth status --text` in the same folder and returns the earlier sign-in end,
    /// or nil when the call fails or its line does not parse.
    static func readSignInEnds(
        runner: ClaudeRunner, configDir: URL?, timeout: TimeInterval, loginExpiresAt: Date?
    ) -> Date? {
        guard
            let output = try? runner.run(
                arguments: EngineTable.ClaudeCommands.authStatusText, configDir: configDir,
                timeout: timeout),
            !output.timedOut, output.status == 0
        else { return nil }
        return parseSignInEnds(output.stdout, loginExpiresAt: loginExpiresAt)
    }

    /// The first date of the one "Sign-in ends: between <date> and <date>" line, as 00:00 UTC of
    /// that day. Nil, never a guess, when the line is missing or repeated, when it has any other
    /// shape (one date, extra spaces, month names, reversed dates), when its dates are not real,
    /// or when it disagrees with the JSON end, which must be present and the later one.
    static func parseSignInEnds(_ text: String, loginExpiresAt: Date?) -> Date? {
        guard let latest = loginExpiresAt else { return nil }
        let prefix = "Sign-in ends:"
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map(String.init).filter { $0.hasPrefix(prefix) }
        guard lines.count == 1, let line = lines.first else { return nil }
        let day = "([0-9]{4}-[0-9]{2}-[0-9]{2})"
        let pattern = "\\ASign-in ends: between \(day) and \(day)(?: \\(([^()]*)\\))?\\z"
        guard let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(
                in: line, range: NSRange(line.startIndex..., in: line)),
            let first = Range(match.range(at: 1), in: line).flatMap({ utcDay(String(line[$0])) }),
            let second = Range(match.range(at: 2), in: line).flatMap({ utcDay(String(line[$0])) }),
            first <= second, second <= latest
        else { return nil }
        if let range = Range(match.range(at: 3), in: line) {
            guard let stated = date(String(line[range])),
                abs(stated.timeIntervalSince(latest)) < 1
            else { return nil }
        }
        return first
    }

    /// 00:00 UTC of a real calendar day written yyyy-MM-dd, within the plausible range.
    static func utcDay(_ text: String) -> Date? {
        guard let parts = CalendarDay.parts(text) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeFormat.utc
        guard
            let date = calendar.date(
                from: DateComponents(year: parts.year, month: parts.month, day: parts.day))
        else { return nil }
        guard plausibleSeconds.contains(date.timeIntervalSince1970) else { return nil }
        return date
    }
}
