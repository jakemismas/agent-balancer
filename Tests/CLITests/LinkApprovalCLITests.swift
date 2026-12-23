import Core
import Foundation
import Testing

@testable import Core

private func output(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

/// What a typed approval covers, end to end with a scripted terminal: the record or the settings
/// change while the prompt waits, and the command refuses after the typed answer, writing nothing.
extension FolderAccountsCLITests {
    static let threeHooks =
        #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo one"}]},{"hooks":[{"type":"command","command":"echo two"}]},{"hooks":[{"type":"command","command":"echo three"}]}]}}"#
    static let linkPrompt = "Type the label (spare) to make these changes: "
    static let unlinkPrompt = "Type the label (spare) to remove them: "
    static let acceptPrompt = "Type accept to record these hooks: "

    func record(_ cli: CLIHome) -> Data {
        (try? Data(contentsOf: cli.dataRoot.appendingPathComponent("links.json"))) ?? Data()
    }

    // MARK: link --accept-source-change

    @Test func acceptRefusesWhenTheHookRecordChangedAfterTheDifferenceWasShown() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.settings(Self.twoHooks)
        let hooks = HookRecord(context: context(cli))
        var changed = Data()
        let out = try cli.runOnTerminal(
            ["link", "--accept-source-change"], prompt: Self.acceptPrompt,
            between: {
                try hooks.record(.empty)
                changed = record(cli)
            }, typing: "accept\n")
        #expect(out.status == 1)
        #expect(output(out.stderr).contains("The hook record changed after you were shown"))
        #expect(!changed.isEmpty && record(cli) == changed)
        #expect(hooks.recorded()?.hooks.isEmpty == true)
    }

    @Test func acceptRefusesWhenTheSettingsChangedAfterTheDifferenceWasShown() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.settings(Self.twoHooks)
        let before = record(cli)
        let out = try cli.runOnTerminal(
            ["link", "--accept-source-change"], prompt: Self.acceptPrompt,
            between: { try cli.settings(Self.threeHooks) }, typing: "accept\n")
        #expect(out.status == 1)
        #expect(output(out.stderr).contains("changed after you were shown them"))
        #expect(record(cli) == before)
        // With nothing changing while it waits, the same command records the hooks.
        let done = try cli.runOnTerminal(
            ["link", "--accept-source-change"], prompt: Self.acceptPrompt, between: {},
            typing: "accept\n")
        #expect(done.status == 0, "\(output(done.stderr))")
        #expect(HookRecord(context: context(cli)).recorded()?.hooks.count == 3)
    }

    @Test func theDryRunShowsAChangedMatcherInMoreThanTheSign() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        func settings(_ matcher: String) -> String {
            #"{"hooks":{"PreToolUse":[{"matcher":"\#(matcher)","hooks":[{"type":"command","command":"echo one"}]}]}}"#
        }
        try cli.settings(settings("mcp__playwright__browser_navigate_back"))
        let hooks = HookRecord(context: context(cli))
        try hooks.record(try hooks.readSettings())
        try cli.settings(settings("mcp__claude-in-chrome__javascript_tool"))
        let out = try cli.run(["link", "--accept-source-change", "--dry-run"])
        #expect(out.status == 0, "\(output(out.stderr))")
        let lines = output(out.stdout).split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        let added = try #require(lines.first { $0.hasPrefix("+ ") }).dropFirst(2)
        let removed = try #require(lines.first { $0.hasPrefix("- ") }).dropFirst(2)
        #expect(added != removed)
    }

    // MARK: unlink

    @Test func unlinkRefusesWhenTheLinksItShowedChangedBeforeTheTypedLabel() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let hooks = HookRecord(context: context(cli))
        var changed = Data()
        let out = try cli.runOnTerminal(
            ["unlink", "spare"], prompt: Self.unlinkPrompt,
            between: {
                let shown = hooks.linkState(for: "spare")
                try hooks.saveLinks(
                    label: "spare", entries: Array(shown.entries.dropLast()), linked: true)
                changed = record(cli)
            }, typing: "spare\n")
        #expect(out.status == 1)
        #expect(output(out.stderr).contains("changed after you were shown them"))
        #expect(record(cli) == changed)
        #expect(try destination(cli, "settings.json") != nil)
        #expect(try destination(cli, "CLAUDE.md") != nil)
    }

    @Test func unlinkRefusesAChangeToTheLinkedFlagAloneBeforeTheTypedLabel() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let hooks = HookRecord(context: context(cli))
        var changed = Data()
        let out = try cli.runOnTerminal(
            ["unlink", "spare"], prompt: Self.unlinkPrompt,
            between: {
                let shown = hooks.linkState(for: "spare")
                try hooks.saveLinks(label: "spare", entries: shown.entries, linked: false)
                changed = record(cli)
            }, typing: "spare\n")
        #expect(out.status == 1)
        #expect(record(cli) == changed)
        #expect(try destination(cli, "CLAUDE.md") != nil)
    }

    // MARK: link

    @Test func linkRefusesAChangeToTheLinkedFlagAloneBeforeTheTypedLabel() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try FileManager.default.createDirectory(
            at: cli.home.appendingPathComponent(".claude/skills"),
            withIntermediateDirectories: true)
        let hooks = HookRecord(context: context(cli))
        var changed = Data()
        let out = try cli.runOnTerminal(
            ["link", "spare"], prompt: Self.linkPrompt,
            between: {
                let shown = hooks.linkState(for: "spare")
                try hooks.saveLinks(label: "spare", entries: shown.entries, linked: false)
                changed = record(cli)
            }, typing: "spare\n")
        #expect(out.status == 1)
        #expect(output(out.stderr).contains("changed after you were shown them"))
        #expect(record(cli) == changed)
        #expect(try destination(cli, "skills") == nil)
    }

    @Test func linkRefusesWhenTheSettingsChangedAfterTheTypedLabel() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let before = record(cli)
        let out = try cli.runOnTerminal(
            ["link", "spare"], prompt: Self.linkPrompt,
            between: { try cli.settings(Self.twoHooks) }, typing: "spare\n")
        #expect(out.status == 1)
        #expect(output(out.stderr).contains(Messages.settingsMovedAfterApproval))
        #expect(record(cli) == before)
        #expect(try destination(cli, "settings.json") == nil)
        #expect(try destination(cli, "CLAUDE.md") == nil)
        #expect(!HookRecord(context: context(cli)).isLinked("spare"))
    }

    // MARK: The readers of the default folder's settings

    @Test func everySettingsReaderSavesTheVerdictThatRunUses() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let verdict = cli.dataRoot.appendingPathComponent("state/settings-seen.json")
        let hooks = HookRecord(context: context(cli))
        for args in [
            ["doctor"], ["pick", "--dry-run"], ["verify", "spare", "--no-reading"],
            ["link", "--accept-source-change", "--dry-run"],
        ] {
            try FileManager.default.removeItem(at: verdict)
            #expect(hooks.seenVerdict().issue == Messages.settingsNotChecked, "\(args)")
            _ = try cli.run(args)
            #expect(FileManager.default.fileExists(atPath: verdict.path), "\(args)")
            #expect(hooks.seenVerdict().issue == nil, "\(args)")
        }
        // `init` reads them in a home it sets up.
        let fresh = try CLIHome()
        defer { fresh.cleanup() }
        try fresh.fakeFixture("logged_in")
        try fresh.settings(Self.hookSettings)
        let done = try fresh.run(["init", "--label", "main"])
        #expect(done.status == 0, "\(output(done.stderr))")
        #expect(HookRecord(context: context(fresh)).seenVerdict().issue == nil)
    }

    // MARK: A settings path that no reader can fix

    @Test func linkNamesTheFixForASettingsPathThatGoesNowhereOrIsNotAFile() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let url = cli.home.appendingPathComponent(".claude").appendingPathComponent(
            SharedItems.settingsName)
        let fix = "Fix ~/.claude/" + SharedItems.settingsName + " in the default folder"
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createSymbolicLink(
            at: url, withDestinationURL: cli.home.appendingPathComponent("gone.json"))
        _ = try cli.run(["doctor"])
        for args in [["link", "spare", "--dry-run"], ["link", "spare", "--repair", "--dry-run"]] {
            let out = try cli.run(args)
            let shown = output(out.stdout) + output(out.stderr)
            #expect(out.status == 1, "\(args)")
            #expect(shown.contains("the source is a link that goes nowhere."), "\(args) \(shown)")
            #expect(shown.contains(fix), "\(args)")
            #expect(!shown.contains(Messages.settingsNotChecked), "\(args)")
        }
        // A folder where the settings file belongs names its own fix the same way.
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        _ = try cli.run(["doctor"])
        let folder = try cli.run(["link", "spare", "--dry-run"])
        let shown = output(folder.stdout) + output(folder.stderr)
        #expect(folder.status == 1)
        #expect(shown.contains("the source is not a regular file."), "\(shown)")
        #expect(shown.contains(fix))
        #expect(!shown.contains(Messages.settingsNotChecked))
    }
}

