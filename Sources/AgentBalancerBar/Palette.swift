import AppKit
import Core
import SwiftUI

/// The token colors of design/render.html plus the glass tints, for light and dark: graphite
/// where the app marks a state or a control, with color left to the aurora and the status colors.
struct Palette {
    let text1, text2, text3, sep, hover, accent, track, estimate, warn, warnInk, crit, good: Color
    let badgeBg, badgeMainBg, badgeMainInk, nextBg, panelBorder, cardBg, endsBg, errBg: Color
    let barStart, barEnd, nextBgEnd: Color
    /// Tokens rather than inline white, so the contrast test sees each text on the accent.
    let onAccent, onAccentSoft, onAccentBadge: Color
    /// The edge of each accent fill, since on a dark surface the fill alone reads under 3:1.
    let accentRing: Color
    /// The mark inside a warning triangle and a done step's circle: white on a dark fill, the
    /// dark ink on a light one.
    let triangleMark: Color
    /// The tint over the aurora across both surfaces, light enough that at least 70 percent of
    /// the aurora shows between and around the blocks.
    let surfaceTint: Color
    /// The tint of each kind of block's glass: the lowest that keeps, over the aurora's darkest
    /// and brightest colors at full strength, every text and every mark in a text color at 4.5:1
    /// and the bars, the radio and selection rings and each triangle's mark at 3:1.
    let headerGlass, nextGlass, rowGlass, menuGlass: Color
    let alertGlass, listGlass, sectionGlass, footerGlass: Color
    let page: Color
    /// The Manage accounts window tokens of design/render.html.
    let winBg, fieldBg, fieldBorder, btnBg: Color
    /// An unselected radio's ring: a field edge's color, strong enough to read at 3:1 on its glass.
    let radioRing: Color

    static func rgb(_ hex: UInt32, _ alpha: Double = 1) -> Color {
        Color(
            .sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }

    var barFill: LinearGradient {
        LinearGradient(colors: [barStart, barEnd], startPoint: .leading, endPoint: .trailing)
    }

    var nextFill: LinearGradient {
        LinearGradient(colors: [nextBg, nextBgEnd], startPoint: .leading, endPoint: .trailing)
    }

    static let light = Palette(
        text1: rgb(0x19191A), text2: rgb(0x505055), text3: rgb(0x58585D),
        sep: rgb(0x000000, 0.09), hover: rgb(0x000000, 0.055), accent: rgb(0x3A3A3F),
        track: rgb(0x2A2A2E, 0.14), estimate: rgb(0x2A2A2E, 0.70), warn: rgb(0x875D00),
        warnInk: rgb(0x7B5000), crit: rgb(0xA11A1A), good: rgb(0x0D6316),
        badgeBg: rgb(0x000000, 0.06), badgeMainBg: rgb(0x2A2A2E, 0.12),
        badgeMainInk: rgb(0x2A2A2E), nextBg: rgb(0x2A2A2E, 0.08), panelBorder: rgb(0x000000, 0.14),
        cardBg: rgb(0xF8F8FE), endsBg: rgb(0xFAB219, 0.18), errBg: rgb(0xA11A1A, 0.10),
        barStart: rgb(0x5A5A61), barEnd: rgb(0x2A2A2E), nextBgEnd: rgb(0x2A2A2E, 0.04),
        onAccent: rgb(0xFFFFFF), onAccentSoft: rgb(0xFFFFFF, 0.88),
        onAccentBadge: rgb(0xFFFFFF, 0.12), accentRing: rgb(0x3A3A3F), triangleMark: rgb(0xFFFFFF),
        surfaceTint: rgb(0xF5F5F7, 0.30), headerGlass: rgb(0xF5F5F7, 0.61),
        nextGlass: rgb(0xF5F5F7, 0.62), rowGlass: rgb(0xF5F5F7, 0.79),
        menuGlass: rgb(0xF5F5F7, 0.61), alertGlass: rgb(0xF5F5F7, 0.66),
        listGlass: rgb(0xF5F5F7, 0.55), sectionGlass: rgb(0xF5F5F7, 0.61),
        footerGlass: rgb(0xF5F5F7, 0.55), page: rgb(0xE8E9F6), winBg: rgb(0xF3F3FA),
        fieldBg: rgb(0xFFFFFF), fieldBorder: rgb(0x000000, 0.17), btnBg: rgb(0xFFFFFF),
        radioRing: rgb(0x000000, 0.44))

    /// The graphite fill reads under 3:1 on the dark glass, so a lighter ring edges each fill.
    /// Light text needs a darker block than dark text a lighter one, so each glass is stronger.
    static let dark = Palette(
        text1: rgb(0xEEEFFA), text2: rgb(0xC4C4CC), text3: rgb(0xB0B0B7),
        sep: rgb(0xFFFFFF, 0.09), hover: rgb(0xFFFFFF, 0.07), accent: rgb(0x5A5A61),
        track: rgb(0xFFFFFF, 0.12), estimate: rgb(0xD4D4D8, 0.85), warn: rgb(0xFAB219),
        warnInk: rgb(0xFAB219), crit: rgb(0xFF948C), good: rgb(0x36CB5A),
        badgeBg: rgb(0xFFFFFF, 0.08), badgeMainBg: rgb(0xFFFFFF, 0.14),
        badgeMainInk: rgb(0xE4E4E7), nextBg: rgb(0xFFFFFF, 0.08), panelBorder: rgb(0xFFFFFF, 0.13),
        cardBg: rgb(0x1F1F20), endsBg: rgb(0xFAB219, 0.18), errBg: rgb(0xFF948C, 0.10),
        barStart: rgb(0xE4E4E7), barEnd: rgb(0xB4B4BB), nextBgEnd: rgb(0xFFFFFF, 0.04),
        onAccent: rgb(0xFFFFFF), onAccentSoft: rgb(0xFFFFFF, 0.88),
        onAccentBadge: rgb(0xFFFFFF, 0.12), accentRing: rgb(0xA1A1A8), triangleMark: rgb(0x19191A),
        surfaceTint: rgb(0x1C1C1D, 0.30), headerGlass: rgb(0x1C1C1D, 0.63),
        nextGlass: rgb(0x1C1C1D, 0.63), rowGlass: rgb(0x1C1C1D, 0.89),
        menuGlass: rgb(0x1C1C1D, 0.63), alertGlass: rgb(0x1C1C1D, 0.73),
        listGlass: rgb(0x1C1C1D, 0.62), sectionGlass: rgb(0x1C1C1D, 0.63),
        footerGlass: rgb(0x1C1C1D, 0.62), page: rgb(0x141415), winBg: rgb(0x272728),
        fieldBg: rgb(0x1A1A1B), fieldBorder: rgb(0xFFFFFF, 0.17), btnBg: rgb(0x39393A),
        radioRing: rgb(0xFFFFFF, 0.41))

    static func of(_ scheme: ColorScheme) -> Palette { scheme == .dark ? dark : light }

    /// The tint of a block's glass.
    func glass(_ kind: Backing) -> Color {
        switch kind {
        case .header: headerGlass
        case .next: nextGlass
        case .row: rowGlass
        case .menu: menuGlass
        case .alert: alertGlass
        case .list: listGlass
        case .section: sectionGlass
        case .footer: footerGlass
        }
    }

    static func color(_ color: SRGBColor) -> Color {
        Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: 1)
    }
}

private struct FlatKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True in the render tool: materials are swapped for the flat token colors.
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
