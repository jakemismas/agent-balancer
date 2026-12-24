import Foundation

/// What `StatusBuilder.build` works out: the document, the new `state/current.json`, and what the
/// history step must append.
struct StatusBuild {
    var document: StatusDocument
    var current: CurrentFile
    var events: [EventDraft]
    var history: [(label: String, line: HistoryLine, priorAt: Date?, priorSignature: String?)]
    /// What the next launch was decided from, so a row that shows a kept rejection later can
    /// leave its account out of that decision again.
    var pickInputs: [PickInput] = []
}

/// What the builder needs to know about one token account's file, from `lstat` and a shape check.
struct TokenInfo: Sendable {
    var usable: Bool
    var modified: Date?
    /// The text for a token that is not usable for more than a missing file
    /// (`TokenStore.blockedText`), shown in place of the `token_missing` text.
    var blocked: String? = nil
    /// `TokenPaths.Facts.stamp`, or nil when `lstat` could not tell.
    var stamp: String? = nil
}

/// What the status shows for one folder account: the manifest verdict, the folder as `~` text and
/// whether the account shares its sessions, nil when the tool cannot say.
struct FolderInfo: Sendable {
    var facts: FolderFacts
    var display: String
    var sessions: SessionsLink.State? = .off
    /// The warning text when the account lacks a link to the default folder's rules, or nil.
    var rulesWarning: String? = nil
}

/// Merges readings, sign-in checks and in-use sessions into the status document, and rebuilds
/// `state/status.json` (docs/ARCHITECTURE.md sections 4, 10.1 and 13).
public enum StatusBuilder {
    // MARK: Pure build

