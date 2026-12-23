import AppKit
import SwiftUI

/// The menu window's one rounded shape: the window is clear and borderless, the system's glass
/// (macOS 26 and later) or menu material (macOS 14 and 15) is clipped to this corner, and the
/// window server draws the shadow from it.
enum MenuShape {
    /// The corner of the system's Battery and Wi-Fi menus on macOS 26 and later, measured.
    /// It is a continuous curve, the one the system's glass draws its own corner with; the value
    /// and the curve get calibrated from the owner's captures of those menus.
    static let radius: CGFloat = 15
    /// The curve of `radius`, shared by the clip around the glass and the render tool.
    static let curve: CALayerCornerCurve = .continuous
    static var style: RoundedCornerStyle { curve == .continuous ? .continuous : .circular }
    /// The corner of the system's Control Center menus on macOS 14 (Wi-Fi, Bluetooth, Sound),
    /// measured as a continuous curve; macOS 15 takes the same.
    static let legacyRadius: CGFloat = 10

    static var current: CGFloat {
        if #available(macOS 26.0, *) { return radius }
        return legacyRadius
    }
}

/// A screen's whole frame and the part of it the menu bar and the Dock leave free.
struct ScreenArea: Equatable {
    var frame: NSRect
    var visible: NSRect
}

/// Where the panel goes: under the item, at the item's leading edge, inside the visible frame of
/// the screen the item was clicked on.
enum MenuPlacement {
    /// The menu bar window of earlier releases opened 2 points below the menu bar.
    static let gap: CGFloat = 2

    /// The item's frame on the screen under the pointer: the item itself when the pointer is on
    /// the item's screen, else the same place in that screen's menu bar, counted from the right
    /// edge, where menu bar items sit, and from the bar's lower edge.
    static func anchor(
        item: NSRect, itemScreen: ScreenArea, pointer: NSPoint, screens: [ScreenArea]
    ) -> (rect: NSRect, screen: ScreenArea) {
        guard let hit = screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }),
            hit.frame != itemScreen.frame
        else { return (item, itemScreen) }
        let fromRight = itemScreen.frame.maxX - item.minX
        // The bars of two screens differ in height, so the item hangs from the lower edge of the
        // bar that is there. A bar that hides itself has no such edge, so the distance stays.
        let barBottom = hit.visible.maxY < hit.frame.maxY
        let fromTop = itemScreen.frame.maxY - item.minY
        let moved = NSRect(
            x: hit.frame.maxX - fromRight,
            y: barBottom ? hit.visible.maxY : hit.frame.maxY - fromTop, width: item.width,
            height: item.height)
        return (moved, hit)
    }

    /// The panel's frame at a size under an item, kept inside the screen's visible frame.
    static func frame(size: NSSize, under item: NSRect, visible: NSRect) -> NSRect {
        let x = max(visible.minX + gap, min(item.minX, visible.maxX - gap - size.width))
        let top = item.minY - gap
        return NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }

    /// The same frame at a new height, with its top edge where it was.
    static func resized(_ frame: NSRect, height: CGFloat) -> NSRect {
        NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
    }
}

/// The borderless, clear panel the menu draws in. It can become key without making the app
/// active, so the keyboard reaches it while another app stays in front.
final class MenuPanelWindow: NSPanel {
    /// Posted just before the panel is shown, so its content reads the screen it opens on.
    static let willOpenNotification = Notification.Name("MenuPanelWindow.willOpen")

    var onEscape: () -> Void = {}

