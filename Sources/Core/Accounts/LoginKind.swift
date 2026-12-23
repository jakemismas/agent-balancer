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
                    check.issues.append(
                        Issue(
                            .wrongAccount, .error,
                            Messages.wrongAccount(account.label, kind: account.kind)))
                }
            } else {
                check.issues.append(Issue(.checkFailed, .error, Messages.signInEmailMissing))
            }
        }
        if let expected = account.expectedPlanTier, status.planTier != expected {
            let text = PlanChange.text(seen: status.planTier, for: account)
            check.issues.append(Issue(.planChanged, .error, text))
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
        TimeFormat.string(date, "MMM d", in: LocalTime.zone)
    }
}

/// `config set <label> plan`: a person accepts the plan the last sign-in check saw.
public enum PlanChange {
    /// The `plan_changed` text after a check that read `seen`. It names the accept command only
    /// where `requireSeen` can take a plan.
    static func text(seen: String?, for account: Account) -> String {
        if account.endingSoon == true { return Messages.planDiffers }
        return seen == nil ? Messages.planNotRead : Messages.planChanged
    }

    /// What the last checks of `account` recorded in `state/current.json`, or nil. The status row
    /// is not enough: it hides the plan after any failed probe, and shows one error of several.
    public static func lastCheck(of account: Account, context: ToolContext) -> CurrentEntry? {
        let reader = NoFollowReader(root: context.dataRoot)
        guard
            let data = try? reader.read(
                folders: Layout.stateFolders, name: StatusBuilder.currentName),
            let file = try? BoundedJSON.decode(
                CurrentFile.self, from: data, using: EventLog.decoder()),
            file.schemaVersion == CurrentFile.currentSchema, file.isSound
        else { return nil }
        return file.accounts.values.first { $0.accountKey == account.accountKey }
    }

    /// The seen plan a person can accept for `account`, or nil.
    public static func seen(for account: Account, in entry: CurrentEntry?) -> String? {
        guard let plan = entry?.planTier,
            (try? requireSeen(plan, for: account, in: entry)) != nil
        else { return nil }
        return plan
    }

    /// The refusals that `plan <plan>` and `plan none` share. Returns the safe label and the
    /// entry of the check made for the account's current email.
    private static func requireAcceptable(
        _ account: Account, in entry: CurrentEntry?
    ) throws -> (String, CurrentEntry?) {
        guard account.resolvedEngine == Engine.claude else {
            throw ToolError("plan applies only to Claude Code accounts.")
        }
        let label = Display.safe(account.label)
        func refusal(_ text: String) -> ToolError { ToolError(text + " Nothing was changed.") }
        guard Kind.signInChecked.contains(account.kind) else {
            throw refusal("'\(label)' is a token account, which reports no plan.")
        }
        guard account.endingSoon != true else {
            throw refusal(
                "'\(label)' is marked as ending soon, so a plan change ends it. If you keep the account, run `agent-balancer config set \(label) ending-soon false` first."
            )
        }
        guard account.expectedPlanTier != nil else {
            throw refusal(
                "No plan is recorded for '\(label)' yet, so there is no change to accept. `agent-balancer refresh` records it."
            )
        }
        // A check made for the email the account had before counts for nothing now.
        let entry = entry?.emailDigest == account.emailDigest ? entry : nil
        let codes = [entry?.authError?.code, entry?.probeError?.code]
        guard !codes.contains(StateCode.wrongAccount.rawValue) else {
            throw refusal(
                "The last check of '\(label)' found another account signed in. Sign in to the right one, run `agent-balancer refresh --force`, then `agent-balancer status`, then try again."
            )
        }
        guard !codes.contains(StateCode.loginRejected.rawValue) else {
            throw refusal(
                "The sign-in of '\(label)' was rejected at its last check. Sign in again as its row says, then try again."
            )
        }
        return (label, entry)
    }

    /// Throws unless `shown`, the plan the person was shown, is the plan the last sign-in check of
    /// `account` saw and is not the recorded one. `entry` is `lastCheck`, whose plan comes only
    /// from a check that placed the account's own sign-in. No text names a plan, because a refusal
    /// goes to standard error.
    public static func requireSeen(
        _ shown: String, for account: Account, in entry: CurrentEntry?
    ) throws {
        let (label, entry) = try requireAcceptable(account, in: entry)
        func refusal(_ text: String) -> ToolError { ToolError(text + " Nothing was changed.") }
        let expected = account.expectedPlanTier
        guard let seen = entry?.planTier else {
            throw refusal(
                "The last sign-in check of '\(label)' gave no plan. Run `agent-balancer status`, then try again."
            )
        }
        guard seen != expected else {
            throw refusal(
                "The plan of '\(label)' has not changed. If its row still shows a change, run `agent-balancer status`."
            )
        }
        guard seen == shown else {
            throw refusal(
                "The last sign-in check of '\(label)' saw another plan than the one you named. `agent-balancer config show --emails` shows it beside the recorded one."
            )
        }
    }
    /// Throws unless the last check of `account` stored `plan_changed` and read no plan. A check
    /// that failed or timed out leaves no plan either, so a missing plan alone is not enough.
    public static func requireNotRead(for account: Account, in entry: CurrentEntry?) throws {
        let (label, entry) = try requireAcceptable(account, in: entry)
        func refusal(_ text: String) -> ToolError { ToolError(text + " Nothing was changed.") }
        guard entry?.planTier == nil else {
            throw refusal(
                "The last check of '\(label)' read a plan, so it is not forgotten. Accept it with `agent-balancer config set \(label) plan <plan>`, or run `agent-balancer status`, then try again."
            )
        }
        let codes = [entry?.authError?.code, entry?.probeError?.code]
        guard codes.contains(StateCode.planChanged.rawValue) else {
            throw refusal(
                "The last check of '\(label)' did not find a plan change with no plan read. Run `agent-balancer status`, then try again."
            )
        }
    }
}
