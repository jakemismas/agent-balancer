import AppKit
import Core
import Foundation
import Testing

@testable import AgentBalancerBar

/// The README capture's steps that run without the app: the typed answer scripts/capture-readme.sh
/// gives the tool through a terminal, how the capture build sizes and readies each window, each
/// picture's width against the window it holds, and each menu picture's fit under the menu's cap.
@MainActor
@Suite struct CaptureStepsTests {
    static let captureScript = Support.root.appendingPathComponent("scripts/capture-readme.sh")

    /// The visible height of the screen the pictures are taken on: 982 points less its 33-point
    /// menu bar and 89-point Dock.
    static let pictureScreenVisibleHeight: CGFloat = 860

    /// The capture script's `typed` function, as the script writes it.
    static func typedFunction() throws -> String {
        let lines = try String(contentsOf: captureScript, encoding: .utf8)
            .components(separatedBy: "\n")
        let start = try #require(lines.firstIndex(of: "typed() {"))
        let end = try #require(lines[start...].firstIndex(of: "}"))
        return lines[start...end].joined(separator: "\n")
    }

    /// The answer reaches a tool that reads one line from its terminal, as `link` does, in a
    /// fixture the guard accepts. script can send the end of input ahead of a line that comes
    /// with it, and the tool then reads nothing.
    @Test func theTypedAnswerReachesTheTool() throws {
        let body = [
            CaptureGuardTests.standIn, CaptureGuardTests.madeRun, try Self.typedFunction(),
            #"CLI="$T/fake-tool""#,
            #"printf '#!/bin/sh\nIFS= read -r line\necho "answer[$line]"\n[ "$line" = accept ]\n' > "$CLI""#,
            #"chmod 755 "$CLI""#,
            #"typed "$H" accept link --accept-source-change"#,
        ].joined(separator: "\n")
        let out = try CaptureGuardTests.run(body)
        #expect(out.status == 0, "\(out.out) \(out.err)")
        #expect(out.out.contains("answer[accept]"), "\(out.out)")
    }

