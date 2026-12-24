import ArgumentParser
import Core
import Foundation

struct DoctorCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "doctor", abstract: "Check the setup and each account's sign-in state.")

    /// What reads another engine's account: Antigravity only its own refresh, once a version of
    /// it is tested.
    static func readLine(_ account: Account) -> String {
        guard account.resolvedEngine == Engine.antigravity else {
            return "`agent-balancer refresh` reads it"
        }
        return EngineTable.antigravity.testedVersions == nil
            ? Messages.antigravityWaits : "`agent-balancer refresh --engine antigravity` reads it"
    }

    /// What to do when the stored reading of another engine's account holds a program version
    /// outside the tested window. A reading that cannot be read says nothing.
    static func untestedVersionLine(_ account: Account, context: ToolContext) -> String? {
        guard let spec = EngineTable.spec(for: account.resolvedEngine),
            let window = spec.testedVersions,
            let reading = try? ReadingStore(context: context).load(label: account.label)
        else { return nil }
        let low = window.lowerBound.parts
        let high = window.upperBound.parts
        let tested =
            low.prefix(2) == high.prefix(2)
            ? low.prefix(2).map(String.init).joined(separator: ".")
            : low.map(String.init).joined(separator: ".") + " to "
                + high.map(String.init).joined(separator: ".")
        // A reading with no version the tool can parse is as untested as one outside the window.
        guard let text = reading.vendorVersion, let version = VendorVersion(text) else {
            return Messages.doctorEngineVersionUnknown(
                engine: account.resolvedEngine, program: spec.program.rawValue, tested: tested)
        }
        guard !window.contains(version) else { return nil }
        if version < window.lowerBound {
            return Messages.doctorEngineVersionOlder(
                engine: account.resolvedEngine, version: text, tested: tested,
                refresh: EngineStatus.refreshCommand(spec))
        }
        return Messages.doctorEngineVersionUntested(
            engine: account.resolvedEngine, version: text, tested: tested)
    }

    /// What a token account's stored state says: a rejection the service gave, or a token that is
    /// not saved. Nil when neither stands.
    static func tokenProblemLine(_ account: Account, context: ToolContext) -> String? {
        // An unreadable file stands for every token, so no line says that this one was rejected.
        if !StatusBuilder.tokenRejectionsUnreadable(context: context),
            StatusBuilder.probeRejection(context: context, account: account) != nil
        {
            return Shared.line(
                Issue(.loginRejected, .error, Messages.doctorTokenRejected(account.label)))
        }
        guard !TokenStore.isUsable(context: context, label: account.label) else { return nil }
        let text =
            TokenStore.blockedText(context: context, label: account.label)
            ?? Messages.tokenMissing(account.label)
        return Shared.line(Issue(.tokenMissing, .error, text))
    }

    func run() throws {
        let context = try ToolContext.current()
        // Read first, so the scan knows which folders the accounts use; a failed read stops below.
        let loaded = Result { try ConfigStore(context: context).load() }
        // Such a list also stops the reads below, so each one is named first.
        let shared = DoctorChecks.accessListProblems(context: context, config: try? loaded.get())
        for text in shared {
            // Paths and labels only, so the longest line, at a 32-character label, prints whole.
            print("Error: " + Display.safe(text, limit: Shared.issueLimit))
        }
        guard let config = try loaded.get() else {
            print(Messages.notSetUp)
            if !shared.isEmpty { throw ExitCode.failure }
            return
        }
        var failed = !shared.isEmpty
        if let problem = ConfigCommand.sharedKeyProblem(config) {
            print(Shared.line(Issue(.checkFailed, .error, problem)))
            failed = true
        }

        let runner = ProviderSeam.make(context: context).runner
        // The refusal of `claude` that is printed once above, not again under each account.
        var claudeRefusal: String?
        do {
            let exe = try runner.locate()
            print("claude: \(Display.safe(context.display(exe)))")
            if let version = try? runner.run(
                arguments: EngineTable.ClaudeCommands.version, timeout: 30),
                !version.timedOut,
                version.status == 0
            {
                let first =
                    version.stdout.split(separator: "\n").first.map(String.init) ?? "unknown"
                print("version: \(Display.safe(Scrubber.scrubText(first)))")
                if let problem = ClaudeAge.problem(
                    versionLine: first, safeMode: config.probe.safeMode,
                    hasFolderAccount: config.active.accounts.contains {
                        $0.kind == Kind.folder && $0.resolvedEngine == Engine.claude
                    })
                {
                    print(Shared.line(Issue(.checkFailed, .error, problem)))
                    failed = true
                }
            } else {
                print("version: could not be read")
                failed = true
            }
        } catch let error as ToolError {
            print(Shared.line(Issue(.checkFailed, .error, error.message)))
            claudeRefusal = "Check failed: " + error.message
            failed = true
        }

        if !config.probe.safeMode {
            print("Note: probe.safeMode is off, so each probe runs the folder's hooks once.")
        }

        if config.active.accounts.isEmpty { print(Messages.noAccountsSetUp) }

        let now = Date()
        var observations = StatusObservations()
        // While Antigravity is off its account is left out, as status and pick leave it out.
        for account in config.active.accounts {
            print(
                "account \(Display.safe(account.label)) (\(Display.safe(account.kind)), \(Display.safe(account.role)))"
            )
            if let ends = account.endsAt, Refresher.hasEnded(account, now: now) {
                // An ended account is left out of every pick, so its sign-in is not asked about.
                print("  account ended \(Display.safe(ends)), not checked")
                continue
            }
            // Every pick leaves this account out, whatever the sign-in of either says.
            if let other = DoctorChecks.duplicateOf(account, in: config) {
                let text =
                    config.account(other)?.role == Role.main
                    ? Messages.duplicateEmailMainStays(account.label, main: other)
                    : Messages.duplicateEmail(account.label, other: other)
                print("  " + Shared.line(Issue(.duplicateLogin, .error, text)))
                failed = true
            }
            if account.resolvedEngine != Engine.claude {
                // Another engine's sign-in is the vendor's own: its read says what it is.
                print("  engine: \(Display.safe(account.resolvedEngine))")
                if account.resolvedEngine == Engine.codex {
                    // Only the lookup of the program: no session of it starts here.
                    do {
                        let exe = try CodexRunner(context: context).locate()
                        print("  codex: \(Display.safe(context.display(exe)))")
                    } catch let error as ToolError {
                        print("  " + Shared.line(Issue(.checkFailed, .error, error.message)))
                        failed = true
                    }
                    // The same reason a pick and a run refuse the account for, unless the access list
                    // scan above already named this folder.
                    if account.kind == Kind.folder,
                        !shared.contains(where: { $0.contains("engines/codex/\(account.label)") }),
                        let reason = CodexFolder.unusableReason(
                            context: context, label: account.label)
                    {
                        print("  " + Shared.line(Issue(.checkFailed, .error, reason)))
                        failed = true
                    }
                }
                print("  sign-in: not checked here; " + Self.readLine(account))
                if let line = Self.untestedVersionLine(account, context: context) {
                    print("  " + line)
                }
                continue
            }
            guard let handler = AccountKinds.handler(for: account.kind) else {
                if account.kind == Kind.token,
                    let line = Self.tokenProblemLine(account, context: context)
                {
                    print("  " + line)
                    failed = true
                    continue
                }
                print("  sign-in: not checked in this version")
                continue
            }
            let began = Date()
            let check = handler.check(account: account, runner: runner, now: began)
            if Kind.signInChecked.contains(account.kind) {
                observations.auth[account.label] = AuthObservation(check, now: began)
            }
            if check.signedIn {
                print("  sign-in: signed in")
                if let expires = check.loginExpiresAt {
                    print("  login expires: \(LoginKind.shortDate(expires))")
                }
            }
            for issue in check.issues where issue.text != claudeRefusal {
                print("  " + Shared.line(issue))
            }
            if check.hasError { failed = true }
            if account.kind == Kind.folder {
                switch Verifier.linkFacts(context: context, label: account.label).verdict {
                case .ok:
                    print("  links: intact")
                case .notLinked:
                    print(
                        "  "
                            + Shared.line(
                                Issue(.notLinked, .error, Messages.notLinked(account.label))))
                    failed = true
                case .broken(let detail):
                    // A repair cannot fix a settings file that cannot be seen, and its own line says so.
                    let unseen = HookRecord.isPathProblem(
                        kind: HookRecord(context: context).currentState().kind)
                    if Verifier.linkFacts(context: context, label: account.label).sharesSettings,
                        unseen
                    {
                        failed = true
                        break
                    }
                    print(
                        "  "
                            + Shared.line(
                                Issue(
                                    .settingsChanged, .error,
                                    Messages.linkBroken(account.label) + " "
                                        + Display.safe(detail, limit: 120))))
                    failed = true
                case .olderTarget(let name):
                    print(
                        "  "
                            + Shared.line(
                                Issue(
                                    .settingsChanged, .error,
                                    Messages.linkBroken(account.label) + " "
                                        + Messages.olderTargetDetail(name))))
                    failed = true
                case .unresolved(let name):
                    print(
                        "  "
                            + Shared.line(
                                Issue(
                                    .settingsChanged, .error,
                                    Messages.unresolvedItem(account.label, name))))
                    failed = true
                case .unchecked(let text):
                    print("  " + Shared.line(Issue(.checkFailed, .error, text)))
                    failed = true
                case .refused:
                    // The sign-in check above already named the folder and its fix.
                    failed = true
                }
                if let line = Shared.sharingLine(context, account.label) { print("  " + line) }
                if let text = Verifier.rulesWarning(context: context, label: account.label) {
                    print("  rules: " + Display.safe(text, limit: Shared.issueLimit))
                }
                print("  note: \(Messages.notCarriedOver)")
            }
        }
        // Only a Claude Code folder account's folder can hold a Claude Code session.
        print(
            "session folder: \(SessionFolder.describe(context: context, config: config.claudeOnly))"
        )

        for label in TokenAccounts.labelsWithoutAccount(context: context, config: config) {
            // `remove` cannot clear a link or another entry that is no token file.
            if TokenStore.holdsNoTokenFileButAnEntry(context: context, label: label) {
                print("Warning: " + TokenStore.notAFileText(label: label))
                continue
            }
            print(
                "Warning: a token file is saved for '\(Display.safe(label))', which has no account. Run `agent-balancer remove \(Display.safe(label))` in Terminal to delete it."
            )
        }
        for text in DoctorChecks.foldersWithoutAccount(context: context, config: config) {
            // A path and a label only, so the line prints whole.
            print("Warning: " + Display.safe(text, limit: Shared.issueLimit))
        }

        if StatusBuilder.tokenRejectionsUnreadable(context: context) {
            print("Error: " + Messages.tokenRejectionsUnreadable(for: config))
            failed = true
        }

        if LeaseStore(context: context).currentIfReadable(
            now: now, leaseMinutes: config.picker.leaseMinutes) == nil
        {
            print("Error: " + Messages.leasesUnreadable)
            failed = true
        }

        let stuck = TokenAccounts.stuckTemporaries(context: context)
        for text in stuck {
            // The tool's own text, so a list of files in one prints whole.
            print("Error: " + Display.safe(text, limit: Int.max))
        }
        if !stuck.isEmpty { failed = true }
        let temporaries = TokenAccounts.writerLeftoversWithData(context: context)
        if temporaries > 0 {
            print(
                "Warning: \(temporaries) temporary files from a write that stopped part way may hold a token. Run `agent-balancer refresh` in Terminal to delete them."
            )
        }

        let sessions = SessionsReader.read(context: context)
        if !sessions.clean {
            let places = sessions.unread.joined(separator: ", ")
            print(
                Display.safe(
                    "sessions: these records could not be read, so in-use is unknown: \(places).",
                    limit: Shared.issueLimit))
        }
        let unplaced = sessions.live.filter(\.unplaced)
        if !unplaced.isEmpty { print(Messages.sessionsUnplaced(unplaced)) }
        var namesUnchecked = false
        for session in sessions.live {
            let id = Messages.shortId(session)
            let found = session.refs.map { LaunchFiles.presence(context: context, ref: $0) }
            // A launch file that cannot be checked may hold a token, so it is never called gone.
            if found.contains(.unchecked) {
                namesUnchecked = true
                print(
                    "Warning launch_file_unchecked: session \(id) names a launch file that cannot be checked."
                )
            }
            if found.contains(.missing) {
                print(
                    "Warning launch_file_missing: session \(id) names a launch file that is gone.")
            }
        }

        let launch = DoctorChecks.launchFiles(context: context, snapshot: sessions, now: now)
        print(DoctorChecks.launchFilesLine(launch))
        if DoctorChecks.launchFilesFail(launch, sessionNamesUnchecked: namesUnchecked) {
            failed = true
        }
        if let service = DoctorChecks.syncedFolder(context: context) {
            print(
                "Warning: the data folder sits in \(service). Tokens and launch files would sync to other devices. Move your home data out of it."
            )
        }

        let hooks = HookRecord(context: context)
        var read: SettingsFacts?
        do {
            let (facts, saveFailure) = try hooks.readAndSave()
            read = facts
            if let saveFailure {
                print(
                    Shared.line(
                        Issue(.settingsChanged, .error, Messages.settingsCheckNotSaved(saveFailure))
                    ))
                failed = true
            }
            if let issue = hooks.issue(for: facts) {
                print(Shared.line(Issue(.settingsChanged, .error, issue)))
                failed = true
            } else if case .matches(let added) = hooks.status(current: facts) {
                print("hooks: match the record")
                if added > 0 { print(Messages.hooksAddedNotGuarded(added)) }
            }
            if facts.carriesKey {
                print(
                    Shared.line(
                        Issue(
                            .keyInSettings, .warning,
                            Messages.keyInSettingsFound(
                                file: HookRecord.settingsShown(context),
                                helper: facts.apiKeyHelperPresent, names: facts.keyEnvNames))))
            }
        } catch {
            print(
                Shared.line(
                    Issue(
                        .settingsChanged, .error,
                        (error as? ToolError)?.message
                            ?? Messages.settingsUnreadable(
                                file: HookRecord.settingsShown(context)))))
            failed = true
        }

        let protectedNames = context.ambient.keys.filter(ProtectedEnv.isProtected).sorted()
        var counted = 0
        for name in protectedNames {
            // A chat shell holds many harmless names, so only the ones that matter keep a line.
            if context.inChatShell, !ProtectedEnv.carriesCredential(name),
                !ProtectedEnv.mayDisableHooks(name)
            {
                counted += 1
                continue
            }
            let shown = ProtectedEnv.displayName(name)
            print("Warning: \(shown) is set in this shell. Child processes never receive it.")
        }
        if counted > 0 {
            let many = counted != 1
            print(
                "Note: this chat's shell holds \(counted) other protected variable\(many ? "s" : ""). Child processes never receive \(many ? "them" : "it")."
            )
        }

        // The status shows the settings as read now, so a setting removed since a pick clears.
        observations.settings = hooks.observation(read)
        Shared.rebuildStatus(context, observations: observations)
        if failed { throw ExitCode.failure }
    }
}
