import Core
import Foundation
import Testing

@testable import Core

private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

/// When `login <label>` runs over a folder that is signed in already: near the end of the expected
/// account's sign-in, and, with `--browser`, over another account's sign-in when the folder holds
/// no chats. Every other signed-in folder is refused.
extension FolderAccountsCLITests {
    /// The folder's answer signed in, with a sign-in that ends `days` from now.
    func ending(_ cli: CLIHome, days: Double, email: String = Self.email) throws -> String {
        let end = ISO8601DateFormatter().string(from: Date().addingTimeInterval(days * 86_400))
        return try String(authJSON(cli, loggedIn: true, email: email).dropLast())
            + #","loginExpiresAt":"\#(end)"}"#
    }

    /// Stages what the folder answers now, and what it answers once a sign-in ran.
    func stage(_ cli: CLIHome, now: String, after: String?) throws {
        try cli.fake("auth.json", now)
        if let after { try cli.fake("auth-after-sign-in.json", after) }
    }

    /// How many times the fake ran `claude auth login` for the expected email.
    func browserSignIns(_ cli: CLIHome) -> Int {
        cli.fakeRecord("args.log").split(separator: "\n")
            .filter { $0 == "auth login --email \(Self.email)" }.count
    }

    func forgetPlan(_ cli: CLIHome) throws {
        let store = ConfigStore(context: context(cli))
        var config = try store.loadRequired()
        let index = try #require(config.accounts.firstIndex { $0.label == "spare" })
        config.accounts[index].expectedPlanTier = nil
        try store.save(config)
    }

    /// Reads `spare` with the wrong account signed in, which its probe reports and the row keeps.
    func refreshFindsTheWrongAccount(_ cli: CLIHome) throws {
        let out = try cli.run(["refresh", "--label", "spare", "--force"])
        #expect(out.status == 1 && text(out.stdout).contains("spare: Error wrong_account"))
        #expect(errorCode(try statusRow(cli)) == "wrong_account")
    }

    static let signOut =
        "`CLAUDE_CONFIG_DIR=~/.agent-balancer/accounts/spare/.claude claude auth logout`"
    static let changeEmail = "`agent-balancer config set spare email <address>`"

    /// Puts one chat of one project in the folder of `spare`.
    func addChat(_ cli: CLIHome) throws {
        let project = URL(fileURLWithPath: try folderPath(cli))
            .appendingPathComponent("projects/-Users-example-work", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: project.appendingPathComponent("x.jsonl"))
    }

    // MARK: Near the end of the expected account's sign-in

    @Test func theCommandAnEndingSignInNamesRenewsIt() throws {
        let cli = try setUp(login: false)
        defer { cli.cleanup() }
        try linked(cli)
        try addChat(cli)
        try stage(cli, now: ending(cli, days: 2), after: ending(cli, days: 30))
        #expect(try cli.run(["signin-check"]).status == 0)
        var signIn = try #require(try statusRow(cli)["signIn"] as? [String: Any])
        #expect(signIn["level"] as? String == "warning")
        let command = try #require(signIn["command"] as? String)
        #expect(command == "agent-balancer login spare")

        let out = try cli.run(command.split(separator: " ").dropFirst().map(String.init))
        #expect(out.status == 0, "\(text(out.stderr)) \(text(out.stdout))")
        #expect(text(out.stdout).contains("The folder holds the expected account."))
        let row = try statusRow(cli)
        signIn = try #require(row["signIn"] as? [String: Any])
        #expect(signIn["level"] as? String == "ok" && signIn["command"] is NSNull)
        let warnings = try #require(row["warnings"] as? [[String: Any]])
        #expect(!warnings.contains { $0["code"] as? String == "login_expiring" })
    }

    /// The first day of each level: a notice, a warning, and an error over a sign-in that has ended
    /// while Claude Code still lists it.
    @Test(arguments: [10, 2, -0.05]) func eachLevelNearTheEndCanBeRenewed(days: Double) throws {
        let cli = try setUp(login: false)
        defer { cli.cleanup() }
        try linked(cli)
        for form in [[], ["--browser"]] {
            try stage(cli, now: ending(cli, days: days), after: ending(cli, days: 30))
            let out = try cli.run(["login", "spare"] + form)
            #expect(out.status == 0, "\(form) \(text(out.stderr)) \(text(out.stdout))")
        }
        #expect(browserSignIns(cli) == 1)
    }