    required init?(coder: NSCoder) { nil }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: MenuMetrics.width, height: 120),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        // Over full-screen apps and on every Space, outside the window cycle and the app switcher.
        collectionBehavior = [
            .canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle,
            .transient,
        ]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        title = "agent-balancer"
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { onEscape() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape() } else { super.keyDown(with: event) }
    }

    /// The system's glass on macOS 26 and later, else the menu material masked to the corner;
    /// either way the only layer under the content.
    static func surface(holding content: NSView, radius: CGFloat) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = radius
            glass.contentView = content
            // In a key window the glass draws a square edge at its lower corners; the clip keeps
            // the one rounded shape. It draws nothing itself.
            let clip = NSView()
            clip.wantsLayer = true
            clip.layer?.cornerRadius = radius
            clip.layer?.cornerCurve = MenuShape.curve
            clip.layer?.masksToBounds = true
            glass.frame = clip.bounds
            glass.autoresizingMask = [.width, .height]
            clip.addSubview(glass)
            return clip
        }
        let material = NSVisualEffectView()
        material.material = .menu
        material.blendingMode = .behindWindow
        material.state = .active
        material.maskImage = roundedMask(radius)
        content.frame = material.bounds
        content.autoresizingMask = [.width, .height]
        material.addSubview(content)
        return material
    }

    /// A stretchable rounded rectangle with continuous corners of `radius`, as the system's own
    /// menus draw theirs. The corner's curve reaches about 1.53 radii along each edge, so the
    /// stretched middle starts past it.
    static func roundedMask(_ radius: CGFloat) -> NSImage {
        let cap = (1.6 * radius).rounded(.up)
        let side = 2 * cap + 1
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // A mask reads only alpha, so any opaque fill will do.
            context.setFillColor(gray: 0, alpha: 1)
            context.addPath(shape.path(in: rect).cgPath)
            context.fillPath()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
        image.resizingMode = .stretch
        return image
    }
}

private struct CloseMenuKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable () -> Void = {}
}

private struct MenuIsShownKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable () -> Bool = { true }
}

extension EnvironmentValues {
    /// Whether the menu the view is hosted in is on screen; true anywhere else.
    var menuIsShown: @MainActor @Sendable () -> Bool {
        get { self[MenuIsShownKey.self] }
        set { self[MenuIsShownKey.self] = newValue }
    }

    /// Closes the menu the view is hosted in; it does nothing anywhere else.
    var closeMenu: @MainActor @Sendable () -> Void {
        get { self[CloseMenuKey.self] }
        set { self[CloseMenuKey.self] = newValue }
    }
}

/// What the menu hangs from: the status item in the app, a stand-in in tests.
@MainActor
protocol MenuAnchor: AnyObject {
    /// The item's frame in screen coordinates and the screen it is on, when it is shown.
    var place: (rect: NSRect, screen: ScreenArea)? { get }
    /// The window that draws the item, whose clicks toggle the menu instead of closing it.
    var itemWindow: NSWindow? { get }
    func highlight(_ on: Bool)
}

/// Starts watching clicks for an open menu and returns what stops it. The handler gets the
/// window a click landed in, nil for a click in another app.
typealias ClickTap = @MainActor (@escaping @MainActor (NSWindow?) -> Void) -> () -> Void

/// How the panel is put on screen, made key and taken off: the app's own does the window calls,
/// and tests swap in one that records them, so no test puts a window on the display.
@MainActor
protocol PanelPresenter: AnyObject {
    func orderFront(_ panel: NSPanel)
    func makeKey(_ panel: NSPanel)
    func orderOut(_ panel: NSPanel)
}

/// The presenter the app uses: the window calls themselves.
@MainActor
final class WindowPanelPresenter: PanelPresenter {
    func orderFront(_ panel: NSPanel) { panel.orderFrontRegardless() }
    func makeKey(_ panel: NSPanel) { panel.makeKey() }
    func orderOut(_ panel: NSPanel) { panel.orderOut(nil) }
}

/// The menu bar item and its menu: the item's click opens the panel under it and a second click
/// closes it, as do a click anywhere else, Escape, another app or Space becoming active and the
/// panel losing key (opening Manage accounts). The panel keeps the content's height up to R1's
/// cap, with its top edge pinned, and is shown only once it has that height.
@MainActor
final class StatusMenu: NSObject {
    let panel = MenuPanelWindow()
    private let anchor: MenuAnchor
    private let tap: ClickTap
    private let appCenter: NotificationCenter
    private let workspaceCenter: NotificationCenter
    private let screens: @MainActor () -> [ScreenArea]
    private let presenter: PanelPresenter
    private var host: NSView?
    private var stopTap: (() -> Void)?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var quietTurns = 0
    private var changed = false
    private(set) var isOpen = false

