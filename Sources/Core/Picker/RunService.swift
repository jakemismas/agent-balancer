import Foundation

/// What `run` hands the command once the checks pass: the launch line and the argument array.
public struct RunLaunch: Sendable {
    public let label: String
    /// The program to start: `claude`, or `codex` for a Codex account, which has no launch file.
    public let program: Program
    /// The account's kind: only a token account's launch file holds a token.
    public let kind: String
    public let leaseId: String
    /// `--settings` and the launch file, then the person's own arguments. The settings pair comes
    /// first so nothing the person typed can take it or turn it into prompt text. A Codex launch
    /// takes none.
    public let arguments: [String]
    /// The literal launch line: `claude`, `launchArgs`, then the person's arguments. It names the
    /// launch file and never holds a token. Only `run --print-command` has one; it is empty for a
    /// plain `run`.
    public let line: String
    /// The account folder to start `claude` in, for a folder account; nil for the other kinds.
    public let configDir: URL?
    /// What became of the folder's trust, for the person to read before the session starts; nil
    /// when there is nothing to say.
    public let trustLine: String?

    public init(
        label: String, program: Program = .claude, kind: String, leaseId: String,
        arguments: [String], line: String, configDir: URL?, trustLine: String? = nil
    ) {
        self.label = label
        self.program = program
        self.kind = kind
        self.leaseId = leaseId
        self.arguments = arguments
        self.line = line
        self.configDir = configDir
        self.trustLine = trustLine
    }
}

/// The first argument names a `claude` subcommand: `run` starts a session, and such a verb would
/// act on the default login instead.
enum ClaudeSubcommands {
    static let names: Set<String> = [
        "add", "agents", "attach", "auth", "config", "doctor", "install", "kill", "list", "login",
        "logout", "logs", "mcp", "plugin", "plugins", "project", "rc", "remote-control", "remove",
        "respawn", "rm", "serve", "setup-token", "status", "stop", "update", "upgrade", "uninstall",
        "purge", "import", "gateway", "auto-mode", "ultrareview",
    ]

    /// Options that switch hooks off, change which settings files a session reads, or start the
    /// session on claude.ai, in another environment or in the desktop app, where the launch
    /// file's account, token and hooks do not govern it.
    static let refusedOptions: [String] = [
        "--bare", "--safe-mode", "--restricted", "--setting-sources", "--cloud", "--environment",
        "--desktop", "--teleport", "--remote",
    ]

    /// Options that connect the session to claude.ai. No saved vendor page names `--rc`, or says
    /// that such a session runs the account's hooks, so `run` leaves them out and says so.
    static let remoteControlOptions: [String] = ["--remote-control", "--rc"]
}

/// `run`: the recipe of `pick` for a person who names the account (docs/ARCHITECTURE.md sections
/// 4A.2, 4A.5, 5.7 and 5.8). It runs the kind's checks without the reading check, copies the
/// folder's trust, takes a lease and writes one launch file under the pick lock, and starts no
/// session itself. It never opens the default folder's settings file: it uses the verdict a reader
/// saved (`HookRecord.seenVerdict`).
extension PickService {
    /// Quotes one argument for a printed line so it reads back as one literal in a shell. An
    /// argument with a control character is written in `$'...'` form, so the line is display-safe
    /// too. The tool never hands the line to a shell.
    static func shellQuote(_ text: String) -> String {
        let plain = text.range(of: #"\A[A-Za-z0-9_@%+=:,./-]+\z"#, options: .regularExpression)
        if plain != nil { return text }
        if Display.safe(text, limit: Int.max) == text {
            return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        var out = "$'"
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\\": out += "\\\\"
            case "'": out += "\\'"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default:
                if Display.safe(String(scalar)) == String(scalar) {
                    out.unicodeScalars.append(scalar)
                } else if scalar.value < 0x80 {
                    out += String(format: "\\x%02x", scalar.value)
                } else if scalar.value <= 0xFFFF {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out += String(format: "\\U%08x", scalar.value)
                }
            }
        }
        return out + "'"
    }

    static func hasSettingsFlag(_ arguments: [String]) -> Bool {
        arguments.contains { $0 == "--settings" || $0.hasPrefix("--settings=") }
    }