    @Test(arguments: [2, -0.05]) func aRunThatDoesNotRenewSaysSo(days: Double) throws {
        let cli = try setUp(login: false)
        defer { cli.cleanup() }
        try linked(cli)
        try cli.fake("auth-login.exit", "1")
        for form in [[], ["--browser"]] {
            try stage(cli, now: ending(cli, days: days), after: nil)
            let out = try cli.run(["login", "spare"] + form)
            let shown = text(out.stdout)
            #expect(out.status == 1, "\(form)")
            #expect(shown.contains("Error login_expiring: This run did not show a new sign-in"))
            #expect(shown.contains("`agent-balancer login spare --browser`"))
            #expect(!shown.contains("probe") && !shown.contains("Signed in."), "\(form)")
        }
    }

    @Test func aSignInFarFromItsEndStaysRefused() throws {
        let cli = try setUp(login: false)
        defer { cli.cleanup() }
        try linked(cli)
        let now = try ending(cli, days: 20)
        for form in [[], ["--browser"]] {
            try stage(cli, now: now, after: ending(cli, days: 60))
            let out = try cli.run(["login", "spare"] + form)
            #expect(out.status == 1 && text(out.stderr).contains("already signed in"), "\(form)")
            // The staged sign-in took no effect, so none ran.
            #expect(cli.fakeRecord("auth.json") == now, "\(form)")
        }
    }

    @Test func anEndingSignInThatIsNotInTheFolderOrBelongsToAnEarlierEmailStaysRefused() throws {
        let cli = try setUp(login: false)
        defer { cli.cleanup() }
        try linked(cli)
        try addChat(cli)
        let elsewhere = try ending(cli, days: 2).replacingOccurrences(
            of: try folderPath(cli), with: cli.home.appendingPathComponent(".claude").path)
        for form in [[], ["--browser"]] {
            try stage(cli, now: elsewhere, after: ending(cli, days: 30))
            let out = try cli.run(["login", "spare"] + form)
            #expect(out.status == 1, "\(form)")
            #expect(cli.fakeRecord("auth.json") == elsewhere, "\(form)")
        }

        // The registry now expects another account, and the old one's sign-in nears its end.
        let old = try ending(cli, days: 2)
        try stage(cli, now: old, after: ending(cli, days: 30, email: "new@example.com"))
        #expect(try cli.run(["config", "set", "spare", "email", "new@example.com"]).status == 0)
        for form in [[], ["--browser"]] {
            #expect(try cli.run(["login", "spare"] + form).status == 1, "\(form)")
            #expect(cli.fakeRecord("auth.json") == old, "\(form)")
        }
    }

    /// The folder has chats, so the way back is a sign-out by the person, who knows whose they are.
    @Test func aRenewalThatEndsOnAnotherAccountIsReportedAndNamesTheWayBack() throws {
        let cli = try setUp(login: false)
        defer { cli.cleanup() }
        try linked(cli)
        try addChat(cli)
        try stage(
            cli, now: ending(cli, days: 2), after: ending(cli, days: 30, email: "other@example.com")
        )
        let wrong = try cli.run(["login", "spare"])
        #expect(wrong.status == 1)
        #expect(text(wrong.stdout).contains("Error wrong_account:"))
        #expect(!text(wrong.stdout).contains("@"))
        #expect(text(wrong.stdout).contains(Self.signOut))
        // The email was right before this run, so a change of it is no way out.
        #expect(!text(wrong.stdout).contains(Self.changeEmail))
        #expect(try statusRow(cli)["signInCheck"] as? String == "other_account")
        try refreshFindsTheWrongAccount(cli)

        let repaired = try ending(cli, days: 30)
        try cli.fake("auth-after-sign-in.json", repaired)
        for form in [[], ["--browser"]] {
            let refused = try cli.run(["login", "spare"] + form)
            #expect(refused.status == 1, "\(form)")
            #expect(text(refused.stderr).contains(Self.signOut), "\(form)")
            #expect(!text(refused.stderr).contains(Self.changeEmail), "\(form)")
        }
        #expect(browserSignIns(cli) == 0)

        // Signed out as the text says.
        try stage(cli, now: authJSON(cli, loggedIn: false), after: repaired)
        let out = try cli.run(["login", "spare", "--browser"])
        #expect(out.status == 0, "\(text(out.stderr)) \(text(out.stdout))")
        let row = try statusRow(cli)
        #expect(row["signInCheck"] as? String == "signed_in" && row["error"] is NSNull)
        #expect(row["planTier"] as? String == "max_20x")
    }

