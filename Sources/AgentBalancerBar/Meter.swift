import Core
import SwiftUI

/// A thin meter. A solid meter fills to the value; the estimate meter shows the free part as a
/// plain track and the part that may be used as a dashed span. While the menu is on screen a new
/// value slides the fill to its length, or with Reduce Motion fades from the old fill to the new
/// one in place.
struct MeterBar: View {
    let model: MeterModel
    let palette: Palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.menuIsShown) private var menuIsShown
    /// The meter each of two layers draws. A slide changes the front layer's meter; a cross-fade
    /// puts the new meter in the other layer and swaps them, so the bar's element never changes.
    @State private var layers: [MeterModel]
    @State private var front = 0

    init(model: MeterModel, palette: Palette) {
        self.model = model
        self.palette = palette
        _layers = State(initialValue: [model, model])
    }

    /// Every fill is one flat color.
    private func fill(_ tone: MeterTone) -> Color {
        switch tone {
        case .normal: palette.accent
        case .warn: palette.warn
        case .crit: palette.crit
        }
    }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                if front == 0 {
                    layer(layers[0], width: g.size.width)
                } else {
                    layer(layers[1], width: g.size.width)
                }
            }
            .compositingGroup()
        }
        .frame(height: 6)
        .onChange(of: model) { old, new in show(new, after: old) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.accessibilityLabel)
        .accessibilityValue(model.accessibilityValue)
    }

    /// One layer. The two layers of a cross-fade add up, so the bar never thins midway.
    private func layer(_ meter: MeterModel, width: CGFloat) -> some View {
        drawing(meter, width: width).compositingGroup().blendMode(.plusLighter)
            .transition(.opacity)
    }

    /// A meter's track and fill at a width, as a bar at rest draws them.
    @ViewBuilder func drawing(_ meter: MeterModel, width w: CGFloat) -> some View {
        switch meter.kind {
        case .solid(let fraction):
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(palette.track)
                RoundedRectangle(cornerRadius: 3).fill(fill(meter.tone))
                    .frame(width: w * min(1, max(0, fraction)))
            }
        case .estimate(let free, let possible):
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).strokeBorder(palette.track, lineWidth: 1)
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 3,
                        topTrailingRadius: 3
                    )
                    .fill(palette.track).frame(width: w * min(1, max(0, free)))
                }
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(
                        palette.text2, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])
                    )
                    .frame(width: w * min(1, max(0, possible)), height: 8)
            }
        }
    }

    /// Draws a new meter: a slide, or with Reduce Motion a cross-fade, when its fill changed
    /// while the menu is on screen, and at once otherwise.
    private func show(_ new: MeterModel, after old: MeterModel) {
        let changed = new.kind != old.kind || new.tone != old.tone
        let style = ChangeMotion.style(
            changed: changed, reduceMotion: reduceMotion, shown: menuIsShown())
        switch style {
        case .still:
            layers[front] = new
        case .reveal:
            withAnimation(ChangeMotion.bar) { layers[front] = new }
        case .crossFade:
            let back = 1 - front
            layers[back] = new
            withAnimation(ChangeMotion.crossFade) { front = back }
        }
    }
}

/// The small question mark that explains a label. Hovering shows its sentences as the system's
/// help tag; a click, or Space while it has keyboard focus, shows them in a small popover.
struct TipMark: View {
    let text: String
    let palette: Palette
    @State private var shown = false
    @State private var escape = TipEscape()

    var body: some View {
        TipButton(text: text, palette: palette, shown: $shown)
            .popover(isPresented: $shown) { TipPopover(text: text) }
            .onChange(of: shown) { _, now in
                if now { escape.start { shown = false } } else { escape.stop() }
            }
            .onDisappear { escape.stop() }
    }
}

/// Escape closes a tip's popover while it shows. The popover does not take key status, so the
/// key goes to the window under it; the app's own key monitor sees it there.
@MainActor
final class TipEscape {
    private var monitor: Any?

    var isWatching: Bool { monitor != nil }

    func start(
        from opener: NSWindow? = NSApp?.keyWindow, close: @escaping @MainActor () -> Void
    ) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard Self.closes(event, in: event.window, openedFrom: opener) else { return event }
            MainActor.assumeIsolated { close() }
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// A plain Escape typed in the popover's own window closes the popover and goes no further;
    /// every other key goes on.
    nonisolated static func closes(
        _ event: NSEvent, in window: NSWindow? = nil, openedFrom opener: NSWindow? = nil
    ) -> Bool {
        // Command, Option and Control make another shortcut; Shift and Caps Lock do not.
        guard event.type == .keyDown, event.keyCode == 53,
            event.modifierFlags.isDisjoint(with: [.command, .option, .control])
        else { return false }
        // The window's own Escape stays with it, but a sheet and its window share one popover.
        // With no key window at the opening, any window's Escape closes the popover.
        guard let opener else { return true }
        guard let window else { return false }
        // The monitor runs on the main thread; the window properties are main-actor only.
        return MainActor.assumeIsolated {
            window === opener || window.sheetParent === opener || opener.sheetParent === window
                || window.parent === opener
        }
    }
}

/// The question mark itself: a button whose whole circle takes the click and the hover, with the
/// sentences as its help tag and its VoiceOver hint.
struct TipButton: View {
    let text: String
    let palette: Palette
    @Binding var shown: Bool

    var body: some View {
        Button {
            shown.toggle()
        } label: {
            Text("?")
                .font(.ui(9, .bold))
                .foregroundStyle(palette.text1)
                .frame(width: 14, height: 14)
                .overlay(Circle().stroke(palette.text1, lineWidth: 1))
                .contentShape(Circle())
                .contentShape(.focusEffect, Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled(false)
        .help(text)
        .takesFirstClick(help: text) { shown.toggle() }
        .accessibilityLabel("More info")
        .accessibilityHint(text)
    }
}

/// The popover's text, wrapped in a narrow column so a two-sentence tip reads at a glance.
struct TipPopover: View {
    static let width: CGFloat = 240
    static let padding: CGFloat = 12
    let text: String

    var body: some View {
        Text(text)
            .font(.ui(12))
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: Self.width, alignment: .leading)
            .padding(Self.padding)
    }
}
