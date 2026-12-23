import AppKit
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

    /// The OKLab coordinates, in which equal distances look about equally different.
    var oklab: (l: Double, a: Double, b: Double) {
        func linear(_ v: Double) -> Double {
            v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let (lr, lg, lb) = (linear(r), linear(g), linear(b))
        let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        return (
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    /// How far apart two colors look, as the distance between them in OKLab.
    static func distance(_ x: RGBA, _ y: RGBA) -> Double {
        let (p, q) = (x.oklab, y.oklab)
        return (pow(p.l - q.l, 2) + pow(p.a - q.a, 2) + pow(p.b - q.b, 2)).squareRoot()
    }

    var description: String {
        let parts = [r, g, b].map { String(format: "%02X", Int(($0 * 255).rounded())) }
        return "#" + parts.joined() + (a < 1 ? " at \(a)" : "")
    }
}

/// The copper accent on the system's own backgrounds, and the copper icon, read from the palette,
/// the icon, the design file and drawn views.
@Suite struct ColorSchemeTests {
    /// Every token the palette declares. The system draws the backgrounds, text and separators, so
    /// no tint, glass, border, hover or field token is left.
    static let expectedTokens: Set<String> = [
        "accent", "accentFill", "onAccent", "onAccentSoft", "track", "warn", "crit", "good",
        "markInk", "selectedRing", "badgeBg", "badgeMainBg", "badgeMainInk", "endsBg",
    ]

    /// The tokens in the accent's family, so the amber warning is never held to them.
    static let copperTokens = ["accent", "accentFill", "badgeMainBg", "badgeMainInk"]

    /// Copper: an orange of 15 to 32 degrees with a visible tint.
    static func isCopper(_ color: RGBA) -> Bool {
        color.saturation >= 0.25 && color.hue >= 15 && color.hue <= 32
    }

    static func folded(_ code: some StringProtocol) -> String {
        code.split(whereSeparator: \.isWhitespace).joined(separator: " ")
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

    /// The system colors a palette token may name, by name.
    static let systemColors: [String: NSColor] = [
        "systemGreen": .systemGreen, "systemOrange": .systemOrange, "systemRed": .systemRed,
    ]

    /// A system color as the light or dark appearance resolves it, in sRGB.
    static func system(_ name: String, _ mode: String) throws -> RGBA {
        let color = try #require(systemColors[name], "\(name) is not a known system color")
        let appearance = try #require(NSAppearance(named: mode == "dark" ? .darkAqua : .aqua))
        var resolved: NSColor?
        appearance.performAsCurrentDrawingAppearance { resolved = color.usingColorSpace(.sRGB) }
        let c = try #require(resolved, "\(name) has no sRGB form")
        return RGBA(
            r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent),
            a: Double(c.alphaComponent))
    }

    /// The tokens of `Palette.light` or `.dark` that name a system color.
    static func systemTokens(_ mode: String) throws -> [String: String] {
        let text = try AppSurfaceTests.source("Palette.swift")
        let call = try #require(parenthesized(after: "static let \(mode) = Palette(", in: text))
        var out: [String: String] = [:]
        for match in call.matches(of: /(\w+): systemColor\(\.(\w+)\)/) {
            out[String(match.output.1)] = String(match.output.2)
        }
        return out
    }

    /// `Palette.light` or `.dark` as written, a system color as the appearance resolves it; a
    /// token in another form goes unread and fails here.
    static func palette(_ mode: String) throws -> [String: RGBA] {
        let text = try AppSurfaceTests.source("Palette.swift")
        let call = try #require(parenthesized(after: "static let \(mode) = Palette(", in: text))
        var tokens: [String: RGBA] = [:]
        for match in call.matches(of: /(\w+): rgb\(0x([0-9A-Fa-f]{6})(?:, ([0-9.]+))?\)/) {
            let hex = try #require(UInt32(match.output.2, radix: 16))
            let alpha = try match.output.3.map { try #require(Double($0)) } ?? 1
            tokens[String(match.output.1)] = RGBA(hex: hex, alpha: alpha)
        }
        for (token, name) in try systemTokens(mode) { tokens[token] = try system(name, mode) }
        let declared = try declaredTokens()
        #expect(declared.count == Self.expectedTokens.count)
        #expect(Set(tokens.keys) == declared, "\(mode)")
        return tokens
    }

    static func token(_ tokens: [String: RGBA], _ name: String, _ mode: String) throws -> RGBA {
        try #require(tokens[name], "\(mode) has no \(name) token")
    }

    @Test func theAccentIsCopperAndTheStatusColorsKeepTheirHues() throws {
        #expect(try Self.declaredTokens() == Self.expectedTokens)
        for mode in ["light", "dark"] {
            let tokens = try Self.palette(mode)
            for name in Self.copperTokens {
                let color = try Self.token(tokens, name, mode)
                #expect(Self.isCopper(color), "\(mode) \(name) \(color) is not copper")
            }
            let bands: [(String, (Double) -> Bool)] = [
                ("warn", { (35...50).contains($0) }), ("endsBg", { (35...50).contains($0) }),
                ("crit", { $0 <= 10 || $0 >= 350 }),
                ("good", { (90...150).contains($0) }),
            ]
            for (name, inBand) in bands {
                let color = try Self.token(tokens, name, mode)
                #expect(color.chroma >= 0.3 && inBand(color.hue), "\(mode) \(name) \(color)")
            }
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

    /// The custom properties of the rules for `selector` in design/render.html.
    static func cssTokens(_ selector: String) throws -> [String: String] {
        let text = try String(
            contentsOf: Support.root.appendingPathComponent("design/render.html"), encoding: .utf8)
        let found = try #require(text.range(of: "\n  " + selector + " {"), "\(selector)")
        let rule = String(text[found.lowerBound...])
        let block = try #require(AppSurfaceTests.block(after: "\n  " + selector, in: rule))
        var out: [String: String] = [:]
        for match in block.matches(of: /--([a-z0-9-]+):\s*([^;]+);/) {
            out[String(match.output.1)] = String(match.output.2)
        }
        return out
    }

    /// The one color a CSS value names, in hex or `rgba()`.
    static func cssColor(_ value: String) throws -> RGBA {
        if let hex = value.firstMatch(of: /#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})\b/) {
            var digits = String(hex.output.1)
            if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
            return RGBA(hex: try #require(UInt32(digits, radix: 16)))
        }
        let rgba = try #require(value.firstMatch(of: /rgba\((\d+), (\d+), (\d+), ([0-9.]+)\)/))
        let parts = try [rgba.output.1, rgba.output.2, rgba.output.3].map {
            try #require(Double($0)) / 255
        }
        return RGBA(r: parts[0], g: parts[1], b: parts[2], a: try #require(Double(rgba.output.4)))
    }

    @Test func theDesignReferenceCarriesTheAppsTokensAndDrawsNoGradient() throws {
        let light = try Self.cssTokens(":root")
        let dark = light.merging(try Self.cssTokens(":root[data-theme=\"dark\"]")) { $1 }
        let shared = [
            ("accent", "accent"), ("accent-fill", "accentFill"), ("on-accent", "onAccent"),
            ("on-accent-soft", "onAccentSoft"), ("track", "track"), ("warn", "warn"),
            ("crit", "crit"), ("good", "good"), ("triangle-mark", "markInk"),
            ("selected-ring", "selectedRing"), ("badge-bg", "badgeBg"),
            ("badge-main-bg", "badgeMainBg"), ("badge-main-ink", "badgeMainInk"),
            ("ends-bg", "endsBg"),
        ]
        for (mode, css) in [("light", light), ("dark", dark)] {
            let tokens = try Self.palette(mode)
            // A system color varies a little between releases; the file carries one release's.
            let system = Set(try Self.systemTokens(mode).keys)
            for (property, name) in shared {
                let design = try Self.cssColor(try #require(css[property], "\(mode) --\(property)"))
                let app = try Self.token(tokens, name, mode)
                let off = [design.r - app.r, design.g - app.g, design.b - app.b, design.a - app.a]
                let within = system.contains(name) ? 0.06 : 0.002
                #expect(
                    off.allSatisfy { abs($0) < within },
                    "\(mode) --\(property) \(design) differs from \(name) \(app)")
            }
        }
        let text = try String(
            contentsOf: Support.root.appendingPathComponent("design/render.html"), encoding: .utf8)
        #expect(!text.contains("gradient"), "the design reference draws a gradient")
        // The app draws a window the reading holds also with no-limit set, so the page says so.
        #expect(!text.contains("hidden for an account set to no-limit"))
        #expect(!text.contains("indexOf(\"five_hour\")"))
        #expect(text.contains("shown while the last reading holds one"))
        #expect(text.contains("its colors and the layouts of the menu and the windows are kept up"))
    }

    /// The design page carries the 1.3.0 look: its sizes and words are the app's own, read from
    /// the source, so a change of one there fails here until the page follows.
    @Test func theDesignReferenceShowsTheManageWindowSettingsSetupMenuAndMotion() throws {
        let page = try String(
            contentsOf: Support.root.appendingPathComponent("design/render.html"), encoding: .utf8)
        let metrics = try AppSurfaceTests.source("PanelView.swift")
        let width = try #require(metrics.firstMatch(of: /static let width: CGFloat = (\d+)/))
        let value = try #require(metrics.firstMatch(of: /static let valueColumn: CGFloat = (\d+)/))
        let name = try #require(metrics.firstMatch(of: /static let nameColumn: CGFloat = (\d+)/))
        // The menu at its width, every bar between one name column and one value column.
        #expect(page.contains("width: \(width.output.1)px; border-radius: 15px;"))
        #expect(page.contains("grid-template-columns: \(name.output.1)px 1fr \(value.output.1)px;"))
        // The actions are one section: no separator inside it, no Open at login or usage item.
        let opened = try #require(page.range(of: "<div class=\"acts\" role=\"menu\">"))
        let closed = try #require(
            page.range(of: "\n      </div>\n", range: opened.upperBound..<page.endIndex))
        let actions = String(page[opened.upperBound..<closed.lowerBound])
        #expect(!actions.contains("class=\"sep\""))
        #expect(!actions.contains("Open at login") && !actions.contains("Open usage page"))
        for item in ["Refresh now", "Add account", "Manage accounts", "Quit agent-balancer"] {
            #expect(actions.contains(item), "\(item)")
        }
        // The Manage window: titled groups on one background, the usage button, the gear.
        for group in ["Account", "Usage", "Sign-in", "Warnings", "Details"] {
            #expect(page.contains("<h3>\(group)</h3>"), "\(group)")
        }
        let usage = try AppSurfaceTests.source("Manage/ManageContent.swift")
        let button = try #require(usage.firstMatch(of: /static let title = "(Open usage page)"/))
        #expect(page.contains(">\(button.output.1)</button>"))
        #expect(page.contains("aria-label=\"App settings\""))
        #expect(page.contains("aria-label=\"App Settings\""))
        #expect(page.contains("Show Fable meter") && page.contains("Open at login"))
        // The setup, in the menu and in Manage accounts, in the words of the model.
        let setup = try String(
            contentsOf: Support.root.appendingPathComponent(
                "Sources/Core/ViewModels/SetupChecklist.swift"), encoding: .utf8)
        for line in ["title = \"(.+?)\"", "registerStep = \"(.+?)\""] {
            let words = try #require(setup.firstMatch(of: try Regex(line)))
            let text = try #require(words.output[1].substring)
            #expect(page.components(separatedBy: String(text)).count - 1 >= 2, "\(text)")
        }
        // The refresh motion and its Reduce Motion form, with the app's own durations.
        let motion = try AppSurfaceTests.source("ChangeMotion.swift")
        for (constant, words) in [
            ("barSeconds", "0.6 seconds"), ("numberSeconds", "0.5 seconds"),
            ("revealSeconds", "0.55 seconds"), ("crossFadeSeconds", "0.25 seconds"),
        ] {
            #expect(motion.contains("static let \(constant) = \(words.dropLast(8))"), "\(constant)")
            #expect(page.contains(words), "\(words)")
        }
        #expect(page.contains("Reduce Motion on"))
    }

    /// The app's source files other than the icon, which keeps its tile gradient, and the README
    /// capture's made-up backdrop, which only a capture build holds and the app never draws.
    static func lookSources() throws -> [(String, String)] {
        try AppSurfaceTests.appSources().filter {
            $0.0 != "Icons.swift" && $0.0 != "ReadmeCapture.swift"
        }
    }

    @Test func noGradientGlassAuroraShadowOrOwnBackingIsDrawnAnywhereButTheIcon() throws {
        let banned = [
            "LinearGradient", "RadialGradient", "AngularGradient", "EllipticalGradient",
            "MeshGradient", ".linearGradient", ".radialGradient", "Gradient(", "Aurora",
            "GlassSurface", "glassEffect", ".shadow(", ".regularMaterial",
            ".thinMaterial", ".ultraThinMaterial", ".thickMaterial", ".ultraThickMaterial",
            "Backing", "panelBorder",
            "surfaceTint", "nextFill", "barFill",
        ]
        for (path, text) in try Self.lookSources() {
            for word in banned { #expect(!text.contains(word), "\(path) holds \(word)") }
        }
        // The menu window's one surface, the system's glass or menu material, is in one file.
        for (path, text) in try Self.lookSources() where path != "StatusMenu.swift" {
            for word in ["NSVisualEffectView", "NSGlassEffectView", ".material = "] {
                #expect(!text.contains(word), "\(path) holds \(word)")
            }
        }
    }

    @Test func everyColorTheViewsDrawIsAPaletteTokenOrASystemColor() throws {
        let allowed: Set<String> = [
            "Palette.swift", "Manage/ManageScenes.swift", "RenderMode.swift",
        ]
        for (path, text) in try Self.lookSources() where !allowed.contains(path) {
            #expect(!text.contains("Palette.rgb("), "\(path) draws a color of its own")
            #expect(!text.contains("Color.white") && !text.contains("Color.black"), "\(path)")
            #expect(!text.contains("Color(white"), "\(path)")
        }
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

    @Test func copperDrawsOnlyWhereTheAccentBelongs() throws {
        let structs = try Self.appStructs()
        func users(_ token: String) -> Set<String> {
            Set(structs.filter { $0.value.contains("palette.\(token)") }.keys)
        }
        #expect(
            users("accentFill") == ["ActionRow", "AccountListRow", "ChromeButton"],
            "\(users("accentFill"))")
        #expect(
            users("accent").subtracting(users("accentFill"))
                == ["MeterBar", "RadioDot", "Badge", "SmallBadge"],
            "\(users("accent"))")
    }

    /// The status colors draw marks only: the bars, the status marks, the dots and the last
    /// change's check. The words beside them take the label colors.
    @Test func theStatusColorsDrawOnlyMarks() throws {
        let marks: [Regex<Substring>] = [
            /\.foregroundStyle\(palette\.markInk, kind == \.warning \? palette\.warn : palette\.crit\)$/,
            /Circle\(\)\.fill\(/, /case \.(?:warn|crit): palette\.(?:warn|crit)$/,
            /Text\("\\u\{2713\}"\)\.font\(\.ui\(11, \.bold\)\)\.foregroundStyle\(palette\.good\)$/,
        ]
        var seen = 0
        for (path, text) in try Self.lookSources() where path != "Palette.swift" {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            for (index, line) in lines.enumerated()
            where line.contains(/palette\.(?:warn|crit|good)\b/) {
                seen += 1
                let mark = marks.contains { line.contains($0) }
                #expect(mark, "\(path):\(index + 1) draws a status color on words: \(line)")
            }
        }
        #expect(seen >= 9, "\(seen) status marks")
    }

    /// The longest runs along rows of pixels within a step and a half of `color`.
    static func runs(_ picture: PNGPixels, of color: RGBA, atLeast length: Int) -> Int {
        var count = 0
        for y in 0..<picture.height {
            var x = 0
            while x < picture.width {
                guard picture.color(x, y).isNear(color) else {
                    x += 1
                    continue
                }
                let first = x
                while x + 1 < picture.width && picture.color(x + 1, y).isNear(color) { x += 1 }
                if x - first + 1 >= length { count += 1 }
                x += 1
            }
        }
        return count
    }

    @Test func theRenderDrawsFlatCopperBarsAndTheIconInCopper() throws {
        try AppSurfaceTests.withRenderRoot { root in
            let repo = root.appendingPathComponent("repo")
            let home = root.appendingPathComponent("home")
            for flag in [["--render", "build/r"], ["--iconset", "build/i"]] {
                let (status, _) = try AppSurfaceTests.renderFlag(flag, cwd: repo, home: home)
                try #require(status == 0, "\(flag)")
            }
            for mode in ["light", "dark"] {
                let picture = try PNGPixels(repo.appendingPathComponent("build/r/menu-\(mode).png"))
                let accent = try Self.token(Self.palette(mode), "accent", mode)
                // Each bar is one color from end to end: a run of it 60 pixels long or more.
                let bars = Self.runs(picture, of: accent, atLeast: 60)
                #expect(bars >= 48, "\(mode): \(bars) rows of bar")
            }
            let icon = try PNGPixels(repo.appendingPathComponent("build/i/icon_512x512.png"))
            let (top, bottom) = (icon.color(256, 60), icon.color(256, 452))
            #expect(top.a == 1 && bottom.a == 1 && icon.color(5, 5).a == 0)
            #expect(top.luminance > bottom.luminance, "icon \(top) to \(bottom)")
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
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw Unreadable(description: "cannot read \(url.lastPathComponent)") }
        try self.init(image)
    }

    init(_ image: CGImage) throws {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw Unreadable(description: "no sRGB color space")
        }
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
        guard drawn else { throw Unreadable(description: "cannot draw the picture") }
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

    /// The highest alpha of a pixel drawn in `color`, read without its alpha; 0 when none is.
    func strongest(_ color: RGBA) -> Double {
        var top = 0.0
        for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] > 0 {
            let a = Double(bytes[i + 3]) / 255
            let seen = RGBA(
                r: Double(bytes[i]) / 255 / a, g: Double(bytes[i + 1]) / 255 / a,
                b: Double(bytes[i + 2]) / 255 / a)
            if a > top && seen.isNear(color) { top = a }
        }
        return top
    }

    /// The bounds of the pixels drawn in `color`, read without their alpha, from column `x` on,
    /// at `alpha` or more; nil when none is.
    func box(of color: RGBA, from x: Int, alpha: Double = 0.99) -> (
        minX: Int, maxX: Int, minY: Int, maxY: Int
    )? {
        var found: (minX: Int, maxX: Int, minY: Int, maxY: Int)?
        for py in 0..<height {
            for px in max(0, x)..<width {
                let i = (py * width + px) * 4
                let a = Double(bytes[i + 3]) / 255
                guard a >= alpha else { continue }
                let seen = RGBA(
                    r: Double(bytes[i]) / 255 / a, g: Double(bytes[i + 1]) / 255 / a,
                    b: Double(bytes[i + 2]) / 255 / a)
                guard seen.isNear(color) else { continue }
                let old = found ?? (px, px, py, py)
                found = (min(old.minX, px), max(old.maxX, px), min(old.minY, py), max(old.maxY, py))
            }
        }
        return found
    }

    /// How far apart the first and last pixels drawn in `color` are on row `y`, from column `x`
    /// on; 0 when none is.
    func span(of color: RGBA, row y: Int, from x: Int, alpha: Double = 0.99) -> Int {
        var first: Int?
        var last = 0
        for px in max(0, x)..<width {
            let i = (y * width + px) * 4
            let a = Double(bytes[i + 3]) / 255
            guard a >= alpha else { continue }
            let seen = RGBA(
                r: Double(bytes[i]) / 255 / a, g: Double(bytes[i + 1]) / 255 / a,
                b: Double(bytes[i + 2]) / 255 / a)
            guard seen.isNear(color) else { continue }
            if first == nil { first = px }
            last = px
        }
        return first.map { last - $0 + 1 } ?? 0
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