    @Test func anInteractiveRunThatMovesTheEndEndsAProbesRejection() throws {
        let cli = try setUp(login: false)
        defer { cli.cleanup() }
        try linked(cli)
        try stage(cli, now: ending(cli, days: 2), after: nil)
        try cli.fakeProbe("auth_error.jsonl")
        #expect(try cli.run(["refresh", "--label", "spare", "--force"]).status == 1)
        // An end that only differs by moments is the same sign-in.
        try cli.fake("auth-after-sign-in.json", try ending(cli, days: 2.01))
        let same = try cli.run(["login", "spare"])
        #expect(same.status == 1 && text(same.stdout).contains(Messages.signInNotRenewed("spare")))
        #expect(errorCode(try statusRow(cli)) == "login_rejected")

        try cli.fake("auth-after-sign-in.json", try ending(cli, days: 30))
        #expect(try cli.run(["login", "spare"]).status == 0)
        #expect(try statusRow(cli)["error"] is NSNull)
    }

    @Test func aChatStartsNoSignInOverAnEndingOrAWrongOne() throws {
        let cli = try setUp(login: false)
        defer { cli.cleanup() }
        try linked(cli)
        for email in [Self.email, "other@example.com"] {
            let now = try ending(cli, days: 2, email: email)
            try stage(cli, now: now, after: ending(cli, days: 30))
            for form in [[], ["--browser"]] {
                let out = try cli.run(
                    ["login", "spare"] + form, env: ["CLAUDE_CODE_CHILD_SESSION": "1"])
                #expect(out.status == 1, "\(form)")
                #expect(cli.fakeRecord("auth.json") == now, "\(form)")
            }
        }
    }

    // MARK: Over another account's sign-in

