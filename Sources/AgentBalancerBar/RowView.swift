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
            .foregroundStyle(palette.markInk, kind == .warning ? palette.warn : palette.crit)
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
    let say: (String) -> Void
    @State private var showSteps: Bool
    /// Each new count sharpens the row from a brief blur.
    @State private var revealCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.menuIsShown) private var menuIsShown
    private let stepsOpen: Bool

    init(
        model: RowModel, palette: Palette, copy: @escaping (String) -> Void,
        stepsOpen: Bool = false, say: @escaping (String) -> Void = { _ in },
        manage: ((String) -> Void)? = nil
    ) {
        self.model = model
        self.palette = palette
        self.copy = copy
        self.say = say
        self.manage = manage
        self.stepsOpen = stepsOpen
        _showSteps = State(initialValue: stepsOpen)
    }

    /// The problem text as drawn: the command name keeps its hyphen but never breaks a line there.
    /// The command a person copies is a separate string, so it keeps the real hyphen.
    static func problemText(_ text: String) -> String {
        text.replacingOccurrences(of: "agent-balancer", with: "agent\u{2011}balancer")
    }

    /// The dim of a stale row's text. Its bars, dots, triangles and main badge stay out of it, so
    /// each keeps its 3:1 or 4.5:1. The dim stays light enough for the text to hold 3:1 too.
    private var dim: Double { model.dimmed ? 0.88 : 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(model.label).font(.ui(13, .semibold))
                    .foregroundStyle(palette.text1).opacity(dim)
                // Another engine's row has no role, so it shows no badge.
                if !model.roleBadge.isEmpty {
                    Badge(
                        text: model.roleBadge, role: model.isMain ? .main : .pool,
                        palette: palette, textOpacity: model.isMain ? 1 : dim)
                }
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
                    stepsOpen: stepsOpen, say: say)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Inside the row's one element, so VoiceOver keeps its place while the row sharpens.
        .changeReveal(trigger: revealCount)
        .onChange(of: RowValues.of(model)) { old, new in
            if Self.reveals(from: old, to: new, reduceMotion: reduceMotion, shown: menuIsShown()) {
                revealCount += 1
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// A refresh reveals the row when it changed one of the row's values while the menu is on
    /// screen and Reduce Motion is off. A row that appears or goes has nothing to compare.
    static func reveals(
        from old: RowValues?, to new: RowValues?, reduceMotion: Bool, shown: Bool
    ) -> Bool {
        let change = RowChange.between(old, new)
        let style = ChangeMotion.style(
            changed: change.changed, reduceMotion: reduceMotion, shown: shown)
        return style == .reveal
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

    /// The words in the five-hour meter's place. While the tool advises the no-limit setting,
    /// the line's help tag says since when no window was seen and where to set it. The command
    /// and its button stay in Manage accounts, where the text beside them explains them.
    private func fiveHourNote(_ note: String, help: String? = nil) -> some View {
        HStack(spacing: 8) {
            Text(note).font(.ui(11)).foregroundStyle(palette.text2).opacity(dim)
            Spacer(minLength: 0)
        }
        .help(help ?? model.fiveHourHint?.rowHelp ?? "")
    }

    @ViewBuilder private var bodyView: some View {
        switch model.body {
        case .meters(let m):
            VStack(alignment: .leading, spacing: MenuMetrics.meterGap) {
                if let note = m.noFiveHour { fiveHourNote(note, help: m.noFiveHourHelp) }
                ForEach(m.ordered, id: \.name) { meter in
                    MeterLine(
                        model: meter, palette: palette,
                        help: meter.name == WindowName.fableTitle ? MenuTips.fableMeter : nil,
                        textOpacity: dim)
                }
            }
            .padding(.top, MenuMetrics.nameToMeters)
            if let reset = m.resetText {
                ResetLine(
                    reset: reset, palette: palette, textOpacity: dim, moments: m.resetMoments
                )
                .padding(.top, MenuMetrics.resetGap).padding(.leading, MenuMetrics.resetInset)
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
                            Text(Self.problemText(e.text)).font(.ui(11.5))
                                .foregroundStyle(palette.text1)
                                .fixedSize(horizontal: false, vertical: true).opacity(dim)
                        }
                    }
                    Spacer(minLength: 0)
                    ChromeButton(
                        title: StepsButton.title(open: showSteps), small: true,
                        accessibility: StepsButton.spoken(open: showSteps, label: model.label),
                        outlined: true,
                        action: {
                            let open = !showSteps
                            showSteps = open
                            say(StepsButton.said(open: open, label: model.label, steps: e.steps))
                        }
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

    /// What VoiceOver is told once the button is pressed: the steps are not read out by
    /// themselves, so it hears that they are there, or gone.
    static func said(open: Bool, label: String, steps: StepsModel) -> String {
        guard open else { return "Steps hidden for \(label)" }
        let count = steps.steps.count
        return "\(count) \(count == 1 ? "step" : "steps") shown for \(label)"
    }
}

struct MeterLine: View {
    let model: MeterModel
    let palette: Palette
    var help: String?
    /// The opacity of the name and the value; the bar keeps full strength.
    var textOpacity = 1.0

    /// The name, then the bar, which takes the room left, then the value right-aligned in the
    /// fixed percentage column, so every bar ends one gap before that column.
    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(model.name).font(.ui(11)).foregroundStyle(palette.text2)
                    .opacity(textOpacity).accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            .frame(width: MenuMetrics.nameColumn, alignment: .leading)
            .padding(.trailing, MenuMetrics.nameGap)
            // The bar speaks the name, the reset and the value, so the texts beside it stay silent.
            MeterBar(model: model, palette: palette).accessibilityHint(help ?? "")
            MeterValue(model: model, palette: palette, help: help, textOpacity: textOpacity)
                .frame(width: MenuMetrics.valueColumn, alignment: .trailing)
                .padding(.leading, MenuMetrics.valueGap)
        }
    }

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
}

/// A meter's value at its own width, with the warning triangle or the limit's octagon before it,
/// so a bar's tone never rests on hue. While the menu is on screen new words roll in, or with
/// Reduce Motion the old words fade out where they stood as the new ones fade in.
struct MeterValue: View {
    let model: MeterModel
    let palette: Palette
    var help: String?
    var textOpacity = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.menuIsShown) private var menuIsShown
    /// The meter each of two layers of words draws. A roll changes the front layer's words; a
    /// cross-fade puts the new words in the other layer and swaps them, so no words move.
    @State private var layers: [MeterModel]
    @State private var front = 0

    init(model: MeterModel, palette: Palette, help: String? = nil, textOpacity: Double = 1) {
        self.model = model
        self.palette = palette
        self.help = help
        self.textOpacity = textOpacity
        _layers = State(initialValue: [model, model])
    }

    var body: some View {
        HStack(spacing: 4) {
            if let kind = MeterLine.mark(for: model) {
                StatusMark(kind: kind, palette: palette)
            }
            // Both layers keep the column's trailing edge, so neither one's words shift.
            ZStack(alignment: .trailing) {
                if front == 0 {
                    layer(layers[0])
                } else {
                    layer(layers[1])
                }
            }
        }
        .onChange(of: model) { old, new in show(new, after: old) }
    }

    private func layer(_ meter: MeterModel) -> some View {
        MeterWords(model: meter, palette: palette, help: help, textOpacity: textOpacity)
            .transition(.opacity.animation(ChangeMotion.crossFade))
    }

    /// Draws new words in the front layer, where they roll or change at once, or with Reduce
    /// Motion in the other layer, which fades in over the front as it fades out. The swap
    /// carries no animation of its own, so the mark before the words never slides.
    private func show(_ new: MeterModel, after old: MeterModel) {
        let changed =
            new.valueText != old.valueText
            || MeterWords.isEstimate(new) != MeterWords.isEstimate(old)
        let style = ChangeMotion.style(
            changed: changed, reduceMotion: reduceMotion, shown: menuIsShown())
        guard style == .crossFade else {
            layers[front] = new
            return
        }
        let back = 1 - front
        layers[back] = new
        front = back
    }
}

/// A meter's words, silent since the bar speaks them. They roll when they change on screen.
struct MeterWords: View {
    let model: MeterModel
    let palette: Palette
    var help: String?
    var textOpacity = 1.0

    var body: some View {
        Text(model.valueText).font(.ui(11)).monospacedDigit()
            .foregroundStyle(Self.isEstimate(model) ? palette.text2 : palette.text1)
            .lineLimit(1)
            .valueRoll(model.valueText, value: ChangeMotion.rollValue(model.kind))
            .help(help ?? "").opacity(textOpacity)
            .accessibilityHidden(true)
    }

    /// An estimate's words take the secondary color.
    static func isEstimate(_ model: MeterModel) -> Bool {
        if case .estimate = model.kind { return true }
        return false
    }
}

/// The reset line under a row's meters, silent since each bar speaks its reset. Its words roll
/// when a refresh changes them.
struct ResetLine: View {
    let reset: String
    let palette: Palette
    var textOpacity = 1.0
    /// The instants the line names; its words roll only when these change.
    var moments: [Date?] = []

    /// What the words roll on: the instants, or the words when none are given.
    var rollKey: AnyHashable { moments.isEmpty ? AnyHashable(reset) : AnyHashable(moments) }

    var body: some View {
        Text(reset).font(.ui(10.5)).foregroundStyle(palette.text2)
            .fixedSize(horizontal: false, vertical: true)
            .valueRoll(reset, key: rollKey)
            .opacity(textOpacity)
            .accessibilityHidden(true)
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
    let say: (String) -> Void
    @State private var showSteps: Bool

    init(
        model: SignInNoteModel, label: String, palette: Palette,
        copy: @escaping (String) -> Void, dim: Double = 1, stepsOpen: Bool = false,
        say: @escaping (String) -> Void = { _ in }
    ) {
        self.model = model
        self.label = label
        self.palette = palette
        self.copy = copy
        self.say = say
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
                        outlined: true,
                        action: {
                            let open = !showSteps
                            showSteps = open
                            say(StepsButton.said(open: open, label: label, steps: model.steps))
                        }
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
