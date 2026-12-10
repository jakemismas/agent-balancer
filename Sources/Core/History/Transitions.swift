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

/// The state of one account worked out from its reading and what was observed, and the rule that
/// turns a change of it into an event (docs/ARCHITECTURE.md sections 9 and 10.3).
enum Transitions {
    struct Input {
        var account: Account
        var reading: Reading?
        var entry: CurrentEntry
        var settings: SettingsMemory
        var duplicateOf: String?
        var possibleDuplicateOf: String? = nil
        var tokenUsable: Bool
        /// Why the token is not usable when that is more than a missing file, or nil.
        var tokenBlocked: String? = nil
        var tokenModified: Date?
        var config: Config
        var now: Date
        /// What the link manifest says about a folder account. Nil for every other kind.
        var folder: FolderFacts? = nil
        /// The `settings_changed` text when hooks are off, which takes the place of the others.
        var hooksOffText: String? = nil
    }

    struct Evaluation {
        var state: String
        var error: Issue?
        var warnings: [Issue]
        var limitedWindow: String?
        var limitedUntil: Date?
        var loginExpiresAt: Date?
        var loginExpiresSource: String?
        var signIn: SignInStatus?
    }

    static let tokenLifeDays = TokenKind.lifeDays

    /// How a row's errors rank: the row shows the first one it has. An end date that has passed
    /// shows `account_ended` over all of them.
    static let errorOrder: [StateCode] = [
        .loginRejected, .settingsChanged, .notLinked, .tokenMissing, .wrongAccount,
        .duplicateLogin, .planChanged, .checkFailed,
    ]

    /// A row's text, scrubbed and bounded. The bound holds the longest text the tool builds, a
    /// folder refusal at a 32-character label, so a fix is never cut; the menu cuts its own line.
    static func clean(_ text: String) -> String {
        Display.safe(Scrubber.scrubText(text), limit: 600)
    }

    /// Codes from a sign-in check or a probe that say the expected sign-in is gone, not
    /// confirmed, or another account's.
    static let signInDoubted: Set<String> = [
        StateCode.loginRejected.rawValue, StateCode.checkFailed.rawValue,
        StateCode.wrongAccount.rawValue,
    ]

    /// The plan tier the status row carries: the one the last sign-in check that placed the
    /// expected sign-in recorded, and none while a current check result says it is gone,
    /// unconfirmed or another account's. An ended row hides those codes, so the row's tier alone
    /// must already say it.
    static func shownTier(_ entry: CurrentEntry) -> String? {
        let doubted = [entry.authError, entry.probeError].contains {
            $0.map { signInDoubted.contains($0.code) } ?? false
        }
        return doubted ? nil : entry.planTier
    }

