import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// The menu bar item's stand-in: where it is, the window that draws it and its pressed state.
@MainActor
final class TestAnchor: MenuAnchor {
    var place: (rect: NSRect, screen: ScreenArea)?
    var itemWindow: NSWindow?
    private(set) var pressed = false

    init(rect: NSRect, screen: ScreenArea) {
        place = (rect, screen)
    }

    func highlight(_ on: Bool) { pressed = on }
}

/// The click tap's stand-in: the handler an open menu installed, and whether it was stopped.
@MainActor
final class TestTap {
    var handler: (@MainActor (NSWindow?) -> Void)?
    var stops = 0

    var tap: ClickTap {
        { [self] handler in
            self.handler = handler
            return { [self] in
                self.stops += 1
                self.handler = nil
            }
        }
    }
}

/// The panel's ordering stand-in: it records what the menu would put on screen, make key and
/// take off, with the panel's alpha at each call, and does none of it.
@MainActor
final class TestPresenter: PanelPresenter {
    private(set) var calls: [String] = []
    private(set) var isShown = false
    private(set) var isKey = false

    func orderFront(_ panel: NSPanel) {
        calls.append("orderFront alpha \(panel.alphaValue)")
        isShown = true
    }

    func makeKey(_ panel: NSPanel) {
        calls.append("makeKey alpha \(panel.alphaValue)")
        isKey = true
    }

    func orderOut(_ panel: NSPanel) {
        calls.append("orderOut alpha \(panel.alphaValue)")
        isShown = false
        isKey = false
    }
}

/// The heights a panel had each time it turned visible.
@MainActor
final class Shown {
    var heights: [CGFloat] = []
}

/// A content height a test can change while the menu is open.
@MainActor @Observable
final class TestHeight {
    var value: CGFloat = 300
}

private struct TestContent: View {
    let height: TestHeight
    let changed: (CGFloat) -> Void

    var body: some View {
        Color.clear.frame(width: MenuMetrics.width, height: height.value)
            .onChange(of: height.value, initial: true) { _, value in changed(value) }
    }
}

@MainActor
@Suite(.serialized) struct StatusMenuTests {
    /// The main screen, where the test's panels open.
    static var screen: ScreenArea {
        let main = NSScreen.main ?? NSScreen.screens[0]
        return ScreenArea(frame: main.frame, visible: main.visibleFrame)
    }

    /// An item 34 points wide at the top of the main screen, about a third of the way across. It
    /// sits on whole points, so a 1x screen has no part of a point to round the panel's frame by.
    static var item: NSRect {
        let s = screen
        return NSRect(
            x: (s.frame.minX + s.frame.width / 3).rounded(), y: s.visible.maxY.rounded(),
            width: 34, height: 24)
    }

    struct Rig {
        let menu: StatusMenu
        let anchor: TestAnchor
        let presenter: TestPresenter
        let tap: TestTap
        let app: NotificationCenter
        let workspace: NotificationCenter
        let height: TestHeight
    }

    static func rig() -> Rig {
        let anchor = TestAnchor(rect: item, screen: screen)
        let presenter = TestPresenter()
        let tap = TestTap()
        let app = NotificationCenter()
        let workspace = NotificationCenter()
        let height = TestHeight()
        let menu = StatusMenu(
            anchor: anchor, tap: tap.tap, appCenter: app, workspaceCenter: workspace,
            screens: { [screen] }, presenter: presenter,
            content: { changed in TestContent(height: height, changed: changed) })
        return Rig(
            menu: menu, anchor: anchor, presenter: presenter, tap: tap, app: app,
            workspace: workspace, height: height)
    }

    /// Waits until `condition` holds, up to the main actor's ceiling.
    static func wait(
        for what: String, _ condition: () -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Timed out waiting for \(what)", sourceLocation: sourceLocation)
    }

    /// Opens the menu and waits until it shows.
    static func open(_ rig: Rig) async {
        rig.menu.openMenu()
        await wait(for: "the menu to show") { rig.menu.panel.alphaValue == 1 }
    }

