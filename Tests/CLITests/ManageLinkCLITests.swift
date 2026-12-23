import Core
import Foundation
import Testing

@testable import Core

private func shown(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

/// The window's Share settings and Review hooks against this build's own tool. The window starts
/// the tool with a stand-in for the menu app as its parent, so a digest counts as it does in the
/// real app, and a chat program above that stand-in refuses it.
extension FolderAccountsCLITests {
    static let otherHooks =
        #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo two"}]}]}}"#

    /// A window whose tool has `codex` above the menu app.
    @MainActor func windowBelowAChat(_ cli: CLIHome) throws -> ManageViewModel {
        #expect(try cli.run(["status", "--json"]).status == 0)
        let chat = try StandIn("codex", in: cli.home)
        let app = try StandIn(Self.appProgram, in: cli.home)
        let start = cli.home.appendingPathComponent("stand-in/agent-balancer")
        let line = "\"\(app.url.path)\" -c '\"$0\" \"$@\"; exit $?' \"\(cli.exe.path)\" \"$@\""
        try "#!\(chat.url.path)\n\(line)\nexit $?\n".write(
            to: start, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: start.path)
        let context = context(cli)
        let vm = ManageViewModel(
            context: context,
            runner: CLIRunner(
                context: context, candidates: [start], versionWait: MainActorWait.ceiling))
        vm.windowOpened()
        vm.selection = "spare"
        return vm
    }

    @MainActor func openWindow(_ cli: CLIHome) throws -> ManageViewModel {
        // The window reads the account from the status file.
        #expect(try cli.run(["status", "--json"]).status == 0)
        let vm = try manageWindow(cli)
        vm.windowOpened()
        vm.selection = "spare"
        return vm
    }

    /// The default folder's own file, so the next list has one more item.
    func addSource(_ cli: CLIHome, _ name: String) throws {
        let folder = cli.home.appendingPathComponent(".claude").appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "x".write(
            to: folder.appendingPathComponent("one.md"), atomically: true, encoding: .utf8)
    }

    @Test @MainActor func aFolderAccountGoesFromTheFormToSignedInInTheWindow() async throws {
        let cli = try setUp(folder: false)
        defer { cli.cleanup() }
        let vm = try manageWindow(cli)
        vm.windowOpened()
        vm.openAdd()
        vm.add?.label = "spare"
        vm.add?.email = Self.email
        #expect(vm.add?.kind == Kind.folder)
        await vm.submitAdd()
        #expect(vm.bar?.ok == true, "\(vm.bar?.text ?? "")")
        let draft = try #require(vm.add)
        #expect(draft.stage == .added)
        try signedIn(cli, loggedIn: false)
        let step = try #require(vm.addSteps(draft).first { $0.id == 2 })
        #expect(step.actionEnabled)
        await vm.runStep(step)
        // The list comes first, and nothing is linked before the yes.
        let asked = try #require(vm.review, "\(vm.bar?.text ?? "")")
        #expect(asked.lines.contains { $0.contains("settings.json: make the link") })
        #expect(try destination(cli, "CLAUDE.md") == nil)
        await vm.confirmReview()
        #expect(vm.bar?.ok == true && vm.bar?.text.hasPrefix("Linked 'spare':") == true)
        #expect(try destination(cli, "CLAUDE.md") != nil)
        #expect(vm.addSteps(draft).first { $0.id == 2 }?.state == .done)
        // Then sign in, in the window as well.
        try cli.fake("auth-after-sign-in.json", try authJSON(cli, loggedIn: true))
        vm.selection = "spare"
        await vm.signIn("spare")
        #expect(
            vm.bar?.ok == true
                && vm.bar?.text == "Signed in. The folder holds the expected account.",
            "\(vm.bar?.text ?? "")")
        vm.reload()
        #expect(vm.addSteps(draft).allSatisfy { $0.state == .done })
    }

    @Test @MainActor func aListThatChangesBetweenTheSheetAndTheYesChangesNothingAndSaysSo()
        async throws
    {
        let cli = try setUp()
        defer { cli.cleanup() }
        let vm = try openWindow(cli)
        await vm.openLink("spare")
        #expect(vm.review != nil, "\(vm.bar?.text ?? "")")
        try addSource(cli, "skills")
        await vm.confirmReview()
        let bar = try #require(vm.bar)
        #expect(!bar.ok && bar.text.hasPrefix("Error: The list changed after you saw it"))
        #expect(bar.text.contains("nothing was changed"))
        #expect(try destination(cli, "CLAUDE.md") == nil)
        #expect(try destination(cli, "skills") == nil)
        // Opened again, the list holds the new item.
        await vm.openLink("spare")
        #expect(vm.review?.lines.contains { $0.contains("skills: make the link") } == true)
    }

    @Test @MainActor func aSettingsFileSavedWithTheSameHooksDoesNotStopTheButton() async throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let vm = try openWindow(cli)
        // Saved with another key before the press.
        try cli.settings(
            #"{"theme":"dark","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo one"}]}]}}"#
        )
        await vm.openLink("spare")
        #expect(vm.review != nil, "\(vm.bar?.text ?? "")")
        // And once more while the sheet is open.
        try cli.settings(
            #"{"theme":"light","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo one"}]}]}}"#
        )
        await vm.confirmReview()
        #expect(vm.bar?.ok == true, "\(vm.bar?.text ?? "")")
        #expect(try destination(cli, "CLAUDE.md") != nil)
    }

    @Test @MainActor func aChatProgramAboveTheAppRefusesTheListAndTheLinks() async throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let vm = try windowBelowAChat(cli)
        await vm.openLink("spare")
        #expect(vm.review == nil)
        let bar = try #require(vm.bar)
        #expect(!bar.ok && bar.text.contains("chat program"), "\(bar.text)")
        #expect(try destination(cli, "CLAUDE.md") == nil)
        await vm.openHooks()
        #expect(vm.review == nil && vm.bar?.ok == false)
    }

    // MARK: Review hooks

    /// A changed hook stops the accounts. The window lists what accepting records, and the yes
    /// records that list, so the next pick works again.
    @Test @MainActor func acceptingTheHooksTheWindowListedClearsTheStopAndTheNextPickWorks()
        async throws
    {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try cli.settings(Self.otherHooks)
        #expect(try cli.run(["pick", "--json"]).status != 0)
        let vm = try openWindow(cli)
        await vm.openHooks()
        let asked = try #require(vm.review, "\(vm.bar?.text ?? "")")
        #expect(asked.ask == .hooks)
        #expect(asked.lines.contains { $0.hasPrefix("+ Stop [*] ") })
        #expect(asked.lines.contains { $0.hasPrefix("- Stop [*] ") })
        await vm.confirmReview()
        #expect(vm.bar?.ok == true && vm.bar?.text == "Recorded 1 hook entries.")
        #expect(try cli.run(["pick", "--json"]).status == 0)
        vm.reload()
        #expect(vm.review == nil)
    }

    @Test @MainActor func aHookChangedAfterTheListRecordsNothingAndTheBarSaysSo() async throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try cli.settings(Self.otherHooks)
        let vm = try openWindow(cli)
        await vm.openHooks()
        #expect(vm.review != nil)
        try cli.settings(
            #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo three"}]}]}}"#)
        await vm.confirmReview()
        let bar = try #require(vm.bar)
        #expect(!bar.ok && bar.text.hasPrefix("Error: The list changed after you saw it"))
        #expect(try cli.run(["pick", "--json"]).status != 0)
    }

    @Test @MainActor func twoLongMatchersReadApartInTheHookList() async throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        func hooks(_ matcher: String) -> String {
            #"{"hooks":{"PreToolUse":[{"matcher":"\#(matcher)","hooks":[{"type":"command","command":"echo x"}]}]}}"#
        }
        var added: [String] = []
        for matcher in [
            "mcp__playwright__browser_navigate_back", "mcp__claude-in-chrome__javascript_tool",
        ] {
            try cli.settings(hooks(matcher))
            let vm = try openWindow(cli)
            await vm.openHooks()
            let line = try #require(vm.review?.lines.first { $0.hasPrefix("+ PreToolUse") })
            added.append(line)
        }
        #expect(added[0] != added[1])
        // The short hash at the end tells them apart even where a long name reads as cut.
        #expect(added[0].split(separator: " ").last != added[1].split(separator: " ").last)
    }

    /// The hooks are back as recorded: nothing to accept, and the window only checks again, which
    /// is what clears the banner.
    @Test @MainActor func hooksThatAreBackAsRecordedOnlyCheckAgainAndClearTheStop() async throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try cli.settings(Self.otherHooks)
        _ = try cli.run(["pick", "--json"])
        try cli.settings(Self.hookSettings)
        let vm = try openWindow(cli)
        await vm.openHooks()
        #expect(vm.review == nil)
        #expect(
            vm.bar?.ok == true && vm.bar?.text == "Nothing to accept: the hooks match the record.")
        #expect(try cli.run(["pick", "--json"]).status == 0)
    }
}
