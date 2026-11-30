import Core
import CoreGraphics
import Foundation
import ImageIO
import Testing

/// A color in sRGB with each part from 0 to 1 and straight alpha.
struct RGBA: CustomStringConvertible {
    var r, g, b, a: Double

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        (self.r, self.g, self.b, self.a) = (r, g, b, a)
    }

    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            r: Double((hex >> 16) & 0xFF) / 255, g: Double((hex >> 8) & 0xFF) / 255,
            b: Double(hex & 0xFF) / 255, a: alpha)
    }

    /// How far the color is from a gray, whatever its lightness.
    var chroma: Double { max(r, g, b) - min(r, g, b) }

    /// The HSB saturation: the share of the brightest part that is tint.
    var saturation: Double { max(r, g, b) > 0 ? chroma / max(r, g, b) : 0 }

    /// The hue in degrees, from 0 up to 360; 0 for a gray.
    var hue: Double {
        let top = max(r, g, b)
        guard chroma > 0 else { return 0 }
        let sector: Double
        if top == r {
            sector = (g - b) / chroma
        } else if top == g {
            sector = (b - r) / chroma + 2
        } else {
            sector = (r - g) / chroma + 4
        }
        let degrees = sector * 60
        return degrees < 0 ? degrees + 360 : degrees
    }

    /// The WCAG 2 relative luminance.
    var luminance: Double {
        func linear(_ v: Double) -> Double {
            v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// Whether each part is within one and a half 8-bit steps of `other`'s.
    func isNear(_ other: RGBA) -> Bool {
        [r - other.r, g - other.g, b - other.b].allSatisfy { abs($0) < 1.5 / 255 }
    }

    /// This color drawn over an opaque one.
    func over(_ under: RGBA) -> RGBA {
        RGBA(
            r: r * a + under.r * (1 - a), g: g * a + under.g * (1 - a),
            b: b * a + under.b * (1 - a))
    }

    /// The color `t` of the way from this one to `end`, as a gradient between them draws it.
    func toward(_ end: RGBA, _ t: Double) -> RGBA {
        RGBA(
            r: r + (end.r - r) * t, g: g + (end.g - g) * t, b: b + (end.b - b) * t,
            a: a + (end.a - a) * t)
    }

    static func contrast(_ x: RGBA, _ y: RGBA) -> Double {
        let (light, dark) = (max(x.luminance, y.luminance), min(x.luminance, y.luminance))
        return (light + 0.05) / (dark + 0.05)
    }

    var description: String {
        let parts = [r, g, b].map { String(format: "%02X", Int(($0 * 255).rounded())) }
        return "#" + parts.joined() + (a < 1 ? " at \(a)" : "")
    }
}

/// The graphite accent on Liquid Glass over the aurora, and the copper icon, read from the palette,
/// the icon, the design file and drawn views.
@Suite struct ColorSchemeTests {
    /// The accent and the tokens made from it, named so the amber warning is never held to them.
    static let accentTokens = [
        "accent", "track", "estimate", "badgeMainBg", "badgeMainInk", "nextBg", "nextBgEnd",
        "barStart", "barEnd", "accentRing",
    ]

    /// Violet or blue: a hue from 200 to 290 degrees with a visible chroma.
    static func isVioletOrBlue(_ color: RGBA) -> Bool {
        color.chroma >= 0.15 && color.hue >= 200 && color.hue <= 290
    }

    /// Neutral graphite: a gray, or at most a faint cool tint, as the accents are.
    static func isGraphite(_ color: RGBA) -> Bool {
        color.chroma <= 0.03 && (color.chroma < 0.005 || (color.hue >= 220 && color.hue <= 270))
    }

    /// The warning, critical and good tokens, which keep their own hues.
    static let statusTokens = ["warn", "warnInk", "endsBg", "crit", "errBg", "good"]

    /// A gray, or from 1% HSB saturation (a tint starts to show) hue 220 to 270 at 6% or less.
    static func isCoolNeutral(_ color: RGBA) -> Bool {
        let s = color.saturation
        return s < 0.01 || (s <= 0.06 && color.hue >= 220 && color.hue <= 270)
    }

    /// The text between the parenthesis that ends `marker` and the one that closes it.
    static func parenthesized(after marker: String, in text: String) -> String? {
        guard let found = text.range(of: marker) else { return nil }
        var depth = 1
        var index = found.upperBound
        while index < text.endIndex {
            if text[index] == "(" { depth += 1 }
            if text[index] == ")" {
                depth -= 1
                if depth == 0 { return String(text[found.upperBound..<index]) }
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// The names of the color tokens Palette declares.
    static func declaredTokens() throws -> Set<String> {
        var names: Set<String> = []
        for line in try AppSurfaceTests.source("Palette.swift").split(separator: "\n") {
            guard let match = line.wholeMatch(of: /\ {4}let ([A-Za-z0-9, ]+): Color/) else {
                continue
            }
            for name in match.output.1.split(separator: ",") {
                names.insert(name.trimmingCharacters(in: .whitespaces))
            }
        }
        return names
    }

    /// `Palette.light` or `.dark` as written; a token in another form goes unread and fails here.
    static func palette(_ mode: String) throws -> [String: RGBA] {
        let text = try AppSurfaceTests.source("Palette.swift")
        let call = try #require(parenthesized(after: "static let \(mode) = Palette(", in: text))
        var tokens: [String: RGBA] = [:]
        for match in call.matches(of: /(\w+): rgb\(0x([0-9A-Fa-f]{6})(?:, ([0-9.]+))?\)/) {
            let hex = try #require(UInt32(match.output.2, radix: 16))
            let alpha = try match.output.3.map { try #require(Double($0)) } ?? 1
            tokens[String(match.output.1)] = RGBA(hex: hex, alpha: alpha)
        }
        let declared = try declaredTokens()
        #expect(declared.count > 20)
        #expect(Set(tokens.keys) == declared, "\(mode)")
        return tokens
    }

    static func token(_ tokens: [String: RGBA], _ name: String, _ mode: String) throws -> RGBA {
        try #require(tokens[name], "\(mode) has no \(name) token")
    }

    @Test func everyAccentTokenIsGraphiteAndEveryNeutralIsCoolInEitherMode() throws {
        let declared = try Self.declaredTokens()
        let neutrals = declared.subtracting(Self.accentTokens).subtracting(Self.statusTokens)
        #expect(neutrals.count >= 16, "\(neutrals.sorted())")
        for mode in ["light", "dark"] {
            let tokens = try Self.palette(mode)
            // Every token but the accents and the status colors: the text, surfaces and lines.
            for name in neutrals.sorted() {
                let color = try Self.token(tokens, name, mode)
                #expect(Self.isCoolNeutral(color), "\(mode) \(name) \(color) is not a cool neutral")
            }
            // The bars, the main badge, the next pick, the selected row and the radios.
            for name in Self.accentTokens {
                let color = try Self.token(tokens, name, mode)
                #expect(Self.isGraphite(color), "\(mode) \(name) \(color) is not graphite")
            }
            // The bars run from lighter graphite to darker; the next pick's tint fades the same way.
            let (start, end) = try (
                Self.token(tokens, "barStart", mode), Self.token(tokens, "barEnd", mode)
            )
            #expect(start.luminance > end.luminance, "\(mode) bars \(start) to \(end)")
            let (from, to) = try (
                Self.token(tokens, "nextBg", mode), Self.token(tokens, "nextBgEnd", mode)
            )
            #expect(from.a > to.a, "\(mode) next pick \(from) to \(to)")
        }
    }

    /// The tile's two gradient stops, its highlight's two stops, then the face and the line work,
    /// as Icons.swift draws them.
    static func tileColors() throws -> [UInt32] {
        let text = try AppSurfaceTests.source("Icons.swift")
        let tile = try #require(AppSurfaceTests.block(after: "struct TileIcon: View", in: text))
        return try tile.matches(of: /Palette\.rgb\(0x([0-9A-Fa-f]{6})(?:, [0-9.]+)?\)/).map {
            try #require(UInt32($0.output.1, radix: 16))
        }
    }

    /// The shapes of the design file, which the icon's colors leave as they were.
    static let tileShapes = [
        #"<rect x="100" y="100" width="824" height="824" rx="185" fill="url(#tile)"/>"#,
        #"<rect x="290" y="205" width="150" height="290" rx="34"/>"#,
        #"<rect x="584" y="205" width="150" height="290" rx="34"/>"#,
        #"<rect x="437" y="560" width="150" height="260" rx="34"/>"#,
        #"<rect x="262" y="455" width="500" height="150" rx="48"/>"#,
        #"<polyline points="325,345 365,305 405,345"/>"#,
        #"<polyline points="619,345 659,305 699,345"/>"#,
        #"<polyline points="472,745 512,705 552,745"/>"#,
        #"<circle cx="315" cy="530" r="17"/>"#, #"<circle cx="709" cy="530" r="17"/>"#,
    ]

    @Test func theIconTileIsCopperInTheAppAndItsDesignFile() throws {
        let colors = try Self.tileColors()
        // The copper tile gradient, the soft top highlight in white, the face, the eyes and the
        // chevrons.
        #expect(
            colors == [0xEE9A62, 0xB4572B, 0xFFFFFF, 0xFFFFFF, 0xF5F5F7, 0x2A2A2E], "\(colors)")
        try #require(colors.count == 6)
        let (top, bottom) = (RGBA(hex: colors[0]), RGBA(hex: colors[1]))
        let (face, ink) = (RGBA(hex: colors[4]), RGBA(hex: colors[5]))
        #expect(top.luminance > bottom.luminance)
        #expect(RGBA.contrast(ink, face) >= 3, "\(ink) on \(face)")
        let icons = try AppSurfaceTests.source("Icons.swift")
        #expect(icons.contains("Palette.rgb(0xFFFFFF, 0.18), Palette.rgb(0xFFFFFF, 0)"))
        let svg = try String(
            contentsOf: Support.root.appendingPathComponent("design/icons/splitter-tile-color.svg"),
            encoding: .utf8)
        var drawn: [UInt32] = []
        for match in svg.matches(of: /#([0-9A-Fa-f]{6})/) {
            let hex = try #require(UInt32(match.output.1, radix: 16))
            if !drawn.contains(hex) { drawn.append(hex) }
        }
        var unique: [UInt32] = []
        for hex in colors where !unique.contains(hex) { unique.append(hex) }
        #expect(drawn == unique, "the design file and Icons.swift differ")
        #expect(svg.contains(##"<stop offset="0" stop-color="#FFFFFF" stop-opacity="0.18"/>"##))
        #expect(svg.contains(##"<stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/>"##))
        for shape in Self.tileShapes { #expect(svg.contains(shape), "\(shape)") }
        // Every paint in the design file is one of those colors, a gradient of the tile or none.
        let allowed = Set(
            unique.map { String(format: "#%06X", $0) } + ["URL(#TILE)", "URL(#SHINE)", "NONE"])
        let paints = svg.matches(of: /(fill|stroke|stop-color|color)\s*=\s*["']([^"']*)["']/)
        #expect(paints.count >= 9)
        for paint in paints {
            let value = String(paint.output.2)
            #expect(allowed.contains(value.uppercased()), "\(paint.output.1)=\"\(value)\"")
        }
        #expect(!svg.contains("style"), "a style attribute or element can paint any color")
    }

    /// The custom properties of every rule for `selector` in design/render.html, later ones last.
    static func cssTokens(_ selector: String) throws -> [String: String] {
        let text = try String(
            contentsOf: Support.root.appendingPathComponent("design/render.html"), encoding: .utf8)
        var out: [String: String] = [:]
        var rest = Substring(text)
        var rules = 0
        while let found = rest.range(of: "\n  " + selector + " {") {
            let rule = String(rest[found.lowerBound...])
            let block = try #require(AppSurfaceTests.block(after: "\n  " + selector, in: rule))
            for match in block.matches(of: /--([a-z0-9-]+):\s*([^;]+);/) {
                out[String(match.output.1)] = String(match.output.2)
            }
            rest = rest[found.upperBound...]
            rules += 1
        }
        #expect(rules == 2, "\(selector)")
        return out
    }

    /// Each color a CSS value names, in hex or `rgba()`.
    static func cssColors(_ value: String) throws -> [RGBA] {
        var out: [RGBA] = []
        for match in value.matches(of: /#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})\b/) {
            var digits = String(match.output.1)
            if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
            out.append(RGBA(hex: try #require(UInt32(digits, radix: 16))))
        }
        for match in value.matches(of: /rgba\((\d+), (\d+), (\d+), ([0-9.]+)\)/) {
            let parts = try [match.output.1, match.output.2, match.output.3].map {
                try #require(Double($0)) / 255
            }
            let alpha = try #require(Double(match.output.4))
            out.append(RGBA(r: parts[0], g: parts[1], b: parts[2], a: alpha))
        }
        return out
    }

    @Test func theDesignReferenceCarriesTheAppsTokensAndItsOwnNeutralsAreCool() throws {
        let light = try Self.cssTokens(":root")
        let dark = light.merging(try Self.cssTokens(":root[data-theme=\"dark\"]")) { $1 }
        let shared = [
            ("accent", "accent"), ("track", "track"), ("estimate", "estimate"),
            ("badge-main-bg", "badgeMainBg"), ("badge-main-ink", "badgeMainInk"),
            ("next-bg", "nextBg"), ("next-bg-end", "nextBgEnd"), ("bar-start", "barStart"),
            ("bar-end", "barEnd"), ("on-accent", "onAccent"), ("on-accent-soft", "onAccentSoft"),
            ("on-accent-badge", "onAccentBadge"), ("accent-ring", "accentRing"),
            ("text-1", "text1"), ("text-2", "text2"),
            ("text-3", "text3"), ("sep", "sep"), ("hover", "hover"), ("badge-bg", "badgeBg"),
            ("panel-border", "panelBorder"), ("card-bg", "cardBg"), ("page-bg", "page"),
            ("win-bg", "winBg"), ("field-bg", "fieldBg"), ("field-border", "fieldBorder"),
            ("btn-bg", "btnBg"), ("radio-ring", "radioRing"), ("warn", "warn"),
            ("warn-ink", "warnInk"), ("crit", "crit"), ("good", "good"), ("err-bg", "errBg"),
            ("triangle-mark", "triangleMark"),
        ]
        let pageOnly = [
            "page-text", "page-text-2", "menubar-bg", "menubar-text", "menubar-pressed",
            "panel-bg", "line-mark", "win-side", "win-bar",
        ]
        for (mode, css) in [("light", light), ("dark", dark)] {
            let tokens = try Self.palette(mode)
            func color(_ property: String) throws -> RGBA {
                let value = try #require(css[property], "\(mode) --\(property)")
                let colors = try Self.cssColors(value)
                try #require(colors.count == 1, "\(mode) --\(property): \(value)")
                return colors[0]
            }
            // The page's own text, its menu bar and the panel are cool neutrals too.
            for property in pageOnly {
                let neutral = try color(property)
                #expect(Self.isCoolNeutral(neutral), "\(mode) --\(property) \(neutral)")
            }
            // The design's panel, with its text straight on it, is the glass under each account.
            let (panel, tint) = try (color("panel-bg"), Self.token(tokens, "rowGlass", mode))
            let gap = [panel.r - tint.r, panel.g - tint.g, panel.b - tint.b, panel.a - tint.a]
            #expect(
                gap.allSatisfy { abs($0) < 0.001 }, "\(mode) rowGlass \(tint) against \(panel)")
            for (property, name) in shared {
                let (design, app) = (try color(property), try Self.token(tokens, name, mode))
                let off = [design.r - app.r, design.g - app.g, design.b - app.b, design.a - app.a]
                #expect(
                    off.allSatisfy { abs($0) < 0.001 },
                    "\(mode) --\(property) \(design) differs from \(name) \(app)")
            }
        }
    }

    /// A gray, or a violet to blue hue at any strength.
    static func isGrayOrVioletToBlue(_ color: RGBA) -> Bool {
        color.saturation < 0.01 || (color.hue >= 200 && color.hue <= 290)
    }

    /// What a CSS value holds besides hex and `rgba()` colors and sizes, such as a named color.
    static func cssLeftover(_ value: String) -> [String] {
        var rest = value.replacing(/#[0-9a-fA-F]{3,8}/, with: " ")
        rest = rest.replacing(/rgba\(\d+, \d+, \d+, [0-9.]+\)/, with: " ")
        rest = rest.replacing(/-?[0-9.]+(px|%)?/, with: " ")
        let words = rest.split { !($0.isLetter || $0 == "-") }.map(String.init)
        return words.filter { !["radial-gradient", "at"].contains($0) }
    }

    @Test func theDesignReferencesDesktopShadowAndBordersAreGrayOrVioletToBlue() throws {
        let light = try Self.cssTokens(":root")
        let dark = light.merging(try Self.cssTokens(":root[data-theme=\"dark\"]")) { $1 }
        for (mode, css) in [("light", light), ("dark", dark)] {
            // The desktop picture and the shadow and borders over it were orange and brown.
            for property in ["wall", "panel-shadow", "card-border"] {
                let value = try #require(css[property], "\(mode) --\(property)")
                #expect(Self.cssLeftover(value).isEmpty, "\(mode) --\(property): \(value)")
                let colors = try Self.cssColors(value)
                #expect(!colors.isEmpty, "\(mode) --\(property)")
                for color in colors {
                    #expect(
                        Self.isGrayOrVioletToBlue(color), "\(mode) --\(property) holds \(color)")
                }
            }
        }
    }

    /// The declarations of the one rule for `selector` in design/render.html.
    static func cssRule(_ selector: String) throws -> String {
        let text = try String(
            contentsOf: Support.root.appendingPathComponent("design/render.html"), encoding: .utf8)
        let found = try #require(text.range(of: "\n  " + selector + " {"), "\(selector)")
        #expect(text.components(separatedBy: "\n  " + selector + " {").count == 2, "\(selector)")
        let rule = String(text[found.lowerBound...])
        return try #require(
            AppSurfaceTests.block(after: "\n  " + selector, in: rule), "\(selector)")
    }

    @Test func theDesignReferenceDrawsItsGradientsAndAccentRingsWithTheirTokens() throws {
        let gradients = [
            (".next", "linear-gradient(90deg, var(--next-bg), var(--next-bg-end))"),
            (".meter .fill", "linear-gradient(90deg, var(--bar-start), var(--bar-end))"),
        ]
        for (selector, gradient) in gradients {
            let rule = try Self.cssRule(selector)
            let declarations = rule.dropFirst().dropLast().split(separator: ";")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let backgrounds = declarations.filter { $0.hasPrefix("background") }
            #expect(backgrounds == ["background: " + gradient], "\(selector): \(rule)")
        }
        // Each mock of a control on the accent carries the ring the app draws at its edge.
        let ringed = [
            ".act:hover", ".acct[aria-selected=\"true\"]", ".btn.primary", ".radio .rb.on",
            ".seg button[aria-pressed=\"true\"]",
        ]
        for selector in ringed {
            let rule = try Self.cssRule(selector)
            #expect(rule.contains("var(--accent-ring)"), "\(selector): \(rule)")
        }
    }

    @Test func theDesignReferenceDrawsTheErrorBoxTheDotsHaloAndEachTriangleFromItsTokens() throws {
        let light = try Self.cssTokens(":root")
        let dark = light.merging(try Self.cssTokens(":root[data-theme=\"dark\"]")) { $1 }
        // The app rings the in-use dot in its green at the opacity RowView gives it.
        let row = try AppSurfaceTests.source("RowView.swift")
        let found = try #require(row.firstMatch(of: /palette\.good\.opacity\(([0-9.]+)\)/))
        let opacity = try #require(Double(found.output.1))
        for (mode, css) in [("light", light), ("dark", dark)] {
            let good = try Self.token(Self.palette(mode), "good", mode)
            let value = try #require(css["dot-halo"], "\(mode) --dot-halo")
            let halo = try Self.cssColors(value)
            #expect(
                halo.count == 1 && halo[0].isNear(good) && abs(halo[0].a - opacity) < 0.001,
                "\(mode) --dot-halo \(value)")
        }
        let uses = [
            (".err", "background: var(--err-bg)"),
            (".dot", "box-shadow: 0 0 0 2px var(--dot-halo)"),
            (".radio .rb", "border: 1px solid var(--radio-ring)"),
            (".step .n.done", "color: var(--triangle-mark)"),
        ]
        for (selector, use) in uses {
            let rule = try Self.cssRule(selector)
            #expect(rule.contains(use + ";"), "\(selector): \(rule)")
        }
        // The error box's triangle fills from --crit, an end date's from --warn-ink, and each
        // draws its mark in --triangle-mark.
        let text = try String(
            contentsOf: Support.root.appendingPathComponent("design/render.html"), encoding: .utf8)
        let fills = text.matches(of: /warnIcon\("([^"]*)"\)/).map { String($0.output.1) }
        #expect(fills == ["var(--warn-ink)", "var(--warn-ink)", "var(--crit)"], "\(fills)")
        let icon = try #require(AppSurfaceTests.block(after: "function warnIcon(fill)", in: text))
        #expect(icon.contains("Z\" style=\"fill: ' + fill + '\"/>"), "\(icon)")
        #expect(icon.components(separatedBy: "style=\"fill: var(--triangle-mark)\"").count == 3)
        #expect(!icon.contains("#") && !icon.contains("fill=\""), "\(icon)")
    }

    @Test func theWarningCriticalAndGoodColorsKeepTheirHuesAndStandAloneAmongTheGraphite() throws {
        for mode in ["light", "dark"] {
            let tokens = try Self.palette(mode)
            let bands: [(String, (Double) -> Bool)] = [
                ("warn", { (35...50).contains($0) }), ("warnInk", { (35...50).contains($0) }),
                ("endsBg", { (35...50).contains($0) }), ("crit", { $0 <= 10 || $0 >= 350 }),
                ("errBg", { $0 <= 10 || $0 >= 350 }), ("good", { (90...150).contains($0) }),
            ]
            for (name, inBand) in bands {
                let color = try Self.token(tokens, name, mode)
                #expect(color.chroma >= 0.3 && inBand(color.hue), "\(mode) \(name) \(color)")
            }
            // No accent carries a hue, so amber, red and green are the only marks in color.
            for name in Self.accentTokens {
                let color = try Self.token(tokens, name, mode)
                #expect(color.chroma <= 0.03, "\(mode) \(name) \(color)")
            }
        }
    }

    /// The aurora's colors today, as the app draws them.
    static func aurora(_ mode: String) -> [RGBA] {
        Aurora.colors(for: Aurora.services, in: mode == "dark" ? .dark : .light).map {
            RGBA(r: $0.red, g: $0.green, b: $0.blue)
        }
    }

    /// The darkest and the brightest color the aurora draws: each of its colors and every blend
    /// of up to three of them, in steps of a twentieth.
    static func auroraExtremes(_ mode: String) -> [(String, RGBA)] {
        let colors = aurora(mode)
        var mixes = colors
        for i in colors.indices {
            for j in colors.indices where j > i {
                for k in colors.indices where k > j {
                    for x in 0...20 {
                        for y in 0...(20 - x) {
                            let (u, v, w) = (
                                Double(x) / 20, Double(y) / 20, Double(20 - x - y) / 20
                            )
                            let (p, q, r) = (colors[i], colors[j], colors[k])
                            mixes.append(
                                RGBA(
                                    r: u * p.r + v * q.r + w * r.r, g: u * p.g + v * q.g + w * r.g,
                                    b: u * p.b + v * q.b + w * r.b))
                        }
                    }
                }
            }
        }
        let sorted = mixes.sorted { $0.luminance < $1.luminance }
        return [("darkest", sorted[0]), ("brightest", sorted[sorted.count - 1])]
    }

    /// The opacity RowView gives a row whose reading is stale.
    static func staleDim() throws -> Double {
        let text = try AppSurfaceTests.source("RowView.swift")
        let match = try #require(text.firstMatch(of: /model\.dimmed \? ([0-9.]+) : 1/))
        return try #require(Double(match.output.1))
    }

    /// Each shape that marks a state or a control, with the surface it sits on: the bars, rings
    /// and triangle marks each block draws over the aurora's extremes, and on the opaque sheets
    /// the radios' rings and the done step's check on its green.
    static func shapesOnSurfaces(_ mode: String) throws -> [(String, RGBA, RGBA)] {
        let tokens = try palette(mode)
        var pairs: [(String, RGBA, RGBA)] = []
        for kind in GlassBlockTests.kinds {
            for (extreme, glass) in try GlassBlockTests.glasses(kind, mode) {
                for mark in try GlassBlockTests.marks(kind, on: glass, mode) where mark.floor == 3 {
                    pairs.append(
                        ("\(mark.place) on a \(kind) block, \(extreme)", mark.color, mark.surface))
                }
            }
        }
        for ring in ["accentRing", "radioRing"] {
            try pairs.append(
                (
                    "the \(ring) on the sheets", token(tokens, ring, mode),
                    token(tokens, "winBg", mode)
                ))
        }
        try pairs.append(
            (
                "the done step's check", token(tokens, "triangleMark", mode),
                token(tokens, "good", mode)
            ))
        return pairs
    }

    @Test func everyShapeThatMarksAStateOrAControlReadsAtThreeToOneOrMore() throws {
        for mode in ["light", "dark"] {
            let pairs = try Self.shapesOnSurfaces(mode)
            #expect(pairs.count == 129)
            for (place, shape, surface) in pairs {
                let ratio = RGBA.contrast(shape.over(surface), surface)
                #expect(ratio >= 3, "\(mode) \(place): \(String(format: "%.2f", ratio)):1")
            }
        }
    }
}

/// The views drawn on the accent, read from the app's sources.
extension ColorSchemeTests {
    /// Each view drawn on the accent, when it is, and whether it fills with the accent itself.
    static let onAccentViews: [(view: String, state: String, fills: Bool)] = [
        ("ActionRow", "hovering", true), ("AccountListRow", "selected", true),
        ("ChromeButton", "style == .primary", true), ("RadioDot", "on", true),
        ("SmallBadge", "selected", false),
    ]

    /// What a view may paint while it is on the accent.
    static let onAccentPaints: Set<String> = [
        "palette.accent", "palette.accentRing", "palette.onAccent", "palette.onAccentSoft",
        "palette.onAccentBadge", "Color.clear", ".clear", "nil",
    ]

    /// The SwiftUI color names a branch can give with a leading dot.
    static let colorNames: Set<String> = [
        "white", "black", "gray", "red", "orange", "yellow", "green", "mint", "teal", "cyan",
        "blue", "indigo", "purple", "pink", "brown", "clear", "primary", "secondary",
        "accentColor",
    ]

    static func folded(_ code: some StringProtocol) -> String {
        code.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Each struct of the app's sources, by name, with its body.
    static func appStructs() throws -> [String: String] {
        var out: [String: String] = [:]
        for (_, text) in try AppSurfaceTests.appSources() {
            for match in text.matches(of: /struct (\w+)[^{\n]*\{/) {
                let name = String(match.output.1)
                let rest = String(text[match.range.lowerBound...])
                out[name] = AppSurfaceTests.block(after: "struct \(name)", in: rest)
            }
        }
        return out
    }

    /// The first branch of each `state ? a : b` and `state && more ? a : b` in `code`.
    static func firstBranches(of state: String, in code: String) -> [String] {
        let code = folded(code)
        var out: [String] = []
        var from = code.startIndex
        while let found = code.range(of: state, range: from..<code.endIndex) {
            from = found.upperBound
            if found.lowerBound > code.startIndex {
                let before = code[code.index(before: found.lowerBound)]
                if before.isLetter || before.isNumber || before == "_" || before == "." { continue }
            }
            let tail = code[found.upperBound...]
            guard let mark = tail.range(of: " ? "),
                let colon = tail[mark.upperBound...].range(of: " : ")
            else { continue }
            let narrower = tail[..<mark.lowerBound]
            let plain = narrower.isEmpty
            let and =
                narrower.hasPrefix(" && ") && !narrower.contains(where: { "?:(),{}".contains($0) })
            if plain || and { out.append(String(tail[mark.upperBound..<colon.lowerBound])) }
        }
        return out
    }

    /// The text inside each `call(...)` in `code`, with whitespace folded.
    static func arguments(of call: String, in code: String) -> [String] {
        var out: [String] = []
        var rest = Substring(code)
        while let found = rest.range(of: call + "(") {
            let from = String(rest[found.lowerBound...])
            if let inside = parenthesized(after: call + "(", in: from) {
                out.append(folded(inside))
            }
            rest = rest[found.upperBound...]
        }
        return out
    }

    @Test func everyViewOnTheAccentPaintsOnlyOnAccentTokensThereAndRingsItsFill() throws {
        let structs = try Self.appStructs()
        // A view that starts to fill with the accent has to join the table.
        let filling = structs.filter { $0.value.contains(/palette\.accent(?![A-Za-z])/) }.keys
        #expect(Set(filling) == Set(Self.onAccentViews.filter { $0.fills }.map { $0.view }))
        for (view, state, fills) in Self.onAccentViews {
            let code = try #require(structs[view], "\(view)")
            // No inline white or black: each mark on the accent is a token the tests read.
            for inline in ["Color.white", "Color.black", "Color(white"] {
                #expect(!code.contains(inline), "\(view) draws \(inline)")
            }
            #expect(!code.contains(/[^A-Za-z0-9_]\.(white|black)(?![A-Za-z0-9_])/), "\(view)")
            let branches = Self.firstBranches(of: state, in: code)
            for branch in branches {
                let paint = branch.components(separatedBy: ".opacity(")[0]
                let named =
                    paint.hasPrefix(".") && Self.colorNames.contains(String(paint.dropFirst()))
                guard paint.hasPrefix("palette.") || paint.hasPrefix("Color") || named else {
                    continue
                }
                #expect(Self.onAccentPaints.contains(paint), "\(view): \(state) ? \(branch)")
            }
            // What it draws only in that state, such as a chosen radio's center.
            var rest = Substring(code)
            while let found = rest.range(of: "if \(state) {") {
                let only = AppSurfaceTests.block(
                    after: "if \(state)", in: String(rest[found.lowerBound...]))
                for match in (only ?? "").matches(of: /palette\.\w+|Color\.\w+/) {
                    let paint = String(match.output)
                    #expect(
                        Self.onAccentPaints.contains(paint), "\(view): if \(state) { \(paint) }")
                }
                rest = rest[found.upperBound...]
            }
            // Each text color the view sets turns to an on-accent token in that state.
            for call in [".foregroundStyle", ".foregroundColor"] {
                for style in Self.arguments(of: call, in: code) where style != "ink" {
                    let first = Self.firstBranches(of: state, in: style).first ?? ""
                    let onAccent = ["palette.onAccent", "palette.onAccentSoft"].contains(first)
                    #expect(
                        style.hasPrefix(state + " ? ") && onAccent, "\(view): \(call)(\(style))")
                }
            }
            if fills {
                #expect(branches.contains("palette.accent"), "\(view) \(branches)")
                #expect(branches.contains("palette.accentRing"), "\(view) draws no accent ring")
            }
        }
        // The primary button's ink, and the main badge on a selected account.
        let button = Self.folded(try #require(structs["ChromeButton"]))
        #expect(button.contains("case .primary: return palette.onAccent "), "\(button)")
        let row = try #require(structs["AccountListRow"])
        let badges = Self.arguments(of: "SmallBadge", in: row)
        #expect(!badges.isEmpty && badges.allSatisfy { $0.contains("selected: selected") })
    }
}

/// A PNG's pixels as 8-bit sRGB, top row first.
struct PNGPixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    struct Unreadable: Error, CustomStringConvertible {
        let description: String
    }

    init(_ url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { throw Unreadable(description: "cannot read \(url.lastPathComponent)") }
        let (w, h) = (image.width, image.height)
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                    bytesPerRow: w * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { throw Unreadable(description: "cannot draw \(url.lastPathComponent)") }
        width = w
        height = h
        bytes = data
    }

    func color(_ x: Int, _ y: Int) -> RGBA {
        color(at: (y * width + x) * 4)
    }

    private func color(at i: Int) -> RGBA {
        RGBA(
            r: Double(bytes[i]) / 255, g: Double(bytes[i + 1]) / 255,
            b: Double(bytes[i + 2]) / 255, a: Double(bytes[i + 3]) / 255)
    }

    /// Each drawn pixel with chroma of at least `floor`; grays are skipped in whole numbers.
    func colors(withChromaOf floor: Double) -> [RGBA] {
        let least = Int((floor * 255).rounded(.up))
        var out: [RGBA] = []
        for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] > 0 {
            let (r, g, b) = (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
            if max(r, g, b) - min(r, g, b) >= least { out.append(color(at: i)) }
        }
        return out
    }
}

/// The drawn views, read back from the app's own render.
extension ColorSchemeTests {
    /// The rose to amber of the aurora as the glass shows it: a warm hue with some chroma.
    static func isAuroraWarm(_ color: RGBA) -> Bool {
        color.chroma >= 0.06 && (color.hue >= 330 || color.hue <= 50)
    }

    /// The lengths of each run of bar pixels 16 or more long, with the luminance one pixel in
    /// from each end: graphite between the bar's two stops.
    static func barRuns(_ picture: PNGPixels, from start: RGBA, to end: RGBA) -> [(
        length: Int, first: Double, last: Double
    )] {
        let (high, low) = (max(start.luminance, end.luminance), min(start.luminance, end.luminance))
        func isBar(_ c: RGBA) -> Bool {
            isGraphite(c) && c.luminance >= low - 0.01 && c.luminance <= high + 0.01
        }
        var runs: [(length: Int, first: Double, last: Double)] = []
        for y in 0..<picture.height {
            var x = 0
            while x < picture.width {
                guard isBar(picture.color(x, y)) else {
                    x += 1
                    continue
                }
                let first = x
                while x + 1 < picture.width && isBar(picture.color(x + 1, y)) { x += 1 }
                if x - first + 1 >= 16 {
                    runs.append(
                        (
                            x - first + 1, picture.color(first + 1, y).luminance,
                            picture.color(x - 1, y).luminance
                        ))
                }
                x += 1
            }
        }
        return runs
    }

    @Test func theRenderDrawsTheAuroraUnderGraphiteBarsAndTheIconInCopper() throws {
        try AppSurfaceTests.withRenderRoot { root in
            let repo = root.appendingPathComponent("repo")
            let home = root.appendingPathComponent("home")
            for flag in [["--render", "build/r"], ["--iconset", "build/i"]] {
                let (status, _) = try AppSurfaceTests.renderFlag(flag, cwd: repo, home: home)
                try #require(status == 0, "\(flag)")
            }
            for mode in ["light", "dark"] {
                for scene in ["menu", "empty-first-run", "manage-token"] {
                    let picture = try PNGPixels(
                        repo.appendingPathComponent("build/r/\(scene)-\(mode).png"))
                    // The aurora shows through the glass behind most of the surface.
                    let warm = picture.colors(withChromaOf: 0.06).filter(Self.isAuroraWarm).count
                    #expect(warm * 3 > picture.width * picture.height, "\(mode) \(scene): \(warm)")
                    // Nothing of the violet and blue scheme is left.
                    let cool = picture.colors(withChromaOf: 0.15).filter(Self.isVioletOrBlue).count
                    #expect(cool == 0, "\(mode) \(scene): \(cool) violet or blue pixels")
                }
                // Each bar of normal use runs from lighter graphite at its start to darker.
                let picture = try PNGPixels(repo.appendingPathComponent("build/r/menu-\(mode).png"))
                let tokens = try Self.palette(mode)
                let runs = try Self.barRuns(
                    picture, from: Self.token(tokens, "barStart", mode),
                    to: Self.token(tokens, "barEnd", mode))
                #expect(runs.count >= 48, "\(mode): \(runs.count) bar rows")
                for run in runs where run.length >= 60 {
                    #expect(run.first > run.last, "\(mode) bar \(run)")
                }
            }
            let icon = try PNGPixels(repo.appendingPathComponent("build/i/icon_512x512.png"))
            // The tile's middle column inside its top and bottom edges, a face and an eye.
            let (top, bottom) = (icon.color(256, 60), icon.color(256, 452))
            #expect(top.a == 1 && bottom.a == 1 && icon.color(5, 5).a == 0)
            #expect(top.luminance > bottom.luminance, "icon \(top) to \(bottom)")
            // The copper gradient at each row, with the white highlight over its top 370 units.
            func tile(_ y: Int) -> RGBA {
                let at = (Double(y) + 0.5) / 0.5 - 100
                let copper = RGBA(hex: 0xEE9A62).toward(RGBA(hex: 0xB4572B), at / 824)
                return RGBA(r: 1, g: 1, b: 1, a: max(0, 0.18 * (1 - at / 370))).over(copper)
            }
            for (y, seen) in [(60, top), (452, bottom)] {
                let off = [seen.r - tile(y).r, seen.g - tile(y).g, seen.b - tile(y).b]
                #expect(
                    off.allSatisfy { abs($0) <= 3 / 255 }, "icon row \(y): \(seen), not \(tile(y))")
            }
            #expect(
                icon.color(256, 320).isNear(RGBA(hex: 0xF5F5F7)), "face \(icon.color(256, 320))")
            #expect(icon.color(157, 265).isNear(RGBA(hex: 0x2A2A2E)), "eye \(icon.color(157, 265))")
        }
    }

    /// The longest run along a row of the badge tint over the glass `lift` rows above: the
    /// top of a badge, whatever the aurora under it.
    static func tintedRun(_ picture: PNGPixels, tint: RGBA, lift: Int) -> (
        y: Int, x: Int, length: Int
    )? {
        var best: (y: Int, x: Int, length: Int)?
        func tinted(_ x: Int, _ y: Int) -> Bool {
            tint.over(picture.color(x, y - lift)).isNear(picture.color(x, y))
        }
        for y in lift..<picture.height {
            var x = 0
            while x < picture.width {
                guard tinted(x, y) else {
                    x += 1
                    continue
                }
                let first = x
                while x + 1 < picture.width && tinted(x + 1, y) { x += 1 }
                if x - first + 1 > (best?.length ?? 0) { best = (y, first, x - first + 1) }
                x += 1
            }
        }
        return best
    }

    @Test func aStaleRowDimsAllButItsMainBadgeWhoseTextReadsAtFourAndAHalfToOneOrMore() throws {
        let dim = try Self.staleDim()
        try AppSurfaceTests.withRenderRoot { root in
            let repo = root.appendingPathComponent("repo")
            let (status, _) = try AppSurfaceTests.renderFlag(
                ["--render", "build/r"], cwd: repo, home: root.appendingPathComponent("home"))
            try #require(status == 0)
            for mode in ["light", "dark"] {
                // This menu's main account has a reading hours old.
                let picture = try PNGPixels(
                    repo.appendingPathComponent("build/r/menu-states-\(mode).png"))
                let tokens = try Self.palette(mode)
                // The badge is found by its tint at full strength: a dimmed one does not match.
                let tint = try Self.token(tokens, "badgeMainBg", mode)
                let run = try #require(
                    Self.tintedRun(picture, tint: tint, lift: 12), "\(mode): no badge")
                try #require(run.length >= 40, "\(mode): no main badge at full strength, \(run)")
                let column = run.x + 6
                let fill = picture.color(column, run.y)
                func inBadge(_ y: Int) -> Bool {
                    let c = picture.color(column, y)
                    return [c.r - fill.r, c.g - fill.g, c.b - fill.b].allSatisfy {
                        abs($0) <= 3 / 255
                    }
                }
                var (top, bottom) = (run.y, run.y)
                while top > 0 && inBadge(top - 1) { top -= 1 }
                while bottom < picture.height - 1 && inBadge(bottom + 1) { bottom += 1 }
                let text1 = try Self.token(tokens, "text1", mode)
                var ink = 1.0
                var label: (pixel: RGBA, glass: RGBA, ratio: Double)?
                for y in top...bottom {
                    let under = picture.color(column, y)
                    for x in run.x..<(run.x + run.length) {
                        ink = max(ink, RGBA.contrast(picture.color(x, y), under))
                    }
                    // Left of the badge the glass is the row's palest pixel in light mode and its
                    // darkest in dark mode; the label's strongest pixel is read against it.
                    let row = (40..<(run.x - 4)).map { picture.color($0, y) }
                    let glass =
                        mode == "light"
                        ? row.max { $0.luminance < $1.luminance }
                        : row.min { $0.luminance < $1.luminance }
                    guard let glass else { continue }
                    for pixel in row where RGBA.contrast(pixel, glass) > (label?.ratio ?? 0) {
                        label = (pixel, glass, RGBA.contrast(pixel, glass))
                    }
                }
                #expect(ink >= 4.5, "\(mode) stale main badge: \(String(format: "%.2f", ink)):1")
                // The label beside it is dimmed, so this is the stale row.
                let found = try #require(label, "\(mode): no label")
                let dimmed = RGBA(r: text1.r, g: text1.g, b: text1.b, a: dim).over(found.glass)
                let off = [
                    found.pixel.r - dimmed.r, found.pixel.g - dimmed.g, found.pixel.b - dimmed.b,
                ]
                #expect(
                    dim < 1 && off.allSatisfy { abs($0) <= 4 / 255 },
                    "\(mode) label \(found.pixel), not \(dimmed)")
            }
        }
    }

    /// The amber warning sits at 39 to 41 degrees, inside the aurora's rose to amber, so the
    /// pictures are held to the aurora's band and to no violet or blue.
    @Test func theReadmePicturesShowTheAuroraOverAFixedBackdropAndNoVioletOrBlue() throws {
        let media = Support.root.appendingPathComponent("docs/media")
        var checked = 0
        for scene in ["hero", "menu", "manage-tokens", "manage-folders"] {
            for mode in ["light", "dark"] {
                let page = try Self.token(Self.palette(mode), "page", mode)
                let picture = try PNGPixels(media.appendingPathComponent("\(scene)-\(mode).png"))
                let warm = picture.colors(withChromaOf: 0.06).filter(Self.isAuroraWarm).count
                #expect(warm * 4 > picture.width * picture.height, "\(scene)-\(mode): \(warm)")
                let cool = picture.colors(withChromaOf: 0.15).filter(Self.isVioletOrBlue).count
                #expect(cool == 0, "\(scene)-\(mode): \(cool) violet or blue pixels")
                // The plain backdrop the render draws shows at the bottom corner, a cool neutral.
                let backdrop = picture.color(1, picture.height - 2)
                #expect(
                    Self.isCoolNeutral(backdrop) && backdrop.isNear(page),
                    "\(scene)-\(mode): \(backdrop)")
                checked += 1
            }
        }
        #expect(checked == 8)
    }
}