    @Test func theIconTogglesTheMenuAndStaysPressedWhileItIsOpen() async throws {
        let rig = Self.rig()
        defer { rig.menu.close() }
        rig.menu.toggle(nil)
        #expect(rig.menu.isOpen && rig.presenter.isShown && rig.anchor.pressed)
        // Ordered in and made key while still clear, then made key again once it is opaque.
        #expect(rig.presenter.calls == ["orderFront alpha 0.0", "makeKey alpha 0.0"])
        #expect(rig.tap.handler != nil)
        await Self.wait(for: "the menu to show") { rig.menu.panel.alphaValue == 1 }
        #expect(
            rig.presenter.calls == [
                "orderFront alpha 0.0", "makeKey alpha 0.0", "makeKey alpha 1.0",
            ])
        #expect(rig.presenter.isKey && rig.anchor.pressed)
        rig.menu.toggle(nil)
        #expect(!rig.menu.isOpen && !rig.presenter.isShown && !rig.anchor.pressed)
        #expect(rig.presenter.calls.last == "orderOut alpha 1.0")
        #expect(rig.tap.handler == nil && rig.tap.stops == 1)
        // The item's own tracking ends after the press; the default mode runs only after it.
        let source = try AppSurfaceTests.source("StatusMenu.swift")
        #expect(source.contains("RunLoop.main.perform(inModes: [.default])"))
    }

    @Test func theMenuOpensUnderTheItemWithItsTopEdgeTwoPointsBelowIt() async {
        let rig = Self.rig()
        defer { rig.menu.close() }
        await Self.open(rig)
        let frame = rig.menu.panel.frame
        #expect(frame.maxY == Self.item.minY - 2)
        #expect(frame.minX == Self.item.minX)
        #expect(frame.height == 300 && frame.width == MenuMetrics.width)
        #expect(NSScreen.screens.first { $0.frame.contains(frame) } != nil)
    }

    /// The panel stays clear until it has the content's height, so no other size ever shows.
    @Test func theMenuFirstShowsAtTheContentsHeight() async {
        let rig = Self.rig()
        defer { rig.menu.close() }
        rig.height.value = 420
        let shown = Shown()
        let watch = rig.menu.panel.observe(\.alphaValue, options: [.new]) {
            [menu = rig.menu, shown] _, _ in
            MainActor.assumeIsolated {
                if menu.panel.alphaValue > 0 { shown.heights.append(menu.panel.frame.height) }
            }
        }
        defer { watch.invalidate() }
        await Self.open(rig)
        #expect(shown.heights == [420])
    }

    @Test func aResizeKeepsTheTopEdgeAndRedrawsTheShadow() async throws {
        let rig = Self.rig()
        defer { rig.menu.close() }
        await Self.open(rig)
        let top = rig.menu.panel.frame.maxY
        rig.height.value = 380
        await Self.wait(for: "the taller panel") { rig.menu.panel.frame.height == 380 }
        #expect(rig.menu.panel.frame.maxY == top)
        rig.height.value = 200
        await Self.wait(for: "the shorter panel") { rig.menu.panel.frame.height == 200 }
        #expect(rig.menu.panel.frame.maxY == top)
        let source = try AppSurfaceTests.source("StatusMenu.swift")
        let apply = try #require(
            AppSurfaceTests.block(after: "func apply(height: CGFloat)", in: source))
        #expect(apply.contains("MenuPlacement.resized(panel.frame, height: height)"))
        #expect(apply.contains("panel.invalidateShadow()"))
    }

    @Test func aClickOutsideTheMenuClosesItAndAClickInItOrOnTheItemDoesNot() async {
        let rig = Self.rig()
        let other = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: [.borderless],
            backing: .buffered, defer: true)
        other.isReleasedWhenClosed = false
        let itemWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: [.borderless],
            backing: .buffered, defer: true)
        itemWindow.isReleasedWhenClosed = false
        rig.anchor.itemWindow = itemWindow
        defer { rig.menu.close() }
        for (window, closes) in [
            (rig.menu.panel as NSWindow?, false), (itemWindow, false), (other, true), (nil, true),
        ] {
            await Self.open(rig)
            rig.tap.handler?(window)
            #expect(
                rig.menu.isOpen == !closes,
                "click in \(window.map { String(describing: type(of: $0)) } ?? "another app")")
            rig.menu.close()
        }
    }

    @Test func escapeClosesTheMenu() async throws {
        let rig = Self.rig()
        defer { rig.menu.close() }
        await Self.open(rig)
        rig.menu.panel.cancelOperation(nil)
        #expect(!rig.menu.isOpen)
        await Self.open(rig)
        let escape = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: rig.menu.panel.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        rig.menu.panel.keyDown(with: escape)
        #expect(!rig.menu.isOpen)
    }

    @Test func anotherAppASpaceChangeOrAnotherKeyWindowClosesTheMenu() async {
        let rig = Self.rig()
        defer { rig.menu.close() }
        let other = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: [.borderless],
            backing: .buffered, defer: true)
        other.isReleasedWhenClosed = false
        let cases:
            [(String, NotificationCenter, Notification.Name, AnyObject?, [AnyHashable: Any]?)] = [
                (
                    "another app", rig.workspace, NSWorkspace.didActivateApplicationNotification,
                    nil, nil
                ),
                (
                    "a new Space", rig.workspace, NSWorkspace.activeSpaceDidChangeNotification, nil,
                    nil
                ),
                ("the app inactive", rig.app, NSApplication.didResignActiveNotification, nil, nil),
                (
                    "the panel not key", rig.app, NSWindow.didResignKeyNotification, rig.menu.panel,
                    nil
                ),
                ("another key window", rig.app, NSWindow.didBecomeKeyNotification, other, nil),
            ]
        for (what, center, name, object, info) in cases {
            await Self.open(rig)
            center.post(name: name, object: object, userInfo: info)
            #expect(!rig.menu.isOpen, "\(what)")
        }
        // This app becoming active, or the panel itself becoming key, leaves it open.
        await Self.open(rig)
        rig.workspace.post(
            name: NSWorkspace.didActivateApplicationNotification, object: nil,
            userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current])
        rig.app.post(name: NSWindow.didBecomeKeyNotification, object: rig.menu.panel)
        #expect(rig.menu.isOpen)
    }

    @Test func theCloseActionInTheContentClosesTheMenu() async throws {
        let rig = Self.rig()
        await Self.open(rig)
        let source = try AppSurfaceTests.source("PanelView.swift")
        let open = try #require(
            AppSurfaceTests.block(after: "private func openManage(_ label: String?)", in: source))
        let order = [
            "actions.manage(label)", "closeMenu()", "actions.openManage()",
        ]
        let places = order.compactMap { open.range(of: $0)?.lowerBound }
        #expect(places.count == 3 && places == places.sorted())
        let menu = try AppSurfaceTests.source("StatusMenu.swift")
        #expect(menu.contains(".environment(\\.closeMenu) { [weak self] in self?.close() })"))
        rig.menu.close()
    }

    /// Over full-screen apps, on every Space, out of the window cycle, never main, never moving
    /// the app into the Dock or the app switcher.
    @Test func thePanelIsABorderlessClearMenuLevelPanelOnEverySpace() {
        let panel = MenuPanelWindow()
        #expect(panel.styleMask == [.borderless, .nonactivatingPanel])
        #expect(!panel.isOpaque && panel.backgroundColor == .clear && panel.hasShadow)
        #expect(panel.level == .popUpMenu)
        let behavior: NSWindow.CollectionBehavior = [
            .canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle,
            .transient,
        ]
        #expect(panel.collectionBehavior == behavior)
        #expect(panel.canBecomeKey && !panel.canBecomeMain && !panel.hidesOnDeactivate)
    }

    @Test func theSurfaceIsTheSystemsGlassAtTheMenuCornerWithNothingOfOurs() throws {
        let content = NSView()
        let surface = MenuPanelWindow.surface(holding: content, radius: MenuShape.current)
        if #available(macOS 26.0, *) {
            // A clip at the same corner, with no fill or border, holding the glass alone.
            #expect(surface.layer?.cornerRadius == 15 && surface.layer?.masksToBounds == true)
            #expect(surface.layer?.borderWidth == 0 && surface.subviews.count == 1)
            let glass = try #require(surface.subviews.first as? NSGlassEffectView)
            #expect(glass.cornerRadius == 15 && MenuShape.current == 15)
            #expect(glass.tintColor == nil && glass.style == .regular)
            #expect(glass.contentView === content)
        } else {
            let material = try #require(surface as? NSVisualEffectView)
            #expect(material.material == .menu && material.blendingMode == .behindWindow)
            #expect(material.state == .active && material.maskImage != nil)
            #expect(MenuShape.current == MenuShape.legacyRadius)
        }
        #expect(surface.layer?.backgroundColor == nil)
    }

    @Test func theCornerIsOneNamedConstantThatNamesItsSource() throws {
        #expect(MenuShape.radius == 15 && MenuShape.curve == .continuous)
        #expect(MenuShape.style == .continuous)
        let source = try AppSurfaceTests.source("StatusMenu.swift")
        let comment = [
            "/// The corner of the system's Battery and Wi-Fi menus on macOS 26 and later, measured.",
            "/// It is a continuous curve, the one the system's glass draws its own corner with; the value",
            "/// and the curve get calibrated from the owner's captures of those menus.",
            "static let radius: CGFloat = 15",
        ]
        #expect(source.contains(comment.joined(separator: "\n    ")))
        // Nothing else in the app sets a corner for the menu window.
        for (path, text) in try AppSurfaceTests.appSources() where path != "StatusMenu.swift" {
            #expect(!text.contains("cornerRadius = "), "\(path)")
        }
    }

    /// The layers the glass rounds its own corner with, at the menu's radius.
    static func roundedLayers(_ layer: CALayer, radius: CGFloat) -> [CALayer] {
        let own = layer.cornerRadius == radius ? [layer] : []
        return own + (layer.sublayers ?? []).flatMap { roundedLayers($0, radius: radius) }
    }

    /// The clip around the glass rounds with the curve the glass draws its own corner with, so
    /// the window shows one shape.
    @Test func theClipRoundsWithTheCurveOfTheGlasssOwnCorner() throws {
        guard #available(macOS 26.0, *) else { return }
        let surface = MenuPanelWindow.surface(holding: NSView(), radius: MenuShape.radius)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = surface
        let glass = try #require(surface.subviews.first as? NSGlassEffectView)
        for view in [surface, glass] {
            view.layoutSubtreeIfNeeded()
            view.display()
        }
        CATransaction.flush()
        let own = try #require(glass.layer, "the glass has no layer")
        let rounded = Self.roundedLayers(own, radius: MenuShape.radius)
        #expect(!rounded.isEmpty, "the glass drew no corner at the menu's radius")
        for layer in rounded {
            #expect(layer.cornerCurve == MenuShape.curve, "\(type(of: layer)) \(layer.cornerCurve)")
        }
        #expect(surface.layer?.cornerCurve == MenuShape.curve)
    }

    /// The macOS 14 and 15 mask: the Control Center menus' measured 10 points, drawn as a
    /// continuous corner. At 0.8 radii from the corner a continuous curve sits about 0.32 radii
    /// in from the edge, a circle about 0.20, which at 8x is 2.6 against 1.6 pixels.
    @Test func theMacOS14MaskHasTheMeasuredContinuousCorner() throws {
        #expect(MenuShape.legacyRadius == 10)
        let mask = MenuPanelWindow.roundedMask(MenuShape.legacyRadius)
        let side = 60
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side * 8, pixelsHigh: side * 8,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = NSSize(width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        mask.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        func alpha(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        // The first row from the top edge that is at least half covered, at x = 0.8 radii.
        let column = 64
        let row = (0..<80).first { alpha(column, $0) >= 0.5 } ?? 80
        #expect(row >= 2 && row <= 3, "edge at row \(row)")
        // The middle of each edge is the straight edge itself, and the middle is full.
        #expect(alpha(side * 4, 0) > 0.9 && alpha(0, side * 4) > 0.9)
        #expect(alpha(side * 4, side * 4) > 0.99 && alpha(0, 0) < 0.01)
        let source = try AppSurfaceTests.source("StatusMenu.swift")
        #expect(source.contains("RoundedRectangle(cornerRadius: radius, style: .continuous)"))
    }

    /// No test orders the real panel in, so the app's own presenter is pinned by its text: the
    /// same three window calls the menu made before the presenter existed, in the same order.
    @Test func theAppsPresenterMakesTheWindowCallsAndTheMenuMakesThemInOrder() throws {
        let source = try AppSurfaceTests.source("StatusMenu.swift")
        let presenter = try #require(
            AppSurfaceTests.block(after: "final class WindowPanelPresenter", in: source))
        let folded = ColorSchemeTests.folded(presenter)
        for line in [
            "func orderFront(_ panel: NSPanel) { panel.orderFrontRegardless() }",
            "func makeKey(_ panel: NSPanel) { panel.makeKey() }",
            "func orderOut(_ panel: NSPanel) { panel.orderOut(nil) }",
        ] {
            #expect(folded.contains(line), "\(line)")
        }
        // The initializer has no default presenter, and the app's one call site passes the real one.
        #expect(source.contains("presenter: PanelPresenter,"))
        #expect(!source.contains("= WindowPanelPresenter()"))
        #expect(source.contains("presenter: WindowPanelPresenter(),"))
        let open = try #require(AppSurfaceTests.block(after: "func openMenu()", in: source))
        let steps = [
            "panel.alphaValue = 0", "presenter.orderFront(panel)", "presenter.makeKey(panel)",
            "isOpen = true",
        ]
        let places = steps.compactMap { open.range(of: $0)?.lowerBound }
        #expect(places.count == steps.count && places == places.sorted())
        let settle = try #require(AppSurfaceTests.block(after: "private func settle(", in: source))
        let shown = [
            "panel.alphaValue = 1", "presenter.makeKey(panel)", "panel.invalidateShadow()",
        ]
        let at = shown.compactMap { settle.range(of: $0)?.lowerBound }
        #expect(at.count == shown.count && at == at.sorted())
        let close = try #require(AppSurfaceTests.block(after: "func close()", in: source))
        #expect(close.contains("presenter.orderOut(panel)"))
    }

    @Test func theIconIsTheTemplateNamedForVoiceOverAndOpensOnMouseDown() throws {
        let button = NSButton()
        let target = NSObject()
        StatusItemAnchor.configure(button, target: target, action: NSSelectorFromString("toggle:"))
        #expect(button.image?.isTemplate == true)
        #expect(button.accessibilityLabel() == "agent-balancer")
        #expect(button.image?.accessibilityDescription == "agent-balancer")
        #expect(button.target === target && button.action == NSSelectorFromString("toggle:"))
        let mask = button.sendAction(on: [.leftMouseUp])
        // A plain button keeps only the left button's bit; the menu bar's button takes both.
        #expect(mask & Int(NSEvent.EventTypeMask.leftMouseDown.rawValue) != 0, "mask \(mask)")
        let source = try AppSurfaceTests.source("StatusMenu.swift")
        #expect(source.contains("button.sendAction(on: [.leftMouseDown, .rightMouseDown])"))
    }
}

