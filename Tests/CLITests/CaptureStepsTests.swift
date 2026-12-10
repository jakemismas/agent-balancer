import AppKit
import Foundation
import Testing

@testable import AgentBalancerBar

/// The README capture's steps that run without the app: the typed answer scripts/capture-readme.sh
/// gives the tool through a terminal, and each picture's width against the window it holds.
@MainActor
@Suite struct CaptureStepsTests {
    static let captureScript = Support.root.appendingPathComponent("scripts/capture-readme.sh")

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

    /// Manage accounts opens wider than its picture. Its content's constraints hold its minimum,
    /// and the window's own minimum reads zero, so the capture sizes it to the declared minimum.
    @Test func theManagePictureSizesTheWindowToItsDeclaredMinimum() throws {
        let capture = try AppSurfaceTests.source("ReadmeCapture.swift")
        let start = try #require(capture.range(of: "case .manage:"))
        let end = try #require(
            capture.range(
                of: "return await shoot([window]", range: start.upperBound..<capture.endIndex))
        let steps = capture[start.upperBound..<end.lowerBound]
        #expect(steps.contains("window.setContentSize(ManageWindowView.minimumSize)"))
        #expect(!capture.contains("contentMinSize"))
    }

    /// Every picture of both sets is at least as wide as the window it holds: the menu panel for
    /// menu and hero, and Manage accounts at its minimum for manage.
    @Test func eachPictureIsAtLeastAsWideAsItsWindow() throws {
        let text = try String(contentsOf: Self.captureScript, encoding: .utf8)
        var pictures = 0
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"PICTURES=""#, with: "")
                .replacingOccurrences(of: "\"", with: "")
            let parts = line.split(separator: " ").map(String.init)
            guard parts.count == 6, ["menu", "hero", "manage"].contains(parts[1]),
                let width = Double(parts[4])
            else { continue }
            let window =
                parts[1] == "manage" ? ManageWindowView.minimumSize.width : MenuMetrics.width
            #expect(CGFloat(width) >= window, "\(parts[0]) is \(width) points wide")
            pictures += 1
        }
        #expect(pictures == 14)
    }
}
