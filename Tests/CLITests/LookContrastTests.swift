import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// Contrast of the copper accent and the status colors against the light and dark appearance of
/// the system's own menu material and window background, which the app no longer tints.
@Suite struct LookContrastTests {
    /// A color that sits under another in the model, with where it was sampled.
    struct Surface {
        let name: String
        let color: RGBA
    }

    /// The reference surfaces per appearance: the app's own menu panel over a real backdrop, and
    /// the Manage window. Over a translucent material a floor holds only on the backdrops it was
    /// measured on, so these claim no more than that. The panel bands are from the macOS 14 VM's
    /// pictures of the panel over that system's default wallpaper, with one account and with
    /// eleven: each is the most common color of one 2x pixel row, 62 to 80 percent across, at the
    /// lightest, the darkest and the warmest rows. The window samples are the Manage window's own.
    /// The system's Control Center Sound view in dark mode, #72706A over a light backdrop, is a
    /// different view, not this panel, so it holds no floor here: the dark marks read 2.33 (copper
    /// and critical), 2.45 (the green dot) and 2.70 (warning) on it.
    static let surfaces: [String: [Surface]] = [
        "light": [
            // Eleven accounts, light, row 70.
            Surface(name: "panel top", color: RGBA(hex: 0xE6E6E2)),
            // Eleven accounts, light, row 550.
            Surface(name: "panel darkest", color: RGBA(hex: 0xAEB7BD)),
            // Eleven accounts, light, row 1070.
            Surface(name: "panel warm", color: RGBA(hex: 0xC8BFA1)),
            Surface(name: "window", color: RGBA(hex: 0xEDEEEE)),
        ],
        "dark": [
            // One account, dark, row 70.
            Surface(name: "panel top", color: RGBA(hex: 0x605F5B)),
            // Eleven accounts, dark, row 590.
            Surface(name: "panel darkest", color: RGBA(hex: 0x232A2F)),
            // Eleven accounts, dark, row 1030.
            Surface(name: "panel warm", color: RGBA(hex: 0x3D3222)),
            Surface(name: "window", color: RGBA(hex: 0x2B2D2C)),
        ],
    ]

    /// How far above its floor each pair holds: the surfaces are samples of a see-through
    /// material, and one 8-bit step can move a ratio by about one percent.
    static let headroom = 1.03

    /// The macOS 27 panel's surfaces, measured on the running app with the screen unlocked; none
    /// are measured yet.
    static let macOS27Surfaces: [String: [Surface]] = ["light": [], "dark": []]

    static func allSurfaces(_ mode: String) throws -> [Surface] {
        try #require(surfaces[mode]) + (macOS27Surfaces[mode] ?? [])
    }

    struct Pair {
        let rule: String
        let tokens: [String]
        let on: String
        let foreground: RGBA
        let background: RGBA
        let floor: Double

        var ratio: Double { RGBA.contrast(foreground, background) }
    }

    /// The alpha of the selected badge's fill, as ManageControls writes it.
    static func selectedBadgeAlpha() throws -> Double {
        let code = try AppSurfaceTests.source("Manage/ManageControls.swift")
        let found = try #require(code.firstMatch(of: /palette\.onAccent\.opacity\(([0-9.]+)\)/))
        return try #require(Double(found.output.1))
    }