    static func build(
        config: Config, readings: [String: Reading], previous: CurrentFile,
        observations: StatusObservations, sessions: SessionsSnapshot, tokens: [String: TokenInfo],
        launchExists: (LaunchRef) -> Bool, launchUnchecked: (LaunchRef) -> Bool = { _ in false },
        launchIsLoginPick: (LaunchRef) -> Bool = { _ in false },
        programRefusal: String? = nil,
        now: Date, folders: [String: FolderInfo] = [:],
        suggestions: [String: FiveHourSuggestion] = [:],
        detections: [String: NoLimitDetected] = [:],
        notices: [String: Date] = [:], openLeases: [String: Int] = [:],
        lastLineHadNoWindow: (Account) -> Bool = { _ in false },
        settingsFile: String
    ) -> StatusBuild {
        var current = CurrentFile()
        current.prunedAt = previous.prunedAt
        current.settings = observations.settings.map { SettingsMemory($0) } ?? previous.settings
        let settings = current.settings?.byCause ?? SettingsMemory()
        // The text of a settings issue that has no accept command: hooks that are off, or a file
        // that cannot be read.
        let hooksOffText =
            settings.issue == nil
            ? nil
            : settings.issue.flatMap(HookRecord.SettingsProblem.init(rawValue:))
                .map({ $0.text(file: settingsFile) })
                ?? settings.hooksOff.map { Messages.hooksOff($0, file: settingsFile) }

        var events: [EventDraft] = []
        var history: [(label: String, line: HistoryLine, priorAt: Date?, priorSignature: String?)] =
            []
        var rows: [AccountStatus] = []
        var inputs: [PickInput] = []

        // An entry follows its account key, so a renamed label keeps its history.
        let keys = Set(config.accounts.map(\.accountKey))
        let byKey = Self.entriesByKey(previous)
        for (key, old) in byKey.sorted(by: { $0.value.label < $1.value.label })
        where !keys.contains(key) {
            // This key was read back from current.json, not from the config.
            events.append(
                EventDraft(
                    label: old.label, accountKey: Scrubber.scrubText(key),
                    type: EventType.accountRemoved, code: nil,
                    window: nil, resetsAt: nil, notBefore: old.entry.lastReadingAt,
                    text: "Account removed."))
        }

        var live: [String: [LiveSession]] = [:]
        let loginLabel = config.loginAccount?.label
        let held = Set(config.accounts.map(\.label))
        for session in sessions.live {
            var labels = Set(session.refs.map(\.label)).intersection(held)
            // A session a folder account holds counts toward that account.
            if let owner = session.folderLabel {
                labels = [owner]
            } else if labels.isEmpty, let loginLabel,
                session.refs.allSatisfy(launchIsLoginPick)
            {
                // A chat whose launch file sits under a label that no account holds any more,
                // after a rename, belongs to the login account only when the file holds no token.
                labels = [loginLabel]
            }
            for label in labels { live[label, default: []].append(session) }
        }
        var missing: [String: Int] = [:]
        // A launch file `lstat` cannot check may hold a token, so it is never counted as gone.
        var unchecked: [String: Int] = [:]
        for session in sessions.live {
            var gone = Set<String>()
            var hidden = Set<String>()
            for ref in session.refs where !launchExists(ref) {
                if launchUnchecked(ref) { hidden.insert(ref.label) } else { gone.insert(ref.label) }
            }
            for label in gone { missing[label, default: 0] += 1 }
            for label in hidden { unchecked[label, default: 0] += 1 }
        }

        let retention = config.history.retentionDays
        for account in config.accounts {
            var known = Self.pastEntry(
                of: account, previous: previous, byKey: byKey, config: config)
            if observations.readingDropped.contains(account.label) {
                // A limit kept through an error goes too, and a new one gets its own start.
                known?.limitedWindow = nil
                known?.limitedUntil = nil
                known?.limitedSince = nil
            }
            let reading = readings[account.label]
            let probe = observations.probe(for: account)
            let entry = Transitions.observed(
                known, account: account, auth: observations.auth[account.label],
                probe: probe, duplicate: observations.duplicate(for: account),
                storedReadAt: reading?.readAt,
                newToken: observations.newToken.contains(account.label),
                token: Transitions.TokenSeen(stamp: tokens[account.label]?.stamp, reading: reading),
                now: now)
            let token = tokens[account.label]
            let duplicate = DoctorChecks.duplicateOf(account, in: config)
            let evaluated = Transitions.Input(
                account: account, reading: reading, entry: entry, settings: settings,
                duplicateOf: duplicate,
                possibleDuplicateOf: entry.possibleDuplicateOf.flatMap { other in
                    config.account(other) == nil ? nil : other
                },
                tokenUsable: token?.usable ?? false, tokenBlocked: token?.blocked,
                tokenModified: token?.modified, config: config, now: now,
                folder: folders[account.label]?.facts, hooksOffText: hooksOffText)
            var evaluation = Transitions.evaluate(evaluated)
            if let count = missing[account.label], count > 0 {
                let text =
                    count == 1
                    ? "1 live session names a launch file that is gone."
                    : "\(count) live sessions name a launch file that is gone."
                evaluation.warnings.append(Issue(.launchFileMissing, .warning, text))
            }
            if let count = unchecked[account.label], count > 0 {
                let sessions = count == 1 ? "1 live session names" : "\(count) live sessions name"
                let text =
                    sessions
                    + " a launch file that cannot be checked. Run `agent-balancer doctor` in Terminal."
                evaluation.warnings.append(Issue(.launchFileUnchecked, .warning, text))
            }
            if folders[account.label]?.sessions == .broken {
                evaluation.warnings.append(
                    Issue(
                        .sessionsLinkBroken, .warning, Messages.sessionsLinkBroken(account.label)))
            }

            if let text = folders[account.label]?.rulesWarning {
                evaluation.warnings.append(Issue(.rulesNotShared, .warning, text))
            }

            if known == nil {
                events.append(
                    EventDraft(
                        label: account.label, accountKey: account.accountKey,
                        type: EventType.accountAdded, code: nil, window: nil, resetsAt: nil,
                        notBefore: nil, text: "Account added."))
            }
            var drafted = Transitions.events(
                previous: known, account: account, evaluation: evaluation, now: now)
            // The old sign-in's limit went with its reading; it did not clear.
            if observations.readingDropped.contains(account.label) {
                drafted.removeAll { $0.type == EventType.limitCleared }
            }

            var next = entry
            let code = evaluation.error?.code.rawValue
            let sawFirstReading = known?.lastReadingAt == nil && reading != nil
            if known == nil || known?.state != evaluation.state || known?.code != code
                || (sawFirstReading && evaluation.state == "ok")
            {
                next.since = now
            }
            next.adviceFrom = Self.adviceFrom(
                account: account, previous: previous, config: config, observations: observations,
                reading: reading, now: now)
            next.state = evaluation.state
            next.code = code
            switch evaluation.state {
            case "limited":
                next.limitedWindow = evaluation.limitedWindow
                next.limitedUntil = evaluation.limitedUntil
                let held = known?.state == "limited" || known?.limitedWindow != nil
                next.limitedSince = held ? (known?.limitedSince ?? now) : now
            case "error", "ended":
                // The limit stays through the error, so its recovery can say whether it cleared.
                break
            default:
                next.limitedWindow = nil
                next.limitedUntil = nil
                next.limitedSince = nil
            }
            let seen = known?.lastReadingAt
            next.lastReadingAt = reading?.readAt ?? seen
            if probe?.error?.code == .loginRejected {
                // Dated now with no usable reading, never before a reading the status had seen.
                let second = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
                next.lastReadingAt = max(reading?.readAt ?? second, seen ?? .distantPast)
            } else if next.probeError?.code == StateCode.loginRejected.rawValue, let seen {
                // An older reading, put back or read after a clock change, never dates it earlier.
                next.lastReadingAt = max(next.lastReadingAt ?? seen, seen)
            }
            if drafted.isEmpty, let expires = evaluation.signIn?.endsAt,
                let warning = evaluation.warnings.first(where: { $0.code == .loginExpiring })
            {
                let day = Self.day(expires)
                // The version before this one stored the day in the system zone: the same end.
                let notified = [day, TimeFormat.day(expires, in: TimeFormat.system)]
                if !notified.contains(where: { $0 == entry.expiringNotified }) {
                    drafted = [
                        EventDraft(
                            label: account.label, accountKey: account.accountKey,
                            type: EventType.loginExpiring, code: nil, window: nil, resetsAt: nil,
                            notBefore: known?.lastReadingAt, text: warning.text)
                    ]
                    next.expiringNotified = day
                }
            }
            events += drafted
            if observations.tokenReplaced.contains(account.label) {
                events.append(
                    EventDraft(
                        label: account.label, accountKey: account.accountKey,
                        type: EventType.tokenReplaced, code: nil, window: nil, resetsAt: nil,
                        notBefore: known?.lastReadingAt, text: "Token replaced."))
            }

            if let reading, retention > 0 {
                let line = Self.historyLine(account: account, reading: reading, state: next.state)
                let changedState = known?.state != next.state
                // A mark far ahead of the clock means the clock was set back, so it holds no line.
                let quiet =
                    next.historyAt.map {
                        let gap = now.timeIntervalSince($0)
                        return gap >= -60 && gap < ReadingHistory.minimumGap
                    } ?? false
                // A window that follows readings without one is the evidence that ends the
                // guess of a plan without a 5-hour limit, so it is written whatever the gap.
                // The signature knows only the lines of this rebuild; a note that a refused
                // reply added after them is read from the file, and only for this case.
                let windowReturns =
                    quiet && !changedState && line.signature != next.historySignature
                    && line.fiveHour != nil
                    && (Self.signatureHadNoWindow(next.historySignature)
                        || lastLineHadNoWindow(account))
                if line.signature != next.historySignature
                    && (changedState || !quiet || windowReturns)
                {
                    var written = line
                    if next.state == "error", code == StateCode.loginRejected.rawValue {
                        // The reading keeps its own line, and the refusal is dated when it was found.
                        let showed = Self.historyLine(
                            account: account, reading: reading,
                            state: next.limitedWindow == nil ? "ok" : "limited")
                        if showed.signature != next.historySignature {
                            history.append(
                                (account.label, showed, next.historyAt, next.historySignature))
                        }
                        written.at = max(reading.readAt, now)
                    }
                    history.append((account.label, written, next.historyAt, next.historySignature))
                    next.historyAt = now
                    next.historySignature = line.signature
                }
            }
            current.accounts[account.label] = next

            let sessionsHere = (live[account.label] ?? []).sorted { $0.id < $1.id }
            let inUse =
                sessions.isClean(for: account.kind == Kind.folder ? account.label : nil)
                ? InUseStatus(
                    count: sessionsHere.count,
                    sessions: sessionsHere.map {
                        SessionStatus(id: Messages.shortId($0), name: $0.name)
                    }, unknown: false) : .unknownValue
            let row = Self.row(
                account: account, config: config, reading: reading, entry: next,
                evaluation: evaluation, inUse: inUse, now: now, folder: folders[account.label],
                suggestion: suggestions[account.label], detected: detections[account.label],
                notifiedEndsAt: notices[account.label],
                showSince: !(next.state == "ok" && next.lastReadingAt == nil))
            rows.append(row)

            var skip: String?
            if let error = evaluation.error,
                !Self.probeFailedOnYoungReading(
                    error, input: evaluated, reading: reading, config: config, now: now)
            {
                skip = error.text
            } else if settings.carriesKey {
                skip = Messages.keyInSettingsSkip
            } else if let programRefusal {
                // `pick` refuses every account while the program is refused.
                skip = programRefusal
            }
            let forPicker = reading.map { Self.forNext($0, now: now) }
            inputs.append(
                PickInput(
                    account: account, reading: forPicker, skip: skip,
                    noLimitDetected: detections[account.label]))
        }

        var banner: StatusIssue?
        if let issue = settings.issue {
            // `--all` is named only when a linked folder account is hit too.
            let folderHit = config.accounts.contains {
                $0.kind == Kind.folder && folders[$0.label]?.facts.verdict == .ok
                    && folders[$0.label]?.facts.sharesSettings == true
            }
            let missing = issue == "missing"
            banner = StatusIssue(
                code: StateCode.settingsChanged.rawValue,
                text: hooksOffText
                    ?? (folderHit
                        ? (missing ? Messages.hookRecordMissingAll : Messages.settingsChangedAll)
                        : (missing ? Messages.hookRecordMissing : Messages.settingsChanged)))
        }
        if banner == nil, settings.carriesKey {
            banner = StatusIssue(
                code: StateCode.keyInSettings.rawValue, text: Messages.keyInSettingsBanner)
        }
        let document = StatusDocument(
            generatedAt: now, banner: banner, accounts: rows,
            next: nextStatus(inputs: inputs, config: config, openLeases: openLeases, now: now),
            settings: StatusSettings(
                showFable: config.showFable, limitedAtPercent: config.picker.limitedAtPercent,
                maxReadingAgeMinutes: config.picker.maxReadingAgeMinutes))
        return StatusBuild(
            document: document, current: current, events: events, history: history,
            pickInputs: inputs)
    }

