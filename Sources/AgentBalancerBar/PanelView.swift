import Core
import SwiftUI

struct PanelActions {
    var refresh: () -> Void = {}
    var toggleLogin: () -> Void = {}
    var quit: () -> Void = {}
    var copy: (String) -> Void = { _ in }
    /// Called before the Manage accounts window opens, with the account to show or nil.
    var manage: (String?) -> Void = { _ in }
    /// Opens the Manage accounts window, or brings it to the front when it is open.
    var openManage: () -> Void = {}
}

/// The visible height of the screen a panel opens on, given its window once there is one.
typealias VisibleHeight = @MainActor (NSWindow?) -> CGFloat

/// The measures of the system's own menus (the Battery and Wi-Fi menus), read off their pictures:
/// 14 points at each side for text and separators, 22-point rows, 6 points above and below each
/// section, 12-point bold section headers, 13-point rows.
enum MenuMetrics {
    static let width: CGFloat = 404
    static let margin: CGFloat = 14
    static let row: CGFloat = 22
    static let sectionPad: CGFloat = 6
    static let headerSize: CGFloat = 12
    static let rowSize: CGFloat = 13
    /// The highlight of a row under the pointer reaches this far beyond the text on each side.
    static let highlightReach: CGFloat = 8
    static let highlightRadius: CGFloat = 8
}

/// A thin line in the system's separator color, between two sections.
struct MenuSeparator: View {
    var body: some View {
        Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1)
    }
}

extension View {
    /// The one look of every section header, in the panel and in the Manage accounts window.
    func sectionHeaderStyle() -> some View {
        font(.ui(MenuMetrics.headerSize, .bold))
            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
    }
}

/// A section header as system menus draw one: the secondary label color, bold, 12 points.
struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title).sectionHeaderStyle()
            .frame(height: MenuMetrics.row, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// The rows of one section: 6 points of room above and below.
    func menuSection() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, MenuMetrics.sectionPad)
    }
}