    /// The entry with this run's observations folded in. The state fields are not touched.
    /// `storedReadAt` is the time of the account's stored reading as this rebuild read it.
    /// `newToken` says `probe` is the first probe of a token the command saved, folded under the
    /// label's probe lock. `token` is the stamp of the label's token file as this rebuild read it,
    /// with whether the stored reading was made with that token.
    static func observed(
        _ previous: CurrentEntry?, account: Account, auth: AuthObservation?,
        probe: ProbeObservation?, duplicate: DuplicateCheck = .notRun, storedReadAt: Date? = nil,
        newToken: Bool = false, token: TokenSeen = TokenSeen(), now: Date
    ) -> CurrentEntry {
        var entry =
            previous
            ?? CurrentEntry(
                accountKey: account.accountKey, state: "ok", code: nil, since: now,
                endedByPlan: false)
        entry.accountKey = account.accountKey
        let digest = account.emailDigest
        // A check made for the email the account had before counts for nothing now.
        if let auth, (auth.emailDigest ?? digest) == digest {
            entry.authError = auth.error.map {
                IssueRecord(Issue($0.code, $0.severity, clean($0.text)))
            }
            // The tier is the evidence of the expected sign-in, so only a check that placed that
            // sign-in here, for the email the account has now, keeps it or feeds the plan and
            // expiry; another account's tier never stands for this one.
            let placed = auth.seen == .signedIn && (auth.emailDigest ?? digest) == digest
            entry.planTier = placed ? auth.planTier : nil
            if let seen = auth.seen {
                // A plan drop marked for another email says nothing about this one.
                if entry.emailDigest != digest { entry.endedByPlan = false }
                entry.signInCheck = seen.rawValue
                entry.emailDigest = auth.emailDigest ?? digest
            }
            if placed {
                entry.loginExpiresAt = auth.loginExpiresAt
                entry.signInEndsFirst = auth.signInEndsFirst
                // A check that saw only the old sign-in leaves a probe's rejection standing.
                if auth.newSignIn, entry.probeError?.code == StateCode.loginRejected.rawValue {
                    entry.probeError = nil
                }
                if account.endingSoon == true, let expected = account.expectedPlanTier,
                    auth.planTier != expected
                {
                    entry.endedByPlan = true
                }
            }
        }
        // Only a probe that works stores a reading, so a stored one newer than the latest the
        // status had seen ends a probe's rejection, whichever rebuild reads it first.
        if let storedReadAt, entry.probeError?.code == StateCode.loginRejected.rawValue,
            storedReadAt > (entry.lastReadingAt ?? .distantPast)
        {
            entry.probeError = nil
        }
        let standing = entry.probeError?.code == StateCode.loginRejected.rawValue
        if let probe {
            // A probe that fails for another reason says nothing new about the sign-in, and one
            // whose reading the status had already seen may be older than the rejection, so only
            // a probe that works with a newer reading ends a probe's rejection.
            // A stored reading read here decides above; one older than the probe's means doubt.
            // A new token's first probe is newer than every rejection, whatever the clock read.
            let stands =
                entry.probeError?.code == StateCode.loginRejected.rawValue
                && !(newToken && probe.worked(after: nil))
                && (storedReadAt != nil || !probe.worked(after: entry.lastReadingAt))
            if !stands {
                entry.probeError = probe.error.map {
                    IssueRecord(Issue($0.code, $0.severity, clean($0.text)))
                }
            }
            if probe.error?.code == .loginRejected {
                // Its probe came before this rebuild, so it was for this token or an earlier one.
                let found = TokenPaths.isStamp(probe.tokenStamp) ? probe.tokenStamp : token.stamp
                entry.rejectedTokenStamp =
                    standing
                    ? Self.joined(entry.rejectedTokenStamp, found, now: token.stamp) : found
            }
            if probe.error == nil && entry.authError?.code == StateCode.loginRejected.rawValue {
                entry.authError = nil
            }
        }
        // No stamp comes back, so a reading made with the token the label has now came from a
        // probe after every probe of an earlier token.
        if entry.probeError?.code == StateCode.loginRejected.rawValue,
            Self.endedByLaterToken(entry.rejectedTokenStamp, token: token)
        {
            entry.probeError = nil
        }
        if entry.probeError?.code != StateCode.loginRejected.rawValue {
            entry.rejectedTokenStamp = nil
        }
        // A check counts only for the email it was made for, so a changed email, by any means,
        // leaves no tier, expiry, `signed_in` or plan drop until a check of the new one.
        if entry.emailDigest != digest {
            entry.planTier = nil
            entry.loginExpiresAt = nil
            entry.signInEndsFirst = nil
            if entry.signInCheck == SignInSeen.signedIn.rawValue { entry.signInCheck = nil }
            entry.emailDigest = nil
            entry.endedByPlan = false
        }
        switch duplicate {
        case .notRun: break
        case .clear: entry.possibleDuplicateOf = nil
        case .sameAs(let other): entry.possibleDuplicateOf = other
        }
        if account.kind != Kind.token { entry.possibleDuplicateOf = nil }
        if account.endingSoon != true { entry.endedByPlan = false }
        return entry
    }

    /// What a rebuild read of a token account's token file: its stamp, nil when it could not be
    /// read, and whether the stored reading was made with that token (`Reading.tokenStamp`).
    struct TokenSeen: Equatable {
        var stamp: String? = nil
        var worked = false

        init(stamp: String? = nil, worked: Bool = false) {
            self.stamp = stamp
            self.worked = worked
        }