    /// The refusals that depend on the arguments alone. Nothing is written before they pass.
    static func checkRunArguments(_ arguments: [String]) throws {
        // Every recipe carries exactly one --settings, so the person's own would be a second one.
        if hasSettingsFlag(arguments) {
            throw ToolError(
                "Pass no --settings to run. It adds the account's own settings file itself.")
        }
        for option in arguments {
            func named(_ list: [String]) -> Bool {
                list.contains { option == $0 || option.hasPrefix($0 + "=") }
            }
            if named(ClaudeSubcommands.refusedOptions) {
                throw ToolError(
                    "run keeps the account's hooks on, so it refuses '\(Display.safe(option, limit: 32))'."
                )
            }
            if named(ClaudeSubcommands.remoteControlOptions) {
                throw ToolError(
                    "run does not start Remote Control with '\(Display.safe(option, limit: 32))': it connects the session to claude.ai, and run cannot show that the account's hooks and token still govern it there."
                )
            }
        }
        // A leading global option moves the subcommand to a later operand, so every operand counts.
        if let verb = arguments.first(where: { ClaudeSubcommands.names.contains($0) }) {
            throw ToolError(
                "run starts a session, and '\(verb)' is a claude command. Start with an option or a longer prompt. For a chat with that name, write `--resume=\(Display.safe(verb, limit: 32))`."
            )
        }
    }

    /// A line that is printed must not carry a token-shaped argument back to the screen.
    static func checkPrintableArguments(_ arguments: [String]) throws {
        if arguments.contains(where: { Scrubber.tokenPass($0) != $0 }) {
            throw ToolError("An argument looks like a token, so no line is printed for it.")
        }
    }

    /// The printed launch line is typed as a literal, so every argument must be plain or fit in
    /// single quotes.
    static func checkTypedArguments(_ arguments: [String]) throws {
        if arguments.contains(where: { Display.safe($0, limit: Int.max) != $0 }) {
            throw ToolError(
                "An argument holds a control or other non-display character, so no line is printed for it. Run the command without --print-command to pass it to claude."
            )
        }
    }

    private func checkedAccount(label: String, arguments: [String]) throws -> (Config, Account) {
        let config = try ConfigStore(context: context).loadRequired()
        guard ConfigValidator.isValidLabel(label),
            let account = config.account(label)
        else { throw ToolError(Messages.noAccountLabelled(label)) }
        switch account.resolvedEngine {
        case Engine.claude:
            try Self.checkRunArguments(arguments)
        case Engine.codex:
            // A launch takes no table arguments, and none from a person or a file.
            if !arguments.isEmpty {
                // Plain `codex` would use the first account's sign-in, not this folder's.
                if account.kind == Kind.folder {
                    throw ToolError(
                        "run starts Codex with no arguments. To pass any, run `agent-balancer run --print-command \(label)` and add them to the line it prints."
                    )
                }
                throw ToolError(
                    "run starts Codex with no arguments. Start `codex` yourself to pass any.")
            }
        default:
            throw ToolError(
                "'\(Display.safe(label, limit: 32))' is an account of an engine `run` does not start."
            )
        }
        return (config, account)
    }

    /// The line to type in your own terminal, for a chat shell. It reads the config and nothing
    /// else: no token, no settings file, no lease, no launch file, no process.
    public func chatShellLine(label: String, arguments: [String], reportLimit: Bool = false) throws
        -> String
    {
        _ = try checkedAccount(label: label, arguments: arguments)
        try Self.checkPrintableArguments(arguments)
        let rest =
            arguments.isEmpty ? "" : " -- " + arguments.map(Self.shellQuote).joined(separator: " ")
        return "agent-balancer run \(label)" + (reportLimit ? " --report-limit" : "") + rest
    }

    /// `printOnly` is a typing caller: the line is typed in a terminal whose environment this tool
    /// does not control, so the ambient rule and the inherited token or key rule apply as for a
    /// typed `pick`, and so does its refusal of a binary the runner refuses.
    public func prepareRun(label: String, arguments: [String], printOnly: Bool = false) throws
        -> RunLaunch
    {
        var left: String?
        do {
            return try prepareRun(
                label: label, arguments: arguments, printOnly: printOnly, left: &left)
        } catch {
            // No session follows to say what the copy did to the account's trust.
            guard let left else { throw error }
            throw ToolError.adding(left, to: error)
        }
    }