/// The menu as the app hosts it, keyboard included: the real panel content in the real panel.
@MainActor
@Suite(.serialized) struct StatusMenuKeyTests {
    final class Calls {
        var refresh = 0, quit = 0, openManage = 0, addAccount = 0
        var manage: [String?] = []
        var copied: [String] = []
        /// What Manage accounts and Add account were asked, each with whether the menu was open.
        var events: [String] = []
        var menuOpen: () -> Bool = { false }
    }

    static func menu(
        _ calls: Calls, screen: MenuScreen = PanelHeightTests.sample, visible: CGFloat = 2000
    ) -> (
        StatusMenu, TestAnchor, TestPresenter
    ) {
        let presenter = TestPresenter()
        let anchor = TestAnchor(rect: StatusMenuTests.item, screen: StatusMenuTests.screen)
        let actions = PanelActions(
            refresh: { calls.refresh += 1 }, quit: { calls.quit += 1 },
            copy: { calls.copied.append($0) },
            manage: {
                calls.manage.append($0)
                calls.events.append("manage \($0 ?? "nil"), open \(calls.menuOpen())")
            },
            openManage: {
                calls.openManage += 1
                calls.events.append("open Manage, open \(calls.menuOpen())")
            },
            addAccount: {
                calls.addAccount += 1
                calls.events.append("add account, open \(calls.menuOpen())")
            })
        let menu = StatusMenu(
            anchor: anchor, tap: TestTap().tap, appCenter: NotificationCenter(),
            workspaceCenter: NotificationCenter(), screens: { [StatusMenuTests.screen] },
            presenter: presenter,
            content: { changed in
                PanelView(
                    screen: screen, refreshState: .idle, actions: actions,
                    visibleHeight: { _ in visible }, heightChanged: changed)
            })
        calls.menuOpen = { [weak menu] in menu?.isOpen ?? false }
        return (menu, anchor, presenter)
    }

