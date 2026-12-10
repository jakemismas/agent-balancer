import Core
import SwiftUI

enum BadgeRole { case main, pool, ends }

/// MAIN, POOL and the ends-soon mark. As text alone they read the way system menus label things:
/// secondary text, with a copper mark before MAIN and a warning triangle before an end that is
/// near. On a fill they take the palette's badge fills.
private struct Badge: View {
    let text: String
    let role: BadgeRole
    let palette: Palette
    /// The text's opacity; the mark before it keeps full strength.
    var textOpacity = 1.0
    /// False while the end is not at its warning level.
    var warns = true

    private var ink: Color {
        switch (role, BadgeStyle.current) {
        case (.main, .filled): palette.badgeMainInk
        case (.ends, _): palette.text2
        default: palette.text2
        }
    }

    private var fill: Color {
        switch role {
        case .main: palette.badgeMainBg
        case .pool: palette.badgeBg
        case .ends: palette.endsBg
        }
    }

    var body: some View {
        let filled = BadgeStyle.current == .filled
        HStack(spacing: 3) {
            if role == .ends && warns {
                StatusMark(kind: .warning, palette: palette)
            } else if role == .main && !filled {
                Circle().fill(palette.accent).frame(width: 6, height: 6)
            }
            Text(text.uppercased()).font(.ui(10, .semibold)).tracking(0.2).opacity(textOpacity)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, filled ? 6 : 0).padding(.vertical, filled ? 1 : 0)
        .background(RoundedRectangle(cornerRadius: 5).fill(filled ? fill : .clear))
    }
}

/// A status mark in the system's convention: a filled triangle for a warning, a filled octagon
/// for a limit that is near or reached, or an error. VoiceOver reads its meaning, not its shape,
/// unless the words beside it already say it.
struct StatusMark: View {
    enum Kind: CaseIterable {
        case warning, nearLimit, limitReached, error

        var symbol: String {
            switch self {
            case .warning: "exclamationmark.triangle.fill"
            case .nearLimit, .limitReached, .error: "exclamationmark.octagon.fill"
            }
        }

        var spoken: String {
            switch self {
            case .warning: "warning"
            case .nearLimit: "near limit"
            case .limitReached: "limit reached"
            case .error: "error"
            }
        }
    }

    let kind: Kind
    let palette: Palette
    /// False where the words beside the mark already say what it means.
    var spoken = true

    var body: some View {
        Image(systemName: kind.symbol).resizable().scaledToFit()
            .symbolRenderingMode(.palette)
            .foregroundStyle(palette.triangleMark, kind == .warning ? palette.warn : palette.crit)
            .frame(width: 11, height: 11)
            .accessibilityLabel(kind.spoken)
            .accessibilityHidden(!spoken)
    }
}

struct RowView: View {
    let model: RowModel
    let palette: Palette
    let copy: (String) -> Void
    let manage: ((String) -> Void)?
    @State private var showSteps: Bool
    private let stepsOpen: Bool

    init(
        model: RowModel, palette: Palette, copy: @escaping (String) -> Void,
        stepsOpen: Bool = false,
        manage: ((String) -> Void)? = nil
    ) {
        self.model = model
        self.palette = palette
        self.copy = copy
        self.manage = manage
        self.stepsOpen = stepsOpen
        _showSteps = State(initialValue: stepsOpen)
    }

