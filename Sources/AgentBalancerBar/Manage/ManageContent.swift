import Core
import SwiftUI

/// The room in Manage accounts. Its groups sit on the window background with no box around
/// them, so space alone sets one apart from the next: a group's last line sits about 34 points
/// above the next title, as the system's menus set the lines either side of a separator 16 to
/// 17 points from it, and a title sits about 22 points above its first row, the system's row.
enum ManageMetrics {
    /// Between one group and the next.
    static let groupGap: CGFloat = 18
    /// Under a group's title and between the rows of a group.
    static let rowGap: CGFloat = 6
    /// Between the accounts in the list.
    static let listRowGap: CGFloat = 4
    /// The detail pane's margin at each side and at the end of its groups.
    static let detailInset: CGFloat = 16
    /// Under the account's heading, the room before every other group.
    static let headingBottom: CGFloat = groupGap
    /// Above the setup. Its title row has room of its own above the text, so the title starts
    /// where an account heading's name would, 14 points down.
    static let setupTop: CGFloat = 10
    /// The column of a detail row's name, wide enough for "Weekly all models", and the gap
    /// after it, so every value of the panel starts at one x.
    static let nameColumn: CGFloat = 112
    static let nameGap: CGFloat = 10
    /// Every usage bar's width, so their ends line up, a gap before each percentage.
    static let barWidth: CGFloat = 140
}

/// The inside of the Manage accounts window: the account list on the left, the panel for the
/// selected account's kind on the right, and the bar with the last command at the bottom, all on
/// the system's own window background with no box or fill of the app's own. The title bar
/// belongs to the real window (and to the frame the render tool draws).
struct ManageContent: View {
    let rows: [ManageListRow]
    let selection: String?
    let panel: ManagePanel?
    let notice: String?
    /// The setup, alone in the detail pane while no account is registered.
    var setup: SetupChecklist? = nil
    let bar: ManageBar?
    let offReason: String?
    /// The moment the bar's day is judged against; the scenes fix it for their pictures.
    var now = Date()
    let canAdd: Bool
    var removeEnabled: Bool
    /// True when the menu's fix opened the window on the selected account.
    var revealSignIn = false
    @Binding var endsDate: String
    let actions: ManageActions

    @Environment(\.colorScheme) private var scheme
    @Environment(\.flatMaterials) private var flat

    private var palette: Palette { Palette.of(scheme) }

    var body: some View {
        VStack(spacing: 0) {
            if let offReason {
                offStrip(offReason)
                MenuSeparator()
            }
            HStack(alignment: .top, spacing: 0) {
                sidebar.frame(width: 196)
                Rectangle().fill(palette.separator).frame(width: 1)
                detail.frame(maxWidth: .infinity, alignment: .topLeading)
            }
            // The details scroll in the window, so their length never sets its size; the render
            // tool draws them whole.
            .frame(minHeight: flat ? 346 : 250, idealHeight: flat ? nil : 346)
            MenuSeparator()
            footer
        }
        .foregroundStyle(palette.text1)
    }

    private func offStrip(_ reason: String) -> some View {
        HStack(spacing: 8) {
            StatusMark(kind: .error, palette: palette)
            Text(reason).font(.ui(11.5)).foregroundStyle(palette.text1)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            listBody
            Spacer(minLength: 0)
            MenuSeparator()
            tools
        }
    }

