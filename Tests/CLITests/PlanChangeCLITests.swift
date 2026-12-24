import Foundation
import Testing

@testable import Core

/// `config set <label> plan`: a person accepts the plan the last sign-in check saw, end to end
/// against the fake `claude`.
@Suite struct PlanChangeCLITests {
    static let accept = ["config", "set", "main", "plan", "max_5x"]
    static let readAgain = "Run `agent-balancer refresh` to read the account again."

    /// A home with a `login` account `main` that expects max_20x, whose last check saw max_5x.
    func setUp(checked: Bool = true, _ change: (inout Account) -> Void = { _ in }) throws -> CLIHome
    {
        let cli = try CLIHome()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        var account = Account(
            label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
            expectedPlanTier: "max_20x")
        change(&account)
        var config = Config(accounts: [account])
        config.fable.probe = false
        let context = SignInState.context(cli)
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        try cli.fakeFixture("plan_changed")
        if checked { #expect(try cli.run(["status"]).status == 0) }
        return cli
    }

    func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    /// How many sign-in checks the fake `claude` has answered.
    func checks(_ cli: CLIHome) -> Int {
        cli.fakeRecord("args.log").split(separator: "\n").filter { $0.hasPrefix("auth status") }
            .count
    }

    func refused(_ cli: CLIHome, _ args: [String], _ expected: String, env: [String: String] = [:])
        throws
    {
        let config = cli.read("config.json")
        let before = checks(cli)
        let out = try cli.run(args, env: env)
        #expect(out.status == 1, "\(args)")
        #expect(text(out.stdout).isEmpty, "\(args)")
        #expect(text(out.stderr) == "Error: \(expected)\n", "\(args)")
        #expect(cli.read("config.json") == config, "\(args)")
        #expect(checks(cli) == before, "\(args): a refusal started a sign-in check")
    }

    @Test func aChangedPlanWorksAgainAfterOneCommand() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try SignInState.code(cli, "main") == "plan_changed")
        let pick = try cli.run(["pick", "--json", "--dry-run"])
        #expect(pick.status == 2)
        let answer = try JSONSerialization.jsonObject(with: pick.stdout) as? [String: Any]
        #expect(
            answer?["reason"] as? String
                == "No account has room. main: Plan differs from the expected tier. If the new plan is right, run in your own terminal, outside a chat: `agent-balancer config show --emails`, then `agent-balancer config set <label> plan <plan>`."
        )
        let before = try SignInState.saved(cli, "main")

        let out = try cli.run(Self.accept)
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(text(out.stdout) == "Updated plan for 'main'.\n\(Self.readAgain)\n")
        #expect(text(out.stderr).isEmpty)
        var expected = before
        expected.expectedPlanTier = "max_5x"
        #expect(try SignInState.saved(cli, "main") == expected)
        #expect(try SignInState.code(cli, "main") == nil)
        #expect(try SignInState.row(cli, "main")["planTier"] as? String == "max_5x")
        #expect(try cli.run(["pick", "--dry-run"]).status == 0)

        // A second click finds nothing left to accept.
        try refused(
            cli, Self.accept,
            "The plan of 'main' has not changed. If its row still shows a change, run `agent-balancer status`. Nothing was changed."
        )
    }

    @Test func theMenuAppMayAcceptAPlanAndAChatProgramMayNot() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let chat = try FolderAccountsCLITests.StandIn("codex", in: cli.home)
        let app = try FolderAccountsCLITests.StandIn(
            FolderAccountsCLITests.appProgram, in: cli.home)
        let before = cli.read("config.json")
        let refusal = "Error: \(Messages.startedByChat)\n"
        // A chat program above the tool, with no variable and a pipe, saves nothing.
        for out in [
            try chat.run(cli, Self.accept), try chat.run(cli, Self.accept, between: [app.url]),
            try chat.run(cli, Self.accept, typing: "\n"),
        ] {
            #expect(out.status == 1 && text(out.stdout).isEmpty, "\(text(out.stdout))")
            #expect(text(out.stderr) == refusal)
        }
        let variable = try cli.runPiped(Self.accept, env: ["CLAUDE_CODE_CHILD_SESSION": ""])
        #expect(text(variable.stderr) == "Error: \(Messages.chatShellRefusal)\n")
        #expect(cli.read("config.json") == before)
        // A caller with no terminal asks for it after the person confirmed the list.
        let done = try app.run(cli, Self.accept)
        #expect(done.status == 0, "\(text(done.stderr))")
        #expect(text(done.stdout) == "Updated plan for 'main'.\n\(Self.readAgain)\n")
        #expect(try SignInState.saved(cli, "main").expectedPlanTier == "max_5x")
    }

    @Test func noCommandAcceptsAChangedPlanByItself() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        for args in [
            ["status"], ["refresh"], ["refresh", "--force"], ["pick", "--dry-run"],
            ["signin-check"], ["config", "set", "main", "email", "main@example.com"],
        ] {
            _ = try cli.run(args)
            #expect(try SignInState.saved(cli, "main").expectedPlanTier == "max_20x", "\(args)")
            #expect(try SignInState.code(cli, "main") == "plan_changed", "\(args)")
        }
    }

    @Test func theCheckAfterTheSaveEndsAtTheSharedDeadlineAndTheRebuildStillRuns() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fake("hang-auth-after", "\(checks(cli)) 30")
        let began = Date()
        let out = try cli.run(Self.accept, env: ["AGENT_BALANCER_TEST_DEADLINE_SECONDS": "2"])
        // The hung check would hold the command for 30 seconds without the shared end.
        #expect(Date().timeIntervalSince(began) < 15)
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(try SignInState.saved(cli, "main").expectedPlanTier == "max_5x")
        // The rebuild at the end ran: the row no longer shows the plan change.
        #expect(try SignInState.code(cli, "main") != "plan_changed")
    }

    @Test func aFolderAccountsChangedPlanIsAccepted() throws {
        let folders = FolderAccountsCLITests()
        let cli = try folders.setUp(login: false)
        defer { cli.cleanup() }
        try folders.linked(cli)
        try cli.fake(
            "auth.json",
            try folders.authJSON(cli, loggedIn: true).replacingOccurrences(
                of: "max_20x", with: "max_5x"))
        #expect(try cli.run(["status"]).status == 0)
        #expect(try SignInState.code(cli, "spare") == "plan_changed")
        let out = try cli.run(["config", "set", "spare", "plan", "max_5x"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(try SignInState.saved(cli, "spare").expectedPlanTier == "max_5x")
        #expect(try SignInState.code(cli, "spare") == nil)
    }

    @Test func thePlanMustBeTheOneTheLastCheckSaw() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let differs =
            "The last sign-in check of 'main' saw another plan than the one you named. `agent-balancer config show --emails` shows it beside the recorded one. Nothing was changed."
        try refused(cli, ["config", "set", "main", "plan", "pro"], differs)
        // Another check saw a third plan after the person was shown max_5x.
        try cli.fake(
            "auth.json", #"{"loggedIn":true,"email":"main@example.com","planTier":"pro"}"#)
        #expect(try cli.run(["status"]).status == 0)
        try refused(cli, Self.accept, differs)
    }

    /// The plan can change again after the last check. The one the person was shown is saved, and
    /// the check that follows says that the account has another one.
    @Test func aPlanThatChangedSinceTheLastCheckIsNotAcceptedUnseen() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fake(
            "auth.json", #"{"loggedIn":true,"email":"main@example.com","planTier":"pro"}"#)
        let out = try cli.run(Self.accept)
        #expect(out.status == 0)
        #expect(
            text(out.stdout)
                == "Updated plan for 'main'.\n\(Self.readAgain)\nError plan_changed: \(Messages.planChanged)\n"
        )
        #expect(try SignInState.saved(cli, "main").expectedPlanTier == "max_5x")
        #expect(try SignInState.code(cli, "main") == "plan_changed")
        #expect(try SignInState.row(cli, "main")["planTier"] as? String == "pro")
    }

    @Test func noPlanSeenOrAnotherSignInIsRefused() throws {
        let none =
            "The last sign-in check of 'main' gave no plan. Run `agent-balancer status`, then try again. Nothing was changed."
        let unchecked = try setUp(checked: false)
        defer { unchecked.cleanup() }
        try refused(unchecked, Self.accept, none)

        let cli = try setUp()
        defer { cli.cleanup() }
        // The check is for the email the account had, so its plan counts for nothing now.
        try SignInState.edit(cli) { $0.accounts[0].email = "moved@example.com" }
        try refused(cli, Self.accept, none)

        try SignInState.edit(cli) { $0.accounts[0].email = "main@example.com" }
        try cli.fakeFixture("wrong_account")
        #expect(try cli.run(["status"]).status == 0)
        let other =
            "The last check of 'main' found another account signed in. Sign in to the right one, run `agent-balancer refresh --force`, then `agent-balancer status`, then try again. Nothing was changed."
        try refused(cli, ["config", "set", "main", "plan", "max_20x"], other)
        // A hook change ranks above the wrong sign-in on the row, and hides it there.
        try FileManager.default.removeItem(at: cli.dataRoot.appendingPathComponent("links.json"))
        _ = try cli.run(["pick", "--dry-run"])
        #expect(try SignInState.code(cli, "main") == "settings_changed")
        try refused(cli, Self.accept, other)
        try refused(
            cli, ["config", "set", "gone", "plan", "max_5x"],
            "No account is labelled 'gone'. Run `agent-balancer status` to see the labels.")

        try cli.fakeFixture("logged_out")
        #expect(try cli.run(["status"]).status == 0)
        try refused(
            cli, Self.accept,
            "The sign-in of 'main' was rejected at its last check. Sign in again as its row says, then try again. Nothing was changed."
        )
    }

    /// A check that reads no plan leaves nothing to accept, so the row and the pick name another
    /// step, and that step ends the error.
    @Test func aCheckThatReadsNoPlanNamesAStepThatWorks() throws {
        let cli = try setUp(checked: false)
        defer { cli.cleanup() }
        // One reply names no plan, the other one the tool cannot read.
        for plan in ["", #","planTier":"max 5x""#] {
            try cli.fake("auth.json", #"{"loggedIn":true,"email":"main@example.com"\#(plan)}"#)
            #expect(try cli.run(["status"]).status == 0)
            let error = try SignInState.row(cli, "main")["error"] as? [String: Any]
            #expect(error?["code"] as? String == "plan_changed", "\(plan)")
            #expect(error?["text"] as? String == Messages.planNotRead, "\(plan)")
            let pick = try cli.run(["pick", "--json", "--dry-run"])
            let answer = try JSONSerialization.jsonObject(with: pick.stdout) as? [String: Any]
            #expect(
                answer?["reason"] as? String
                    == "No account has room. main: \(Messages.planNotRead)", "\(plan)")
            // The new sign-in reports the plan again.
            try cli.fakeFixture("logged_in")
            #expect(try cli.run(["status"]).status == 0)
            #expect(try SignInState.code(cli, "main") == nil, "\(plan)")
        }
    }

    /// A check that reads no plan keeps the account out until a person forgets the recorded plan.
    @Test func aPersonForgetsThePlanAfterACheckThatReadNone() throws {
        for plan in ["", #","planTier":"max 5x""#] {
            let cli = try setUp(checked: false)
            defer { cli.cleanup() }
            try cli.fake("auth.json", #"{"loggedIn":true,"email":"main@example.com"\#(plan)}"#)
            #expect(try cli.run(["status"]).status == 0)
            #expect(try SignInState.code(cli, "main") == "plan_changed", "\(plan)")
            let out = try cli.run(["config", "set", "main", "plan", "none"])
            #expect(out.status == 0, "\(plan) \(text(out.stderr))")
            #expect(text(out.stdout) == "Updated plan for 'main'.\n\(Self.readAgain)\n", "\(plan)")
            #expect(try SignInState.saved(cli, "main").expectedPlanTier == nil, "\(plan)")
            #expect(try SignInState.code(cli, "main") == nil, "\(plan)")
            #expect(try cli.run(["pick", "--json", "--dry-run"]).status == 0, "\(plan)")
            // The next check that reads a plan records it again.
            try cli.fakeFixture("logged_in")
            #expect(try cli.run(["refresh", "--force"]).status == 0, "\(plan)")
            #expect(try SignInState.saved(cli, "main").expectedPlanTier == "max_20x", "\(plan)")
        }
    }

    /// A plan is forgotten only for a check that stored plan_changed and read no plan.
    @Test func aPlanThatTheLastCheckReadIsNotForgotten() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try refused(
            cli, ["config", "set", "main", "plan", "none"],
            "The last check of 'main' read a plan, so it is not forgotten. Accept it with `agent-balancer config set main plan <plan>`, or run `agent-balancer status`, then try again. Nothing was changed."
        )
    }

    /// A text that names no sign-in, because a folder account refuses a second one.
    @Test func theTextForNoPlanNamesTheForgetCommandAndNoSignIn() {
        #expect(!Messages.planNotRead.contains("Sign in"))
        #expect(
            Messages.planNotRead
                == "Plan differs from the expected tier. The last check read no plan. If the account still has its plan, run in your own terminal, outside a chat: `agent-balancer config set <label> plan none`."
        )
        #expect(Messages.planNotRead.count <= 200)
    }

    // MARK: The reading of the old plan

    /// Stores a reading of the old plan, 20 minutes old so the next pick or refresh probes again,
    /// with weekly use 97 percent and a 5-hour window.
    func storeOldPlan(_ cli: CLIHome, now: Date) throws {
        let at = now.addingTimeInterval(-1_200)
        try SignInSwitch.store(cli).save(
            Reading(
                readAt: at,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 97, resetsAt: Self.reset(now), readAt: at),
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 10, resetsAt: SignInSwitch.minute(now + 3_600), readAt: at),
                ]), label: "main")
    }

    static func reset(_ now: Date) -> Date { SignInSwitch.minute(now + 5 * 86_400) }

    /// Makes every probe answer weekly use 24 percent with the reset time `storeOldPlan` stored,
    /// and no 5-hour window.
    func replyOnTheNewPlan(_ cli: CLIHome, now: Date) throws {
        let reset = Int(Self.reset(now).timeIntervalSince1970)
        try cli.fake(
            "probe.jsonl",
            #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","unifiedWindows":{"#
                + #""seven_day":{"utilization":0.24,"resetsAt":\#(reset)}}}}"# + "\n")
    }

    /// The new plan can report less use for the same window. One reading never lowers a stored
    /// use, so a reading of the old plan would keep the account out of the next pick.
    @Test func aReadingOfTheOldPlanNeverJudgesTheAcceptedOne() throws {
        let now = Date()
        let cli = try setUp(checked: false)
        defer { cli.cleanup() }
        try storeOldPlan(cli, now: now)
        #expect(try cli.run(["status"]).status == 0)
        #expect(try cli.run(Self.accept).status == 0)
        #expect(try SignInSwitch.store(cli).load(label: "main") == nil)
        #expect(!(try SignInRace.eventTypes(cli)).contains("main:limit_cleared"))

        try replyOnTheNewPlan(cli, now: now)
        #expect(try cli.run(["pick", "--dry-run"]).status == 0)
        #expect(try SignInSwitch.store(cli).load(label: "main")?.sevenDay?.usedPercent == 24)
    }

    /// A probe that began on the old plan saves its reading before the delete, never after it.
    @Test func theChangeWaitsForAProbeThatIsRunningAndDeletesWhatItSaved() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let ran = try SignInChangeReadingCLITests().aroundAHeldProbe(
            cli, Self.accept, saved: #""expectedPlanTier" : "max_5x""#)
        // The refresh still reports the plan change its sign-in check found, and exits 0.
        #expect(ran.refresh?.status == 0)
        #expect(text(try #require(ran.refresh).stdout).contains("Error plan_changed"))
        #expect(ran.command?.status == 0)
        #expect(try SignInState.saved(cli, "main").expectedPlanTier == "max_5x")
        #expect(try SignInSwitch.store(cli).load(label: "main") == nil)
    }

    /// An account that moves from a plan with a 5-hour window to one without it. Its probes are
    /// refused while the old reading has the window, and a refused probe hides the plan on the row.
    @Test(arguments: Role.all)
    func aPlanWithoutTheFiveHourWindowWorksWhateverTheLastProbeSaid(role: String) throws {
        let now = Date()
        let cli = try setUp(checked: false) { $0.role = role }
        defer { cli.cleanup() }
        try storeOldPlan(cli, now: now)
        try replyOnTheNewPlan(cli, now: now)
        #expect(try cli.run(["refresh"]).status == 1)
        #expect(try cli.run(["status"]).status == 0)
        #expect(try SignInState.code(cli, "main") == "plan_changed")

        let shown = text(try cli.run(["config", "show", "--emails"]).stdout)
        #expect(
            shown.contains("\n  plan: max_20x\n  plan at the last sign-in check: max_5x\n"),
            "\(shown)")
        #expect(try cli.run(Self.accept).status == 0)
        // The main account also needs to know that no 5-hour limit is expected.
        if role == Role.main {
            #expect(try cli.run(["pick", "--dry-run", "--model", "claude-opus-5-5"]).status == 2)
            #expect(try cli.run(["config", "set", "main", "no-limit", "five_hour"]).status == 0)
        }
        let pick = try cli.run(["pick", "--dry-run", "--model", "claude-opus-5-5"])
        #expect(pick.status == 0, "\(text(pick.stdout))")
        #expect(try SignInState.code(cli, "main") == nil)
    }

    @Test func aReadingThatCannotGoSavesNothing() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try storeOldPlan(cli, now: Date())
        let folder = cli.dataRoot.appendingPathComponent("state/readings").path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: folder)
        }
        let out = try cli.run(Self.accept)
        #expect(out.status == 1)
        #expect(text(out.stderr).contains("Nothing was changed."))
        #expect(try SignInState.saved(cli, "main").expectedPlanTier == "max_20x")
    }

    /// The registry save can refuse once the reading is gone. The limit it showed did not clear.
    @Test func aSaveRefusedAfterTheReadingWentKeepsThePlanAndRecordsNoLimitCleared() throws {
        let cli = try setUp(checked: false)
        defer { cli.cleanup() }
        #expect(try cli.run(["add", "spare", "--kind", "folder"]).status == 0)
        try storeOldPlan(cli, now: Date())
        try SignInState.edit(cli) { $0.accounts[0].expectedPlanTier = "max_5x" }
        #expect(try cli.run(["status"]).status == 0)
        #expect(try SignInRace.eventTypes(cli).contains("main:limited"))
        try SignInState.edit(cli) { $0.accounts[0].expectedPlanTier = "max_20x" }

        // Another account's folder wider than 0700 makes the registry save refuse.
        let folder = cli.dataRoot.appendingPathComponent("accounts/spare").path
        #expect(chmod(folder, 0o755) == 0)
        let out = try cli.run(Self.accept)
        #expect(chmod(folder, 0o700) == 0)
        #expect(out.status == 1)
        #expect(text(out.stderr).contains("Account 'spare':"), "\(text(out.stderr))")
        #expect(try SignInState.saved(cli, "main").expectedPlanTier == "max_20x")
        // The save failed, so the reading the change deleted first is back.
        #expect(try SignInSwitch.store(cli).load(label: "main") != nil)
        #expect(try cli.run(["status", "--cached"]).status == 0)
        #expect(!(try SignInRace.eventTypes(cli)).contains("main:limit_cleared"))
    }

    /// The plan is compared without the status rebuild, so a rebuild of another command that
    /// holds its lock delays the row and never the change.
    @Test func aBusyStatusDoesNotStopTheChange() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let lock = try #require(
            try NoFollowWriter(root: cli.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: StatusBuilder.lockName, wait: 5))
        defer { lock.release() }
        let out = try cli.run(Self.accept, env: ["AGENT_BALANCER_TEST_STATUS_LOCK_SECONDS": "1"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(try SignInState.saved(cli, "main").expectedPlanTier == "max_5x")

        // The rebuild was skipped, so the error stays stored. No later row may show it.
        lock.release()
        #expect(cli.read("state/current.json").contains("plan_changed"))
        #expect(try cli.run(["status", "--cached"]).status == 0)
        #expect(try SignInState.code(cli, "main") == nil)
    }

    /// A check of the account that runs for long must not hold every launch back: the command
    /// waits for the probe lock with no other lock held.
    @Test func aLongCheckOfTheAccountNeverHoldsThePickLockWhileTheChangeWaits() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let writer = NoFollowWriter(root: cli.dataRoot)
        let probe = try #require(
            try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.lockName("main"), wait: 5))
        let command = try EndableCommand(cli, Self.accept)
        // The command has long been at its wait for the probe lock.
        sleep(3)
        let pick = try writer.acquireLock(
            folders: Layout.locksFolders, name: Layout.pickLockName, wait: 2)
        #expect(pick != nil, "the pick lock was held while the change waited")
        pick?.release()
        #expect(!command.hasEnded)
        probe.release()
        #expect(command.wait() == 0)
        #expect(try SignInState.saved(cli, "main").expectedPlanTier == "max_5x")
    }

    /// `config show` names the seen plan only with `--emails`, and only while it can be accepted.
    @Test func configShowNamesTheSeenPlanOnlyWithEmailsAndWhileItDiffers() throws {
        let line = "plan at the last sign-in check"
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(!text(try cli.run(["config", "show"]).stdout).contains("max_"))
        #expect(text(try cli.run(["config", "show", "--emails"]).stdout).contains(line))
        #expect(try cli.run(Self.accept).status == 0)
        #expect(!text(try cli.run(["config", "show", "--emails"]).stdout).contains(line))
    }

    @Test func aChatCannotAcceptAPlan() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try refused(
            cli, Self.accept, Messages.chatShellRefusal, env: ["CLAUDE_CODE_CHILD_SESSION": "1"])
    }

    @Test func anAccountEndingSoonKeepsItsEndUntilTheMarkIsOff() throws {
        let cli = try setUp { $0.endingSoon = true }
        defer { cli.cleanup() }
        #expect(try SignInState.row(cli, "main")["state"] as? String == "ended")
        // Neither command may name the step that the next lines see refused.
        for command in [["doctor"], ["pick", "--json", "--dry-run"]] {
            let shown = text(try cli.run(command).stdout)
            #expect(shown.contains("Plan differs from the expected tier."), "\(command)")
            #expect(!shown.contains("plan <plan>"), "\(command)")
        }
        try refused(
            cli, Self.accept,
            "'main' is marked as ending soon, so a plan change ends it. If you keep the account, run `agent-balancer config set main ending-soon false` first. Nothing was changed."
        )
        #expect(try cli.run(["config", "set", "main", "ending-soon", "false"]).status == 0)
        #expect(try cli.run(Self.accept).status == 0)
        #expect(try SignInState.row(cli, "main")["state"] as? String == "ok")
    }

    @Test func aSetNoLimitStaysAndIsNamed() throws {
        let cli = try setUp { $0.noLimit = ["five_hour"] }
        defer { cli.cleanup() }
        let out = try cli.run(Self.accept)
        #expect(out.status == 0)
        #expect(
            text(out.stdout).hasSuffix(
                "\nno-limit is still set for 'main'. If the new plan has a 5-hour limit, run `agent-balancer config set main no-limit none`, or `no-limit auto` to let the tool decide from the readings.\n"
            ))
        #expect(try SignInState.saved(cli, "main").noLimit == ["five_hour"])
    }

    @Test func aNoneStaysAndIsNamed() throws {
        let cli = try setUp { $0.detectNoLimit = false }
        defer { cli.cleanup() }
        let out = try cli.run(Self.accept)
        #expect(out.status == 0)
        #expect(
            text(out.stdout).hasSuffix(
                "\nno-limit is still none for 'main'. If the new plan has no 5-hour limit, run `agent-balancer config set main no-limit auto` to let the tool decide from the readings.\n"
            ))
        #expect(try SignInState.saved(cli, "main").detectNoLimit == false)
    }

    @Test func aMainAccountIsNotPromisedADecisionByTheTool() throws {
        for (change, name) in [
            ({ (a: inout Account) in a.noLimit = ["five_hour"] }, "set"),
            ({ (a: inout Account) in a.detectNoLimit = false }, "none"),
        ] as [((inout Account) -> Void, String)] {
            let cli = try setUp {
                $0.role = Role.main
                change(&$0)
            }
            defer { cli.cleanup() }
            let out = try cli.run(Self.accept)
            #expect(out.status == 0, "\(name)")
            let shown = text(out.stdout)
            #expect(!shown.contains("let the tool decide"), "\(name)")
            let guardLine =
                name == "set"
                ? "A main account with this setting has no 5-hour guard.\n"
                : "A main account keeps its 5-hour guard.\n"
            #expect(shown.hasSuffix(guardLine), "\(name)")
        }
    }

    /// The accepted path, held to the leak matrix's own rule. The new plan is a planted name, and
    /// so is the old one of the change back.
    @Test func acceptingAPlanLeaksNothing() throws {
        let canaries = LeakMatrix.canaries()
        let env = LeakMatrixTests.environment(canaries)
        let plan = LeakMatrix.named(canaries, "plan-name").value
        let cli = try LeakMatrixTests.seed(canaries)
        defer { cli.cleanup() }
        for (reply, seen) in [(LeakMatrixTests.Reply.planOnly, plan), (.matching, "max_20x")] {
            try LeakMatrixTests.plantReplies(cli, canaries, reply)
            #expect(try cli.run(["status"], env: env).status == 0)
            let out = try cli.run(["config", "set", "main", "plan", seen], env: env)
            #expect(out.status == 0)
            let accepted = try SignInState.saved(cli, "main").expectedPlanTier == seen
            #expect(accepted, "\(reply)")
            // A backup is the registry as it was, which may hold a plan.
            let places = LeakMatrixTests.places(cli, out).filter {
                !$0.key.hasPrefix("data/backups/")
            }
            let found = LeakMatrix.findings(
                places, canaries: canaries, command: "config set", label: "accept \(reply)")
            #expect(found.isEmpty, "\(found.map { LeakMask.masked($0, canaries) })")
            #expect(cli.read("state/events.jsonl").contains("recovered"))
        }
    }

    @Test func theUsageLineTheUnknownFieldTextAndTheHelpNameThePlan() throws {
        let cli = try setUp(checked: false)
        defer { cli.cleanup() }
        let usage = "config set <label> plan <plan>"
        #expect(text(try cli.run(["config", "set", "main", "plan"]).stderr).contains(usage))
        #expect(text(try cli.run(["config", "set", "--help"]).stdout).contains(usage + "\n"))
        #expect(
            text(try cli.run(["config", "set", "main", "colour", "red"]).stderr)
                .contains("An account whose plan changed also takes plan."))
    }

    @Test func theDocsDescribeAcceptingAPlan() throws {
        let config = try ContractAndArchitectureTextTests.section("### 7.1 Config", level: "###")
        #expect(
            config.contains(
                "`config set <label> plan <plan>` accepts a changed plan: it records the plan the last sign-in check saw as `expectedPlanTier`, deletes the label's stored reading, and no check replaces a recorded plan by itself."
            ))
        let errors = try ContractAndArchitectureTextTests.section(
            "## 9. Errors and states", level: "##")
        #expect(errors.contains("| error | \"\(Messages.planChanged)\""))
        #expect(errors.contains("\"\(Messages.planNotRead)\""))
        #expect(errors.contains("A stored `plan_changed` counts only while a plan is recorded"))
        #expect(config.contains("`config set <label> plan none` forgets the recorded plan"))
        let guide = try ContractAndArchitectureTextTests.prose("docs/GUIDE.md")
        #expect(guide.contains("`agent-balancer config set <label> plan <plan>`"))
        let contract = try ContractAndArchitectureTextTests.prose("docs/CONTRACT.md")
        #expect(contract.contains("`config set <label> plan <plan>`"))
        #expect(contract.contains("`config set <label> plan none`"))
        #expect(guide.contains("`agent-balancer config set <label> plan none`"))
    }
}