/// The menu panel's content: the title, next launch, the accounts and the actions, in sections that
/// system menus separate with a line, on the system's own menu material. The panel is as tall as
/// its content while that fits within 75% of the visible height of the screen it opens on, and it
/// neither scrolls nor shows a scroll bar then. Taller content stops at 75% and scrolls inside.
/// The cap is read again when the panel's window moves to another screen, when the screens
/// change and when the window is shown.
struct PanelView: View {
    let screen: MenuScreen
    let refreshState: RefreshState
    let loginItemOn: Bool
    let loginItemError: String?
    let actions: PanelActions
    var stepsOpen: Set<String> = []
    /// The visible height (no menu bar, no Dock) of the screen the panel opens on, given its window
    /// once there is one. A test supplies its own.
    var visibleHeight: VisibleHeight = PanelView.screenVisibleHeight
    /// Told the height the panel takes each time it changes, so its window can follow.
    var heightChanged: (CGFloat) -> Void = { _ in }
    /// Told what VoiceOver should say when a refresh starts or ends.
    var announce: (String) -> Void = RefreshAnnouncer.post
    /// Told the title row's frame each time it changes, so a test can see that it never moves.
    var headerFrameChanged: (CGRect) -> Void = { _ in }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.flatMaterials) private var flat
    @Environment(\.openURL) private var openURL
    @Environment(\.closeMenu) private var closeMenu
    @Environment(\.menuIsShown) private var menuIsShown
    @State private var contentHeight: CGFloat = 0
    @State private var windowScreenHeight: CGFloat?

    private var palette: Palette { Palette.of(scheme) }

    private var cap: CGFloat { 0.75 * (windowScreenHeight ?? visibleHeight(nil)) }

    /// The content's height up to the cap, once the content has been measured.
    private var shownHeight: CGFloat? { contentHeight > 0 ? min(contentHeight, cap) : nil }

    /// The window's screen. Before the window is known, the screen under the pointer, which is the
    /// one whose menu bar was just clicked.
    static func screenVisibleHeight(_ window: NSWindow?) -> CGFloat {
        if let screen = window?.screen { return screen.visibleFrame.height }
        let pointer = NSEvent.mouseLocation
        let under = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) }
        return (under ?? NSScreen.main)?.visibleFrame.height ?? 800
    }

    var body: some View {
        if flat {
            // ImageRenderer draws a scroll view empty, so the render tool shows the content whole.
            content.frame(width: MenuMetrics.width).background(RenderSurface.menu)
        } else {
            let fits = contentHeight <= cap
            ScrollView(.vertical) {
                // A preference read from a background reader never reached the window on macOS 27.
                content.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) {
                    contentHeight = $0
                }
            }
            .scrollDisabled(fits)
            .scrollIndicators(fits ? .never : .automatic)
            .frame(width: MenuMetrics.width, height: shownHeight)
            .background(ScreenWatch(height: visibleHeight) { windowScreenHeight = $0 })
            .onChange(of: shownHeight, initial: true) { _, height in
                if let height { heightChanged(height) }
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.menuSection()
            // An older command line tool: one notice with the fix, above the accounts.
            if let notice = screen.notice {
                MenuSeparator()
                ManageContent.ToolNotice(model: notice, palette: palette, copy: actions.copy)
                    .menuSection()
            }
            switch screen {
            case .accounts(let a):
                if let banner = a.banner {
                    MenuSeparator()
                    BannerView(model: banner, palette: palette, copy: actions.copy).menuSection()
                }
                if let next = a.next {
                    MenuSeparator()
                    NextSection(model: next, palette: palette).menuSection()
                }
                if !a.rows.isEmpty {
                    MenuSeparator()
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(a.rows) { row in
                            RowView(
                                model: row, palette: palette, copy: actions.copy,
                                stepsOpen: stepsOpen.contains(row.label),
                                manage: { openManage($0) })
                        }
                    }
                    .menuSection()
                }
            case .card(let card):
                MenuSeparator()
                CardView(model: card, palette: palette, copy: actions.copy).menuSection()
            }
            MenuSeparator()
            commands.menuSection()
            MenuSeparator()
            appCommands.menuSection()
        }
        .padding(.horizontal, MenuMetrics.margin).padding(.top, MenuMetrics.sectionPad)
    }

    /// Opens Manage accounts, on one account or none, and closes the menu as it goes.
    private func openManage(_ label: String?) {
        actions.manage(label)
        closeMenu()
        actions.openManage()
    }

    private var updatedText: String? {
        if case .accounts(let a) = screen { return a.updatedText }
        return nil
    }

    /// The title line, with the refresh state under it while a refresh runs or after one fails.
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                TileIcon().frame(width: 22, height: 22)
                Text("agent-balancer").font(.ui(MenuMetrics.rowSize, .semibold))
                    .foregroundStyle(palette.text1)
                Spacer(minLength: 0)
                if let updated = updatedText {
                    Text(updated).font(.ui(11)).foregroundStyle(palette.text2)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.3), value: updated)
                }
                Button(action: actions.refresh) {
                    RefreshSymbol(state: refreshState, color: palette.text2)
                }
                .buttonStyle(.plain).help("Refresh now").accessibilityLabel("Refresh now")
            }
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
                headerFrameChanged($0)
            }
            switch refreshState {
            case .failed(let text):
                HStack(alignment: .top, spacing: 6) {
                    StatusMark(kind: .error, palette: palette, spoken: false).padding(.top, 2)
                    Text(text).font(.ui(11)).foregroundStyle(palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .rejected(let rejection):
                HStack(alignment: .top, spacing: 6) {
                    StatusMark(kind: .error, palette: palette, spoken: false).padding(.top, 2)
                    ToolRejectionLines(rejection: rejection, palette: palette, copy: actions.copy)
                }
            case .idle, .running:
                EmptyView()
            }
        }
        .onChange(of: refreshState) { old, new in
            // A menu that is not on screen stays silent.
            if menuIsShown(), let text = RefreshMotion.announcement(from: old, to: new) {
                announce(text)
            }
        }
    }

    private var commands: some View {
        VStack(spacing: 0) {
            ActionRow(
                title: "Refresh now", shortcut: "\u{2318}R", palette: palette, key: "r",
                action: actions.refresh)
            ActionRow(
                title: "Manage accounts\u{2026}", shortcut: "\u{2318},", palette: palette,
                key: ",", action: { openManage(nil) })
            ActionRow(
                title: "Open usage page", shortcut: "\u{2197}", palette: palette,
                action: { openURL(UsagePage.url) })
        }
    }

    private var appCommands: some View {
        VStack(spacing: 0) {
            ActionRow(
                title: "Open at login", shortcut: loginItemOn ? "\u{2713}" : "", palette: palette,
                checked: loginItemOn, action: actions.toggleLogin)
            if let loginItemError {
                HStack(alignment: .top, spacing: 6) {
                    StatusMark(kind: .error, palette: palette, spoken: false).padding(.top, 2)
                    Text(loginItemError).font(.ui(11)).foregroundStyle(palette.text2)
                }
                .padding(.vertical, 2)
            }
            ActionRow(
                title: "Quit agent-balancer", shortcut: "\u{2318}Q", palette: palette, key: "q",
                action: actions.quit)
        }
    }
}