    /// The add and remove buttons under the list.
    private var tools: some View {
        HStack(spacing: 0) {
            plusMinus("+", label: "Add account", enabled: canAdd, action: actions.openAdd)
            plusMinus(
                "\u{2212}", label: "Remove account", enabled: removeEnabled,
                action: actions.openRemove)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder private var listBody: some View {
        let list = VStack(spacing: ManageMetrics.listRowGap) {
            ForEach(rows) { row in
                AccountListRow(
                    row: row, selected: row.label == selection,
                    select: { actions.select(row.label) })
            }
        }
        .padding(8)
        if flat {
            list
        } else {
            ScrollView(.vertical) { list }
        }
    }

    private func plusMinus(
        _ glyph: String, label: String, enabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(glyph).font(.ui(16)).foregroundStyle(palette.text1)
                .frame(width: 32, height: 26)
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).accessibilityLabel(label).help(label)
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        if let panel {
            ManagePanelView(
                panel: panel, endsDate: $endsDate, actions: actions, removeEnabled: removeEnabled,
                revealSignIn: revealSignIn)
        } else if let setup {
            setupAlone(setup)
        } else {
            Text(notice ?? "Pick an account.").font(.ui(12)).foregroundStyle(palette.text2)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// With no account, the setup alone, then a notice of a status that could not be read.
    @ViewBuilder private func setupAlone(_ setup: SetupChecklist) -> some View {
        let pane = VStack(alignment: .leading, spacing: ManageMetrics.groupGap) {
            ManageSetupSection(model: setup, copy: actions.copy)
            if let notice {
                Text(notice).font(.ui(12)).foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, ManageMetrics.detailInset)
            }
        }
        .padding(.bottom, ManageMetrics.detailInset)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        if flat {
            pane
        } else {
            ScrollView(.vertical) { pane }
        }
    }

    // MARK: Tool notice

    /// The notice of an out-of-date command line tool, drawn the same in the menu and in App
    /// Settings: what to do beside the warning triangle, then the command with its Copy button,
    /// then both versions in small type when the tool named its own.
    struct ToolNotice: View {
        let model: BannerModel
        let palette: Palette
        let copy: (String) -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 8) {
                    StatusMark(kind: .warning, palette: palette).padding(.top, 2)
                    Text(model.text).font(.ui(11.5)).foregroundStyle(palette.text1)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let command = model.command {
                    // The Copy button sits on the command's line.
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(command).font(.ui(11, mono: true)).foregroundStyle(palette.text1)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if let detail = model.detail {
                                Text(detail).font(.ui(10.5)).foregroundStyle(palette.text2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                        CopyChip(text: command, what: "command", copy: copy, outlined: true)
                    }
                    .padding(.leading, 19)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Footer

    /// The bar read as one sentence: the command and its result or error text. A rejection's
    /// lines follow it and are read on their own.
    nonisolated static func barSpoken(_ bar: ManageBar?, now: Date = Date()) -> String {
        guard let bar else { return "No change yet." }
        let cmd = bar.command.isEmpty ? "" : " " + bar.command + "."
        let said = bar.rejection == nil ? ": \(bar.text)" : "."
        return
            "Last change at \(ManageFooter.time(bar.at, now: now)).\(cmd) \(bar.ok ? "Done" : "Failed")\(said)"
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 3) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    if let bar {
                        if bar.ok {
                            Text("\u{2713}").font(.ui(11, .bold)).foregroundStyle(palette.good)
                        } else {
                            StatusMark(kind: .error, palette: palette, spoken: false)
                        }
                        Text("Last change, \(ManageFooter.time(bar.at, now: now)):").font(.ui(11))
                            .foregroundStyle(palette.text2)
                        if !bar.command.isEmpty {
                            Text(bar.command).font(.ui(11, mono: true))
                                .foregroundStyle(palette.text1)
                                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Spacer(minLength: 0)
                        }
                    } else {
                        Text("No change yet.").font(.ui(11)).foregroundStyle(palette.text2)
                        Spacer(minLength: 0)
                    }
                }
                // Wrapped whole, so a stop text keeps every command it names.
                if let bar, !bar.ok || bar.showsAnswer, bar.rejection == nil, !bar.text.isEmpty {
                    Text(bar.text).font(.ui(11)).foregroundStyle(palette.text1)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.barSpoken(bar, now: now))
            // Outside the sentence above, so VoiceOver reaches its Copy button.
            if let bar, !bar.ok, let rejection = bar.rejection {
                ToolRejectionLines(rejection: rejection, palette: palette, copy: actions.copy)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .help(bar?.text ?? "")
    }
}

enum ManageFooter {
    /// The time alone for a change of today, else the day too, as "Last checked" does.
    static func time(_ date: Date, now: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = LocalTime.zone
        let pattern = calendar.isDate(date, inSameDayAs: now) ? "h:mm a" : "MMM d, h:mm a"
        return TimeFormat.string(date, pattern, in: LocalTime.zone)
    }
}

struct AccountListRow: View {
    let row: ManageListRow
    let selected: Bool
    let select: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette.of(scheme)
        Button(action: select) {
            HStack(spacing: 8) {
                Circle().fill(row.signedIn ? palette.good : palette.crit).frame(width: 8, height: 8)
                    .overlay(
                        Circle().stroke(selected ? palette.selectedRing : .clear, lineWidth: 1.5)
                            .padding(-1.5))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text(row.label).font(.ui(13, .semibold))
                        Spacer(minLength: 0)
                        if row.isMain { SmallBadge(text: "main", main: true, selected: selected) }
                    }
                    Text(row.subtitle).font(.ui(10.5))
                        .foregroundStyle(selected ? palette.onAccentSoft : palette.text2)
                }
            }
            .foregroundStyle(selected ? palette.onAccent : palette.text1)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: MenuMetrics.highlightRadius)
                    .fill(selected ? palette.accentFill : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The panel for one account: its heading with the usage page, then what the status says of the
/// account in five titled groups, Account, Usage, Sign-in, Warnings and Details, and Remove, in
/// one column that scrolls. VoiceOver reads each group's title as a header and each row as one
/// element, its name first; a row's ?, button or Copy follows it on its own.
struct ManagePanelView: View {
    let panel: ManagePanel
    @Binding var endsDate: String
    let actions: ManageActions
    let removeEnabled: Bool
    /// True when the menu's fix opened the window on this account: the column scrolls the
    /// Sign-in group to its top and VoiceOver moves to the group's title, once.
    var revealSignIn = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.flatMaterials) private var flat
    @AccessibilityFocusState private var signInFocused: Bool

    /// The Sign-in group's place in the column, which the reveal scrolls to.
    static let signInID = "sign-in"

    private var palette: Palette { Palette.of(scheme) }

    var body: some View {
        if flat {
            // The render tool draws a scroll view empty, so it draws the column whole.
            column
        } else {
            ScrollView(.vertical) { column }
                .modifier(
                    SignInReveal(active: revealSignIn) {
                        signInFocused = true
                        actions.revealedSignIn()
                    })
        }
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
            VStack(alignment: .leading, spacing: ManageMetrics.groupGap) { sections }
                .padding(.horizontal, ManageMetrics.detailInset)
                .padding(.bottom, ManageMetrics.detailInset)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var sections: some View {
        group("Account") { account }
        group("Usage") { usage }
        group("Sign-in", focused: $signInFocused) { signIn }.id(Self.signInID)
        group("Warnings") { warnings }
        group("Details") { details }
        if panel.kind != .login { removeGroup }
    }

    /// The account's name and role, with the usage page at the end of the line.
    private var heading: some View {
        HStack(spacing: 7) {
            Text(panel.label).font(.ui(16, .semibold))
            SmallBadge(text: panel.roleBadge, main: panel.isMain)
            Spacer(minLength: 8)
            UsagePageButton(label: panel.label, openPage: actions.openUsagePage)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, ManageMetrics.detailInset).padding(.top, 14)
        .padding(.bottom, ManageMetrics.headingBottom)
    }

    // MARK: Rows

    /// A row's name, in the column every row of the panel shares.
    private func rowName(_ name: String) -> some View {
        Text(name).font(.ui(12)).foregroundStyle(palette.text2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: ManageMetrics.nameColumn, alignment: .leading)
    }

    /// The room before a line that sits under a row's value.
    private var valueInset: CGFloat { ManageMetrics.nameColumn + ManageMetrics.nameGap }

    /// A row: its name and its value, read as one element, then whatever acts on it, such as
    /// its ?, read on its own.
    private func detailRow<Trailing: View>(
        _ row: DetailRow, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: ManageMetrics.nameGap) {
                rowName(row.name)
                Text(row.value).font(.ui(13)).foregroundStyle(palette.text1)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.spoken)
            trailing()
            Spacer(minLength: 0)
        }
    }

    private func detailRow(_ row: DetailRow) -> some View {
        detailRow(row) { EmptyView() }
    }

    // MARK: Account

    private var account: some View {
        VStack(alignment: .leading, spacing: ManageMetrics.rowGap) {
            detailRow(panel.account.label)
            detailRow(panel.account.kind)
            detailRow(panel.account.role) {
                if let control = panel.addMainRole {
                    ChromeButton(
                        title: "Add main role", small: true, enabled: control.enabled,
                        accessibility: "Add the main role to \(panel.label)", outlined: true,
                        action: actions.addMainRole
                    )
                    .help(ManageTips.addMainRole)
                    .accessibilityHint(ManageTips.addMainRole)
                    // The row keeps the height of a text row, so the group's rhythm holds.
                    .padding(.vertical, -2)
                }
            }
            if let command = panel.clearMainCommand { inTerminal(Self.clearMainLine, command) }
            if let command = panel.noGuardCommand {
                inTerminal(
                    panel.noGuardDetected ? Self.detectedGuardLine : Self.noGuardLine, command)
            }
            if let reserve = panel.reserve { detailRow(reserve) }
            detailRow(panel.account.email) {
                if let tip = panel.emailTip { TipMark(text: tip, palette: palette) }
            }
            detailRow(panel.account.plan) {
                if let enabled = panel.acceptPlan { acceptPlanButton(enabled: enabled) }
            }
        }
    }

    private func acceptPlanButton(enabled: Bool) -> some View {
        ChromeButton(
            title: ConfirmSheet.planButton, small: true, enabled: enabled,
            accessibility: "\(ConfirmSheet.planButton) for \(panel.label)", outlined: true,
            action: actions.openPlan
        )
        .fixedSize()
        .help(ManageTips.acceptPlan).accessibilityHint(ManageTips.acceptPlan)
        // The row keeps the height of a text row, so the group's rhythm holds.
        .padding(.vertical, -2)
    }

    /// The line over the Terminal command that takes a main account's role off.
    static let clearMainLine = "To remove the main role, run this in Terminal."

    /// The line under Add main role while the account is set as having no five-hour limit, since
    /// that setting takes a main account's guard off.
    static let noGuardLine =
        "While No 5-hour limit is on, the main role has no guard for 5-hour use the tool cannot read. To put the guard back, run this in Terminal."

    /// The line under Add main role while the tool has detected that the plan has no five-hour
    /// limit: the main role brings the guard back, which leaves the account out of picks.
    static let detectedGuardLine =
        "The readings show no 5-hour limit. With the main role it gets its 5-hour guard back and is left out of picks until a reading shows a 5-hour window. To keep it in picks without the guard, run this in Terminal."

    /// What only Terminal does to the Role row: a line under it and the command with Copy.
    private func inTerminal(_ line: String, _ command: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line).font(.ui(11)).foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
            CommandField(command: command, fill: true, copy: actions.copy)
        }
        .padding(.leading, valueInset)
    }