    static func press(_ key: String, in panel: NSPanel) throws -> Bool {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0))
        return panel.performKeyEquivalent(with: event)
    }

    @Test func commandRAndCommandQRunTheirActionsFromTheOpenMenu() async throws {
        let calls = Calls()
        let (menu, _, _) = Self.menu(calls)
        defer { menu.close() }
        menu.openMenu()
        await StatusMenuTests.wait(for: "the menu to show") { menu.panel.alphaValue == 1 }
        #expect(try Self.press("r", in: menu.panel))
        #expect(calls.refresh == 1)
        #expect(try Self.press("q", in: menu.panel))
        #expect(calls.quit == 1)
    }

    /// Tab goes to the menu's content: it neither closes the menu nor runs an action. Whether it
    /// then moves the focus is the system's Keyboard navigation setting, which a test cannot set.
    @Test func tabStaysWithTheOpenMenu() async throws {
        let calls = Calls()
        let (menu, anchor, presenter) = Self.menu(calls)
        defer { menu.close() }
        menu.openMenu()
        await StatusMenuTests.wait(for: "the menu to show") { menu.panel.alphaValue == 1 }
        #expect(menu.panel.canBecomeKey)
        let tab = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: menu.panel.windowNumber, context: nil, characters: "\t",
                charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
        #expect(!menu.panel.performKeyEquivalent(with: tab))
        menu.panel.keyDown(with: tab)
        #expect(menu.isOpen && presenter.isShown && anchor.pressed)
        #expect(calls.refresh == 0 && calls.quit == 0 && calls.manage.isEmpty)
    }

    @Test func commandCommaOpensManageAccountsAndClosesTheMenu() async throws {
        for screen in [
            PanelHeightTests.sample, RenderScenes.inputs(status: .missing, config: false),
        ] {
            let calls = Calls()
            let (menu, anchor, presenter) = Self.menu(calls, screen: screen)
            menu.openMenu()
            await StatusMenuTests.wait(for: "the menu to show") { menu.panel.alphaValue == 1 }
            #expect(try Self.press(",", in: menu.panel))
            #expect(calls.manage == [nil])
            #expect(calls.events == ["manage nil, open true", "open Manage, open false"])
            #expect(calls.addAccount == 0)
            #expect(!menu.isOpen && !presenter.isShown && !anchor.pressed)
            menu.close()
        }
    }

    /// Command-N is Add account: Manage accounts reloads while the menu is open, the menu
    /// closes, then the app opens the window with its Add sheet, on any screen the menu shows.
    @Test func commandNAddsAnAccountAndClosesTheMenu() async throws {
        for screen in [
            PanelHeightTests.sample, RenderScenes.inputs(status: .missing, config: false),
        ] {
            let calls = Calls()
            let (menu, anchor, presenter) = Self.menu(calls, screen: screen)
            menu.openMenu()
            await StatusMenuTests.wait(for: "the menu to show") { menu.panel.alphaValue == 1 }
            #expect(try Self.press("n", in: menu.panel))
            #expect(calls.events == ["manage nil, open true", "add account, open false"])
            #expect(calls.addAccount == 1 && calls.openManage == 0)
            #expect(calls.refresh == 0 && calls.quit == 0)
            #expect(!menu.isOpen && !presenter.isShown && !anchor.pressed)
            menu.close()
        }
    }

    /// Each of the four shortcuts runs its own action and no other.
    @Test func eachShortcutRunsOnlyItsOwnAction() async throws {
        let expected: [(String, String)] = [
            ("r", "refresh"), ("n", "add account"), (",", "open Manage"), ("q", "quit"),
        ]
        for (key, action) in expected {
            let calls = Calls()
            let (menu, _, _) = Self.menu(calls)
            menu.openMenu()
            await StatusMenuTests.wait(for: "the menu to show") { menu.panel.alphaValue == 1 }
            #expect(try Self.press(key, in: menu.panel), "\(key)")
            let ran = [
                ("refresh", calls.refresh), ("add account", calls.addAccount),
                ("open Manage", calls.openManage), ("quit", calls.quit),
            ]
            for (name, count) in ran {
                #expect(count == (name == action ? 1 : 0), "\(key): \(name) ran \(count)")
            }
            menu.close()
        }
    }

    /// True when the list shows its first line.
    static func atTop(_ scroll: NSScrollView) -> Bool {
        guard let document = scroll.documentView else { return true }
        let shown = scroll.documentVisibleRect
        return document.isFlipped ? shown.minY <= 0.5 : shown.maxY >= document.bounds.maxY - 0.5
    }

    /// Every open starts at the top of the list, as the system's menus do, however far the list
    /// was scrolled when the menu closed.
    @Test func everyOpenStartsAtTheTopOfTheList() async throws {
        let (menu, _, _) = Self.menu(Calls(), visible: 600)
        defer { menu.close() }
        menu.openMenu()
        await StatusMenuTests.wait(for: "the menu to show") { menu.panel.alphaValue == 1 }
        let scroll = try #require(menu.panel.contentView.flatMap(PanelHeightTests.scrollView(in:)))
        let document = try #require(scroll.documentView)
        let clip = scroll.contentView
        #expect(document.frame.height > clip.bounds.height + 50, "the list scrolls")
        #expect(Self.atTop(scroll), "the first open is at the top")
        let end = document.frame.height - clip.bounds.height
        clip.scroll(to: NSPoint(x: 0, y: document.isFlipped ? end : 0))
        scroll.reflectScrolledClipView(clip)
        #expect(!Self.atTop(scroll), "scrolled down before closing")
        menu.close()
        menu.openMenu()
        await StatusMenuTests.wait(for: "the menu to show again") { menu.panel.alphaValue == 1 }
        #expect(Self.atTop(scroll), "the next open starts at the top")
    }

    /// The menu opens at the real content's height: the panel the content asked for.
    @Test func theRealMenuShowsAtItsContentsHeight() async {
        let calls = Calls()
        let (menu, _, _) = Self.menu(calls)
        defer { menu.close() }
        let content = PanelHeightTests.contentHeight(PanelHeightTests.sample)
        let shown = Shown()
        let watch = menu.panel.observe(\.alphaValue, options: [.new]) {
            [menu, shown] _, _ in
            MainActor.assumeIsolated {
                if menu.panel.alphaValue > 0 { shown.heights.append(menu.panel.frame.height) }
            }
        }
        defer { watch.invalidate() }
        menu.openMenu()
        await StatusMenuTests.wait(for: "the menu to show") { menu.panel.alphaValue == 1 }
        #expect(shown.heights == [content], "content \(content)")
    }
}

