import Core
import SwiftUI

/// A thin meter. A solid meter fills to the value; the estimate meter shows the free part as a
/// plain track and the part that may be used as a dashed span.
struct MeterBar: View {
    let model: MeterModel
    let palette: Palette

    /// Every fill is one flat color.
    private var fill: Color {
        switch model.tone {
        case .normal: palette.accent
        case .warn: palette.warn
        case .crit: palette.crit
        }
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            switch model.kind {
            case .solid(let fraction):
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(palette.track)
                    RoundedRectangle(cornerRadius: 3).fill(fill)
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
        .frame(height: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.accessibilityLabel)
        .accessibilityValue(model.accessibilityValue)
    }
}

/// The small question mark that explains a label. Hovering shows its sentences as the system's
/// help tag; a click, or Space while it has keyboard focus, shows them in a small popover.
struct TipMark: View {
    let text: String
    let palette: Palette
    @State private var shown = false

    var body: some View {
        TipButton(text: text, palette: palette, shown: $shown)
            .popover(isPresented: $shown) { TipPopover(text: text) }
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
                .foregroundStyle(palette.text2)
                .frame(width: 14, height: 14)
                .overlay(Circle().stroke(palette.text2, lineWidth: 1))
                .contentShape(Circle())
                .contentShape(.focusEffect, Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled(false)
        .help(text)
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