    // MARK: Usage

    /// Each window's bar, percentage and reset, every bar as wide as the next so their ends line
    /// up, then when the usage was last read.
    private var usage: some View {
        VStack(alignment: .leading, spacing: ManageMetrics.rowGap) {
            ForEach(panel.usage) { row in UsageRowView(row: row, palette: palette) }
            detailRow(panel.limited)
            detailRow(panel.inUse)
            detailRow(panel.lastChecked)
        }
        // A new reading shows at once here; the motion is the menu's.
        .environment(\.menuIsShown) { false }
    }

    // MARK: Sign-in

    @ViewBuilder private var problemBox: some View {
        if let problem = panel.problem {
            VStack(alignment: .leading, spacing: 4) {
                // The mark takes the first column so title, text and steps start at one x.
                HStack(alignment: .top, spacing: 8) {
                    StatusMark(kind: .error, palette: palette).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(problem.title).font(.ui(11.5, .semibold))
                            .foregroundStyle(palette.text1)
                        if !problem.text.isEmpty {
                            Text(problem.text).font(.ui(11.5)).foregroundStyle(palette.text1)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                StepsView(steps: problem.steps, palette: palette, copy: actions.copy)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The advice to set no-limit for five hours, under the setting's value: the sentence the CLI
    /// prints and the command to copy. Only a main account gets it, since the tool decides it for
    /// a pool account.
    @ViewBuilder private var fiveHourBox: some View {
        if let hint = panel.fiveHour {
            VStack(alignment: .leading, spacing: 4) {
                Text(hint.text)
                    .font(.ui(11.5)).foregroundStyle(palette.text1)
                    .fixedSize(horizontal: false, vertical: true)
                CommandField(command: hint.command, fill: true, copy: actions.copy)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, valueInset)
        }
    }

    /// A titled group: its title over its rows, on the window background like everything else.
    /// With `focused`, VoiceOver can be moved to the title.
    private func group<Content: View>(
        _ title: String, focused: AccessibilityFocusState<Bool>.Binding? = nil,
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: ManageMetrics.rowGap) {
            if let focused {
                Text(title).sectionHeaderStyle().accessibilityAddTraits(.isHeader)
                    .accessibilityFocused(focused)
            } else {
                Text(title).sectionHeaderStyle().accessibilityAddTraits(.isHeader)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Every warning the row carries, each its own row, or one row that says there is none.
    private var warnings: some View {
        VStack(alignment: .leading, spacing: ManageMetrics.rowGap) {
            ForEach(Array(panel.warnings.enumerated()), id: \.offset) { _, row in detailRow(row) }
        }
    }

    /// The state, its ? and the button, then the command to run in Terminal on its own line so
    /// it is never cut short; when the sign-in ends and how near that is; the command that signs
    /// in again; a folder's shared settings and sessions; and the problem the status names.
    private var signIn: some View {
        VStack(alignment: .leading, spacing: ManageMetrics.rowGap) {
            HStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: ManageMetrics.nameGap) {
                    rowName("State")
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(panel.signedIn ? palette.good : palette.crit).frame(
                            width: 8, height: 8)
                        // Wrapped whole, so a long state is never cut at the window's smallest width.
                        Text(panel.signInText).font(.ui(13))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(DetailRow(name: "State", value: panel.signInText).spoken)
                if let tip = panel.signInTip { TipMark(text: tip, palette: palette) }
                Spacer(minLength: 0)
                if let control = panel.signIn, control.mode == .run {
                    // Kept whole, so the room the row lacks comes from the state, which wraps.
                    ChromeButton(
                        title: control.title, style: .primary, enabled: control.enabled,
                        action: actions.signIn
                    )
                    .fixedSize()
                }
            }
            if let control = panel.signIn, control.mode == .showCommand {
                HStack(spacing: 8) {
                    Text("In Terminal:").font(.ui(11)).foregroundStyle(palette.text2)
                    CommandField(command: control.command, fill: true, copy: actions.copy)
                }
                .padding(.leading, valueInset)
            }
            if let note = panel.signInNote {
                Text(note).font(.ui(11)).foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, valueInset)
            }
            if let command = panel.signInNoteCommand {
                CommandField(command: command, fill: true, copy: actions.copy)
                    .padding(.leading, valueInset)
            }
            detailRow(panel.expires) {
                if panel.kind == .token, let tip = panel.tokenTip {
                    TipMark(text: tip, palette: palette)
                }
            }
            detailRow(panel.latestEnd)
            warningRow
            if let command = panel.fixCommand {
                HStack(spacing: ManageMetrics.nameGap) {
                    rowName("Fix").accessibilityHidden(true)
                    CommandField(command: command, fill: true, copy: actions.copy)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Fix")
            }
            if panel.kind == .folder { shared }
            if let sharing = panel.sharedSessions { sharedSessions(sharing) }
            problemBox
        }
    }

    /// The warning level in words beside the mark of its level, as the menu marks it.
    private var warningRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: ManageMetrics.nameGap) {
            rowName(panel.warning.name)
            HStack(spacing: 6) {
                if let level = panel.warningLevel, let kind = SignInNoteView.mark(for: level) {
                    StatusMark(kind: kind, palette: palette)
                }
                Text(panel.warning.value).font(.ui(13)).foregroundStyle(palette.text1)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(panel.warning.spoken)
    }

    /// Whether the folder's settings are shared, with its ?, and the command that shares them.
    private var shared: some View {
        VStack(alignment: .leading, spacing: ManageMetrics.rowGap) {
            HStack(spacing: 6) {
                HStack(spacing: ManageMetrics.nameGap) {
                    rowName("Shared settings")
                    HStack(spacing: 8) {
                        Circle().fill(panel.sharedOK ? palette.good : palette.crit).frame(
                            width: 8, height: 8)
                        Text(panel.sharedText ?? ManageBuilder.notKnown).font(.ui(13))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    DetailRow(
                        name: "Shared settings", value: panel.sharedText ?? ManageBuilder.notKnown
                    ).spoken)
                if let tip = panel.sharedTip { TipMark(text: tip, palette: palette) }
            }
            if let title = panel.linkButton {
                let tip = panel.sharedTip ?? ""
                ChromeButton(
                    title: title, small: true, enabled: panel.linkButtonEnabled,
                    accessibility: "\(title) for \(panel.label)", outlined: true,
                    action: { actions.openLink() }
                )
                .fixedSize()
                .help(tip).accessibilityHint(tip)
                .padding(.leading, valueInset)
            }
        }
    }

    /// Whether the folder shares its sessions, and the button that opens the sheet about it.
    private func sharedSessions(_ control: SharedSessionsControl) -> some View {
        detailRow(control.row) {
            if control.offersShare { sharingButton(on: true, enabled: control.enabled) }
            if control.offersStop { sharingButton(on: false, enabled: control.enabled) }
        }
    }

    private func sharingButton(on: Bool, enabled: Bool) -> some View {
        let title = ConfirmSheet.button(on: on)
        let tip = on ? ManageTips.shareSessions : ManageTips.stopSharing
        return ChromeButton(
            title: title, small: true, enabled: enabled,
            accessibility: "\(title) for \(panel.label)", outlined: true,
            action: { actions.openSharing(on) }
        )
        .fixedSize()
        .help(tip).accessibilityHint(tip)
        // The row keeps the height of a text row, so the group's rhythm holds.
        .padding(.vertical, -2)
    }

    // MARK: Details

    /// When the account ends, the five-hour setting with its advice, and a folder's path. A login
    /// account's end is only shown, since the window changes it for no login account.
    private var details: some View {
        VStack(alignment: .leading, spacing: ManageMetrics.rowGap) {
            if panel.kind != .login {
                // The choices carry the name for VoiceOver, so the column's word stays silent.
                HStack(alignment: .firstTextBaseline, spacing: ManageMetrics.nameGap) {
                    rowName("Ends").accessibilityHidden(true)
                    ends
                }
            } else {
                detailRow(panel.endsText)
            }
            detailRow(panel.noLimit)
            fiveHourBox
            if panel.kind == .folder { folder }
        }
    }

    private var folder: some View {
        HStack(spacing: 8) {
            HStack(spacing: ManageMetrics.nameGap) {
                rowName("Folder")
                Text(panel.folderPath ?? ManageBuilder.notKnown).font(.ui(11, mono: true))
                    .foregroundStyle(palette.text1)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                DetailRow(name: "Folder", value: panel.folderPath ?? ManageBuilder.notKnown).spoken)
            if let path = panel.folderPath {
                CopyChip(text: path, what: "folder path", copy: actions.copy)
            }
        }
    }

    private var ends: some View {
        VStack(alignment: .leading, spacing: 0) {
            RadioRow(
                title: "Never", on: panel.ends == .never, enabled: panel.canChangeEnds,
                action: { actions.changeEnds(.never) })
            RadioRow(
                title: "Soon, date unknown", on: panel.ends == .soon, enabled: panel.canChangeEnds,
                action: { actions.changeEnds(.soon) }
            ) {
                TipMark(text: panel.endingSoonTip, palette: palette)
            }
            RadioRow(
                title: "On", on: isDate, enabled: panel.canChangeEnds,
                action: { actions.changeEnds(.on(isoDate)) }
            ) {
                TipMark(text: panel.endsOnTip, palette: palette)
                EndDateField(
                    iso: shownDate, enabled: panel.canChangeEnds, changed: actions.stepEndDate,
                    ended: actions.finishEndDate)
            }
            if let note = panel.endDateNote {
                Text(note).font(.ui(11)).foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 24)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ends")
    }

    /// The account's own date when it has one, else the date the "On" choice will use.
    private var shownDate: Binding<String> {
        Binding(get: { isoDate }, set: { _ in })
    }

    private var isDate: Bool {
        if case .on = panel.ends { return true }
        return false
    }

    private var isoDate: String {
        if case .on(let date) = panel.ends { return date }
        return endsDate
    }

    private var removeGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Spacer(minLength: 0)
                ChromeButton(
                    title: "Remove account\u{2026}", style: .danger, enabled: removeEnabled,
                    action: actions.openRemove)
            }
            if let command = panel.remove?.terminalCommand {
                HStack(spacing: 8) {
                    Text("In Terminal:").font(.ui(11)).foregroundStyle(palette.text2)
                    CommandField(command: command, copy: actions.copy)
                }
            }
        }
    }
}

/// Scrolls the panel's Sign-in group to the top of the column it wraps, or as near as the column
/// scrolls, each time `active` turns on, then calls `revealed`.
struct SignInReveal: ViewModifier {
    let active: Bool
    let revealed: () -> Void

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.task(id: active) {
                guard active else { return }
                proxy.scrollTo(ManagePanelView.signInID, anchor: .top)
                revealed()
            }
        }
    }
}

/// One usage window in an account's details: the name beside the bar and its percentage, as the
/// menu draws them, or beside the words for no reading, with the reset under the bar. VoiceOver
/// reads it as one element.
struct UsageRowView: View {
    let row: UsageRow
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: ManageMetrics.nameGap) {
                Text(row.name).font(.ui(12)).foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: ManageMetrics.nameColumn, alignment: .leading)
                if let meter = row.meter {
                    HStack(spacing: MenuMetrics.valueGap) {
                        MeterBar(model: meter, palette: palette)
                            .frame(width: ManageMetrics.barWidth)
                        MeterValue(model: meter, palette: palette)
                    }
                } else {
                    Text(row.value).font(.ui(13)).foregroundStyle(palette.text2)
                }
                Spacer(minLength: 0)
            }
            if let reset = row.reset {
                Text(reset).font(.ui(11)).foregroundStyle(palette.text2)
                    .padding(.leading, ManageMetrics.nameColumn + ManageMetrics.nameGap)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
    }
}

/// The setup in the detail pane: the menu's own view, so its words, its Copy button and what
/// VoiceOver reads are the menu's, as one titled group on the window background at the pane's
/// margins.
struct ManageSetupSection: View {
    let model: SetupChecklist
    let copy: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SetupChecklistView(model: model, palette: Palette.of(scheme), copy: copy)
            .padding(.horizontal, ManageMetrics.detailInset)
            .padding(.top, ManageMetrics.setupTop)
    }
}

