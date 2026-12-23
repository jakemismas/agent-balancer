import Core
import Foundation
import Testing

@testable import Core

private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

/// What a folder account shares and what it keeps back, and the hook record beside it. These
/// cases extend FolderAccountsCLITests in a file of their own, so other work on that file does not
/// meet them.
extension FolderAccountsCLITests {
    static let addedHookSettings =
        #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo one"}]}],"Start":[{"hooks":[{"type":"command","command":"echo two"}]}]}}"#

    // MARK: a hook added after the record

    @Test func doctorSaysThatAnAddedHookIsNotGuardedAndNamesTheCommandThatRecordsIt() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try cli.settings(Self.addedHookSettings)
        let shown = text(try cli.run(["doctor"]).stdout)
        #expect(shown.contains(Messages.hooksAddedNotGuarded(1)))
        #expect(shown.contains("agent-balancer link --accept-source-change"))
        #expect(!shown.contains("hook entries added since"))
        #expect(!shown.contains("echo two"))
    }

    @Test func aLinkNeverRecordsAnAddedHookWithoutListingIt() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.settings(Self.addedHookSettings)
        _ = try cli.run(["doctor"])
        let out = try cli.runOnTerminal(["link", "spare"], typing: "spare\n")
        #expect(out.status == 0, "\(text(out.stderr))")
        let hooks = HookRecord(context: context(cli))
        let diff = try #require(hooks.diff(current: try hooks.readSettings()))
        #expect(diff.added.count == 1)
        let shown = text(try cli.run(["doctor"]).stdout)
        #expect(shown.contains(Messages.hooksAddedNotGuarded(1)))
    }

    @Test func theHelpOfVerifyDoesNotSayThatLinkRecordsTheHooks() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let shown = text(try cli.run(["verify", "--help"]).stdout)
        #expect(!shown.contains("recorded when you linked"))
        #expect(shown.contains("link --accept-source-change"))
    }

    // MARK: personal rules

    func makeDefaultRules(_ cli: CLIHome) throws -> String {
        let rules = cli.home.appendingPathComponent(".claude/rules")
        try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
        try "style".write(
            to: rules.appendingPathComponent("style.md"), atomically: true, encoding: .utf8)
        let real = try #require(realpath(rules.path, nil))
        defer { free(real) }
        return String(cString: real)
    }

    func accountRules(_ cli: CLIHome) throws -> String? {
        try destination(cli, "rules")
    }

    @Test func verifyAndDoctorWarnAboutMissingRulesAndTheAccountStaysUsable() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        _ = try makeDefaultRules(cli)
        let verify = try cli.run(["verify", "spare", "--no-reading"])
        #expect(verify.status == 0, "\(text(verify.stdout)) \(text(verify.stderr))")
        #expect(text(verify.stdout).contains(Messages.rulesNotShared("spare")))
        #expect(text(verify.stdout).contains("verify spare: passed"))
        let doctor = text(try cli.run(["doctor"]).stdout)
        #expect(doctor.contains(Messages.rulesNotShared("spare")))
        #expect(Verifier.linkFacts(context: context(cli), label: "spare").verdict == .ok)
        #expect(!SharedItems.all.map(\.name).contains("rules"))
    }

    /// The warning that status carries for the account, or nil.
    func rulesWarningInStatus(_ cli: CLIHome, label: String = "spare") throws -> String? {
        let status = try json(try cli.run(["status", "--json"]))
        let accounts = try #require(status["accounts"] as? [[String: Any]])
        let row = try #require(accounts.first { $0["label"] as? String == label })
        let warnings = try #require(row["warnings"] as? [[String: Any]])
        return warnings.first { $0["code"] as? String == "rules_not_shared" }?["text"] as? String
    }

    @Test func theRowOfTheAccountCarriesTheMissingRulesLinkAsAWarningOnly() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try rulesWarningInStatus(cli) == nil)
        _ = try makeDefaultRules(cli)
        #expect(try rulesWarningInStatus(cli) == Messages.rulesNotShared("spare"))
        let status = try json(try cli.run(["status", "--json"]))
        let rows = try #require(status["accounts"] as? [[String: Any]])
        let row = try #require(rows.first { $0["label"] as? String == "spare" })
        #expect(row["state"] as? String == "ok" && row["error"] as? [String: Any] == nil)
        let pick = try cli.run(["pick", "--json", "--dry-run"])
        #expect(pick.status == 0, "\(text(pick.stdout)) \(text(pick.stderr))")
        let own = URL(fileURLWithPath: try folderPath(cli)).appendingPathComponent("rules")
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        #expect(try rulesWarningInStatus(cli) == nil)
    }

    @Test func aRulesSourceThatCannotBeUsedIsListedAsLeftAsItIs() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try makeDefaultRules(cli)
        try linked(cli)
        let rules = cli.home.appendingPathComponent(".claude/rules")
        try FileManager.default.removeItem(at: rules)
        try Data().write(to: rules)
        let dry = text(try cli.run(["link", "spare", "--repair", "--dry-run"]).stdout)
        let line = try #require(dry.split(separator: "\n").first { $0.hasPrefix("  rules:") })
        #expect(line.contains("rules: left as it is, its source cannot be used;"), "\(dry)")
        #expect(!line.contains("source is gone"), "\(dry)")
    }

    @Test func noWarningWithoutRulesOrWithRulesOfItsOwn() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(!text(try cli.run(["verify", "spare", "--no-reading"]).stdout).contains("rules"))
        _ = try makeDefaultRules(cli)
        let own = URL(fileURLWithPath: try folderPath(cli)).appendingPathComponent("rules")
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        #expect(!text(try cli.run(["verify", "spare", "--no-reading"]).stdout).contains("rules"))
        // The line says why nothing is made, never that no source exists.
        let dry = text(try cli.run(["link", "spare", "--dry-run"]).stdout)
        #expect(dry.contains("rules: skipped, the account has its own rules;"), "\(dry)")
        let line = dry.split(separator: "\n").first { $0.hasPrefix("  rules:") }
        #expect(line?.contains("no source exists") == false, "\(dry)")
        let out = try cli.runOnTerminal(["link", "spare"], typing: "spare\n")
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(try accountRules(cli) == nil)
    }

    @Test func theLinkSummaryCountsAnOwnRulesFolderAsSkippedAndSaysSoWhenNothingChanges() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try makeDefaultRules(cli)
        let own = URL(fileURLWithPath: try folderPath(cli)).appendingPathComponent("rules")
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        let dry = text(try cli.run(["link", "spare", "--dry-run"]).stdout)
        let listed = dry.split(separator: "\n").filter { $0.contains(": skipped,") }.count
        #expect(listed >= 1 && dry.contains("rules: skipped, the account has its own rules;"))
        let out = try cli.runOnTerminal(["link", "spare"], typing: "spare\n")
        #expect(out.status == 0, "\(text(out.stderr))")
        let summary = text(out.stdout)
        #expect(summary.contains(", \(listed) skipped."), "\(listed): \(summary)")
        let again = text(try cli.run(["link", "spare", "--repair"]).stdout)
        #expect(!again.contains("Nothing to change: every link is in place."), "\(again)")
        #expect(
            again.contains(
                "Nothing to change: every link is in place except the \(listed) skipped"),
            "\(again)")
    }

    @Test func verifyAndDoctorNameARulesLinkThatNoListNamesAndTheAccountStaysInPicks() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let rules = try makeDefaultRules(cli)
        // As after a return to an older version that saved the list without it.
        try FileManager.default.createSymbolicLink(
            atPath: try folderPath(cli) + "/rules", withDestinationPath: rules)
        let named = Messages.rulesLinkNotListed("spare")
        let verify = try cli.run(["verify", "spare", "--no-reading"])
        #expect(verify.status == 0, "\(text(verify.stdout)) \(text(verify.stderr))")
        #expect(text(verify.stdout).contains(named), "\(text(verify.stdout))")
        #expect(text(verify.stdout).contains("agent-balancer link spare"))
        #expect(text(try cli.run(["doctor"]).stdout).contains(named))
        let pick = try cli.run(["pick", "--json", "--dry-run"])
        #expect(pick.status == 0, "\(text(pick.stdout)) \(text(pick.stderr))")
        // The step it names lists the link, and the note goes.
        let out = try cli.runOnTerminal(["link", "spare"], typing: "spare\n")
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(HookRecord(context: context(cli)).rulesEntry(for: "spare") != nil)
        #expect(!text(try cli.run(["verify", "spare", "--no-reading"]).stdout).contains(named))
    }

    @Test func linkMakesTheRulesLinkListsItAndDigestsItAndUnlinkTakesItOut() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let without = try cli.run(["link", "spare", "--dry-run"])
        #expect(text(without.stdout).contains("Nothing to change"))
        let rules = try makeDefaultRules(cli)
        let dry = try cli.run(["link", "spare", "--dry-run"])
        let shown = text(dry.stdout)
        #expect(dry.status == 0, "\(shown) \(text(dry.stderr))")
        #expect(shown.contains("rules: make the link"))
        #expect(shown.contains(LinkConsent.digestPrefix))
        let out = try cli.runOnTerminal(["link", "spare"], typing: "spare\n")
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(text(out.stdout).contains("rules: make the link"))
        let made = try accountRules(cli)
        #expect(made == rules, "\(text(out.stdout)) \(made ?? "nil")")
        let again = text(try cli.run(["verify", "spare", "--no-reading"]).stdout)
        #expect(!again.contains(Messages.rulesNotShared("spare")))
        #expect(again.contains("verify spare: passed"))
        let second = try cli.run(["link", "spare", "--dry-run"])
        #expect(text(second.stdout).contains("Nothing to change"))
        let gone = try cli.runOnTerminal(["unlink", "spare"], typing: "spare\n")
        #expect(gone.status == 0, "\(text(gone.stderr))")
        #expect(try accountRules(cli) == nil)
        #expect(try destination(cli, "settings.json") == nil)
    }

    /// The number after `marker` in `shown`, such as the 5 of "Links listed for 'spare': 5".
    func number(after marker: String, in shown: String) throws -> Int {
        let start = try #require(shown.range(of: marker), "\(shown)")
        return try #require(Int(shown[start.upperBound...].prefix { $0.isNumber }), "\(shown)")
    }

    @Test func unlinkListsTheRulesLinkItRemoves() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        _ = try makeDefaultRules(cli)
        #expect(try cli.runOnTerminal(["link", "spare"], typing: "spare\n").status == 0)
        #expect(try accountRules(cli) != nil)
        let out = try cli.runOnTerminal(["unlink", "spare"], typing: "spare\n")
        #expect(out.status == 0, "\(text(out.stderr))")
        let shown = text(out.stdout)
        let listed = try number(after: "Links listed for 'spare': ", in: shown)
        let removed = try number(after: "Removed ", in: shown)
        #expect(listed == removed, "\(shown)")
        #expect(shown.contains("  rules: a link made by this tool"), "\(shown)")
    }

    @Test func uninstallListsTheRulesLinkItRemoves() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let before = try cli.run(["uninstall"], stdin: "no\n")
        let without = try number(after: "links: ", in: text(before.stdout))
        _ = try makeDefaultRules(cli)
        #expect(try cli.runOnTerminal(["link", "spare"], typing: "spare\n").status == 0)
        let after = try cli.run(["uninstall"], stdin: "no\n")
        let withRules = try number(after: "links: ", in: text(after.stdout))
        #expect(withRules == without + 1, "\(text(after.stdout))")
        let hooks = HookRecord(context: context(cli))
        let plan = try Uninstall.plan(context: context(cli))
        #expect(plan.links == hooks.listedLinks().count + hooks.listedRulesLinks().count)
        #expect(plan.linksIntact == plan.links)
    }

    @Test func theRulesLinkIsPartOfThePlanDigest() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        _ = try makeDefaultRules(cli)
        let ctx = context(cli)
        let config = try ConfigStore(context: ctx).loadRequired()
        let account = try #require(config.account("spare"))
        var plan = try Linker.plan(context: ctx, config: config, label: "spare", repair: false)
        #expect(plan.rules?.action == .create)
        let with = try LinkConsent.digest(of: plan, account: account, context: ctx)
        plan.rules = nil
        let without = try LinkConsent.digest(of: plan, account: account, context: ctx)
        #expect(with != without)
    }

    @Test func theRulesEntrySurvivesARecordedHookChangeAndGoesWithAForgottenAccount() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        _ = try makeDefaultRules(cli)
        #expect(try cli.runOnTerminal(["link", "spare"], typing: "spare\n").status == 0)
        let hooks = HookRecord(context: context(cli))
        let entry = try #require(hooks.rulesEntry(for: "spare"))
        try cli.settings(Self.addedHookSettings)
        try hooks.record(try hooks.readSettings())
        #expect(hooks.rulesEntry(for: "spare") == entry)
        try hooks.saveLinks(label: "spare", entries: [], linked: false)
        #expect(hooks.rulesEntry(for: "spare") == nil)
    }

    // MARK: what a folder account keeps and shares

    @Test func theNoteOfAddAndDoctorSaysWhatStaysBehindAndWhatIsOnForAll() throws {
        let cli = try setUp(folder: false)
        defer { cli.cleanup() }
        let add = text(
            try cli.run(["add", "spare", "--kind", "folder", "--email", Self.email]).stdout)
        let parts = [
            "MCP servers do not carry over to a folder account",
            "turning a plugin on or off in one account does it for all",
            "Claude's notes, saved workflows, output styles and key bindings stay with each account",
            "belongs in CLAUDE.md, which is shared",
        ]
        for part in parts { #expect(add.contains(part), "\(part)") }
        #expect(!add.contains("MCP servers and plugins do not carry over"))
        let doctor = text(try cli.run(["doctor"]).stdout)
        for part in parts { #expect(doctor.contains(part), "\(part)") }
    }

    @Test func theGuideSaysWhatAFolderAccountKeepsAndShares() throws {
        let guide = try ContractAndArchitectureTextTests.prose("docs/GUIDE.md")
        #expect(guide.contains("turning a plugin on or off in one account does it for all"))
        #expect(guide.contains("Claude's notes, saved workflows, output styles and key bindings"))
        #expect(guide.contains("`agent-balancer link` also links your rules folder"))
    }

    // MARK: login with hooks off

    func hooksOffAndSeen(_ cli: CLIHome) throws {
        try cli.settings(#"{"disableAllHooks":true}"#)
        _ = try cli.run(["doctor"])
    }

    @Test func loginWarnsOnceBeforeItStartsClaudeWhileHooksAreOffAndStillStarts() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try signedIn(cli, loggedIn: false)
        try cli.fake("auth-after-sign-in.json", try authJSON(cli, loggedIn: true))
        try hooksOffAndSeen(cli)
        let out = try cli.run(["login", "spare"])
        let shown = text(out.stdout)
        #expect(out.status == 0, "\(text(out.stderr)) \(shown)")
        let warning = Messages.loginWithHooksOff(
            Messages.hooksOff(
                HooksOff(flag: true, envNames: []), file: "~/.claude/settings.json"))
        #expect(shown.components(separatedBy: warning).count == 2, "\(shown)")
        let warned = try #require(shown.range(of: warning)?.lowerBound)
        let started = try #require(shown.range(of: "Starting claude in the folder")?.lowerBound)
        #expect(warned < started)
        #expect(!cli.fakeRecord("config-dirs.log").isEmpty)
    }

    @Test func loginNeedsNoWarningWithHooksOnOrWithTheBrowserForm() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try signedIn(cli, loggedIn: false)
        try cli.fake("auth-after-sign-in.json", try authJSON(cli, loggedIn: true))
        let plain = text(try cli.run(["login", "spare"]).stdout)
        #expect(!plain.contains("Hooks are off"))
        try signedIn(cli, loggedIn: false)
        try hooksOffAndSeen(cli)
        let browser = try cli.run(["login", "spare", "--browser"])
        #expect(browser.status == 0, "\(text(browser.stderr))")
        #expect(!text(browser.stdout).contains("Hooks are off"))
    }
}