// MARK: Applying a plan by its digest

/// `link` with `--dry-run` prints a digest of the plan, and the menu app applies that plan with
/// `--plan-digest`. A terminal still asks, and a chat is refused before anything is read.
extension FolderAccountsCLITests {
    static let listChanged =
        "The list changed after you saw it, so nothing was changed. Open it again."
    static let digestPrefix = "Plan digest: "

    /// The three commands that apply a plan, each in a home where it has something to apply.
    enum Form: CaseIterable {
        case link, repair, accept, acceptAll
    }

    func prepare(_ form: Form) throws -> (cli: CLIHome, args: [String]) {
        let cli = try setUp()
        switch form {
        case .link: return (cli, ["link", "spare"])
        case .repair:
            try linked(cli)
            try FileManager.default.removeItem(
                at: cli.home.appendingPathComponent(".claude/CLAUDE.md"))
            return (cli, ["link", "--repair", "spare"])
        case .accept:
            try cli.settings(Self.twoHooks)
            return (cli, ["link", "--accept-source-change"])
        case .acceptAll:
            try linked(cli)
            try cli.settings(Self.twoHooks)
            return (cli, ["link", "--accept-source-change", "--all"])
        }
    }

    /// What a command that applies a plan could change: the record and the links it makes.
    func snapshot(_ cli: CLIHome) throws -> [String] {
        [
            String(decoding: record(cli), as: UTF8.self),
            try destination(cli, "settings.json") ?? "-", try destination(cli, "CLAUDE.md") ?? "-",
        ]
    }

