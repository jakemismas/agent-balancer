import Foundation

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
        /// The `settings_changed` text when hooks are off or the file cannot be read, which takes the
        /// place of the others.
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

    /// The hooks-off text, bounded and not scrubbed: it names only sound names of capitals, digits
    /// and underscores, which the scrubber would hide when a long one looks like a token.
    static func cleanHooksOff(_ text: String) -> String {
        Display.safe(text, limit: 1200)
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

    /// How far ahead of now a stored time may be before it counts as none.
    static let clockSlack: TimeInterval = 60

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
        var auth = auth
        var probe = probe
        var entry =
            previous
            ?? CurrentEntry(
                accountKey: account.accountKey, state: "ok", code: nil, since: now,
                endedByPlan: false)
        entry.accountKey = account.accountKey
        let digest = account.emailDigest
        // A time ahead of now is a clock set back, and says nothing about what is older.
        if let last = entry.authCheckedAt, last > now.addingTimeInterval(Self.clockSlack) {
            entry.authCheckedAt = nil
        }
        for stored in [\CurrentEntry.probeErrorAt, \CurrentEntry.newSignInAt] {
            if let at = entry[keyPath: stored], at > now.addingTimeInterval(Self.clockSlack) {
                entry[keyPath: stored] = nil
            }
        }
        // A check that began before one already folded in is older news, as when a pick writes
        // its check after the sign-in that came while its probes ran.
        if let at = auth?.checkedAt, let last = entry.authCheckedAt, at < last {
            // What an older check of a new sign-in saw still ends a rejection older than it.
            if let old = auth, old.newSignIn, old.seen == .signedIn,
                (old.emailDigest ?? digest) == digest,
                entry.probeError?.code == StateCode.loginRejected.rawValue,
                (entry.probeErrorAt ?? .distantPast) <= at
            {
                entry.probeError = nil
                entry.newSignInAt = max(entry.newSignInAt ?? at, at)
            }
            auth = nil
        }
        // A failed probe that began before the reading stored since says nothing new, but a rejection
        // keeps its own rule. A stored time ahead of now is a clock set back, so it proves nothing.
        if let failed = probe?.failedAt, let error = probe?.error, error.code != .loginRejected,
            let stored = storedReadAt, stored > failed,
            stored <= now.addingTimeInterval(Self.clockSlack)
        {
            probe = nil
        }
        // A check made for the email the account had before counts for nothing now.
        if let auth, (auth.emailDigest ?? digest) == digest {
            if let at = auth.checkedAt { entry.authCheckedAt = at }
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
                // A probe that began after the check saw what the check could not, so it stays.
                let probeIsNewer =
                    entry.probeErrorAt.map { at in auth.checkedAt.map { at > $0 } ?? false }
                    ?? false
                // A check that saw only the old sign-in leaves a probe's rejection standing.
                if auth.newSignIn, entry.probeError?.code == StateCode.loginRejected.rawValue,
                    !probeIsNewer
                {
                    entry.probeError = nil
                }
                if auth.newSignIn, let at = auth.checkedAt { entry.newSignInAt = at }
                // A check that finds the expected account in its folder says the opposite of a
                // probe's `wrong_account`, and it counts only for the email it was made for.
                if entry.probeError?.code == StateCode.wrongAccount.rawValue, !probeIsNewer {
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
        // A probe that began before the check that placed the expected account, or before a new
        // sign-in, saw what is gone, and a late write must not bring it back.
        if let failed = probe?.failedAt, let error = probe?.error {
            let placedLater =
                entry.signInCheck == SignInSeen.signedIn.rawValue
                && (entry.authCheckedAt.map { failed < $0 } ?? false)
            if error.code == .wrongAccount && placedLater
                || error.code == .loginRejected && (entry.newSignInAt.map { failed < $0 } ?? false)
            {
                probe = nil
            }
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
                entry.probeErrorAt = probe.error == nil ? nil : probe.failedAt
            } else if probe.error?.code == .loginRejected, let at = probe.failedAt,
                at > (entry.probeErrorAt ?? .distantPast)
            {
                // The rejection that stands is the newer probe's, so a check is judged by its time.
                entry.probeErrorAt = at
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
        if entry.probeError == nil { entry.probeErrorAt = nil }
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
        func add(_ code: StateCode, _ text: String, hooksOff: Bool = false) {
            errors.append(Issue(code, .error, hooksOff ? cleanHooksOff(text) : clean(text)))
        }
        for record in [entry.authError, entry.probeError].compactMap({ $0 }) {
            guard let code = StateCode(rawValue: record.code) else { continue }
            if code == .planChanged {
                // A check that began before a person accepted the plan stores its error late.
                // With no plan recorded there is nothing to differ from.
                let accepted =
                    account.expectedPlanTier == nil || account.expectedPlanTier == entry.planTier
                if !ending && !accepted {
                    add(code, PlanChange.text(seen: entry.planTier, for: account))
                }
            } else if code == .loginRejected && ending {
                add(code, Messages.loginRejectedEnding)
            } else {
                add(code, record.text)
            }
        }
        let missingRecord = input.settings.issue == "missing"
        if account.kind == Kind.folder, let facts = input.folder {
            switch facts.verdict {
            case .notLinked: add(.notLinked, Messages.notLinked(account.label))
            case .broken, .olderTarget:
                // A repair cannot fix a settings file that cannot be seen, so its own text stands.
                let unseen = HookRecord.isPathProblem(kind: input.settings.issue)
                if unseen, facts.sharesSettings, let text = input.hooksOffText {
                    add(.settingsChanged, text, hooksOff: true)
                } else {
                    add(.settingsChanged, Messages.linkBroken(account.label))
                }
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
                                ? Messages.hookRecordMissingAll : Messages.settingsChangedAll),
                        hooksOff: input.hooksOffText != nil)
                }
            }
        } else if input.settings.issue != nil {
            add(
                .settingsChanged,
                input.hooksOffText
                    ?? (missingRecord ? Messages.hookRecordMissing : Messages.settingsChanged),
                hooksOff: input.hooksOffText != nil)
        }
        if account.kind == Kind.token && !input.tokenUsable {
            add(.tokenMissing, input.tokenBlocked ?? Messages.tokenMissing(account.label))
        }
        if let other = input.duplicateOf {
            add(
                .duplicateLogin,
                input.config.account(other)?.role == Role.main
                    ? Messages.duplicateEmailMainStays(account.label, main: other)
                    : Messages.duplicateEmail(account.label, other: other))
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
            guard
                var status = SignIn.status(
                    kind: account.kind, label: account.label, tokenEnds: tokenEnds,
                    textEnds: entry.signInEndsFirst, loginExpiresAt: entry.loginExpiresAt,
                    ended: ended, rejected: rejected, now: now)
            else { return nil }
            // An account that ends before its sign-in does has nothing to renew.
            if !ended, !rejected, let accountEnd = Picker.endsAtEnd(account.endsAt),
                let ends = status.endsAt, accountEnd <= ends
            {
                status.level = SignInLevel.ok.rawValue
                status.command = nil
            }
            return status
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
            let used = fable.usedPercent, used >= limitedAt,
            fable.resetsAt.map({ $0 > now }) ?? true
        {
            warnings.append(
                Issue(
                    .fableLimited, .warning,
                    "Fable limited until \(Picker.shortTime(fable.resetsAt, now: now))."))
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

    /// The events for an account whose state changed this rebuild: none, one, or a `recovered`
    /// followed by the `limited` or `limit_cleared` the error hid. The entry keeps its limit
    /// through an error or an end, so the label's last limit event says whether it is limited.
    static func events(
        previous: CurrentEntry?, account: Account, evaluation e: Evaluation, now: Date
    ) -> [EventDraft] {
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
        func limited() -> EventDraft {
            draft(
                EventType.limited, window: e.limitedWindow, resetsAt: e.limitedUntil,
                text: "Limited until \(Picker.shortTime(e.limitedUntil, now: now)).")
        }
        func cleared() -> EventDraft {
            draft(
                EventType.limitCleared, window: previous?.limitedWindow,
                resetsAt: previous?.limitedUntil, text: "Limit cleared.")
        }
        if let error = e.error {
            guard afterCode != beforeCode else { return [] }
            return [draft(EventType.error, code: afterCode, text: error.text)]
        }
        if let beforeCode {
            let recovered = draft(EventType.recovered, text: "Recovered from \(beforeCode).")
            let kept = previous?.limitedWindow != nil
            if kept && e.state != "limited" { return [recovered, cleared()] }
            if !kept && e.state == "limited" { return [recovered, limited()] }
            return [recovered]
        }
        if e.state == "limited" && before != "limited" { return [limited()] }
        if e.state != "limited" && before == "limited" { return [cleared()] }
        return []
    }
}
