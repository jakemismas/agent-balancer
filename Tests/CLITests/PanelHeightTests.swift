import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// The menu panel hosted in a window much taller than the menu, so the height the panel takes is
/// its own: its content's height while that fits within 75% of the screen's visible height, and
/// that cap past it. A panel that never learns its content's height fills the window instead.
@MainActor
@Suite(.serialized) struct PanelHeightTests {
    static let windowHeight: CGFloat = 3000

    /// The visible height a test gives the panel, which it can change while the panel is open.
    final class Screen {
        var visible: CGFloat
        init(_ visible: CGFloat) { self.visible = visible }
    }

    /// A hosted panel and the window it sits in.
    @MainActor struct Hosted {
        let window: NSWindow
        let host: NSView

        var scrollView: NSScrollView? { PanelHeightTests.scrollView(in: host) }
        var panelHeight: CGFloat? { scrollView?.frame.height }

        /// True when the scroll view shows a scroller or has more content than it shows.
        var canScroll: Bool {
            guard let scroll = scrollView else { return false }
            let shown = scroll.contentView.bounds.height
            let whole = scroll.documentView?.frame.height ?? 0
            return scroll.hasVerticalScroller || whole > shown + 0.5
        }
    }

    static func scrollView(in view: NSView) -> NSScrollView? {
        if let found = view as? NSScrollView { return found }
        for sub in view.subviews { if let found = scrollView(in: sub) { return found } }
        return nil
    }

    static func host(_ screen: MenuScreen, _ visible: Screen) -> Hosted {
        host(screen, visibleHeight: { _ in visible.visible })
    }