/// The account heading's way to claude.ai's usage page: an outlined button and the ? that says
/// whose usage it shows. The page is one address for every account, so the browser shows the
/// account signed in to it there, whichever heading asked.
struct UsagePageButton: View {
    static let title = "Open usage page"
    static let tip = "Opens claude.ai's usage page for the account signed in to your browser."

    let label: String
    let openPage: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 6) {
            ChromeButton(
                title: Self.title, small: true, outlined: true, action: { openPage(label) }
            )
            .accessibilityHint(Self.tip)
            TipMark(text: Self.tip, palette: Palette.of(scheme))
        }
        .fixedSize()
    }
}

/// The date of the "On" end choice. The real window uses the system's date field with arrows,
/// which opens no calendar; the render tool draws the same text in a field because it cannot draw
/// the field. The field reports each date it passes through to `changed`, and `ended` once the
/// edit is over: it lost focus or went away. It has no earliest day, so a date typed in field
/// order can pass through a day before today; the view model saves only a day that is today or
/// later.
struct EndDateField: View {
    @Binding var iso: String
    let enabled: Bool
    let changed: (String) -> Void
    var ended: () -> Void = {}
    @Environment(\.flatMaterials) private var flat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        if flat {
            let palette = Palette.of(scheme)
            FieldBox { Text(longText).foregroundStyle(palette.text2) }
        } else {
            let days = EndDateDays(timeZone: timeZone)
            EndDatePicker(
                date: days.noon(iso) ?? days.noon(of: Date()), enabled: enabled,
                stepped: step(days), ended: ended
            )
            .accessibilityLabel("End date")
            .onDisappear { ended() }
        }
    }

    private func step(_ days: EndDateDays) -> (Date?) -> Void {
        { date in
            // A date with a part left empty is no date: the view model drops the edit.
            guard let date else {
                changed("")
                return
            }
            let text = days.iso(date)
            iso = text
            changed(text)
        }
    }

    private var longText: String {
        guard let parts = EndDateDays.parts(iso) else { return Display.safe(iso, limit: 32) }
        let months = DateFormatter()
        months.locale = Locale(identifier: "en_US_POSIX")
        let month = months.shortMonthSymbols[parts.month - 1]
        return "\(month) \(parts.day), \(parts.year)"
    }
}