    /// Every pair of colors the app draws one on another, with its floor: 4.5 for text and 3 for
    /// bars, marks and rings. A status's words take the system's label colors beside its mark.
    static func pairs(_ t: [String: RGBA], _ mode: String) throws -> [Pair] {
        func get(_ name: String) throws -> RGBA { try ColorSchemeTests.token(t, name, mode) }
        var out: [Pair] = []
        for surface in try allSurfaces(mode) {
            let s = surface.color
            let track = try get("track").over(s)
            let marks: [(String, String)] = [
                ("usage bar", "accent"), ("usage bar", "warn"), ("usage bar", "crit"),
                ("radio and main mark", "accent"), ("in-use and status dot", "good"),
                ("status dot", "crit"), ("warning triangle", "warn"), ("error triangle", "crit"),
            ]
            for (rule, name) in marks {
                out.append(
                    Pair(
                        rule: rule, tokens: [name], on: surface.name,
                        foreground: try get(name).over(s), background: s, floor: 3))
            }
            for name in ["accent", "warn", "crit"] {
                out.append(
                    Pair(
                        rule: "usage bar on its track", tokens: [name, "track"],
                        on: surface.name, foreground: try get(name), background: track,
                        floor: 3))
            }
            // The filled badge variant: the main badge's text and the ends badge's triangle on
            // their fills over the surface.
            out.append(
                Pair(
                    rule: "main badge text", tokens: ["badgeMainInk", "badgeMainBg"],
                    on: surface.name, foreground: try get("badgeMainInk"),
                    background: try get("badgeMainBg").over(s), floor: 4.5))
            out.append(
                Pair(
                    rule: "ends badge triangle", tokens: ["warn", "endsBg"], on: surface.name,
                    foreground: try get("warn"), background: try get("endsBg").over(s), floor: 3))
        }
        let fill = try get("accentFill")
        let onFill: [(String, String, RGBA, Double)] = [
            ("text on the accent fill and the hover", "onAccent", try get("onAccent"), 4.5),
            (
                "soft text on the accent fill", "onAccentSoft", try get("onAccentSoft").over(fill),
                4.5
            ),
        ]
        for (rule, name, color, floor) in onFill {
            out.append(
                Pair(
                    rule: rule, tokens: [name, "accentFill"], on: "accent fill", foreground: color,
                    background: fill, floor: floor))
        }
        let badge = RGBA(r: 1, g: 1, b: 1, a: try selectedBadgeAlpha()).over(fill)
        out.append(
            Pair(
                rule: "selected badge text", tokens: ["onAccent", "accentFill"],
                on: "accent fill", foreground: try get("onAccent"), background: badge, floor: 4.5))
        // The selected row's status dot: its ring on the fill, and the dot against its ring.
        let ring = try get("selectedRing").over(fill)
        out.append(
            Pair(
                rule: "ring on the selected row", tokens: ["selectedRing", "accentFill"],
                on: "accent fill", foreground: ring, background: fill, floor: 3))
        for name in ["good", "crit"] {
            out.append(
                Pair(
                    rule: "status dot in its ring", tokens: [name, "selectedRing", "accentFill"],
                    on: "selected ring", foreground: try get(name), background: ring, floor: 3))
        }
        // The mark inside each triangle and a done step's check, on the fill under it.
        for (name, floor) in [("warn", 3.0), ("crit", 3.0), ("good", 4.5)] {
            out.append(
                Pair(
                    rule: "mark in a triangle or a done step", tokens: ["triangleMark", name],
                    on: name, foreground: try get("triangleMark"), background: try get(name),
                    floor: floor))
        }
        return out
    }

    static func failures(_ t: [String: RGBA], _ mode: String) throws -> [Pair] {
        try pairs(t, mode).filter { $0.ratio < $0.floor * headroom }
    }

