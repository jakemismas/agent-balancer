import AppKit
import Core
import SwiftUI

/// What App Settings can ask for. Its window fills these from the view model and the login item.
struct AppSettingsActions {
    var setShowFable: (Bool) -> Void = { _ in }
    var toggleLogin: () -> Void = {}
    /// Reads Open at login's state again, as the window becomes key.
    var readLogin: () -> Void = {}
    var copy: (String) -> Void = { _ in }
}

/// The settings that belong to the app rather than to one account, Show Fable meter and Open at
/// login, as two system checkboxes on the window background. Under each sits the line that says
/// why its last change failed; under the Fable one, the notice of a tool too old for it, or the
/// lines of a current tool that did not accept the change, in that line's place.
struct AppSettingsView: View {
    /// The content's width; the window takes the content's size.
    static let width: CGFloat = 320
    /// The room around the checkboxes.
    static let padding: CGFloat = 20
    /// Between the two settings.
    static let settingGap: CGFloat = 12
    /// A line under a checkbox starts under its title, past the box.
    static let lineInset: CGFloat = 20

    /// The "Show Fable meter" setting as the status file holds it.
    var showFable = false
    /// The first line of the error of the last attempt to change it.
    var fableError: String?
    /// Set when a current tool did not accept that attempt; its lines stand in for the error.
    var fableRejection: ToolRejection? = nil
    /// An out-of-date command line tool, said once under the setting it turns off.
    var olderTool: ToolMismatch?
    /// True while the tool is too old for the Fable setting.
    var fableBlocked = false
    /// False while management is off or a command runs, as for every other change.
    var canChange = true
    /// Open at login as the system has it.
    var loginOn = false
    /// Why the last change of Open at login failed.
    var loginError: String?
    let actions: AppSettingsActions

    @Environment(\.colorScheme) private var scheme
    @Environment(\.flatMaterials) private var flat

    private var palette: Palette { Palette.of(scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.settingGap) {
            VStack(alignment: .leading, spacing: 2) {
                fableToggle
                if let olderTool {
                    // Its mark sits under the box, so its words start under the title.
                    ManageContent.ToolNotice(
                        model: MenuBuilder.toolNotice(olderTool), palette: palette,
                        copy: actions.copy)
                } else if let fableRejection {
                    // Under the title, where the error line they stand in for would sit.
                    ToolRejectionLines(
                        rejection: fableRejection, palette: palette, copy: actions.copy
                    )
                    .padding(.leading, Self.lineInset)
                } else if let fableError {
                    failure(fableError)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                loginToggle
                if let loginError { failure(loginError) }
            }
        }
        .padding(Self.padding)
        .frame(width: Self.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(palette.text1)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
            note in
            // System Settings can turn the item on while this window is open.
            if (note.object as? NSWindow)?.title == LiveAppSettingsWindow.title {
                actions.readLogin()
            }
        }
    }

    /// What VoiceOver adds to the Fable checkbox: the failure of the last change, which the line
    /// under it shows silently. Nothing while the notice or a rejection's lines show, since
    /// VoiceOver reads those itself.
    nonisolated static func fableHint(
        fableError: String?, olderTool: ToolMismatch?, rejection: ToolRejection? = nil
    ) -> String {
        guard olderTool == nil, rejection == nil, let fableError else { return "" }
        return "Could not change it. " + fableError
    }

    /// What VoiceOver adds to the Open at login checkbox: its failure, said whole already.
    nonisolated static func loginHint(_ loginError: String?) -> String { loginError ?? "" }

    /// What the Fable checkbox shows and sets: the file's value, and a change runs the tool.
    var fableBox: Binding<Bool> {
        Binding(get: { showFable }, set: { actions.setShowFable($0) })
    }

    /// What the Open at login checkbox shows and sets: a click turns it the other way.
    var loginBox: Binding<Bool> {
        Binding(get: { loginOn }, set: { _ in actions.toggleLogin() })
    }

    @ViewBuilder private var fableToggle: some View {
        let hint = Self.fableHint(
            fableError: fableError, olderTool: olderTool, rejection: fableRejection)
        if flat {
            stand(on: showFable, title: "Show Fable meter")
        } else {
            // The title keeps the window's ink unless told otherwise, so a setting that cannot
            // change dims it here, not only its box.
            Toggle("Show Fable meter", isOn: fableBox).toggleStyle(.checkbox).font(.ui(12))
                .foregroundStyle(
                    canChange && !fableBlocked
                        ? palette.text1 : Color(nsColor: .disabledControlTextColor)
                )
                .disabled(!canChange || fableBlocked).accessibilityHint(hint)
        }
    }

    @ViewBuilder private var loginToggle: some View {
        if flat {
            stand(on: loginOn, title: "Open at login")
        } else {
            Toggle("Open at login", isOn: loginBox).toggleStyle(.checkbox).font(.ui(12))
                .accessibilityHint(Self.loginHint(loginError))
                .takesFirstClick { actions.toggleLogin() }
        }
    }

    /// The render tool cannot draw the system checkbox, so it draws the same words and mark.
    private func stand(on: Bool, title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: on ? "checkmark.square.fill" : "square")
                .foregroundStyle(palette.text1)
            Text(title).font(.ui(12))
        }
    }

    /// A failed change's first line, silent since the checkbox's hint says it.
    private func failure(_ text: String) -> some View {
        Text(text).font(.ui(11)).foregroundStyle(palette.text1)
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            .padding(.leading, Self.lineInset).help(text).accessibilityHidden(true)
    }
}