/// Open at login, proven through the app's seam with a stand-in for the system's service.
@MainActor
@Suite struct LoginItemTests {
    final class Service: LoginItemService {
        var isEnabled = false
        var needsApproval = false
        var fails = false
        var calls: [String] = []

        func register() throws {
            calls.append("register")
            if fails { throw CocoaError(.featureUnsupported) }
            isEnabled = true
        }

        func unregister() throws {
            calls.append("unregister")
            if fails { throw CocoaError(.featureUnsupported) }
            isEnabled = false
        }
    }

    @Test func theLoginItemTogglesThroughTheService() {
        let service = Service()
        let item = LoginItem(service: service)
        item.refresh()
        #expect(!item.isOn)
        item.toggle()
        #expect(item.isOn && service.calls == ["register"] && item.error == nil)
        item.toggle()
        #expect(!item.isOn && service.calls == ["register", "unregister"])
        service.fails = true
        item.toggle()
        #expect(!item.isOn && item.error == "Could not change Open at login.")
    }

    @Test func registrationThatNeedsApprovalSaysSo() {
        let service = Service()
        service.needsApproval = true
        let item = LoginItem(service: service)
        item.refresh()
        #expect(!item.isOn && item.error == "Approve Open at login in System Settings.")
        service.needsApproval = false
        item.refresh()
        #expect(item.error == nil)
    }