/// A row like the system's footer rows, such as "Battery Settings...": 13 points in the label
/// color, 22 points tall, with the accent highlight under the pointer.
struct ActionRow: View {
    let title: String
    let shortcut: String
    let palette: Palette
    var checked: Bool?
    var key: KeyEquivalent?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        if let key {
            row.keyboardShortcut(key, modifiers: .command)
        } else {
            row
        }
    }

    private var row: some View {
        Button(action: action) {
            HStack {
                Text(title).font(.ui(MenuMetrics.rowSize))
                Spacer(minLength: 0)
                // The selected trait says a checked row is on, so its check mark stays silent.
                Text(shortcut).font(.ui(MenuMetrics.rowSize))
                    .foregroundStyle(hovering ? palette.onAccentSoft : palette.text2)
                    .accessibilityHidden(checked == true)
            }
            .foregroundStyle(hovering ? palette.onAccent : palette.text1)
            .padding(.horizontal, MenuMetrics.highlightReach).frame(height: MenuMetrics.row)
            .background(
                RoundedRectangle(cornerRadius: MenuMetrics.highlightRadius)
                    .fill(hovering ? palette.accentFill : .clear)
            )
            .padding(.horizontal, -MenuMetrics.highlightReach)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(checked == true ? .isSelected : [])
    }
}

/// The Next launch section as system menus lay out theirs: the header, then one row per pick with
/// the account's label and what it is next for at the trailing edge, on the background itself.
struct NextSection: View {
    let model: NextModel
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Next launch")
            ForEach(Array(model.rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 8) {
                    Text(row.title).font(.ui(MenuMetrics.rowSize))
                        .foregroundStyle(row.picked ? palette.text1 : palette.text2)
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    Text(row.detail).font(.ui(MenuMetrics.rowSize)).foregroundStyle(palette.text2)
                        .lineLimit(1)
                }
                .frame(height: MenuMetrics.row)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BannerView: View {
    let model: BannerModel
    let palette: Palette
    let copy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                StatusMark(kind: .error, palette: palette).padding(.top, 2)
                Text(model.text).font(.ui(11.5)).foregroundStyle(palette.text1)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let command = model.command {
                HStack(spacing: 8) {
                    Text(command).font(.ui(11, mono: true))
                        .foregroundStyle(palette.text1).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    CopyChip(text: command, what: "command", copy: copy, outlined: true)
                }
                .padding(.leading, 19)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CardView: View {
    let model: CardModel
    let palette: Palette
    let copy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.title).font(.ui(MenuMetrics.rowSize, .semibold)).foregroundStyle(
                palette.text1)
            Text(model.text).font(.ui(11.5)).foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(model.lines, id: \.self) { line in
                Text(line).font(.ui(11, mono: true)).foregroundStyle(
                    palette.text1
                )
                .textSelection(.enabled)
            }
            if let command = model.command {
                HStack(spacing: 8) {
                    Text(command).font(.ui(11, mono: true))
                        .foregroundStyle(palette.text1).textSelection(.enabled)
                    Spacer(minLength: 0)
                    CopyChip(text: command, what: "command", copy: copy, outlined: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Reports the visible height of the screen its window is on, as the window moves to another
/// screen, the screens change or the window is shown.
private struct ScreenWatch: NSViewRepresentable {
    let height: VisibleHeight
    let report: (CGFloat) -> Void

    func makeNSView(context: Context) -> ScreenView { ScreenView() }

    func updateNSView(_ view: ScreenView, context: Context) {
        view.read = { [height, report] window in
            let found = height(window)
            if found > 0 { report(found) }
        }
    }
}

private final class ScreenView: NSView {
    var read: @MainActor (NSWindow?) -> Void = { _ in }
    private var observers: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        guard let window else { return }
        let names: [(NSNotification.Name, AnyObject?)] = [
            (NSWindow.didChangeScreenNotification, window),
            (NSWindow.didChangeOcclusionStateNotification, window),
            (NSWindow.didBecomeKeyNotification, window),
            (MenuPanelWindow.willOpenNotification, window),
            (NSApplication.didChangeScreenParametersNotification, nil),
        ]
        observers = names.map { name, object in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.send() }
            }
        }
        // A move into a window can come in the middle of a view update, so read after it.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.send() }
        }
    }

    private func send() { read(window) }
}