    /// Manage accounts is pictured from its opening size, made taller by what its panels still
    /// scroll and then with no control holding the keyboard, and a menu that scrolls is refused
    /// before its picture, so no picture shows a window cut short or a field being edited.
    @Test func eachPictureShowsItsWindowWholeWithNoFieldBeingEdited() throws {
        let capture = try AppSurfaceTests.source("ReadmeCapture.swift")
        let fit = try #require(AppSurfaceTests.block(after: "static func fit(", in: capture))
        #expect(fit.contains("var content = ManageWindowView.openingSize"))
        #expect(fit.contains("content.height += hidden.rounded(.up)"))
        #expect(!capture.contains("contentMinSize"))
        #expect(!capture.contains("ManageWindowView.minimumSize"))
        let start = try #require(capture.range(of: "case .manage:"))
        let end = try #require(
            capture.range(
                of: "return await shoot([window]", range: start.upperBound..<capture.endIndex))
        let steps = String(capture[start.upperBound..<end.lowerBound])
        let fitted = try #require(steps.range(of: "guard await fit(window, settings)"))
        let released = try #require(steps.range(of: "window.makeFirstResponder(nil)"))
        #expect(fitted.upperBound <= released.lowerBound)
        #expect(steps.contains("window.firstResponder === window"))
        for target in ["case .menu:", "case .hero:"] {
            let at = try #require(capture.range(of: target), "\(target)")
            let shot = try #require(
                capture.range(
                    of: "return await shoot([panel]", range: at.upperBound..<capture.endIndex))
            let before = capture[at.upperBound..<shot.lowerBound]
            #expect(before.contains("guard hiddenHeight(panel.contentView) < 1"), "\(target)")
        }
    }

    /// Every picture of both sets is at least as wide as the window it holds (the menu panel, or
    /// Manage accounts at its opening size), and the README shows each of its pictures at the
    /// width the capture makes it, light and dark alike.
    @Test func eachPictureIsAtLeastAsWideAsItsWindowAndTheReadmeShowsItAtThatWidth() throws {
        let text = try String(contentsOf: Self.captureScript, encoding: .utf8)
        var widths: [String: Double] = [:]
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"PICTURES=""#, with: "")
                .replacingOccurrences(of: "\"", with: "")
            let parts = line.split(separator: " ").map(String.init)
            guard parts.count == 6, ["menu", "hero", "manage"].contains(parts[1]),
                let width = Double(parts[4])
            else { continue }
            let window =
                parts[1] == "manage" ? ManageWindowView.openingSize.width : MenuMetrics.width
            #expect(CGFloat(width) >= window, "\(parts[0]) is \(width) points wide")
            widths[parts[0]] = width
        }
        #expect(widths.count == 14)
        let pictures = ReadmeTests.pictures(in: try ReadmeTests.read("README.md"))
        #expect(pictures.count == 4)
        for picture in pictures {
            let shown = picture.text.firstMatch(of: /width="([0-9]+)"/)
                .flatMap { Double(String($0.output.1)) }
            #expect(shown != nil && shown == widths[picture.scene + "-light"], "\(picture.scene)")
            #expect(widths[picture.scene + "-dark"] == widths[picture.scene + "-light"])
        }
    }

    /// The status of a fresh fixture as the capture leaves it before the app starts: its folder
    /// accounts linked through a terminal, then a refresh through its fake claude.
    static func capturedStatus(_ fixture: String) throws -> StatusSnapshot {
        let fm = FileManager.default
        let cli = try #require(Support.builtBinary())
        let place = try Support.makeTempDir()
        defer { try? fm.removeItem(at: place) }
        let home = place.appendingPathComponent("home").path
        let made = try Support.run(
            Support.root.appendingPathComponent("scripts/readme-fixture.sh"), [home, fixture],
            env: ["PATH": "/usr/bin:/bin"])
        try #require(made.status == 0, "\(fixture)")
        let env = ["HOME": home, "PATH": home + "/.local/bin:/usr/bin:/bin", "TMPDIR": place.path]
        let folders = try fm.contentsOfDirectory(atPath: home + "/.agent-balancer/accounts")
        if !folders.isEmpty {
            let accept = try Support.runOnTerminal(
                cli, ["link", "--accept-source-change"], env: env, input: "accept\n")
            try #require(accept.status == 0, "\(fixture) accept")
            for label in folders.sorted() {
                let link = try Support.runOnTerminal(
                    cli, ["link", label], env: env, input: label + "\n")
                try #require(link.status == 0, "\(fixture) link \(label)")
            }
        }
        _ = try Support.run(cli, ["refresh"], env: env)
        let data = try #require(fm.contents(atPath: home + "/.agent-balancer/state/status.json"))
        guard case .loaded(let snapshot) = StatusSnapshot.parse(data) else {
            throw PNGPixels.Unreadable(description: "the \(fixture) status did not load")
        }
        return snapshot
    }

    /// Each fixture a menu picture is taken in fits under the menu's cap, 75% of the visible
    /// height of the pictures' screen, with a row to spare, so the panel never scrolls and no
    /// picture loses the menu's last rows. The menu fixture keeps what that picture shows beyond
    /// the first: spare-a limited with an end date, and spare-b rejected and ending soon.
    @Test(arguments: ["hero", "menu", "next-both", "next-one"])
    func eachMenuPictureFitsUnderTheCap(fixture: String) throws {
        let snapshot = try Self.capturedStatus(fixture)
        let now = (snapshot.generatedAt ?? Date()).addingTimeInterval(30)
        let screen = MenuBuilder.screen(
            MenuInputs(
                configExists: true, cliFound: true, cliTried: [], status: .loaded(snapshot),
                now: now, backgroundMinutes: 60))
        let height = PanelHeightTests.contentHeight(screen)
        let cap = 0.75 * Self.pictureScreenVisibleHeight
        #expect(height > 300, "\(fixture) is \(height) points tall")
        #expect(height <= cap - MenuMetrics.row, "\(fixture) is \(height) points tall, cap \(cap)")
        guard fixture == "menu" else { return }
        let rows = Dictionary(uniqueKeysWithValues: snapshot.accounts.map { ($0.label, $0) })
        #expect(rows["spare-a"]?.state == "limited")
        #expect(rows["spare-a"]?.endsAt?.isEmpty == false)
        #expect(rows["spare-b"]?.error?.code == "login_rejected")
        #expect(rows["spare-b"]?.endingSoon == true)
        #expect(rows.values.filter { $0.state == "error" }.map(\.label) == ["spare-b"])
    }
}
