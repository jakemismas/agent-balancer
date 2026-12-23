import Core
import SwiftUI

/// The Add sheet: the form, and after the account is added the steps still to do.
struct AddSheetContent: View {
    @Binding var draft: AddDraft
    /// Why the form cannot go; it keeps the Add button off.
    let problem: String?
    let steps: [AddStep]
    let busy: Bool
    let tokenMode: SignInMode
    let actions: AddSheetActions
    /// The line under the form, from the view model's `addNote`.
    var note: AddNote? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.flatMaterials) private var flat

    private var palette: Palette { Palette.of(scheme) }
    private var added: Bool { draft.stage == .added }
    private var isToken: Bool { draft.kind == Kind.token }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(text: "Add an account")
            form
            if !steps.isEmpty { stepList }
            if let note, note.isError {
                HStack(alignment: .top, spacing: 6) {
                    StatusMark(kind: .error, palette: palette).padding(.top, 2)
                    Text(note.text).font(.ui(11.5)).foregroundStyle(palette.text1)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 8)
            } else if let note {
                Text(note.text).font(.ui(11)).foregroundStyle(palette.text2).padding(.top, 6)
            }
            buttons
        }
        .sheetRoom(palette)
    }

    private var form: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
            GridRow {
                formLabel("Label")
                field("Label", text: $draft.label)
            }
            GridRow {
                formLabel("Email")
                field("Email", text: $draft.email)
            }
            GridRow {
                formLabel("Kind")
                HStack(spacing: 14) {
                    RadioRow(
                        title: "Token", on: isToken, enabled: !added && !busy,
                        action: { draft.kind = Kind.token })
                    RadioRow(
                        title: "Folder", on: !isToken, enabled: !added && !busy,
                        action: { draft.kind = Kind.folder }
                    ) {
                        TipMark(text: ManageTips.addFolder, palette: palette)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Kind")
            }
            GridRow {
                formLabel("Ends")
                HStack(spacing: 14) {
                    RadioRow(
                        title: "Never", on: draft.end == .never, enabled: !added && !busy,
                        action: { draft.end = .never })
                    RadioRow(
                        title: "Soon", on: draft.end == .soon, enabled: !added && !busy,
                        action: { draft.end = .soon })
                    RadioRow(
                        title: "On a date", on: isDate, enabled: !added && !busy,
                        action: { draft.end = .on(draft.endDate) })
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Ends")
            }
            if isDate {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    EndDateField(iso: $draft.endDate, enabled: !added && !busy) { _ in }
                }
            }
        }
    }

    private var isDate: Bool {
        if case .on = draft.end { return true }
        return false
    }

    private func formLabel(_ text: String) -> some View {
        Text(text).font(.ui(12)).foregroundStyle(palette.text2)
            .frame(width: 44, alignment: .trailing)
    }

    @ViewBuilder private func field(_ name: String, text: Binding<String>) -> some View {
        if flat {
            // Drawn off as the live field is once the account is added or while a command runs.
            FieldBox {
                Text(text.wrappedValue.isEmpty ? " " : text.wrappedValue)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(added || busy ? palette.text2 : palette.text1)
            }
        } else {
            TextField(name, text: text).textFieldStyle(.roundedBorder).disabled(added || busy)
                .autocorrectionDisabled()
                .accessibilityLabel(name)
        }
    }

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(steps) { step in
                HStack(alignment: .top, spacing: 7) {
                    StepMarker(number: step.id, done: step.state == .done)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(step.title).font(.ui(12))
                        if let command = step.command {
                            Text(command).font(.ui(11, mono: true)).foregroundStyle(palette.text2)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        if let note = step.note {
                            Text(note).font(.ui(11)).foregroundStyle(palette.text2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    if let title = step.actionTitle {
                        ChromeButton(
                            title: title, small: true, enabled: step.actionEnabled,
                            action: { actions.runStep(step) })
                    } else if let command = step.command, step.state == .todo {
                        CopyChip(text: command, what: "command", copy: actions.copy)
                    }
                }
            }
        }
        .padding(.top, 9).padding(.top, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(palette.separator).frame(height: 1) }
        .padding(.top, 10)
    }

    /// The button signs in only in the `run` mode; otherwise it adds the account and shows the command.
    static func submitTitle(token: Bool, mode: SignInMode) -> String {
        guard token else { return "Create folder" }
        return mode == .run ? "Sign in and add\u{2026}" : "Add account"
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            // Closing while a command runs would let its result open the sheet again.
            ChromeButton(title: added ? "Close" : "Cancel", enabled: !busy, action: actions.close)
            ChromeButton(
                title: Self.submitTitle(token: isToken, mode: tokenMode), style: .primary,
                enabled: !added && !busy && problem == nil, action: actions.submit)
            if isToken {
                TipMark(
                    text: tokenMode == .run ? ManageTips.addTokenRun : ManageTips.addTokenCommand,
                    palette: palette)
            }
        }
        .padding(.top, 12)
    }
}