    static func host(_ screen: MenuScreen, visibleHeight: @escaping VisibleHeight) -> Hosted {
        let panel = PanelView(
            screen: screen, refreshState: .idle, actions: PanelActions(),
            visibleHeight: visibleHeight)
        let host = NSHostingView(rootView: panel)
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: MenuMetrics.width, height: windowHeight),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        return Hosted(window: window, host: host)
    }

    /// Waits, up to the main actor's ceiling, until `condition` holds, and says what it waited
    /// for if not.
    static func wait(
        for what: String, _ hosted: Hosted, until condition: () -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
        while Date() < deadline {
            hosted.host.layoutSubtreeIfNeeded()
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("Timed out waiting for \(what)", sourceLocation: sourceLocation)
    }

    /// The content's own height: the flat path draws it whole, with no scroll view.
    static func contentHeight(_ screen: MenuScreen) -> CGFloat {
        let flat = PanelView(screen: screen, refreshState: .idle, actions: PanelActions())
        return NSHostingView(rootView: flat.environment(\.flatMaterials, true)).fittingSize.height
    }

    /// Waits for the panel to take `height` and to scroll or not, then checks both.
    static func expectPanel(
        _ hosted: Hosted, height: CGFloat, scrolls: Bool, _ what: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await wait(
            for: "\(what): panel height \(height), scrolling \(scrolls)", hosted,
            until: { hosted.panelHeight == height && hosted.canScroll == scrolls },
            sourceLocation: sourceLocation)
        #expect(
            hosted.panelHeight == height,
            "\(what): panel \(String(describing: hosted.panelHeight))",
            sourceLocation: sourceLocation)
        #expect(
            hosted.canScroll == scrolls, "\(what): scrolls \(hosted.canScroll)",
            sourceLocation: sourceLocation)
    }

    static let sample = RenderScenes.screen(RenderScenes.sample)

    /// The first-run screen, the setup alone, takes its content's height.
    @Test func theSetUpScreenTakesItsContentsHeight() async {
        let screen = RenderScenes.inputs(status: .missing, config: false)
        #expect(screen.checklist == SetupChecklist.first)
        let content = Self.contentHeight(screen)
        let hosted = Self.host(screen, Screen(1000))
        defer { hosted.window.close() }
        #expect(content > 100, "content \(content)")
        await Self.expectPanel(hosted, height: content, scrolls: false, "set-up screen")
    }

    @Test func aMenuThatFitsTakesItsContentsHeightAndCannotScroll() async {
        let content = Self.contentHeight(Self.sample)
        let hosted = Self.host(Self.sample, Screen(1200))
        defer { hosted.window.close() }
        #expect(content > 600 && content < 0.75 * 1200, "content \(content)")
        await Self.expectPanel(hosted, height: content, scrolls: false, "menu that fits")
    }

    @Test func aMenuTallerThanThreeQuartersOfTheVisibleHeightStopsThereAndScrolls() async {
        let content = Self.contentHeight(Self.sample)
        let hosted = Self.host(Self.sample, Screen(800))
        defer { hosted.window.close() }
        #expect(content > 0.75 * 800, "content \(content)")
        await Self.expectPanel(hosted, height: 600, scrolls: true, "menu taller than the cap")
    }

    @Test func theCapFollowsTheVisibleHeightOfEachScreen() async {
        for (visible, cap) in [(700, 525), (760, 570)] as [(CGFloat, CGFloat)] {
            let hosted = Self.host(Self.sample, Screen(visible))
            await Self.expectPanel(hosted, height: cap, scrolls: true, "visible height \(visible)")
            hosted.window.close()
        }
    }

    @Test func anOpenPanelResizesWhenTheScreensChange() async {
        let content = Self.contentHeight(Self.sample)
        let screen = Screen(1200)
        let hosted = Self.host(Self.sample, screen)
        defer { hosted.window.close() }
        await Self.expectPanel(hosted, height: content, scrolls: false, "before the change")
        screen.visible = 800
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        await Self.expectPanel(hosted, height: 600, scrolls: true, "after a smaller screen")
        screen.visible = 1200
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        await Self.expectPanel(hosted, height: content, scrolls: false, "after a larger screen")
    }

    /// A menu of `count` accounts with two meters each (five hours and All models), three with
    /// the Fable setting on, or one with no five-hour reading. Set up, the first account is the
    /// main one and each was added as a folder; otherwise none is main or names its kind. No
    /// setup shows either way, since the rows are accounts.
    @MainActor static func menu(count: Int, meters: Int, setUp: Bool = true) -> MenuScreen {
        let accounts = (0..<count).map { index in
            let account = FiveHourMeterLookTests.account(
                five: meters >= 2 ? 30 : nil, weekly: 41, stale: false, fable: meters >= 3)
            return setUp ? Self.added(account, main: index == 0) : account
        }
        return RenderScenes.screen(
            FiveHourMeterLookTests.status(accounts, showFable: meters >= 3))
    }

    /// The row of an account that `add` made as a folder, and made the main one when `main` is set.
    static func added(_ account: String, main: Bool) -> String {
        let role = main ? Role.main : Role.pool
        return account.replacingOccurrences(
            of: #""role": "pool""#, with: #""role": "\#(role)", "kind": "folder""#)
    }

    /// The menus the cap tests measure show no setup, so their heights are the rows' own, and
    /// neither do the same rows with no main account and no kinds.
    @Test func theCapMenusShowNoSetupWhateverTheRoles() {
        for meters in 1...3 {
            for count in [1, 2, 4, 5, 8, 12] {
                #expect(Self.menu(count: count, meters: meters).checklist == nil)
                let plain = Self.menu(count: count, meters: meters, setUp: false)
                #expect(plain.checklist == nil, "\(count) \(meters)")
            }
        }
        for count in [1, 4, 8] { #expect(Self.menuWithNotes(count: count).checklist == nil) }
        for screen in [Self.sample, RenderScenes.screen(ReadmeScenes.menu)] {
            #expect(screen.checklist == nil)
        }
    }

    /// The 75 percent cap and the no-scroll rule hold with one, two and three meters per row:
    /// the panel is its content while that fits within the cap, the cap past it, and it scrolls
    /// only past the cap.
    @Test func theCapAndTheNoScrollRuleHoldWithOneTwoAndThreeMetersPerRow() async {
        var checked = 0
        for meters in 1...3 {
            for count in [1, 4, 8, 12] {
                let screen = Self.menu(count: count, meters: meters)
                let content = Self.contentHeight(screen)
                for visible in [600, 700, 800, 900, 1000, 1200, 1600] as [CGFloat] {
                    let cap = 0.75 * visible
                    let hosted = Self.host(screen, Screen(visible))
                    await Self.expectPanel(
                        hosted, height: min(content, cap), scrolls: content > cap,
                        "\(meters) meters, \(count) accounts, visible \(visible)")
                    hosted.window.close()
                    checked += 1
                }
            }
        }
        #expect(checked == 84)
    }

    /// A row with no five-hour reading keeps that line for its words, so only the Fable meter
    /// adds one.
    @Test func eachMeterAddsTheSameHeightToEveryRow() {
        for count in [1, 5, 12] {
            let one = Self.contentHeight(Self.menu(count: count, meters: 1))
            let two = Self.contentHeight(Self.menu(count: count, meters: 2))
            let three = Self.contentHeight(Self.menu(count: count, meters: 3))
            #expect(abs(two - one) <= CGFloat(count) * 4, "\(count) accounts: \(one) and \(two)")
            let step = (three - two) / CGFloat(count)
            #expect(step >= 14 && step <= 24, "\(count) accounts: step \(step)")
        }
    }

    /// A menu of `count` set-up accounts, each with a sign-in warning and the five-hour advice.
    @MainActor static func menuWithNotes(count: Int) -> MenuScreen {
        let accounts = (0..<count).map { index in
            Self.added(
                SignInRowLookTests.account(level: "warning", suggestion: true), main: index == 0)
        }
        return RenderScenes.screen(FiveHourMeterLookTests.status(accounts))
    }

    /// The sign-in warning and the five-hour advice add lines to each row, and the cap and the
    /// no-scroll rule still hold with them.
    @Test func theCapAndTheNoScrollRuleHoldWithTheSignInAndAdviceLines() async {
        for count in [1, 4, 8] {
            let screen = Self.menuWithNotes(count: count)
            let content = Self.contentHeight(screen)
            let plain = Self.contentHeight(Self.menu(count: count, meters: 2))
            #expect(content > plain, "\(count) accounts: \(content) against \(plain)")
            for visible in [600, 900, 1600] as [CGFloat] {
                let cap = 0.75 * visible
                let hosted = Self.host(screen, Screen(visible))
                await Self.expectPanel(
                    hosted, height: min(content, cap), scrolls: content > cap,
                    "\(count) accounts with notes, visible \(visible)")
                hosted.window.close()
            }
        }
    }

    /// The visible height of the screen the README pictures are taken on, as measured there.
    static let captureVisibleHeight = CaptureStepsTests.pictureScreenVisibleHeight

    /// The README's menu fixture opens at its whole height on the capture screen, with a row to
    /// spare under the cap, so its picture shows every account and no scroll bar.
    @Test func theReadmeMenuFixtureFitsUnderTheCapOfTheCaptureScreen() async {
        let screen = RenderScenes.screen(ReadmeScenes.menu)
        let content = Self.contentHeight(screen)
        let cap = 0.75 * Self.captureVisibleHeight
        #expect(
            content > 500 && content <= cap - MenuMetrics.row,
            "README menu \(content) against \(cap)")
        let hosted = Self.host(screen, Screen(Self.captureVisibleHeight))
        defer { hosted.window.close() }
        await Self.expectPanel(hosted, height: content, scrolls: false, "README menu")
    }

    /// What a test's screen answers, counting the reads that name a window.
    final class Reads {
        var windowReads = 0
        var current: CGFloat = 1200
        /// When set, the next read that names a window answers 800 and stays at it.
        var armed = false
    }

    static func hostWithReads(_ reads: Reads) -> Hosted {
        host(sample) { window in
            guard window != nil else { return 1200 }
            reads.windowReads += 1
            if reads.armed {
                reads.armed = false
                reads.current = 800
            }
            return reads.current
        }
    }

    /// Waits until the panel has read its window once, then lets the
    /// run loop turn a few times so no read of the window's own is still on its way.
    static func quiet(_ hosted: Hosted, _ reads: Reads) async {
        await wait(
            for: "a first read of the window", hosted,
            until: { reads.windowReads > 0 })
        for _ in 0..<20 {
            await Task.yield()
            hosted.host.layoutSubtreeIfNeeded()
        }
    }

    @Test func aReadOfZeroLeavesTheCapAlone() async {
        let content = Self.contentHeight(Self.sample)
        let reads = Reads()
        let hosted = Self.host(Self.sample) { window in
            guard window != nil else { return 1200 }
            reads.windowReads += 1
            return 0
        }
        defer { hosted.window.close() }
        await Self.wait(for: "a read of the window", hosted, until: { reads.windowReads > 0 })
        for _ in 0..<20 {
            await Task.yield()
            hosted.host.layoutSubtreeIfNeeded()
        }
        await Self.expectPanel(hosted, height: content, scrolls: false, "zero height ignored")
    }

    @Test func theCapComesFromTheWindowOnceItExists() async {
        let reads = Reads()
        reads.current = 800
        let hosted = Self.hostWithReads(reads)
        defer { hosted.window.close() }
        await Self.expectPanel(hosted, height: 600, scrolls: true, "cap read from the window")
    }

    @Test func aWindowThatMovesIsShownOrBecomesKeyReadsItsScreenAgain() async {
        let content = Self.contentHeight(Self.sample)
        let names = [
            NSWindow.didChangeScreenNotification, NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didBecomeKeyNotification, MenuPanelWindow.willOpenNotification,
        ]
        for name in names {
            let reads = Reads()
            let hosted = Self.hostWithReads(reads)
            await Self.quiet(hosted, reads)
            await Self.expectPanel(
                hosted, height: content, scrolls: false, "\(name.rawValue) before")
            reads.armed = true
            NotificationCenter.default.post(name: name, object: hosted.window)
            await Self.expectPanel(hosted, height: 600, scrolls: true, "\(name.rawValue) after")
            #expect(!reads.armed, "\(name.rawValue) caused no read")
            hosted.window.close()
        }
    }
}