    /// The digest a dry run printed as its last line.
    func shownDigest(_ out: Support.Output, _ args: [String]) throws -> String {
        #expect(out.status == 0, "\(args) \(output(out.stderr))")
        let last = try #require(output(out.stdout).split(separator: "\n").last, "\(args)")
        #expect(last.hasPrefix(Self.digestPrefix), "\(args) \(last)")
        let value = String(last.dropFirst(Self.digestPrefix.count))
        #expect(
            value.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil,
            "\(args) \(value)")
        return value
    }

    func digest(_ cli: CLIHome, _ args: [String]) throws -> String {
        try shownDigest(try cli.run(args + ["--dry-run"]), args)
    }

    func byApp(_ cli: CLIHome, _ args: [String], digest: String) throws -> Support.Output {
        let app = try StandIn(Self.appProgram, in: cli.home)
        return try app.run(cli, args + ["--plan-digest", digest])
    }

    func expectRefused(_ out: Support.Output, _ text: String, _ note: String) {
        #expect(out.status == 1 && out.stdout.isEmpty, "\(note) \(output(out.stdout))")
        #expect(output(out.stderr) == "Error: \(text)\n", "\(note) \(output(out.stderr))")
    }

    @Test func aDryRunPrintsTheDigestOfThePlanAsItsLastLineAndChangesNothing() throws {
        for form in Form.allCases {
            let (cli, args) = try prepare(form)
            defer { cli.cleanup() }
            let before = try snapshot(cli)
            let first = try digest(cli, args)
            #expect(try digest(cli, args) == first, "\(form): the same plan has one digest")
            #expect(try snapshot(cli) == before, "\(form)")
        }
    }

    @Test func theMenuAppAppliesAPlanByItsDigestWithNoTerminal() throws {
        for form in Form.allCases {
            let (cli, args) = try prepare(form)
            defer { cli.cleanup() }
            let before = try snapshot(cli)
            let out = try byApp(cli, args, digest: try digest(cli, args))
            #expect(out.status == 0, "\(form) \(output(out.stderr))")
            #expect(try snapshot(cli) != before, "\(form)")
            switch form {
            case .link, .repair:
                #expect(output(out.stdout).hasPrefix("Linked 'spare': "), "\(form)")
            case .accept, .acceptAll:
                #expect(output(out.stdout).contains("Recorded 2 hook entries."), "\(form)")
                #expect(HookRecord(context: context(cli)).recorded()?.hooks.count == 2)
            }
        }
    }

    @Test func aTerminalStillAsksForTheTypedAnswerWhenItGivesADigest() throws {
        for form in Form.allCases {
            let (cli, args) = try prepare(form)
            defer { cli.cleanup() }
            let before = try snapshot(cli)
            let given = args + ["--plan-digest", try digest(cli, args)]
            let typed = form == .link || form == .repair ? "spare\n" : "accept\n"
            let wrong = try cli.runOnTerminal(given, typing: "no\n")
            #expect(wrong.status == 1, "\(form)")
            #expect(try snapshot(cli) == before, "\(form)")
            #expect(output(wrong.stdout).contains("Type "), "\(form) \(output(wrong.stdout))")
            let right = try cli.runOnTerminal(given, typing: typed)
            #expect(right.status == 0, "\(form) \(output(right.stderr))")
            #expect(try snapshot(cli) != before, "\(form)")
        }
    }

    @Test func yesStillFailsAndAPlainRunWithoutATerminalStillRefuses() throws {
        for form in Form.allCases {
            let (cli, args) = try prepare(form)
            defer { cli.cleanup() }
            let before = try snapshot(cli)
            #expect(try cli.runOnTerminal(args + ["--yes"], typing: "spare\n").status != 0)
            let app = try StandIn(Self.appProgram, in: cli.home)
            let bare = try app.run(cli, args)
            #expect(bare.status == 1, "\(form)")
            #expect(output(bare.stderr).contains("needs an interactive terminal"), "\(form)")
            #expect(try snapshot(cli) == before, "\(form)")
        }
    }

    @Test func aDigestIsRefusedForAChatAndForAnyoneButTheAppOrATerminal() throws {
        for form in Form.allCases {
            let (cli, args) = try prepare(form)
            defer { cli.cleanup() }
            let before = try snapshot(cli)
            let given = args + ["--plan-digest", try digest(cli, args)]
            let chat = try StandIn("codex", in: cli.home)
            let app = try StandIn(Self.appProgram, in: cli.home)
            let helper = try StandIn("helper", in: cli.home)
            let variable = ["CLAUDE_CODE_CHILD_SESSION": ""]
            let note = "\(form)"
            // A matching digest does not let a chat give the consent.
            expectRefused(try cli.runPiped(given, env: variable), Messages.chatShellRefusal, note)
            expectRefused(
                try app.run(cli, given, first: "export CLAUDE_CODE_CHILD_SESSION=; "),
                Messages.chatShellRefusal, note)
            expectRefused(try chat.run(cli, given), Messages.startedByChat, note)
            expectRefused(
                try chat.run(cli, given, between: [app.url]), Messages.startedByChat, note)
            expectRefused(
                try chat.run(cli, given, typing: "spare\naccept\n"), Messages.startedByChat, note)
            // Neither the app nor a terminal.
            expectRefused(try cli.runPiped(given), Messages.needsPersonOrApp, note)
            expectRefused(try helper.run(cli, given), Messages.needsPersonOrApp, note)
            expectRefused(
                try app.run(cli, given, between: [helper.url]), Messages.needsPersonOrApp, note)
            #expect(try snapshot(cli) == before, "\(note)")
        }
    }

    @Test func anyDifferenceFromTheShownPlanGivesOneRefusalAndChangesNothing() throws {
        // A link, a hook, the record, the label, and the same for the accept forms.
        let hooks: (CLIHome) -> HookRecord = { HookRecord(context: self.context($0)) }
        let changes: [(Form, String, (CLIHome) throws -> Void)] = [
            (
                .link, "a link",
                { cli in
                    try "mine".write(
                        toFile: try self.folderPath(cli) + "/CLAUDE.md", atomically: true,
                        encoding: .utf8)
                }
            ),
            (.link, "a hook", { try $0.settings(Self.twoHooks) }),
            (.link, "the record", { try hooks($0).record(.empty) }),
            (.repair, "a hook", { try $0.settings(Self.twoHooks) }),
            (.accept, "a hook", { try $0.settings(Self.threeHooks) }),
            (.accept, "the record", { try hooks($0).record(.empty) }),
            (.acceptAll, "a hook", { try $0.settings(Self.threeHooks) }),
            (
                .acceptAll, "the account behind the label",
                { cli in
                    let store = ConfigStore(context: self.context(cli))
                    var config = try store.loadRequired()
                    config.accounts[config.accounts.count - 1].accountKey = "another-key"
                    try store.save(config)
                }
            ),
        ]
        for (form, what, change) in changes {
            let (cli, args) = try prepare(form)
            defer { cli.cleanup() }
            let given = try digest(cli, args)
            try change(cli)
            let before = try snapshot(cli)
            expectRefused(try byApp(cli, args, digest: given), Self.listChanged, "\(form) \(what)")
            #expect(try snapshot(cli) == before, "\(form) \(what)")
        }
    }

    @Test func aDigestOfAnotherLabelAppliesNothingForThisOne() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let ctx = context(cli)
        let store = ConfigStore(context: ctx)
        var config = try store.loadRequired()
        config.accounts.append(
            Account(
                label: "other", kind: Kind.folder, role: Role.pool, email: "other@example.com",
                expectedPlanTier: "max_20x"))
        try store.save(config)
        try NoFollowWriter(root: ctx.dataRoot).prepare(folders: FolderPaths.folders(label: "other"))
        let given = try digest(cli, ["link", "spare"])
        let before = try snapshot(cli)
        expectRefused(
            try byApp(cli, ["link", "other"], digest: given), Self.listChanged, "another label")
        #expect(try snapshot(cli) == before)
        #expect(!HookRecord(context: ctx).isLinked("other"))
    }

    @Test func aSettingsFileWhoseHooksStayedTheSameDoesNotStopTheAcceptDigest() throws {
        let (cli, args) = try prepare(.accept)
        defer { cli.cleanup() }
        let given = try digest(cli, args)
        // The same hooks in a file that was written again.
        try cli.settings(Self.twoHooks + "\n")
        let out = try byApp(cli, args, digest: given)
        #expect(out.status == 0, "\(output(out.stderr))")
    }

    @Test func aLinkDigestRunNeverReadsTheSettingsAndUsesTheSavedVerdict() throws {
        for form in [Form.link, .repair] {
            let (cli, args) = try prepare(form)
            defer { cli.cleanup() }
            let given = try digest(cli, args)
            let before = try snapshot(cli)
            // The same hooks in a file written again: the saved verdict is older than the file.
            try cli.settings(Self.hookSettings + "\n")
            expectRefused(try byApp(cli, args, digest: given), Self.listChanged, "\(form)")
            #expect(try snapshot(cli) == before, "\(form)")
            // A reader that the constraint names saves a new verdict, and the same digest applies.
            #expect(try cli.run(["link", "--accept-source-change", "--dry-run"]).status == 0)
            let out = try byApp(cli, args, digest: given)
            #expect(out.status == 0, "\(form) \(output(out.stderr))")
            #expect(try snapshot(cli) != before, "\(form)")
        }
    }

    @Test func aDigestForAChangeThatIsDoneAlreadyIsRefused() throws {
        for form in Form.allCases {
            let (cli, args) = try prepare(form)
            defer { cli.cleanup() }
            let given = try digest(cli, args)
            #expect(try byApp(cli, args, digest: given).status == 0, "\(form)")
            let before = try snapshot(cli)
            expectRefused(try byApp(cli, args, digest: given), Self.listChanged, "\(form) again")
            #expect(try snapshot(cli) == before, "\(form)")
        }
    }

    @Test func aDigestOfTheWrongShapeOrWithADryRunIsRefused() throws {
        let (cli, args) = try prepare(.link)
        defer { cli.cleanup() }
        let app = try StandIn(Self.appProgram, in: cli.home)
        for bad in [
            "", "abc", String(repeating: "A", count: 64), String(repeating: "a", count: 65),
        ] {
            let out = try app.run(cli, args + ["--plan-digest", bad])
            #expect(out.status == 1 && out.stdout.isEmpty, "\(bad)")
            #expect(output(out.stderr).contains("64"), "\(bad) \(output(out.stderr))")
        }
        let both = try app.run(
            cli, args + ["--dry-run", "--plan-digest", String(repeating: "a", count: 64)])
        #expect(both.status == 1)
        #expect(try destination(cli, "settings.json") == nil)
    }

    @Test func theHelpPromisesNoDigestToAnyCallerButTheMenuApp() throws {
        let help = try LeakMatrixTests.help(["link"])
        #expect(help.contains("menu app"), "\(help)")
        #expect(!help.contains("A caller with no terminal"), "\(help)")
    }

    @Test func theListNamesEachHookByEventMatcherAndHashNeverByItsCommand() throws {
        for form in [Form.link, .accept] {
            let (cli, args) = try prepare(form)
            defer { cli.cleanup() }
            let out = try cli.run(args + ["--dry-run"])
            let shown = output(out.stdout)
            #expect(!shown.contains("echo"), "\(form) \(shown)")
            let lines = shown.split(separator: "\n").filter { $0.contains("Stop [*] ") }
            #expect(!lines.isEmpty, "\(form) \(shown)")
            for line in lines {
                #expect(
                    line.range(of: #"Stop \[\*\] [0-9a-f]{12}$"#, options: .regularExpression)
                        != nil,
                    "\(line)")
            }
        }
    }

    @Test func theContractTheGuideAndTheArchitecturePageDescribeTheOption() throws {
        for doc in ["docs/CONTRACT.md", "docs/GUIDE.md", "docs/ARCHITECTURE.md"] {
            let text = try ContractAndArchitectureTextTests.prose(doc)
            #expect(text.contains("--plan-digest"), "\(doc)")
            #expect(text.contains("Plan digest:"), "\(doc)")
        }
        let contract = try ContractAndArchitectureTextTests.prose("docs/CONTRACT.md")
        #expect(contract.contains("Interface 5 adds"))
        #expect(contract.contains(Messages.listChanged.replacingOccurrences(of: "\n", with: " ")))
    }

    @Test func theLinkPlanIsComparedAgainUnderTheLinksLock() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let ctx = context(cli)
        let config = try ConfigStore(context: ctx).loadRequired()
        let plan = try Linker.plan(context: ctx, config: config, label: "spare", repair: false)
        let writer = NoFollowWriter(root: ctx.dataRoot)
        var held = false
        var calls = 0
        let applied = try Linker.apply(
            context: ctx, plan: plan,
            replanning: {
                calls += 1
                // Nobody else can take the lock while the plan is worked out again.
                held =
                    try writer.acquireLock(
                        folders: Layout.locksFolders, name: Layout.linksLockName, wait: 0) == nil
                return plan
            })
        #expect(calls == 1 && held)
        #expect(applied.created > 0)
    }
}
