import Core
import Foundation

enum Shared {
    /// Records the plan of an account that has none yet, from a check that placed its expected
    /// sign-in. A plan already recorded is never changed, and a check made for another email or
    /// account (`AccountCheck.emailDigest`) records nothing.
    static func recordExpectedTiers(
        context: ToolContext, tiers: [String: (tier: String, emailDigest: String?)]
    ) throws {
        guard !tiers.isEmpty else { return }
        try TokenAccounts.updateConfig(context: context) { config in
            for (label, found) in tiers {
                if let index = config.accounts.firstIndex(where: { $0.label == label }),
                    config.accounts[index].expectedPlanTier == nil,
                    found.emailDigest == config.accounts[index].emailDigest
                {
                    config.accounts[index].expectedPlanTier = found.tier
                }
            }
        }
    }

    /// What a command about a Claude Code folder account's links says of a Codex folder account,
    /// which has none.
    static func claudeFolderOnly(_ label: String) -> String {
        "'\(Display.safe(label, limit: 32))' is a Codex account. This command is for a Claude Code folder account only."
    }

    /// The Claude Code folder account a command was given, or its refusal.
    static func claudeFolderAccount(_ label: String, in config: Config) throws -> Account {
        guard ConfigValidator.isValidLabel(label), let account = config.account(label),
            account.kind == Kind.folder
        else { throw ToolError(Messages.noFolderAccount(label)) }
        guard account.resolvedEngine == Engine.claude else {
            throw ToolError(claudeFolderOnly(label))
        }
        return account
    }

    /// What `verify` and `doctor` say about an account's shared sessions, or nil when it shares
    /// none.
    static func sharingLine(_ context: ToolContext, _ label: String) -> String? {
        if let warning = Verifier.sessionsWarning(context: context, label: label) {
            return line(warning)
        }
        let link = SessionsLink(context: context)
        if link.isShared(label) { return "sessions: shared with the default folder" }
        return link.unlistedNote(label).map {
            "sessions: " + Display.safe($0, limit: issueLimit)
        }
    }

    /// What a command that ended an account's sharing adds: whose chats still reach each other,
    /// while another account shares, and the folders still set aside in the account's folder.
    static func sharingEndedLines(_ context: ToolContext, _ label: String) -> [String] {
        let link = SessionsLink(context: context)
        let kept = (try? link.foldersSetAside(label)).flatMap(Messages.sessionsFoldersKept)
        return [link.anotherShares(than: label) ? Messages.sharingStays : nil, kept].compactMap {
            $0
        }
    }

    /// Consent commands refuse in a chat shell, and below a chat program that dropped the variable.
    /// A kernel that gives no answer about the programs above lets the command go on: refusing
    /// would lock out every shell started under a program that was replaced while it ran. The
    /// message never suggests unsetting a variable.
    static func requireOwnTerminal(_ context: ToolContext) throws {
        try requireNoChatVariable(context)
        #if !README_CAPTURE
            if ConsentCaller.look() == .chat { throw ToolError(Messages.startedByChat) }
        #endif
    }

    private static func requireNoChatVariable(_ context: ToolContext) throws {
        if context.inChatShell { throw ToolError(Messages.chatShellRefusal) }
    }

    /// Who asked for a change that `requirePerson` let through.
    enum Asker {
        /// The menu bar app, which showed its own confirmation.
        case app
        /// Someone at a terminal, who is still to be asked.
        case terminal
    }

    /// For a change that widens what chats can reach. It refuses a chat it can recognize, by the
    /// variable or by the programs that started the tool, and then any caller that is neither the
    /// menu bar app nor at a terminal. It is advisory against code that runs as the user
    /// (docs/ARCHITECTURE.md section 5.1).
    static func requirePerson(_ context: ToolContext) throws -> Asker {
        try requireNoChatVariable(context)
        switch ConsentCaller.look() {
        case .chat: throw ToolError(Messages.startedByChat)
        case .unknown: throw ToolError(Messages.callerUnknown)
        case .menuApp: return .app
        case .other:
            try ConsentTerminal.require(message: Messages.needsPersonOrApp)
            return .terminal
        }
    }

    /// Applying a change needs a person at a terminal to type the answer back.
    static func requireTerminal(
        isTerminal: @Sendable () -> Bool = ConsentTerminal.standardInputIsTerminal
    ) throws {
        try ConsentTerminal.require(isTerminal: isTerminal)
    }

    /// Where the text of an account's error or warning is cut. It holds paths and labels only, so
    /// the longest folder text, at a 32-character label, prints whole.
    static let issueLimit = 1200

    static func line(_ issue: Issue) -> String {
        let tag = issue.severity == .error ? "Error" : "Warning"
        return "\(tag) \(issue.code.rawValue): \(Display.safe(issue.text, limit: issueLimit))"
    }

    /// Prompts on the terminal and returns the typed line, or nil at end of input.
    static func ask(_ prompt: String) -> String? {
        print(prompt, terminator: "")
        fflush(stdout)
        return readLine()?.trimmingCharacters(in: .whitespaces)
    }

    /// Ends a command that wrote under the data folder: rebuilds `state/status.json`. A failure is
    /// logged and never changes the command's exit code. With `warn`, a rebuild that saved
    /// nothing prints a warning line, so a caller can tell a skipped rebuild from a finished one.
    /// The outcome is returned for the one command, `refresh`, whose purpose is the status.
    @discardableResult
    static func rebuildStatus(
        _ context: ToolContext, observations: StatusObservations = StatusObservations(),
        warn: Bool = false
    ) -> StatusBuilder.RebuildOutcome {
        let outcome = StatusBuilder.rebuildOutcome(context: context, observations: observations)
        if warn && outcome == .lockBusy { print("Warning: " + Messages.statusNotRebuilt) }
        return outcome
    }
}
