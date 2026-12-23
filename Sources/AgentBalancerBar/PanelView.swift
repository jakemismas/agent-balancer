import Core
import SwiftUI

struct PanelActions {
    var refresh: () -> Void = {}
    /// A click on the refresh button of an engine read only on a click, with that engine.
    var refreshEngine: (String) -> Void = { _ in }
    var quit: () -> Void = {}
    var copy: (String) -> Void = { _ in }
    /// Called before the Manage accounts window opens, with the account to show or nil.
    var manage: (String?) -> Void = { _ in }
    /// Opens the Manage accounts window, or brings it to the front when it is open.
    var openManage: () -> Void = {}
    /// Opens the Manage accounts window, then lists the changed hooks and asks.
    var reviewHooks: () -> Void = {}
    /// Opens the Manage accounts window, then its Add sheet.
    var addAccount: () -> Void = {}
}

/// The visible height of the screen a panel opens on, given its window once there is one.
typealias VisibleHeight = @MainActor (NSWindow?) -> CGFloat

/// The measures of the system's own menus (the Battery and Wi-Fi menus), read off their pictures:
/// 14 points at each side for text and separators, 22-point rows, 6 points above and below a
/// section of rows, so a row's text sits 17 points from a separator as theirs does (16 to 17),
/// 12-point bold section headers, 13-point rows. The spacing inside an account row is the app's.
enum MenuMetrics {
    /// The longest reset line the app formats fits on one line, with 4 points to spare.
    static let width: CGFloat = 425
    static let margin: CGFloat = 14
    static let row: CGFloat = 22
    static let sectionPad: CGFloat = 6
    /// The room above and below a section of free text, such as the accounts or a notice, whose
    /// lines are shorter than a row, so its first and last lines sit as far from a separator as a
    /// row's text does.
    static let textSectionPad: CGFloat = 9
    static let headerSize: CGFloat = 12
    static let rowSize: CGFloat = 13
    /// The highlight of a row under the pointer reaches this far beyond the text on each side.
    static let highlightReach: CGFloat = 8
    static let highlightRadius: CGFloat = 8
    /// A meter's name column and the gap after it; the bars and the reset line start past both.
    static let nameColumn: CGFloat = 64
    static let nameGap: CGFloat = 8
    static let resetInset: CGFloat = nameColumn + nameGap
    /// The percentage column: the widest value text, "up to 99.9% used (est.)", with 2 points
    /// to spare for a font that measures a little wider, so every bar in the panel ends at one x.
    static let valueColumn: CGFloat = 127
    /// The room between a bar's end and the percentage column.
    static let valueGap: CGFloat = 8
    static let accountGap: CGFloat = 14
    static let nameToMeters: CGFloat = 6
    static let meterGap: CGFloat = 6
    static let resetGap: CGFloat = 5
}

/// A thin line in the system's separator color, between two sections.
struct MenuSeparator: View {
    var body: some View {
        Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1)
    }
}

extension View {
    /// The one look of every section header, in the panel and in the Manage accounts window:
    /// bold, in the primary label color, so a header reads as strongly as the rows under it.
    func sectionHeaderStyle() -> some View {
        font(.ui(MenuMetrics.headerSize, .bold))
            .foregroundStyle(Color(nsColor: .labelColor))
    }
}

/// A section header: bold, 12 points, in the primary label color.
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
    /// One section: 6 points of room above and below its rows, or `pad` for free text.
    func menuSection(pad: CGFloat = MenuMetrics.sectionPad) -> some View {
        frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, pad)
    }
}