    /// `left` is set as soon as the copy is made, for a check after it that refuses (`carryTrust`).
    private func prepareRun(
        label: String, arguments: [String], printOnly: Bool, left: inout String?
    ) throws -> RunLaunch {
        let (config, account) = try checkedAccount(label: label, arguments: arguments)
        if account.resolvedEngine == Engine.codex {
            return try prepareCodexRun(account: account, config: config, printOnly: printOnly)
        }
        let runner = ProviderSeam.make(context: context).runner
        let ambient = AmbientState(context.ambient)
        if printOnly {
            try Self.checkHooksOff(ambient)
            try Self.checkStoredLogin(ambient)
            try Self.checkPrintableArguments(arguments)
            try Self.checkTypedArguments(arguments)
            if ambient.key {
                throw ToolError(
                    "A token or API key is set in this shell, so a line typed here would not use '\(label)'. Run `agent-balancer run \(label)` without --print-command."
                )
            }
            // The line starts claude with this account, so a refused binary gets no launch file.
            try runner.checkFound()
        } else {
            _ = try runner.locate()
        }

        let hooks = HookRecord(context: context)
        let seen = hooks.seenVerdict()
        var observations = StatusObservations()
        // The person's child environment drops the protected group, so an ambient folder or key
        // variable cannot change where a started session lands.
        let request = PickRequest(caller: printOnly ? .typed : .launcher)
        if let skip = preSkip(
            account, config: config, request: request,
            prefixlessReason: printOnly ? SessionFolder.prefixlessReason(context: context) : nil,
            settingsIssue: seen.issue, began: clock(), carriesKey: seen.carriesKey, runner: runner,
            observations: &observations)
        {
            if skip.code == .tokenMissing {
                throw ToolError(missingText(label), code: .tokenMissing)
            }
            if skip.code == .loginRejected, account.kind == Kind.token {
                throw ToolError(tokenRejectedText(label), code: .loginRejected)
            }
            if skip.reason == "account ended" {
                throw ToolError(Messages.accountEndedRun(account), code: skip.code)
            }
            throw ToolError(skip.reason, code: skip.code)
        }
        // A run stopped during this wait leaves no launch file and no lease.
        let trust = printOnly ? nil : carryTrust(to: label, config: config)
        left = trust?.left

        // The sign-in check can hang for minutes, so it runs before the pick lock and holds no
        // other launch up. What it judged is checked again under the lock: the account must still
        // be the one checked, which the registry check below covers.
        if Kind.signInChecked.contains(account.kind),
            let issue = Refresher.identityIssue(account: account, runner: runner, now: clock())
        {
            throw ToolError(issue.text, code: issue.code)
        }

        let writer = NoFollowWriter(root: context.dataRoot)
        let lock = try PickLock.take(context: context, wait: lockWaitSeconds)
        defer { lock.release() }

        let now = clock()
        // A rename or an add while this run waited can put another account under the label.
        guard Refresher.registryStillHolds(account, context: context) else {
            throw ToolError(
                "The account labelled '\(Display.safe(label, limit: 32))' changed while this run waited, so nothing was started. Try again."
            )
        }
        // Another command may have recorded the token's rejection while this run waited.
        if account.kind == Kind.token, tokenRejectionStands(account) {
            throw ToolError(tokenRejectedText(label), code: .loginRejected)
        }
        // The settings or the folder's links may have changed while this run waited.
        let again = hooks.seenVerdict()
        if let skip = settingsSkip(
            account, settingsIssue: again.issue, carriesKey: again.carriesKey)
        {
            throw ToolError(skip.reason, code: skip.code)
        }
        let leaseStore = LeaseStore(context: context)
        var leases = try leaseStore.current(now: now, leaseMinutes: config.picker.leaseMinutes)
        let id = freshLeaseId(leases)
        let path = try LaunchFiles.fileURL(context: context, label: label, leaseId: id).path
        // Only a printed line is typed into a shell; `claude` gets the path as one argument.
        var launchArgs: String?
        if printOnly { launchArgs = try Recipe.launchArgs(settingsPath: path) }
        do {
            _ = try LaunchFiles.create(
                context: context, account: account, leaseId: id, caller: .none)
        } catch let error as ToolError where error.code == .tokenMissing {
            throw ToolError(missingText(label), code: .tokenMissing)
        }
        do {
            leases.append(Lease(id: id, label: label, model: "default", at: clock()))
            try leaseStore.save(leases)
        } catch {
            // The lease error comes first, then the launch file the cleanup could not delete.
            if let left = LaunchFiles.discard(
                context: context, label: label, leaseId: id,
                holdsToken: account.kind == Kind.token, command: "run",
                rerun: "agent-balancer run " + (printOnly ? "--print-command " : "") + label)
            {
                throw ToolError.adding(left, to: error)
            }
            throw error
        }
        logPick(
            time: now, model: "default", label: label, leaseId: id, reason: "run by name",
            writer: writer)
        lock.release()
        StatusBuilder.rebuildQuietly(context: context, observations: observations)

        var configDir: URL?
        if account.kind == Kind.folder {
            configDir = try FolderPaths.configDir(context: context, label: label)
        }
        var line = ""
        if let launchArgs {
            let prefix = try configDir.map { try Recipe.launchPrefix(configDir: $0.path) } ?? ""
            line =
                prefix
                + (["claude", launchArgs] + arguments.map(Self.shellQuote)).joined(separator: " ")
        }
        return RunLaunch(
            label: label, program: .claude, kind: account.kind, leaseId: id,
            arguments: ["--settings", path] + arguments, line: line, configDir: configDir,
            trustLine: trust?.line)
    }