    /// The open picks of each account, which `next` counts as a pick does. An unreadable lease
    /// file counts as none: status never stops on it.
    static func openPickCounts(context: ToolContext, config: Config, now: Date) -> [String: Int] {
        let open = LeaseStore(context: context).currentIfReadable(
            now: now, leaseMinutes: config.picker.leaseMinutes)
        return LeaseStore.counts(open ?? [])
    }

    /// True when the row's only error is a failed probe check and a young stored reading still
    /// serves a pick, which then runs no check and takes the account.
    static func probeFailedOnYoungReading(
        _ error: Issue, input: Transitions.Input, reading: Reading?, config: Config, now: Date
    ) -> Bool {
        guard error.code == .checkFailed, input.entry.authError == nil,
            input.entry.probeError?.code == StateCode.checkFailed.rawValue, let reading,
            reading.isFresh(now: now, maxAgeMinutes: config.picker.maxReadingAgeMinutes),
            !PickService.windowReset(reading, now: now)
        else { return false }
        // Without the probe's error the row shows no error, so no other one is hidden behind it.
        var without = input
        without.entry.probeError = nil
        return Transitions.evaluate(without).error == nil
    }

    /// The account the next launch takes, for any model and for Fable.
    static func nextStatus(
        inputs: [PickInput], config: Config, openLeases: [String: Int], now: Date
    ) -> NextStatus {
        func choice(_ model: PickModel) -> NextChoice {
            let decision = Picker.decide(
                inputs: inputs, config: config, model: model, openLeases: openLeases, now: now)
            return NextChoice(
                label: decision.chosen.map { config.accounts[$0].label }, reason: decision.reason)
        }
        return NextStatus(all: choice(.other), fable: choice(.fable))
    }

    static func entriesByKey(_ previous: CurrentFile) -> [String: (
        label: String, entry: CurrentEntry
    )] {
        var byKey: [String: (label: String, entry: CurrentEntry)] = [:]
        for (label, entry) in previous.accounts { byKey[entry.accountKey] = (label, entry) }
        return byKey
    }

    /// An account's own entry when its key fits, else the entry of the account it was renamed
    /// from. Accounts that share a key never take each other's.
    static func pastEntry(
        of account: Account, previous: CurrentFile,
        byKey: [String: (label: String, entry: CurrentEntry)], config: Config
    ) -> CurrentEntry? {
        if let own = previous.accounts[account.label], own.accountKey == account.accountKey {
            return own
        }
        guard let held = byKey[account.accountKey] else { return nil }
        return config.account(held.label)?.accountKey == account.accountKey ? nil : held.entry
    }

    /// The reading `next` is worked out from: a window whose reset has passed counts as empty.
    static func forNext(_ reading: Reading, now: Date) -> Reading {
        var out = reading
        out.readAt = now
        for name in WindowName.picker {
            guard let window = out.windows[name], let reset = window.resetsAt, reset <= now
            else { continue }
            out.windows[name] = WindowReading(usedPercent: 0, resetsAt: nil, readAt: window.readAt)
        }
        // A Fable pick reads the window again first, so the daily age and the week's rise are no
        // reason to leave the account out here.
        if var fable = out.fable, fable.source == ReadingSource.probe {
            fable.readAt = now
            fable.weeklyUsedPercentAtRead = nil
            if let reset = fable.resetsAt, reset <= now, fable.usedPercent != nil {
                fable.usedPercent = 0
                fable.resetsAt = nil
            }
            out.fable = fable
        }
        return out
    }

    /// The time from which history lines count for the advice to set no 5-hour limit: when this
    /// command dropped the account's reading for a new sign-in, else the time kept from an earlier
    /// drop of the same account, else nil. A drop takes the time of a reading that is still
    /// stored, else now, in whole seconds as the history keeps them.
    static func adviceFrom(
        account: Account, previous: CurrentFile, config: Config,
        observations: StatusObservations, reading: Reading?, now: Date
    ) -> Date? {
        if observations.readingDropped.contains(account.label) {
            let at = reading?.readAt ?? now
            return Date(timeIntervalSince1970: at.timeIntervalSince1970.rounded(.down))
        }
        // Follows the key, so a renamed account keeps its time and a label that another account
        // used before gives its time to nobody.
        return pastEntry(
            of: account, previous: previous, byKey: entriesByKey(previous), config: config)?
            .adviceFrom
    }

    /// True when the newest history line of the account's key has no 5-hour window.
    static func lastLineHadNoWindow(account: Account, context: ToolContext) -> Bool {
        NoLimitDetection.lastLine(of: account, context: context).map { $0.fiveHour == nil }
            ?? false
    }

    static func day(_ date: Date) -> String {
        TimeFormat.day(date, in: TimeFormat.utc)
    }

    /// True when the signature of the last line written (`HistoryLine.signature`) has no 5-hour
    /// window, its fourth part.
    static func signatureHadNoWindow(_ signature: String?) -> Bool {
        guard let signature else { return false }
        let parts = signature.split(separator: "|", omittingEmptySubsequences: false)
        return parts.count == 5 && parts[3] == "-"
    }

    static func historyLine(account: Account, reading: Reading, state: String) -> HistoryLine {
        func window(_ w: WindowReading?) -> HistoryWindow? {
            w.map {
                HistoryWindow(usedPercent: Reading.round1($0.usedPercent), resetsAt: $0.resetsAt)
            }
        }
        var fable: HistoryWindow?
        if let f = reading.fable, f.source == ReadingSource.probe {
            fable = HistoryWindow(usedPercent: f.usedPercent, resetsAt: f.resetsAt)
        }
        return HistoryLine(
            accountKey: account.accountKey, at: reading.readAt, source: reading.source,
            state: state, weekly: window(reading.sevenDay), fiveHour: window(reading.fiveHour),
            fable: fable)
    }