    @Test func everyPairHoldsItsFloorOnTheSystemBackgroundsInBothAppearances() throws {
        for mode in ["light", "dark"] {
            let tokens = try ColorSchemeTests.palette(mode)
            let all = try Self.pairs(tokens, mode)
            #expect(all.count > 40, "\(mode): \(all.count) pairs")
            for pair in all {
                #expect(
                    pair.ratio >= pair.floor * Self.headroom,
                    "\(mode) \(pair.rule) \(pair.tokens) on \(pair.on): \(pair.ratio)")
            }
        }
    }

    @Test func everyTokenThatDrawsIsHeldByAPair() throws {
        let held =
            ["accent", "accentFill", "onAccent", "onAccentSoft", "track", "warn", "crit", "good"]
            + ["triangleMark", "selectedRing", "badgeMainBg", "badgeMainInk", "endsBg"]
        for mode in ["light", "dark"] {
            let named = Set(
                try Self.pairs(try ColorSchemeTests.palette(mode), mode).flatMap(\.tokens))
            for token in held { #expect(named.contains(token), "\(mode) \(token)") }
            // The pool badge's fill carries the system's secondary label, which the system sets.
            #expect(Set(held + ["badgeBg"]) == ColorSchemeTests.expectedTokens)
        }
    }

    /// The color `amount` of the way from `color` to `end`.
    static func move(_ color: RGBA, to end: RGBA, _ amount: Double) -> RGBA {
        RGBA(
            r: color.r + (end.r - color.r) * amount, g: color.g + (end.g - color.g) * amount,
            b: color.b + (end.b - color.b) * amount, a: color.a)
    }

    @Test func aTokenThatMovesUnderItsBarFailsAPairThatNamesIt() throws {
        let white = RGBA(hex: 0xFFFFFF)
        let black = RGBA(hex: 0x000000)
        // Each move goes the way that hurts: lighter where the token reads against a light
        // surface or under white text, darker where it reads on a dark one.
        let moves: [(mode: String, token: String, color: (RGBA) -> RGBA)] = [
            ("light", "accent", { Self.move($0, to: white, 0.30) }),
            ("dark", "accent", { Self.move($0, to: black, 0.40) }),
            ("light", "accentFill", { Self.move($0, to: white, 0.30) }),
            ("dark", "accentFill", { Self.move($0, to: white, 0.30) }),
            ("light", "onAccent", { Self.move($0, to: black, 0.45) }),
            ("light", "warn", { Self.move($0, to: white, 0.30) }),
            ("dark", "warn", { Self.move($0, to: black, 0.55) }),
            ("light", "crit", { Self.move($0, to: white, 0.45) }),
            ("dark", "crit", { Self.move($0, to: black, 0.55) }),
            ("light", "good", { Self.move($0, to: white, 0.45) }),
            ("dark", "good", { Self.move($0, to: black, 0.50) }),
            ("light", "triangleMark", { Self.move($0, to: black, 0.60) }),
            ("dark", "triangleMark", { Self.move($0, to: white, 0.70) }),
            ("light", "selectedRing", { Self.move($0, to: black, 0.45) }),
            ("dark", "selectedRing", { Self.move($0, to: white, 0.50) }),
            ("light", "badgeMainInk", { Self.move($0, to: white, 0.50) }),
            ("dark", "badgeMainInk", { Self.move($0, to: black, 0.70) }),
            ("light", "track", { _ in RGBA(r: 0, g: 0, b: 0, a: 0.60) }),
            ("dark", "track", { _ in RGBA(r: 1, g: 1, b: 1, a: 0.60) }),
        ]
        for (mode, token, change) in moves {
            var tokens = try ColorSchemeTests.palette(mode)
            #expect(try Self.failures(tokens, mode).isEmpty, "\(mode) starts clean")
            tokens[token] = change(try ColorSchemeTests.token(tokens, token, mode))
            let broken = try Self.failures(tokens, mode)
            #expect(!broken.isEmpty, "\(mode) \(token) moved and nothing failed")
            for pair in broken {
                #expect(pair.tokens.contains(token), "\(mode) \(token): \(pair.rule)")
            }
        }
    }

    @Test func theNormalWarningAndCriticalBarsStandApartInBothAppearances() throws {
        for mode in ["light", "dark"] {
            let tokens = try ColorSchemeTests.palette(mode)
            let bars = try ["accent", "warn", "crit"].map {
                try ColorSchemeTests.token(tokens, $0, mode)
            }
            for (i, j) in [(0, 1), (0, 2), (1, 2)] {
                let apart = RGBA.distance(bars[i], bars[j])
                #expect(apart >= 0.06, "\(mode) bars \(i) and \(j): \(apart)")
                #expect(abs(bars[i].hue - bars[j].hue) >= 12, "\(mode) hues \(i) and \(j)")
            }
        }
    }

    /// The fill under white text is one copper in both appearances; the bars and marks move off
    /// it the way each background needs: lighter in dark mode, darker in light mode.
    @Test func theAccentFillIsOneCopperAndTheBarsMoveWithTheBackground() throws {
        let light = try ColorSchemeTests.palette("light")
        let dark = try ColorSchemeTests.palette("dark")
        #expect(dark["accentFill"]!.luminance < dark["accent"]!.luminance)
        #expect(light["accent"]!.luminance < light["accentFill"]!.luminance)
        #expect(dark["accentFill"]!.isNear(light["accentFill"]!))
    }

    /// Stale rows with a normal, a warning and a critical bar, an in-use dot and an end date's
    /// triangle, as the menu builds them from a status file.
    static let staleStatus = """
        {
          "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
          "next": {
            "all": { "label": null, "reason": "No account has room." },
            "fable": { "label": null, "reason": "No account has room." }
          },
          "accounts": [
            { "label": "lab", "email": "lab@example.com", "role": "pool", "state": "ok",
              "endsAt": "2026-11-11",
              "weekly": { "usedPercent": 41.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": 20000, "inUse": { "count": 1, "sessions": [] } },
            { "label": "spare-a", "email": "spare-a@example.com", "role": "pool", "state": "ok",
              "weekly": { "usedPercent": 85.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": 20000, "inUse": { "count": 0, "sessions": [] } },
            { "label": "spare-b", "email": "spare-b@example.com", "role": "pool", "state": "ok",
              "weekly": { "usedPercent": 97.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": 20000, "inUse": { "count": 0, "sessions": [] } }
          ]
        }
        """

    /// The stale rows drawn as the menu draws them, at 2x.
    @MainActor static func staleRows(_ scheme: ColorScheme) throws -> PNGPixels {
        let screen = RenderScenes.screen(staleStatus)
        guard case .accounts(let accounts) = screen else {
            throw PNGPixels.Unreadable(description: "not an accounts screen: \(screen)")
        }
        #expect(accounts.rows.count == 3 && accounts.rows.allSatisfy(\.dimmed))
        let palette = Palette.of(scheme)
        let rows = VStack(alignment: .leading, spacing: 12) {
            ForEach(accounts.rows) { RowView(model: $0, palette: palette, copy: { _ in }) }
        }
        .frame(width: MenuMetrics.width - 28).padding(14).environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: rows)
        renderer.scale = 2
        return try PNGPixels(try #require(renderer.cgImage))
    }

    /// The one text held below 4.5:1: Manage's Remove button keeps the system's destructive red,
    /// Apple's own convention for it, by the owner's call on 2026-12-09. The word "Remove" and the
    /// typed-label confirm sheet also guard the action. No other text is exempt.
    static let belowTextFloor = ["Remove button text"]

    /// The lowest ratios measured for the Remove red on the Manage window on macOS 27.2: the
    /// light red 233,21,45 on EDEEEE and the dark system red 255,66,69 on 2B2D2C, the window
    /// background the buttons sit on.
    static let removeMeasured: [String: Double] = ["light": 3.91, "dark": 4.04]

    @Test func onlyTheRemoveTextIsExemptFromTheTextFloorAndItHoldsItsMeasuredRatio() throws {
        #expect(Self.belowTextFloor == ["Remove button text"])
        for mode in ["light", "dark"] {
            let all = try Self.pairs(try ColorSchemeTests.palette(mode), mode)
            for pair in all {
                #expect(
                    !Self.belowTextFloor.contains(pair.rule),
                    "\(mode) \(pair.rule) is held to its floor, not exempt")
            }
            let window = try #require(
                try Self.allSurfaces(mode).first { $0.name == "window" }, "\(mode) no window")
            let red = try DangerButtonInkTests.removeRed(mode)
            let ratio = RGBA.contrast(red, window.color)
            let measured = try #require(Self.removeMeasured[mode])
            // The system red moves a little between macOS versions, so the exact pin holds only where it was measured.
            let bound =
                ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27
                ? measured - 0.005 : 3.0
            #expect(ratio >= bound, "\(mode) Remove red on the window: \(ratio)")
            #expect(ratio >= 3, "\(mode) Remove on the window: \(ratio)")
        }
    }

    /// The flat render of a Remove button draws the system's red; any other button does not.
    @MainActor @Test func theFlatRemoveButtonIsDrawnInTheSystemRed() throws {
        for (mode, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let red = try DangerButtonInkTests.removeRed(mode)
            func drawn(_ style: ChromeStyle) throws -> PNGPixels {
                let button = ChromeButton(title: "Remove", style: style, outlined: true) {}
                    .environment(\.colorScheme, scheme).environment(\.flatMaterials, true)
                    .padding(8)
                let renderer = ImageRenderer(content: button)
                renderer.scale = 2
                return try PNGPixels(try #require(renderer.cgImage))
            }
            #expect(try drawn(.danger).strongest(red) >= 0.9, "\(mode) Remove is not red")
            #expect(try drawn(.normal).strongest(red) == 0, "\(mode) a normal button is red")
        }
    }

    /// A stale row dims its text only. Its bars, dot and triangle draw at full strength, so each
    /// bar as drawn holds 3:1 on every surface and against its track.
    @MainActor @Test func aStaleRowDimsOnlyItsTextAndItsBarsHoldTheirFloors() throws {
        for (mode, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let tokens = try ColorSchemeTests.palette(mode)
            let picture = try Self.staleRows(scheme)
            let track = try ColorSchemeTests.token(tokens, "track", mode)
            for name in ["accent", "warn", "crit", "good"] {
                let token = try ColorSchemeTests.token(tokens, name, mode)
                let alpha = picture.strongest(token)
                #expect(alpha >= 0.99, "\(mode) stale \(name) drawn at \(alpha)")
                guard name != "good" else { continue }
                let bar = RGBA(r: token.r, g: token.g, b: token.b, a: alpha)
                let groove = RGBA(r: track.r, g: track.g, b: track.b, a: track.a * alpha)
                for surface in try Self.allSurfaces(mode) {
                    let s = surface.color
                    for (under, what) in [(s, "the surface"), (groove.over(s), "its track")] {
                        let ratio = RGBA.contrast(bar.over(under), under)
                        #expect(
                            ratio >= 3 * Self.headroom,
                            "\(mode) stale \(name) bar on \(what) over \(surface.name): \(ratio)")
                    }
                }
            }
            let ink = scheme == .dark ? RGBA(hex: 0xFFFFFF) : RGBA(hex: 0x000000)
            let text = picture.strongest(ink)
            #expect(text > 0.3 && text <= 0.7, "\(mode) stale text drawn at \(text)")
        }
    }

    /// One stale pool or main account, as a status file holds it.
    static func staleAccount(
        _ label: String, role: String = "pool", used: Double, ends: Bool = false, inUse: Int = 0
    ) -> String {
        let endsAt = ends ? #""endsAt": "2026-11-11","# : ""
        return """
            { "label": "\(label)", "email": "\(label)@example.com", "role": "\(role)",
              "state": "ok", \(endsAt)
              "weekly": { "usedPercent": \(used), "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": 20000, "inUse": { "count": \(inUse), "sessions": [] } }
            """
    }

    /// One stale row drawn as the menu draws it, at 2x, with 14 points around it.
    @MainActor static func staleRow(_ account: String, _ scheme: ColorScheme) throws -> PNGPixels {
        let status = """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
              "next": { "all": { "label": null, "reason": "No account has room." },
                        "fable": { "label": null, "reason": "No account has room." } },
              "accounts": [ \(account) ] }
            """
        guard case .accounts(let accounts) = RenderScenes.screen(status), accounts.rows.count == 1,
            let model = accounts.rows.first, model.dimmed
        else { throw PNGPixels.Unreadable(description: "not one stale row") }
        let view = RowView(model: model, palette: Palette.of(scheme), copy: { _ in })
            .frame(width: MenuMetrics.width - 28).padding(14).environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return try PNGPixels(try #require(renderer.cgImage))
    }

    /// A stale row dims its text only: its bar's mark, the note's triangle, the end date's
    /// triangle, the main mark and the in-use dot each draw at full strength, found where each
    /// sits, so one dimmed with the text fails here. An error row is never stale, so its octagon
    /// has no dim to hold out of.
    @MainActor @Test func aStaleRowKeepsEveryStatusMarkAtFullStrength() throws {
        for (mode, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let tokens = try ColorSchemeTests.palette(mode)
            let warn = try ColorSchemeTests.token(tokens, "warn", mode)
            let crit = try ColorSchemeTests.token(tokens, "crit", mode)
            let accent = try ColorSchemeTests.token(tokens, "accent", mode)
            let good = try ColorSchemeTests.token(tokens, "good", mode)
            // The value column: the row's percentage column; the header: the first 22 points.
            let column = 2 * (Int(MenuMetrics.width) - 28 + 14 - Int(MenuMetrics.valueColumn))
            let header = 2 * (14 + 22)
            for (name, used, color) in [("warning", 85.0, warn), ("critical", 97.0, crit)] {
                let picture = try Self.staleRow(Self.staleAccount("lab", used: used), scheme)
                #expect(
                    picture.box(of: color, from: column) != nil,
                    "\(mode) stale \(name) bar's mark is dimmed")
            }
            // A normal bar: the note's triangle is the only warning color in the row.
            let note = try Self.staleRow(Self.staleAccount("lab", used: 41), scheme)
            #expect(note.box(of: warn, from: 0) != nil, "\(mode) stale note's triangle is dimmed")
            // The end date's triangle is the topmost warning-colored pixel, above the note's.
            let ends = try Self.staleRow(Self.staleAccount("lab", used: 41, ends: true), scheme)
            let triangle = try #require(ends.box(of: warn, from: 0), "\(mode) no triangle")
            #expect(triangle.minY < header, "\(mode) stale ends triangle is dimmed")
            // The main mark is the topmost copper pixel, above the bar's fill.
            let main = try Self.staleRow(Self.staleAccount("lab", role: "main", used: 41), scheme)
            let dot = try #require(main.box(of: accent, from: 0), "\(mode) no main mark")
            #expect(dot.minY < header, "\(mode) stale main mark is dimmed")
            let inUse = try Self.staleRow(Self.staleAccount("lab", used: 41, inUse: 2), scheme)
            #expect(inUse.box(of: good, from: 0) != nil, "\(mode) stale in-use dot is dimmed")
        }
    }

    /// A text that is only its title is left out, so no empty line or gap is drawn for it.
    @Test func anErrorTextThatIsEmptyDrawsNoLine() throws {
        let row = try AppSurfaceTests.source("RowView.swift")
        #expect(try Self.chain(from: "Text(e.text)", in: row).contains(".font(.ui(11.5))"))
        #expect(row.contains("if !e.text.isEmpty {"))
        let manage = try AppSurfaceTests.source("Manage/ManageContent.swift")
        #expect(manage.contains("if !problem.text.isEmpty {"))
    }

    /// Every section header, the panel's Next launch, Expiring soon and engine headers and each
    /// group title in Manage accounts, is bold and in the primary label color, drawn by one style.
    @Test func everySectionHeaderIsBoldInThePrimaryLabelColor() throws {
        let panel = try AppSurfaceTests.source("PanelView.swift")
        let style = try #require(
            AppSurfaceTests.block(after: "func sectionHeaderStyle() -> some View", in: panel))
        #expect(style.contains("font(.ui(MenuMetrics.headerSize, .bold))"))
        #expect(style.contains(".foregroundStyle(Color(nsColor: .labelColor))"))
        #expect(!style.contains("secondary"))
        let header = try #require(
            AppSurfaceTests.block(after: "struct SectionHeader: View", in: panel))
        #expect(header.contains("Text(title).sectionHeaderStyle()"))
        #expect(header.contains(".accessibilityAddTraits(.isHeader)"))
        #expect(panel.components(separatedBy: "SectionHeader(title:").count - 1 == 2)
        let engine = try #require(
            AppSurfaceTests.block(after: "struct EngineHeader: View", in: panel))
        #expect(engine.contains("Text(title).sectionHeaderStyle()"))
        #expect(engine.contains(".accessibilityAddTraits(.isHeader)"))
        // Manage accounts titles its groups through the same style.
        let manage = try AppSurfaceTests.source("Manage/ManageContent.swift")
        #expect(manage.contains("Text(title).sectionHeaderStyle()"))
        #expect(!manage.contains("Section(title)"))
        // No other title in the panel or the window is drawn as a header by hand.
        for (path, text) in try AppSurfaceTests.appSources() where !path.hasPrefix("Readme") {
            #expect(!text.contains("Text(title).font(.ui(11, .semibold))"), "\(path)")
            #expect(!text.contains("Section(title)"), "\(path)")
        }
    }

    /// The strongest alpha of the pixels drawn in `ink` within the rows and columns given.
    static func strongest(
        _ ink: RGBA, in picture: PNGPixels, rows: Range<Int>, columns: Range<Int>
    ) -> Double {
        var top = 0.0
        for y in rows.clamped(to: 0..<picture.height) {
            for x in columns.clamped(to: 0..<picture.width) {
                let seen = picture.color(x, y)
                guard seen.a > 0 else { continue }
                let plain = RGBA(r: seen.r / seen.a, g: seen.g / seen.a, b: seen.b / seen.a)
                if seen.a > top && plain.isNear(ink) { top = seen.a }
            }
        }
        return top
    }

    /// The Next launch header and every row under it, the no-room line and the detail at the
    /// trailing edge too, draw in the primary label color, never the secondary one, in both
    /// appearances. The primary color draws its ink at about 85 percent, the secondary at 50.
    @MainActor @Test func theNextLaunchHeaderAndEveryRowDrawInThePrimaryLabelColor() throws {
        let models = [
            NextModel.picks(all: "personal", fable: "lab"), .picks(all: nil, fable: nil),
            .picks(all: "personal", fable: nil), .picks(all: nil, fable: "lab"),
            .picks(all: "lab", fable: "lab"),
        ]
        for (mode, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let ink = scheme == .dark ? RGBA(hex: 0xFFFFFF) : RGBA(hex: 0x000000)
            for model in models {
                let view = NextSection(model: model, palette: Palette.of(scheme))
                    .frame(width: MenuMetrics.width - 28).environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let picture = try PNGPixels(try #require(renderer.cgImage))
                let row = 2 * Int(MenuMetrics.row)
                try #require(picture.height == row * (model.rows.count + 1), "\(mode) \(model)")
                let leading = 0..<(picture.width / 2)
                let trailing = (picture.width / 2)..<picture.width
                let header = Self.strongest(ink, in: picture, rows: 0..<row, columns: leading)
                #expect(header >= 0.75, "\(mode) Next launch drawn at \(header)")
                for (index, next) in model.rows.enumerated() {
                    let band = (row * (index + 1))..<(row * (index + 2))
                    let title = Self.strongest(ink, in: picture, rows: band, columns: leading)
                    #expect(title >= 0.75, "\(mode) \(next.title) drawn at \(title)")
                    guard !next.detail.isEmpty else { continue }
                    let detail = Self.strongest(ink, in: picture, rows: band, columns: trailing)
                    #expect(detail >= 0.75, "\(mode) \(next.detail) drawn at \(detail)")
                }
            }
        }
    }

    /// The lines of the call that starts at `marker` and of the modifiers chained under it.
    static func chain(from marker: String, in text: String) throws -> String {
        let lines = text.components(separatedBy: "\n")
        let start = try #require(
            lines.firstIndex { $0.contains(marker) }, "\(marker) is not in the source")
        var out = [lines[start]]
        for line in lines[(start + 1)...] {
            guard line.trimmingCharacters(in: .whitespaces).hasPrefix(".") else { break }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }

    /// The bar speaks its name, its reset and its value, so the texts beside it stay silent and
    /// nothing is read twice. A hosted test cannot read SwiftUI's accessibility tree, so this
    /// pins each site in the source the way the status mark sites are pinned.
    @Test func theTextsThatRepeatWhatTheBarSpeaksAreHiddenFromVoiceOver() throws {
        let row = try AppSurfaceTests.source("RowView.swift")
        let meter = try AppSurfaceTests.source("Meter.swift")
        for marker in ["Text(model.valueText)", "Text(model.name)", "Text(reset)"] {
            let chain = try Self.chain(from: marker, in: row)
            #expect(chain.contains(".accessibilityHidden(true)"), "\(marker) is read twice")
        }
        // The bar itself is the one element that speaks them.
        let bar = try #require(AppSurfaceTests.block(after: "struct MeterBar: View", in: meter))
        #expect(bar.contains(".accessibilityLabel(model.accessibilityLabel)"))
        #expect(bar.contains(".accessibilityValue(model.accessibilityValue)"))
        let barCall = try Self.chain(from: "MeterBar(model: model", in: row)
        #expect(barCall.contains(".accessibilityHint("))
    }

    /// Rows whose All models bar is normal, warning and critical, as the menu builds them.
    static let toneStatus = """
        {
          "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
          "next": {
            "all": { "label": null, "reason": "No account has room." },
            "fable": { "label": null, "reason": "No account has room." }
          },
          "accounts": [
            { "label": "lab", "email": "lab@example.com", "role": "pool", "state": "ok",
              "weekly": { "usedPercent": 41.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": 60, "inUse": { "count": 0, "sessions": [] } },
            { "label": "spare-a", "email": "spare-a@example.com", "role": "pool", "state": "ok",
              "weekly": { "usedPercent": 85.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": 60, "inUse": { "count": 0, "sessions": [] } },
            { "label": "spare-b", "email": "spare-b@example.com", "role": "pool", "state": "ok",
              "weekly": { "usedPercent": 97.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": 60, "inUse": { "count": 0, "sessions": [] } }
          ]
        }
        """

    /// A warning and a critical bar each show their triangle just before the percentage on the
    /// bar's own line, and a normal bar shows none, so the three never differ by hue alone.
    @MainActor @Test func aWarningOrCriticalBarShowsItsMarkBesideThePercentage() throws {
        let screen = RenderScenes.screen(Self.toneStatus)
        guard case .accounts(let accounts) = screen else {
            throw PNGPixels.Unreadable(description: "not an accounts screen: \(screen)")
        }
        let meters = accounts.rows.compactMap { row -> MeterModel? in
            if case .meters(let m) = row.body { return m.all }
            return nil
        }
        #expect(meters.map(\.tone) == [.normal, .warn, .crit])
        for (mode, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let tokens = try ColorSchemeTests.palette(mode)
            let warn = try ColorSchemeTests.token(tokens, "warn", mode)
            let crit = try ColorSchemeTests.token(tokens, "crit", mode)
            let ink = scheme == .dark ? RGBA(hex: 0xFFFFFF) : RGBA(hex: 0x000000)
            for meter in meters {
                let line = MeterLine(model: meter, palette: Palette.of(scheme)).frame(width: 340)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: line)
                renderer.scale = 2
                let picture = try PNGPixels(try #require(renderer.cgImage))
                // The value's column: the line's percentage column.
                let column = picture.width - 2 * Int(MenuMetrics.valueColumn)
                let marks = [
                    (MeterTone.warn, picture.box(of: warn, from: column)),
                    (MeterTone.crit, picture.box(of: crit, from: column)),
                ]
                let text = try #require(picture.box(of: ink, from: column, alpha: 0.3))
                for (tone, box) in marks where tone != meter.tone {
                    #expect(box == nil, "\(mode) \(meter.tone) line shows a \(tone) mark")
                }
                guard meter.tone != .normal else { continue }
                let mark = try #require(
                    marks.first { $0.0 == meter.tone }?.1, "\(mode) \(meter.tone) has no mark")
                let gap = text.minX - mark.maxX
                #expect(gap > 0 && gap <= 14, "\(mode) \(meter.tone): \(gap) pixels from its value")
                #expect(mark.minY <= text.maxY && text.minY <= mark.maxY, "\(mode) \(meter.tone)")
                // A quarter down and a quarter up the mark: a triangle widens downward, an
                // octagon is as wide at both.
                let color = meter.tone == .warn ? warn : crit
                let quarter = (mark.maxY - mark.minY) / 4
                let top = picture.span(of: color, row: mark.minY + quarter, from: column)
                let bottom = picture.span(of: color, row: mark.maxY - quarter, from: column)
                if meter.tone == .warn {
                    #expect(Double(top) < Double(bottom) * 0.7, "\(mode) triangle \(top) \(bottom)")
                } else {
                    #expect(abs(top - bottom) <= 2, "\(mode) octagon \(top) \(bottom)")
                }
            }
        }
    }

    /// The system's marks: a filled triangle for a warning, a filled octagon for a reached limit
    /// or an error. VoiceOver reads each one's meaning, not its shape.
    @MainActor @Test func theStatusMarksAreTheSystemsShapesAndSpeakTheirMeaning() throws {
        let row = try AppSurfaceTests.source("RowView.swift")
        let mark = try #require(AppSurfaceTests.block(after: "struct StatusMark: View", in: row))
        #expect(mark.contains(".accessibilityLabel(kind.spoken)"))
        #expect(mark.contains(".accessibilityHidden(!spoken)"))
        #expect(StatusMark.Kind.warning.symbol == "exclamationmark.triangle.fill")
        for kind in [StatusMark.Kind.nearLimit, .limitReached, .error] {
            #expect(kind.symbol == "exclamationmark.octagon.fill", "\(kind)")
        }
        #expect(
            StatusMark.Kind.allCases.map(\.spoken)
                == ["warning", "near limit", "limit reached", "error"])
        for kind in StatusMark.Kind.allCases {
            let image = NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil)
            #expect(image != nil, "\(kind.symbol) is not a system symbol here")
        }
    }

    /// The arguments of each status mark a source file draws, in order, white space folded.
    static func markSites(_ text: String) -> [String] {
        var out: [String] = []
        var rest = Substring(text)
        while let found = rest.range(of: "StatusMark(") {
            var depth = 1
            var index = found.upperBound
            while index < rest.endIndex && depth > 0 {
                if rest[index] == "(" { depth += 1 }
                if rest[index] == ")" { depth -= 1 }
                index = rest.index(after: index)
            }
            let inner = rest[found.upperBound..<rest.index(before: index)]
            out.append(ColorSchemeTests.folded(inner))
            rest = rest[index...]
        }
        return out
    }

    /// Every status mark in the app, by file: the octagon at each error and reached limit, the
    /// triangle at each warning, and silent where the words beside it already say it.
    static let expectedMarks: [String: [String]] = [
        "RowView.swift": [
            "kind: .warning, palette: palette",
            "kind: kind, palette: palette, spoken: note.style != .limit",
            "kind: .error, palette: palette",
            "kind: kind, palette: palette",
            "kind: kind, palette: palette",
        ],
        "PanelView.swift": [
            // A failed refresh and a rejected one, beside their words.
            "kind: .error, palette: palette, spoken: false",
            "kind: .error, palette: palette, spoken: false",
            // The banner's, which only ever shows an error.
            "kind: .error, palette: palette",
        ],
        "Manage/ManageContent.swift": [
            "kind: .error, palette: palette",
            "kind: .warning, palette: palette",
            "kind: .error, palette: palette, spoken: false",
            "kind: .error, palette: palette",
            "kind: kind, palette: palette",
        ],
        "Manage/ManageSheets.swift": ["kind: .error, palette: palette"],
    ]

    @Test func everyStatusMarkSiteUsesItsShapeAndSpeaksOnce() throws {
        for (path, text) in try AppSurfaceTests.appSources() {
            #expect(!text.contains("WarnTriangle"), "\(path) draws its own triangle")
            #expect(Self.markSites(text) == (Self.expectedMarks[path] ?? []), "\(path)")
        }
    }

    /// Critical bars at 95 and 99 percent, at 100, and a limited account, as the menu builds them.
    static let limitStatus = """
        {
          "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
          "next": {
            "all": { "label": null, "reason": "No account has room." },
            "fable": { "label": null, "reason": "No account has room." }
          },
          "accounts": [
            { "label": "lab", "email": "lab@example.com", "role": "pool", "state": "ok",
              "weekly": { "usedPercent": 95.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": 60 },
            { "label": "spare-a", "email": "spare-a@example.com", "role": "pool", "state": "ok",
              "weekly": { "usedPercent": 99.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": 60 },
            { "label": "spare-b", "email": "spare-b@example.com", "role": "pool", "state": "limited",
              "limited": { "window": "weekly", "until": "2026-11-12T02:00:00Z" },
              "weekly": { "usedPercent": 100.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": 60 }
          ]
        }
        """

    /// Every critical bar takes the octagon; VoiceOver reads it as near the limit below 100
    /// percent and as the limit reached at 100 and over. A limited account's note is marked with
    /// the octagon too, but the mark is not spoken there: the note's words, "Limited until ...",
    /// already say the account is limited, so nothing is read twice.
    @MainActor @Test func aCriticalBarIsNearItsLimitBelow100PercentAndAtItFrom100() throws {
        let screen = RenderScenes.screen(Self.limitStatus)
        guard case .accounts(let accounts) = screen else {
            throw PNGPixels.Unreadable(description: "not an accounts screen: \(screen)")
        }
        var meters = accounts.rows.compactMap { row -> MeterModel? in
            if case .meters(let m) = row.body { return m.all }
            return nil
        }
        try #require(meters.count == 3 && meters.allSatisfy { $0.tone == .crit })
        var over = meters[2]
        over.kind = .solid(1.2)
        meters.append(over)
        let marks = meters.map { MeterLine.mark(for: $0) }
        let spoken = marks.map { $0?.spoken }
        #expect(spoken == ["near limit", "near limit", "limit reached", "limit reached"])
        #expect(marks.allSatisfy { $0?.symbol == "exclamationmark.octagon.fill" })
        let notes = accounts.rows.flatMap(\.notes).filter { $0.text.hasPrefix("Limited") }
        try #require(notes.count == 1)
        let note = notes[0]
        #expect(RowView.mark(for: note) == .limitReached)
        #expect(RowView.mark(for: note)?.symbol == "exclamationmark.octagon.fill")
        #expect(note.style == .limit && note.text.hasPrefix("Limited until "))
        // The site hides the mark for exactly that style; every other note's mark is spoken.
        let row = try AppSurfaceTests.source("RowView.swift")
        #expect(row.contains("spoken: note.style != .limit"))
        #expect(!row.contains("spoken: note.style == .limit"))
    }
}