    init<Content: View>(
        anchor: MenuAnchor, tap: @escaping ClickTap = StatusMenu.eventTap,
        appCenter: NotificationCenter = .default,
        workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        screens: @escaping @MainActor () -> [ScreenArea] = StatusMenu.allScreens,
        presenter: PanelPresenter,
        content: (@escaping (CGFloat) -> Void) -> Content
    ) {
        self.anchor = anchor
        self.tap = tap
        self.appCenter = appCenter
        self.workspaceCenter = workspaceCenter
        self.screens = screens
        self.presenter = presenter
        super.init()
        let view = NSHostingView(
            rootView: content { [weak self] height in
                // Out of the view update, since the window's frame changes.
                DispatchQueue.main.async { self?.apply(height: height) }
            }
            .environment(\.menuIsShown) { [weak self] in self?.isOpen ?? false }
            .environment(\.closeMenu) { [weak self] in self?.close() })
        // The panel takes its size from the content's report, never from constraints.
        view.sizingOptions = []
        host = view
        panel.contentView = MenuPanelWindow.surface(holding: view, radius: MenuShape.current)
        panel.onEscape = { [weak self] in self?.close() }
    }

    @objc func toggle(_ sender: Any?) {
        if isOpen { close() } else { openMenu() }
    }

    func openMenu() {
        guard !isOpen, let place = anchor.place else { return }
        let spot = MenuPlacement.anchor(
            item: place.rect, itemScreen: place.screen, pointer: NSEvent.mouseLocation,
            screens: screens())
        panel.setFrame(
            MenuPlacement.frame(
                size: panel.frame.size, under: spot.rect, visible: spot.screen.visible),
            display: false)
        // The content's screen watch listens on the default center.
        NotificationCenter.default.post(name: MenuPanelWindow.willOpenNotification, object: panel)
        // The panel is kept between openings, and system menus always open at their top.
        scrollToTop()
        // Clear until the content has its height on this screen, so no other size ever shows.
        panel.alphaValue = 0
        presenter.orderFront(panel)
        presenter.makeKey(panel)
        isOpen = true
        anchor.highlight(true)
        // A press clears the item's highlight when the button comes up; mark it pressed after.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                if self?.isOpen == true { self?.anchor.highlight(true) }
            }
        }
        watch()
        quietTurns = 0
        changed = false
        settle(turn: 0)
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        stopTap?()
        stopTap = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        presenter.orderOut(panel)
        anchor.highlight(false)
    }

    /// The content's height changed: the panel follows with its top edge pinned.
    func apply(height: CGFloat) {
        let frame = MenuPlacement.resized(panel.frame, height: height)
        guard frame != panel.frame else { return }
        changed = true
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    /// Shows the panel once two turns in a row bring no new height, or after twenty turns.
    private func settle(turn: Int) {
        guard isOpen, panel.alphaValue == 0 else { return }
        host?.layoutSubtreeIfNeeded()
        quietTurns = changed ? 0 : quietTurns + 1
        changed = false
        if quietTurns >= 2 || turn >= 20 {
            // A new height while the panel was clear can move the list, so place it again.
            scrollToTop()
            panel.alphaValue = 1
            presenter.makeKey(panel)
            panel.invalidateShadow()
            // The item's own click handling ends after the action, so mark it pressed again.
            anchor.highlight(true)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.008) { [weak self] in
            self?.settle(turn: turn + 1)
        }
    }

    /// Puts the list's first line at the top of the panel. A list that fits has nowhere to go.
    private func scrollToTop() {
        guard let scroll = host.flatMap(Self.scrollView(in:)), let document = scroll.documentView
        else { return }
        let clip = scroll.contentView
        let spare = document.frame.height - clip.bounds.height
        guard spare > 0 else { return }
        clip.scroll(to: NSPoint(x: 0, y: document.isFlipped ? 0 : spare))
        scroll.reflectScrolledClipView(clip)
    }

    static func scrollView(in view: NSView) -> NSScrollView? {
        if let found = view as? NSScrollView { return found }
        for sub in view.subviews {
            if let found = scrollView(in: sub) { return found }
        }
        return nil
    }

    private func watch() {
        stopTap = tap { [weak self] window in
            guard let self, self.isOpen else { return }
            // A click on the item toggles the menu through the item's own action.
            if let window, window === self.panel || window === self.anchor.itemWindow { return }
            self.close()
        }
        let me = NSRunningApplication.current.processIdentifier
        add(workspaceCenter, NSWorkspace.didActivateApplicationNotification, nil) { note in
            // An activation that does not name this app closes the menu.
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            return app?.processIdentifier != me
        }
        add(workspaceCenter, NSWorkspace.activeSpaceDidChangeNotification, nil) { _ in true }
        add(appCenter, NSApplication.didResignActiveNotification, nil) { _ in true }
        add(appCenter, NSWindow.didResignKeyNotification, panel) { _ in true }
        // Another window of this app taking the keyboard, such as Manage accounts.
        let panelID = ObjectIdentifier(panel)
        add(appCenter, NSWindow.didBecomeKeyNotification, nil) { note in
            (note.object as AnyObject?).map { ObjectIdentifier($0) != panelID } ?? false
        }
    }

    private func add(
        _ center: NotificationCenter, _ name: Notification.Name, _ object: AnyObject?,
        closes: @escaping @Sendable (Notification) -> Bool
    ) {
        let token = center.addObserver(forName: name, object: object, queue: .main) {
            [weak self] note in
            let shut = closes(note)
            MainActor.assumeIsolated {
                if shut { self?.close() }
            }
        }
        observers.append((center, token))
    }

    /// Mouse downs anywhere: in other apps through a global monitor, in this app's windows
    /// through a local one, which passes each event on.
    static let eventTap: ClickTap = { handler in
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { _ in
            MainActor.assumeIsolated { handler(nil) }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { event in
            MainActor.assumeIsolated { handler(event.window) }
            return event
        }
        return {
            for monitor in [global, local] {
                if let monitor { NSEvent.removeMonitor(monitor) }
            }
        }
    }

    static func allScreens() -> [ScreenArea] {
        NSScreen.screens.map { ScreenArea(frame: $0.frame, visible: $0.visibleFrame) }
    }
}

/// The app's item in the menu bar: the template icon, named for VoiceOver, pressed while the
/// menu is open.
@MainActor
final class StatusItemAnchor: MenuAnchor {
    let item: NSStatusItem

    init(item: NSStatusItem) {
        self.item = item
    }

    /// The item's own window, which spans the menu bar's height.
    var place: (rect: NSRect, screen: ScreenArea)? {
        guard let window = item.button?.window, let screen = window.screen else { return nil }
        return (window.frame, ScreenArea(frame: screen.frame, visible: screen.visibleFrame))
    }

    var itemWindow: NSWindow? { item.button?.window }

    func highlight(_ on: Bool) {
        item.button?.highlight(on)
    }

    /// Sets up the item's button: the icon, its name and the action that opens the menu.
    static func configure(_ button: NSButton, target: AnyObject, action: Selector) {
        let image = MenuIcon.image()
        image.accessibilityDescription = "agent-balancer"
        button.image = image
        button.setAccessibilityLabel("agent-balancer")
        button.target = target
        button.action = action
        // Menus open as the button goes down, not when it comes back up.
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
    }
}

extension StatusMenu {
    /// The menu in the system's menu bar.
    static func inMenuBar<Content: View>(
        content: (@escaping (CGFloat) -> Void) -> Content
    ) -> StatusMenu {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = StatusMenu(
            anchor: StatusItemAnchor(item: item), presenter: WindowPanelPresenter(),
            content: content)
        if let button = item.button {
            StatusItemAnchor.configure(
                button, target: menu, action: #selector(StatusMenu.toggle(_:)))
        }
        return menu
    }
}