    @Test func aNewFolderSignedInToAnotherAccountCanBeSignedInAgain() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try forgetPlan(cli)
        try linked(cli)
        try stage(
            cli, now: authJSON(cli, loggedIn: false),
            after: authJSON(cli, loggedIn: true, email: "other@example.com"))
        // A second wrong approval changes nothing: the next run can still start.
        for attempt in 1...2 {
            let wrong = try cli.run(["login", "spare", "--browser"])
            let shown = text(wrong.stdout)
            #expect(wrong.status == 1 && shown.contains("Error wrong_account:"), "\(attempt)")
            #expect(shown.contains(Self.changeEmail))
            #expect(shown.contains("`agent-balancer login spare --browser`"))
            // The failure of `login` never sends the person back to `login`, and the block names
            // one command only.
            let first = try #require(
                shown.split(separator: "\n").first { $0.hasPrefix("Error wrong_account:") })
            #expect(!first.contains("agent-balancer"))
            #expect(!shown.contains("`agent-balancer login spare`"))
            #expect(!shown.contains(Messages.wrongAccount("spare", kind: Kind.folder)))
            #expect(!shown.contains(Self.signOut))
            #expect(!shown.contains("@"))
            #expect(browserSignIns(cli) == attempt)
        }

        try refreshFindsTheWrongAccount(cli)

        // Without --browser, `claude` would open on the other account.
        try cli.fake("auth-after-sign-in.json", try authJSON(cli, loggedIn: true))
        let plain = try cli.run(["login", "spare"])
        #expect(plain.status == 1)
        #expect(text(plain.stderr).contains("`agent-balancer login spare --browser`"))
        #expect(cli.fakeRecord("auth.json").contains("other@example.com"))

        let out = try cli.run(["login", "spare", "--browser"])
        #expect(out.status == 0, "\(text(out.stderr)) \(text(out.stdout))")
        #expect(browserSignIns(cli) == 3)
        let row = try statusRow(cli)
        #expect(row["signInCheck"] as? String == "signed_in" && row["error"] is NSNull)
        #expect(row["planTier"] as? String == "max_20x")
        let account = try ConfigStore(context: context(cli)).loadRequired().account("spare")
        #expect(account?.expectedPlanTier == "max_20x")
    }

    /// A plain sign-in run may leave a name in `projects/`, so its wrong approval is told apart
    /// from no chat, and the text names the sign-out.
    @Test func aWrongFirstSignInThatLeftANameInProjectsNamesTheSignOut() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try forgetPlan(cli)
        try linked(cli)
        try addChat(cli)
        try stage(
            cli, now: authJSON(cli, loggedIn: false),
            after: authJSON(cli, loggedIn: true, email: "other@example.com"))
        let wrong = try cli.run(["login", "spare"])
        #expect(wrong.status == 1)
        #expect(text(wrong.stdout).contains(Self.signOut))
        #expect(text(wrong.stdout).contains(Self.changeEmail))
    }

    /// With a plan recorded, the email was right when it was, so no text offers to change it.
    @Test func anEmailWithARecordedPlanIsNotOfferedForAChange() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let other = try authJSON(cli, loggedIn: true, email: "other@example.com")
        try stage(cli, now: other, after: other)
        for form in [[], ["--browser"]] {
            let out = try cli.run(["login", "spare"] + form)
            let said = text(out.stdout) + text(out.stderr)
            #expect(out.status == 1, "\(form)")
            #expect(said.contains("`agent-balancer login spare --browser`"), "\(form)")
            #expect(!said.contains(Self.changeEmail), "\(form)")
        }
        #expect(browserSignIns(cli) == 1)
    }

    /// The expected email is the new one here, so the sign-in in the folder is the one whose chats
    /// it holds.
    @Test(arguments: ["config set", "hand edit"])
    func aSecondAccountStaysOutOfAFolderWithChats(way: String) throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try addChat(cli)
        switch way {
        case "config set":
            #expect(
                try cli.run(["config", "set", "spare", "email", "new@example.com"]).status == 0)
        default:
            try editConfigByHand(cli, "\"\(Self.email)\"", "\"new@example.com\"")
            // The plan of the old email stays, and proves nothing about the new one.
            let account = try ConfigStore(context: context(cli)).loadRequired().account("spare")
            #expect(account?.email == "new@example.com" && account?.expectedPlanTier != nil)
        }
        try expectRefusedForItsChats(cli, emailMayBeWrong: way != "hand edit")
    }

    /// A probe's rejection belongs to the old email. A new email with chats in the folder gets no
    /// sign-in over them, because the plan that proves the account is cleared with the email.
    @Test func aRejectionOfTheOldEmailDoesNotOpenTheFolderForTheNewOne() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try addChat(cli)
        try cli.fakeProbe("auth_error.jsonl")
        #expect(try cli.run(["refresh", "--label", "spare", "--force"]).status == 1)
        #expect(errorCode(try statusRow(cli)) == "login_rejected")
        #expect(
            try cli.run(["config", "set", "spare", "email", "new@example.com"]).status == 0)
        try expectRefusedForItsChats(cli)
    }

    /// The command the row names for a rejection must still work when the folder holds another
    /// account, because the plan shows that the expected account is the one with the chats.
    @Test func aRejectedSignInWithARecordedPlanCanBeReplacedOverChats() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try addChat(cli)
        try cli.fakeProbe("auth_error.jsonl")
        #expect(try cli.run(["refresh", "--label", "spare", "--force"]).status == 1)
        try stage(
            cli, now: authJSON(cli, loggedIn: true, email: "other@example.com"),
            after: authJSON(cli, loggedIn: true))
        let out = try cli.run(["login", "spare", "--browser"])
        #expect(out.status == 0, "\(text(out.stderr)) \(text(out.stdout))")
        #expect(try statusRow(cli)["error"] is NSNull)
    }

    /// A wrong approval over a rejected sign-in, then the right account, is a new sign-in whatever
    /// the two ends are.
    @Test(arguments: [30.0, 25.0, 40.0]) func theExpectedAccountAfterAnotherOneIsANewSignIn(
        days: Double
    ) throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try stage(cli, now: ending(cli, days: 30), after: nil)
        try cli.fakeProbe("auth_error.jsonl")
        #expect(try cli.run(["refresh", "--label", "spare", "--force"]).status == 1)
        try stage(
            cli, now: ending(cli, days: 30, email: "other@example.com"),
            after: ending(cli, days: days))
        let out = try cli.run(["login", "spare"])
        #expect(out.status == 0, "\(text(out.stderr)) \(text(out.stdout))")
        #expect(try statusRow(cli)["error"] is NSNull)
    }

    /// The check after a renewal cannot be read, so the row shows it and no plan stays.
    @Test func aRenewalWhoseCheckCannotBeReadIsRecordedOnTheRow() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try stage(cli, now: ending(cli, days: 10), after: "not a status")
        #expect(try cli.run(["status", "--json"]).status == 0)
        #expect(try statusRow(cli)["planTier"] as? String == "max_20x")
        let out = try cli.run(["login", "spare", "--browser"])
        #expect(out.status == 1)
        #expect(text(out.stdout).contains("Error check_failed"))
        let row = try statusRow(cli)
        #expect(errorCode(row) == "check_failed")
        #expect(row["planTier"] is NSNull)
    }

    /// The email changes while the browser waits, so the check that follows is for the old email
    /// and clears nothing of the new one.
    @Test func anEmailChangedDuringALoginKeepsTheRowsWrongAccount() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try forgetPlan(cli)
        try linked(cli)
        try stage(cli, now: authJSON(cli, loggedIn: true, email: "other@example.com"), after: nil)
        try refreshFindsTheWrongAccount(cli)
        try cli.fake("auth-after-sign-in.json", try authJSON(cli, loggedIn: true))
        let staged = cli.home.appendingPathComponent(".ab-fake/config-after-edit.json")
        try cli.read("config.json").replacingOccurrences(
            of: Self.email, with: "third@example.com"
        ).write(to: staged, atomically: true, encoding: .utf8)
        let target = cli.dataRoot.appendingPathComponent(ConfigStore.fileName)
        try cli.fake("during-sign-in.sh", "cp '\(staged.path)' '\(target.path)'\n")

        _ = try cli.run(["login", "spare", "--browser"])
        let account = try #require(
            try ConfigStore(context: context(cli)).loadRequired().account("spare"))
        #expect(account.email == "third@example.com")
        #expect(errorCode(try statusRow(cli)) == "wrong_account")
    }

    /// A folder with no access, a link to a disk that is not there, and a file.
    @Test(arguments: ["no access", "link", "file"])
    func aProjectsFolderThatCannotBeListedCountsAsChats(entry: String) throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let projects = URL(fileURLWithPath: try folderPath(cli))
            .appendingPathComponent("projects", isDirectory: true)
        switch entry {
        case "link":
            try FileManager.default.createSymbolicLink(
                atPath: projects.path, withDestinationPath: cli.home.path + "/not-mounted")
        case "file": try Data().write(to: projects)
        default:
            try FileManager.default.createDirectory(
                at: projects, withIntermediateDirectories: true)
        }
        #expect(try cli.run(["config", "set", "spare", "email", "new@example.com"]).status == 0)
        if entry == "no access" {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0], ofItemAtPath: projects.path)
        }
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: projects.path)
        }
        try expectRefusedForItsChats(cli)
    }

    private func expectRefusedForItsChats(_ cli: CLIHome, emailMayBeWrong: Bool = true) throws {
        let now = cli.fakeRecord("auth.json")
        try cli.fake(
            "auth-after-sign-in.json", try authJSON(cli, loggedIn: true, email: "new@example.com"))
        for form in [[], ["--browser"]] {
            let out = try cli.run(["login", "spare"] + form)
            let said = text(out.stdout) + text(out.stderr)
            #expect(out.status == 1, "\(form)")
            #expect(said.contains(Messages.oneAccountPerFolder), "\(form)")
            #expect(said.contains(Self.signOut), "\(form)")
            #expect(said.contains(Self.changeEmail) == emailMayBeWrong, "\(form)")
            #expect(!said.contains("@") && !said.contains("example-work"), "\(form)")
            #expect(cli.fakeRecord("auth.json") == now, "\(form)")
        }
        #expect(!cli.fakeRecord("args.log").contains("auth login"))
        let row = try statusRow(cli)
        #expect(row["signInCheck"] as? String == "other_account" && row["planTier"] is NSNull)
    }
}