    static func row(
        account: Account, config: Config, reading: Reading?, entry: CurrentEntry,
        evaluation e: Transitions.Evaluation, inUse: InUseStatus, now: Date,
        folder: FolderInfo? = nil, suggestion: FiveHourSuggestion? = nil,
        detected: NoLimitDetected? = nil, notifiedEndsAt: Date? = nil,
        showSince: Bool
    ) -> AccountStatus {
        func window(_ w: WindowReading?, source: String) -> WindowStatus? {
            w.map {
                WindowStatus(
                    usedPercent: Reading.round1($0.usedPercent), resetsAt: $0.resetsAt,
                    source: source, readAt: $0.readAt)
            }
        }
        let source = reading?.source ?? "none"
        let weekly = window(reading?.sevenDay, source: source) ?? .none
        var fable = FableStatus(
            usedPercent: nil, guaranteedLeftPercentOfCap: nil, possibleLeftPercentOfCap: nil,
            resetsAt: nil, source: "none")
        if let f = reading?.fable, f.source == ReadingSource.probe, let used = f.usedPercent {
            fable = FableStatus(
                usedPercent: Reading.round1(used), guaranteedLeftPercentOfCap: nil,
                possibleLeftPercentOfCap: nil, resetsAt: f.resetsAt, source: "probe")
        } else if let w = reading?.sevenDay {
            let estimate = FableReading.estimate(
                weeklyUsedPercent: w.usedPercent,
                capPercentOfWeekly: config.fable.capPercentOfWeekly)
            fable = FableStatus(
                usedPercent: nil,
                guaranteedLeftPercentOfCap: estimate.guaranteedRoomPercentOfCap,
                possibleLeftPercentOfCap: 100, resetsAt: nil, source: "estimate")
        }

        var named: [String: NamedWindowStatus] = [:]
        for (name, w) in reading?.windows ?? [:] {
            named[name] = NamedWindowStatus(
                name: name, usedPercent: Reading.round1(w.usedPercent), resetsAt: w.resetsAt,
                source: source, readAt: w.readAt)
        }
        if let f = reading?.fable, f.source == ReadingSource.probe, let used = f.usedPercent {
            named[WindowName.fable] = NamedWindowStatus(
                name: WindowName.fable, usedPercent: Reading.round1(used), resetsAt: f.resetsAt,
                source: ReadingSource.probe, readAt: f.readAt ?? reading?.readAt)
        }
        let windows = NamedWindowStatus.order(Array(named.keys)).compactMap { named[$0] }

        var limited: LimitedStatus?
        if e.state == "limited", let name = entry.limitedWindow {
            limited = LimitedStatus(
                window: name, since: entry.limitedSince ?? now, until: entry.limitedUntil)
        }
        var reserve: ReserveStatus?
        if account.role == Role.main {
            let spec = account.reserve ?? Reserve.standard
            // The same reading next launch uses, so a week that is over is not judged.
            let judged = reading.map { Self.forNext($0, now: now) }
            let days = judged?.sevenDay?.resetsAt.map { $0.timeIntervalSince(now) / 86_400 }
            let line = Picker.reserveLine(spec, daysLeft: days)
            let used = judged?.sevenDay?.usedPercent
            reserve = ReserveStatus(
                linePercent: Reading.round1(line), marginPercent: spec.marginPercent,
                launchAllowed: !spec.points.isEmpty
                    && (used.map { $0 + Double(spec.marginPercent) <= line } ?? false),
                daysLeft: days.map { (($0 * 10).rounded()) / 10 })
        }
        var signIn = e.signIn
        signIn?.notifiedEndsAt = notifiedEndsAt
        return AccountStatus(
            label: account.label, email: account.email.map { Display.safe($0, limit: .max) },
            role: account.role, kind: account.kind,
            fullLogin: Kind.hasFullLogin(account.kind), configDir: folder?.display,
            accountKey: account.accountKey, endingSoon: account.endingSoon == true,
            linked: folder.map { $0.facts.verdict == .ok },
            sessionsShared: folder?.sessions.map { $0 == .shared }, state: e.state,
            stateSince: showSince ? entry.since : nil, limited: limited,
            error: e.error.map { StatusIssue(code: $0.code.rawValue, text: $0.text) },
            warnings: e.warnings.map { StatusIssue(code: $0.code.rawValue, text: $0.text) },
            planTier: account.kind == Kind.token ? nil : Transitions.shownTier(entry),
            weekly: weekly,
            fable: fable, fiveHour: window(reading?.fiveHour, source: source),
            readingsAge: reading.map { max(0, Int(now.timeIntervalSince($0.readAt))) },
            inUse: inUse, endsAt: account.endsAt, loginExpiresAt: e.loginExpiresAt,
            loginExpiresSource: e.loginExpiresSource, signIn: signIn, windows: windows,
            fiveHourSuggestion: suggestion, reserve: reserve,
            signInCheck: account.kind == Kind.folder ? entry.signInCheck : nil,
            noLimit: account.noLimit, noLimitDetected: detected.map { _ in [WindowName.fiveHour] },
            noLimitDetectedSince: detected?.since)
    }

    // MARK: Rebuild

    static let currentName = "current.json"
    static let statusName = "status.json"
    static let lockName = "history.lock"
    static let lockWaitSeconds: TimeInterval = 30

    /// Rebuilds `state/status.json`. Under `locks/history.lock`, taken before any reading, lease or
    /// config file is read and held until `status.json` is renamed into place, it appends to the
    /// readings history and the events record, then writes `current.json` and `status.json`.
    /// Returns nil, saving nothing, when that lock stayed held, or when `locks/token-records.lock`,
    /// taken right after it to read the token records, stayed held. It takes that lock again
    /// only to save the token records and `current.json`; when it stays held then, the rebuild
    /// saves neither. A failure of the history step is logged and never stops the document from
    /// being written.
    @discardableResult
    public static func rebuild(
        context: ToolContext, observations: StatusObservations = StatusObservations(),
        now: Date = Date(), lockWait: TimeInterval? = nil, registry: EngineRegistry = .standard,
        wasSetUp: Bool = false
    ) throws -> StatusDocument? {
        try rebuilt(
            context: context, observations: observations, now: now, lockWait: lockWait,
            registry: registry, wasSetUp: wasSetUp)?.document
    }

    /// `rebuild`, with whether it saved `state/current.json`. `afterRecordsRead` runs once the
    /// token records are read and their lock is let go, before anything else is read; tests
    /// stall a rebuild there.
    static func rebuilt(
        context: ToolContext, observations: StatusObservations, now: Date, lockWait: TimeInterval?,
        registry: EngineRegistry = .standard, afterRecordsRead: () -> Void = {},
        onSaving: () -> Void = {}, wasSetUp: Bool = false
    ) throws -> (document: StatusDocument, savedState: Bool, eventsFailure: String?)? {
        // Each lock makes its folder when it is missing, so a missing setup stops the rebuild
        // first: an uninstall took it, or it has not run.
        guard ConfigStore(context: context).isSetUp else {
            throw ToolError(wasSetUp ? Messages.setupRemoved : Messages.notSetUp)
        }
        return try NoFollowWriter.run(context.dataRoot, rebuildPlan(context: context)) {
            try rebuiltSteps(
                context: context, observations: observations, now: now, lockWait: lockWait,
                registry: registry, afterRecordsRead: afterRecordsRead, onSaving: onSaving)
        }
    }

    /// The token records as a rebuild read them at its start: the durable rejections, nil when
    /// that file could not be read.
    struct RecordsRead {
        var rejections: [String: RejectionRecord]?
    }

