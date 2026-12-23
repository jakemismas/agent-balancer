import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// The header's refresh animation: what each refresh state does to the symbol, what VoiceOver
/// hears, and that a running refresh moves nothing in the header. How the spin and the fade look
/// is for the eye to judge.
@MainActor
@Suite(.serialized) struct RefreshAnimationTests {
    static let states: [(String, RefreshState)] = [
        ("idle", .idle), ("running", .running), ("failed", .failed("Refresh timed out.")),
        ("rejected", .rejected(ToolRejection(tool: ToolVersion(release: "1.4.0", interface: 3)))),
    ]

    @Test func theSymbolSpinsOnlyWhileARefreshRuns() {
        for (name, state) in Self.states {
            let expected: RefreshSymbolMotion = name == "running" ? .spin : .rest
            #expect(RefreshMotion.symbol(for: state, reduceMotion: false) == expected, "\(name)")
        }
    }

    @Test func reduceMotionTurnsTheSpinIntoAPulse() {
        for (name, state) in Self.states {
            let expected: RefreshSymbolMotion = name == "running" ? .pulse : .rest
            #expect(RefreshMotion.symbol(for: state, reduceMotion: true) == expected, "\(name)")
        }
        #expect(RefreshMotion.pulseDim > 0.2 && RefreshMotion.pulseDim < 1)
    }

