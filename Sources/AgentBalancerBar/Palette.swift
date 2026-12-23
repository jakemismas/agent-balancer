import AppKit
import Core
import SwiftUI

/// The colors the app adds to the system's own: the copper accent and the status marks. Text,
/// separators and backgrounds are the system's, so they follow the appearance and the material.
struct Palette {
    /// Copper where a mark or a bar draws on the system background: at least 3:1 on it.
    let accent: Color
    /// Copper under white text: the selected row and the primary button, at least 4.5:1.
    let accentFill: Color
    /// Text on the accent fill and its softer form, each at least 4.5:1 on it.
    let onAccent, onAccentSoft: Color
    /// The part of a usage bar the use has not filled.
    let track: Color
    /// The status marks: the warning and critical bars, the triangles and the status dots. The
    /// words beside a mark take the system's label colors, so no status rests on color alone.
    let warn, crit, good: Color
    /// The mark inside a warning triangle and a done step's check: white on a dark fill, the dark
    /// ink on a light one.
    let markInk: Color
    /// The ring around a selected row's status dot, at least 3:1 on the accent fill and the dot.
    let selectedRing: Color
    /// The badge fills and inks, drawn only when `BadgeStyle.current` is `.filled`.
    let badgeBg, badgeMainBg, badgeMainInk, endsBg: Color

    var text1: Color { .primary }
    var text2: Color { .secondary }
    var separator: Color { Color(nsColor: .separatorColor) }

    /// A system color, kept where it holds the mark's 3:1 on every measured surface.
    static func systemColor(_ color: NSColor) -> Color { Color(nsColor: color) }

    static func rgb(_ hex: UInt32, _ alpha: Double = 1) -> Color {
        Color(
            .sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }

    /// The bars and marks take a darker copper than the fill under white text, since the darkest
    /// measured light panel needs one to read at 3:1 against it and against the track.
    static let light = Palette(
        accent: rgb(0x944010), accentFill: rgb(0xA34E22), onAccent: rgb(0xFFFFFF),
        onAccentSoft: rgb(0xFFFFFF, 0.88), track: rgb(0x000000, 0.05), warn: rgb(0x785200),
        crit: rgb(0xA11A1A), good: rgb(0x0D6316), markInk: rgb(0xFFFFFF),
        selectedRing: rgb(0xFFFFFF, 0.9), badgeBg: rgb(0x000000, 0.06),
        badgeMainBg: rgb(0x944010, 0.14), badgeMainInk: rgb(0x5A2508),
        endsBg: rgb(0xFAB219, 0.14))

    /// The accent fill stays dark under its white text, and the bars and marks use a lighter
    /// copper on a darker track, since the lightest measured dark panel needs both to read at
    /// 3:1. A white ring would sit too close to the light status dots, so the selected row's ring
    /// is the dark mark color.
    static let dark = Palette(
        accent: rgb(0xF5A162), accentFill: rgb(0xA34E22), onAccent: rgb(0xFFFFFF),
        onAccentSoft: rgb(0xFFFFFF, 0.88), track: rgb(0x000000, 0.20), warn: rgb(0xFAB219),
        crit: rgb(0xFF9893), good: systemColor(.systemGreen), markInk: rgb(0x19191A),
        selectedRing: rgb(0x141415), badgeBg: rgb(0xFFFFFF, 0.08),
        badgeMainBg: rgb(0xA34E22, 0.30), badgeMainInk: rgb(0xFFDCBF),
        endsBg: rgb(0xFAB219, 0.06))

    static func of(_ scheme: ColorScheme) -> Palette { scheme == .dark ? dark : light }
}

/// How the MAIN, POOL and ends badges draw: as text alone, the way system menus label things,
/// or on a fill. One switch, so both can be pictured.
enum BadgeStyle {
    case textOnly, filled
    static let current: BadgeStyle = .textOnly
}

private struct FlatKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True in the render tool: system materials and controls are swapped for flat stand-ins.
    var flatMaterials: Bool {
        get { self[FlatKey.self] }
        set { self[FlatKey.self] = newValue }
    }
}

extension Font {
    /// The system font at a fixed size, or its monospaced form.
    static func ui(_ size: CGFloat, _ weight: NSFont.Weight = .regular, mono: Bool = false) -> Font
    {
        Font(
            mono
                ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
                : NSFont.systemFont(ofSize: size, weight: weight))
    }
}