    private static func rebuiltSteps(
        context: ToolContext, observations: StatusObservations, now: Date, lockWait: TimeInterval?,
        registry: EngineRegistry, afterRecordsRead: () -> Void, onSaving: () -> Void
    ) throws -> (document: StatusDocument, savedState: Bool, eventsFailure: String?)? {
        let writer = NoFollowWriter(root: context.dataRoot)
        // The status lock, the records read and the records save share one end.
        let ends =
            DispatchTime.now().uptimeNanoseconds + UInt64((lockWait ?? lockWaitSeconds) * 1e9)
        // Compare first: once the end has passed there is no time left, and a wrapped difference
        // would be a wait of centuries.
        let wait = {
            let now = DispatchTime.now().uptimeNanoseconds
            return now >= ends ? 0 : Double(ends - now) / 1e9
        }
        guard
            let lock = try writer.acquireLock(
                folders: Layout.locksFolders, name: lockName, wait: wait())
        else {
            Self.log(context, "status rebuild skipped: the history lock stayed held")
            return nil
        }
        defer { lock.release() }
        // The token records also change outside this lock, as a probe's rejection is kept, so
        // their own lock is held only while they are read here and saved at the end, and a
        // rebuild that stalls in between does not hold up that write.
        guard let read = try readRecords(context: context, writer: writer, wait: wait(), held: lock)
        else {
            return nil
        }
        afterRecordsRead()

        let fullConfig = try ConfigStore(context: context).loadRequired()
        // Lines written without the history lock can take the tool log past its cap, so a rebuild
        // that gets this far moves it, though it may log no line.
        _ = try? writer.rotate(
            folders: Layout.logsFolders, name: Layout.logName, adding: 0, cap: NoFollowWriter.logCap
        )
        // `accounts[]` and everything built from it stay the accounts of `claude`.
        let config = fullConfig.claudeOnly
        let store = ReadingStore(context: context)
        var readings: [String: Reading] = [:]
        for account in config.accounts {
            if let reading = try? store.load(label: account.label) {
                readings[account.label] = reading
            }
        }
        var tokens: [String: TokenInfo] = [:]
        for account in config.accounts where account.kind == Kind.token {
            let facts = try? TokenPaths.facts(context: context, label: account.label)
            let usable =
                (facts?.isPrivate ?? false)
                && TokenStore.isUsable(context: context, label: account.label)
            let blocked =
                usable ? nil : TokenStore.blockedText(context: context, label: account.label)
            tokens[account.label] = TokenInfo(
                usable: usable, modified: facts?.modified, blocked: blocked, stamp: facts?.stamp)
        }
        let reader = NoFollowReader(root: context.dataRoot)
        var previous = CurrentFile()
        if let data = try? reader.read(folders: Layout.stateFolders, name: currentName) {
            if var file = try? BoundedJSON.decode(
                CurrentFile.self, from: data, using: EventLog.decoder()),
                file.schemaVersion == CurrentFile.currentSchema, file.isSound
            {
                file.dropUnsoundCause()
                previous = file
            } else {
                Self.log(
                    context, "state/current.json did not parse and was started over", held: lock)
            }
        }
        let sessions = SessionsReader.read(context: context)
        var folders: [String: FolderInfo] = [:]
        let seam = ProviderSeam.make(context: context, config: config)
        let provider = seam.provider
        // A look at the file alone, as `pick` makes it, so `next` never names an account that a
        // launch cannot start.
        var programRefusal: String?
        do { try seam.runner.checkFound() } catch let refusal as ToolError {
            programRefusal = refusal.message
        } catch {}
        for account in config.accounts where account.kind == Kind.folder {
            guard let dir = provider.homeFolder(of: account) else { continue }
            let facts = Verifier.linkFacts(context: context, label: account.label)
            let link = SessionsLink(context: context)
            var sessions: SessionsLink.State? = link.state(account.label)
            // A folder the checks refuse already says so, with its own fix. The system may still
            // follow the link in it.
            if sessions == .broken, case .refused = facts.verdict { sessions = nil }
            // The account shares whatever sessions a link that no list names leads to.
            if sessions == .off, link.hasOtherLink(account.label) { sessions = nil }
            folders[account.label] = FolderInfo(
                facts: facts, display: context.display(dir), sessions: sessions,
                rulesWarning: Verifier.rulesWarning(context: context, label: account.label))
        }
        // One read of each launch file, so a file that changes between two reads is never gone.
        var presences: [LaunchRef: LaunchFiles.Presence] = [:]
        func presence(_ ref: LaunchRef) -> LaunchFiles.Presence {
            if let seen = presences[ref] { return seen }
            let found = LaunchFiles.presence(context: context, ref: ref)
            presences[ref] = found
            return found
        }
        // A current five-hour window ends the case, so only an account without one reads its
        // history file.
        var suggestions: [String: FiveHourSuggestion] = [:]
        var detections: [String: NoLimitDetected] = [:]
        for account in config.accounts where readings[account.label]?.fiveHour == nil {
            let from = Self.adviceFrom(
                account: account, previous: previous, config: config, observations: observations,
                reading: readings[account.label], now: now)
            // A pool account has no advice: the tool decides it. A main account keeps its guard.
            if account.role == Role.main {
                if let found = FiveHourSuggestion.load(
                    account: account, context: context, now: now, from: from)
                {
                    suggestions[account.label] = found
                }
            } else if let found = NoLimitDetection.detected(
                account: account, reading: readings[account.label], context: context, now: now,
                from: from, early: false)
            {
                detections[account.label] = found
            }
        }
        let built = build(
            config: config, readings: readings, previous: previous, observations: observations,
            sessions: sessions, tokens: tokens,
            launchExists: { presence($0) == .there },
            launchUnchecked: { presence($0) == .unchecked },
            launchIsLoginPick: { LaunchFiles.isLoginPick(context: context, ref: $0) },
            programRefusal: programRefusal,
            now: now, folders: folders, suggestions: suggestions,
            detections: detections, notices: SignInNoticeRecord(context: context).load(),
            openLeases: openPickCounts(context: context, config: config, now: now),
            lastLineHadNoWindow: { Self.lastLineHadNoWindow(account: $0, context: context) },
            settingsFile: HookRecord.settingsShown(context))

        var document = built.document
        // While Antigravity is off, no reading of it is read here and nothing of it shows.
        let active = fullConfig.active
        if active.hasOtherEngine {
            var other: [String: Reading] = [:]
            var failures: [String: CodexFailure.Kept] = [:]
            for account in active.accounts where account.resolvedEngine != Engine.claude {
                if let reading = try? store.load(label: account.label) {
                    other[account.label] = reading
                } else if let kept = CodexFailure.kept(context: context, label: account.label) {
                    failures[account.label] = kept
                }
            }
            var folderRefusals: [String: String] = [:]
            for account in active.accounts
            where account.resolvedEngine == Engine.codex && account.kind == Kind.folder {
                folderRefusals[account.label] = CodexFolder.unusableReason(
                    context: context, label: account.label)
            }
            if let section = EngineStatus.build(
                config: active, readings: other, registry: registry, failures: failures,
                folderRefusals: folderRefusals, now: now)
            {
                document.engines = section.engines
                document.tasks = section.tasks
            }
        }
        var current = built.current
        let events = EventLog(context: context)
        // The transitions live in current.json; keeping the old file when the events could not be
        // saved lets the next rebuild detect them again instead of losing them.
        var eventsSaved = true
        var eventsFailure: String?
        do {
            for note in try events.append(built.events, now: now) {
                Self.log(context, note, held: lock)
            }
        } catch {
            eventsSaved = false
            eventsFailure = ToolError.text(of: error)
            Self.log(
                context, "events step failed: \((error as? ToolError)?.message ?? "unknown")",
                held: lock)
        }
        let history = ReadingHistory(context: context)
        // A label whose line could not be saved keeps its old signature, so the next rebuild
        // appends the line again.
        for item in built.history {
            do {
                let written = try history.append(item.line, label: item.label)
                if written.dropped > 0 {
                    Self.log(
                        context, Self.droppedText(written.dropped, label: item.label), held: lock)
                }
            } catch {
                current.accounts[item.label]?.historyAt = item.priorAt
                current.accounts[item.label]?.historySignature = item.priorSignature
                Self.log(
                    context,
                    "history append failed for \(item.label): \((error as? ToolError)?.message ?? "unknown")",
                    held: lock)
            }
        }
        do {
            // A prune time ahead of the clock means the clock moved back, which pruning survives.
            let due =
                current.prunedAt.map {
                    now.timeIntervalSince($0) >= 86_400 || $0 > now.addingTimeInterval(60)
                } ?? true
            // Only a five-hour or weekly reset time at most 270 seconds before a reading's own time
            // bounds how far ahead that reading can be dated, so never from the clock alone or
            // another reading (docs/ARCHITECTURE.md section 13).
            let bounded = readings.values.filter { reading in
                // Earlier versions checked only the stored minute, up to 30 s after the time given.
                let earliest = reading.readAt.addingTimeInterval(-(ResetBounds.slack - 30))
                let resets = WindowName.picker.compactMap { reading.windows[$0]?.resetsAt }
                return resets.contains { $0 >= earliest }
            }
            let days = config.history.retentionDays
            // With 0 days a prune uses no cutoff, so it does not wait for such a reading.
            let newest: Date? = days == 0 ? now : bounded.map(\.readAt).max()
            if due && eventsSaved, let newest {
                let from = min(now, newest)
                try events.prune(retentionDays: days, now: from) { count in
                    Self.log(context, Self.droppedText(count, label: nil), held: lock)
                }
                try history.prune(retentionDays: days, now: from) { label, count in
                    Self.log(context, Self.droppedText(count, label: label), held: lock)
                }
                current.prunedAt = now
            }
        } catch {
            Self.log(
                context, "history step failed: \((error as? ToolError)?.message ?? "unknown")",
                held: lock)
        }
        onSaving()
        let savedState: Bool
        if let records = try writer.acquireLock(
            folders: Layout.locksFolders, name: recordsLockName, wait: wait())
        {
            defer { records.release() }
            savedState = try saveRecords(
                context: context, read: read, config: config, current: current,
                observations: observations, eventsSaved: eventsSaved, held: lock,
                seen: tokens.reduce(into: [:]) { seen, item in
                    seen[item.key] = Transitions.TokenSeen(
                        stamp: item.value.stamp, reading: readings[item.key])
                })
        } else {
            Self.log(
                context, "token records step skipped: the token records lock stayed held",
                held: lock)
            savedState = false
        }
        document = showingKeptRejections(
            document, context: context, config: config, inputs: built.pickInputs,
            openLeases: openPickCounts(context: context, config: config, now: now))
        try writer.put(
            try StatusDocument.encoder().encode(document) + Data([0x0A]),
            folders: Layout.stateFolders, name: statusName)
        return (document, savedState, eventsFailure)
    }

