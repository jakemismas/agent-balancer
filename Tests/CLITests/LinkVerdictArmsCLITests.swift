import Core
import Foundation
import Testing

@testable import Core

private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

/// A default folder item that cannot be checked stops `doctor` and `login` of a linked folder
/// account, and neither says the links are intact or goes on.
extension FolderAccountsCLITests {
    /// Links `spare`, with the default folder's CLAUDE.md a link through another folder, then
    /// denies reading that link's attributes, so a look at it fails. The cleanup lifts the entry.
    func linkedWithAnItemThatCannotBeChecked(_ cli: CLIHome) throws {
        let fm = FileManager.default
        let dotfiles = cli.home.appendingPathComponent("dotfiles")
        try fm.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        let source = cli.home.appendingPathComponent(".claude/CLAUDE.md")
        let moved = dotfiles.appendingPathComponent("CLAUDE.md")
        try fm.moveItem(at: source, to: moved)
        try fm.createSymbolicLink(at: source, withDestinationURL: moved)
        try linked(cli)
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["-h", "+a", NSUserName() + " deny readattr", source.path]
        try chmod.run()
        chmod.waitUntilExit()
        #expect(chmod.terminationStatus == 0)
    }

    func liftTheDenial(_ cli: CLIHome) {
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = [
            "-h", "-N", cli.home.appendingPathComponent(".claude/CLAUDE.md").path,
        ]
        try? chmod.run()
        chmod.waitUntilExit()
    }

    static let cannotBeChecked =
        "The default folder's CLAUDE.md cannot be checked, so the tool cannot tell where it resolves."

    @Test func doctorFailsForAnItemItCannotCheckAndPrintsNoIntactLinks() throws {
        let cli = try setUp()
        defer {
            liftTheDenial(cli)
            cli.cleanup()
        }
        try linkedWithAnItemThatCannotBeChecked(cli)
        let out = try cli.run(["doctor"])
        let shown = text(out.stdout)
        #expect(out.status == 1, "\(shown)")
        #expect(shown.contains(Self.cannotBeChecked))
        #expect(!shown.contains("links: intact"))
    }

    @Test func loginStopsForAnItemItCannotCheckAndStartsNoSignIn() throws {
        let cli = try setUp()
        defer {
            liftTheDenial(cli)
            cli.cleanup()
        }
        try signedIn(cli, loggedIn: false)
        try linkedWithAnItemThatCannotBeChecked(cli)
        let out = try cli.run(["login", "spare"])
        #expect(out.status == 1, "\(text(out.stdout))")
        #expect(text(out.stderr).contains(Self.cannotBeChecked))
        #expect(!cli.fakeRecord("args.log").contains("auth login"))
    }
}