/// The menu panel's content: the title, the first-run checklist while a step is open, next
/// launch, the accounts and one section of actions, in sections that system menus separate with
/// a line, on the system's own menu material. The panel is as tall as its content while that
/// fits within 75% of the visible height of the screen it opens on, and it neither scrolls nor
/// shows a scroll bar then. Taller content stops at 75% and scrolls inside. The cap is read again
/// when the panel's window moves to another screen, when the screens change and when the window
/// is shown.
struct PanelView: View {
    let screen: MenuScreen
    let refreshState: RefreshState
    /// True when `refreshState` is an older failure that one engine's click left in place.
    var refreshKept = false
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
                    .menuSection(pad: MenuMetrics.textSectionPad)
            }
            switch screen {
            case .accounts(let a):
                if let banner = a.banner {
                    MenuSeparator()
                    BannerView(
                        model: banner, palette: palette, copy: actions.copy,
                        review: { reviewHooks() }
                    )
                    .menuSection(pad: MenuMetrics.textSectionPad)
                }
                if let setup = a.setup {
                    MenuSeparator()
                    setupSection(setup)
                }
                if !a.expiring.isEmpty {
                    MenuSeparator()
                    ExpiringSection(lines: a.expiring, palette: palette).menuSection()
                }
                if let next = a.next {
                    MenuSeparator()
                    NextSection(model: next, palette: palette).menuSection()
                }
                if a.sections.isEmpty {
                    if !a.rows.isEmpty {
                        MenuSeparator()
                        VStack(alignment: .leading, spacing: MenuMetrics.accountGap) {
                            ForEach(a.rows) { row in
                                RowView(
                                    model: row, palette: palette, copy: actions.copy,
                                    stepsOpen: stepsOpen.contains(row.label), say: announce,
                                    manage: { openManage($0) })
                            }
                        }
                        .menuSection(pad: MenuMetrics.textSectionPad)
                    }
                } else {
                    ForEach(a.sections) { section in
                        MenuSeparator()
                        engineSection(section)
                    }
                }
            case .card(let card):
                MenuSeparator()
                CardView(model: card, palette: palette, copy: actions.copy)
                    .menuSection(pad: MenuMetrics.textSectionPad)
            case .setup(let setup, _):
                MenuSeparator()
                setupSection(setup)
            }
            MenuSeparator()
            commands.menuSection()
        }
        .padding(.horizontal, MenuMetrics.margin).padding(.top, MenuMetrics.sectionPad)
    }

    /// The first-run checklist as a section. Its header is a row, as Next launch's is, and its
    /// last line is free text or a command, so each edge takes the room of its kind.
    private func setupSection(_ model: SetupChecklist) -> some View {
        SetupChecklistView(model: model, palette: palette, copy: actions.copy)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, MenuMetrics.sectionPad).padding(.bottom, MenuMetrics.textSectionPad)
    }

    /// One engine's section: its header, with how old its readings are, then its rows. The header
    /// is a row and the last line is an account's text, so each edge takes the room of its kind.
    private func engineSection(_ section: EngineSectionModel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            EngineHeader(
                title: section.title, age: section.ageText, palette: palette,
                refresh: section.refreshesOnClick
                    ? { actions.refreshEngine(section.engine) } : nil,
                refreshState: refreshState)
            VStack(alignment: .leading, spacing: MenuMetrics.accountGap) {
                ForEach(section.rows) { row in
                    RowView(
                        model: row, palette: palette, copy: actions.copy,
                        stepsOpen: stepsOpen.contains(row.label), say: announce,
                        manage: { openManage($0) })
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, MenuMetrics.sectionPad).padding(.bottom, MenuMetrics.textSectionPad)
    }

    /// Opens Manage accounts, on one account or none, and closes the menu as it goes.
    private func openManage(_ label: String?) {
        actions.manage(label)
        closeMenu()
        actions.openManage()
    }

    /// Opens Manage accounts on the list of changed hooks, and closes the menu as it goes.
    private func reviewHooks() {
        actions.manage(nil)
        closeMenu()
        actions.reviewHooks()
    }

    /// Opens Manage accounts with its Add sheet, and closes the menu as it goes.
    private func addAccount() {
        actions.manage(nil)
        closeMenu()
        actions.addAccount()
    }

    private var updatedText: String? {
        if case .accounts(let a) = screen { return a.updatedText }
        return nil
    }

    /// The refresh state the title line shows: the tool's not-set-up failure is what the
    /// checklist's first step says, so it shows nothing while that step is open.
    private var shownRefresh: RefreshState {
        SetupChecklist.shownRefresh(refreshState, checklist: screen.checklist)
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
            switch shownRefresh {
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
            // A menu that is not on screen stays silent. A failure the checklist hides says the
            // checklist's title, so a refresh that began aloud does not end in silence.
            if menuIsShown(),
                let text = RefreshMotion.announcement(from: old, to: new, kept: refreshKept)
            {
                let hidden = SetupChecklist.shownRefresh(new, checklist: screen.checklist) != new
                announce(hidden ? SetupChecklist.title : text)
            }
        }
    }

    /// The one section of actions, as system menus end theirs, each with its shortcut.
    private var commands: some View {
        VStack(spacing: 0) {
            ActionRow(
                title: "Refresh now", shortcut: "\u{2318}R", palette: palette, key: "r",
                action: actions.refresh)
            ActionRow(
                title: "Add account\u{2026}", shortcut: "\u{2318}N", palette: palette, key: "n",
                action: { addAccount() })
            ActionRow(
                title: "Manage accounts\u{2026}", shortcut: "\u{2318},", palette: palette,
                key: ",", action: { openManage(nil) })
            ActionRow(
                title: "Quit agent-balancer", shortcut: "\u{2318}Q", palette: palette, key: "q",
                action: actions.quit)
        }
    }
}