    /// Reads the durable rejections under the records lock, then lets it go. Nil, logged, when
    /// that lock stayed held.
    private static func readRecords(
        context: ToolContext, writer: NoFollowWriter, wait: TimeInterval, held: FileLock
    ) throws -> RecordsRead? {
        guard
            let records = try writer.acquireLock(
                folders: Layout.locksFolders, name: recordsLockName, wait: wait)
        else {
            Self.log(
                context, "status rebuild skipped: the token records lock stayed held", held: held)
            return nil
        }
        defer { records.release() }
        let reader = NoFollowReader(root: context.dataRoot)
        let rejections = loadRecords(reader, name: rejectionsName)
        return RecordsRead(rejections: rejections.sound ? rejections.file.tokens : nil)
    }

    /// Under the records lock, saves the durable rejections and `current.json`, and says whether
    /// it saved that file. A record another command kept after the rebuild read the records
    /// stays as it is: that command's probe came after every one the rebuild saw.
    private static func saveRecords(
        context: ToolContext, read: RecordsRead, config: Config, current: CurrentFile,
        observations: StatusObservations, eventsSaved: Bool, held: FileLock,
        seen: [String: Transitions.TokenSeen]
    ) throws -> Bool {
        let writer = NoFollowWriter(root: context.dataRoot)
        let reader = NoFollowReader(root: context.dataRoot)
        var settled = Set<String>()
        let rejections = loadRecords(reader, name: rejectionsName)
        if rejections.sound {
            let before = read.rejections ?? [:]
            let found = rejections.file.tokens
            settled.formUnion(Set(before.keys).union(found.keys).filter { before[$0] != found[$0] })
        }
        recordRejections(
            context: context, config: config, current: current, observations: observations,
            settled: settled, seen: seen, held: held)
        guard eventsSaved else { return false }
        try writer.put(
            try EventLog.encoder().encode(current) + Data([0x0A]),
            folders: Layout.stateFolders, name: currentName)
        return true
    }

    /// True while a probe's rejection of the sign-in of `account` stands, as `state/current.json`
    /// records it. A file that cannot be read, or that holds another account under the label,
    /// gives false.
    public static func probeFoundSignInRejected(context: ToolContext, account: Account) -> Bool {
        probeRejection(context: context, account: account) != nil
    }

    static let rejectionsName = "token-rejections.json"
    static let recordsLockName = "token-records.lock"

    /// What keeping a rejection does under the data folder, beside a token account's check
    /// (`Refresher.checkPlan`).
    static var tokenRecordTargets: [NoFollowWriter.Target] {
        [
            .file(Layout.locksFolders, recordsLockName, [.lock]),
            .file(Layout.stateFolders, currentName, [.read]),
            .file(Layout.stateFolders, rejectionsName, [.read, .replace]),
            .folder(Layout.stateFolders, [.create]),
        ]
    }

    /// A records file and whether it read as one: a file that is missing reads as empty and
    /// sound, one that cannot be read or decoded as empty and not sound.
    static func loadRecords(_ reader: NoFollowReader, name: String) -> (
        file: RejectionsFile, sound: Bool
    ) {
        let data: Data?
        do {
            data = try reader.read(folders: Layout.stateFolders, name: name)
        } catch {
            return (RejectionsFile(), false)
        }
        guard let data else { return (RejectionsFile(), true) }
        guard
            let file = try? BoundedJSON.decode(
                RejectionsFile.self, from: data, using: EventLog.decoder()),
            file.schemaVersion == 1
        else { return (RejectionsFile(), false) }
        return (file, true)
    }

    /// Writes a token account's probe rejection to the durable record at once, under the records
    /// lock and without the history lock, dated as the rebuild that records it would date it,
    /// with the stamp of the token file the probe ran with, which the caller took under the probe
    /// lock it still holds. Returns whether the record keeps the token out afterwards. Only tests
    /// read it: `refresh` goes on either way, and its rebuild's answer decides whether a Fable
    /// probe counts.
    @discardableResult
    public static func keepRejection(
        context: ToolContext, account: Account, tokenStamp: String? = nil
    ) -> Bool {
        guard account.kind == Kind.token else { return false }
        return TerminateGate.shared.recording {
            let writer = NoFollowWriter(root: context.dataRoot)
            guard
                let lock = try? writer.acquireLock(
                    folders: Layout.locksFolders, name: recordsLockName, wait: lockWaitSeconds)
            else { return false }
            defer { lock.release() }
            let reader = NoFollowReader(root: context.dataRoot)
            let loaded = loadRecords(reader, name: rejectionsName)
            // A record that cannot be read already keeps every token account out.
            guard loaded.sound else { return true }
            var file = loaded.file
            // Never before a reading the status had seen for this token.
            var seen: Date?
            if let data = try? reader.read(folders: Layout.stateFolders, name: currentName),
                let state = try? BoundedJSON.decode(
                    CurrentFile.self, from: data, using: EventLog.decoder()),
                state.schemaVersion == CurrentFile.currentSchema, state.isSound,
                let entry = state.accounts[account.label], entry.accountKey == account.accountKey
            {
                seen = entry.lastReadingAt
            }
            let stored = try? ReadingStore(context: context).load(label: account.label)
            let second = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
            var at = max(stored?.readAt ?? second, seen ?? .distantPast)
            // The probe ran with the token the label has now, so the record is for it.
            let stamp = TokenPaths.isStamp(tokenStamp) ? tokenStamp : nil
            if let known = file.tokens[account.label], known.accountKey == account.accountKey {
                if known.at >= at && known.tokenStamp == stamp { return true }
                at = max(at, known.at)
            }
            file.tokens[account.label] = RejectionRecord(
                accountKey: account.accountKey, at: at, tokenStamp: stamp)
            guard let data = try? EventLog.encoder().encode(file),
                (try? writer.put(
                    data + Data([0x0A]), folders: Layout.stateFolders, name: rejectionsName))
                    != nil
            else { return false }
            return true
        }
    }