        init(stamp: String?, reading: Reading?) {
            self.stamp = stamp
            worked = stamp != nil && reading?.tokenStamp == stamp
        }
    }

    /// True when a rejection of the token stamped `rejected`, or of an earlier one, is over: the
    /// label now has another token, and a probe of it worked. An unknown stamp proves nothing.
    static func endedByLaterToken(_ rejected: String?, token: TokenSeen) -> Bool {
        guard token.worked, let now = token.stamp, TokenPaths.isStamp(rejected) else {
            return false
        }
        return rejected != now
    }

    /// The stamp of a standing rejection that another one joins: theirs when both were for the
    /// same token, else the stamp the label has now, since neither was for a later token.
    static func joined(_ standing: String?, _ found: String?, now: String?) -> String? {
        if let standing, standing == found { return standing }
        return now
    }

    static func evaluate(_ input: Input) -> Evaluation {
        let account = input.account
        let entry = input.entry
        let config = input.config
        let now = input.now
        let ending = account.endingSoon == true

        var errors: [Issue] = []
        func add(_ code: StateCode, _ text: String) {
            errors.append(Issue(code, .error, clean(text)))
        }
        for record in [entry.authError, entry.probeError].compactMap({ $0 }) {
            guard let code = StateCode(rawValue: record.code) else { continue }
            if code == .planChanged && ending { continue }
            if code == .loginRejected && ending {
                add(code, Messages.loginRejectedEnding)
            } else {
                add(code, record.text)
            }
        }
        let missingRecord = input.settings.issue == "missing"
        if account.kind == Kind.folder, let facts = input.folder {
            switch facts.verdict {
            case .notLinked: add(.notLinked, Messages.notLinked(account.label))
            case .broken, .olderTarget: add(.settingsChanged, Messages.linkBroken(account.label))
            case .unresolved(let name):
                add(.settingsChanged, Messages.unresolvedItem(account.label, name))
            case .refused(let text), .unchecked(let text): add(.checkFailed, text)
            case .ok:
                // A folder that shares the settings link is hit by a hook change like every other
                // account; one that shares none has no hooks to lose.
                if input.settings.issue != nil, facts.sharesSettings {
                    add(
                        .settingsChanged,
                        input.hooksOffText
                            ?? (missingRecord
                                ? Messages.hookRecordMissingAll : Messages.settingsChangedAll))
                }
            }
        } else if input.settings.issue != nil {
            add(
                .settingsChanged,
                input.hooksOffText
                    ?? (missingRecord ? Messages.hookRecordMissing : Messages.settingsChanged))
        }
        if account.kind == Kind.token && !input.tokenUsable {
            add(.tokenMissing, input.tokenBlocked ?? Messages.tokenMissing(account.label))
        }
        if let other = input.duplicateOf {
            add(
                .duplicateLogin,
                "Logged in as the same account as \(other). Log one folder into its own account.")
        }
        let order = errorOrder
        errors.sort {
            (order.firstIndex(of: $0.code) ?? order.count)
                < (order.firstIndex(of: $1.code) ?? order.count)
        }

        var warnings: [Issue] = []
        var expires: Date?
        var source: String?
        var tokenEnds: Date?
        if account.kind == Kind.token {
            if input.tokenUsable,
                let start = TokenKind.createdAt(account, fileModified: input.tokenModified)
            {
                expires = start.addingTimeInterval(tokenLifeDays * 86_400)
                tokenEnds = expires
                source = "estimate"
            }
        } else if let at = entry.loginExpiresAt {
            expires = at
            source = "auth"
        }
        // Claude Code reports a sign-in as ended in `auth status`, and a probe's rejection stands
        // for a sign-in the service refused.
        let ended = entry.authError?.code == StateCode.loginRejected.rawValue
        let rejected = entry.probeError?.code == StateCode.loginRejected.rawValue
        func signIn(_ ended: Bool, _ rejected: Bool) -> SignInStatus? {
            SignIn.status(
                kind: account.kind, label: account.label, tokenEnds: tokenEnds,
                textEnds: entry.signInEndsFirst, loginExpiresAt: entry.loginExpiresAt,
                ended: ended, rejected: rejected, now: now)
        }
        // The warning follows the dates only: an ended or rejected sign-in already shows its own
        // error on the row.
        if let byDate = signIn(false, false), let text = SignIn.warningText(byDate, now: now) {
            warnings.append(Issue(.loginExpiring, .warning, text))
        }

        let limitedAt = Double(config.picker.limitedAtPercent)
        var over: [(String, WindowReading)] = []
        if let w = input.reading?.sevenDay, w.usedPercent >= limitedAt {
            over.append(("weekly", w))
        }
        if let w = input.reading?.fiveHour, w.usedPercent >= limitedAt {
            over.append(("fiveHour", w))
        }
        let limit = over.max {
            ($0.1.resetsAt ?? .distantPast) < ($1.1.resetsAt ?? .distantPast)
        }

        if let fable = input.reading?.fable, fable.source == ReadingSource.probe,
            let used = fable.usedPercent, used >= limitedAt
        {
            warnings.append(
                Issue(
                    .fableLimited, .warning,
                    "Fable limited until \(Picker.shortTime(fable.resetsAt))."))
        }
        if account.kind == Kind.token, let other = input.possibleDuplicateOf {
            warnings.append(
                Issue(.possibleDuplicate, .warning, clean(TokenKind.duplicateText(other))))
        }
        if input.settings.carriesKey {
            warnings.append(Issue(.keyInSettings, .warning, Messages.keyInSettings))
        }
        if let read = input.reading?.readAt {
            let limitSeconds = Double(config.refresh.backgroundMinutes) * 120
            let age = now.timeIntervalSince(read)
            if age > limitSeconds {
                warnings.append(Issue(.stale, .warning, "Last read \(ageText(age)) ago."))
            }
        }

        var state = "ok"
        var error: Issue?
        if let end = Picker.endsAtEnd(account.endsAt), now >= end {
            state = "ended"
            error = Issue(.accountEnded, .error, "Account ended.")
        } else if let rejected = errors.first(where: { $0.code == .loginRejected }) {
            state = "error"
            error = rejected
        } else if entry.endedByPlan && ending {
            state = "ended"
            error = Issue(.accountEnded, .error, "Account ended.")
        } else if let first = errors.first {
            state = "error"
            error = first
        } else if limit != nil {
            state = "limited"
        }
        return Evaluation(
            state: state, error: error, warnings: warnings, limitedWindow: limit?.0,
            limitedUntil: limit?.1.resetsAt, loginExpiresAt: expires, loginExpiresSource: source,
            signIn: signIn(ended, rejected))
    }