/// App Settings' window content: the view model's Fable setting and the login item, read in this
/// body so a change shows at once.
struct AppSettingsWindowView: View {
    let model: ManageViewModel
    let loginItem: LoginItem
    let copy: (String) -> Void

    var body: some View {
        AppSettingsView(
            showFable: model.showFable, fableError: model.fableError,
            fableRejection: model.fableRejection, olderTool: model.olderTool,
            fableBlocked: model.fableNeedsNewerTool, canChange: model.canAct,
            loginOn: loginItem.isOn, loginError: loginItem.error,
            actions: AppSettingsActions(
                setShowFable: { on in Task { await model.setShowFable(on) } },
                toggleLogin: { loginItem.toggle() }, readLogin: { loginItem.readState() },
                copy: copy))
    }
}

/// What the opener needs of the App Settings window it owns.
@MainActor
protocol AppSettingsWindowHandle: AnyObject {
    var isVisible: Bool { get }
    func bringToFront()
    func close()
}

/// The App Settings window: small, titled, closable, neither resizable nor minimizable, sized by
/// its content, and kept nowhere between launches. It opens centered on Manage accounts.
@MainActor
final class LiveAppSettingsWindow: AppSettingsWindowHandle {
    static let title = "App Settings"
    private let window: NSWindow

    init(content: AnyView) {
        let controller = NSHostingController(rootView: content)
        // The window follows the content, which grows by a line when a change fails.
        controller.sizingOptions = [.preferredContentSize]
        window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable]
        window.title = Self.title
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        // Activation is only a request, so help tags must not need the app to be active.
        window.allowsToolTipsWhenApplicationIsInactive = true
        window.setContentSize(controller.view.fittingSize)
    }

    var isVisible: Bool { window.isVisible }

    func bringToFront() {
        if !window.isVisible,
            let manage = NSApp.windows.first(where: { $0 is ManageNSWindow && $0.isVisible })
        {
            window.setFrameOrigin(
                AppSettingsPlacement.origin(of: window.frame.size, over: manage.frame))
        }
        window.makeKeyAndOrderFront(nil)
    }

    func close() { window.close() }
}

/// Where App Settings opens: centered on the Manage accounts window, on whole points.
enum AppSettingsPlacement {
    static func origin(of size: CGSize, over frame: CGRect) -> CGPoint {
        CGPoint(
            x: (frame.midX - size.width / 2).rounded(), y: (frame.midY - size.height / 2).rounded())
    }
}

/// Opens App Settings from the gear in Manage accounts, or brings it to the front when it is
/// open. The window is made on the first open and kept for the next, so there is only ever one.
/// Each open reads Open at login again, since System Settings can change it meanwhile. Manage
/// accounts closes it when it closes.
@MainActor
final class AppSettingsOpener {
    private let model: ManageViewModel
    private let loginItem: LoginItem
    private let copy: (String) -> Void
    private let make: (AnyView) -> AppSettingsWindowHandle
    private var window: AppSettingsWindowHandle?

    init(
        model: ManageViewModel, loginItem: LoginItem, copy: @escaping (String) -> Void,
        make: @escaping (AnyView) -> AppSettingsWindowHandle
    ) {
        self.model = model
        self.loginItem = loginItem
        self.copy = copy
        self.make = make
    }

    var hasWindow: Bool { window != nil }

    func present() {
        loginItem.refresh()
        model.clearStandingRejection()
        let shown =
            window
            ?? make(AnyView(AppSettingsWindowView(model: model, loginItem: loginItem, copy: copy)))
        window = shown
        shown.bringToFront()
    }

    func close() {
        guard let window, window.isVisible else { return }
        window.close()
    }
}

/// The gear at the trailing end of Manage accounts' title bar, which opens App Settings.
struct SettingsGearButton: View {
    static let label = "App settings"
    /// As tall as the title bar's icon, so the title bar keeps its height.
    static let size = CGSize(width: 28, height: 18)

    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape")
                .font(.ui(13))
                .foregroundStyle(Palette.of(scheme).text2)
                .frame(width: Self.size.width, height: Self.size.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.label)
        .help(Self.label)
        .takesFirstClick(help: Self.label, action: action)
    }
}