    /// Keeps token rejections in a file of their own, so deleting or damaging `current.json` does
    /// not make a rejected account eligible again. A label leaves the file only on positive
    /// evidence: a stored reading newer than the one the rejection saw, a new sign-in seen by a
    /// check, a new token's first probe that worked, a stored reading made with a token the label
    /// got after the rejection's, a changed account key, or the account's removal. An entry
    /// rebuilt from nothing is never such evidence. Runs under the records lock; the record of a
    /// `settled` label, which another command changed after the rebuild read the records, stays
    /// as it is. A file that is there but cannot be read as one is left as it is: it keeps every
    /// token account out (`probeRejection`), and what it holds is not known. `seen` is what the
    /// rebuild read of each token account's token file and stored reading.
    static func recordRejections(
        context: ToolContext, config: Config, current: CurrentFile,
        observations: StatusObservations, settled: Set<String> = [],
        seen: [String: Transitions.TokenSeen] = [:], held: FileLock? = nil
    ) {
        let reader = NoFollowReader(root: context.dataRoot)
        let loaded = loadRecords(reader, name: rejectionsName)
        guard loaded.sound else {
            Self.log(
                context, "state/token-rejections.json could not be read and was left as found",
                held: held)
            return
        }
        var file = loaded.file
        // The record of the last rebuild, when it can be trusted: a rejection it showed and this
        // rebuild's entry no longer shows was ended by a check or probe seen by the status.
        var previous: CurrentFile?
        if let data = try? reader.read(folders: Layout.stateFolders, name: currentName),
            let old = try? BoundedJSON.decode(
                CurrentFile.self, from: data, using: EventLog.decoder()),
            old.schemaVersion == CurrentFile.currentSchema, old.isSound
        {
            previous = old
        }
        let before = file.tokens
        for label in Array(file.tokens.keys)
        where !settled.contains(label)
            && !config.accounts.contains(where: { $0.label == label && $0.kind == Kind.token })
        {
            file.tokens[label] = nil
        }
        for account in config.accounts
        where account.kind == Kind.token && !settled.contains(account.label) {
            if let record = file.tokens[account.label], record.accountKey != account.accountKey {
                file.tokens[account.label] = nil
            }
            guard let entry = current.accounts[account.label],
                entry.accountKey == account.accountKey
            else { continue }
            let known = file.tokens[account.label]
            let token = seen[account.label] ?? Transitions.TokenSeen()
            if entry.probeError?.code == StateCode.loginRejected.rawValue {
                let at = entry.lastReadingAt ?? .distantPast
                let stamp =
                    known.map {
                        Transitions.joined(
                            $0.tokenStamp, entry.rejectedTokenStamp, now: token.stamp)
                    } ?? entry.rejectedTokenStamp
                if known == nil || at > known!.at || stamp != known!.tokenStamp {
                    file.tokens[account.label] = RejectionRecord(
                        accountKey: account.accountKey, at: max(at, known?.at ?? at),
                        tokenStamp: stamp)
                }
            } else if let known {
                let newerReading = entry.lastReadingAt.map { $0 > known.at } ?? false
                let newSignIn = observations.auth[account.label]?.newSignIn ?? false
                let newToken =
                    observations.newToken.contains(account.label)
                    && observations.probe(for: account)?.worked(after: nil) == true
                // A record newer than the last rebuild's rejection ends only on newer evidence, and
                // one for a later token than that rejection's is another rejection.
                let ended =
                    previous?.accounts[account.label].map {
                        $0.accountKey == account.accountKey
                            && $0.probeError?.code == StateCode.loginRejected.rawValue
                            && known.at <= ($0.lastReadingAt ?? .distantPast)
                            && $0.rejectedTokenStamp == known.tokenStamp
                    } ?? false
                let laterToken = Transitions.endedByLaterToken(known.tokenStamp, token: token)
                if newerReading || newSignIn || newToken || ended || laterToken {
                    file.tokens[account.label] = nil
                }
            }
        }
        let unchanged =
            before.mapValues {
                [$0.accountKey, "\($0.at.timeIntervalSince1970)", $0.tokenStamp ?? ""]
            }
            == file.tokens.mapValues {
                [$0.accountKey, "\($0.at.timeIntervalSince1970)", $0.tokenStamp ?? ""]
            }
        if unchanged { return }
        if let data = try? EventLog.encoder().encode(file) {
            try? NoFollowWriter(root: context.dataRoot).put(
                data + Data([0x0A]), folders: Layout.stateFolders, name: rejectionsName)
        }
    }

    /// What `pick` and `run` already hold against a token account, shown in the status too: the
    /// banner names a durable rejections file that cannot be read, which keeps every token
    /// account out, and a token account whose row shows no error while a rejection that only
    /// the durable file or `state/current.json` keeps still stands shows `login_rejected`. A
    /// banner that is already there stays.
    static func showingKeptRejections(
        _ document: StatusDocument, context: ToolContext, config: Config, inputs: [PickInput],
        openLeases: [String: Int]
    ) -> StatusDocument {
        var document = document
        // `pick` leaves these out, so the next launch is worked out again without them.
        var keptOut: Set<String> = []
        func leaveOut() {
            guard !keptOut.isEmpty else { return }
            let left = inputs.map { input -> PickInput in
                var input = input
                if keptOut.contains(input.account.label) {
                    input.skip = input.skip ?? Messages.folderLoginRejected(input.account.label)
                }
                return input
            }
            document.next = nextStatus(
                inputs: left, config: config, openLeases: openLeases, now: document.generatedAt)
        }
        if tokenRejectionsUnreadable(context: context) {
            if document.banner == nil {
                document.banner = StatusIssue(
                    code: StateCode.loginRejected.rawValue,
                    text: Messages.tokenRejectionsUnreadable(for: config))
            }
            keptOut = Set(config.accounts.filter { $0.kind == Kind.token }.map(\.label))
            leaveOut()
            return document
        }
        for index in document.accounts.indices {
            let row = document.accounts[index]
            guard row.kind == Kind.token, row.error == nil, row.state != "ended",
                let account = config.account(row.label),
                probeRejection(context: context, account: account) != nil
            else { continue }
            document.accounts[index].state = "error"
            document.accounts[index].error = StatusIssue(
                code: StateCode.loginRejected.rawValue,
                text: Messages.folderLoginRejected(row.label))
            keptOut.insert(row.label)
        }
        leaveOut()
        return document
    }

    /// True when `state/token-rejections.json` is there but cannot be read as one, so `pick` and
    /// `run` keep every token account out and no rebuild writes it, for `status` and `doctor`.
    public static func tokenRejectionsUnreadable(context: ToolContext) -> Bool {
        !loadRecords(NoFollowReader(root: context.dataRoot), name: rejectionsName).sound
    }