    /// The dim of a stale row's text. Its bars, dots, triangles and main badge stay out of it, so
    /// each keeps its 3:1 or 4.5:1.
    private var dim: Double { model.dimmed ? 0.65 : 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(model.label).font(.ui(13, .semibold))
                    .foregroundStyle(palette.text1).opacity(dim)
                Badge(
                    text: model.roleBadge, role: model.isMain ? .main : .pool, palette: palette,
                    textOpacity: model.isMain ? 1 : dim)
                if let end = model.endBadge {
                    Badge(
                        text: end, role: .ends, palette: palette, textOpacity: dim,
                        warns: model.endWarns)
                }
                if let email = model.email {
                    Text(email).font(.ui(11)).foregroundStyle(palette.text2)
                        .lineLimit(1).truncationMode(.tail).padding(.leading, 2).opacity(dim)
                }
                Spacer(minLength: 0)
                if let inUse = model.inUseText {
                    HStack(spacing: 5) {
                        Circle().fill(palette.good).frame(width: 7, height: 7)
                        Text(inUse).font(.ui(11)).foregroundStyle(palette.text2).opacity(dim)
                    }
                    .fixedSize()
                }
            }
            bodyView
            ForEach(Array(model.notes.enumerated()), id: \.offset) { _, note in
                // A status note's mark sits in the margin, so its words line up with the others.
                HStack(alignment: .top, spacing: 4) {
                    if let kind = Self.mark(for: note) {
                        StatusMark(kind: kind, palette: palette, spoken: note.style != .limit)
                    }
                    Text(note.text).font(.ui(10.5)).foregroundStyle(palette.text2).opacity(dim)
                }
                .padding(.top, 3).padding(.leading, note.style == .info ? 72 : 57)
            }
            if let signIn = model.signIn {
                SignInNoteView(
                    model: signIn, label: model.label, palette: palette, copy: copy, dim: dim,
                    stepsOpen: stepsOpen)
            }
            if let hint = model.fiveHourHint {
                HStack(spacing: 8) {
                    Text(hint.rowText).font(.ui(10.5)).foregroundStyle(palette.text2)
                        .lineLimit(1).truncationMode(.tail).opacity(dim)
                    Spacer(minLength: 0)
                    CopyChip(text: hint.command, what: "command", copy: copy, outlined: true)
                }
                .padding(.top, 3).padding(.leading, 72)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    /// A status note's mark: the triangle for a warning, the octagon for a reached limit, whose
    /// own words say so.
    static func mark(for note: RowNote) -> StatusMark.Kind? {
        switch note.style {
        case .info: nil
        case .warning: .warning
        case .limit: .limitReached
        }
    }

    @ViewBuilder private var bodyView: some View {
        switch model.body {
        case .meters(let m):
            if let five = m.fiveHour {
                MeterLine(model: five, palette: palette, textOpacity: dim).padding(.top, 4)
            }
            MeterLine(model: m.all, palette: palette, textOpacity: dim).padding(.top, 4)
            if let f = m.fable {
                MeterLine(
                    model: f, palette: palette, help: MenuTips.fableMeter, textOpacity: dim
                )
                .padding(.top, 4)
            }
            if let reset = m.resetText {
                Text(reset).font(.ui(10.5)).foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4).padding(.leading, 72).opacity(dim)
                    .accessibilityHidden(true)
            }
        case .note(let text):
            Text(text).font(.ui(11)).foregroundStyle(palette.text2).padding(.top, 4).opacity(dim)
        case .error(let e):
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 8) {
                    StatusMark(kind: .error, palette: palette).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(e.title).font(.ui(11.5, .semibold))
                            .foregroundStyle(palette.text1).opacity(dim)
                        if !e.text.isEmpty {
                            Text(e.text).font(.ui(11.5)).foregroundStyle(palette.text1)
                                .fixedSize(horizontal: false, vertical: true).opacity(dim)
                        }
                    }
                    Spacer(minLength: 0)
                    ChromeButton(
                        title: StepsButton.title(open: showSteps), small: true,
                        accessibility: StepsButton.spoken(open: showSteps, label: model.label),
                        outlined: true, action: { showSteps.toggle() }
                    )
                    .fixedSize()
                }
                if showSteps {
                    StepsView(steps: e.steps, palette: palette, copy: copy)
                    if e.manageable, let manage {
                        ChromeButton(
                            title: "Open Manage accounts", small: true, outlined: true,
                            action: { manage(model.label) }
                        )
                        .padding(.leading, 19)
                    }
                }
            }
            .padding(.top, 4)
        }
    }
}

struct StepsView: View {
    let steps: StepsModel
    let palette: Palette
    let copy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(steps.steps.enumerated()), id: \.offset) { i, step in
                Text("\(i + 1). \(step)").font(.ui(11)).foregroundStyle(palette.text1)
            }
            if let command = steps.command {
                HStack(spacing: 8) {
                    Text(command).font(.ui(11, mono: true))
                        .foregroundStyle(palette.text1).textSelection(.enabled)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    CopyChip(text: command, what: "command", copy: copy, outlined: true)
                }
            }
        }
        .padding(.leading, 19)
    }
}

