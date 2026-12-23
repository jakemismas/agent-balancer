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
    let host = HostWindow()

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
        .background(HostWindowReader(host: host))
        .sheet(
            isPresented: Binding(
                get: { model.add != nil }, set: { if !$0 { model.closeAdd() } })
        ) {
            // A question asked from a step draws in place of the form, so no sheet opens over
            // another.
            Group {
                if model.review != nil {
                    reviewSheet
                } else {
                    AddSheetContent(
                        draft: Binding(get: { model.add ?? AddDraft() }, set: { model.add = $0 }),
                        problem: model.add.flatMap { model.addProblem($0) },
                        steps: model.add.map { model.addSteps($0) } ?? [], busy: model.busy,
                        tokenMode: model.settings.tokenSignIn,
                        actions: AddSheetActions(
                            copy: copy, close: { model.closeAdd() },
                            submit: {
                                handOnDate()
                                Task { await model.submitAdd() }
                            },
                            runStep: { step in Task { await model.runStep(step) } }),
                        note: model.add.flatMap { model.addNote($0) }
                    )
                }
            }
            // Esc stays off while a command runs, like the Cancel button.
            .interactiveDismissDisabled(model.busy)
        }
        .sheet(
            isPresented: Binding(
                get: { model.review != nil && model.add == nil },
                set: { if !$0 { model.closeReview() } })
        ) {
            reviewSheet.interactiveDismissDisabled(model.busy)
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
            ConfirmSheetContent(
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
                // A sheet is a window of its own, so its help tags need the flag too.
                window.allowsToolTipsWhenApplicationIsInactive = true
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

    /// Runs what a sheet was confirmed for and tells VoiceOver what the bar says then: the sheet
    /// closes, and the bar is at the bottom of the window, away from where VoiceOver goes.
    func answer(_ change: () async -> Void) async {
        let before = model.bar
        await change()
        if model.bar != before { announce(ManageContent.barSpoken(model.bar)) }
    }

    /// Takes the keyboard from an end date field with digits still open, in the window or in the
    /// sheet over it, so a click on another control finds the date the field shows.
    private func handOnDate() {
        guard let window = host.window else { return }
        if let sheet = window.attachedSheet { EndDateEditEnd.handOn(sheet) }
        EndDateEditEnd.handOn(window)
    }

    /// The question about linking or about the hooks, with the list the tool printed for it.
    private var reviewSheet: some View {
        ConfirmSheetContent(
            sheet: model.reviewSheet, canConfirm: model.isOn, busy: model.busy,
            cancel: { model.closeReview() },
            confirm: { Task { await answer { await model.confirmReview() } } })
    }

    private var removeEnabled: Bool { model.panel?.remove?.enabled ?? false }

    var actions: ManageActions {
        ManageActions(
            copy: copy,
            select: { label in
                // The digits still open go to the account they were typed for, then that edit is
                // saved, and only then does the selection move.
                handOnDate()
                Task { await model.finishEndDate() }
                model.selection = label
            },
            openAdd: { model.openAdd() },
            openRemove: { model.openRemove() },
            signIn: {
                if let label = model.selection { Task { await model.signIn(label) } }
            },
            changeEnds: { choice in
                handOnDate()
                guard let label = model.selection else { return }
                var choice = choice
                // The choice replaces the edit, and a click on On keeps the day that was typed.
                if let typed = model.dropEndDateEdit(label: label), case .on = choice {
                    choice = .on(typed)
                }
                Task { await model.changeEnds(label: label, to: choice) }
            },
            stepEndDate: { date in
                if let label = model.selection { model.stepEndDate(label: label, to: date) }
            },
            finishEndDate: { Task { await model.finishEndDate() } },
            openUsagePage: { _ in (openPage ?? { openURL($0) })(UsagePage.url) },
            addMainRole: {
                if let label = model.selection { Task { await model.addMainRole(label) } }
            },
            openSharing: { on in model.openSharing(on) },
            openLink: {
                if let label = model.selection { Task { await model.openLink(label) } }
            },
            openPlan: { model.openPlan() },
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
    private let opening = OpeningZone()

    init(content: AnyView, closed: @escaping @MainActor @Sendable () -> Void) {
        closer = ManageWindowCloser(closed: closed)
        // The end date picker reads this zone, the one the check and the pick use, as the window
        // opens.
        let controller = NSHostingController(
            rootView: ZonedContent(content: content, opening: opening))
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
    func bringToFront() {
        // The zone changes only while the window is closed, never under an edit.
        if !window.isVisible { opening.read() }
        EndDateEditEnd.front(window) { $0.makeKeyAndOrderFront(nil) }
    }
}

/// The time zone of the Mac as the window last opened. The app runs for days and keeps one
/// window, so a zone read once at launch would stay after a trip, while the tool reads it anew.
@MainActor @Observable
final class OpeningZone {
    private(set) var zone: TimeZone

    init() { zone = LocalTime.zone }

    func read() {
        let now = LocalTime.zone
        if now != zone { zone = now }
    }
}

/// The window's content with the zone that was read when the window opened.
struct ZonedContent: View {
    let content: AnyView
    let opening: OpeningZone

    var body: some View { content.environment(\.timeZone, opening.zone) }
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
/// can tell where key status went.
final class ManageNSWindow: NSWindow {
    /// The window that holds key status now; a test gives its own.
    var keyHolder: @MainActor () -> NSWindow? = { NSApp.keyWindow }
    /// Opens App Settings; set with the gear, so Command-comma reaches it from the keyboard.
    var openSettings: (() -> Void)?

    /// Command-comma opens App Settings, as it opens Manage accounts from the menu. A shortcut on
    /// the gear in the title bar is not heard there, so the window takes the key itself.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.type == .keyDown, flags == .command, event.charactersIgnoringModifiers == ",",
            let openSettings
        {
            openSettings()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// How the Manage window stopping being key ends an edit of the end date. The picker hands on
/// digits still being typed only when it loses focus, so the window takes focus from it, and the
/// date it shows reaches the view model before the save.
@MainActor
enum EndDateEditEnd {
    /// True when key status has gone to something other than `window`.
    static func keyLeft(_ window: NSWindow) -> Bool {
        let holder = (window as? ManageNSWindow)?.keyHolder() ?? NSApp.keyWindow
        return holder !== window
    }

    /// Puts the window in front with `order`. A window that was not open gives no control the
    /// focus: macOS hands it to the date picker, and an arrow key would then change the date.
    /// An open window is left alone, so an edit under way goes on.
    static func front(_ window: NSWindow, order: (NSWindow) -> Void) {
        let wasOpen = window.isVisible
        order(window)
        guard !wasOpen else { return }
        handOn(window)
        // The system may place the focus once more as the window settles.
        DispatchQueue.main.async { handOn(window) }
    }

    /// Takes focus from the date picker, which hands on the date it shows as it goes.
    static func handOn(_ window: NSWindow) {
        if window.firstResponder is NSDatePicker { window.makeFirstResponder(nil) }
    }
}

/// What the app does when it is asked to quit with an end date edit open: the digits still being
/// typed are handed on, and the quit waits for that edit's save, up to a limit. With no edit open
/// the quit goes on at once.
@MainActor
enum QuitSave {
    static func reply(
        model: ManageViewModel, windows: [NSWindow], limit: Duration = .seconds(10),
        done: @escaping @MainActor () -> Void
    ) -> NSApplication.TerminateReply {
        for window in windows where window is ManageNSWindow {
            if let sheet = window.attachedSheet { EndDateEditEnd.handOn(sheet) }
            EndDateEditEnd.handOn(window)
        }
        guard model.endDateEdit != nil else { return .terminateNow }
        Task {
            await model.saveEndDateBeforeQuit(limit: limit)
            done()
        }
        return .terminateLater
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

/// The window the content is shown in, once it has one.
@MainActor
final class HostWindow {
    weak var window: NSWindow?
}

/// Tells `host` the window of the view it sits in.
private struct HostWindowReader: NSViewRepresentable {
    let host: HostWindow

    func makeNSView(context: Context) -> NSView { HostWindowView(host: host) }
    func updateNSView(_ view: NSView, context: Context) {}
}

private final class HostWindowView: NSView {
    private let host: HostWindow

    init(host: HostWindow) {
        self.host = host
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        MainActor.assumeIsolated { host.window = window }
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
            (window as? ManageNSWindow)?.openSettings = openSettings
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
