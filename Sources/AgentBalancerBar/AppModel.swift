import AppKit
import Core
import ServiceManagement
import SwiftUI

/// Owns the controller and the few things only the app can do: copy, open Manage accounts and
/// its Add sheet, and quit. It keeps no preferences and writes no file.
@MainActor @Observable
final class AppModel {
    let controller: MenuController
    let manage: ManageViewModel
    let manageOpener: ManageOpener

    init(dock: @escaping @MainActor (Bool) -> Void, host: ManageWindowHost) {
        let context: ToolContext
        do {
            context = try ToolContext.current()
        } catch {
            // Before the controller exists, so the app stops before it reads or writes a file.
            print(error.localizedDescription)
            exit(1)
        }
        let notices = SignInNoticeCenter(notifier: SystemSignInNotifier())
        // One runner, so the window reads the menu's latest check of the tool's version.
        let runner = CLIRunner(context: context)
        controller = MenuController(context: context, runner: runner, signInNotices: notices)
        manage = ManageViewModel(context: context, runner: runner, dock: dock)
        manageOpener = ManageOpener(model: manage, copy: { AppModel.place($0) }, host: host)
        controller.afterFileRead = { [manage] in manage.statusMayHaveChanged() }
        manage.afterRun = { [controller] _, _ in controller.reload() }
        controller.start()
    }

    func copy(_ text: String) {
        Self.place(text)
    }

    static func place(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    var actions: PanelActions {
        PanelActions(
            refresh: { [controller] in Task { await controller.refreshNow() } },
            refreshEngine: { [controller] engine in
                Task { await controller.refreshEngine(engine) }
            },
            quit: { NSApplication.shared.terminate(nil) },
            copy: { [weak self] in self?.copy($0) ?? () },
            manage: { [manage] label in
                if let label { manage.select(label) } else { manage.reload() }
            },
            openManage: { [manageOpener] in manageOpener.present() },
            reviewHooks: { [manage, manageOpener] in
                ReviewHooks.show(model: manage, present: { manageOpener.present() })
            },
            addAccount: { [manage, manageOpener] in
                AddAccount.show(model: manage, present: { manageOpener.present() })
            })
    }
}

/// The menu's Add account: Manage accounts first, so the sheet attaches to a window that is
/// there, then its Add sheet, unless another sheet is up or a command runs.
@MainActor
enum AddAccount {
    static func show(model: ManageViewModel, present: () -> Void) {
        present()
        guard model.add == nil, model.removeSheet == nil, !model.busy else { return }
        model.openAdd()
    }
}

/// The menu's Review hooks: Manage accounts first, then the list of the changed hooks. The model
/// starts nothing while a command runs or another question is up.
@MainActor
enum ReviewHooks {
    static func show(model: ManageViewModel, present: () -> Void) {
        present()
        Task { await model.openHooks() }
    }
}

/// Open at login, through a service a test can stand in for, so no test touches the system's.
@MainActor
protocol LoginItemService {
    var isEnabled: Bool { get }
    /// Registered, but the person still has to allow it in System Settings.
    var needsApproval: Bool { get }
    func register() throws
    func unregister() throws
}

struct MainAppLoginItem: LoginItemService {
    var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}

@MainActor @Observable
final class LoginItem {
    static let approvalText = "Approve Open at login in System Settings."
    static let failureText = "Could not change Open at login."

    private let service: LoginItemService
    private(set) var isOn = false
    private var needsApproval = false
    private var failure: String?
    /// The state the last click asked for, so a failure ends once the system has it.
    private var asked: Bool?

    /// The line under the checkbox: the last change's failure, else the approval it waits for.
    var error: String? { failure ?? (needsApproval ? Self.approvalText : nil) }

    init(service: LoginItemService) {
        self.service = service
    }

    /// Reads the system's state again; an old failure goes, since the state is what counts now.
    func refresh() {
        failure = nil
        read()
    }

    private func read() {
        isOn = service.isEnabled
        needsApproval = service.needsApproval
    }

    /// Reads the state alone, as the window does each time it becomes key: a failure goes once
    /// the system has what the click asked for or waits for approval, and stays before that.
    func readState() {
        read()
        if failure != nil, reachedOrWaiting() { failure = nil }
    }

    func toggle() {
        asked = !isOn
        do {
            if isOn {
                try service.unregister()
            } else {
                try service.register()
            }
            failure = nil
        } catch {
            // The system refuses an item that waits for approval and one that is already as
            // asked, and neither is a failure, so the state is read before a failure is kept.
            read()
            failure = reachedOrWaiting() ? nil : Self.failureText
            return
        }
        read()
    }

    private func reachedOrWaiting() -> Bool { needsApproval || isOn == asked }
}

/// The app has no scene that shows anything: the menu and the Manage accounts window are the
/// app's own AppKit windows. The Settings scene stays empty, and its menu item is removed.
struct AgentBalancerBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings { EmptyView() }
            .commands { CommandGroup(replacing: .appSettings) {} }
    }
}

/// Puts the menu in the menu bar once the app has launched. The model is made on first use, by
/// the menu or by the first window that needs it.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor lazy var model = AppModel(
        dock: { DockMode.apply(shown: $0) }, host: .live())
    @MainActor private var menu: StatusMenu?

    /// Closing Manage accounts leaves the app running in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// A quit with an end date being typed saves it first, and gives up after ten seconds.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        QuitSave.reply(model: model.manage, windows: sender.windows) {
            sender.reply(toApplicationShouldTerminate: true)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu = StatusMenu.inMenuBar { [model] heightChanged in
            MenuPanel(model: model, heightChanged: heightChanged)
        }
        #if README_CAPTURE
            if let menu { ReadmeCapture.begin(menu: menu, model: model) }
        #endif
    }
}

/// Reads the model in its own body, since on macOS 14 a scene body read left the panel stale.
struct MenuPanel: View {
    let model: AppModel
    var heightChanged: (CGFloat) -> Void = { _ in }

    var body: some View {
        PanelView(
            screen: model.controller.screen, refreshState: model.controller.refreshState,
            refreshKept: model.controller.refreshKeptFailure, actions: model.actions,
            heightChanged: heightChanged
        )
    }
}