/// The words of a row's Show steps button. VoiceOver also hears the account's label, since every
/// row's button looks the same.
enum StepsButton {
    static func title(open: Bool) -> String { open ? "Hide steps" : "Show steps" }

    static func spoken(open: Bool, label: String) -> String { "\(title(open: open)) for \(label)" }
}

struct MeterLine: View {
    let model: MeterModel
    let palette: Palette
    var help: String?
    /// The opacity of the name and the value; the bar keeps full strength.
    var textOpacity = 1.0

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                Text(model.name).font(.ui(11)).foregroundStyle(palette.text2)
                    .opacity(textOpacity).accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            .frame(width: 64, alignment: .leading)
            // The bar speaks the name, the reset and the value, so the texts beside it stay silent.
            MeterBar(model: model, palette: palette).accessibilityHint(help ?? "")
            HStack(spacing: 4) {
                if let kind = toneMark {
                    StatusMark(kind: kind, palette: palette)
                }
                Text(model.valueText).font(.ui(11)).monospacedDigit()
                    .foregroundStyle(isEstimate ? palette.text2 : palette.text1)
                    .lineLimit(1).help(help ?? "").opacity(textOpacity)
                    .accessibilityHidden(true)
            }
            .frame(width: 124, alignment: .trailing)
        }
    }

    /// The warning triangle or the limit's octagon beside the value, so a bar's tone never rests
    /// on hue.
    private var toneMark: StatusMark.Kind? { Self.mark(for: model) }

    /// A critical bar is near its limit below 100 percent and has reached it at 100, by the
    /// percent the row shows, which is rounded to a tenth.
    static func mark(for model: MeterModel) -> StatusMark.Kind? {
        switch model.tone {
        case .normal: return nil
        case .warn: return .warning
        case .crit:
            guard case .solid(let used) = model.kind, (used * 1000).rounded() >= 1000 else {
                return .nearLimit
            }
            return .limitReached
        }
    }

    private var isEstimate: Bool {
        if case .estimate = model.kind { return true }
        return false
    }
}

/// A row's sign-in warning: no mark for a notice, the warning triangle for a warning and the
/// error octagon for an error, with the steps and the command to copy behind "Show steps".
struct SignInNoteView: View {
    let model: SignInNoteModel
    /// The row's account, which the Show steps button names to VoiceOver.
    let label: String
    let palette: Palette
    let copy: (String) -> Void
    var dim = 1.0
    @State private var showSteps: Bool

    init(
        model: SignInNoteModel, label: String, palette: Palette,
        copy: @escaping (String) -> Void, dim: Double = 1, stepsOpen: Bool = false
    ) {
        self.model = model
        self.label = label
        self.palette = palette
        self.copy = copy
        self.dim = dim
        _showSteps = State(initialValue: stepsOpen)
    }

    /// The mark of each level; a notice has none.
    static func mark(for level: SignInShown) -> StatusMark.Kind? {
        switch level {
        case .notice: nil
        case .warning: .warning
        case .error: .error
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                // The mark and the words read as one line, so the level is spoken once.
                HStack(alignment: .top, spacing: 4) {
                    if let kind = Self.mark(for: model.level) {
                        StatusMark(kind: kind, palette: palette)
                    }
                    Text(model.text).font(.ui(10.5)).foregroundStyle(palette.text2).opacity(dim)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                if model.steps.command != nil {
                    ChromeButton(
                        title: StepsButton.title(open: showSteps), small: true,
                        accessibility: StepsButton.spoken(open: showSteps, label: label),
                        outlined: true, action: { showSteps.toggle() }
                    )
                    .fixedSize()
                }
            }
            .padding(.leading, model.level == .notice ? 72 : 57)
            if showSteps, model.steps.command != nil {
                StepsView(steps: model.steps, palette: palette, copy: copy).padding(.leading, 53)
            }
        }
        .padding(.top, 3)
    }
}
