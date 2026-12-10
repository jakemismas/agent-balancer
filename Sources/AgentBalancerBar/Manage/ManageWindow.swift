import AppKit
import Core
import SwiftUI

/// The Manage accounts window: ordinary window content with the Add and Remove sheets. Every
/// change is one agent-balancer command run through the view model.
struct ManageWindowView: View {
    @Bindable var model: ManageViewModel
    let copy: (String) -> Void

    /// Tall enough for the body, the settings strip with a two-line error and the footer with a
    /// three-line one (481 pt measured with 240 characters of short words, plus 4).
    static let minimumSize = CGSize(width: 648, height: 485)

    /// The size the window opens at: 720 by 480, or 20 pt over the minimum when that is taller.
    static let openingSize = CGSize(
        width: 720, height: max(480, minimumSize.height + 20))

    var body: some View {
        ManageContent(
            rows: model.rows, selection: model.selection, panel: model.panel,
            notice: model.notice, bar: model.bar, offReason: model.offReason,
            canAdd: model.canAct, removeEnabled: removeEnabled,
            endsDate: $model.endsDate, actions: actions, showFable: model.showFable,
            fableError: model.fableError, fableRejection: model.fableRejection,
            olderTool: model.olderTool, fableBlocked: model.fableNeedsNewerTool
        )
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .background(WindowDock(title: "Manage accounts"))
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
                    confirm: { Task { await model.confirmRemove() } })
            )
            // Esc stays off while `remove` runs, like the Cancel button.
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
                guard EndDateEditEnd.keyLeft(window) else { return }
                EndDateEditEnd.handOn(window)
                Task { await model.finishEndDate() }
            }
        }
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
            setShowFable: { on in Task { await model.setShowFable(on) } })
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

/// The calls that make the window and activate the app. Both are required, so a test supplies
/// its own and never reaches a real window.
@MainActor
struct ManageWindowHost {
    /// Makes the window around `content`, not yet shown. `closed` runs after the window closes.
    var makeWindow:
        (_ content: AnyView, _ closed: @escaping @MainActor @Sendable () -> Void)
            -> ManageWindowHandle
    var activate: () -> Void

    /// The app's own calls, in one place so no test builds them by accident.
    static func live() -> ManageWindowHost {
        ManageWindowHost(
            makeWindow: { content, closed in LiveManageWindow(content: content, closed: closed) },
            activate: { NSApp.activate(ignoringOtherApps: true) })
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
        // Told one turn after the window has gone, so the opener can tell it from a newer open.
        Task { @MainActor [closed] in closed() }
    }
}

/// The Manage accounts window. It says which window holds key status, so the end of a date edit
/// can tell the date picker's own calendar from anywhere else.
final class ManageNSWindow: NSWindow {
    /// The window that holds key status now; a test gives its own.
    var keyHolder: @MainActor () -> NSWindow? = { NSApp.keyWindow }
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
/// window key; the close of the window puts the app back in the menu bar only.
@MainActor
final class ManageOpener {
    private let model: ManageViewModel
    private let copy: (String) -> Void
    private let host: ManageWindowHost
    private var window: ManageWindowHandle?

    init(model: ManageViewModel, copy: @escaping (String) -> Void, host: ManageWindowHost) {
        self.model = model
        self.copy = copy
        self.host = host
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
        host.makeWindow(
            AnyView(ManageWindowView(model: model, copy: copy))
        ) { [weak self] in self?.closed() }
    }

    /// Saves the end date edit the close ended, then puts the app back in the menu bar. A close
    /// that arrives after the window was opened again belongs to the earlier open, so a window
    /// that is up or minimized is left open, and the edit is still saved.
    private func closed() {
        Task { await model.finishEndDate() }
        if let window, window.isVisible || window.isMiniaturized { return }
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

/// Sets the window title and puts the tile icon in the title bar, once per window.
struct WindowDock: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window else { return }
            window.title = title
            guard window.titlebarAccessoryViewControllers.isEmpty else { return }
            let icon = NSHostingView(rootView: TileIcon().frame(width: 18, height: 18))
            icon.frame = NSRect(x: 0, y: 0, width: 28, height: 18)
            let accessory = NSTitlebarAccessoryViewController()
            accessory.view = icon
            accessory.layoutAttribute = .leading
            window.addTitlebarAccessoryViewController(accessory)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
