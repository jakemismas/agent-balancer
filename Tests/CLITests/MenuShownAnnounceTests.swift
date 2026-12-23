import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// A refresh speaks "Refreshing" and "Updated" only while the menu is on screen. The panel is
/// hosted in a window that is never ordered in, and the menu's shown state is a stand-in.
@MainActor
@Suite(.serialized) struct MenuShownAnnounceTests {
    @Observable final class Box {
        var state: RefreshState = .idle
    }

    final class Heard {
        var lines: [String] = []
    }

    struct Wrapper: View {
        let box: Box
        let heard: Heard
        let shown: Bool
        var body: some View {
            PanelView(
                screen: PanelHeightTests.sample, refreshState: box.state, actions: PanelActions(),
                announce: { [heard] in heard.lines.append($0) }
            )
            .environment(\.menuIsShown) { [shown] in shown }
        }
    }

    static func hosted(_ box: Box, _ heard: Heard, shown: Bool) -> NSWindow {
        let host = NSHostingView(rootView: Wrapper(box: box, heard: heard, shown: shown))
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: MenuMetrics.width, height: 1400),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return window
    }

    @Test func aRefreshWithTheMenuClosedAnnouncesNothing() async {
        let box = Box()
        let heard = Heard()
        let window = Self.hosted(box, heard, shown: false)
        defer { window.close() }
        try? await Task.sleep(for: .milliseconds(200))
        box.state = .running
        try? await Task.sleep(for: .milliseconds(300))
        box.state = .idle
        try? await Task.sleep(for: .milliseconds(300))
        box.state = .running
        box.state = .failed("Refresh timed out.")
        try? await Task.sleep(for: .milliseconds(300))
        #expect(heard.lines.isEmpty)
    }

    @Test func aRefreshWithTheMenuShownAnnouncesStartAndEnd() async {
        let box = Box()
        let heard = Heard()
        let window = Self.hosted(box, heard, shown: true)
        defer { window.close() }
        try? await Task.sleep(for: .milliseconds(200))
        box.state = .running
        await RefreshAnimationTests.wait("the start announcement") { heard.lines == ["Refreshing"] }
        box.state = .idle
        await RefreshAnimationTests.wait("the end announcement") {
            heard.lines == ["Refreshing", "Updated"]
        }
    }

    @Test func theMenuTellsItsContentWhetherItIsShown() throws {
        let menu = try AppSurfaceTests.source("StatusMenu.swift")
        #expect(
            menu.contains(
                ".environment(\\.menuIsShown) { [weak self] in self?.isOpen ?? false }"))
        let panel = try AppSurfaceTests.source("PanelView.swift")
        #expect(panel.contains("if menuIsShown(),"))
        #expect(
            panel.contains("let text = RefreshMotion.announcement(from: old, to: new, kept:"))
        let model = try AppSurfaceTests.source("AppModel.swift")
        #expect(model.contains("refreshKept: model.controller.refreshKeptFailure"))
    }
}