/// The system's date field with arrows and no calendar, which SwiftUI's picker cannot give: each
/// of its styles with a text field opens one. Zone, calendar and locale come from the
/// environment and are set only when they differ, and the date only for another day, because a
/// date set while someone types drops the digits still open.
struct EndDatePicker: NSViewRepresentable {
    let date: Date
    let enabled: Bool
    let stepped: (Date?) -> Void
    let ended: () -> Void

    func makeNSView(context: Context) -> EndDateNSPicker {
        let picker = EndDateNSPicker()
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = .yearMonthDay
        picker.presentsCalendarOverlay = false
        picker.setAccessibilityLabel("End date")
        picker.target = picker
        picker.action = #selector(EndDateNSPicker.stepped(_:))
        apply(to: picker, context: context)
        picker.dateValue = date
        return picker
    }

    func updateNSView(_ picker: EndDateNSPicker, context: Context) {
        apply(to: picker, context: context)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: EndDateNSPicker, context: Context)
        -> CGSize?
    {
        nsView.fittingSize
    }

    private func apply(to picker: EndDateNSPicker, context: Context) {
        let environment = context.environment
        picker.onStep = stepped
        picker.onEnd = ended
        // Turning the field off while it has focus hands on the digits still open, which the
        // view model must hear before the stored date replaces them.
        if picker.isEnabled != enabled { picker.isEnabled = enabled }
        // Compared with what was set last, not with what the field reports back, which differs
        // in small ways and would be set again on every draw, dropping the digits still open.
        if picker.zone != environment.timeZone {
            picker.zone = environment.timeZone
            picker.timeZone = environment.timeZone
        }
        if picker.shownCalendar != environment.calendar {
            picker.shownCalendar = environment.calendar
            picker.calendar = environment.calendar
        }
        if picker.shownLocale != environment.locale {
            picker.shownLocale = environment.locale
            picker.locale = environment.locale
        }
        let days = EndDateDays(timeZone: environment.timeZone)
        if days.iso(picker.dateValue) != days.iso(date) { picker.dateValue = date }
    }
}

