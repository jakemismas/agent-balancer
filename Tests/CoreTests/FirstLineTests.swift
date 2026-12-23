import Foundation
import Testing

@testable import Core

/// The menu's refresh line and the Manage accounts bar show a failed command's text by one rule:
/// its first line, with tokens cut, through the display-safe pass and cut at 240 characters,
/// except a failed remove's and a failed change of sharing's, which the bar shows whole.
@Suite struct FirstLineTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A temporary home whose status lists one token account, `spare`, that the window may remove,
    /// and a tool at `<folder>/agent-balancer` that answers its version and, for any other call,
    /// prints `message` on standard error and exits 1. A `refused` tool is writable by others, so
    /// every lookup refuses it and it never runs.
    final class Fake {
        let home: URL
        let tool: URL

        /// A setup error with tokens cut.
        struct SetupFailed: Error, CustomStringConvertible {
            let description: String
        }

        init(_ message: String, folder: String = "bin", refused: Bool = false) throws {
            home = TestHome.temporaryFolder.appendingPathComponent("ab-first-\(UUID().uuidString)")
            tool = home.appendingPathComponent(folder).appendingPathComponent("agent-balancer")
            do {
                try FileManager.default.createDirectory(
                    at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
                let text = home.appendingPathComponent("message.txt")
                try Data(message.utf8).write(to: text)
                let script = """
                    #!/bin/sh
                    [ "$1" = "--version" ] && exit 0
                    cat '\(text.path)' >&2
                    exit 1
                    """
                try script.write(to: tool, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes(
                    [.posixPermissions: refused ? 0o777 : 0o755], ofItemAtPath: tool.path)
                let status = """
                    { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
                      "accounts": [ { "label": "spare", "role": "pool", "kind": "token", "state": "ok" } ] }
                    """
                try NoFollowWriter(root: context.dataRoot).put(
                    Data(status.utf8), folders: ["state"], name: "status.json")
            } catch {
                // The folder can be a token, and a file error names its path.
                throw SetupFailed(description: Scrubber.tokenPass("\(error)"))
            }
        }

        deinit { try? FileManager.default.removeItem(at: home) }

        var context: ToolContext { ToolContext(home: home, ambient: [:]) }
        var runner: CLIRunner { CLIRunner(context: context, candidates: [tool]) }

        /// The menu's refresh line after Refresh now, or nil when the refresh did not fail.
        @MainActor func menuLine() async -> String? {
            let controller = MenuController(context: context, runner: runner)
            await controller.refreshNow()
            guard case .failed(let text) = controller.refreshState else { return nil }
            return text
        }

        /// The bar's text after `command` ran and failed, or nil when it did not.
        @MainActor func barLine(_ command: ManageCommand) async -> String? {
            let model = ManageViewModel(
                context: context, runner: runner, clock: { FirstLineTests.now })
            guard await model.run(command) == false, let bar = model.bar, !bar.ok else {
                return nil
            }
            return bar.text
        }
    }

    /// True when `text` shows the redaction marker and neither the token nor its prefix. A yes or
    /// no only, so a failure never prints the token.
    static func cut(_ text: String?, _ token: String) -> Bool {
        guard let text else { return false }
        return text.contains(Scrubber.redacted) && !text.contains(token)
            && !text.contains("sk-" + "ant-")
    }

    static let ending = ManageCommand.setEndingSoon(label: "spare", on: true)

    /// A refused tool's text is not a run's output, so the runner's own cut never sees it; the
    /// menu's line cuts a token in its path as the bar's rule does.
    @Test @MainActor func theMenuCutsATokenFromARefusedToolsPath() async throws {
        for token in [
            Canaries.oauthRealShape(), Canaries.oauth(), Canaries.apiKey(), Canaries.tail(40),
        ] {
            let fake = try Fake("unused", folder: token, refused: true)
            let line = await fake.menuLine()
            let cut = Self.cut(line, token)
            #expect(cut)
            let expected =
                "Refused ~/\(Scrubber.redacted)/agent-balancer: it must be an executable owned by you or root and not writable by group or others. Run `chmod go-w ~/\(Scrubber.redacted)/agent-balancer` in Terminal."
            let same = line == expected
            #expect(same)
        }
    }

    /// A token the tool printed shows cut, and the same, in the menu's line and the bar.
    @Test @MainActor func theMenuAndTheBarCutATokenTheToolPrintedTheSameWay() async throws {
        for token in [
            Canaries.oauthRealShape(), Canaries.oauth(), Canaries.apiKey(), Canaries.tail(40),
        ] {
            let fake = try Fake("Could not save \(token).\nMore.\n")
            let menu = await fake.menuLine()
            let bar = await fake.barLine(Self.ending)
            let menuCut = Self.cut(menu, token)
            let barCut = Self.cut(bar, token)
            #expect(menuCut, "menu")
            #expect(barCut, "bar")
            let same = menu == bar && menu == "Could not save \(Scrubber.redacted)."
            #expect(same)
        }
    }

    /// A message with no token shows as it did: its first line that is not blank, trimmed and cut
    /// at 240 characters, the same in each.
    @Test(arguments: [
        ("\n  Error: crashed  \nsecond line\n", "Error: crashed"),
        ("  \nError: x", "Error: x"),
        ("refresh failed: probe timed out", "refresh failed: probe timed out"),
        ("Error: \(Messages.notSetUp)\nmore", "Error: \(Messages.notSetUp)"),
        (String(repeating: "w", count: 240), String(repeating: "w", count: 240)),
        (String(repeating: "w", count: 241), String(repeating: "w", count: 240) + "..."),
    ])
    @MainActor func aPlainMessageShowsTheSameInTheMenuAndTheBar(message: String, shown: String)
        async throws
    {
        let fake = try Fake(message)
        #expect(await fake.menuLine() == shown)
        #expect(await fake.barLine(Self.ending) == shown)
    }

    /// Control and format characters show as escapes and a CRLF ends the first line, the same in
    /// each. The messages are built here, not passed as arguments, because a test log echoes each
    /// argument raw.
    @Test @MainActor func aMessageWithControlCharactersShowsTheSameInTheMenuAndTheBar()
        async throws
    {
        let cases = [
            ("Saved \u{1B}[31mred\u{202E} now", "Saved \\u{1b}[31mred\\u{202e} now"),
            ("Error: a\r\nb", "Error: a"),
        ]
        for (message, shown) in cases {
            let fake = try Fake(message)
            #expect(await fake.menuLine() == shown)
            #expect(await fake.barLine(Self.ending) == shown)
        }
    }

    /// The menu shows a refused tool's plain path as it did.
    @Test @MainActor func theMenuShowsARefusedToolsPlainPathAsBefore() async throws {
        let fake = try Fake("unused", refused: true)
        #expect(
            await fake.menuLine()
                == "Refused ~/bin/agent-balancer: it must be an executable owned by you or root and not writable by group or others. Run `chmod go-w ~/bin/agent-balancer` in Terminal."
        )
    }

    /// A failed remove names each command its rerun needs, and a refusal to change sharing each
    /// session to end, so the bar keeps their whole line; any other failed command's line is cut at
    /// 240 characters.
    @Test @MainActor func onlyAFailedRemoveOrChangeOfSharingShowsItsWholeLineInTheBar()
        async throws
    {
        let long = (0..<60).map { "step\($0)" }.joined(separator: " ")
        #expect(long.count > 240)
        let fake = try Fake(long + "\nnext\n")
        for whole in [
            ManageCommand.removeAccount(label: "spare"), .shareSessions(label: "spare", on: true),
            .shareSessions(label: "spare", on: false),
        ] {
            #expect(await fake.barLine(whole) == long, "\(whole)")
        }
        let cutLine = String(long.prefix(240)) + "..."
        for cut in [
            Self.ending, .setEnds(label: "spare", date: nil), .setMain(label: "spare"),
            .setShowFable(true), .login(label: "spare"),
            .loginBrowser(label: "spare"),
            .add(label: "new", email: nil, kind: Kind.token, end: .never),
        ] {
            #expect(await fake.barLine(cut) == cutLine, "\(cut)")
        }
        #expect(await fake.menuLine() == cutLine)
    }
}
