import ArgumentParser
import Core
import Foundation

struct LoginCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "login",
        abstract: "Sign a token or folder account in. A token is never shown.",
        discussion:
            "A token account runs `claude setup-token`: the browser opens and you approve there. With --paste, you run it yourself and paste the token at a hidden prompt. A folder account starts `claude` in its own folder, or with --browser runs `claude auth login` there. A Codex folder account runs `codex login` in its own folder, which signs in the way Codex's own login does."
    )

    @Argument(help: "The label of a token or folder account.") var label: String

    @Flag(name: .long, help: "Paste a token from `claude setup-token` at a hidden prompt.")
    var paste = false

    @Flag(
        name: .long, help: "Folder account: sign in through the browser with `claude auth login`.")
    var browser = false

    /// What `login` says of an account that signs in with its own vendor's program, naming the
    /// account's engine, the program's sign-in and the refresh that reads it afterwards.
    static func ownSignIn(_ account: Account) -> String {
        let safe = Display.safe(account.label)
        switch account.resolvedEngine {
        case Engine.codex:
            return
                "'\(safe)' is a Codex account. Sign in with `codex login` in Terminal, then run `agent-balancer refresh`."
        case Engine.antigravity:
            // Google documents `agy login` on antigravity.google/docs/cli/reference.
            return
                "'\(safe)' is an Antigravity account. Sign in with `agy login` in Terminal; once a tested agy version is recorded, `agent-balancer refresh --engine antigravity` reads it."
        default:
            return
                "'\(safe)' is an account of \(Display.safe(account.resolvedEngine, limit: 32)), which signs in with its own program."
        }
    }

    func run() throws {
        let context = try ToolContext.current()
        try Shared.requireOwnTerminal(context)
        let store = ConfigStore(context: context)
        let before = try store.loadRequired()
        guard let account = before.account(label) else {
            throw ToolError(Messages.noAccountLabelled(label))
        }
        guard account.resolvedEngine == Engine.claude else {
            guard account.resolvedEngine == Engine.codex, account.kind == Kind.folder else {
                throw ToolError(Self.ownSignIn(account))
            }
            guard !paste, !browser else {
                throw ToolError(
                    "--paste and --browser are for Claude Code accounts. A Codex folder account signs in through Codex's own login."
                )
            }
            try loginCodexFolder(context, account: account)
            return
        }
        if account.kind == Kind.folder {
            guard !paste else {
                throw ToolError("--paste is for token accounts. A folder account signs in itself.")
            }
            try loginFolder(context, account: account)
            return
        }
        guard account.kind == Kind.token else {
            throw ToolError(
                "'\(Display.safe(label))' is not a token or folder account. Sign in to it with `claude auth login`, then run `agent-balancer refresh`."
            )
        }
        guard !browser else {
            throw ToolError("--browser is for folder accounts. A token account uses setup-token.")
        }

        func saved(_ captured: TokenCapture.Result) {
            print("Saved the token for '\(Display.safe(label))'.")
            if captured.replaced {
                print(
                    "Rewrote \(captured.launchFilesRewritten) launch files with the new token. The old token may keep working until its year ends, because no way to cancel one is documented."
                )
            }
        }
        let outcome: TokenLogin.Outcome
        if paste {
            // A piped token would sit in the command text of whatever fed it.
            try Shared.requireTerminal()
            outcome = try TokenLogin.paste(context: context, label: label, saved: saved)
        } else {
            outcome = try TokenLogin.signIn(
                context: context, label: label, runner: ProviderSeam.make(context: context).runner,
                announce: {
                    print("Opening the browser. Approve the sign-in there. The token is not shown.")
                    fflush(stdout)
                }, saved: saved)
        }

        // Each is the tool's own text, so a list of launch files in one prints whole.
        for text in outcome.unfinished { print("Error: " + Display.safe(text, limit: Int.max)) }
        var failed = !outcome.unfinished.isEmpty
        // A token the service rejects may need a new sign-in, which the rejection's text says.
        var rejected = false
        let result = outcome.firstCheck
        switch result.status {
        case .probed(let reading), .fresh(let reading), .usedStored(let reading):
            print("First check: \(RefreshCommand.summary(reading, prefix: "read"))")
        case .failed(let issue):
            let shown = TokenLogin.afterSave(issue, label: label)
            print(
                "First check failed. Error \(shown.code.rawValue): "
                    + Display.safe(shown.text, limit: Shared.issueLimit))
            failed = true
            rejected = issue.code == .loginRejected
        case .notStarted, .notShared:
            print("First check did not run.")
            failed = true
        }
        if !failed, let warning = result.duplicate.issue {
            print(Shared.line(warning))
        }
        if failed {
            if !rejected { print(Messages.tokenSavedNoSignIn(label)) }
            throw ExitCode.failure
        }
    }

    // MARK: Codex folder accounts

    /// `codex login` in the account's own folder. The sign-in is Codex's, so the tool reads
    /// nothing of it; the next refresh reads the account's usage.
    private func loginCodexFolder(_ context: ToolContext, account: Account) throws {
        let safe = Display.safe(label, limit: 32)
        // The folder is checked before the message, so a refusal starts nothing.
        _ = try CodexFolder.usableHome(context: context, label: label)
        print("Starting Codex's own login in the folder of '\(safe)'. Finish the sign-in there.")
        fflush(stdout)
        let done = try CodexSignIn.login(
            context: context, account: account, runner: CodexRunner(context: context))
        Shared.rebuildStatus(context)
        if let left = done.readingLeft {
            print("Error: The stored reading of '\(safe)' could not be deleted. " + left)
        }
        guard done.status == 0 else {
            print(
                "Codex's login ended with status \(done.status), so '\(safe)' may not be signed in."
            )
            throw ExitCode.failure
        }
        if done.readingLeft != nil { throw ExitCode.failure }
        print("Codex's login finished. Next, run `agent-balancer refresh` to read its usage.")
    }

    // MARK: Folder accounts

    /// The way out when the expected email, not the sign-in, is the mistake.
    static func wrongEmail(_ label: String) -> String {
        "If the expected email is wrong, run `agent-balancer config set \(Display.safe(label, limit: 32)) email <address>`."
    }

    /// What to do in a folder that holds another account's sign-in. Only a person can tell whose
    /// its chats are, so a folder that may hold some is signed out by hand first. The email is in
    /// doubt only while no check has confirmed it.
    private static func wayBack(_ label: String, chats: Bool, emailInDoubt: Bool) -> String {
        let safe = Display.safe(label, limit: 32)
        let login = "`agent-balancer login \(safe) --browser`"
        let steps =
            chats
            ? "If the chats in the folder belong to the expected account, sign the folder out with `CLAUDE_CONFIG_DIR=~/.agent-balancer/accounts/\(safe)/.claude claude auth logout`, then run \(login)."
            : "Run \(login) to sign the expected account back in."
        return emailInDoubt ? steps + " " + wrongEmail(label) : steps
    }

    /// True when the end is more than a day later, so two readings of one sign-in never count.
    private static func endMoved(from before: Date?, to after: Date?) -> Bool {
        guard let before, let after else { return false }
        return after.timeIntervalSince(before) > 86_400
    }

    private func loginFolder(_ context: ToolContext, account: Account) throws {
        let safe = Display.safe(label, limit: 32)
        let folder = try FolderPaths.configDir(context: context, label: label)
        switch FolderPaths.state(context: context, label: label) {
        case .ready: break
        case .missing:
            throw ToolError(FolderPaths.missingText(label), code: .checkFailed)
        case .refused:
            throw ToolError(
                FolderPaths.refusalText(context: context, label: label), code: .checkFailed)
        }
        // A folder that is not linked would run with none of the shared hooks.
        switch Verifier.linkFacts(context: context, label: label).verdict {
        case .notLinked:
            throw ToolError(
                "'\(safe)' is not linked. Run `agent-balancer link \(label)` in Terminal first.",
                code: .notLinked)
        case .broken, .olderTarget:
            throw ToolError(Messages.linkBroken(label))
        case .unresolved(let name):
            throw ToolError(Messages.unresolvedItem(label, name))
        case .refused(let text), .unchecked(let text):
            throw ToolError(text, code: .checkFailed)
        case .ok: break
        }
        let runner = ProviderSeam.make(context: context).runner
        let wasSignedIn: Bool
        let rejected: Bool
        let renews: Bool
        let wasExpected: Bool
        let wasOther: Bool
        let endBefore: Date?
        let readBegan = Date()
        switch AuthStatusReader.read(runner: runner, configDir: folder) {
        case .failed(let issue):
            throw ToolError(issue.text)
        case .status(let status):
            let found = FolderKind.evaluate(
                status, account: account, folder: folder, now: readBegan)
            let observed = AuthObservation(found, now: readBegan)
            wasSignedIn = status.loggedIn
            wasExpected = observed.seen == .signedIn
            wasOther = observed.seen == .otherAccount
            endBefore = status.loginExpiresAt
            // A sign-in the last probe found rejected is signed in again, not refused. Over
            // another account's sign-in that holds only while a recorded plan shows that the
            // expected account is the one here: a new email clears the plan and keeps the rejection.
            rejected =
                wasSignedIn
                && StatusBuilder.probeFoundSignInRejected(context: context, account: account)
                && (observed.seen != .otherAccount || account.expectedPlanTier != nil)
            // The status names this command near the end, which using Claude Code never moves.
            renews =
                wasExpected
                && found.issues.contains { $0.code == .loginExpiring }
            // The expected account goes over another one's sign-in only while no chat is here. A
            // recorded plan is no proof of whose they are: an email edited by hand keeps it.
            let replaceable = observed.seen == .otherAccount && !FolderPaths.mayHoldChats(folder)
            // Without --browser, `claude` would open on the other account.
            guard !wasSignedIn || rejected || renews || (replaceable && browser) else {
                // The sign-in it just read is recorded as any check is, so the status shows it.
                var observations = StatusObservations()
                observations.auth[label] = observed
                Shared.rebuildStatus(context, observations: observations)
                guard observed.seen == .otherAccount else {
                    throw ToolError(
                        "'\(safe)' is already signed in. \(Messages.oneAccountPerFolder)")
                }
                let found =
                    replaceable
                    ? "is signed in to another account."
                    : "is signed in to another account and may hold its chats. \(Messages.oneAccountPerFolder)"
                let next = Self.wayBack(
                    label, chats: !replaceable, emailInDoubt: account.expectedPlanTier == nil)
                throw ToolError("'\(safe)' \(found) \(next)")
            }
        }
        // The plan saved after the sign-in takes the pick lock and meets every folder account's
        // checks, so they run first, through the call the save's own checks use.
        try TokenAccounts.requireConfigUpdatable(
            context: context, config: try ConfigStore(context: context).loadRequired())
        // The status rebuild that records the sign-in is checked first too.
        try StatusBuilder.requireRebuildable(context: context)
        print(Messages.oneAccountPerFolder)
        var arguments: [String] = []
        if browser {
            arguments = EngineTable.ClaudeCommands.authLogin
            if let email = account.email {
                guard ConfigValidator.isPlainEmail(email) else {
                    throw ToolError(Messages.emailNotPlain(label), code: .checkFailed)
                }
                arguments += ["--email", email]
            }
            print("Signing in through the browser for '\(safe)'.")
        } else {
            // The saved check is used, so this command never opens the settings file. It warns
            // only: a refusal would keep a signed-out account out until the hooks are mended.
            let hooks = HookRecord(context: context)
            if let cause = hooks.seenVerdict().hooksOff {
                print(Messages.loginWithHooksOff(hooks.hooksOffText(cause)))
            }
            print(
                "Starting claude in the folder of '\(safe)'. Type /login, finish the sign-in, then exit."
            )
        }
        fflush(stdout)
        let exitStatus = try runner.launchAttached(arguments: arguments, configDir: folder)

        var observations = StatusObservations()
        let now = Date()
        let check: AccountCheck
        switch AuthStatusReader.read(runner: runner, configDir: folder) {
        case .failed(let issue):
            // Every other command records a check that cannot be read, so the row shows it too.
            observations.auth[label] = AuthObservation(
                AccountCheck(issues: [issue], emailDigest: account.emailDigest), now: now)
            Shared.rebuildStatus(context, observations: observations)
            print(Shared.line(issue))
            throw ExitCode.failure
        case .status(let status):
            check = FolderKind.evaluate(status, account: account, folder: folder, now: now)
        }
        var observation = AuthObservation(check, now: now)
        // New only when the folder was signed out before, `claude auth login` finished, the end
        // moved, or another account's sign-in gave way to the expected one: an interactive run
        // that ends cleanly may never have signed in again.
        observation.newSignIn =
            !wasSignedIn || (browser && exitStatus == 0)
            || Self.endMoved(from: endBefore, to: check.loginExpiresAt)
            || (wasOther && observation.seen == .signedIn)
        observations.auth[label] = observation
        Shared.rebuildStatus(context, observations: observations)
        guard check.signedIn else {
            // The row keeps the signed-out check, but its text sends a person to this command.
            if browser, exitStatus != 0, !wasSignedIn {
                print(Shared.line(Issue(.checkFailed, .error, Messages.signInDidNotFinish)))
                throw ExitCode.failure
            }
            print(
                Shared.line(check.issues.first ?? Issue(.loginRejected, .error, "Not signed in.")))
            throw ExitCode.failure
        }
        if let failure = check.issues.first(where: {
            $0.code == .checkFailed && $0.severity == .error
        }) {
            print(Shared.line(failure))
            throw ExitCode.failure
        }
        if let wrong = check.issues.first(where: { $0.code == .wrongAccount }) {
            print(Shared.line(Issue(wrong.code, wrong.severity, Messages.wrongAccountHead)))
            print(Messages.signExpectedBackIn)
            print(
                Self.wayBack(
                    label, chats: FolderPaths.mayHoldChats(folder),
                    emailInDoubt: !wasExpected && account.expectedPlanTier == nil))
            throw ExitCode.failure
        }
        // Signed in before, and this run cannot show a new sign-in: the rejection stands.
        if rejected && !observation.newSignIn {
            print(Shared.line(Issue(.loginRejected, .error, Messages.signInNotRenewed(label))))
            throw ExitCode.failure
        }
        if renews && !observation.newSignIn {
            let text =
                "This run did not show a new sign-in, so the end of the old one has not moved. Run `agent-balancer login \(safe) --browser`."
            print(Shared.line(Issue(.loginExpiring, .error, text)))
            throw ExitCode.failure
        }
        if account.email == nil {
            print("Signed in. No expected email is set for '\(safe)'.")
        } else {
            print("Signed in. The folder holds the expected account.")
        }
        // The first sign-in fixes the plan the account is expected to keep.
        if account.expectedPlanTier == nil, let tier = check.planTier {
            do {
                try Shared.recordExpectedTiers(
                    context: context, tiers: [label: (tier, check.emailDigest)])
            } catch {
                let reason = (error as? ToolError)?.message ?? "the config could not be saved."
                let text = Messages.planNotRecorded(label, reason)
                print(
                    "Error \(StateCode.checkFailed.rawValue): "
                        + Display.safe(text, limit: Shared.issueLimit))
                throw ExitCode.failure
            }
        }
        for issue in check.issues { print(Shared.line(issue)) }
    }
}
