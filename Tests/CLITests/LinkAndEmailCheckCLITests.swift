import Core
import Foundation
import Testing

@testable import Core

/// `link <label>` and `config set <label> email <new>` record a sign-in check of the account
/// they act on, as `status` does, so the window reads what the folder holds before it offers
/// Sign in.
extension FolderAccountsCLITests {
    @Test @MainActor func aFolderAddedAgainOverItsSignedInFolderReadsSignedInRightAfterLink()
        throws
    {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try cli.run(["remove", "spare"]).status == 0)
        let added = try cli.run(["add", "spare", "--kind", "folder", "--email", Self.email])
        #expect(added.status == 0)
        var row = try statusRow(cli)
        #expect(row["planTier"] is NSNull && row["signInCheck"] is NSNull)
        let before = cli.fakeRecord("args.log")

        // The kept folder still holds the expected account's sign-in.
        try linked(cli)
        let checked = cli.fakeRecord("args.log").dropFirst(before.count)
        #expect(checked.contains("auth status --json"))
        #expect(cli.fakeRecord("config-dir.txt") == (try folderPath(cli)) + "\n")
        row = try statusRow(cli)
        #expect(row["linked"] as? Bool == true)
        #expect(row["planTier"] as? String == "max_20x")
        #expect(row["signInCheck"] as? String == "signed_in")
        let vm = window(cli)
        let panel = try #require(vm.panel)
        #expect(panel.signInText == "Signed in" && panel.signedIn)
        // No Sign in that `login spare --browser` would refuse as already signed in.
        #expect(panel.signIn == nil)
        var draft = AddDraft()
        draft.label = "spare"
        draft.kind = Kind.folder
        draft.stage = .added
        let step = try #require(vm.addSteps(draft).first { $0.id == 3 })
        #expect(step.state == .done && !step.actionEnabled)
    }

    @Test @MainActor func aNewEmailIsCheckedRightAwayForAFolderAndALoginAccount() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try cli.run(["status", "--json"]).status == 0)

        // The folder now holds the account of the new email: the check `config set` makes
        // places it, so the window reads it as signed in with no Sign in.
        try cli.fake("auth.json", try authJSON(cli, loggedIn: true, email: "new@example.com"))
        let before = cli.fakeRecord("args.log")
        let out = try cli.run(["config", "set", "spare", "email", "new@example.com"])
        #expect(out.status == 0)
        #expect(!String(decoding: out.stdout, as: UTF8.self).contains("Error"))
        #expect(cli.fakeRecord("args.log").dropFirst(before.count).contains("auth status --json"))
        var row = try statusRow(cli)
        #expect(row["planTier"] as? String == "max_20x")
        #expect(row["signInCheck"] as? String == "signed_in")
        let vm = window(cli)
        #expect(vm.panel?.signInText == "Signed in" && vm.panel?.signIn == nil)

        // The folder holds the old account: the check of the new email finds another account.
        try cli.fake("auth.json", try authJSON(cli, loggedIn: true))
        let mistyped = try cli.run(["config", "set", "spare", "email", "third@example.com"])
        #expect(mistyped.status == 0)
        let said = String(decoding: mistyped.stdout, as: UTF8.self)
        let lines = said.split(separator: "\n").map(String.init)
        #expect(lines.first == "Updated email for 'spare'.")
        #expect(
            lines.contains(
                "Error wrong_account: " + Messages.wrongAccount("spare", kind: Kind.folder)))
        #expect(said.contains("`agent-balancer config set spare email <address>`"))
        #expect(!said.contains("@"))
        row = try statusRow(cli)
        #expect(row["planTier"] is NSNull)
        #expect(row["signInCheck"] as? String == "other_account")
        vm.statusMayHaveChanged()
        vm.selection = "spare"
        #expect(vm.panel?.signInText == "Signed in as another account")
        #expect(vm.panel?.signIn == nil)

        // A login account's new email is checked the same way.
        try cli.fake("auth.json", #"{"loggedIn":true,"email":"me@example.com","planTier":"pro"}"#)
        #expect(try cli.run(["config", "set", "main", "email", "me@example.com"]).status == 0)
        let main = try self.row(cli, "main")
        #expect(main["planTier"] as? String == "pro")
    }

    // MARK: A label that an earlier account used

    /// A folder that was left behind by `remove` and holds chats, as the earlier account made it.
    func removedWithChats(_ cli: CLIHome) throws {
        try linked(cli)
        try addChat(cli)
        #expect(try cli.run(["remove", "spare"]).status == 0)
    }

    @Test func anotherAccountIsRefusedOverTheFolderOfAnEarlierOne() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try removedWithChats(cli)
        let out = try cli.run(["add", "spare", "--kind", "folder", "--email", "new@example.com"])
        let said = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(said)")
        #expect(said.contains("another label") && said.contains("Nothing was added."), "\(said)")
        #expect(said.count < 240, "\(said.count)")
        #expect(!said.contains("new@example.com"))
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") == nil)
    }

    @Test func theSameAccountIsAddedAgainOverItsFolderAndTheFirstLineSaysSo() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try removedWithChats(cli)
        let out = try cli.run(["add", "spare", "--kind", "folder", "--email", Self.email])
        #expect(out.status == 0, "\(String(decoding: out.stderr, as: UTF8.self))")
        let first = String(decoding: out.stdout, as: UTF8.self).split(separator: "\n").first
        #expect(
            first == "An earlier account's folder and its chats are used again for 'spare'.",
            "\(first ?? "")")
    }

    @Test func aSignedOutFolderWithChatsIsUsedAgainForAnotherEmail() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try removedWithChats(cli)
        try signedIn(cli, loggedIn: false)
        let out = try cli.run(["add", "spare", "--kind", "folder", "--email", "new@example.com"])
        #expect(out.status == 0, "\(String(decoding: out.stderr, as: UTF8.self))")
        let first = String(decoding: out.stdout, as: UTF8.self).split(separator: "\n").first
        #expect(first?.contains("folder and its chats are used again") == true, "\(first ?? "")")
    }

    @Test func aCheckThatFailsNeverRefusesTheAdd() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try removedWithChats(cli)
        try cli.fake("auth.json", "not json\n")
        let out = try cli.run(["add", "spare", "--kind", "folder", "--email", "new@example.com"])
        #expect(out.status == 0, "\(String(decoding: out.stderr, as: UTF8.self))")
    }

    @Test func aSessionsLinkLeftInTheFolderRefusesTheAdd() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try removedWithChats(cli)
        try FileManager.default.createSymbolicLink(
            atPath: try folderPath(cli) + "/sessions",
            withDestinationPath: cli.home.appendingPathComponent(".claude/sessions").path)
        let out = try cli.run(["add", "spare", "--kind", "folder", "--email", Self.email])
        let said = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(said)")
        #expect(said.contains("`sessions` link") && said.contains("another label"), "\(said)")
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") == nil)
    }

    @Test func aFolderWithNoChatsIsAddedWithNoCheckAndNoExtraLine() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try cli.run(["remove", "spare"]).status == 0)
        let before = cli.fakeRecord("args.log")
        let out = try cli.run(["add", "spare", "--kind", "folder", "--email", "new@example.com"])
        #expect(out.status == 0)
        #expect(!String(decoding: out.stdout, as: UTF8.self).contains("used again"))
        #expect(!cli.fakeRecord("args.log").dropFirst(before.count).contains("auth status"))
    }

    /// A label changed by hand leaves the folder, with the chats, under the old name. The text
    /// says to change it back before it says to remove the account.
    @Test func aLabelChangedByHandIsToldToChangeItBackBeforeAnyRemove() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try editConfigByHand(cli, "\"spare\"", "\"bench\"")
        let out = try cli.runOnTerminal(["link", "bench"], typing: "bench\n")
        let said = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(said)")
        let back = said.range(of: "If you changed its label in config.json, change it back instead")
        let remove = said.range(of: "run `agent-balancer remove bench`")
        #expect(back != nil && remove != nil, "\(said)")
        #expect(said.contains("If you moved it, move it back."), "\(said)")
        if let back, let remove { #expect(back.lowerBound < remove.lowerBound) }
        #expect(said.count < 240 + "Error: ".count, "\(said.count)")
    }
}