    /// A click while the system waits for approval fails with "launch denied", and the one step
    /// that helps stays on screen.
    @Test func aClickWhileTheSystemWaitsForApprovalKeepsTheApprovalLine() {
        let service = Service()
        service.needsApproval = true
        service.fails = true
        let item = LoginItem(service: service)
        item.refresh()
        item.toggle()
        #expect(item.error == "Approve Open at login in System Settings.")
        #expect(!item.isOn)
    }

    /// An item that System Settings turned on since the window was read refuses a second
    /// registration; the box then shows the state and no failure.
    @Test func aClickOnAnItemThatIsAlreadyOnShowsItOnWithNoFailure() {
        let service = Service()
        let item = LoginItem(service: service)
        item.refresh()
        service.isEnabled = true
        service.fails = true
        item.toggle()
        #expect(item.isOn && item.error == nil)
        // The same for turning it off when the system already has it off.
        let on = Service()
        on.isEnabled = true
        let other = LoginItem(service: on)
        other.refresh()
        on.isEnabled = false
        on.fails = true
        other.toggle()
        #expect(!other.isOn && other.error == nil)
    }

    /// A real failure stays while the state is not what was asked, however often the window
    /// reads the state, and goes once the state is.
    @Test func aFailureStaysWhileTheStateIsNotWhatWasAskedAndOnlyThenGoes() {
        let service = Service()
        service.fails = true
        let item = LoginItem(service: service)
        item.refresh()
        item.toggle()
        #expect(item.error == "Could not change Open at login.")
        item.readState()
        #expect(item.error == "Could not change Open at login.")
        service.isEnabled = true
        item.readState()
        #expect(item.isOn && item.error == nil)
    }