/// The sizing block's rules that AppKit cannot show: a menu that fits gets a scroll view that
/// cannot scroll and shows no scroller, because its scroll view is exactly as tall as its content.
/// The block is PanelView's own body, and the height it takes is the one it reports to the panel.
@Suite struct PanelSizingSourceTests {
    static func panelView() throws -> String {
        let source = try AppSurfaceTests.source("PanelView.swift")
        return try #require(AppSurfaceTests.block(after: "struct PanelView: View", in: source))
    }

    @Test func theSizingBlockDisablesScrollingAndScrollersWhileTheContentFits() throws {
        let view = try Self.panelView()
        let body = try #require(AppSurfaceTests.block(after: "var body: some View", in: view))
        let folded = ColorSchemeTests.folded(body)
        for line in [
            "let fits = contentHeight <= cap",
            ".scrollDisabled(fits)",
            ".scrollIndicators(fits ? .never : .automatic)",
            ".frame(width: MenuMetrics.width, height: shownHeight)",
            ".onChange(of: shownHeight, initial: true) { _, height in if let height { heightChanged(height) } }",
        ] {
            #expect(folded.contains(line), "\(line) in \(folded)")
        }
        let shown = ColorSchemeTests.folded(view)
        for line in [
            "private var cap: CGFloat { 0.75 * (windowScreenHeight ?? visibleHeight(nil)) }",
            "private var shownHeight: CGFloat? { contentHeight > 0 ? min(contentHeight, cap) : nil }",
        ] {
            #expect(shown.contains(line), "\(line)")
        }
        #expect(MenuMetrics.width == 425)
    }

    /// The panel window follows the reported height and nothing else: no constraints from the
    /// hosting view, the top edge pinned, the shadow redrawn, and the screen read again just
    /// before the panel shows on the screen it opens on.
    @Test func thePanelWindowTakesOnlyTheReportedHeight() throws {
        let menu = ColorSchemeTests.folded(try AppSurfaceTests.source("StatusMenu.swift"))
        for line in [
            "view.sizingOptions = []",
            "DispatchQueue.main.async { self?.apply(height: height) }",
            "let frame = MenuPlacement.resized(panel.frame, height: height)",
            "panel.invalidateShadow()",
        ] {
            #expect(menu.contains(line), "\(line)")
        }
        let open = try #require(
            AppSurfaceTests.block(
                after: "func openMenu()", in: try AppSurfaceTests.source("StatusMenu.swift")))
        let steps = [
            "panel.setFrame(",
            "NotificationCenter.default.post(name: MenuPanelWindow.willOpenNotification",
            "panel.alphaValue = 0", "presenter.orderFront(panel)",
        ]
        let places = steps.compactMap { ColorSchemeTests.folded(open).range(of: $0)?.lowerBound }
        #expect(places.count == steps.count && places == places.sorted(), "\(open)")
    }
}
