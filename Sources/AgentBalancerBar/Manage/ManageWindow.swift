import AppKit
import Core
import SwiftUI

/// The Manage accounts window: ordinary window content with the Add and Remove sheets and the one
/// that asks about sharing sessions. Every change is one agent-balancer command run through the
/// view model.
struct ManageWindowView: View {
    @Bindable var model: ManageViewModel
    let copy: (String) -> Void
    /// Opens App Settings from the gear in the title bar; nil leaves the gear out.
    var openSettings: (() -> Void)?
    /// Opens an address in the browser; nil uses the system's own handler.
    var openPage: ((URL) -> Void)?
    var announce: (String) -> Void = RefreshAnnouncer.post
    @Environment(\.openURL) private var openURL

    /// The size the window keeps at its smallest, as it was with the settings strip, whose room
    /// the body now has: the body and a three-line footer need 422 pt, 453 with the off line.
    static let minimumSize = CGSize(width: 648, height: 485)

    /// The size the window opens at: 720 by 480, or 20 pt over the minimum when that is taller.
    static let openingSize = CGSize(
        width: 720, height: max(480, minimumSize.height + 20))

    var body: some View {
        ManageContent(
            rows: model.rows, selection: model.selection, panel: model.panel,
            notice: model.notice, setup: model.setup, bar: model.bar, offReason: model.offReason,
            canAdd: model.canAdd, removeEnabled: removeEnabled,
            revealSignIn: model.revealSignIn != nil && model.revealSignIn == model.selection,
            endsDate: $model.endsDate, actions: actions
        )
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .background(WindowDock(title: "Manage accounts", openSettings: openSettings))
        .sheet(
            isPresented: Binding(
                get: { model.add != nil }, set: { if !$0 { model.closeAdd() } })
        ) {
            AddSheetContent(
                draft: Binding(get: { model.add ?? AddDraft() }, set: { model.add = $0 }),
                problem: model.add.flatMap { model.addProblem($0) },
                steps: model.add.map { model.addSteps($0) } ?? [], busy: model.busy,
                tokenMode: model.settings.tokenSignIn,
                actions: AddSheetActions(
                    copy: copy, close: { model.closeAdd() },
                    submit: { Task { await model.submitAdd() } },
                    runStep: { step in Task { await model.runStep(step) } }),
                note: model.add.flatMap { model.addNote($0) }
            )
            // Esc stays off while a command runs, like the Cancel button.
            .interactiveDismissDisabled(model.busy)
        }
        .sheet(
            isPresented: Binding(
                get: { model.removeSheet != nil }, set: { if !$0 { model.closeRemove() } })
        ) {
            RemoveSheetContent(
                draft: Binding(
                    get: { model.removeSheet ?? RemoveDraft(label: "", text: "") },
                    set: { model.removeSheet = $0 }),
                canConfirm: model.removeSheet.map { model.canConfirmRemove($0) } ?? false,
                busy: model.busy,
                actions: RemoveSheetActions(
                    cancel: { model.closeRemove() },
                    confirm: { Task { await answer { await model.confirmRemove() } } })
            )
            // Esc stays off while `remove` runs, like the Cancel button.
            .interactiveDismissDisabled(model.busy)
        }
        .sheet(
            isPresented: Binding(
                get: { model.sharing != nil }, set: { if !$0 { model.closeSharing() } })
        ) {
            SharingSheetContent(
                sheet: model.sharingSheet, canConfirm: model.isOn, busy: model.busy,
                cancel: { model.closeSharing() },
                confirm: { Task { await answer { await model.confirmSharing() } } }
            )
            // Esc stays off while the change runs, like the Cancel button.
            .interactiveDismissDisabled(model.busy)
        }
        .onDisappear { Task { await model.finishEndDate() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
            note in
            // The window or one of its sheets became key, so a change made in Terminal shows.
            guard let window = note.object as? NSWindow else { return }
            if (window.sheetParent ?? window).title == "Manage accounts" {
                model.statusMayHaveChanged()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) {
            note in
            // Leaving the window ends an edit of the end date, as leaving the picker does. Where
            // key status went is read once it has landed, a turn later.
            guard let window = note.object as? NSWindow, window.title == "Manage accounts" else {
                return
            }
            DispatchQueue.main.async {
                (window as? ManageNSWindow)?.watchCalendar()
                guard EndDateEditEnd.keyLeft(window) else { return }
                EndDateEditEnd.handOn(window)
                Task { await model.finishEndDate() }
            }
        }
    }

    /// Runs what a sheet was confirmed for and tells VoiceOver what the bar says then: the sheet
    /// closes, and the bar is at the bottom of the window, away from where VoiceOver goes.
    func answer(_ change: () async -> Void) async {
        let before = model.bar
        await change()
        if model.bar != before { announce(ManageContent.barSpoken(model.bar)) }
    }

    private var removeEnabled: Bool { model.panel?.remove?.enabled ?? false }

    private var actions: ManageActions {
        ManageActions(
            copy: copy,
            select: { label in
                // An end date edit under way is saved for the account it was made on.
                Task { await model.finishEndDate() }
                model.selection = label
            },
            openAdd: { model.openAdd() },
            openRemove: { model.openRemove() },
            signIn: {
                if let label = model.selection { Task { await model.signIn(label) } }
            },
            changeEnds: { choice in
                if let label = model.selection {
                    Task { await model.changeEnds(label: label, to: choice) }
                }
            },
            stepEndDate: { date in
                if let label = model.selection { model.stepEndDate(label: label, to: date) }
            },
            finishEndDate: { Task { await model.finishEndDate() } },
            openUsagePage: { _ in (openPage ?? { openURL($0) })(UsagePage.url) },
            addMainRole: {
                if let label = model.selection { Task { await model.addMainRole(label) } }
            },
            setNoFiveHourLimit: {
                if let label = model.selection { Task { await model.setNoFiveHourLimit(label) } }
            },
            openSharing: { on in model.openSharing(on) },
            revealedSignIn: { model.signInRevealed() })
    }
}

/// What the opener needs of the window it owns.
@MainActor
protocol ManageWindowHandle: AnyObject {
    var isVisible: Bool { get }
    var isMiniaturized: Bool { get }
    func restore()
    func bringToFront()
}

/// The calls that make the windows and activate the app. The first two are required, so a test
/// supplies its own and never reaches a real window; without the last two there is no App
/// Settings and no gear.
@MainActor
struct ManageWindowHost {
    /// Makes the window around `content`, not yet shown. `closed` runs after the window closes.
    var makeWindow:
        (_ content: AnyView, _ closed: @escaping @MainActor @Sendable () -> Void)
            -> ManageWindowHandle
    var activate: () -> Void
    /// Makes the App Settings window around `content`, not yet shown.
    var makeSettingsWindow: ((_ content: AnyView) -> AppSettingsWindowHandle)?
    /// Open at login, which App Settings shows and changes.
    var loginItem: LoginItem?

    /// The app's own calls, in one place so no test builds them by accident.
    static func live() -> ManageWindowHost {
        ManageWindowHost(
            makeWindow: { content, closed in LiveManageWindow(content: content, closed: closed) },
            activate: { NSApp.activate(ignoringOtherApps: true) },
            makeSettingsWindow: { content in LiveAppSettingsWindow(content: content) },
            loginItem: LoginItem(service: MainAppLoginItem()))
    }
}

/// The window itself, an AppKit window around the Manage accounts content, made on demand.
@MainActor
final class LiveManageWindow: ManageWindowHandle {
    static let title = "Manage accounts"
    private let window: NSWindow
    private let closer: ManageWindowCloser

    init(content: AnyView, closed: @escaping @MainActor @Sendable () -> Void) {
        closer = ManageWindowCloser(closed: closed)
        // The end date picker reads this zone, the one the check and the pick use.
        let content = AnyView(content.environment(\.timeZone, LocalTime.zone))
        let controller = NSHostingController(rootView: content)
        // The content's own minimum size becomes the window's, as a scene's content size did.
        controller.sizingOptions = [.minSize]
        window = ManageNSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.title = Self.title
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        // Activation is only a request, so help tags must not need the app to be active.
        window.allowsToolTipsWhenApplicationIsInactive = true
        window.setContentSize(ManageWindowView.openingSize)
        window.center()
        window.delegate = closer
    }

    var isVisible: Bool { window.isVisible }
    var isMiniaturized: Bool { window.isMiniaturized }
    func restore() { window.deminiaturize(nil) }
    func bringToFront() { window.makeKeyAndOrderFront(nil) }
}

/// The window's delegate. Every close, by the close button, Command-W or a call, runs through
/// `windowWillClose`, which takes focus from the field being edited, so the date it shows reaches
/// the view model before the opener saves it.
@MainActor
final class ManageWindowCloser: NSObject, NSWindowDelegate {
    private let closed: @MainActor @Sendable () -> Void

    init(closed: @escaping @MainActor @Sendable () -> Void) {
        self.closed = closed
    }

    func windowWillClose(_ notification: Notification) {
        // The date picker hands on digits still being typed when it loses focus, not on a close.
        (notification.object as? NSWindow)?.makeFirstResponder(nil)
        // A calendar that goes with the window must not hand key status to a closed window.
        (notification.object as? ManageNSWindow)?.stopWatching()
        // Told one turn after the window has gone, so the opener can tell it from a newer open.
        Task { @MainActor [closed] in closed() }
    }
}

/// The Manage accounts window. It says which window holds key status, so the end of a date edit
/// can tell the date picker's own calendar from anywhere else, and it takes key status back when
/// that calendar goes and leaves it with no window: on macOS 14, Escape closed the calendar that
/// way, and the window then drew its controls inactive and took no click until the app was
/// switched away and back.
final class ManageNSWindow: NSWindow {
    /// The window that holds key status now; a test gives its own.
    var keyHolder: @MainActor () -> NSWindow? = { NSApp.keyWindow }
    /// Makes the window, or its sheet, key and main again; a test records the call instead.
    var takeKey: @MainActor (NSWindow) -> Void = { window in
        // Only while the app is active: switching back to it restores key status itself.
        guard NSApp.isActive else { return }
        // A closed or minimized window stays as it is.
        guard window.isVisible else { return }
        (window.sheetParent ?? window).makeMain()
        window.makeKey()
    }
    /// The date picker's calendar while it holds key status this window gave it. The watch holds
    /// it, so a calendar released as it goes still reads as gone a turn later.
    private(set) var calendarWatched: NSWindow?
    private var watching: [NSObjectProtocol] = []

    /// Called a turn after the window stops being key: when the picker's calendar took key status,
    /// the window waits for it to give it up, close or hide.
    func watchCalendar() {
        stopWatching()
        guard let holder = keyHolder(), EndDateEditEnd.isPickerCalendar(holder) else { return }
        calendarWatched = holder
        let center = NotificationCenter.default
        for name in [
            NSWindow.didResignKeyNotification, NSWindow.willCloseNotification,
            NSWindow.didChangeOcclusionStateNotification,
        ] {
            watching.append(
                center.addObserver(forName: name, object: holder, queue: .main) { [weak self] _ in
                    // A turn later, once key status has landed.
                    DispatchQueue.main.async { self?.calendarWent() }
                })
        }
    }

    /// Once the calendar is off the screen, takes key status back when no window holds it or
    /// the gone calendar still does; anywhere else it went stays.
    func calendarWent() {
        guard let calendar = calendarWatched, !calendar.isVisible else { return }
        stopWatching()
        let holder = keyHolder()
        guard holder == nil || holder === calendar else { return }
        takeKey(attachedSheet ?? self)
    }

    /// Ends the watch and lets the calendar go.
    func stopWatching() {
        for token in watching { NotificationCenter.default.removeObserver(token) }
        watching = []
        calendarWatched = nil
    }
}

/// How the Manage window stopping being key ends an edit of the end date. The picker hands on
/// digits still being typed only when it loses focus, so the window takes focus from it, and the
/// date it shows reaches the view model before the save. Its calendar opens in a panel of its own
/// that takes key status while the date is still being edited, so key status passing there, or
/// back, ends nothing.
@MainActor
enum EndDateEditEnd {
    /// True when key status has gone to neither `window` nor the date picker's calendar.
    static func keyLeft(_ window: NSWindow) -> Bool {
        let holder = (window as? ManageNSWindow)?.keyHolder() ?? NSApp.keyWindow
        guard let holder else { return true }
        return holder !== window && !isPickerCalendar(holder)
    }

    /// The date picker's calendar: a panel, not a sheet, with date pickers of its own.
    static func isPickerCalendar(_ window: NSWindow) -> Bool {
        guard window is NSPanel, window.sheetParent == nil else { return false }
        return holdsPicker(window.contentView?.superview ?? window.contentView)
    }

    private static func holdsPicker(_ view: NSView?) -> Bool {
        guard let view else { return false }
        return view is NSDatePicker || view.subviews.contains { holdsPicker($0) }
    }

    /// Takes focus from the date picker, which hands on the date it shows as it goes.
    static func handOn(_ window: NSWindow) {
        if window.firstResponder is NSDatePicker { window.makeFirstResponder(nil) }
    }
}

/// Opens the Manage accounts window, or brings it to the front when it is open. The window is
/// made the first time it is asked for, never at launch, and there is only ever one. Opening it
/// marks the view model open, which shows the Dock icon, then activates the app and makes the
/// window key; the close of the window closes App Settings too and puts the app back in the menu
/// bar only.
@MainActor
final class ManageOpener {
    private let model: ManageViewModel
    private let copy: (String) -> Void
    private let host: ManageWindowHost
    private var window: ManageWindowHandle?
    /// Opens App Settings from the window's gear, when the host can make its window.
    let settings: AppSettingsOpener?

    init(model: ManageViewModel, copy: @escaping (String) -> Void, host: ManageWindowHost) {
        self.model = model
        self.copy = copy
        self.host = host
        if let make = host.makeSettingsWindow, let loginItem = host.loginItem {
            settings = AppSettingsOpener(model: model, loginItem: loginItem, copy: copy, make: make)
        } else {
            settings = nil
        }
    }

    var hasWindow: Bool { window != nil }

    func present() {
        let shown = window ?? makeWindow()
        window = shown
        if shown.isMiniaturized { shown.restore() }
        if !model.isOpen { model.windowOpened() }
        host.activate()
        shown.bringToFront()
    }

    private func makeWindow() -> ManageWindowHandle {
        let gear = settings.map { settings in { settings.present() } }
        return host.makeWindow(
            AnyView(ManageWindowView(model: model, copy: copy, openSettings: gear))
        ) { [weak self] in self?.closed() }
    }

    /// Saves the end date edit the close ended, then closes App Settings and puts the app back in
    /// the menu bar. A close that arrives after the window was opened again belongs to the
    /// earlier open, so a window that is up or minimized is left open, and the edit is still
    /// saved.
    private func closed() {
        Task { await model.finishEndDate() }
        if let window, window.isVisible || window.isMiniaturized { return }
        settings?.close()
        if model.isOpen { model.windowClosed() }
    }
}

/// While the window is open the app shows its icon in the Dock and the app switcher, and the
/// title bar carries the same icon. Closing the window puts the app back in the menu bar only.
/// The view model calls `apply` as the window opens and closes.
@MainActor
enum DockMode {
    static func apply(shown: Bool) {
        if shown {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

/// Sets the window title and puts the tile icon in the title bar, and the App Settings gear at
/// its trailing end when there is one, once per window. Both sit beside the title, so the title
/// bar keeps its height.
struct WindowDock: NSViewRepresentable {
    let title: String
    var openSettings: (() -> Void)?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window else { return }
            window.title = title
            guard window.titlebarAccessoryViewControllers.isEmpty else { return }
            for accessory in Self.accessories(openSettings: openSettings) {
                window.addTitlebarAccessoryViewController(accessory)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    /// The icon at the leading end, then the gear at the trailing end when it opens something.
    static func accessories(openSettings: (() -> Void)?) -> [NSTitlebarAccessoryViewController] {
        let icon = NSHostingView(rootView: TileIcon().frame(width: 18, height: 18))
        icon.frame = NSRect(x: 0, y: 0, width: 28, height: 18)
        let leading = NSTitlebarAccessoryViewController()
        leading.view = icon
        leading.layoutAttribute = .leading
        guard let openSettings else { return [leading] }
        let gear = NSHostingView(rootView: SettingsGearButton(action: openSettings))
        gear.frame = NSRect(origin: .zero, size: SettingsGearButton.size)
        let trailing = NSTitlebarAccessoryViewController()
        trailing.view = gear
        trailing.layoutAttribute = .trailing
        return [leading, trailing]
    }
}