struct AddSheetActions {
    var copy: (String) -> Void = { _ in }
    var close: () -> Void = {}
    var submit: () -> Void = {}
    var runStep: (AddStep) -> Void = { _ in }
}

struct StepMarker: View {
    let number: Int
    let done: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette.of(scheme)
        ZStack {
            Circle().fill(done ? palette.good : .clear)
            Circle().stroke(done ? Color.clear : palette.text2, lineWidth: 1)
            if done {
                Text("\u{2713}").font(.ui(10, .bold)).foregroundStyle(palette.markInk)
            } else {
                Text("\(number)").font(.ui(10)).foregroundStyle(palette.text2)
            }
        }
        .frame(width: 16, height: 16).padding(.top, 1)
        .accessibilityElement()
        .accessibilityLabel(done ? "Step \(number), done" : "Step \(number)")
    }
}

/// The Remove sheet: names what stays, asks for the label typed back.
struct RemoveSheetContent: View {
    @Binding var draft: RemoveDraft
    let canConfirm: Bool
    var busy = false
    let actions: RemoveSheetActions

    @Environment(\.colorScheme) private var scheme
    @Environment(\.flatMaterials) private var flat

    private var palette: Palette { Palette.of(scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(text: "Remove \"\(draft.label)\"?")
            Text(draft.text).font(.ui(12)).foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
            HStack(spacing: 8) {
                Text("Type the label to confirm").font(.ui(12)).foregroundStyle(palette.text2)
                if flat {
                    FieldBox { Text(draft.typed).frame(maxWidth: .infinity, alignment: .leading) }
                } else {
                    TextField("Label", text: $draft.typed).textFieldStyle(.roundedBorder)
                        .disabled(busy)
                        .autocorrectionDisabled()
                        .accessibilityLabel("Type the label to confirm")
                }
            }
            WorkingLine(busy: busy, palette: palette)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                // Cancel while `remove` runs would hide a remove that still finishes.
                ChromeButton(title: "Cancel", enabled: !busy, action: actions.cancel)
                ChromeButton(
                    title: "Remove", style: .danger, enabled: canConfirm && !busy,
                    action: actions.confirm)
            }
        }
        .sheetRoom(palette)
    }
}

struct RemoveSheetActions {
    var cancel: () -> Void = {}
    var confirm: () -> Void = {}
}

/// A sheet that asks one question: a title, what a yes lets happen, a line over a list, the list
/// (the live sessions to close first, or what a tool will do) and one button for yes.
struct ConfirmSheetContent: View {
    /// The list is as tall as it needs up to this, then it scrolls, so the sheet stays inside the
    /// window.
    static let listHeight: CGFloat = 150

    let sheet: ConfirmSheet
    /// False while management is off.
    let canConfirm: Bool
    var busy = false
    var cancel: () -> Void = {}
    var confirm: () -> Void = {}

    @Environment(\.colorScheme) private var scheme
    @Environment(\.flatMaterials) private var flat

    private var palette: Palette { Palette.of(scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(text: sheet.title)
            Text(sheet.text).font(.ui(12)).fixedSize(horizontal: false, vertical: true)
            if let listTitle = sheet.listTitle {
                Text(listTitle).font(.ui(12)).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                if !sheet.list.isEmpty { items.padding(.top, 5).padding(.leading, 10) }
            }
            WorkingLine(busy: busy, palette: palette)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                // Cancel while the command runs would hide a change that still finishes.
                ChromeButton(title: "Cancel", enabled: !busy, action: cancel)
                ChromeButton(
                    title: sheet.button, style: .primary, enabled: canConfirm && !busy,
                    action: confirm)
            }
        }
        .sheetRoom(palette)
    }

    @ViewBuilder private var items: some View {
        let list = VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(sheet.list.enumerated()), id: \.offset) { _, session in
                Text(session).font(.ui(12)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The render tool draws a scroll view empty, so it draws the list whole.
        if flat {
            list
        } else {
            ScrollView(.vertical) { list }.frame(maxHeight: Self.listHeight)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// What a sheet says above its buttons while its command runs, which can wait for other commands to
/// end. The room between the text and the buttons is this line's, so the sheet never jumps.
private struct WorkingLine: View {
    let busy: Bool
    let text: String
    let palette: Palette

    init(busy: Bool, palette: Palette) {
        self.busy = busy
        text = busy ? "Working. This can take up to two minutes." : " "
        self.palette = palette
    }

    var body: some View {
        Text(text).font(.ui(11)).foregroundStyle(palette.text2).padding(.vertical, 6)
            .accessibilityHidden(!busy)
    }
}

/// A sheet's first line: the app's icon and what the sheet is about, whole.
private struct SheetTitle: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            TileIcon().frame(width: 22, height: 22)
            Text(text).font(.ui(13, .semibold)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.bottom, 9)
    }
}

extension View {
    /// The room, width and text color every sheet of the window has.
    fileprivate func sheetRoom(_ palette: Palette) -> some View {
        padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
            .frame(width: 418)
            .foregroundStyle(palette.text1)
    }
}