/// The date field's view. It reports a step to its owner and the end of the edit from
/// `resignFirstResponder`, after AppKit has handed on the digits still open. A step is nil while
/// a part of the date is empty, because the field would fill the part back in from its own date.
final class EndDateNSPicker: NSDatePicker {
    var onStep: (Date?) -> Void = { _ in }
    var onEnd: () -> Void = {}
    var zone: TimeZone?
    var shownCalendar: Calendar?
    var shownLocale: Locale?
    private var parts = EmptiedParts()

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { parts = EmptiedParts() }
        return became
    }

    override func mouseDown(with event: NSEvent) {
        parts.clicked()
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let days = EndDateDays(timeZone: zone ?? .current)
        parts.key(event, shown: days.dayParts(dateValue), locale: shownLocale ?? .current)
        super.keyDown(with: event)
    }

    /// A step of the arrows or a part completed. A step with no focus takes the focus first, so
    /// every way of ending the edit reaches the end that saves it.
    @objc func stepped(_ sender: Any?) {
        if isEnabled, let window, window.firstResponder !== self {
            window.makeFirstResponder(self)
        }
        onStep(parts.hasEmpty ? nil : dateValue)
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            // The hand-on above may have reported the date the field filled in; an empty part
            // takes that back.
            if parts.hasEmpty { onStep(nil) }
            parts = EmptiedParts()
            onEnd()
        }
        return resigned
    }
}