    /// One engine's click that worked while the full refresh's failure stays shown says "Updated".
    @Test func anEngineClickThatWorkedAnnouncesUpdatedNotAFailure() {
        let failed = RefreshState.failed("x")
        let rejected = RefreshState.rejected(ToolRejection(tool: nil))
        #expect(RefreshMotion.announcement(from: .running, to: failed, kept: true) == "Updated")
        #expect(RefreshMotion.announcement(from: .running, to: rejected, kept: true) == "Updated")
        #expect(
            RefreshMotion.announcement(from: .running, to: failed, kept: false) == "Refresh failed")
        #expect(RefreshMotion.announcement(from: .idle, to: .running, kept: true) == "Refreshing")
    }

    @Test func aRefreshAnnouncesItsStartAndItsEnd() {
        let failed = RefreshState.failed("x")
        #expect(RefreshMotion.announcement(from: .idle, to: .running) == "Refreshing")
        #expect(RefreshMotion.announcement(from: failed, to: .running) == "Refreshing")
        #expect(RefreshMotion.announcement(from: .running, to: .idle) == "Updated")
        #expect(RefreshMotion.announcement(from: .running, to: failed) == "Refresh failed")
        #expect(RefreshMotion.announcement(from: .idle, to: .idle) == nil)
        #expect(RefreshMotion.announcement(from: .running, to: .running) == nil)
        #expect(RefreshMotion.announcement(from: .idle, to: failed) == nil)
        // A current tool that did not accept the refresh fails it too.
        let rejected = RefreshState.rejected(ToolRejection(tool: nil))
        #expect(RefreshMotion.announcement(from: .running, to: rejected) == "Refresh failed")
        #expect(RefreshMotion.announcement(from: rejected, to: .running) == "Refreshing")
        #expect(RefreshMotion.announcement(from: .idle, to: rejected) == nil)
    }

    @Test func theSymbolDrawsItsMotionOnlyFromTheMapping() throws {
        let code = try AppSurfaceTests.source("RefreshHeader.swift")
        #expect(code.contains("RefreshMotion.symbol(for: state, reduceMotion: reduceMotion)"))
        #expect(code.contains("@Environment(\\.accessibilityReduceMotion)"))
        #expect(code.contains("symbolEffect(.rotate.wholeSymbol, isActive: motion == .spin)"))
        #expect(code.contains("if #available(macOS 15.0, *)"))
        let panel = try AppSurfaceTests.source("PanelView.swift")
        #expect(panel.contains("RefreshSymbol(state: refreshState"))
        #expect(!panel.contains("ProgressView"))
    }

    // MARK: Hosted panel

    @Observable final class Box {
        var state: RefreshState = .idle
    }

    final class Heard {
        var lines: [String] = []
    }

    struct Wrapper: View {
        let box: Box
        let heard: Heard
        var body: some View {
            PanelView(
                screen: PanelHeightTests.sample, refreshState: box.state, actions: PanelActions(),
                announce: { [heard] in heard.lines.append($0) })
        }
    }

    /// A window that is never ordered in, so nothing reaches the screen.
    static func hosted(_ box: Box, _ heard: Heard) -> NSWindow {
        let host = NSHostingView(rootView: Wrapper(box: box, heard: heard))
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: MenuMetrics.width, height: 1400),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return window
    }

    /// Runs the main loop until `condition` holds, up to the main actor's ceiling.
    static func wait(_ what: String, until condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("Timed out waiting for \(what)")
    }

    @Test func theHostedPanelAnnouncesARefreshFromStartToEnd() async {
        let box = Box()
        let heard = Heard()
        let window = Self.hosted(box, heard)
        defer { window.close() }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(heard.lines.isEmpty)
        box.state = .running
        await Self.wait("the start announcement") { heard.lines == ["Refreshing"] }
        box.state = .idle
        await Self.wait("the end announcement") { heard.lines == ["Refreshing", "Updated"] }
        box.state = .running
        await Self.wait("a second start") { heard.lines.count == 3 }
        box.state = .failed("Refresh timed out.")
        await Self.wait("the failure announcement") {
            heard.lines == ["Refreshing", "Updated", "Refreshing", "Refresh failed"]
        }
    }

    /// The title row's frame and the whole panel's height once the panel has settled.
    static func header(_ state: RefreshState) async -> (row: CGRect?, height: CGFloat) {
        let frames = Frames()
        let host = NSHostingView(
            rootView: PanelView(
                screen: PanelHeightTests.sample, refreshState: state, actions: PanelActions(),
                headerFrameChanged: { [frames] in frames.last = $0 }
            ).environment(\.flatMaterials, true))
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: MenuMetrics.width, height: 1400),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        await wait("the title row's frame") {
            host.layoutSubtreeIfNeeded()
            return frames.last != nil
        }
        return (frames.last, host.fittingSize.height)
    }

    final class Frames {
        var last: CGRect?
    }

    @Test func theHeaderIsTheSameSizeAndPlaceWhileARefreshRuns() async throws {
        let idle = await Self.header(.idle)
        let running = await Self.header(.running)
        let row = try #require(idle.row)
        #expect(row.width > 300 && row.height == 22, "row \(row)")
        #expect(idle.row == running.row, "row \(row) and \(String(describing: running.row))")
        #expect(idle.height == running.height, "panel \(idle.height) and \(running.height)")
    }

    @Test func aRemoveButtonCarriesTheDestructiveRoleAndKeepsTheSystemsRed() throws {
        let code = try AppSurfaceTests.source("Manage/ManageControls.swift")
        #expect(code.contains("style == .danger ? .destructive : nil"))
        #expect(code.contains("Button(role: role, action: action) { label }"))
        for file in ["Manage/ManageContent.swift", "Manage/ManageSheets.swift"] {
            #expect(try AppSurfaceTests.source(file).contains("style: .danger"), "\(file)")
        }
    }

    // MARK: Rest angle before macOS 15

    @Test func aStoppedSpinRestsAtTheNextWholeTurn() {
        let cases: [(Double, Double)] = [
            (0, 0), (1, 360), (179, 360), (180, 360), (181, 360), (359, 360), (359.9, 360),
            (360, 360), (361, 720), (539, 720), (540, 720), (719, 720), (720, 720),
            (721, 1080), (-5, 0),
        ]
        for (angle, rest) in cases {
            #expect(RefreshMotion.restAngle(after: angle) == rest, "from \(angle)")
        }
        for tenth in 0...30_000 {
            let angle = Double(tenth) / 10
            let rest = RefreshMotion.restAngle(after: angle)
            #expect(rest >= angle && rest - angle < 360, "from \(angle) to \(rest)")
            #expect(rest.truncatingRemainder(dividingBy: 360) == 0, "from \(angle) to \(rest)")
        }
    }

    @Test func theFallbackSpinNeverJumpsAndComesToRestUpright() {
        for stop in stride(from: 0.0, through: 3.0, by: 0.05) {
            let rest = RefreshMotion.restAngle(after: stop * 360)
            var before = 0.0
            for step in 0...400 {
                let elapsed = Double(step) * 0.01
                let angle = RefreshMotion.spinAngle(elapsed: elapsed, stoppedAfter: stop)
                #expect(angle >= before, "stop \(stop) at \(elapsed)")
                #expect(angle - before <= 360 * 0.01 + 1e-9, "stop \(stop) jumps at \(elapsed)")
                #expect(angle <= rest + 1e-9, "stop \(stop) passes its rest")
                if elapsed <= stop {
                    #expect(angle == RefreshMotion.spinAngle(elapsed: elapsed), "stop \(stop)")
                }
                before = angle
            }
            #expect(before == rest, "stop \(stop) ends at \(before)")
            let settle = RefreshMotion.settleTime(stoppedAfter: stop)
            #expect(settle >= 0 && settle < RefreshMotion.spinPeriod, "stop \(stop)")
            let done = RefreshMotion.spinAngle(elapsed: stop + settle, stoppedAfter: stop)
            #expect(abs(done - rest) < 1e-6, "stop \(stop) settles at \(done)")
        }
        #expect(RefreshMotion.spinAngle(elapsed: -1) == 0)
    }

    @Test func theFallbackSpinDrawsFromTheClockAndTheRuleOnly() throws {
        let code = try AppSurfaceTests.source("RefreshHeader.swift")
        #expect(code.contains("RefreshMotion.spinAngle(elapsed: elapsed, stoppedAfter: stop)"))
        #expect(code.contains("RefreshMotion.settleTime(stoppedAfter:"))
    }
}
