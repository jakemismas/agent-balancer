import Foundation
import Testing

@testable import Core

/// The two questions that list what a tool will do before a yes: share the default folder's
/// settings with a folder account, and accept the hooks as they are. Each runs only the tool, and
/// only the yes holds a digest.
extension ManageViewModelTests {
    static let planDigest = String(repeating: "ab", count: 32)
    static let longMatcher = String(repeating: "Bash|Read|", count: 30)

    static var linkList: String {
        """
        Account folder: ~/x/.claude
          settings.json: make the link; target ~/.claude/settings.json; now: absent
          CLAUDE.md: already linked; target ~/.claude/CLAUDE.md; now: linked
        Hook entries in the default folder's settings: 2
          Stop [*] 0123456789ab
          PreToolUse [\(longMatcher)] fedcba987654
        Dry run: nothing was changed.
        Plan digest: \(planDigest)
        """
    }

    static var hookList: String {
        """
        Hook entries added: 1
          + Stop [*] 0123456789ab
        Hook entries removed: 1
          - Stop [Bash] 123456789abc
        disableAllHooks: not present
        Linked folder accounts that share this record: fol-ok
        Dry run: nothing was changed.
        Plan digest: \(planDigest)
        """
    }

    /// A model with its window open and the Add sheet on a folder account that is added.
    @MainActor static func addedFolder(_ fake: Fake, label: String = "fol-unlinked") -> (
        ManageViewModel, AddDraft
    ) {
        let vm = Self.model(fake, timeout: MainActorWait.ceiling)
        vm.windowOpened()
        vm.selection = label
        var draft = AddDraft()
        draft.label = label
        draft.kind = Kind.folder
        draft.stage = .added
        vm.add = draft
        return (vm, draft)
    }

    // MARK: The command shapes

