import Core
import SwiftUI

/// The inside of the Manage accounts window: the account list on the left, the panel for the
/// selected account's kind on the right, and the bar with the last command at the bottom, on the
/// system's own window background. Where the panel groups settings it uses the system's grouped
/// form. The title bar belongs to the real window (and to the frame the render tool draws).
struct ManageContent: View {
    let rows: [ManageListRow]
    let selection: String?
    let panel: ManagePanel?
    let notice: String?
    let bar: ManageBar?
    let offReason: String?
    let canAdd: Bool
    var removeEnabled: Bool
    @Binding var endsDate: String
    let actions: ManageActions
    /// The "Show Fable meter" setting as the status file holds it.
    var showFable = false
    /// The first line of the error of the last attempt to change it.
    var fableError: String?
    /// Set when a current tool did not accept that attempt; its lines stand in for the error.
    var fableRejection: ToolRejection? = nil
    /// An out-of-date command line tool, said once beside the setting it turns off.
    var olderTool: ToolMismatch?
    /// True while the tool is too old for the Fable setting.
    var fableBlocked = false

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
            .frame(minHeight: 346)
            MenuSeparator()
            settingsStrip
            MenuSeparator()
            footer
        }
        .foregroundStyle(palette.text1)
    }

    private func offStrip(_ reason: String) -> some View {
        HStack(spacing: 8) {
            StatusMark(kind: .error, palette: palette)
            Text(reason).font(.ui(11.5)).foregroundStyle(palette.text1)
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
        let list = VStack(spacing: 2) {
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
                panel: panel, endsDate: $endsDate, actions: actions, removeEnabled: removeEnabled)
        } else {
            Text(notice ?? "Pick an account.").font(.ui(12)).foregroundStyle(palette.text2)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Settings

    /// The Fable meter setting. It follows the status file: a change runs the tool, and the
    /// toggle shows the file's value once that is read.
    private var settingsStrip: some View {
        Group {
            if let olderTool {
                // Beside the checkbox it turns off, so the window keeps its minimum height.
                HStack(alignment: .top, spacing: 16) {
                    fableToggle
                    ToolNotice(
                        model: MenuBuilder.toolNotice(olderTool), palette: palette,
                        copy: actions.copy)
                }
            } else if let fableRejection {
                // Beside the checkbox, as the notice is, so the window keeps its minimum height
                // while the bar shows the same lines.
                HStack(alignment: .top, spacing: 16) {
                    fableToggle
                    ToolRejectionLines(
                        rejection: fableRejection, palette: palette, copy: actions.copy)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    fableToggle
                    if let fableError {
                        Text(fableError).font(.ui(11)).foregroundStyle(palette.text1)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 20).help(fableError).accessibilityHidden(true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    /// The notice of an out-of-date command line tool, drawn the same here and in the menu: what
    /// to do beside the warning triangle, then the command with its Copy button, then both
    /// versions in small type when the tool named its own.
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

    /// What VoiceOver adds to the checkbox: the failure of the last change, which the line under
    /// it shows silently. Nothing while the notice or a rejection's lines show, since VoiceOver
    /// reads those itself.
    nonisolated static func fableHint(
        fableError: String?, olderTool: ToolMismatch?, rejection: ToolRejection? = nil
    ) -> String {
        guard olderTool == nil, rejection == nil, let fableError else { return "" }
        return "Could not change it. " + fableError
    }

    @ViewBuilder private var fableToggle: some View {
        let on = Binding(get: { showFable }, set: { actions.setShowFable($0) })
        let hint = Self.fableHint(
            fableError: fableError, olderTool: olderTool, rejection: fableRejection)
        if flat {
            // The render tool cannot draw the system checkbox, so it draws the same words and mark.
            HStack(spacing: 6) {
                Image(systemName: showFable ? "checkmark.square.fill" : "square")
                    .foregroundStyle(palette.text1)
                Text("Show Fable meter").font(.ui(12))
            }
        } else {
            Toggle("Show Fable meter", isOn: on).toggleStyle(.checkbox).font(.ui(12))
                .disabled(!canAdd || fableBlocked).accessibilityHint(hint)
        }
    }

    // MARK: Footer

    /// The bar read as one sentence: the command and its result or error text. A rejection's
    /// lines follow it and are read on their own.
    nonisolated static func barSpoken(_ bar: ManageBar?) -> String {
        guard let bar else { return "No change yet." }
        let cmd = bar.command.isEmpty ? "" : " " + bar.command + "."
        let said = bar.rejection == nil ? ": \(bar.text)" : "."
        return
            "Last change at \(ManageFooter.time(bar.at)).\(cmd) \(bar.ok ? "Done" : "Failed")\(said)"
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
                        Text("Last change, \(ManageFooter.time(bar.at)):").font(.ui(11))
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
                if let bar, !bar.ok, bar.rejection == nil, !bar.text.isEmpty {
                    Text(bar.text).font(.ui(11)).foregroundStyle(palette.text1)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.barSpoken(bar))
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
    static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = LocalTime.zone
        f.dateFormat = "h:mm a"
        return f.string(from: date)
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
                    Text(row.label).font(.ui(13, .semibold))
                    Text(row.subtitle).font(.ui(10.5))
                        .foregroundStyle(selected ? palette.onAccentSoft : palette.text2)
                }
                Spacer(minLength: 0)
                if row.isMain { SmallBadge(text: "main", main: true, selected: selected) }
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

/// The panel for one account: Sign-in, then Token or Folder and Shared settings, then Ends and
/// Remove. A `login` account has only its sign-in state and role.
struct ManagePanelView: View {
    let panel: ManagePanel
    @Binding var endsDate: String
    let actions: ManageActions
    let removeEnabled: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.flatMaterials) private var flat

    private var palette: Palette { Palette.of(scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
            if flat {
                VStack(alignment: .leading, spacing: 14) { sections }.padding(.horizontal, 16)
                Spacer(minLength: 0)
            } else {
                Form { sections }.formStyle(.grouped)
            }
        }
    }

    @ViewBuilder private var sections: some View {
        group("Sign-in") { signIn }
        problemBox
        expiringBox
        fiveHourBox
        if panel.kind == .token { group("Token") { token } }
        if panel.kind == .folder {
            group("Folder") { folder }
            group("Shared settings") { shared }
        }
        if panel.kind != .login {
            group("Ends") { ends }
            removeGroup
        }
    }

    /// The account's name, role and email.
    private var heading: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 7) {
                Text(panel.label).font(.ui(16, .semibold))
                SmallBadge(text: panel.roleBadge, main: panel.isMain)
            }
            HStack(spacing: 6) {
                if let email = panel.emailLine {
                    Text(email).font(.ui(12)).foregroundStyle(palette.text2)
                }
                if let tip = panel.emailTip { TipMark(text: tip, palette: palette) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4)
    }

    @ViewBuilder private var problemBox: some View {
        if let problem = panel.problem {
            let body = VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 6) {
                    StatusMark(kind: .error, palette: palette).padding(.top, 2)
                    Text(problem.title).font(.ui(11.5, .semibold)).foregroundStyle(palette.text1)
                }
                if !problem.text.isEmpty {
                    Text(problem.text).font(.ui(11.5)).foregroundStyle(palette.text1)
                        .fixedSize(horizontal: false, vertical: true)
                }
                StepsView(steps: problem.steps, palette: palette, copy: actions.copy)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if flat { body } else { Section { body } }
        }
    }

    /// The sign-in's end warning: its words under the mark of its level, and the steps with the
    /// command and its Copy button.
    @ViewBuilder private var expiringBox: some View {
        if let note = panel.expiring {
            let body = VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 6) {
                    if let kind = SignInNoteView.mark(for: note.level) {
                        StatusMark(kind: kind, palette: palette).padding(.top, 2)
                    }
                    Text(note.text).font(.ui(11.5)).foregroundStyle(palette.text1)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                if note.steps.command != nil {
                    StepsView(steps: note.steps, palette: palette, copy: actions.copy)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if flat { body } else { Section { body } }
        }
    }

    /// The advice to set no-limit for five hours: the sentence the CLI prints, and the command.
    @ViewBuilder private var fiveHourBox: some View {
        if let hint = panel.fiveHour {
            let body = VStack(alignment: .leading, spacing: 4) {
                Text(hint.text).font(.ui(11.5)).foregroundStyle(palette.text1)
                    .fixedSize(horizontal: false, vertical: true)
                CommandField(command: hint.command, fill: true, copy: actions.copy)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if flat { body } else { Section { body } }
        }
    }

    /// A titled group: a section of the system's grouped form, or in the render tool, which cannot
    /// draw the form, its title over its rows.
    @ViewBuilder private func group<Content: View>(
        _ title: String, @ViewBuilder _ content: () -> Content
    ) -> some View {
        if flat {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).sectionHeaderStyle()
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Section {
                content()
            } header: {
                Text(title).sectionHeaderStyle()
            }
        }
    }

    /// The state, then the button, or the command to run in Terminal on its own line so it is
    /// never cut short.
    private var signIn: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Circle().fill(panel.signedIn ? palette.good : palette.crit).frame(
                    width: 8, height: 8)
                Text(panel.signInText).font(.ui(13)).lineLimit(1)
                if let tip = panel.signInTip { TipMark(text: tip, palette: palette) }
                Spacer(minLength: 0)
                if let control = panel.signIn, control.mode == .run {
                    ChromeButton(
                        title: control.title, style: .primary, enabled: control.enabled,
                        action: actions.signIn)
                }
            }
            if let control = panel.signIn, control.mode == .showCommand {
                HStack(spacing: 8) {
                    Text("In Terminal:").font(.ui(11)).foregroundStyle(palette.text2)
                    CommandField(command: control.command, fill: true, copy: actions.copy)
                }
            }
            if let note = panel.signInNote {
                Text(note).font(.ui(11)).foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let command = panel.signInNoteCommand {
                CommandField(command: command, fill: true, copy: actions.copy)
            }
        }
    }

    private var token: some View {
        HStack(spacing: 6) {
            Text(panel.tokenExpires ?? "").font(.ui(13))
            if let tip = panel.tokenTip { TipMark(text: tip, palette: palette) }
        }
    }

    private var folder: some View {
        HStack(spacing: 8) {
            Text(panel.folderPath ?? "").font(.ui(11, mono: true)).foregroundStyle(palette.text1)
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let path = panel.folderPath {
                CopyChip(text: path, what: "folder path", copy: actions.copy)
            }
        }
    }

    private var shared: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Circle().fill(panel.sharedOK ? palette.good : palette.crit).frame(
                    width: 8, height: 8)
                Text(panel.sharedText ?? "").font(.ui(13))
                if let tip = panel.sharedTip { TipMark(text: tip, palette: palette) }
            }
            if let command = panel.linkCommand {
                CommandField(command: command, copy: actions.copy)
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
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ends")
    }

    /// The account's own date when it has one, else the date the "On" choice will use.
    private var shownDate: Binding<String> {
        Binding(get: { isoDate }, set: { endsDate = $0 })
    }

    private var isDate: Bool {
        if case .on = panel.ends { return true }
        return false
    }

    private var isoDate: String {
        if case .on(let date) = panel.ends { return date }
        return endsDate
    }

    @ViewBuilder private var removeGroup: some View {
        let body = VStack(alignment: .leading, spacing: 6) {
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
        if flat { body } else { Section { body } }
    }
}

/// The date of the "On" end choice. The real window uses the system date picker, which takes
/// today or later; the render tool draws the same text in a field because it cannot draw the
/// picker. The picker reports each date it passes through to `changed`, and `ended` once the
/// edit is over: it lost focus or went away. A date typed before today, such as a part year,
/// the picker raises to its minimum; `changed` then gets no date, and the field shows its date
/// again.
struct EndDateField: View {
    @Binding var iso: String
    let enabled: Bool
    let changed: (String) -> Void
    var ended: () -> Void = {}
    @FocusState private var editing: Bool
    /// Counts the raised dates refused, so the field draws its own date again.
    @State private var refused = 0
    @Environment(\.flatMaterials) private var flat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        if flat {
            let palette = Palette.of(scheme)
            FieldBox { Text(longText).foregroundStyle(palette.text2) }
        } else {
            let _ = refused
            let days = EndDateDays(timeZone: timeZone)
            DatePicker(
                "End date", selection: dateBinding(days), in: days.minimum(now: Date())...,
                displayedComponents: .date
            )
            .labelsHidden().datePickerStyle(.compact).disabled(!enabled)
            .accessibilityLabel("End date")
            .focused($editing)
            .onChange(of: editing) { _, now in if !now { ended() } }
            .onDisappear { ended() }
        }
    }

    private var longText: String {
        guard let parts = EndDateDays.parts(iso) else { return Display.safe(iso, limit: 32) }
        let months = DateFormatter()
        months.locale = Locale(identifier: "en_US_POSIX")
        let month = months.shortMonthSymbols[parts.month - 1]
        return "\(month) \(parts.day), \(parts.year)"
    }

    private func dateBinding(_ days: EndDateDays) -> Binding<Date> {
        Binding(
            get: { days.noon(iso) ?? days.noon(of: Date()) },
            set: {
                guard !days.isRaised($0, now: Date()) else {
                    refused += 1
                    changed("")
                    return
                }
                let text = days.iso($0)
                iso = text
                changed(text)
            })
    }
}

/// The end date field's days. The stored date is a Gregorian `YYYY-MM-DD`, so the field reads and
/// writes it in the Gregorian calendar in the picker's own time zone, whatever calendar the
/// picker shows; a day starts at the same moment in each. Its dates sit at noon, built from the
/// day's parts, so every day has one even where a clock change skips midnight. The picker's
/// earliest moment is the start of today, and the only date it lands on there by itself is one it
/// raised from before today; one typed or picked keeps its noon.
struct EndDateDays {
    let calendar: Calendar

    init(timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
    }

    /// The year, month and day of a `YYYY-MM-DD` text, or nil when it is not one.
    static func parts(_ iso: String) -> (year: Int, month: Int, day: Int)? {
        let pieces = iso.split(separator: "-", omittingEmptySubsequences: false)
        guard pieces.count == 3, pieces[0].count == 4, pieces[1].count == 2, pieces[2].count == 2,
            let year = Int(pieces[0]), let month = Int(pieces[1]), let day = Int(pieces[2]),
            (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        return (year, month, day)
    }

    /// Noon of the day `iso` names, or nil when it names no real day.
    func noon(_ iso: String) -> Date? {
        guard let parts = Self.parts(iso) else { return nil }
        let wanted = DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: 12)
        guard let date = calendar.date(from: wanted), self.iso(date) == iso else { return nil }
        return date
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

    /// The picker's earliest moment, the start of today.
    func minimum(now: Date) -> Date { calendar.startOfDay(for: now) }

    /// A date the picker raised to its minimum: the start of a day no later than today. A
    /// minimum left from before midnight counts too.
    func isRaised(_ date: Date, now: Date) -> Bool {
        date == calendar.startOfDay(for: date) && date <= minimum(now: now)
    }
}