    @Test func theSettingsWindowReadsTheLoginStateWhenItBecomesKey() throws {
        let settings = try AppSurfaceTests.source("Manage/AppSettings.swift")
        #expect(settings.contains("NSWindow.didBecomeKeyNotification"))
        #expect(settings.contains("readLogin: { loginItem.readState() }"))
    }

    @Test func aRefreshClearsAnOldFailureOnceTheStatusNoLongerFails() {
        let service = Service()
        let item = LoginItem(service: service)
        service.fails = true
        item.toggle()
        #expect(item.error == "Could not change Open at login.")
        service.fails = false
        item.refresh()
        #expect(item.error == nil)
    }

    /// The menu no longer offers Open at login or the usage page: neither row, nor the state or
    /// the call behind it, is left in the panel or the app model. The login item's types stay
    /// for the settings that take it over, and only they reach the system's service.
    @Test func theMenuShowsNoOpenAtLoginOrUsagePageRow() throws {
        let panel = try AppSurfaceTests.source("PanelView.swift")
        for gone in [
            "Open at login", "Open usage page", "UsagePage", "openURL", "toggleLogin",
            "loginItem", "checked",
        ] {
            #expect(!panel.contains(gone), "PanelView.swift still holds \(gone)")
        }
        let app = try AppSurfaceTests.source("AppModel.swift")
        let model = try #require(AppSurfaceTests.block(after: "final class AppModel", in: app))
        for gone in ["loginItem", "LoginItem(", "toggleLogin", "refreshLoginItem"] {
            #expect(!model.contains(gone), "AppModel still holds \(gone)")
        }
        for kept in [
            "protocol LoginItemService", "struct MainAppLoginItem: LoginItemService",
            "final class LoginItem",
        ] {
            #expect(app.contains(kept), "\(kept)")
        }
        // Only the seam's own type calls the system's service.
        for (path, text) in try AppSurfaceTests.appSources() {
            let calls = text.components(separatedBy: "SMAppService.mainApp").count - 1
            #expect(calls == (path == "AppModel.swift" ? 4 : 0), "\(path)")
        }
    }
}

/// The red banner of changed hooks has a button that opens the list of what accepting records.
@Suite struct HooksBannerTests {
    @MainActor static func banner(_ json: String) throws -> BannerModel {
        guard case .accounts(let accounts) = RenderScenes.screen(json) else {
            throw Failure()
        }
        return try #require(accounts.banner)
    }

    struct Failure: Error {}

    @Test @MainActor func theHooksBannerHasAReviewButton() throws {
        let model = try Self.banner(RenderScenes.moreStates)
        #expect(model.reviewsHooks && model.command == "agent-balancer link --accept-source-change")
        var opened = 0
        let view = BannerView(
            model: model, palette: Palette.of(.light), copy: { _ in }, review: { opened += 1 })
        let buttons = ViewTree.all(ChromeButton.self, in: view.body)
        let review = try #require(buttons.first { $0.title == "Review hooks" })
        #expect(review.enabled)
        review.action()
        #expect(opened == 1)
        // Its Copy button stays.
        #expect(
            TipMarkTests.strings(in: view.body).contains(
                "agent-balancer link --accept-source-change"))
    }

    /// While a cause switches hooks off, accepting the hooks would change nothing, so the banner
    /// names that cause and has no such button. Nor has a banner that names no accept command.
    @Test @MainActor func aBannerWithoutTheAcceptCommandHasNoReviewButton() throws {
        let file = "~/.claude/settings.json"
        let texts = [
            Messages.hooksOff(HooksOff(flag: true, envNames: []), file: file),
            Messages.hooksOff(HooksOff(flag: false, envNames: ["CLAUDE_CODE_SIMPLE"]), file: file),
            "Settings changed. Run `agent-balancer doctor` in Terminal.",
        ]
        let original =
            "Settings changed. Run `agent-balancer link --accept-source-change` in Terminal."
        for text in texts {
            let json = RenderScenes.moreStates.replacingOccurrences(of: original, with: text)
            let model = try Self.banner(json)
            #expect(!model.reviewsHooks, "\(text)")
            let view = BannerView(model: model, palette: Palette.of(.light), copy: { _ in })
            let buttons = ViewTree.all(ChromeButton.self, in: view.body)
            #expect(!buttons.contains { $0.title == "Review hooks" }, "\(text)")
        }
    }
}