    /// While a probe's rejection of the token or sign-in of `account` stands, the time that counts
    /// as the latest stored reading it saw (`Date.distantPast` for none). `state/current.json`
    /// and the durable rejection file both answer, and either one's rejection stands. A durable
    /// file that is there but cannot be read counts as a rejection (`distantFuture`). Nil
    /// otherwise.
    public static func probeRejection(context: ToolContext, account: Account) -> Date? {
        let reader = NoFollowReader(root: context.dataRoot)
        var found: Date?
        if let data = try? reader.read(folders: Layout.stateFolders, name: currentName),
            let file = try? BoundedJSON.decode(
                CurrentFile.self, from: data, using: EventLog.decoder()),
            file.schemaVersion == CurrentFile.currentSchema, file.isSound,
            let entry = file.accounts[account.label], entry.accountKey == account.accountKey,
            entry.probeError?.code == StateCode.loginRejected.rawValue
        {
            found = entry.lastReadingAt ?? .distantPast
        }
        guard account.kind == Kind.token else { return found }
        let data: Data?
        do {
            data = try reader.read(folders: Layout.stateFolders, name: rejectionsName)
        } catch {
            return .distantFuture
        }
        guard let data else { return found }
        guard
            let file = try? BoundedJSON.decode(
                RejectionsFile.self, from: data, using: EventLog.decoder()),
            file.schemaVersion == 1
        else { return .distantFuture }
        guard let record = file.tokens[account.label], record.accountKey == account.accountKey
        else { return found }
        return max(found ?? .distantPast, record.at)
    }

    /// What a status rebuild does under the data folder (`rebuilt`): it opens the history lock
    /// and the token records lock; reads the config and the files it writes again; reads the
    /// stored readings and the token files; writes `current.json`, `status.json` and the token
    /// rejections over what is in `state/`, rewrites or adds lines to the events record and each
    /// history file there now, and sets a damaged events record aside and starts the history of a
    /// label that has none as new files; and adds lines to the log, which moves to its older copy
    /// when full (`NoFollowWriter.appendRotating`). Its other reads, whether the
    /// launch file a session record names is there and whether a folder account's links are
    /// intact, answer without a refusal for a folder the checks refuse and change nothing, so
    /// they are not in the plan.
    static func rebuildPlan(context: ToolContext) -> NoFollowWriter.Plan {
        typealias Target = NoFollowWriter.Target
        let history = (try? ReadingHistory(context: context).labels()) ?? []
        let targets: [Target] =
            [
                .file(Layout.locksFolders, lockName, [.lock]),
                .file([], ConfigStore.fileName, [.read]),
                .folder(Layout.readingsFolders, [.open]),
                TokenPaths.openTarget,
                .file(Layout.stateFolders, currentName, [.read, .replace]),
                .file(Layout.stateFolders, statusName, [.replace]),
                .file(Layout.stateFolders, rejectionsName, [.read, .replace]),
                .file(Layout.stateFolders, SignInNoticeRecord.fileName, [.read]),
                .file(Layout.locksFolders, recordsLockName, [.lock]),
                .file(
                    Layout.stateFolders, EventLog.fileName, [.read, .replace, .append],
                    readLimit: EventLog.readLimit),
                .folder(Layout.stateFolders, [.create]),
                .folder(ReadingHistory.folders, [.create]),
            ]
            + history.sorted().map {
                Target.file(
                    ReadingHistory.folders, ReadingHistory.fileName($0),
                    [.read, .replace, .append], readLimit: ReadingHistory.readLimit)
            }
            + [
                .file(Layout.logsFolders, Layout.logName, [.append]),
                .file(Layout.logsFolders, NoFollowWriter.olderCopy(of: Layout.logName), [.replace]),
            ]
        return NoFollowWriter.Plan(step: "status rebuild", targets: targets)
    }

    /// Throws the refusal the status rebuild would meet, from the checks of its plan
    /// (`rebuildPlan`), so a folder account's `login` proves the rebuild that records its sign-in
    /// before `claude` starts.
    public static func requireRebuildable(context: ToolContext) throws {
        try NoFollowWriter(root: context.dataRoot).require(rebuildPlan(context: context))
    }

    /// How a rebuild at the end of a command ended.
    public enum RebuildOutcome: Sendable, Equatable {
        /// `state/current.json` was saved.
        case saved
        /// A lock stayed held, so the rebuild saved nothing, or not `state/current.json`.
        case lockBusy
        /// A file could not be written, with the text that names it and the fix. The status may
        /// have been saved without `state/current.json`, or not at all.
        case notSaved(String)
        /// The rebuild failed; the failure is logged.
        case failed
    }

    /// Rebuilds after a command's own work is done. A failure is logged and never changes the
    /// command's output or exit code. Returns whether `state/current.json` was saved.
    @discardableResult
    public static func rebuildQuietly(
        context: ToolContext, observations: StatusObservations = StatusObservations(),
        wasSetUp: Bool = false
    ) -> Bool {
        rebuildOutcome(context: context, observations: observations, wasSetUp: wasSetUp)
            == .saved
    }

    /// `rebuildQuietly`, saying why nothing was saved. `lockWait` is the most it waits for a lock,
    /// at most the usual wait.
    public static func rebuildOutcome(
        context: ToolContext, observations: StatusObservations = StatusObservations(),
        lockWait: TimeInterval? = nil, wasSetUp: Bool = false
    ) -> RebuildOutcome {
        // A folder that an uninstall took is not made again for a status.
        guard Refresher.setupHolds(wasSetUp: wasSetUp, context: context) else {
            return .failed
        }
        return NoFollowWriter.run(context.dataRoot, rebuildPlan(context: context)) {
            // A failure before the saves, such as no config, is no news to the command.
            var saving = false
            do {
                let built = try rebuilt(
                    context: context, observations: observations, now: Date(),
                    lockWait: min(
                        lockWait ?? lockWaitSeconds, CommandDeadline.statusLockWait(context)),
                    onSaving: { saving = true }, wasSetUp: wasSetUp)
                if built?.savedState == true { return .saved }
                if let why = built?.eventsFailure { return .notSaved(why) }
                return .lockBusy
            } catch {
                // A log line would make the folder again after an uninstall took it.
                if ConfigStore(context: context).isSetUp {
                    Self.log(
                        context,
                        "status rebuild failed: \((error as? ToolError)?.message ?? "unknown")")
                }
                return saving ? .notSaved(ToolError.text(of: error)) : .failed
            }
        }
    }

    /// The log line for lines a rewrite dropped because they did not parse: a count, never their
    /// text. A nil label means the events record.
    static func droppedText(_ count: Int, label: String?) -> String {
        let lines = count == 1 ? "1 line" : "\(count) lines"
        let file = label.map { "the history of \($0)" } ?? "the events record"
        return "dropped \(lines) that did not parse from \(file)"
    }

    /// One scrubbed line in `logs/agent-balancer.log`. `held` is the history lock a rebuild holds,
    /// which orders the log's writers: only with it may a full log move to its older copy first.
    static func log(_ context: ToolContext, _ message: String, held: FileLock? = nil) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = stamp + " " + Display.safe(Scrubber.scrubText(message), limit: 300) + "\n"
        let writer = NoFollowWriter(root: context.dataRoot)
        if held != nil {
            try? writer.appendRotating(
                Data(line.utf8), folders: Layout.logsFolders, name: Layout.logName)
        } else {
            try? writer.append(Data(line.utf8), folders: Layout.logsFolders, name: Layout.logName)
        }
    }
}