    /// What `run` says when the token of `label` cannot be used: what keeps it from use when that
    /// names a fix, such as a refused token folder, else the `token_missing` text.
    func missingText(_ label: String) -> String {
        TokenStore.blockedText(context: context, label: label) ?? Messages.tokenMissing(label)
    }

    /// What `run` says when a probe's rejection keeps a token account out: while the durable
    /// rejections cannot be read, that file's fix, since signing in again changes nothing then.
    func tokenRejectedText(_ label: String) -> String {
        StatusBuilder.tokenRejectionsUnreadable(context: context)
            ? Messages.tokenRejectionsUnreadable : Messages.folderLoginRejected(label)
    }

    /// Copies the current folder's trust to the account `label` before its session starts, and
    /// returns the one line `run` shows: what was copied, or why it was not and what Claude Code
    /// does next. `left` is what a refusal after the copy says instead, nil when no change to the
    /// account's trust is known. Nil when there is nothing to say: the account trusts the folder
    /// already, no other account keeps a trust list of its own, or the folder's trust is never copied.
    /// No failure stops the session, so it throws nothing. It is private so that no pick can call it.
    private func carryTrust(to label: String, config: Config) -> (line: String, left: String?)? {
        do {
            let carry = TrustCarry(context: context, config: config)
            guard try carry.hasOthers(than: label) else { return nil }
            let outcome = try carry.ensure(label)
            let text = outcome.text(for: label)
            return outcome == .already ? nil : (text, text)
        } catch is TrustCarry.NeverCopied {
            return nil
        } catch let error as TrustCarry.NotCopied {
            return (
                "Warning: \(error.reason) \(error.next)",
                error.landed ? "Warning: " + ToolError.text(of: error) : nil
            )
        } catch {
            return ("Warning: " + ToolError.text(of: error), nil)
        }
    }

    /// Drops the launch file and the lease of a run whose session could not be started, so no
    /// token copy is left behind. Returns what `run` adds to its error when the launch file is
    /// still there or cannot be checked, or nil when it is gone.
    @discardableResult
    public func abandon(_ launch: RunLaunch) -> String? {
        // A Codex launch has no launch file, only a lease.
        func discard() -> String? {
            if launch.program != .claude { return nil }
            return LaunchFiles.discard(
                context: context, label: launch.label, leaseId: launch.leaseId,
                holdsToken: launch.kind == Kind.token, command: "run",
                rerun: "agent-balancer run \(launch.label)")
        }
        let writer = NoFollowWriter(root: context.dataRoot)
        guard
            let lock = try? writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.pickLockName, wait: lockWaitSeconds)
        else { return discard() }
        defer { lock.release() }
        let left = discard()
        let store = LeaseStore(context: context)
        let minutes = (try? ConfigStore(context: context).loadRequired().picker.leaseMinutes) ?? 0
        if minutes > 0, let open = try? store.current(now: clock(), leaseMinutes: minutes) {
            try? store.save(open.filter { $0.id != launch.leaseId })
        }
        return left
    }

    /// What `run` throws when `claude` could not be started: `error`, then what keeps the launch
    /// file there when `abandon` could not delete it, so the start error comes first.
    public func abandoned(_ launch: RunLaunch, after error: Error) -> Error {
        guard let left = abandon(launch) else { return error }
        return ToolError.adding(left, to: error)
    }
}