/// Placement under the item on the screen it was clicked on, R1's cap from that screen.
@Suite struct MenuPlacementTests {
    static let main = ScreenArea(
        frame: NSRect(x: 0, y: 0, width: 1512, height: 982),
        visible: NSRect(x: 0, y: 89, width: 1512, height: 860))
    static let left = ScreenArea(
        frame: NSRect(x: -1920, y: 0, width: 1920, height: 1080),
        visible: NSRect(x: -1920, y: 0, width: 1920, height: 1055))
    static let item = NSRect(x: 1040, y: 949, width: 34, height: 33)

    @Test func thePanelHangsTwoPointsBelowTheItemAtItsLeadingEdge() {
        let frame = MenuPlacement.frame(
            size: NSSize(width: 404, height: 315), under: Self.item, visible: Self.main.visible)
        #expect(frame == NSRect(x: 1040, y: 947 - 315, width: 404, height: 315))
    }

    @Test func thePanelStaysInsideTheVisibleFrameNearEitherEdge() {
        let size = NSSize(width: 404, height: 315)
        let right = MenuPlacement.frame(
            size: size, under: NSRect(x: 1480, y: 949, width: 30, height: 33),
            visible: Self.main.visible)
        #expect(right.maxX == Self.main.visible.maxX - 2)
        let leftEdge = MenuPlacement.frame(
            size: size, under: NSRect(x: -10, y: 949, width: 30, height: 33),
            visible: Self.main.visible)
        #expect(leftEdge.minX == Self.main.visible.minX + 2)
    }

    @Test func aResizeKeepsTheTopEdge() {
        let frame = NSRect(x: 1040, y: 632, width: 404, height: 315)
        let taller = MenuPlacement.resized(frame, height: 600)
        #expect(taller.maxY == frame.maxY && taller.height == 600 && taller.minX == frame.minX)
    }

    @Test func theMenuOpensOnTheScreenWhoseMenuBarWasClicked() {
        let screens = [Self.main, Self.left]
        let same = MenuPlacement.anchor(
            item: Self.item, itemScreen: Self.main, pointer: NSPoint(x: 1050, y: 960),
            screens: screens)
        #expect(same.rect == Self.item && same.screen == Self.main)
        // The same item in the other screen's menu bar sits as far from its right edge.
        let other = MenuPlacement.anchor(
            item: Self.item, itemScreen: Self.main, pointer: NSPoint(x: -500, y: 1070),
            screens: screens)
        #expect(other.screen == Self.left)
        #expect(other.rect.minX == Self.left.frame.maxX - (Self.main.frame.maxX - Self.item.minX))
        // The bars differ in height (33 and 25 points): the item hangs from the bar's lower edge.
        #expect(other.rect.minY == Self.left.visible.maxY)
        let there = MenuPlacement.frame(
            size: NSSize(width: 404, height: 315), under: other.rect, visible: other.screen.visible)
        #expect(there.maxY == 1053)
        // The other way round, from a bar of 25 points to one of 33.
        let small = NSRect(x: 100, y: 1055, width: 34, height: 25)
        let back = MenuPlacement.anchor(
            item: small, itemScreen: Self.left, pointer: NSPoint(x: 600, y: 970),
            screens: [Self.main, Self.left])
        #expect(back.screen == Self.main)
        let down = MenuPlacement.frame(
            size: NSSize(width: 404, height: 315), under: back.rect, visible: back.screen.visible)
        #expect(down.maxY == 947)
        // A menu bar that hides itself leaves no such edge: the distance is as it was.
        let hidden = ScreenArea(
            frame: Self.left.frame,
            visible: NSRect(x: -1920, y: 0, width: 1920, height: 1080))
        let kept = MenuPlacement.anchor(
            item: Self.item, itemScreen: Self.main, pointer: NSPoint(x: -500, y: 1070),
            screens: [Self.main, hidden])
        #expect(kept.rect.minY == hidden.frame.maxY - (Self.main.frame.maxY - Self.item.minY))
        let nowhere = MenuPlacement.anchor(
            item: Self.item, itemScreen: Self.main, pointer: NSPoint(x: 9000, y: 9000),
            screens: screens)
        #expect(nowhere.screen == Self.main)
    }
}