    static func ageText(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 120 { return "\(max(1, minutes)) min" }
        let hours = minutes / 60
        return hours < 48 ? "\(hours) h" : "\(hours / 24) days"
    }

    /// The one event for an account whose state changed this rebuild, or nil.
    static func event(
        previous: CurrentEntry?, account: Account, evaluation e: Evaluation, now: Date
    ) -> EventDraft? {
        let before = previous?.state ?? "ok"
        let beforeCode = (before == "error" || before == "ended") ? previous?.code : nil
        let afterCode = e.error?.code.rawValue
        func draft(
            _ type: String, code: String? = nil, window: String? = nil, resetsAt: Date? = nil,
            text: String
        ) -> EventDraft {
            EventDraft(
                label: account.label, accountKey: account.accountKey, type: type, code: code,
                window: window, resetsAt: resetsAt, notBefore: previous?.lastReadingAt, text: text)
        }
        if let error = e.error {
            guard afterCode != beforeCode else { return nil }
            return draft(EventType.error, code: afterCode, text: error.text)
        }
        if let beforeCode {
            return draft(EventType.recovered, text: "Recovered from \(beforeCode).")
        }
        if e.state == "limited" && before != "limited" {
            return draft(
                EventType.limited, window: e.limitedWindow, resetsAt: e.limitedUntil,
                text: "Limited until \(Picker.shortTime(e.limitedUntil)).")
        }
        if e.state != "limited" && before == "limited" {
            return draft(
                EventType.limitCleared, window: previous?.limitedWindow,
                resetsAt: previous?.limitedUntil, text: "Limit cleared.")
        }
        return nil
    }
}