/// A row like the system's footer rows, such as "Battery Settings...": 13 points in the label
/// color, 22 points tall, with the accent highlight under the pointer and its shortcut.
struct ActionRow: View {
    let title: String
    let shortcut: String
    let palette: Palette
    let key: KeyEquivalent
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(.ui(MenuMetrics.rowSize))
                Spacer(minLength: 0)
                Text(shortcut).font(.ui(MenuMetrics.rowSize))
                    .foregroundStyle(hovering ? palette.onAccentSoft : palette.text2)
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
        .keyboardShortcut(key, modifiers: .command)
        .onHover { hovering = $0 }
    }
}

/// The Next launch section as system menus lay out theirs: the header, then one row per pick with
/// the model and, right beside it, the word Account: and the account, on the background itself.
/// Every row, the no-room line too, takes the primary label color, as the header does. The model
/// and the word are never cut; a long account is cut at its end.
struct NextSection: View {
    let model: NextModel
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Next launch")
            ForEach(Array(model.rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 7) {
                    if !row.model.isEmpty {
                        Text(row.model).font(.ui(MenuMetrics.rowSize))
                            .foregroundStyle(palette.text1)
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    }
                    nextAccount(row)
                        .foregroundStyle(palette.text1).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .frame(height: MenuMetrics.row)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(row.spoken)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The word before the name in regular weight, then the name in semibold, as one text so a
    /// long name is cut at its end and nothing else.
    private func nextAccount(_ row: NextRow) -> Text {
        guard let account = row.account else {
            return Text(NextModel.noRoom).font(.ui(MenuMetrics.rowSize, .regular))
        }
        return Text("\(NextModel.accountPrefix) ").font(.ui(MenuMetrics.rowSize, .regular))
            + Text(account).font(.ui(MenuMetrics.rowSize, .semibold))
    }
}

/// An engine's section header: its name in the header look, and how old its readings are at the
/// trailing edge, in the title line's small secondary text. An engine read only on a click also
/// gets its own refresh button there, the one thing that reads it.
struct EngineHeader: View {
    let title: String
    let age: String?
    let palette: Palette
    var refresh: (() -> Void)? = nil
    var refreshState: RefreshState = .idle

    var body: some View {
        HStack(spacing: 8) {
            Text(title).sectionHeaderStyle().accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let age {
                Text(age).font(.ui(11)).foregroundStyle(palette.text2)
            }
            if let refresh {
                Button(action: refresh) {
                    RefreshSymbol(state: refreshState, color: palette.text2)
                }
                .buttonStyle(.plain).help("Refresh \(title)")
                .accessibilityLabel("Refresh \(title)")
            }
        }
        .frame(height: MenuMetrics.row)
    }
}

/// The Expiring soon section: the header, then one line per account in its own terms. A line
/// wraps rather than cut the time off a long label.
struct ExpiringSection: View {
    let lines: [String]
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: MenuBuilder.expiringTitle)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.ui(MenuMetrics.rowSize)).foregroundStyle(palette.text1)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: MenuMetrics.row, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BannerView: View {
    let model: BannerModel
    let palette: Palette
    let copy: (String) -> Void
    var review: () -> Void = {}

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
            if model.reviewsHooks {
                HStack {
                    ChromeButton(
                        title: "Review hooks", small: true, outlined: true, action: review)
                    Spacer(minLength: 0)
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