/// Which parts of the field hold no digit, read from the keys that reach it: the field hands on
/// nothing for an emptied part and fills it back in from its own date when focus leaves, so only
/// the keys tell. Delete drops one digit, a digit typed or an arrow step fills the part, and Tab,
/// the separator and the side arrows move to the next part or the one before. A click on the
/// field leaves the open part unknown, so keys that follow are not counted until focus comes
/// back.
struct EmptiedParts {
    private enum Part { case year, month, day }

    /// The digits open in each part, in field order, or nil for the digits the field shows.
    private var open: [Int?] = [nil, nil, nil]
    private var active: Int? = 0

    var hasEmpty: Bool { open.contains { $0 == 0 } }

    mutating func clicked() { active = nil }

    mutating func key(_ event: NSEvent, shown: (year: Int, month: Int, day: Int), locale: Locale) {
        let order = Self.order(locale)
        let padded = Self.padded(locale)
        switch event.keyCode {
        case 48:
            move(event.modifierFlags.contains(.shift) ? -1 : 1)
        case 123: move(-1)
        case 124: move(1)
        case 125, 126:
            if let active { open[active] = nil }
        case 51:
            guard let active else { return }
            let width = Self.width(order[active], shown: shown, padded: padded)
            open[active] = max((open[active] ?? width) - 1, 0)
        default:
            let text = event.characters ?? ""
            if text.contains(where: { "/-.".contains($0) }) {
                move(1)
            } else if text.contains(where: \.isASCII) && text.allSatisfy(\.isNumber) {
                guard let active else {
                    // The part that takes the digit is unknown, so no part counts as empty.
                    open = [nil, nil, nil]
                    return
                }
                let cap = order[active] == .year ? 4 : 2
                let held = open[active] ?? 0
                open[active] = held == 0 || held >= cap ? 1 : held + 1
            }
        }
    }

