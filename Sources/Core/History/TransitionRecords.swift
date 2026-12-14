import Foundation

/// A code and a scrubbed text, as kept in `state/current.json`.
public struct IssueRecord: Codable, Equatable, Sendable {
    public var code: String
    public var text: String

    init(_ issue: Issue) {
        code = issue.code.rawValue
        text = issue.text
    }
}

/// What the tool last saw of one account: its state, since when, and what it needs to tell a
/// change from a repeat. It holds labels, codes, times, scrubbed texts and a digest
/// (`emailDigest`), never an email.
public struct CurrentEntry: Codable, Equatable, Sendable {
    public var accountKey: String
    public var state: String
    public var code: String?
    public var since: Date
    public var limitedWindow: String?
    public var limitedSince: Date?
    public var limitedUntil: Date?
    public var lastReadingAt: Date?
    /// The last error from a sign-in check (`auth status`).
    public var authError: IssueRecord?
    /// The last error from a probe.
    public var probeError: IssueRecord?
    /// While a probe's `login_rejected` stands for a token account, the stamp of the token file
    /// (`TokenPaths.Facts.stamp`) the label had when the rejection was recorded, so the rejection
    /// is known to be of that token or an earlier one; nil when that is not known.
    public var rejectedTokenStamp: String?
    public var planTier: String?
    public var loginExpiresAt: Date?
    /// The earlier sign-in end the last placed check read from the text form, or nil.
    public var signInEndsFirst: Date?
    /// An account marked `endingSoon` whose plan tier dropped. It stays set until the mark is off
    /// or the account's email changes.
    public var endedByPlan: Bool
    /// The expiry date a `login_expiring` event was written for.
    public var expiringNotified: String?
    public var historyAt: Date?
    public var historySignature: String?
    /// The other label the last duplicate check of a token account matched, from the
    /// `afterProbe` hook. It stays until the account's next probe checks again.
    public var possibleDuplicateOf: String?
    /// What the last sign-in check that read a status saw (`SignInSeen`), or nil before one.
    public var signInCheck: String?
    /// `Account.emailDigest` of the account that check was made for. While the account's own
    /// digest differs, as after a change of its email, the check stands for nothing.
    public var emailDigest: String?
}

/// What a sign-in check (`auth status`) saw of an account's sign-in.
public enum SignInSeen: String, CaseIterable, Sendable {
    /// The expected account, signed in in the account's own folder (any account when none is
    /// expected).
    case signedIn = "signed_in"
    /// No account signed in.
    case signedOut = "signed_out"
    /// Another account, signed in in the account's own folder (`wrong_account`).
    case otherAccount = "other_account"
    /// An account signed in, but the check could not confirm it is in the account's own folder,
    /// or could not confirm it as the expected account because the sign-in reported no email.
    case notConfirmed = "not_confirmed"
}

/// What the default folder's settings showed the last time a command allowed to read them did.
public struct SettingsMemory: Codable, Equatable, Sendable {
    /// `missing` (no hook record), `changed` (a recorded hook is gone), or nil.
    public var issue: String?
    public var carriesKey: Bool
    /// What switches hooks off, when that is part of the issue.
    public var hooksOff: HooksOff?

    public init(issue: String? = nil, carriesKey: Bool = false, hooksOff: HooksOff? = nil) {
        self.issue = issue
        self.carriesKey = carriesKey
        self.hooksOff = hooksOff
    }
}

/// `state/current.json`.
public struct CurrentFile: Codable, Equatable, Sendable {
    public static let currentSchema = 1
    public var schemaVersion: Int = CurrentFile.currentSchema
    public var settings: SettingsMemory?
    /// By label.
    public var accounts: [String: CurrentEntry] = [:]
    public var prunedAt: Date?

    public init() {}

    static let stateNames: Set<String> = ["ok", "limited", "error", "ended"]
    static let windowNames: Set<String> = ["weekly", "fiveHour"]

