import Core
import Foundation
import Testing

@testable import Core

private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

/// The folder kind end to end against the fake `claude` in a temporary home.
@Suite struct FolderAccountsCLITests {
    static let hookSettings =
        #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo one"}]}]}}"#
    static let email = "acct@example.com"

    var context: (CLIHome) -> ToolContext { { ToolContext(home: $0.home, ambient: [:]) } }

    /// A home with a login account `main`, optionally a folder account `spare` whose folder is
    /// made, a shared source with settings and a CLAUDE.md, and a hook record.
    func setUp(folder: Bool = true, login: Bool = true) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.fake("default.exit", "0")
        try cli.fakeProbe("ok.jsonl")
        let ctx = context(cli)
        var accounts: [Account] = []
        if login {
            accounts.append(
                Account(
                    label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                    expectedPlanTier: "max_20x"))
        }
        if folder {
            accounts.append(
                Account(
                    label: "spare", kind: Kind.folder, role: Role.pool, email: Self.email,
                    expectedPlanTier: "max_20x"))
        }
        var config = Config(accounts: accounts)
        config.fable.probe = false
        try ConfigStore(context: ctx).save(config)
        if folder {
            try NoFollowWriter(root: ctx.dataRoot).prepare(
                folders: FolderPaths.folders(label: "spare"))
            try signedIn(cli)
        }
        try cli.settings(Self.hookSettings)
        try "notes".write(
            to: cli.home.appendingPathComponent(".claude/CLAUDE.md"), atomically: true,
            encoding: .utf8)
        let hooks = HookRecord(context: ctx)
        try hooks.record(try hooks.readSettings())
        return cli
    }

    func folderPath(_ cli: CLIHome) throws -> String {
        try FolderPaths.configDir(context: context(cli), label: "spare").path
    }

    func authJSON(_ cli: CLIHome, loggedIn: Bool, email: String = Self.email) throws -> String {
        #"{"loggedIn":\#(loggedIn),"email":"\#(email)","planTier":"max_20x","configDirectory":"\#(try folderPath(cli))"}"#
    }

    func signedIn(_ cli: CLIHome, loggedIn: Bool = true) throws {
        try cli.fake("auth.json", try authJSON(cli, loggedIn: loggedIn))
        try cli.fake("auth.exit", "0")
    }

    func linked(_ cli: CLIHome) throws {
        let out = try cli.runOnTerminal(["link", "spare"], typing: "spare\n")
        #expect(out.status == 0, "\(text(out.stderr))")
    }

    func destination(_ cli: CLIHome, _ name: String) throws -> String? {
        try? FileManager.default.destinationOfSymbolicLink(
            atPath: URL(fileURLWithPath: folderPath(cli)).appendingPathComponent(name).path)
    }

    /// Modes of everything under the data folder except the links, which carry no mode of their own.
    func privateModes(_ cli: CLIHome) -> [String] {
        let linkNames = Set(SharedItems.all.map(\.name))
        return cli.expectPrivateModes().filter { !linkNames.contains($0) }
    }

    /// What a command printed plus the text of every file the tool made. A link is not read: what
    /// it points to is the user's own file.
    func leakText(_ cli: CLIHome, _ out: Support.Output) -> String {
        var all = text(out.stdout) + text(out.stderr)
        for url in cli.dataEntries() {
            let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard values?.isSymbolicLink != true, values?.isRegularFile == true else { continue }
            all += (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        }
        return all
    }

    func json(_ out: Support.Output) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
    }

    func row(_ cli: CLIHome, _ label: String) throws -> [String: Any] {
        let out = try cli.run(["status", "--json", "--cached"])
        let accounts = try #require(try json(out)["accounts"] as? [[String: Any]])
        return try #require(accounts.first { $0["label"] as? String == label })
    }

    /// The row as `state/status.json` holds it, with no rebuild a reader could add.
    func storedRow(_ cli: CLIHome, _ label: String) throws -> [String: Any] {
        let data = Data(cli.read("state/status.json").utf8)
        let top = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let accounts = try #require(top["accounts"] as? [[String: Any]])
        return try #require(accounts.first { $0["label"] as? String == label })
    }

    // MARK: add

    @Test func addFolderMakesAnEmptyPrivateFolderAndPrintsTheStepsInOrder() throws {
        let cli = try setUp(folder: false)
        defer { cli.cleanup() }
        let out = try cli.run(["add", "spare", "--kind", "folder", "--email", Self.email])
        #expect(out.status == 0, "\(text(out.stderr))")
        let shown = text(out.stdout)
        let steps = [
            "agent-balancer link spare", "agent-balancer login spare",
            "MCP servers do not carry over", Messages.oneAccountPerFolder,
        ].map { shown.range(of: $0)?.lowerBound }
        #expect(!steps.contains { $0 == nil })
        // Trust follows each folder by itself, so no step asks for it.
        #expect(!shown.contains("  3. ") && !shown.contains("trust"))
        let positions = steps.compactMap { $0 }
        #expect(positions == positions.sorted())
        let folder = URL(fileURLWithPath: try folderPath(cli))
        #expect(cli.mode(folder) == 0o700)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        let config = try ConfigStore(context: context(cli)).loadRequired()
        let account = try #require(config.account("spare"))
        #expect(account.kind == Kind.folder && account.email == Self.email)
        #expect(account.accountKey.count == 32)
        // No login ran: the fake saw no command at all.
        #expect(cli.fakeRecord("args.log").isEmpty)
        #expect(!cli.read("state/status.json").isEmpty)
        #expect(privateModes(cli).isEmpty)
        #expect(!shown.contains(Self.email))
    }

    /// A folder account with no email never gets a reading, so the first next step sets it. The
    /// command still adds the account: a script may set the email later.
    @Test func addFolderWithNoEmailPrintsTheCommandThatSetsItAsTheFirstStep() throws {
        let cli = try setUp(folder: false)
        defer { cli.cleanup() }
        let out = try cli.run(["add", "spare", "--kind", "folder"])
        #expect(out.status == 0, "\(text(out.stderr))")
        let shown = text(out.stdout)
        let steps = [
            "  1. agent-balancer config set spare email <address>",
            "  2. agent-balancer link spare",
            "  3. agent-balancer login spare",
        ].map { shown.range(of: $0)?.lowerBound }
        #expect(!steps.contains { $0 == nil })
        let positions = steps.compactMap { $0 }
        #expect(positions == positions.sorted())
        let config = try ConfigStore(context: context(cli)).loadRequired()
        #expect(config.account("spare")?.email == nil)
    }

    @Test func addFolderRecordsTheEndDateAndTheEndingSoonFlag() throws {
        let cli = try setUp(folder: false)
        defer { cli.cleanup() }
        let day = "2099-12-31"
        let out = try cli.run(["add", "spare", "--kind", "folder", "--ends", day])
        #expect(out.status == 0, "\(text(out.stderr))")
        let account = try #require(
            try ConfigStore(context: context(cli)).loadRequired().account("spare"))
        #expect(account.endsAt == day && account.endingSoon == nil)
        let soon = try cli.run(["add", "soon", "--kind", "folder", "--ending-soon"])
        #expect(soon.status == 0, "\(text(soon.stderr))")
        let flagged = try #require(
            try ConfigStore(context: context(cli)).loadRequired().account("soon"))
        #expect(flagged.endsAt == nil && flagged.endingSoon == true)
        // An account keeps one end marker, so both together are refused and nothing is made.
        let both = try cli.run(["add", "both", "--kind", "folder", "--ends", day, "--ending-soon"])
        #expect(both.status == 1)
        #expect(text(both.stderr).contains("Use --ends or --ending-soon, not both"))
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("both") == nil)
        #expect(
            !FileManager.default.fileExists(
                atPath: cli.dataRoot.appendingPathComponent("accounts/both").path))
        let past = try cli.run(["add", "old", "--kind", "folder", "--ends", "2001-01-01"])
        #expect(past.status == 1)
        let config = try ConfigStore(context: context(cli)).loadRequired()
        #expect(config.account("old") == nil)
        #expect(
            !FileManager.default.fileExists(
                atPath: cli.dataRoot.appendingPathComponent("accounts/old").path))
        let plain = try cli.run(["add", "plain", "--kind", "folder"])
        #expect(plain.status == 0)
        let none = try #require(
            try ConfigStore(context: context(cli)).loadRequired().account("plain"))
        #expect(none.endsAt == nil && none.endingSoon != true)
    }

    @Test func addFolderRefusesALabelThatIsUsedOrNotValid() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        for args in [["add", "spare", "--kind", "folder"], ["add", "Bad", "--kind", "folder"]] {
            #expect(try cli.run(args).status == 1)
        }
    }

    // MARK: link

    @Test func linkListsFirstAndAppliesOnlyWithTheLabelTypedBack() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let dry = try cli.run(["link", "spare", "--dry-run"])
        #expect(dry.status == 0)
        let listing = text(dry.stdout)
        #expect(listing.contains("settings.json: make the link"))
        #expect(listing.contains("agents: skipped, no source exists"))
        #expect(try destination(cli, "CLAUDE.md") == nil)
        // No answer, a wrong word and a flag that does not exist.
        #expect(try cli.run(["link", "spare"]).status == 1)
        #expect(try cli.runOnTerminal(["link", "spare"], typing: "yes\n").status == 1)
        #expect(try cli.runOnTerminal(["link", "spare", "--yes"], typing: "spare\n").status != 0)
        #expect(try destination(cli, "CLAUDE.md") == nil)

        let done = try cli.runOnTerminal(["link", "spare"], typing: "spare\n")
        #expect(done.status == 0)
        #expect(try destination(cli, "CLAUDE.md") != nil)
        #expect(try destination(cli, "settings.json") != nil)
        let manifest = cli.read("links.json")
        #expect(manifest.contains("linkedLabels") && manifest.contains("CLAUDE.md"))
        // Rebuilt at the end: the status shows the folder linked.
        #expect(try row(cli, "spare")["linked"] as? Bool == true)
        #expect(privateModes(cli).isEmpty)
    }

    @Test func everyConsentCommandRefusesInAChatShellAndProceedsInAnEditorTerminal() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let chat = ["CLAUDE_CODE_CHILD_SESSION": "1"]
        for args in [
            ["link", "spare"], ["link", "spare", "--repair"], ["unlink", "spare"],
            ["link", "--accept-source-change"], ["link", "--accept-source-change", "--all"],
        ] {
            let out = try cli.runOnTerminal(args, env: chat, typing: "spare\naccept\n")
            #expect(out.status == 1, "\(args)")
            #expect(text(out.stderr).contains(Messages.chatShellRefusal))
            #expect(!text(out.stderr).localizedCaseInsensitiveContains("unset"))
        }
        #expect(try destination(cli, "CLAUDE.md") == nil)
        let editor = try cli.run(["link", "spare", "--dry-run"], env: ["CLAUDECODE": "1"])
        #expect(editor.status == 0)
    }

    @Test func linkRefusesWhenADestinationIsInTheWayAndChangesNothing() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try "mine".write(
            to: URL(fileURLWithPath: try folderPath(cli)).appendingPathComponent("CLAUDE.md"),
            atomically: true, encoding: .utf8)
        let out = try cli.runOnTerminal(["link", "spare"], typing: "spare\n")
        #expect(out.status == 1)
        #expect(text(out.stdout).contains("Refused"))
        #expect(try destination(cli, "settings.json") == nil)
        #expect(!cli.read("links.json").contains("spare/.claude"))
    }

    @Test func linkOnTheDefaultFolderOrATokenAccountIsRefused() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try cli.runOnTerminal(["link", "main"], typing: "main\n").status == 1)
        #expect(try cli.runOnTerminal(["link", "nobody"], typing: "nobody\n").status == 1)
        #expect(try cli.run(["link"]).status == 1)
        #expect(try cli.run(["link", "--all"]).status == 1)
    }

    @Test func linkRefusesUntilAChangedHookSetIsAccepted() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.settings(#"{"hooks":{}}"#)
        let stale = try cli.runOnTerminal(["link", "spare"], typing: "spare\n")
        #expect(stale.status == 1)
        #expect(text(stale.stderr).contains("agent-balancer doctor"))
        _ = try cli.run(["doctor"])
        let out = try cli.runOnTerminal(["link", "spare"], typing: "spare\n")
        #expect(out.status == 1)
        #expect(text(out.stderr).contains("--accept-source-change --all"))
        #expect(try destination(cli, "CLAUDE.md") == nil)
    }

    @Test func unlinkRemovesOnlyTheRecordedLinks() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try cli.runOnTerminal(["unlink", "spare"], typing: "no\n").status == 1)
        #expect(try destination(cli, "CLAUDE.md") != nil)
        let out = try cli.runOnTerminal(["unlink", "spare"], typing: "spare\n")
        #expect(out.status == 0)
        #expect(try destination(cli, "CLAUDE.md") == nil)
        #expect(try destination(cli, "settings.json") == nil)
        #expect(FileManager.default.fileExists(atPath: try folderPath(cli)))
        #expect(try row(cli, "spare")["linked"] as? Bool == false)
    }

    @Test func unlinkThatCannotSaveItsRecordStillRebuildsTheStatus() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try storedRow(cli, "spare")["linked"] as? Bool == true)
        // The record lives in the data folder itself, so its save fails after the links went.
        let data = cli.dataRoot.path
        #expect(chmod(data, 0o500) == 0)
        defer { _ = chmod(data, 0o700) }
        let out = try cli.runOnTerminal(["unlink", "spare"], typing: "spare\n")
        _ = chmod(data, 0o700)
        #expect(out.status == 1)
        #expect(text(out.stderr).contains("already removed"), "\(text(out.stderr))")
        #expect(try storedRow(cli, "spare")["linked"] as? Bool == false)
    }

    // MARK: a refresh in a folder without shared settings

    func probes(_ cli: CLIHome) -> Int {
        cli.fakeRecord("models.log").split(separator: "\n").count
    }

    @Test func aRefreshStartsNothingInAnUnlinkedFolderAndKeepsItsReading() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try cli.run(["refresh", "--label", "spare", "--force"]).status == 0)
        let before = probes(cli)
        #expect(before == 1)
        let stored = cli.read("state/readings/spare.json")
        #expect(try cli.runOnTerminal(["unlink", "spare"], typing: "spare\n").status == 0)
        let out = try cli.run(["refresh", "--label", "spare", "--force"])
        #expect(out.status == 0)
        #expect(text(out.stdout).contains(Messages.notSharedNoCheck("spare")))
        #expect(probes(cli) == before)
        #expect(cli.read("state/readings/spare.json") == stored)
    }

    @Test func aBrokenSettingsLinkStartsNoCheckEither() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try cli.run(["refresh", "--label", "spare", "--force"]).status == 0)
        let before = probes(cli)
        try FileManager.default.removeItem(
            atPath: URL(fileURLWithPath: try folderPath(cli)).appendingPathComponent(
                "settings.json"
            )
            .path)
        let out = try cli.run(["refresh", "--label", "spare", "--force"])
        #expect(out.status == 0)
        // A broken link is not an unshared folder, and the command it names must work.
        #expect(text(out.stdout).contains(Messages.notSharedNoCheck("spare", .broken("a link"))))
        #expect(text(out.stdout).contains("`agent-balancer link --repair spare`"))
        #expect(!text(out.stdout).contains("settings are not shared"))
        #expect(probes(cli) == before)
    }

    @Test func theSignInCheckGoesOnForAnUnlinkedFolderAndItsFailureStillShows() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try cli.runOnTerminal(["unlink", "spare"], typing: "spare\n").status == 0)
        try signedIn(cli, loggedIn: false)
        let out = try cli.run(["refresh", "--label", "spare", "--force"])
        #expect(probes(cli) == 0)
        #expect(text(out.stdout).contains("spare:"))
        #expect(text(out.stdout).contains(Messages.notSharedNoCheck("spare")))
    }

    @Test func aFolderAccountWithNoRecordedEmailRefreshesWithExitZeroAndKeepsItsStep() throws {
        let cli = try setUp(login: false)
        defer { cli.cleanup() }
        try linked(cli)
        let store = ConfigStore(context: context(cli))
        var config = try store.loadRequired()
        let index = try #require(config.accounts.firstIndex { $0.label == "spare" })
        config.accounts[index].email = nil
        try store.save(config)
        for arguments in [["refresh"], ["refresh", "--label", "spare"]] {
            let out = try cli.run(arguments)
            #expect(out.status == 0, "\(text(out.stdout))")
            #expect(text(out.stdout).contains(Messages.emailNotRecorded), "\(text(out.stdout))")
        }
    }

    @Test func aFolderAccountWhoseSignInIsRejectedStillFailsTheRefresh() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try signedIn(cli, loggedIn: false)
        #expect(try cli.run(["refresh", "--label", "spare", "--force"]).status == 1)
    }

    // MARK: accept-source-change

    @Test func aRemovedHookFailsEveryAccountAndAllClearsThemWithOneBanner() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try cli.run(["pick", "--json"]).status == 0)
        try cli.settings(#"{"hooks":{}}"#)
        let pick = try cli.run(["pick", "--json"])
        #expect(pick.status == 2)

        let status = try json(try cli.run(["status", "--json"]))
        let banner = try #require(status["banner"] as? [String: Any])
        #expect(banner["text"] as? String == Messages.settingsChangedAll)
        let accounts = try #require(status["accounts"] as? [[String: Any]])
        for account in accounts {
            #expect((account["error"] as? [String: Any])?["code"] as? String == "settings_changed")
        }
        // One error event per affected account.
        let events = cli.read("state/events.jsonl").split(separator: "\n").filter {
            $0.contains("\"settings_changed\"") && $0.contains("\"error\"")
        }
        #expect(events.count == 2)

        let accept = try cli.runOnTerminal(
            ["link", "--accept-source-change", "--all"], typing: "accept\n")
        #expect(accept.status == 0)
        let shown = text(accept.stdout)
        #expect(shown.contains("Hook entries removed: 1") && shown.contains("spare"))
        #expect(!shown.contains("echo one"))
        #expect(try cli.run(["pick", "--json"]).status == 0)
        let after = try json(try cli.run(["status", "--json"]))
        #expect(after["banner"] is NSNull || after["banner"] == nil)
    }

    @Test func theBannerOfALoginOnlySetupNamesNoAll() throws {
        let cli = try setUp(folder: false)
        defer { cli.cleanup() }
        try cli.fakeFixture("logged_in")
        try cli.settings(#"{"hooks":{}}"#)
        let hooks = HookRecord(context: context(cli))
        try hooks.record(
            SettingsFacts(
                hooks: [
                    HookEntry(
                        event: "Stop", matcher: "", commandHash: String(repeating: "a", count: 64),
                        fingerprint: String(repeating: "b", count: 64))
                ], disableAllHooks: false, apiKeyHelperPresent: false, keyEnvNames: []))
        // `pick` reads the settings, so the status shows what it found.
        _ = try cli.run(["pick", "--json"])
        let status = try json(try cli.run(["status", "--json"]))
        let banner = try #require(status["banner"] as? [String: Any])
        #expect(banner["text"] as? String == Messages.settingsChanged)
    }

    @Test func acceptSourceChangeWithALabelNeedsALinkedFolder() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(
            try cli.runOnTerminal(["link", "--accept-source-change", "spare"], typing: "accept\n")
                .status == 1)
        try linked(cli)
        #expect(
            try cli.runOnTerminal(["link", "--accept-source-change", "spare"], typing: "accept\n")
                .status == 0)
    }

    @Test func addAndConfigSetRefuseAnEmailAnotherAccountHas() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let before = cli.read("config.json")
        for args in [
            ["add", "twin", "--kind", "folder", "--email", "MAIN@example.com"],
            ["add", "twin", "--email", Self.email],
        ] {
            let out = try cli.run(args)
            #expect(out.status == 1, "\(args)")
            let said = text(out.stderr)
            #expect(said.contains("'main'") || said.contains("'spare'"))
            #expect(said.contains("agent-balancer remove"))
        }
        let set = try cli.run(["config", "set", "spare", "email", "Main@Example.com"])
        #expect(set.status == 1)
        #expect(text(set.stderr).contains("'main'") && text(set.stderr).contains("remove main"))
        #expect(cli.read("config.json") == before)
        // An account keeps its own email, and a new one is taken.
        #expect(try cli.run(["config", "set", "spare", "email", Self.email]).status == 0)
        #expect(try cli.run(["add", "twin", "--email", "twin@example.com"]).status == 0)
    }

    // MARK: verify

    @Test func verifyPassesAndFailsOnEachDrift() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let never = try cli.run(["verify", "spare", "--no-reading"])
        #expect(never.status == 1)
        #expect(text(never.stdout).contains("not_linked"))
        try linked(cli)
        #expect(try cli.run(["verify", "spare", "--no-reading"]).status == 0)
        // Without --no-reading a reading is needed.
        #expect(try cli.run(["verify", "spare"]).status == 1)
        #expect(try cli.run(["refresh", "--label", "spare"]).status == 0)
        #expect(try cli.run(["verify", "spare"]).status == 0)
        // A wrong login.
        try cli.fake("auth.json", try authJSON(cli, loggedIn: true, email: "other@example.com"))
        #expect(
            text(try cli.run(["verify", "spare", "--no-reading"]).stdout).contains("wrong_account"))
        try signedIn(cli)
        // A hook removed.
        try cli.settings(#"{"hooks":{}}"#)
        let hook = try cli.run(["verify", "spare", "--no-reading"])
        #expect(hook.status == 1 && text(hook.stdout).contains("settings_changed"))
        try cli.settings(Self.hookSettings)
        // A broken link.
        try FileManager.default.removeItem(
            at: URL(fileURLWithPath: try folderPath(cli)).appendingPathComponent("CLAUDE.md"))
        #expect(try cli.run(["verify", "spare", "--no-reading"]).status == 1)
        // A login or token label is not verified here.
        #expect(try cli.run(["verify", "main"]).status == 1)
    }

    @Test func verifyFailsWhileTheSettingsCarryAKey() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try cli.settings(
            #"{"apiKeyHelper":"x","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo one"}]}]}}"#
        )
        let verify = try cli.run(["verify", "spare", "--no-reading"])
        #expect(verify.status == 1)
        #expect(text(verify.stdout).contains("key_in_settings"))
        #expect(!text(verify.stdout).contains("passed"))
        try cli.settings(Self.hookSettings)
        #expect(try cli.run(["verify", "spare", "--no-reading"]).status == 0)
    }

    @Test func verifyFailsOnAStaleReadingAndNamesTheRefreshCommand() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try cli.run(["refresh", "--label", "spare"]).status == 0)
        #expect(try cli.run(["verify", "spare"]).status == 0)
        let store = ReadingStore(context: context(cli))
        var reading = try #require(try store.load(label: "spare"))
        reading.readAt = Date().addingTimeInterval(-86_400)
        try store.save(reading, label: "spare")
        let stale = try cli.run(["verify", "spare"])
        #expect(stale.status == 1)
        #expect(text(stale.stdout).contains("older than"))
        #expect(text(stale.stdout).contains("agent-balancer refresh --label spare"))
        #expect(!text(stale.stdout).contains("passed"))
        #expect(try cli.run(["verify", "spare", "--no-reading"]).status == 0)
    }

    @Test func repairWithAnUnsearchableDefaultFolderGivesOneCureAndNamesNoItemCommand() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let folder = cli.home.appendingPathComponent(".claude").path
        #expect(chmod(folder, 0) == 0)
        defer { chmod(folder, 0o700) }
        let out = try cli.runOnTerminal(["link", "--repair", "spare"], typing: "spare\n")
        let said = text(out.stderr) + text(out.stdout)
        #expect(out.status == 1, "\(said)")
        #expect(said.contains("chmod u+rx ~/.claude"), "\(said)")
        #expect(!said.contains("chmod -h"), "\(said)")
        #expect(said.components(separatedBy: "chmod").count == 2, "\(said)")
    }

    @Test func aSourceThatAppearsAfterLinkFailsVerifyAndRepairWithTheTypedLabelClearsIt() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try cli.run(["verify", "spare", "--no-reading"]).status == 0)
        try FileManager.default.createDirectory(
            at: cli.home.appendingPathComponent(".claude/skills"),
            withIntermediateDirectories: true)
        let failed = try cli.run(["verify", "spare", "--no-reading"])
        #expect(failed.status == 1)
        #expect(text(failed.stdout).contains("agent-balancer link --repair spare"))
        #expect(try destination(cli, "skills") == nil)
        // No typed label, no change.
        #expect(try cli.runOnTerminal(["link", "--repair", "spare"], typing: "no\n").status == 1)
        #expect(try destination(cli, "skills") == nil)
        let repaired = try cli.runOnTerminal(["link", "--repair", "spare"], typing: "spare\n")
        #expect(repaired.status == 0, "\(text(repaired.stderr))")
        #expect(try destination(cli, "skills") != nil)
        #expect(try cli.run(["verify", "spare", "--no-reading"]).status == 0)
    }

    @Test func aSettingsLinkPointedAtAnotherFileAfterLinkIsRefusedUntilRepair() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let fm = FileManager.default
        // The default folder's settings file is a link into a dotfiles folder, as `link` saw it.
        let dotfiles = cli.home.appendingPathComponent("dotfiles")
        try fm.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        let first = dotfiles.appendingPathComponent("settings-a.json")
        let second = dotfiles.appendingPathComponent("settings-b.json")
        for file in [first, second] {
            try Self.hookSettings.write(to: file, atomically: true, encoding: .utf8)
        }
        let shared = cli.home.appendingPathComponent(".claude/settings.json")
        try fm.removeItem(at: shared)
        try fm.createSymbolicLink(at: shared, withDestinationURL: first)
        // A reader saves the settings verdict that `link` takes, as the refusal says to.
        _ = try cli.run(["doctor"])
        try linked(cli)
        #expect(try cli.run(["verify", "spare", "--no-reading"]).status == 0)
        let before = try #require(try destination(cli, "settings.json"))

        // The default folder's link now points at another file with the same hooks.
        try fm.removeItem(at: shared)
        try fm.createSymbolicLink(at: shared, withDestinationURL: second)
        let repair = "agent-balancer link --repair spare"
        let verify = try cli.run(["verify", "spare", "--no-reading"])
        #expect(verify.status == 1)
        #expect(text(verify.stdout).contains(repair))
        #expect(text(verify.stdout).contains("points to an older target"))
        let pick = try cli.run(["pick", "--json", "--dry-run"])
        let candidates = try #require(try json(pick)["candidates"] as? [[String: Any]])
        let spare = try #require(candidates.first { $0["label"] as? String == "spare" })
        #expect(spare["eligible"] as? Bool == false)
        #expect(spare["reason"] as? String == Messages.olderTarget("spare", "settings.json"))
        #expect((spare["reason"] as? String)?.contains(repair) == true)
        let run = try cli.run(["run", "spare"])
        #expect(run.status == 1)
        #expect(text(run.stderr).contains(repair))
        let error = try row(cli, "spare")["error"] as? [String: Any]
        #expect(error?["code"] as? String == "settings_changed")
        #expect((error?["text"] as? String)?.contains(repair) == true)

        // Repair links the new target, and the account is offered again.
        let repaired = try cli.runOnTerminal(["link", "--repair", "spare"], typing: "spare\n")
        #expect(repaired.status == 0, "\(text(repaired.stderr))")
        let after = try #require(try destination(cli, "settings.json"))
        #expect(after != before && after.hasSuffix("/dotfiles/settings-b.json"))
        #expect(try cli.run(["verify", "spare", "--no-reading"]).status == 0)
        let again = try cli.run(["pick", "--json", "--dry-run"])
        let offered = try #require(try json(again)["candidates"] as? [[String: Any]])
        #expect(offered.first { $0["label"] as? String == "spare" }?["eligible"] as? Bool == true)
    }

    @Test func aDefaultItemMovedAndLinkedBackToTheSameFileKeepsTheAccountsInThePool() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let fm = FileManager.default
        try linked(cli)
        #expect(try cli.run(["verify", "spare", "--no-reading"]).status == 0)
        // The default folder's items move into a dotfiles folder and are linked back.
        let dotfiles = cli.home.appendingPathComponent("dotfiles")
        try fm.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        for name in ["settings.json", "CLAUDE.md"] {
            let shared = cli.home.appendingPathComponent(".claude/\(name)")
            let moved = dotfiles.appendingPathComponent(name)
            try fm.moveItem(at: shared, to: moved)
            try fm.createSymbolicLink(at: shared, withDestinationURL: moved)
        }
        let verify = try cli.run(["verify", "spare", "--no-reading"])
        #expect(verify.status == 0, "\(text(verify.stdout))")
        let pick = try cli.run(["pick", "--json", "--dry-run"])
        let candidates = try #require(try json(pick)["candidates"] as? [[String: Any]])
        let spare = try #require(candidates.first { $0["label"] as? String == "spare" })
        #expect(spare["eligible"] as? Bool == true)
    }

    @Test func aMovedAccountFolderIsNamedAsMissingInStatusPickAndRun() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let folder = cli.dataRoot.appendingPathComponent("accounts/spare")
        let away = cli.home.appendingPathComponent("elsewhere-spare")
        try FileManager.default.moveItem(at: folder, to: away)
        let repair = "link --repair"
        let status = try row(cli, "spare")["error"] as? [String: Any]
        let shown = try #require(status?["text"] as? String)
        #expect(shown.contains("The folder of 'spare' is missing."))
        #expect(!shown.contains(repair))
        let pick = try cli.run(["pick", "--json", "--dry-run"])
        let candidates = try #require(try json(pick)["candidates"] as? [[String: Any]])
        let spare = try #require(candidates.first { $0["label"] as? String == "spare" })
        let reason = try #require(spare["reason"] as? String)
        #expect(reason.contains("The folder of 'spare' is missing."))
        #expect(!reason.contains(repair))
        let run = try cli.run(["run", "--print-command", "spare"])
        #expect(run.status != 0)
        #expect(text(run.stderr).contains("The folder of 'spare' is missing."))
        #expect(!text(run.stderr).contains(repair))
    }

    @Test func verifyFailsWhenTheSignInFolderIsNotReported() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try cli.fake(
            "auth.json",
            #"{"loggedIn":true,"email":"\#(Self.email)","planTier":"max_20x"}"#)
        let out = try cli.run(["verify", "spare", "--no-reading"])
        #expect(out.status == 1)
        #expect(text(out.stdout).contains("could not be confirmed"))
        #expect(!text(out.stdout).contains("passed"))
    }

    @Test func aSignInWithNoFolderSaysWhatAnOldClaudeCodeNeeds() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try cli.fake(
            "auth.json",
            #"{"loggedIn":true,"email":"\#(Self.email)","planTier":"max_20x"}"#)
        let out = try cli.run(["verify", "spare", "--no-reading"])
        let shown = text(out.stdout)
        #expect(shown.contains("could not be confirmed"))
        #expect(shown.contains("If your Claude Code is too old, run `claude update`"))
        #expect(shown.contains("2.1.268"))
    }

    @Test func unlinkPrintsNoControlCharacterFromTheRecord() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let folder = try folderPath(cli)
        let esc = "x\u{1b}[31mred"
        let record: [String: Any] = [
            "schemaVersion": 1,
            "links": [["path": folder + "/" + esc, "target": "/tmp/none"]],
            "linkedLabels": ["spare"],
        ]
        let data = try JSONSerialization.data(withJSONObject: record)
        let url = cli.dataRoot.appendingPathComponent("links.json")
        try data.write(to: url)
        chmod(url.path, 0o600)
        let out = try cli.runOnTerminal(["unlink", "spare"], typing: "spare\n")
        #expect(!text(out.stdout).contains("\u{1b}"))
        #expect(!text(out.stderr).contains("\u{1b}"))
    }

    @Test func addingAHookOrAStatusLinePassesAndACanaryInEnvNeverReachesAnyOutput() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let canary = Canary.randomTail(24)
        try cli.settings(
            #"{"env":{"SOME_VALUE":"\#(canary)"},"statusLine":{"type":"command","command":"x"},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo one"}]},{"hooks":[{"type":"command","command":"echo \#(canary)"}]}]}}"#
        )
        let out = try cli.run(["verify", "spare", "--no-reading"])
        #expect(out.status == 0)
        let doctor = try cli.run(["doctor"])
        let link = try cli.runOnTerminal(["link", "--accept-source-change"], typing: "accept\n")
        for result in [out, doctor, link] {
            #expect(!leakText(cli, result).contains(canary))
        }
    }

    // MARK: login

    @Test func loginStartsClaudeInTheFolderAndReportsTheExpectedAccount() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try signedIn(cli, loggedIn: false)
        try cli.fake("auth-after-sign-in.json", try authJSON(cli, loggedIn: true))
        // Expected plan is learned at the first sign-in.
        var config = try ConfigStore(context: context(cli)).loadRequired()
        config.accounts[1].expectedPlanTier = nil
        try ConfigStore(context: context(cli)).save(config)

        let out = try cli.run(["login", "spare"])
        #expect(out.status == 0, "\(text(out.stderr)) \(text(out.stdout))")
        let shown = text(out.stdout)
        #expect(shown.contains(Messages.oneAccountPerFolder))
        #expect(shown.contains("The folder holds the expected account."))
        #expect(!shown.contains(Self.email))
        let folder = try folderPath(cli)
        let launches = cli.fakeRecord("config-dirs.log").split(separator: "\n").map(String.init)
        #expect(launches.allSatisfy { $0 == folder })
        let tier = try ConfigStore(context: context(cli)).loadRequired().account("spare")?
            .expectedPlanTier
        #expect(tier == "max_20x")
        #expect(cli.fakeRecord("args.log").contains("auth status"))
    }

    @Test func aLinkedParentOfTheAccountFolderIsRefused() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let ctx = context(cli)
        let parent = ctx.dataRoot.appendingPathComponent("accounts/spare", isDirectory: true)
        let moved = ctx.dataRoot.appendingPathComponent("accounts/elsewhere", isDirectory: true)
        try FileManager.default.moveItem(at: parent, to: moved)
        try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: moved)
        #expect(FolderPaths.state(context: ctx, label: "spare") == .refused)
    }

    @Test func refreshRecordsTheExpectedPlanOfASignedInFolder() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try signedIn(cli, loggedIn: true)
        var config = try ConfigStore(context: context(cli)).loadRequired()
        config.accounts[1].expectedPlanTier = nil
        try ConfigStore(context: context(cli)).save(config)

        _ = try cli.run(["refresh", "--label", "spare", "--force"])
        let tier = try ConfigStore(context: context(cli)).loadRequired().account("spare")?
            .expectedPlanTier
        #expect(tier == "max_20x")
    }

    @Test func loginBrowserRunsAuthLoginWithTheExpectedEmail() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try signedIn(cli, loggedIn: false)
        try cli.fake("auth-after-sign-in.json", try authJSON(cli, loggedIn: true))
        let out = try cli.run(["login", "spare", "--browser"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(cli.fakeRecord("args.log").contains("auth login"))
        #expect(cli.fakeRecord("args.log").contains("auth login --email \(Self.email)"))
        #expect(!text(out.stdout).contains(Self.email))
    }

    @Test func loginRefusesTheWrongAccountWithTheFixAndNeverRelabels() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try signedIn(cli, loggedIn: false)
        try cli.fake(
            "auth-after-sign-in.json", try authJSON(cli, loggedIn: true, email: "other@example.com")
        )
        let out = try cli.run(["login", "spare"])
        #expect(out.status == 1)
        let shown = text(out.stdout)
        #expect(shown.contains("wrong_account"))
        #expect(shown.contains("Sign the expected account back in"))
        #expect(!shown.contains("other@example.com"))
        let account = try ConfigStore(context: context(cli)).loadRequired().account("spare")
        #expect(account?.email == Self.email)
    }

    @Test func loginFailsWhenTheSignInIsNotShownToBeInTheFolder() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try signedIn(cli, loggedIn: false)
        try cli.fake(
            "auth-after-sign-in.json",
            #"{"loggedIn":true,"email":"\#(Self.email)","planTier":"max_20x"}"#)
        let out = try cli.run(["login", "spare"])
        #expect(out.status == 1)
        #expect(text(out.stdout).contains("could not be confirmed"))
        #expect(!text(out.stdout).contains("Signed in."))
        let account = try ConfigStore(context: context(cli)).loadRequired().account("spare")
        #expect(account?.expectedPlanTier == "max_20x")
    }

    @Test func runAndPickNameTheLinkStepForAnUnlinkedFolderAccount() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try signedIn(cli, loggedIn: true)
        let step = "agent-balancer link spare"
        let run = try cli.run(["run", "spare"])
        #expect(run.status == 1 && text(run.stderr).contains(step), "\(text(run.stderr))")
        let pick = try cli.run(["pick", "--dry-run"])
        #expect(
            text(pick.stdout).contains("spare: skipped, not linked. Run `\(step)` in Terminal."))
    }

    @Test func loginRefusesAnUnlinkedFolderASignedInFolderATokenAndAChatShell() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try signedIn(cli, loggedIn: false)
        let unlinked = try cli.run(["login", "spare"])
        #expect(unlinked.status == 1 && text(unlinked.stderr).contains("not linked"))
        try linked(cli)
        let chat = try cli.run(["login", "spare"], env: ["CLAUDE_CODE_CHILD_SESSION": "1"])
        #expect(chat.status == 1)
        #expect(!cli.fakeRecord("args.log").contains("--settings"))
        try signedIn(cli, loggedIn: true)
        let signed = try cli.run(["login", "spare"])
        #expect(signed.status == 1 && text(signed.stderr).contains("already signed in"))
        // The fake never started for an interactive launch in any refused case.
        let config = try ConfigStore(context: context(cli)).loadRequired()
        var more = config
        more.accounts.append(Account(label: "tok", kind: Kind.token, role: Role.pool))
        try ConfigStore(context: context(cli)).save(more)
        let token = try cli.run(["login", "tok", "--browser"])
        #expect(token.status == 1)
        #expect(try cli.run(["login", "spare", "--paste"]).status == 1)
        let args = cli.fakeRecord("args.log").split(separator: "\n").map(String.init)
        #expect(args.allSatisfy { $0.hasPrefix("auth status") })
    }

    @Test func loginRefusesASignedInFolderWhoseLastProbeFailedWithoutARejection() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        // The probe fails without finding the sign-in rejected, and `auth status` still lists it.
        try cli.fakeProbe("no_event.jsonl")
        #expect(try cli.run(["refresh", "--label", "spare", "--force"]).status == 1)
        #expect(
            (try statusRow(cli)["error"] as? [String: Any])?["code"] as? String == "check_failed")
        let out = try cli.run(["login", "spare", "--browser"])
        #expect(out.status == 1 && text(out.stderr).contains("already signed in"))
        #expect(!cli.fakeRecord("args.log").contains("auth login"))
    }

    // MARK: remove

    @Test func removeDeletesTheEntryAndLeasesKeepsARecentPicksFileAndNeverTheFolder() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let pick = try cli.run(["pick", "--json", "--exclude", "main"])
        #expect(pick.status == 0)
        #expect(
            cli.dataEntries().contains { $0.lastPathComponent.hasPrefix("l-") })
        let chat = try cli.run(["remove", "spare"], env: ["CLAUDE_CODE_CHILD_SESSION": "1"])
        #expect(chat.status == 1)
        let chatFolder = try folderPath(cli) + "/projects/p"
        try FileManager.default.createDirectory(
            atPath: chatFolder, withIntermediateDirectories: true)
        let chatFile = chatFolder + "/chat.jsonl"
        try "chat".write(toFile: chatFile, atomically: true, encoding: .utf8)
        let out = try cli.run(["remove", "spare"])
        #expect(out.status == 0)
        let shown = text(out.stdout)
        #expect(
            shown.contains("stays") && shown.contains("~/.agent-balancer/accounts/spare/.claude"))
        #expect(shown.contains("with the account's chats and the links in it"))
        #expect(shown.contains("Deleting that folder deletes those chats for good."))
        #expect(!shown.contains("agent-balancer unlink"))
        #expect(FileManager.default.fileExists(atPath: chatFile))
        #expect(FileManager.default.fileExists(atPath: try folderPath(cli)))
        #expect(try destination(cli, "CLAUDE.md") != nil)
        #expect(cli.dataEntries().contains { $0.lastPathComponent.hasPrefix("l-") })
        #expect(!cli.read("state/leases.json").contains("spare"))
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") == nil)
        // Added again, the account is not linked until `link` runs again.
        #expect(try cli.run(["add", "spare", "--kind", "folder"]).status == 0)
        #expect(try row(cli, "spare")["linked"] as? Bool == false)
    }

    /// After the links are taken out, the text speaks of no links and names no command that the
    /// label no longer answers to.
    @Test func removeAfterAnUnlinkSaysNothingOfLinks() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let unlinked = try cli.runOnTerminal(["unlink", "spare"], typing: "spare\n")
        #expect(unlinked.status == 0, "\(text(unlinked.stderr))")
        let out = try cli.run(["remove", "spare"])
        #expect(out.status == 0, "\(text(out.stderr))")
        let shown = text(out.stdout)
        #expect(
            shown.contains(
                "The folder ~/.agent-balancer/accounts/spare/.claude stays, with the account's chats, and so does its login. Deleting that folder deletes those chats for good."
            ), "\(shown)")
        #expect(!shown.contains("links"))
        #expect(!shown.contains("agent-balancer unlink"))
    }

    /// A pick that names a folder account has a recent lease, so a remove at once keeps its launch
    /// file as it keeps a token account's: a chat that starts from the pick still finds it. Upkeep
    /// deletes it once the lease has ended.
    @Test func removeKeepsTheLaunchFileOfARecentPickOfAFolderAccount() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let pick = try cli.run(["pick", "--json", "--exclude", "main"])
        #expect(pick.status == 0, "\(text(pick.stderr))")
        let files = cli.dataEntries().filter {
            $0.path.contains("/" + LaunchFiles.folder + "/spare/")
        }
        #expect(files.count == 1, "\(files)")
        let out = try cli.run(["remove", "spare"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(text(out.stdout).contains("Kept 1 launch file"), "\(text(out.stdout))")
        #expect(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        let gone = Upkeep.run(
            context: context(cli), snapshot: .empty, openLeases: [], leaseMinutes: 1, keepDays: 1,
            now: Date().addingTimeInterval(3_600))
        #expect(gone == 1)
        #expect(files.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }

    /// There is no folder to stay when a person deleted it by hand.
    @Test func removeOfAMissingFolderSaysNothingStays() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try FileManager.default.removeItem(atPath: try folderPath(cli))
        let out = try cli.run(["remove", "spare"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(text(out.stdout).contains("Removed 'spare'."))
        #expect(!text(out.stdout).contains("stays"), "\(text(out.stdout))")
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") == nil)
    }

    /// A folder below `accounts/` that no account names is listed as a warning: it is what `remove`
    /// leaves on purpose, and what a label changed by hand in config.json leaves. Nothing in it is
    /// opened and the exit code does not change.
    @Test func doctorListsAnAccountsFolderThatBelongsToNoAccountAndOpensNothingInIt() throws {
        let cli = try setUp(login: false)
        defer { cli.cleanup() }
        let place = "~/.agent-balancer/accounts/spare"
        #expect(!text(try cli.run(["doctor"]).stdout).contains(place))
        // A label changed by hand in config.json leaves the folder of the old one.
        let store = ConfigStore(context: context(cli))
        var config = try store.loadRequired()
        config.accounts[0].label = "bench"
        try store.save(config)
        let folder = URL(fileURLWithPath: try folderPath(cli))
        let canary = Canary(name: "left-chat", value: EngineHomes.token("eyJ"))
        try canary.value.write(
            to: folder.appendingPathComponent("chat.jsonl"), atomically: true, encoding: .utf8)
        let snapshot = TreeSnapshot.take(folder.deletingLastPathComponent())
        let renamed = try cli.run(["doctor"])
        let lines = text(renamed.stdout).split(separator: "\n").filter { $0.contains(place) }
        #expect(
            lines == [
                "Warning: `\(place)` belongs to no account. `agent-balancer remove` and `agent-balancer uninstall` leave a folder like this on purpose, with its chats and login. If you changed an account's label in config.json, change it back: the folder is named for the label. Delete the folder yourself once you no longer need it."
            ], "\(lines)")
        #expect(Gathered.found([canary], in: renamed.stdout + renamed.stderr).isEmpty)
        #expect(TreeSnapshot.take(folder.deletingLastPathComponent()) == snapshot)
        // With no account left the folder is still listed, and the warning alone does not fail.
        config.accounts.removeAll()
        try store.save(config)
        let removed = try cli.run(["doctor"])
        #expect(removed.status == 0, "\(text(removed.stdout))")
        #expect(text(removed.stdout).contains(place))
    }

    /// A projects link of the person's own leads somewhere else, so deleting the folder deletes
    /// no chats. Nothing behind the link is read.
    @Test func removeNamesWhereTheChatsLieWhenProjectsIsALink() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let elsewhere = cli.home.appendingPathComponent("chats-elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: try folderPath(cli) + "/projects", withDestinationPath: elsewhere.path)
        let out = try cli.run(["remove", "spare"])
        #expect(out.status == 0, "\(text(out.stderr))")
        let shown = text(out.stdout)
        #expect(
            shown.contains(
                "Its chats lie in the folder that its projects link leads to, and they stay."),
            "\(shown)")
        #expect(!shown.contains("Deleting that folder"))
    }

    @Test func theHelpOfRemoveNamesTheLinkStep() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        // The page wraps its lines.
        let help = try LeakMatrixTests.help(["remove"]).split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        #expect(
            help.contains(
                "To take its links out too, run `agent-balancer unlink <label>` first."), "\(help)")
    }

    // MARK: share-sessions

    /// A home whose default folder and account `spare` each have a `sessions` folder of their own.
    func setUpSessions() throws -> CLIHome {
        let cli = try setUp()
        try linked(cli)
        for folder in [cli.home.path + "/.claude", try folderPath(cli)] {
            try FileManager.default.createDirectory(
                atPath: folder + "/sessions", withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        try "own".write(
            toFile: folderPath(cli) + "/sessions/2.key", atomically: true, encoding: .utf8)
        return cli
    }

    /// Lists a running session of the account in its `sessions`: the test's own process. Unless
    /// `held` is false, as before a chat's first start hook or shell command, the account has the
    /// folder Claude Code makes for that session.
    func liveSession(
        _ cli: CLIHome, _ id: String, name: String, job: String? = nil, held: Bool = true
    ) throws {
        var record: [String: Any] = [
            "sessionId": id, "pid": Int(ProcessInfo.processInfo.processIdentifier), "name": name,
        ]
        record["jobId"] = job
        try JSONSerialization.data(withJSONObject: record).write(
            to: URL(fileURLWithPath: folderPath(cli)).appendingPathComponent("sessions/\(id).json"))
        guard held else { return }
        try FileManager.default.createDirectory(
            atPath: folderPath(cli) + "/session-env/\(id)", withIntermediateDirectories: true)
    }

    /// Runs `share-sessions <label> <setting>` at a terminal, with `typing`, or else the label, at
    /// its prompt.
    func share(
        _ cli: CLIHome, _ setting: String, label: String = "spare", typing: String? = nil
    ) throws -> Support.Output {
        try cli.run(["share-sessions", label, setting], stdin: typing ?? label + "\n")
    }

    /// What sharing brings into reach, word for word: before the change it says "can then", and
    /// after it "can now".
    func reach(_ when: String, of account: String = "spare") -> String {
        "Any chat on \(account), on your login account, on a token account and on any other account that shares can \(when) send instructions to any of the others. This includes a chat that skips permission prompts."
    }

    /// Whether the account's own `sessions` folder, with its note, is where it belongs.
    func hasOwnSessions(_ cli: CLIHome) throws -> Bool {
        try destination(cli, "sessions") == nil
            && (try? String(
                contentsOfFile: folderPath(cli) + "/sessions/2.key", encoding: .utf8)) == "own"
    }

    @Test func theMenuAppTurnsSharingOnAndOffAndEveryCommandKnowsTheLink() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let app = try StandIn(Self.appProgram, in: cli.home)
        // A pipe as input, as the app runs the tool. It has asked the person itself.
        func share(_ cli: CLIHome, _ setting: String) throws -> Support.Output {
            try app.run(cli, ["share-sessions", "spare", setting])
        }
        #expect(try row(cli, "spare")["sessionsShared"] as? Bool == false)
        let on = try share(cli, "on")
        #expect(on.status == 0, "\(text(on.stderr))")
        #expect(
            text(on.stdout) == """
                'spare' now shares its sessions.
                \(reach("now"))
                Its earlier sessions folder is kept as `sessions-before-sharing` in the account folder.

                """)
        #expect(try destination(cli, "sessions")?.hasSuffix("/.claude/sessions") == true)
        // Rebuilt at the end, so the saved status already shows it.
        #expect(cli.read("state/status.json").contains(#""sessionsShared" : true"#))
        let shared = try row(cli, "spare")
        #expect(shared["sessionsShared"] as? Bool == true && shared["linked"] as? Bool == true)
        let again = try share(cli, "on")
        #expect(
            again.status == 0
                && text(again.stdout)
                    == "'spare' already shares its sessions. Nothing was changed.\n"
        )

        let verify = try cli.run(["verify", "spare", "--no-reading"])
        #expect(verify.status == 0)
        #expect(
            text(verify.stdout)
                == "sessions: shared with the default folder\nverify spare: passed\n")
        let doctor = text(try cli.run(["doctor"]).stdout)
        #expect(doctor.contains("  links: intact\n  sessions: shared with the default folder\n"))
        #expect(try cli.run(["pick", "--json", "--exclude", "main"]).status == 0)

        let off = try share(cli, "off")
        #expect(
            off.status == 0 && text(off.stdout) == "'spare' no longer shares its sessions.\n",
            "\(text(off.stderr))")
        #expect(try hasOwnSessions(cli))
        #expect(try row(cli, "spare")["sessionsShared"] as? Bool == false)
        let none = try share(cli, "off")
        #expect(
            none.status == 0
                && text(none.stdout)
                    == "'spare' does not share its sessions. Nothing was changed.\n"
        )
        #expect(!text(try cli.run(["doctor"]).stdout).contains("  sessions: "))
    }

    @Test func aTerminalIsToldWhatSharingAllowsAndTypesTheLabelBack() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let help = text(try cli.run(["share-sessions", "--help"]).stdout)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(help.contains(" " + reach("then", of: "the account") + " "), "\(help)")
        let prompt = "\(reach("then"))\nType the label (spare) to share its sessions: "
        for answer in ["", "\n", "yes\n", "main\n"] {
            let out = try share(cli, "on", typing: answer)
            #expect(out.status == 1 && text(out.stdout) == prompt, "\(answer)")
            #expect(text(out.stderr) == "Error: Not confirmed. Nothing was changed.\n")
            #expect(try hasOwnSessions(cli))
        }
        let on = try share(cli, "on")
        #expect(on.status == 0, "\(text(on.stderr))")
        #expect(text(on.stdout).hasPrefix(prompt + "'spare' now shares its sessions.\n"))
        // Nothing to do, and ending it, ask nothing.
        for (setting, said) in [
            ("on", "'spare' already shares its sessions. Nothing was changed.\n"),
            ("off", "'spare' no longer shares its sessions.\n"),
        ] {
            let out = try share(cli, setting, typing: "")
            #expect(out.status == 0 && text(out.stdout) == said, "\(text(out.stderr))")
        }
        #expect(try hasOwnSessions(cli))
        // A refusal comes before the question.
        try liveSession(cli, "0f8fad5b-d9cb-469f", name: "n")
        #expect(try share(cli, "on").stdout.isEmpty)
    }

    /// Only a link in place counts: an account whose link is broken shares nothing.
    @Test(arguments: [
        ["share-sessions", "spare", "off"], ["unlink", "spare"], ["remove", "spare"],
    ])
    func theEndOfSharingSaysWhoStillReachesEachOtherWhileAnotherAccountShares(
        command: [String]
    ) throws {
        let stays =
            "\nChats on your login account, your token accounts and any other account that shares still reach each other.\n"
        for other in ["on", "off", "broken"] {
            let cli = try setUpSessions()
            defer { cli.cleanup() }
            #expect(try cli.run(["add", "other", "--kind", "folder"]).status == 0)
            #expect(try share(cli, "on").status == 0)
            if other != "off" { #expect(try share(cli, "on", label: "other").status == 0) }
            if other == "broken" {
                let folder = try FolderPaths.configDir(context: context(cli), label: "other")
                try FileManager.default.removeItem(at: folder.appendingPathComponent("sessions"))
            }
            let out = try cli.runOnTerminal(command, typing: "spare\n")
            #expect(out.status == 0, "\(text(out.stderr))")
            #expect(text(out.stdout).contains(stays) == (other == "on"), "\(text(out.stdout))")
            #expect(try hasOwnSessions(cli))
        }
    }

    @Test func aDamagedJobRecordOfAnotherAccountDoesNotStopSharing() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try cli.run(["add", "alone", "--kind", "folder"]).status == 0)
        let alone = try FolderPaths.configDir(context: context(cli), label: "alone")
        let job = alone.appendingPathComponent("jobs/j1")
        try FileManager.default.createDirectory(at: job, withIntermediateDirectories: true)
        try "not json".write(
            to: job.appendingPathComponent("state.json"), atomically: true, encoding: .utf8)
        let done = try share(cli, "on")
        #expect(done.status == 0, "\(text(done.stderr))")
        #expect(try destination(cli, "sessions") != nil)
    }

    /// The Manage accounts window on this build's own tool. The window starts one file, whose
    /// interpreter stands in for the menu app and stays the tool's parent.
    @MainActor func manageWindow(_ cli: CLIHome) throws -> ManageViewModel {
        let app = try StandIn(Self.appProgram, in: cli.home)
        let start = cli.home.appendingPathComponent("stand-in/agent-balancer")
        try "#!\(app.url.path)\n\"\(cli.exe.path)\" \"$@\"\nexit $?\n".write(
            to: start, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: start.path)
        let context = context(cli)
        return ManageViewModel(
            context: context,
            runner: CLIRunner(
                context: context, candidates: [start], versionWait: MainActorWait.ceiling))
    }

    /// The window's own buttons against this build's own tool: Share sessions makes the link, Stop
    /// sharing puts the account's own folder back, and while a session runs neither changes a
    /// thing, the bar shows the tool's refusal whole, and it names the session the sheet asked to
    /// close.
    @Test @MainActor func theManageButtonsShareAndStopSharingThroughTheTool() async throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let window = try manageWindow(cli)
        for on in [true, false] {
            #expect(try row(cli, "spare")["sessionsShared"] as? Bool == !on)
            window.reload()
            window.selection = "spare"
            #expect(window.panel?.sharedSessions?.row.value == (on ? "Off" : "On"))
            try liveSession(cli, "c0ffee00-window", name: "build")
            #expect(try row(cli, "spare")["inUse"] != nil)
            window.reload()
            window.openSharing(on)
            #expect(window.sharingSheet.list == ["build (c0ffee00)"], "\(on)")
            await window.confirmSharing()
            let refusal = try #require(window.bar)
            #expect(!refusal.ok && refusal.text.contains("chat c0ffee00"), "\(refusal.text)")
            #expect(refusal.text.hasSuffix("Nothing was changed."), "\(refusal.text)")
            #expect(try hasOwnSessions(cli) == on, "\(on)")
            // The person closed it.
            for path in ["sessions/c0ffee00-window.json", "session-env/c0ffee00-window"] {
                try FileManager.default.removeItem(atPath: folderPath(cli) + "/" + path)
            }
            window.openSharing(on)
            await window.confirmSharing()
            #expect(window.bar?.ok == true, "\(on): \(window.bar?.text ?? "nothing ran")")
            #expect(window.panel?.sharedSessions?.row.value == (on ? "On" : "Off"))
            #expect(try hasOwnSessions(cli) == !on, "\(on)")
        }
    }

    // MARK: Who may ask

    static let appProgram = "AgentBalancerBar.app/Contents/MacOS/AgentBalancerBar"

    /// A program that starts the tool: a copy of the system's shell under another name, which stays
    /// the tool's parent until the tool ends.
    struct StandIn {
        let url: URL

        init(_ path: String, in folder: URL) throws {
            url = folder.appendingPathComponent("stand-in").appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // A second stand-in of the same name in one home replaces the first.
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/bash"), to: url)
            // macOS ends a copy that still has the system's own signature.
            let signed = try Support.run(
                URL(fileURLWithPath: "/usr/bin/codesign"), ["--force", "--sign", "-", url.path],
                env: ["PATH": "/usr/bin:/bin"])
            #expect(signed.status == 0, "\(text(signed.stderr))")
        }

        /// Starts the tool with `args`, through each of `between` in turn, on a terminal when
        /// `typing` is set and with a pipe otherwise. `first` runs before that.
        func run(
            _ cli: CLIHome, _ args: [String], between: [URL] = [], first: String = "",
            typing: String? = nil
        ) throws -> Support.Output {
            let next = #""$0" "$@"; exit $?"#
            // Each program but the last starts the next one with the same line.
            var words = [cli.exe.path] + args
            for program in between.reversed() { words = [program.path, "-c", next] + words }
            let all = ["-c", first + next] + words
            let env = ["HOME": cli.home.path, "PATH": "/usr/bin:/bin", "SELF": url.path]
            guard let typing else { return try Support.run(url, all, env: env) }
            return try Support.runOnTerminal(url, all, env: env, input: typing)
        }
    }

    @Test func aChatProgramAboveTheToolIsRefusedAtAnyLevel() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let chat = try StandIn("codex", in: cli.home)
        let app = try StandIn(Self.appProgram, in: cli.home)
        let shell = URL(fileURLWithPath: "/bin/bash")
        let refusal = "Error: \(Messages.startedByChat)\n"
        func refused(_ setting: String) throws {
            let args = ["share-sessions", "spare", setting]
            let manifest = cli.read("links.json")
            for out in [
                try chat.run(cli, args, typing: "spare\n"), try chat.run(cli, args),
                try chat.run(cli, args, between: [shell], typing: "spare\n"),
                // An app that a chat started is a chat's app, whoever clicks in it.
                try chat.run(cli, args, between: [app.url]),
            ] {
                #expect(out.status == 1 && out.stdout.isEmpty, "\(text(out.stdout))")
                #expect(text(out.stderr) == refusal)
            }
            #expect(cli.read("links.json") == manifest)
        }
        try refused("on")
        #expect(try hasOwnSessions(cli))
        #expect(try share(cli, "on").status == 0)
        try refused("off")
        #expect(try destination(cli, "sessions") != nil)
    }

    @Test func aChatProgramAboveTheToolIsRefusedForTheOlderConsentCommands() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let chat = try StandIn("codex", in: cli.home)
        let before = cli.read("config.json")
        let commands = [
            ["config", "set", "spare", "email", "other@example.com"],
            ["config", "set-main", "spare"], ["config", "clear-main", "main"], ["remove", "spare"],
        ]
        for args in commands {
            for out in [try chat.run(cli, args), try chat.run(cli, args, typing: "spare\n")] {
                #expect(out.status == 1 && out.stdout.isEmpty, "\(args): \(text(out.stdout))")
                #expect(text(out.stderr) == "Error: \(Messages.startedByChat)\n", "\(args)")
            }
        }
        #expect(cli.read("config.json") == before)
    }

    @Test func aDeletedSharedFolderIsNotInPlaceAndRepairTakesItOutOfTheList() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let commands = cli.home.appendingPathComponent(".claude/commands")
        try FileManager.default.createDirectory(at: commands, withIntermediateDirectories: true)
        try linked(cli)
        #expect(try destination(cli, "commands") != nil)
        try FileManager.default.removeItem(at: commands)
        let plain = try cli.runOnTerminal(["link", "spare"], typing: "spare\n")
        #expect(plain.status == 1, "\(text(plain.stdout))")
        #expect(!text(plain.stdout).contains("every link is in place"))
        #expect(text(plain.stderr).contains("link --repair spare"), "\(text(plain.stderr))")
        #expect(try cli.run(["verify", "spare", "--no-reading"]).status == 1)
        // The link itself is gone too, so only the list still names it.
        try FileManager.default.removeItem(atPath: folderPath(cli) + "/commands")
        let repair = try cli.runOnTerminal(["link", "--repair", "spare"], typing: "spare\n")
        #expect(repair.status == 0, "\(text(repair.stderr))")
        #expect(try cli.run(["verify", "spare", "--no-reading"]).status == 0)
        #expect(try destination(cli, "CLAUDE.md") != nil)
    }

    @Test func aRightLinkThatTheListDoesNotNameIsAChangeToMake() throws {
        for repair in [false, true] {
            let cli = try setUp()
            defer { cli.cleanup() }
            try linked(cli)
            let skills = cli.home.appendingPathComponent(".claude/skills")
            try FileManager.default.createDirectory(at: skills, withIntermediateDirectories: true)
            let real = try #require(realpath(skills.path, nil))
            defer { free(real) }
            // The person made the right link by hand, so the list does not name it.
            try FileManager.default.createSymbolicLink(
                atPath: folderPath(cli) + "/skills", withDestinationPath: String(cString: real))
            #expect(try cli.run(["verify", "spare", "--no-reading"]).status == 1)
            let args = repair ? ["link", "--repair", "spare"] : ["link", "spare"]
            let dry = try cli.run(args + ["--dry-run"])
            #expect(dry.status == 0, "\(repair) \(text(dry.stderr))")
            #expect(!text(dry.stdout).contains("Nothing to change"), "\(repair)")
            #expect(text(dry.stdout).contains("Plan digest: "), "\(repair)")
            let out = try cli.runOnTerminal(args, typing: "spare\n")
            #expect(out.status == 0, "\(repair) \(text(out.stderr))")
            #expect(try cli.run(["verify", "spare", "--no-reading"]).status == 0, "\(repair)")
            // Listed now, so the next run has nothing to change.
            #expect(text(try cli.run(args + ["--dry-run"]).stdout).contains("Nothing to change"))
        }
    }

    @Test func onlyTheAppItselfOrATerminalMayAsk() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let on = ["share-sessions", "spare", "on"]
        let shell = try StandIn("helper", in: cli.home)
        let app = try StandIn(Self.appProgram, in: cli.home)
        for out in [
            try shell.run(cli, on), try cli.runPiped(on, stdin: "spare\n"),
            // The app further up did not ask for this.
            try app.run(cli, on, between: [shell.url]),
        ] {
            #expect(out.status == 1 && out.stdout.isEmpty)
            #expect(text(out.stderr) == "Error: \(Messages.needsPersonOrApp)\n")
        }
        // A program whose file is gone has no name the tool could judge.
        let gone = try StandIn(
            Self.appProgram.replacingOccurrences(of: ".app", with: "-old.app"), in: cli.home)
        let unknown = try gone.run(cli, on, first: #"/bin/unlink "$SELF"; "#)
        #expect(unknown.status == 1)
        #expect(text(unknown.stderr) == "Error: \(Messages.callerUnknown)\n")
        #expect(try hasOwnSessions(cli))
        // A second copy of the app gets another bundle name and is the app all the same.
        let second = try StandIn(
            "AgentBalancerBar 2.app/Contents/MacOS/AgentBalancerBar", in: cli.home)
        let done = try second.run(cli, on)
        #expect(done.status == 0, "\(text(done.stderr))")
        #expect(try shell.run(cli, ["share-sessions", "spare", "off"], typing: "").status == 0)
        #expect(try hasOwnSessions(cli))
    }

    @Test func aShellWithTheChatVariableIsRefusedBeforeAnythingElse() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let chat = ["CLAUDE_CODE_CHILD_SESSION": ""]
        func refused(_ setting: String) throws {
            let manifest = cli.read("links.json")
            for out in [
                try cli.runPiped(["share-sessions", "spare", setting], env: chat),
                try cli.runOnTerminal(
                    ["share-sessions", "spare", setting], env: chat, typing: "spare\n"),
            ] {
                #expect(out.status == 1 && out.stdout.isEmpty)
                #expect(text(out.stderr) == "Error: \(Messages.chatShellRefusal)\n")
            }
            #expect(cli.read("links.json") == manifest)
        }
        try refused("on")
        #expect(try hasOwnSessions(cli))
        #expect(try share(cli, "on").status == 0)
        try refused("off")
        #expect(try destination(cli, "sessions") != nil)
    }

    @Test func shareSessionsRefusesWhatIsNoUsableClaudeFolderAccount() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        func refusal(_ args: [String], _ status: Int32 = 1) throws -> String {
            let out = try cli.run(["share-sessions"] + args)
            #expect(out.status == status && out.stdout.isEmpty, "\(args)")
            return text(out.stderr)
        }
        for args in [[], ["spare"], ["spare", "yes"], ["spare", "on", "--yes"], ["spare", "ON"]] {
            _ = try refusal(args, 64)
        }
        for label in ["nobody", "Bad"] {
            #expect(try refusal([label, "on"]) == "Error: \(Messages.noAccountLabelled(label))\n")
        }
        #expect(
            try refusal(["main", "on"])
                == "Error: 'main' is a login account. This command is for a Claude Code folder account only.\n"
        )
        #expect(try cli.run(["add", "cf", "--engine", "codex", "--kind", "folder"]).status == 0)
        #expect(try refusal(["cf", "on"]).contains("'cf' is a Codex account."))
        #expect(try cli.run(["add", "gone", "--kind", "folder"]).status == 0)
        try FileManager.default.removeItem(at: cli.dataRoot.appendingPathComponent("accounts/gone"))
        #expect(try refusal(["gone", "on"]).contains("The folder of 'gone' is missing."))
        let folder = try folderPath(cli)
        chmod(folder, 0o755)
        #expect(try refusal(["spare", "on"]).contains("is wider than 0700."))
        chmod(folder, 0o700)
        #expect(try hasOwnSessions(cli))
        #expect(!cli.read("links.json").contains("sessionsLinks"))
    }

    @Test func eachLiveSessionIsNamedByItsShortIdAndNothingChanges() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let secret = "name-" + Canary.randomTail(12)
        try liveSession(cli, "0f8fad5b-d9cb-469f", name: secret)
        let one = try share(cli, "on")
        #expect(one.status == 1 && one.stdout.isEmpty)
        #expect(
            text(one.stderr)
                == "Error: 'spare' has a live session: chat 0f8fad5b. End it, then try again. If you know of no such chat, a usage check may be running. Try again in a moment. Nothing was changed.\n"
        )
        try liveSession(cli, "7c9e6679-7425-40de", name: secret, job: "7c9e6679")
        let two = text(try share(cli, "on").stderr)
        #expect(two.contains("'spare' has 2 live sessions: "))
        #expect(two.contains("chat 0f8fad5b") && two.contains("background session 7c9e6679"))
        #expect(!two.contains(secret) && !cli.read("logs/agent-balancer.log").contains(secret))
        #expect(try hasOwnSessions(cli))
        // A record nobody can read may be a live session's.
        let records = try folderPath(cli) + "/sessions/"
        for id in ["0f8fad5b-d9cb-469f", "7c9e6679-7425-40de"] {
            try FileManager.default.removeItem(atPath: records + id + ".json")
        }
        try "not json".write(toFile: records + "1.json", atomically: true, encoding: .utf8)
        let unclean = try share(cli, "on")
        #expect(
            unclean.status == 1
                && text(unclean.stderr).hasPrefix("Error: Some session records cannot be read"))
        #expect(try hasOwnSessions(cli))
    }

    /// A record as a chat has it that was opened again from a background session: no job id, and a
    /// job of that session id that ended.
    @Test(arguments: ["done", "stopped"])
    func aChatOpenedAgainFromAFinishedBackgroundSessionStopsTheCommand(state: String) throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let id = "0f8fad5b-d9cb-469f"
        let folder = try folderPath(cli)
        let fm = FileManager.default
        try fm.createDirectory(
            atPath: folder + "/jobs/0f8fad5b", withIntermediateDirectories: true)
        try #"{"sessionId":"\#(id)","state":"\#(state)"}"#.write(
            toFile: folder + "/jobs/0f8fad5b/state.json", atomically: true, encoding: .utf8)
        try liveSession(cli, id, name: "n")
        func refused(_ setting: String) throws {
            let out = try share(cli, setting)
            #expect(out.status == 1, "\(setting): \(text(out.stdout))")
            #expect(text(out.stderr).contains("'spare' has a live session: chat 0f8fad5b."))
        }
        try refused("on")
        #expect(try hasOwnSessions(cli))
        try fm.removeItem(atPath: folder + "/sessions/\(id).json")
        #expect(try share(cli, "on").status == 0)
        try liveSession(cli, id, name: "n")
        try refused("off")
        #expect(try destination(cli, "sessions") != nil)
    }

    /// A worker goes on in the same process after its job ended, so every change of the folder
    /// waits for it, although no account counts it.
    @Test(
        arguments: ["done", "stopped", "failed"],
        [
            ["share-sessions", "spare", "on"], ["share-sessions", "spare", "off"],
            ["unlink", "spare"], ["remove", "spare"], ["uninstall"],
        ])
    func aBackgroundSessionThatEndedStopsEachChangeWhileItsProcessRuns(
        state: String, command: [String]
    ) throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let shares = command.last != "on"
        if shares { #expect(try share(cli, "on").status == 0) }
        let id = "7c9e6679-7425-40de"
        let job = try folderPath(cli) + "/jobs/7c9e6679"
        try FileManager.default.createDirectory(atPath: job, withIntermediateDirectories: true)
        try #"{"sessionId":"\#(id)","state":"\#(state)"}"#.write(
            toFile: job + "/state.json", atomically: true, encoding: .utf8)
        try liveSession(cli, id, name: "n", job: "7c9e6679")
        let list = cli.read("links.json")
        let out = try cli.runOnTerminal(command, typing: "spare\n")
        #expect(out.status == 1 && out.stdout.isEmpty, "\(text(out.stdout))")
        #expect(
            text(out.stderr)
                == "Error: 'spare' has a live session: background session 7c9e6679. End it, then try again. Nothing was changed.\n"
        )
        #expect(cli.read("links.json") == list)
        #expect(try shares ? destination(cli, "sessions") != nil : hasOwnSessions(cli))
        let inUse = try row(cli, "spare")["inUse"] as? [String: Any]
        #expect(inUse?["count"] as? Int == 0)
    }

    @Test func aChatOfTheDefaultFolderDoesNotKeepAnAccountFromLeaving() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        let id = "0f8fad5b-d9cb-469f"
        try liveSession(cli, id, name: "n", held: false)
        try FileManager.default.createDirectory(
            atPath: cli.home.path + "/.claude/session-env/\(id)", withIntermediateDirectories: true)
        #expect(!text(try cli.run(["doctor"]).stdout).contains("cannot tell which account"))
        #expect(try share(cli, "off").status == 0)
        #expect(try hasOwnSessions(cli))
    }

    @Test(arguments: [
        ["share-sessions", "spare", "off"], ["unlink", "spare"], ["remove", "spare"], ["uninstall"],
    ])
    func aChatNoAccountHoldsStopsTheEndOfSharingAndIsNotSaidToRunThere(command: [String]) throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        try liveSession(cli, "0f8fad5b-d9cb-469f", name: "n", held: false)
        let out = try cli.runOnTerminal(command, typing: "spare\n")
        #expect(out.status == 1 && out.stdout.isEmpty, "\(text(out.stdout))")
        #expect(
            text(out.stderr)
                == "Error: The tool cannot show that these sessions run on another account than 'spare': chat 0f8fad5b. Accounts that share sessions are listed together. End them, then try again. If you know of no such chat, a usage check may be running. Try again in a moment. Nothing was changed.\n"
        )
        #expect(try destination(cli, "sessions") != nil)
    }

    @Test func doctorNamesOnceTheLiveSessionNoAccountHolds() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        let id = "0f8fad5b-d9cb-469f"
        try liveSession(cli, id, name: "n", held: false)
        /// What `doctor` says about sessions outside the lines of an account.
        func said() throws -> [String] {
            text(try cli.run(["doctor"]).stdout).split(separator: "\n").map(String.init)
                .filter { $0.hasPrefix("sessions: ") }
        }
        #expect(
            try said() == [
                "sessions: the tool cannot tell which account these live sessions run on, so they count for the default folder: chat 0f8fad5b"
            ])
        try liveSession(cli, id, name: "n")
        #expect(try said().isEmpty)
    }

    /// One record that cannot be read stops a change to every account, also when it is on one that
    /// shares nothing. `doctor`, where that refusal sends a person, says which record it is.
    @Test func doctorNamesEachRecordItCannotRead() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let folder = try folderPath(cli)
        let main = cli.home.path + "/.claude"
        let fm = FileManager.default
        func said() throws -> [String] {
            text(try cli.run(["doctor"]).stdout).split(separator: "\n").map(String.init)
                .filter { $0.hasPrefix("sessions: ") && $0.contains("could not be read") }
        }
        func line(_ places: String) -> [String] {
            ["sessions: these records could not be read, so in-use is unknown: \(places)."]
        }
        #expect(try said().isEmpty)
        let job = folder + "/jobs/1a2b3c4d"
        try fm.createDirectory(atPath: job, withIntermediateDirectories: true)
        try "not json".write(toFile: job + "/state.json", atomically: true, encoding: .utf8)
        #expect(try said() == line("`jobs/1a2b3c4d` of 'spare'"))

        // A name from the disk is shown as safely as any other text.
        let odd = ["4242", "7\u{1B}[2J", Canary.realShapeToken()].map {
            main + "/sessions/\($0).json"
        }
        for path in odd { try "not json".write(toFile: path, atomically: true, encoding: .utf8) }
        #expect(
            try said()
                == line(
                    "`sessions/4242.json` of the default folder, `sessions/7\\u{1b}[2J.json` of the default folder, `sessions/[redacted].json` of the default folder, `jobs/1a2b3c4d` of 'spare'"
                ))

        // The folder of ids that says who holds a session, named once for all of them.
        for path in odd + [job] { try fm.removeItem(atPath: path) }
        #expect(try share(cli, "on").status == 0)
        try liveSession(cli, "0f8fad5b-d9cb-469f", name: "n")
        try liveSession(cli, "7c9e6679-7425-40de", name: "n")
        chmod(folder + "/session-env", 0o000)
        defer { chmod(folder + "/session-env", 0o700) }
        #expect(try said() == line("`session-env` of 'spare'"))

        // A whole folder that cannot be listed.
        chmod(folder + "/session-env", 0o700)
        chmod(main + "/sessions", 0o000)
        defer { chmod(main + "/sessions", 0o700) }
        #expect(try said() == line("`sessions` of the default folder"))
    }

    @Test func offRefusesWhileTheRecordCannotBeReadAndTheLinkIsInPlace() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        let damaged = #"{"schemaVersion":1,"sessionsLinks":[{"path":7}]}"#
        try Data(damaged.utf8).write(to: cli.dataRoot.appendingPathComponent("links.json"))
        for setting in ["off", "on"] {
            let out = try share(cli, setting)
            #expect(out.status == 1 && out.stdout.isEmpty, "\(text(out.stdout))")
            #expect(text(out.stderr).hasPrefix("Error: links.json cannot be read"))
        }
        #expect(cli.read("links.json") == damaged)
        #expect(try destination(cli, "sessions") != nil)
    }

    /// Version 1.4.0 saves links.json without the list of sessions links, and a person moves a
    /// damaged file aside. The link stays in the account's folder both times.
    @Test func aSharingAccountWhoseLinkNoListNamesIsNotCalledUnshared() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        let url = cli.dataRoot.appendingPathComponent("links.json")
        var list = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        list["sessionsLinks"] = nil
        try JSONSerialization.data(withJSONObject: list).write(to: url)
        let off = try share(cli, "off")
        #expect(off.status == 1 && off.stdout.isEmpty, "\(text(off.stdout))")
        #expect(
            text(off.stderr)
                == "Error: `~/.agent-balancer/accounts/spare/.claude/sessions` is a link that links.json does not list, so the tool left it. The chats of 'spare' share the sessions it leads to. End those chats, then delete the link yourself. Nothing was changed.\n"
        )
        let out = try cli.run(["remove", "spare"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(
            text(out.stdout).hasSuffix(
                "\nThe `sessions` link of 'spare' stays in its folder, because links.json does not list it. If you keep that folder, end its chats, then delete the link yourself, or chats there still share the sessions it leads to.\n"
            ), "\(text(out.stdout))")
        #expect(!text(out.stdout).contains("no longer shares"))
        #expect(text(out.stdout).contains("still kept as `sessions-before-sharing` in"))
        #expect(try destination(cli, "sessions") != nil)
    }

    @Test func verifyAndDoctorNameASessionsLinkThatNoListNames() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        let url = cli.dataRoot.appendingPathComponent("links.json")
        var list = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        list["sessionsLinks"] = nil
        try JSONSerialization.data(withJSONObject: list).write(to: url)
        let line =
            "sessions: `~/.agent-balancer/accounts/spare/.claude/sessions` is a link that links.json does not list, so the tool left it. The chats of 'spare' share the sessions it leads to."
        let verify = try cli.run(["verify", "spare", "--no-reading"])
        #expect(verify.status == 0, "\(text(verify.stderr))")
        #expect(text(verify.stdout).contains(line), "\(text(verify.stdout))")
        let doctor = try cli.run(["doctor"])
        #expect(text(doctor.stdout).contains("  " + line), "\(text(doctor.stdout))")
        // The line is a note, not an error.
        #expect(!text(verify.stdout + doctor.stdout).contains("Error sessions"))
    }

    /// A link that a person put in place of the tool's own, which links.json still lists. The
    /// refusal is one line, the same in the window, and following it ends the sharing.
    @Test @MainActor func offSaysHowToFinishWhenAnotherLinkTookThePlaceOfTheToolsOwn()
        async throws
    {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        let path = try folderPath(cli) + "/sessions"
        let other = cli.home.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        let list = cli.read("links.json")
        let line =
            "Error: `~/.agent-balancer/accounts/spare/.claude/sessions` is a link, but not the one the tool made, so the tool left it. The chats of 'spare' share the sessions it leads to. End those chats, delete the link yourself, then run `agent-balancer share-sessions spare off` again to finish. Nothing was changed."
        // One made by hand can also reach the tool's own target by another path, so the line does
        // not say that it leads somewhere else.
        let same = try #require(try destination(cli, "sessions"))
            .replacingOccurrences(of: "/.claude/", with: "/.claude/./")
        for target in [same, other.path] {
            try FileManager.default.removeItem(atPath: path)
            try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
            let off = try share(cli, "off")
            #expect(off.status == 1 && off.stdout.isEmpty, "\(target): \(text(off.stdout))")
            #expect(text(off.stderr) == line + "\n", "\(target)")
        }

        #expect(try row(cli, "spare")["sessionsShared"] as? Bool == false)
        let window = try manageWindow(cli)
        window.selection = "spare"
        window.openSharing(false)
        await window.confirmSharing()
        #expect(window.bar?.ok == false && window.bar?.text == line, "\(window.bar?.text ?? "")")
        #expect(try destination(cli, "sessions") == other.path && cli.read("links.json") == list)

        try FileManager.default.removeItem(atPath: path)
        let done = try share(cli, "off")
        #expect(
            done.status == 0 && text(done.stdout) == "'spare' no longer shares its sessions.\n",
            "\(text(done.stderr))")
        #expect(try hasOwnSessions(cli))
    }

    /// A link that a person put in place of the tool's own stays on a `remove`, with the text that
    /// says so, as one that no list names does.
    @Test func removeLeavesALinkThatTookThePlaceOfTheToolsOwnAndSaysSo() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        let path = try folderPath(cli) + "/sessions"
        let other = cli.home.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        try FileManager.default.removeItem(atPath: path)
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: other.path)
        let out = try cli.run(["remove", "spare"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(
            text(out.stdout).contains(
                "The `sessions` link of 'spare' stays in its folder, because links.json does not list it."
            ), "\(text(out.stdout))")
        #expect(try destination(cli, "sessions") == other.path)
        #expect(!text(out.stdout).contains("no longer shares"))
    }

    /// The link is out by the time the list is saved, so a stop there never reads as no change.
    @Test(arguments: [
        ["share-sessions", "spare", "off"], ["unlink", "spare"], ["remove", "spare"],
    ])
    func theEndOfSharingIsSaidWhenItsListCannotBeSaved(command: [String]) throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        let list = cli.dataRoot.appendingPathComponent("links.json").path
        #expect(chflags(list, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(list, 0) }
        let out = try cli.runOnTerminal(command, typing: "spare\n")
        #expect(out.status == 1)
        #expect(
            text(out.stderr)
                == "Error: Refused `~/.agent-balancer/links.json`: it has the `uchg` flag set, so the tool cannot replace or delete it. Run `chflags nouchg ~/.agent-balancer/links.json` in Terminal. 'spare' no longer shares its sessions, but links.json still lists the link. Run `agent-balancer share-sessions spare off` again to finish.\n"
        )
        #expect(try hasOwnSessions(cli))
        #expect(chflags(list, 0) == 0)
        #expect(try share(cli, "off").status == 0)
        #expect(!cli.read("links.json").contains("sessionsLinks"))
    }

    @Test func anOffThatStopsPartWayShowsInTheSavedStatus() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        #expect(!cli.read("state/status.json").contains("sessions_link_broken"))
        let aside = try folderPath(cli) + "/sessions-before-sharing"
        #expect(chflags(aside, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(aside, 0) }
        let out = try share(cli, "off")
        #expect(out.status == 1 && out.stdout.isEmpty)
        #expect(
            text(out.stderr)
                == "Error: The sessions link of 'spare' is out, but its earlier sessions folder could not be put back. It is kept as `sessions-before-sharing` in the account folder. Run `agent-balancer share-sessions spare off` again.\n"
        )
        let saved = cli.read("state/status.json")
        #expect(saved.contains("sessions_link_broken"))
        #expect(!saved.contains(#""sessionsShared" : true"#))
        #expect(chflags(aside, 0) == 0)
        #expect(try share(cli, "off").status == 0)
        #expect(try hasOwnSessions(cli))
    }

    @Test(arguments: [
        ["share-sessions", "spare", "off"], ["unlink", "spare"], ["remove", "spare"],
    ])
    func theEndOfSharingNamesAFolderThatStaysAside(command: [String]) throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let first = try folderPath(cli) + "/sessions-before-sharing"
        try FileManager.default.createDirectory(
            atPath: first, withIntermediateDirectories: false)
        #expect(
            try text(share(cli, "on").stdout).contains("is kept as `sessions-before-sharing-2`"))
        let out = try cli.runOnTerminal(command, typing: "spare\n")
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(
            text(out.stdout).contains(
                "\nAn earlier sessions folder is still kept as `sessions-before-sharing` in the account folder.\n"
            ), "\(text(out.stdout))")
        #expect(try hasOwnSessions(cli) && FileManager.default.fileExists(atPath: first))
    }

    @Test func aBrokenSessionsLinkIsAWarningThatFailsNothing() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        try cli.fakeFixture("logged_in")
        try cli.fake("auth-default.json", cli.fakeRecord("auth.json"))
        try signedIn(cli)
        #expect(try share(cli, "on").status == 0)
        let healthy = try cli.run(["doctor"]).status
        try FileManager.default.removeItem(atPath: folderPath(cli) + "/sessions")
        let warning = "Warning sessions_link_broken: \(Messages.sessionsLinkBroken("spare"))"
        let verify = try cli.run(["verify", "spare", "--no-reading"])
        #expect(verify.status == 0, "\(text(verify.stdout))")
        #expect(text(verify.stdout) == warning + "\nverify spare: passed\n")
        let doctor = try cli.run(["doctor"])
        #expect(doctor.status == healthy, "\(text(doctor.stdout))")
        #expect(text(doctor.stdout).contains("  links: intact\n  \(warning)\n"))
        let pick = try json(try cli.run(["pick", "--json", "--exclude", "main"]))
        #expect(pick["label"] as? String == "spare")
        // The command the warning names repairs it.
        #expect(try share(cli, "on").status == 0)
        #expect(try row(cli, "spare")["sessionsShared"] as? Bool == true)
        #expect(!text(try cli.run(["doctor"]).stdout).contains("sessions_link_broken"))
    }

    /// Each of these texts ends with a command, which a cut would leave unusable.
    @Test func theStatusPrintsAWarningAndAnErrorOfTheLongestLabelWhole() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let label = String(repeating: "x", count: 32)
        #expect(try cli.run(["add", label, "--kind", "folder"]).status == 0)
        #expect(try share(cli, "on", label: label).status == 0)
        let folder = try FolderPaths.configDir(context: context(cli), label: label)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("sessions"))
        let warning = Messages.sessionsLinkBroken(label)
        let broken = text(try cli.run(["status", "--cached"]).stdout)
        #expect(broken.contains("\n  warning sessions_link_broken: \(warning)\n"), "\(broken)")
        #expect(chmod(folder.path, 0) == 0)
        defer { chmod(folder.path, 0o700) }
        let refusal = FolderPaths.refusalText(context: context(cli), label: label)
        let refused = text(try cli.run(["status", "--cached"]).stdout)
        #expect(refused.contains("\n  error check_failed: \(refusal)\n"), "\(refused)")
    }

    @Test func unlinkListsAndTakesOutTheSessionsLinkUnlessASessionIsLive() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        let out = try cli.runOnTerminal(["unlink", "spare"], typing: "spare\n")
        #expect(out.status == 0, "\(text(out.stderr))")
        let shown = text(out.stdout)
        #expect(shown.contains("Links listed for 'spare': 3"))
        #expect(shown.contains("  sessions: a link made by this tool"))
        #expect(shown.contains("Removed 3 links. Left 0 paths that are not the recorded link."))
        #expect(try hasOwnSessions(cli) && destination(cli, "CLAUDE.md") == nil)

        try linked(cli)
        #expect(try share(cli, "on").status == 0)
        try liveSession(cli, "0f8fad5b-d9cb-469f", name: "n")
        let live = try cli.runOnTerminal(["unlink", "spare"], typing: "spare\n")
        #expect(live.status == 1 && text(live.stderr).contains("chat 0f8fad5b"))
        #expect(!text(live.stdout).contains("Type the label"), "it refuses before it asks")
        #expect(try destination(cli, "sessions") != nil && destination(cli, "CLAUDE.md") != nil)
    }

    @Test func unlinkAndUninstallSayThatAnOpenChatLosesTheLinksBeforeTheyAsk() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let loses = "loses your hooks, permission rules and instructions as soon as this runs"
        try liveSession(cli, "0f8fad5b-d9cb-469f", name: "n")
        let unlink = try cli.runOnTerminal(["unlink", "spare"], typing: "no\n")
        let shown = text(unlink.stdout)
        let line = "1 chat runs on 'spare'. It \(loses). End it first."
        #expect(unlink.status == 1 && shown.contains(line), "\(shown)")
        let line1 = try #require(shown.range(of: line))
        let ask = try #require(shown.range(of: "Type the label"))
        #expect(line1.lowerBound < ask.lowerBound)
        let uninstall = try cli.run(["uninstall"], stdin: "no\n")
        #expect(
            text(uninstall.stdout).contains(
                "1 chat runs on an account whose links this removes. It \(loses). End it first."
            ), "\(text(uninstall.stdout))")
        #expect(try destination(cli, "CLAUDE.md") != nil)

        // Records that cannot be read make it a chat that may run.
        try FileManager.default.removeItem(
            atPath: folderPath(cli) + "/sessions/0f8fad5b-d9cb-469f.json")
        try "not json".write(
            toFile: folderPath(cli) + "/sessions/damaged.json", atomically: true, encoding: .utf8)
        let unsure = try cli.runOnTerminal(["unlink", "spare"], typing: "no\n")
        #expect(
            text(unsure.stdout).contains(
                "A chat may run on 'spare', because some session records cannot be read. It would lose your hooks, permission rules and instructions as soon as this runs. End it first."
            ), "\(text(unsure.stdout))")
        // No chat, no line.
        try FileManager.default.removeItem(atPath: folderPath(cli) + "/sessions/damaged.json")
        let quiet = try cli.runOnTerminal(["unlink", "spare"], typing: "no\n")
        #expect(!text(quiet.stdout).contains("End it first"))
    }

    @Test func aRecordThatNamesNoSessionButIsNamedForALiveProcessStopsSharing() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let pid = ProcessInfo.processInfo.processIdentifier
        try "{\"pid\":\"\(pid)\"}".write(
            toFile: folderPath(cli) + "/sessions/\(pid).json", atomically: true, encoding: .utf8)
        let manifest = cli.read("links.json")
        let out = try share(cli, "on")
        #expect(out.status == 1, "\(text(out.stdout))")
        #expect(text(out.stderr) == "Error: \(Messages.sessionRecordsUnclean)\n")
        #expect(try hasOwnSessions(cli) && cli.read("links.json") == manifest)
    }

    @Test func removeTakesTheSessionsLinkOutAndPutsTheFolderBack() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        try liveSession(cli, "0f8fad5b-d9cb-469f", name: "n")
        let manifest = cli.read("links.json")
        let live = try cli.run(["remove", "spare"])
        #expect(live.status == 1)
        #expect(
            text(live.stderr).contains(
                "'spare' has a live session: chat 0f8fad5b. End it, then try again. If you know of no such chat, a usage check may be running. Try again in a moment. Nothing was changed."
            ))
        #expect(cli.read("links.json") == manifest)
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") != nil)
        try FileManager.default.removeItem(
            at: cli.home.appendingPathComponent(".claude/sessions/0f8fad5b-d9cb-469f.json"))

        let out = try cli.run(["remove", "spare"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(
            text(out.stdout).contains(
                "\n'spare' no longer shares its sessions.\nThe folder ~/.agent-balancer/accounts/spare/.claude stays"
            ))
        #expect(try hasOwnSessions(cli))
        #expect(!cli.read("links.json").contains("sessionsLinks"))
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") == nil)
    }

    @Test func aRemoveThatStopsAfterwardsSaysTheAccountSharesNoMore() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        #expect(try cli.run(["pick", "--json", "--exclude", "main"]).status == 0)
        // A launch file that cannot be cleared stops the remove once the links are out.
        let launch = try #require(
            cli.dataEntries().first { $0.lastPathComponent.hasPrefix("l-") })
        // Bytes that are not exactly a pick's may hold a token, so the remove must stop on it.
        try (Data(contentsOf: launch) + Data([0x0A])).write(to: launch)
        #expect(chflags(launch.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(launch.path, 0) }
        let out = try cli.run(["remove", "spare"])
        #expect(out.status == 1)
        #expect(text(out.stderr).hasSuffix(" \(Messages.sharingOffBeforeStop("spare"))\n"))
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") != nil)
        #expect(try hasOwnSessions(cli))
    }

    /// Said too when the remove stops after it forgot the link, since no list names it any more.
    @Test(arguments: [false, true])
    func removeOfARefusedFolderSaysItsSessionsLinkStays(stops: Bool) throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        #expect(try share(cli, "on").status == 0)
        #expect(try cli.run(["pick", "--json", "--exclude", "main"]).status == 0)
        let launch = try #require(
            cli.dataEntries().first { $0.lastPathComponent.hasPrefix("l-") })
        if stops {
            try (Data(contentsOf: launch) + Data([0x0A])).write(to: launch)
            #expect(chflags(launch.path, UInt32(UF_IMMUTABLE)) == 0)
        }
        defer { chflags(launch.path, 0) }
        let folder = try folderPath(cli)
        chmod(folder, 0o755)
        defer { chmod(folder, 0o700) }
        let out = try cli.run(["remove", "spare"])
        #expect(out.status == (stops ? 1 : 0), "\(text(out.stderr))")
        let said = text(stops ? out.stderr : out.stdout)
        #expect(
            said.hasSuffix(
                "The `sessions` link of 'spare' stays in its folder, because the tool changes nothing in a folder it refuses. If you keep that folder, end its chats, then delete the link yourself, or chats there still share the sessions it leads to.\n"
            ), "\(said)")
        #expect(try destination(cli, "sessions") != nil)
        #expect(!cli.read("links.json").contains("sessionsLinks"))
        let kept = try ConfigStore(context: context(cli)).loadRequired().account("spare") != nil
        #expect(kept == stops)
    }

    @Test func anAccountLinkedByAnEarlierVersionNeedsNothing() throws {
        let cli = try setUpSessions()
        defer { cli.cleanup() }
        let manifest = cli.read("links.json")
        #expect(!manifest.contains("sessionsLinks"))
        let verify = try cli.run(["verify", "spare", "--no-reading"])
        #expect(verify.status == 0 && text(verify.stdout) == "verify spare: passed\n")
        let spare = try row(cli, "spare")
        #expect(spare["linked"] as? Bool == true && spare["sessionsShared"] as? Bool == false)
        #expect((spare["warnings"] as? [Any])?.isEmpty == true)
        #expect(try cli.run(["pick", "--json", "--exclude", "main"]).status == 0)
        #expect(cli.read("links.json") == manifest)
        #expect(try hasOwnSessions(cli))
    }

    // MARK: run

    @Test func runStartsClaudeInTheFolderAndAChatShellGetsTheLine() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let folder = try folderPath(cli)
        let before = try cli.run(["run", "spare"])
        #expect(before.status == 1, "an unlinked folder is refused even by name")
        #expect(!text(before.stderr).isEmpty)
        try linked(cli)
        try cli.fake("default.exit", "0")
        let out = try cli.run(["run", "spare", "--", "--model", "opus"])
        #expect(out.status == 0, "\(text(out.stderr))")
        let dirs = cli.fakeRecord("config-dirs.log").split(separator: "\n").map(String.init)
        #expect(dirs.last == folder)
        let args = cli.fakeRecord("args.log").split(separator: "\n").map(String.init)
        let started = try #require(args.last)
        #expect(started.hasPrefix("--settings ") && started.hasSuffix(" --model opus"))

        let printed = try cli.run(["run", "--print-command", "spare", "--", "--model", "opus"])
        #expect(printed.status == 0)
        #expect(text(printed.stdout).hasPrefix("CLAUDE_CONFIG_DIR='\(folder)' claude --settings '"))

        let count = cli.fakeRecord("args.log").count
        let chat = try cli.run(
            ["run", "spare", "--", "--model", "opus"], env: ["CLAUDE_CODE_CHILD_SESSION": "1"])
        #expect(chat.status == 1)
        #expect(text(chat.stdout).contains("agent-balancer run spare -- --model opus"))
        #expect(cli.fakeRecord("args.log").count == count)
    }

    /// The check of the sign-in that `run` makes before it starts holds no pick lock, so a check
    /// that hangs does not keep every other launch from choosing an account.
    @Test func aSignInCheckOfRunThatHangsHoldsNoPickLock() throws {
        let cli = try setUp(login: false)
        defer { cli.cleanup() }
        try linked(cli)
        try cli.fake("default.exit", "0")
        // The first check of `run` answers, the second takes the hold until `go-auth` exists.
        let earlier = cli.fakeRecord("args.log").split(separator: "\n")
            .filter { $0.hasPrefix("auth status") }.count
        try cli.fake("hold-auth", "\(earlier + 1)")
        let task = Process()
        task.executableURL = cli.exe
        task.arguments = ["run", "spare"]
        task.environment = ["HOME": cli.home.path, "PATH": "/usr/bin:/bin"]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        defer { if task.isRunning { task.terminate() } }
        let held = cli.home.appendingPathComponent(".ab-fake/held-auth").path
        let limit = Date().addingTimeInterval(30)
        while !FileManager.default.fileExists(atPath: held), Date() < limit { usleep(50_000) }
        #expect(FileManager.default.fileExists(atPath: held), "the check was never held")
        let began = Date()
        let pick = try cli.run(["pick", "--json", "--dry-run"])
        let took = Date().timeIntervalSince(began)
        try cli.fake("go-auth", "")
        #expect(pick.status == 0 && took < 15, "status \(pick.status) after \(took)")
        let ended = Date().addingTimeInterval(30)
        while task.isRunning, Date() < ended { usleep(50_000) }
        #expect(!task.isRunning && task.terminationStatus == 0)
    }

    // MARK: doctor, status, uninstall

    @Test func doctorAsksForNoTrustStepAndNeverReadsTheClaudeJson() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let canary = Canary.randomTail(24)
        try #"{"projects":{"\#(canary)":{}}}"#.write(
            to: cli.home.appendingPathComponent(".claude.json"), atomically: true, encoding: .utf8)
        let out = try cli.run(["doctor"])
        let shown = text(out.stdout)
        #expect(!shown.contains("trust") && shown.contains(Messages.notCarriedOver))
        #expect(shown.contains("Settings not shared."))
        #expect(shown.contains("session folder: default"))
        #expect(!leakText(cli, out).contains(canary))
        try linked(cli)
        #expect(text(try cli.run(["doctor"]).stdout).contains("links: intact"))
        let inFolder = try cli.run(["doctor"], env: ["CLAUDE_CONFIG_DIR": try folderPath(cli)])
        #expect(text(inFolder.stdout).contains("session folder: folder spare"))
    }

    @Test func statusFillsLinkedAndConfigDirForFolderAccountsOnly() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fakeFixture("logged_in")
        let spare = try row(cli, "spare")
        #expect(spare["linked"] as? Bool == false)
        #expect(spare["configDir"] as? String == "~/.agent-balancer/accounts/spare/.claude")
        #expect((spare["error"] as? [String: Any])?["code"] as? String == "not_linked")
        let main = try row(cli, "main")
        #expect(main["linked"] is NSNull && main["configDir"] is NSNull)
        #expect(main["fullLogin"] as? Bool == true && spare["fullLogin"] as? Bool == true)
    }

    @Test func uninstallRemovesTheLinksAndNeverTheAccountsFolder() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let out = try cli.run(["uninstall"], stdin: "uninstall\n")
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(try destination(cli, "CLAUDE.md") == nil)
        #expect(FileManager.default.fileExists(atPath: try folderPath(cli)))
    }

    @Test func aFolderPickLeaksNothingPersonal() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let out = try cli.run(["pick", "--json", "--exclude", "main"])
        #expect(out.status == 0)
        let answer = try json(out)
        let dir = try folderPath(cli)
        #expect((answer["env"] as? [String: String]) == ["CLAUDE_CONFIG_DIR": dir])
        #expect(answer["launchPrefix"] as? String == "CLAUDE_CONFIG_DIR='\(dir)' ")
        let allowed = [cli.read("config.json"), cli.read("state/status.json")]
        var rest = leakText(cli, out)
        for known in allowed { rest = rest.replacingOccurrences(of: known, with: "") }
        #expect(!rest.contains(Self.email))
        #expect(privateModes(cli).isEmpty)
    }

    @Test func aFolderPicksTextFormPrintsThePrefixAsTheJsonHoldsIt() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let answer = try json(try cli.run(["pick", "--json", "--exclude", "main"]))
        let prefix = try #require(answer["launchPrefix"] as? String)
        let args = try #require(answer["launchArgs"] as? String)
        #expect(prefix == "CLAUDE_CONFIG_DIR='\(try folderPath(cli))' ")
        let plain = try cli.run(["pick", "--exclude", "main"])
        #expect(plain.status == 0)
        #expect(PickCLITests.textField(plain, "launch prefix") == prefix)
        let printed = try #require(PickCLITests.textField(plain, "launch args"))
        #expect(PickCLITests.leaseMasked(printed) == PickCLITests.leaseMasked(args))
    }

    @Test func verifyAndUnlinkNameAnUnknownLabelAndTheKindOfAnotherAccount() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try cli.run(["add", "tk", "--kind", "token"]).status == 0)
        func refusal(_ args: [String]) throws -> String {
            let out = try cli.runOnTerminal(args, typing: "x\n")
            #expect(out.status == 1 && out.stdout.isEmpty, "\(args)")
            return text(out.stderr)
        }
        for command in ["verify", "unlink"] {
            #expect(
                try refusal([command, "nope"]) == "Error: \(Messages.noAccountLabelled("nope"))\n")
            #expect(
                try refusal([command, "main"])
                    == "Error: 'main' is a login account. This command is for a Claude Code folder account only.\n"
            )
            #expect(
                try refusal([command, "tk"])
                    == "Error: 'tk' is a token account. This command is for a Claude Code folder account only.\n"
            )
        }
    }

    @Test func aPlainLinkNamesOneCureWhenTheDefaultFolderCannotBeSearched() throws {
        let cli = try setUp()
        let folder = cli.home.appendingPathComponent(".claude").path
        defer {
            chmod(folder, 0o700)
            cli.cleanup()
        }
        #expect(chmod(folder, 0o000) == 0)
        for args in [["link", "spare"], ["link", "spare", "--repair"]] {
            let out = try cli.runOnTerminal(args, typing: "spare\n")
            let said = text(out.stdout) + text(out.stderr)
            #expect(out.status == 1, "\(args)")
            #expect(said.contains("cannot be searched"), "\(args): \(said)")
            #expect(said.contains("chmod u+rx"), "\(args): \(said)")
            #expect(!said.contains("chmod -h"), "\(args): \(said)")
            #expect(!said.contains("Refused"), "\(args): \(said)")
        }
    }
}