    private mutating func move(_ step: Int) {
        guard let active else { return }
        self.active = min(max(active + step, 0), 2)
    }

    private static func width(_ part: Part, shown: (year: Int, month: Int, day: Int), padded: Bool)
        -> Int
    {
        switch part {
        case .year: return 4
        case .month: return padded || shown.month >= 10 ? 2 : 1
        case .day: return padded || shown.day >= 10 ? 2 : 1
        }
    }

    /// The order of the parts in the field, from the locale's own year, month and day format.
    private static func order(_ locale: Locale) -> [Part] {
        let pattern =
            DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: locale) ?? ""
        let found = pattern.compactMap { letter -> Part? in
            switch letter {
            case "y", "u": return .year
            case "M", "L": return .month
            case "d": return .day
            default: return nil
            }
        }
        var order: [Part] = []
        for part in found where !order.contains(part) { order.append(part) }
        return order.count == 3 ? order : [.month, .day, .year]
    }

    /// True when the locale writes the month and the day with two digits.
    private static func padded(_ locale: Locale) -> Bool {
        let pattern =
            DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: locale) ?? ""
        return pattern.contains("MM") || pattern.contains("dd")
    }
}

/// The end date field's days. The stored date is a Gregorian `YYYY-MM-DD`, so the field reads and
/// writes it in the Gregorian calendar in the picker's own time zone, whatever calendar the
/// picker shows; a day starts at the same moment in each. Its dates sit at noon, built from the
/// day's parts, so every day has one even where a clock change skips midnight.
struct EndDateDays {
    let calendar: Calendar

    init(timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
    }

    /// The year, month and day of a `YYYY-MM-DD` text, or nil when it is not one.
    static func parts(_ iso: String) -> (year: Int, month: Int, day: Int)? {
        CalendarDay.parts(iso)
    }

    /// Noon of the day `iso` names, or nil when it names no real day.
    func noon(_ iso: String) -> Date? {
        guard let parts = Self.parts(iso) else { return nil }
        let wanted = DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: 12)
        guard let date = calendar.date(from: wanted), self.iso(date) == iso else { return nil }
        return date
    }

    /// The year, month and day of `date` in this calendar.
    func dayParts(_ date: Date) -> (year: Int, month: Int, day: Int) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    func noon(of moment: Date) -> Date {
        var parts = calendar.dateComponents([.year, .month, .day], from: moment)
        parts.hour = 12
        return calendar.date(from: parts) ?? moment
    }

    func iso(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

}