    /// False when a label or a value that later reaches a terminal, an event or a status field is
    /// not one the tool could have written. Such a file is a damaged record.
    var isSound: Bool {
        for (label, entry) in accounts {
            guard ConfigValidator.isValidLabel(label), Self.stateNames.contains(entry.state),
                entry.code.map({ StateCode(rawValue: $0) != nil }) ?? true,
                entry.limitedWindow.map(Self.windowNames.contains) ?? true,
                entry.planTier.map(AuthStatusReader.isPlainTier) ?? true,
                entry.expiringNotified.map(ConfigValidator.isValidDate) ?? true,
                entry.possibleDuplicateOf.map(ConfigValidator.isValidLabel) ?? true,
                entry.signInCheck.map({ SignInSeen(rawValue: $0) != nil }) ?? true,
                entry.emailDigest.map(Self.isDigest) ?? true,
                [entry.authError, entry.probeError].allSatisfy({
                    $0.map { StateCode(rawValue: $0.code) != nil } ?? true
                })
            else { return false }
        }
        return true
    }

    /// Drops a stored hooks-off cause the settings read could not have given, since its names
    /// reach a terminal. The issue and the rest of the file stay, so the settings text shows.
    mutating func dropUnsoundCause() {
        if settings?.hooksOff?.isSound == false { settings?.hooksOff = nil }
    }

    /// 64 lowercase hex digits, the only digest shape the tool writes.
    static func isDigest(_ text: String) -> Bool {
        text.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil
    }
}

/// A sign-in check of one account (`auth status`), reduced to what the status needs.
public struct AuthObservation: Sendable {
    public var error: Issue?
    public var planTier: String?
    public var loginExpiresAt: Date?
    public var signInEndsFirst: Date?
    public var signedIn: Bool
    /// `Account.emailDigest` of the account the check was made for. Nil counts as made for the
    /// account the rebuild folds it into.
    public var emailDigest: String?
    /// True for the check `login` makes once it completed a new sign-in of the folder.
    public var newSignIn: Bool

    public init(
        error: Issue?, planTier: String?, loginExpiresAt: Date?, signedIn: Bool,
        emailDigest: String? = nil, newSignIn: Bool = false, signInEndsFirst: Date? = nil
    ) {
        self.signInEndsFirst = signInEndsFirst
        self.error = error
        self.planTier = planTier
        self.loginExpiresAt = loginExpiresAt
        self.signedIn = signedIn
        self.emailDigest = emailDigest
        self.newSignIn = newSignIn
    }

    public init(_ check: AccountCheck) {
        self.init(
            error: check.issues.first { $0.severity == .error }, planTier: check.planTier,
            loginExpiresAt: check.loginExpiresAt, signedIn: check.signedIn,
            emailDigest: check.emailDigest, signInEndsFirst: check.signInEndsFirst)
    }

    /// What the check saw of the sign-in, or nil when it read no status (it could not run, or
    /// its answer could not be read), which says nothing about the sign-in.
    public var seen: SignInSeen? {
        switch (signedIn, error?.code) {
        case (false, .loginRejected?): return .signedOut
        case (false, _): return nil
        case (true, .checkFailed?): return .notConfirmed
        case (true, .wrongAccount?): return .otherAccount
        case (true, _): return .signedIn
        }
    }
}

/// The result of a probe of one account. A nil error means the probe worked.
public struct ProbeObservation: Sendable {
    public var error: Issue?
    /// For a probe that worked, how new the reading it stored is. It is kept in memory only.
    public var readAt: ReadTime?
    /// `Account.accountKey` of the account the probe was made for. Nil counts as made for the
    /// account the rebuild folds it into.
    public var accountKey: String?
    /// The stamp of the token file the probe ran with (`AccountRefresh.tokenStamp`), or nil.
    public var tokenStamp: String?

    /// How new the reading of a probe that worked is.
    public enum ReadTime: Equatable, Sendable {
        /// The probe stored a reading of this time.
        case at(Date)
        /// A Fable probe stored a reading after the fresh one of this time it ran over; the
        /// refresh result does not carry the time of its own.
        case after(Date)
    }