    @Test func theThreeLinkShapesListFirstAndOnlyAYesHoldsADigest() {
        let digest = Self.planDigest
        #expect(ManageCommand.checkSettings.arguments() == ["link", "--accept-source-change"])
        #expect(
            ManageCommand.shareSettings(label: "lab", digest: nil).arguments()
                == ["link", "lab", "--repair", "--dry-run"])
        #expect(
            ManageCommand.shareSettings(label: "lab", digest: digest).arguments()
                == ["link", "lab", "--repair", "--plan-digest", digest])
        #expect(
            ManageCommand.acceptHooks(digest: nil).arguments()
                == ["link", "--accept-source-change", "--all", "--dry-run"])
        #expect(
            ManageCommand.acceptHooks(digest: digest).arguments()
                == ["link", "--accept-source-change", "--all", "--plan-digest", digest])
        // A bad label or a digest that no listing prints builds nothing.
        #expect(ManageCommand.shareSettings(label: "Bad Label", digest: nil).arguments() == nil)
        for bad in ["", "abc", digest.uppercased(), digest + "0", "--yes"] {
            #expect(
                ManageCommand.shareSettings(label: "lab", digest: bad).arguments() == nil, "\(bad)")
            #expect(ManageCommand.acceptHooks(digest: bad).arguments() == nil, "\(bad)")
        }
        // The bar names the command and never the digest, which a screen reader would read out.
        #expect(
            ManageCommand.shareSettings(label: "lab", digest: digest).display()
                == "agent-balancer link lab --repair")
        #expect(
            ManageCommand.acceptHooks(digest: digest).display()
                == "agent-balancer link --accept-source-change --all")
    }

    // MARK: Share settings

    @Test @MainActor func theShareStepIsAButtonThatListsFirst() async throws {
        let fake = try Fake()
        try fake.listing(Self.linkList)
        let (vm, draft) = Self.addedFolder(fake)
        let step = try #require(vm.addSteps(draft).first { $0.id == 2 })
        #expect(step.title == "Share settings" && step.command == nil)
        #expect(step.action == .shareSettings(label: "fol-unlinked", digest: nil))
        #expect(step.actionTitle == "Share settings" && step.actionEnabled)
        await vm.runStep(step)
        // The settings are checked again, then listed. Nothing is applied before the yes.
        #expect(
            fake.calls() == [
                "link --accept-source-change", "link fol-unlinked --repair --dry-run",
            ])
        let asked = try #require(vm.review)
        #expect(asked.lines.count == 7 && !asked.lines.contains { $0.hasPrefix("Plan digest") })
        // A matcher of 300 characters shows whole, and the hash beside it stays.
        #expect(
            asked.lines.contains { $0.contains(Self.longMatcher) && $0.hasSuffix("fedcba987654") })
        #expect(vm.bar == nil)
        let sheet = vm.reviewSheet
        #expect(sheet.title == "Share your settings with \"fol-unlinked\"?")
        #expect(sheet.listTitle == "What the tool will do:" && sheet.list == asked.lines)
        #expect(sheet.button == "Share settings")
        #expect(sheet.text.hasSuffix(Messages.notCarriedOver))
        await vm.confirmReview()
        #expect(
            fake.calls().last == "link fol-unlinked --repair --plan-digest \(Self.planDigest)")
        #expect(vm.review == nil)
        #expect(vm.bar?.ok == true && vm.bar?.text == "Fine: link")
        #expect(vm.bar?.command == "agent-balancer link fol-unlinked --repair")
    }

    @Test @MainActor func aLinkedAccountsListSaysRepair() async throws {
        let fake = try Fake()
        try fake.listing(Self.linkList)
        let (vm, draft) = Self.addedFolder(fake, label: "fol-ok")
        // Its step reads done and has no button to press.
        let step = try #require(vm.addSteps(draft).first { $0.id == 2 })
        #expect(step.state == .done && !step.actionEnabled)
        await vm.runStep(step)
        #expect(fake.calls().isEmpty && vm.review == nil)
        await vm.openLink("fol-ok")
        let sheet = vm.reviewSheet
        #expect(sheet.title == "Repair the shared settings of \"fol-ok\"?")
        #expect(sheet.button == "Repair")
    }

    @Test @MainActor func aListWithNoDigestAsksNothingAndTheBarShowsTheAnswer() async throws {
        let fake = try Fake()
        try fake.listing(
            "Account folder: ~/x/.claude\nNothing to change: every link is in place.\n")
        let (vm, _) = Self.addedFolder(fake)
        await vm.openLink("fol-unlinked")
        #expect(vm.review == nil)
        #expect(vm.bar?.ok == true && vm.bar?.text == "Nothing to change: every link is in place.")
        #expect(fake.calls().count == 2)
    }

    @Test @MainActor func aChangedHookGoesOnToTheHookListAndAnyOtherRefusalShowsInBothPlaces()
        async throws
    {
        let fake = try Fake()
        try fake.listing(Self.hookList)
        let text =
            "Error: The hooks of the default folder changed since they were recorded. Run `agent-balancer link --accept-source-change --all` first."
        try fake.failOn("link fol-unlinked --repair --dry-run", saying: text)
        let (vm, _) = Self.addedFolder(fake)
        await vm.openLink("fol-unlinked")
        #expect(
            fake.calls() == [
                "link --accept-source-change", "link fol-unlinked --repair --dry-run",
                "link --accept-source-change --all --dry-run",
            ])
        #expect(vm.review?.ask == .hooks)
        vm.closeReview()
        // Another refusal is the bar's, and the Add sheet's, which covers the bar.
        try fake.failOn(
            "link fol-unlinked --repair --dry-run",
            saying: "Error: Nothing can be shared, because the default folder holds no settings.")
        await vm.openLink("fol-unlinked")
        #expect(vm.review == nil)
        #expect(vm.bar?.ok == false)
        #expect(vm.bar?.text.hasPrefix("Error: Nothing can be shared") == true)
        #expect(vm.add?.error == vm.bar?.text)
        // The next press clears it.
        try fake.listing(Self.linkList)
        try FileManager.default.removeItem(at: fake.home.appendingPathComponent("fail-on"))
        await vm.openLink("fol-unlinked")
        #expect(vm.add?.error == nil && vm.review != nil)
    }

    @Test @MainActor func aRefusedYesShowsTheToolsLinesAndNothingMoreRuns() async throws {
        let fake = try Fake()
        try fake.listing(Self.linkList)
        let (vm, _) = Self.addedFolder(fake)
        await vm.openLink("fol-unlinked")
        let line =
            "Error: The list changed after you saw it, so nothing was changed. Open it again."
        try fake.failOn(
            "link fol-unlinked --repair --plan-digest \(Self.planDigest)", saying: line)
        let before = fake.calls().count
        await vm.confirmReview()
        #expect(fake.calls().count == before + 2)
        #expect(vm.bar?.ok == false && vm.bar?.text == line)
        #expect(vm.add?.error == line)
        #expect(vm.review == nil)
    }

    @Test @MainActor func theYesOfShareSettingsAndOfRepairChecksTheSettingsBeforeTheDigest()
        async throws
    {
        for label in ["fol-unlinked", "fol-ok"] {
            let fake = try Fake()
            try fake.listing(Self.linkList)
            let (vm, _) = Self.addedFolder(fake, label: label)
            await vm.openLink(label)
            let before = fake.calls().count
            await vm.confirmReview()
            #expect(
                Array(fake.calls().dropFirst(before)) == [
                    "link --accept-source-change",
                    "link \(label) --repair --plan-digest \(Self.planDigest)",
                ], "\(label)")
        }
    }

    @Test @MainActor func theYesOfTheHookListDoesNotCheckTheSettingsFirst() async throws {
        let fake = try Fake()
        try fake.listing(Self.hookList)
        let vm = Self.model(fake)
        vm.windowOpened()
        await vm.openHooks()
        let before = fake.calls().count
        await vm.confirmReview()
        #expect(
            Array(fake.calls().dropFirst(before)) == [
                "link --accept-source-change --all --plan-digest \(Self.planDigest)"
            ])
    }

    @Test @MainActor func aRefusedListingShowsTheReasonAndNotOnlyTheErrorLine() async throws {
        let fake = try Fake()
        let (vm, _) = Self.addedFolder(fake)
        let refused =
            "Refused: skills: the destination exists and is not the intended link. Move or remove it."
        try fake.failOn(
            "link fol-unlinked --repair --dry-run",
            printing: "Account folder: ~/x/.claude\n" + refused + "\n",
            saying: "Error: Nothing was changed.")
        await vm.openLink("fol-unlinked")
        #expect(vm.review == nil)
        #expect(vm.bar?.text.contains("destination exists") == true)
        #expect(vm.add?.error?.contains("destination exists") == true)
        #expect(vm.bar?.text.contains("Nothing was changed.") == true)
    }

    @Test @MainActor func aRefusedHookListingShowsTheReasonToo() async throws {
        let fake = try Fake()
        let (vm, _) = Self.addedFolder(fake)
        try fake.failOn(
            "link --accept-source-change --all --dry-run",
            printing: "Refused: settings.json: it is not a regular file.\n",
            saying: "Error: Nothing was changed.")
        await vm.openHooks()
        #expect(vm.bar?.text.contains("not a regular file") == true)
    }

    @Test @MainActor func aYesForAnotherAccountThanTheOneListedRunsNothing() async throws {
        let fake = try Fake()
        try fake.listing(Self.linkList)
        let (vm, _) = Self.addedFolder(fake)
        await vm.openLink("fol-unlinked")
        try fake.status(changing: "fol-unlinked", ["email": "other@example.com"])
        let before = fake.calls().count
        await vm.confirmReview()
        #expect(fake.calls().count == before)
        #expect(vm.review == nil && vm.bar?.ok == false)
        #expect(vm.bar?.text.hasPrefix("Nothing was changed: fol-unlinked is no longer") == true)
    }

    @Test @MainActor func cancelKeepsTheWordsWhileTheSheetCloses() async throws {
        let fake = try Fake()
        try fake.listing(Self.linkList)
        let (vm, _) = Self.addedFolder(fake)
        await vm.openLink("fol-unlinked")
        let asked = vm.reviewSheet
        vm.closeReview()
        #expect(vm.review == nil && vm.reviewSheet == asked)
        // Closing the Add sheet drops the question too.
        await vm.openLink("fol-unlinked")
        #expect(vm.review != nil)
        vm.closeAdd()
        #expect(vm.review == nil && vm.add == nil)
    }

    @Test @MainActor func aQuestionCannotBeClosedWhileItsCommandRuns() async throws {
        let fake = try Fake()
        try fake.listing(Self.linkList)
        let (vm, _) = Self.addedFolder(fake)
        await vm.openLink("fol-unlinked")
        let asked = try #require(vm.review)
        fake.hold()
        let yes = Task { await vm.confirmReview() }
        await Self.waitUntilBusy(vm)
        vm.closeReview()
        #expect(vm.review == asked)
        fake.release()
        await yes.value
        #expect(vm.review == nil)
    }

    @Test @MainActor func aListThatComesLateAsksNothing() async throws {
        let fake = try Fake()
        try fake.listing(Self.linkList)
        // The window closed while the tool ran.
        let vm = Self.model(fake, timeout: MainActorWait.ceiling)
        vm.windowOpened()
        fake.hold()
        let late = Task { await vm.openLink("fol-ok") }
        await Self.waitUntilBusy(vm)
        vm.windowClosed()
        fake.release()
        await late.value
        #expect(vm.review == nil)
        // A question that opened while it ran stays the only one.
        vm.windowOpened()
        fake.hold()
        let second = Task { await vm.openLink("fol-ok") }
        await Self.waitUntilBusy(vm, seconds: 60)
        vm.selection = "fol-ok"
        vm.openRemove()
        fake.release()
        await second.value
        #expect(vm.review == nil)
    }

    @Test @MainActor func nothingAsksWhileAnotherQuestionIsUpOrAnAppFromAChatRuns() async throws {
        let fake = try Fake()
        try fake.listing(Self.linkList)
        let vm = Self.model(fake)
        // The window is closed.
        await vm.openLink("fol-ok")
        #expect(vm.review == nil && fake.calls().isEmpty)
        vm.windowOpened()
        vm.selection = "fol-ok"
        vm.openSharing(true)
        await vm.openLink("fol-ok")
        await vm.openHooks()
        #expect(vm.review == nil && fake.calls().isEmpty)
        vm.closeSharing()
        // A token account has nothing to link, and an unknown label no folder.
        await vm.openLink("tok-ok")
        await vm.openLink("nobody")
        #expect(vm.review == nil && vm.bar?.ok == false)
        #expect(fake.calls().isEmpty)
        let chat = try Fake(ambient: ["CLAUDE_CODE_CHILD_SESSION": "1"])
        let off = Self.model(chat)
        off.windowOpened()
        await off.openLink("fol-ok")
        await off.openHooks()
        #expect(off.review == nil && chat.calls().isEmpty)
    }

    // MARK: The panel's button

    @Test @MainActor func thePanelOffersShareSettingsOrRepairAndNeverForALinkedFolder() throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "fol-ok"
        #expect(vm.panel?.linkButton == nil && vm.panel?.sharedText?.hasPrefix("Linked") == true)
        vm.selection = "fol-unlinked"
        #expect(vm.panel?.linkButton == "Share settings" && vm.panel?.linkButtonEnabled == true)
        #expect(vm.panel?.sharedText == "Not linked")
        try fake.status(
            changing: "fol-unlinked",
            ["error": ["code": "settings_changed", "text": "Settings changed."]])
        vm.reload()
        #expect(vm.panel?.linkButton == "Repair" && vm.panel?.sharedText == "Link broken")
        #expect(vm.panel?.sharedTip == ManageTips.sharedSettings(repair: true))
    }

    // MARK: Review hooks

    @Test @MainActor func theHookListAsksOnceAndAcceptingRunsTheDigestOfThatList() async throws {
        let fake = try Fake()
        try fake.listing(Self.hookList)
        let vm = Self.model(fake)
        vm.windowOpened()
        await vm.openHooks()
        #expect(fake.calls() == ["link --accept-source-change --all --dry-run"])
        let sheet = vm.reviewSheet
        #expect(sheet.title == "Accept your hooks as they are now?")
        #expect(sheet.listTitle == "What the tool found:" && sheet.button == "Accept hooks")
        #expect(sheet.list.contains("+ Stop [*] 0123456789ab"))
        #expect(sheet.list.contains("- Stop [Bash] 123456789abc"))
        await vm.confirmReview()
        #expect(
            fake.calls().last
                == "link --accept-source-change --all --plan-digest \(Self.planDigest)")
        #expect(vm.review == nil && vm.bar?.ok == true)
    }

    @Test @MainActor func hooksThatAreBackOnlyCheckTheSettingsAgain() async throws {
        let fake = try Fake()
        try fake.listing("Nothing to accept: the hooks match the record.\n")
        let vm = Self.model(fake)
        vm.windowOpened()
        await vm.openHooks()
        #expect(
            fake.calls() == [
                "link --accept-source-change --all --dry-run", "link --accept-source-change",
            ])
        #expect(vm.review == nil && vm.bar?.command == "agent-balancer link --accept-source-change")
    }

    // MARK: Accept a new plan

    /// A home where `label` was recorded with `recorded` and its last sign-in check saw `seen`,
    /// with the status row the tool writes for that: the registry's own plan and `plan_changed`.
    @discardableResult static func planChanged(
        _ fake: Fake, label: String = "fol-ok", kind: String = Kind.folder,
        recorded: String? = "max_20x", seen: String? = "max_5x", endingSoon: Bool? = nil,
        row: [String: Any] = [:]
    ) throws -> Account {
        let account = Account(
            label: label, kind: kind, role: Role.pool, email: "\(label)@example.com",
            expectedPlanTier: recorded, endingSoon: endingSoon)
        try ConfigStore(context: fake.context).save(Config(accounts: [account]))
        try fake.seen(plan: seen, of: account)
        var fields: [String: Any] = [
            "state": "error", "planTier": recorded ?? "max_20x", "signInCheck": "signed_in",
            "error": ["code": "plan_changed", "text": Messages.planChanged],
        ]
        fields.merge(row) { _, new in new }
        try fake.status(changing: label, fields)
        return account
    }

    @Test @MainActor func aChangedPlanOffersOneButtonThatAsksWithBothPlans() async throws {
        let fake = try Fake()
        try Self.planChanged(fake)
        let vm = Self.model(fake)
        vm.windowOpened()
        vm.selection = "fol-ok"
        let panel = try #require(vm.panel)
        #expect(panel.problem?.title == "Plan changed")
        #expect(panel.acceptPlan == true)
        #expect(panel.account.plan.value == "max_20x, now max_5x")
        // The click asks and runs nothing.
        vm.openPlan()
        #expect(fake.calls().isEmpty)
        let sheet = vm.reviewSheet
        #expect(sheet.title == "Accept the new plan of \"fol-ok\"?")
        #expect(sheet.text.contains("max_20x") && sheet.text.contains("max_5x"))
        #expect(sheet.button == "Accept new plan" && sheet.list.isEmpty)
        await vm.confirmReview()
        #expect(fake.calls() == ["config set fol-ok plan max_5x"])
        #expect(vm.review == nil && vm.bar?.ok == true)
    }

    @Test @MainActor func aThirdPlanSeenWhileTheSheetIsOpenStillSendsThePlanShown() async throws {
        let fake = try Fake()
        let account = try Self.planChanged(fake)
        let vm = Self.model(fake)
        vm.windowOpened()
        vm.selection = "fol-ok"
        vm.openPlan()
        try fake.seen(plan: "pro", of: account)
        await vm.confirmReview()
        #expect(fake.calls() == ["config set fol-ok plan max_5x"])
    }

    @Test @MainActor func aFailedProbeKeepsTheButtonBecauseTheCheckIsTheSource() async throws {
        let fake = try Fake()
        try Self.planChanged(
            fake,
            row: [
                "error": ["code": "check_failed", "text": "Check failed."], "planTier": NSNull(),
            ])
        let vm = Self.model(fake)
        vm.windowOpened()
        vm.selection = "fol-ok"
        #expect(vm.panel?.acceptPlan == true)
    }

    @Test @MainActor func aLoginAccountGetsTheButtonAndItsYesRuns() async throws {
        let fake = try Fake(statusJson: Self.accountsJson)
        try Self.planChanged(fake, label: "main", kind: Kind.login)
        let vm = Self.model(fake)
        vm.windowOpened()
        vm.selection = "main"
        #expect(vm.panel?.acceptPlan == true)
        vm.openPlan()
        await vm.confirmReview()
        #expect(fake.calls() == ["config set main plan max_5x"])
    }

    @Test @MainActor func noButtonWhereThereIsNoPlanToAccept() async throws {
        let cases: [(String, (Fake) throws -> Void)] = [
            ("the same plan", { try Self.planChanged($0, seen: "max_20x") }),
            ("no recorded plan", { try Self.planChanged($0, recorded: nil) }),
            ("a check that read none", { try Self.planChanged($0, seen: nil) }),
            ("a token", { try Self.planChanged($0, kind: Kind.token) }),
            ("ending soon", { try Self.planChanged($0, endingSoon: true) }),
        ]
        for (name, stage) in cases {
            let fake = try Fake()
            try stage(fake)
            let vm = Self.model(fake)
            vm.windowOpened()
            vm.selection = "fol-ok"
            #expect(vm.panel?.acceptPlan == nil, "\(name)")
            vm.openPlan()
            #expect(vm.review == nil && fake.calls().isEmpty, "\(name)")
        }
        // Another account's offer is not this account's.
        let fake = try Fake()
        try Self.planChanged(fake)
        let vm = Self.model(fake)
        vm.windowOpened()
        vm.selection = "tok-ok"
        #expect(vm.panel?.acceptPlan == nil)
    }

    @Test @MainActor func aYesForAnAccountThatTookTheLabelSinceChangesNothing() async throws {
        let fake = try Fake()
        try Self.planChanged(fake)
        let vm = Self.model(fake)
        vm.windowOpened()
        vm.selection = "fol-ok"
        vm.openPlan()
        try fake.status(changing: "fol-ok", ["email": "other@example.com"])
        await vm.confirmReview()
        #expect(fake.calls().isEmpty && vm.review == nil)
        #expect(vm.bar?.ok == false && vm.bar?.text.hasPrefix("Nothing was changed") == true)
    }

    @Test @MainActor func withManagementOffAClickAsksNothing() async throws {
        let fake = try Fake(ambient: ["CLAUDE_CODE_CHILD_SESSION": ""])
        try Self.planChanged(fake)
        let vm = Self.model(fake)
        vm.selection = "fol-ok"
        #expect(vm.panel?.acceptPlan == false)
        vm.openPlan()
        #expect(vm.review == nil && fake.calls().isEmpty)
    }

    @Test func theAcceptCommandNeedsAPlainLabelAndAPlainPlan() {
        #expect(
            ManageCommand.acceptPlan(label: "lab", plan: "max_5x").arguments()
                == ["config", "set", "lab", "plan", "max_5x"])
        #expect(ManageCommand.acceptPlan(label: "Bad Label", plan: "max_5x").arguments() == nil)
        for bad in ["", "--yes", "max 5x", "max_5x\n", String(repeating: "a", count: 80)] {
            #expect(ManageCommand.acceptPlan(label: "lab", plan: bad).arguments() == nil, "\(bad)")
        }
        #expect(ToolInterface.needed(["config", "set", "lab", "plan", "max_5x"]) == 5)
    }

    @Test @MainActor func aSignedInRowInErrorShowsItsOwnErrorWithNoSteps() throws {
        let fake = try Fake()
        for code in ["plan_changed", "duplicate_login", "settings_changed"] {
            try fake.status(
                changing: "fol-ok",
                [
                    "state": "error", "signInCheck": "signed_in",
                    "error": ["code": code, "text": "Text."],
                ])
            let vm = Self.model(fake)
            vm.selection = "fol-ok"
            let account = try #require(vm.accounts.first { $0.label == "fol-ok" })
            #expect(ManageBuilder.signInState(account) == .signedIn, "\(code)")
            let problem = try #require(vm.panel?.problem, "\(code)")
            #expect(problem.title == MenuBuilder.title(for: code), "\(code)")
            #expect(problem.steps.steps.isEmpty && problem.steps.command == nil, "\(code)")
        }
    }
}

extension ManageViewModelTests.Fake {
    /// Writes `state/current.json` as a status build leaves it after a sign-in check that saw
    /// `plan` for `account`.
    func seen(plan: String?, of account: Account) throws {
        var entry = CurrentEntry(
            accountKey: account.accountKey, state: "error", since: ManageViewModelTests.now,
            endedByPlan: false)
        entry.code = "plan_changed"
        entry.planTier = plan
        entry.signInCheck = SignInSeen.signedIn.rawValue
        entry.emailDigest = account.emailDigest
        var file = CurrentFile()
        file.accounts[account.label] = entry
        let data = try EventLog.encoder().encode(file)
        try NoFollowWriter(root: context.dataRoot).put(
            data, folders: Layout.stateFolders, name: StatusBuilder.currentName)
    }
}