    public init(
        error: Issue?, readAt: ReadTime? = nil, accountKey: String? = nil,
        tokenStamp: String? = nil
    ) {
        self.error = error
        self.readAt = readAt
        self.accountKey = accountKey
        self.tokenStamp = tokenStamp
    }

    /// True when the probe worked and its reading is newer than a stored reading of `seen`, or
    /// than none when `seen` is nil. A probe whose reading time is not known never is.
    func worked(after seen: Date?) -> Bool {
        guard error == nil, let readAt else { return false }
        guard let seen else { return true }
        switch readAt {
        case .at(let time): return time > seen
        // The Fable reading may share this time's second, so only a newer time shows it newer.
        case .after(let time): return time > seen
        }
    }
}

public struct SettingsObservation: Sendable {
    public var issue: String?
    public var carriesKey: Bool
    public var hooksOff: HooksOff?

    public init(issue: String?, carriesKey: Bool, hooksOff: HooksOff? = nil) {
        self.issue = issue
        self.carriesKey = carriesKey
        self.hooksOff = hooksOff
    }
}

/// What the command that triggers a rebuild saw this time. Anything it did not look at is carried
/// over from `state/current.json`.
public struct StatusObservations: Sendable {
    public var auth: [String: AuthObservation] = [:]
    public var probe: [String: ProbeObservation] = [:]
    public var settings: SettingsObservation?
    /// Labels whose token was replaced by the command that triggers this rebuild.
    public var tokenReplaced: Set<String> = []
    /// Labels whose stored reading the command deleted because the sign-in the label stands for
    /// changed. Their rebuild records no `limit_cleared`, as a removed account's records none.
    public var readingDropped: Set<String> = []
    /// Labels whose token the command saved and whose first probe of it the rebuild folds while
    /// the command still holds the label's probe lock.
    public var newToken: Set<String> = []
    /// What the duplicate check found for each token account a probe of this command read.
    public var duplicates: [String: DuplicateCheck] = [:]

    public init(
        auth: [String: AuthObservation] = [:], probe: [String: ProbeObservation] = [:],
        settings: SettingsObservation? = nil
    ) {
        self.auth = auth
        self.probe = probe
        self.settings = settings
    }

    /// The probes of a refresh, by label.
    public mutating func add(_ results: [AccountRefresh]) {
        for result in results {
            // Only a probe that ran says anything; a stored or fresh reading, or a probe that never
            // began, leaves it unobserved.
            let key = result.accountKey
            let stamp = result.tokenStamp
            switch result.status {
            case .failed(let issue):
                probe[result.label] = ProbeObservation(
                    error: issue, accountKey: key, tokenStamp: stamp)
            case .probed(let reading):
                probe[result.label] = ProbeObservation(
                    error: nil, readAt: .at(reading.readAt), accountKey: key, tokenStamp: stamp)
            case .fresh, .usedStored, .notStarted: break
            }
            // A Fable probe runs last, so its rejection, or its working where no plain probe ran,
            // is the account's last probe; any other Fable failure says nothing on the sign-in.
            if case .failed(let issue) = result.fable, issue.code == .loginRejected {
                probe[result.label] = ProbeObservation(
                    error: issue, accountKey: key, tokenStamp: stamp)
            } else if case .fresh(let reading) = result.status, result.fable == .probed {
                probe[result.label] = ProbeObservation(
                    error: nil, readAt: .after(reading.readAt), accountKey: key, tokenStamp: stamp)
            }
            if result.duplicate != .notRun { duplicates[result.label] = result.duplicate }
        }
    }

    /// The probe of `account`'s label, unless it was made for another account that held the
    /// label then, as after a rename or a remove and an add while the command ran.
    func probe(for account: Account) -> ProbeObservation? {
        guard let seen = probe[account.label] else { return nil }
        return (seen.accountKey ?? account.accountKey) == account.accountKey ? seen : nil
    }

    /// The duplicate check of `account`'s label, unless its probe was another account's.
    func duplicate(for account: Account) -> DuplicateCheck {
        guard let seen = probe[account.label],
            (seen.accountKey ?? account.accountKey) != account.accountKey
        else { return duplicates[account.label] ?? .notRun }
        return .notRun
    }
}
