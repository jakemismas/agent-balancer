import Foundation
import Testing

@testable import Core

/// Each block of text on the aurora draws on its own glass. The model stacks each kind of
/// block's tint over the aurora's darkest and brightest colors at full strength, then holds
/// every text and every mark in a text color to 4.5:1, and the bars, the radio and selection
/// rings and each triangle's mark to 3:1.
@Suite struct GlassBlockTests {
    /// The kinds of block `Backing` names; each tint is the palette's `<kind>Glass`.
    static let kinds = ["header", "next", "row", "menu", "alert", "list", "section", "footer"]

    /// A text, mark or shape a block draws: its token, the surface right under it, and the
    /// contrast it needs there.
    struct Mark {
        let place: String
        let token: String
        let color: RGBA
        let surface: RGBA
        let floor: Double

        var ratio: Double { RGBA.contrast(color.over(surface), surface) }
    }

    /// A kind's tint, `lowered` by an opacity step or not, over each of the aurora's extremes.
    static func glasses(_ kind: String, _ mode: String, lowered: Double = 0) throws -> [(
        String, RGBA
    )] {
        var tint = try ColorSchemeTests.token(ColorSchemeTests.palette(mode), "\(kind)Glass", mode)
        tint.a -= lowered
        let extremes = ColorSchemeTests.auroraExtremes(mode)
        #expect(extremes.count == 2 && ColorSchemeTests.aurora(mode).count == 3, "\(mode)")
        return extremes.map { ($0.0, tint.over($0.1)) }
    }

    /// What a block of `kind` draws over `glass`, its tint over one of the aurora's colors.
    static func marks(_ kind: String, on glass: RGBA, _ mode: String) throws -> [Mark] {
        let tokens = try ColorSchemeTests.palette(mode)
        func t(_ name: String) throws -> RGBA { try ColorSchemeTests.token(tokens, name, mode) }
        var out: [Mark] = []
        func text(_ inks: [String], on surface: RGBA, _ place: String) throws {
            for ink in inks {
                out.append(
                    Mark(place: place, token: ink, color: try t(ink), surface: surface, floor: 4.5))
            }
        }
        func shape(_ name: String, _ color: RGBA, on surface: RGBA, _ place: String) {
            out.append(Mark(place: place, token: name, color: color, surface: surface, floor: 3))
        }
        switch kind {
        case "header":
            // The title, the last reading's time, the refresh mark and the refresh state.
            try text(["text1", "text2", "text3", "crit"], on: glass, "the header")
        case "menu":
            try text(["text1", "text3", "crit"], on: glass, "a menu group")
            let accent = try t("accent").over(glass)
            try text(["onAccent", "onAccentSoft"], on: accent, "a hovered item")
            shape("accentRing", try t("accentRing"), on: glass, "a hovered item's ring")
        case "next":
            // The next pick and the empty-state card, along their fade.
            for step in 0...10 {
                let fill = try t("nextBg").toward(t("nextBgEnd"), Double(step) / 10).over(glass)
                try text(["text1", "text2"], on: fill, "the next pick at \(step * 10)%")
            }
            try text(["text1"], on: t("cardBg"), "a command")
        case "alert":
            try text(["text1", "crit"], on: t("errBg").over(glass), "an error box")
            try text(["text1"], on: t("cardBg"), "a command")
            shape("triangleMark", try t("triangleMark"), on: try t("crit"), "a triangle's mark")
        case "row":
            let hover = try t("hover").over(glass)
            for (name, under) in [("a row", glass), ("a hovered row", hover)] {
                try text(["text1", "text2", "text3", "warnInk", "good"], on: under, name)
                try text(["text2"], on: t("badgeBg").over(under), "a badge on \(name)")
                try text(
                    ["badgeMainInk"], on: t("badgeMainBg").over(under), "the main badge on \(name)")
                try text(["warnInk"], on: t("endsBg").over(under), "an end date badge on \(name)")
                try text(["text1", "crit"], on: t("errBg").over(under), "an error box on \(name)")
            }
            // A stale row dims all but its main badge, which sits on the row's dimmed hover.
            var dimmed = try t("hover")
            dimmed.a *= try ColorSchemeTests.staleDim()
            try text(
                ["badgeMainInk"], on: t("badgeMainBg").over(dimmed.over(glass)),
                "the main badge on a hovered stale row")
            try text(["text1"], on: t("cardBg"), "a command or button")
            // The bars along their gradient, on the row, hovered and on their track; the hover
            // fills the whole row, so a hovered row's track sits on it.
            let unders = try [
                ("a row", glass), ("a hovered row", hover), ("the track", t("track").over(glass)),
                ("the track on a hovered row", t("track").over(hover)),
            ]
            for step in 0...10 {
                let bar = try t("barStart").toward(t("barEnd"), Double(step) / 10)
                for (name, under) in unders {
                    shape("bar", bar, on: under, "a bar at \(step * 10)% on \(name)")
                }
            }
            // The dashes cross the track's edge and can meet its free part.
            for (name, under) in unders {
                shape("estimate", try t("estimate"), on: under, "estimate dashes on \(name)")
            }
            // The amber and red bars fill over the track as the graphite ones do.
            for tone in ["warn", "crit"] {
                for (name, under) in unders {
                    shape(tone, try t(tone), on: under, "a \(tone) bar on \(name)")
                }
            }
            // The error box's red triangle and the end date badge's amber one.
            for fill in ["crit", "warnInk"] {
                shape("triangleMark", try t("triangleMark"), on: try t(fill), "the mark on \(fill)")
            }
        case "list":
            // Each account and the add and remove buttons under them.
            try text(["text1", "text2", "good", "crit"], on: glass, "the list")
            try text(["badgeMainInk"], on: t("badgeMainBg").over(glass), "the main badge in it")
            let accent = try t("accent").over(glass)
            try text(["onAccent", "onAccentSoft"], on: accent, "the selected account")
            try text(["onAccent"], on: t("onAccentBadge").over(accent), "its main badge")
            shape("accentRing", try t("accentRing"), on: glass, "the selected account's ring")
        case "section":
            // The account's heading, each group of its settings and the notice with none picked.
            try text(["text1", "text2", "text3", "good", "crit"], on: glass, "a section")
            try text(["badgeMainInk"], on: t("badgeMainBg").over(glass), "the main badge")
            try text(["text2"], on: t("badgeBg").over(glass), "a badge")
            try text(["onAccent"], on: t("accent").over(glass), "a primary button")
            try text(["text1", "crit"], on: t("btnBg"), "a button")
            try text(["text1"], on: t("fieldBg"), "a field")
            shape("accentRing", try t("accentRing"), on: glass, "a radio or button ring")
            shape("radioRing", try t("radioRing"), on: glass, "an unselected radio's ring")
        case "footer":
            try text(["good", "crit", "text2"], on: glass, "the last change")
            try text(["text1"], on: t("fieldBg"), "its command")
        default:
            Issue.record("no model for \(kind)")
        }
        return out
    }

    @Test func eachBlockKeepsEveryTextAndMarkAtFourAndAHalfToOneOverTheAurorasExtremes() throws {
        for mode in ["light", "dark"] {
            var checked = 0
            for kind in Self.kinds {
                for (extreme, glass) in try Self.glasses(kind, mode) {
                    for mark in try Self.marks(kind, on: glass, mode) where mark.floor == 4.5 {
                        #expect(
                            mark.ratio >= 4.5,
                            "\(mode) \(kind) block, \(mark.token) on \(mark.place), \(extreme) aurora: \(String(format: "%.2f", mark.ratio)):1"
                        )
                        checked += 1
                    }
                }
            }
            #expect(checked == 2 * 80, "\(mode): \(checked)")
        }
    }

    @Test func eachBlocksTintIsTheLowestThatKeepsItsTextAndShapesReadable() throws {
        for mode in ["light", "dark"] {
            for kind in Self.kinds {
                var lowered = false
                for (_, glass) in try Self.glasses(kind, mode, lowered: 0.01) {
                    let marks = try Self.marks(kind, on: glass, mode)
                    if marks.contains(where: { $0.ratio < $0.floor }) { lowered = true }
                }
                #expect(lowered, "\(mode) \(kind)Glass reads at one percent less opacity")
            }
        }
    }

    @Test func theAmberAndRedBarsTheOffRingAndEachTrianglesMarkReadAtThreeToOne() throws {
        let held = ["warn", "crit", "radioRing", "triangleMark"]
        for mode in ["light", "dark"] {
            var counts: [String: Int] = [:]
            for kind in Self.kinds {
                for (extreme, glass) in try Self.glasses(kind, mode) {
                    for mark in try Self.marks(kind, on: glass, mode)
                    where mark.floor == 3 && held.contains(mark.token) {
                        #expect(
                            mark.ratio >= 3,
                            "\(mode) \(kind) block, \(mark.place), \(extreme) aurora: \(String(format: "%.2f", mark.ratio)):1"
                        )
                        counts["\(kind) \(mark.token)", default: 0] += 1
                    }
                }
            }
            // Each bar on the row, the hovered row and the track on each; each mark on its fill.
            let expected = [
                "row warn": 8, "row crit": 8, "row triangleMark": 4, "alert triangleMark": 2,
                "section radioRing": 2,
            ]
            #expect(counts == expected, "\(mode): \(counts)")
            // The sheets draw the same radios on their opaque fill.
            let tokens = try ColorSchemeTests.palette(mode)
            let ring = try ColorSchemeTests.token(tokens, "radioRing", mode)
            let sheet = try ColorSchemeTests.token(tokens, "winBg", mode)
            #expect(RGBA.contrast(ring.over(sheet), sheet) >= 3, "\(mode) off ring on a sheet")
        }
        // An unselected radio draws its ring in that token, not in a field's edge.
        let dot = ColorSchemeTests.folded(try #require(ColorSchemeTests.appStructs()["RadioDot"]))
        let ring = "Circle().stroke(on ? palette.accentRing : palette.radioRing, lineWidth: 1)"
        #expect(dot.contains(ring), "\(dot)")
    }

    /// An sRGB color in OKLCH: lightness, chroma and hue in degrees from 0 up to 360.
    static func oklch(_ color: RGBA) -> (lightness: Double, chroma: Double, hue: Double) {
        func linear(_ v: Double) -> Double {
            v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let (r, g, b) = (linear(color.r), linear(color.g), linear(color.b))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let hue = atan2(bb, a) * 180 / .pi
        return (lightness, (a * a + bb * bb).squareRoot(), hue < 0 ? hue + 360 : hue)
    }

    /// The 8-bit color at an OKLCH lightness and hue, its chroma lowered only to stay in sRGB.
    static func color(lightness: Double, chroma: Double, hue: Double) -> RGBA {
        let kept = Aurora.largestChroma(lightness, hue, upTo: chroma)
        let (r, g, b) = Aurora.linear(lightness, kept, hue)
        func byte(_ v: Double) -> Double { (Aurora.encoded(v) * 255).rounded() / 255 }
        return RGBA(r: byte(r), g: byte(g), b: byte(b))
    }

    /// Whether `color` reads at 3:1 on every surface the model puts under `token`.
    static func reads(_ color: RGBA, as token: String, in kind: String, _ mode: String) throws
        -> Bool
    {
        var surfaces: [RGBA] = []
        for (_, glass) in try glasses(kind, mode) {
            let marks = try Self.marks(kind, on: glass, mode)
            surfaces += marks.filter { $0.token == token && $0.floor == 3 }.map(\.surface)
        }
        #expect(!surfaces.isEmpty, "\(mode) \(kind) has no \(token)")
        return surfaces.allSatisfy { RGBA.contrast(color.over($0), $0) >= 3 }
    }

    @Test func theAmberBarAndTheOffRingMoveOnlyAsFarAsThreeToOneNeeds() throws {
        for mode in ["light", "dark"] {
            let tokens = try ColorSchemeTests.palette(mode)
            // The amber keeps 1.2.0's OKLCH hue and moves in lightness steps of 0.01.
            let amber = RGBA(hex: 0xFAB219)
            let (lightness, chroma, hue) = Self.oklch(amber)
            let darker = mode == "light"
            var level = (lightness * 100).rounded(darker ? .down : .up) / 100
            var fill = amber
            while try !Self.reads(fill, as: "warn", in: "row", mode) {
                try #require(level > 0 && level < 1, "\(mode) amber")
                fill = Self.color(lightness: level, chroma: chroma, hue: hue)
                level += darker ? -0.01 : 0.01
            }
            let warn = try ColorSchemeTests.token(tokens, "warn", mode)
            #expect(
                warn.isNear(fill) && warn.a == 1, "\(mode) warn \(warn), the rule gives \(fill)")
            // The ring keeps a field edge's color and gains opacity in steps of 0.01.
            var ring = try ColorSchemeTests.token(tokens, "fieldBorder", mode)
            while try !Self.reads(ring, as: "radioRing", in: "section", mode) {
                try #require(ring.a < 1, "\(mode) ring")
                ring.a = ((ring.a + 0.01) * 100).rounded() / 100
            }
            let off = try ColorSchemeTests.token(tokens, "radioRing", mode)
            #expect(
                off.isNear(ring) && abs(off.a - ring.a) < 0.001,
                "\(mode) radioRing \(off), the rule gives \(ring)")
        }
    }

    @Test func eachWarningTrianglesMarkIsWhiteOnADarkFillAndTheDarkInkOnALightOne() throws {
        let white = RGBA(hex: 0xFFFFFF)
        let ink = try ColorSchemeTests.token(ColorSchemeTests.palette("light"), "text1", "light")
        for mode in ["light", "dark"] {
            let tokens = try ColorSchemeTests.palette(mode)
            let mark = try ColorSchemeTests.token(tokens, "triangleMark", mode)
            // The triangles' red and amber, and the green of the add sheet's done step.
            for fill in ["crit", "warnInk", "good"] {
                let under = try ColorSchemeTests.token(tokens, fill, mode)
                let best = RGBA.contrast(white, under) >= RGBA.contrast(ink, under) ? white : ink
                #expect(mark.isNear(best) && mark.a == 1, "\(mode) mark on \(fill) \(mark)")
                #expect(RGBA.contrast(mark, under) >= 3, "\(mode) mark on \(fill)")
            }
        }
        // The done step draws its check in that token.
        let step = ColorSchemeTests.folded(
            try #require(ColorSchemeTests.appStructs()["StepMarker"]))
        let check = #"Text("\u{2713}").font(.ui(10, .bold)).foregroundStyle(palette.triangleMark)"#
        #expect(step.contains(check), "\(step)")
        // The triangle draws its mark in the color it is handed, never in a fixed white.
        let triangle = try #require(ColorSchemeTests.appStructs()["WarnTriangle"])
        let code = ColorSchemeTests.folded(triangle)
        #expect(code.components(separatedBy: "with: .color(mark)").count == 3, "\(code)")
        #expect(!code.contains(".white") && !code.contains("Color("), "\(code)")
        // Each triangle takes the token: the error box, the banner, the off strip and the badge.
        var handed: [String] = []
        for (_, text) in try AppSurfaceTests.appSources() {
            // A `let mark:` or `var mark:` declares one; any other `mark:` hands one over.
            for hit in text.matches(of: /(let |var )?mark: ([^,)\n]+)/) where hit.output.1 == nil {
                handed.append(String(hit.output.2))
            }
        }
        #expect(
            handed.sorted() == ["mark"] + Array(repeating: "palette.triangleMark", count: 4),
            "\(handed)")
    }

    @Test func eachKindOfBlockDrawsTheTintItsModelReads() throws {
        let palette = try AppSurfaceTests.source("Palette.swift")
        let glass = try #require(
            AppSurfaceTests.block(after: "func glass(_ kind: Backing) -> Color", in: palette))
        // The model reads each tint by its kind's name, so the switch hands out that one.
        let cases = Self.kinds.map { "case .\($0): \($0)Glass" }.joined(separator: " ")
        let folded = ColorSchemeTests.folded(glass)
        #expect(folded == "{ switch kind { \(cases) } }", "\(folded)")
    }

    @Test func theSurfaceTintIsAtMostThirtyPercentSoTheAuroraShowsAtSeventyOrMore() throws {
        for mode in ["light", "dark"] {
            let tint = try ColorSchemeTests.token(
                ColorSchemeTests.palette(mode), "surfaceTint", mode)
            #expect(tint.a <= 0.30, "\(mode) surfaceTint \(tint)")
        }
        // Between and around the blocks only the aurora and that tint draw.
        let glass = try AppSurfaceTests.source("GlassSurface.swift")
        let surface = try #require(
            AppSurfaceTests.block(after: "struct GlassSurface: View", in: glass))
        let folded = ColorSchemeTests.folded(surface)
        #expect(folded.contains("Rectangle().fill(Palette.of(scheme).surfaceTint)"), "\(folded)")
        // One fill, the tint, and no glass or material: those belong to the blocks.
        #expect(folded.components(separatedBy: ".fill(").count == 2, "\(folded)")
        for layer in ["SystemGlass", "glassEffect", "Material)"] {
            #expect(!folded.contains(layer), "the surface draws \(layer)")
        }
    }

    /// Each view or member that draws text or a status mark on the aurora: the kinds of block
    /// it draws on, and whether it applies that backing itself. Looked up by "Struct.member"
    /// first, then "Struct".
    static let scopes: [String: (kinds: Set<String>, owner: Bool)] = [
        "PanelView.header": (["header"], true), "PanelView.commands": (["menu"], true),
        "PanelView.appCommands": (["menu"], true), "ActionRow": (["menu"], false),
        "NextCard": (["next"], true), "CardView": (["next"], true),
        "BannerView": (["alert"], true), "CopyButton": (["alert", "next", "row"], false),
        "RowView": (["row"], true), "MeterLine": (["row"], false),
        "StepsView": (["row", "alert"], false),
        // The window's default ink, which every text without its own color takes.
        "ManageContent.body": (["list", "section", "footer", "alert"], false),
        "ManageContent.offStrip": (["alert"], true), "ManageContent.tools": (["list"], true),
        "ManageContent.plusMinus": (["list"], false), "ManageContent.detail": (["section"], true),
        "ManageContent.footer": (["footer"], true), "AccountListRow": (["list"], true),
        "ManagePanelView.heading": (["section"], true),
        "ManagePanelView.problemBox": (["alert"], true),
        "ManagePanelView.group": (["section"], true),
        "ManagePanelView.removeGroup": (["section"], true),
        "ManagePanelView.signIn": (["section"], false),
        "ManagePanelView.token": (["section"], false),
        "ManagePanelView.folder": (["section"], false),
        "ManagePanelView.shared": (["section"], false),
        "ManagePanelView.ends": (["section"], false),
        "TipMark": (["section"], false), "SmallBadge": (["list", "section"], false),
        "RadioRow": (["section"], false), "CommandField": (["section"], false),
        "FieldBox": (["section"], false), "EndDateField": (["section"], false),
    ]

    /// The sheets and the render's title bar draw on their own opaque fill, not on the aurora.
    static func isOpaque(path: String, type: String) -> Bool {
        path == "Manage/ManageSheets.swift" || type == "WindowFrame"
    }

    /// The type and member each line of `text` sits in.
    static func places(in text: String) -> [(type: String, member: String)] {
        var out: [(type: String, member: String)] = []
        var (type, member) = ("", "")
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if let found = line.firstMatch(
                of: /^(?:private |fileprivate )?(?:struct|enum|extension|final class|class) (\w+)/)
            {
                (type, member) = (String(found.output.1), "")
            } else if let found = line.firstMatch(
                of: /^ {4}(?:@\w+ )*(?:(?:private|fileprivate|static) )*(?:var|func|let) (\w+)/)
            {
                member = String(found.output.1)
            }
            out.append((type, member))
        }
        return out
    }

    /// The line `index` falls on.
    static func line(of index: String.Index, in text: String) -> Int {
        text[..<index].reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
    }

    /// Each palette token a view sets as a text or status mark color, where it sets it.
    static func sites() throws -> [(path: String, type: String, member: String, token: String)] {
        var out: [(path: String, type: String, member: String, token: String)] = []
        for (path, text) in try AppSurfaceTests.appSources() {
            let places = Self.places(in: text)
            var found: [(String.Index, String)] = []
            for call in [
                ".foregroundStyle(", ".foregroundColor(", "WarnTriangle(", "Circle().fill(",
            ] {
                var from = text.startIndex
                while let hit = text.range(of: call, range: from..<text.endIndex) {
                    let inside = ColorSchemeTests.parenthesized(
                        after: call, in: String(text[hit.lowerBound...]))
                    found.append((hit.lowerBound, inside ?? ""))
                    from = hit.upperBound
                }
            }
            // A badge takes its ink, and a triangle's mark, as an argument.
            for hit in text.matches(of: /(?:ink|mark): ([^,)\n]+)/) {
                found.append((hit.range.lowerBound, String(hit.output.1)))
            }
            for (index, argument) in found {
                let place = places[Self.line(of: index, in: text)]
                let dot = text[index...].hasPrefix("Circle()")
                for token in argument.matches(of: /(?:palette|Palette\.of\(scheme\))\.(\w+)/) {
                    let name = String(token.output.1)
                    // A circle is a status mark in a status color; a radio's fill is a control.
                    if dot && !["good", "crit", "warn", "warnInk"].contains(name) { continue }
                    out.append((path, place.type, place.member, name))
                }
            }
        }
        return out
    }

    /// The source of "Struct" or "Struct.member".
    static func code(of scope: String) throws -> String {
        let parts = scope.split(separator: ".").map(String.init)
        let type = try #require(ColorSchemeTests.appStructs()[parts[0]], "\(scope)")
        guard parts.count == 2 else { return type }
        let declared = try #require(
            type.firstMatch(of: try Regex("(?:var|func) \(parts[1])[:(<]")), "\(scope)")
        return try #require(
            AppSurfaceTests.block(after: String(type[declared.range]), in: type), "\(scope)")
    }

    @Test func everyTextAndMarkIsDrawnOnABlockWhoseModelHoldsIt() throws {
        var modeled: [String: Set<String>] = [:]
        for kind in Self.kinds {
            let glass = try Self.glasses(kind, "light")[0].1
            modeled[kind] = Set(try Self.marks(kind, on: glass, "light").map(\.token))
        }
        let sites = try Self.sites()
        #expect(sites.count >= 60, "\(sites.count)")
        for site in sites where !Self.isOpaque(path: site.path, type: site.type) {
            let key = "\(site.type).\(site.member)"
            guard let scope = Self.scopes[key] ?? Self.scopes[site.type] else {
                Issue.record("\(site.path): \(key) draws \(site.token) outside any block")
                continue
            }
            for kind in scope.kinds {
                #expect(
                    modeled[kind, default: []].contains(site.token),
                    "\(key) draws \(site.token) on a \(kind) block whose model leaves it out")
            }
        }
        // An owner applies its one backing; any other scope applies none.
        for (scope, entry) in Self.scopes {
            let applied = Set(
                try Self.code(of: scope).matches(of: /\.backing\(\.(\w+)\)/).map {
                    String($0.output.1)
                })
            #expect(applied == (entry.owner ? entry.kinds : []), "\(scope) applies \(applied)")
        }
        // A view that applies no backing draws only inside the blocks named for it.
        let structs = try ColorSchemeTests.appStructs()
        for (part, entry) in Self.scopes where !entry.owner && structs[part] != nil {
            for (path, text) in try AppSurfaceTests.appSources() {
                let places = Self.places(in: text)
                for hit in text.matches(of: try Regex("\(part)(?:\\(|<| \\{)")) {
                    let place = places[Self.line(of: hit.range.lowerBound, in: text)]
                    let before = text[..<hit.range.lowerBound].last
                    if place.type == part || before.map({ $0.isLetter || $0 == "." }) == true
                        || Self.isOpaque(path: path, type: place.type)
                    {
                        continue
                    }
                    let use =
                        Self.scopes["\(place.type).\(place.member)"] ?? Self.scopes[place.type]
                    #expect(
                        use.map { $0.kinds.isSubset(of: entry.kinds) } == true,
                        "\(path): \(place.type).\(place.member) draws \(part) outside its blocks")
                }
            }
        }
    }

    @Test func theBlocksStandAtLeastSixPointsApartWithTheAuroraBetweenThem() throws {
        try AppSurfaceTests.withRenderRoot { root in
            let repo = root.appendingPathComponent("repo")
            let (status, _) = try AppSurfaceTests.renderFlag(
                ["--render", "build/r"], cwd: repo, home: root.appendingPathComponent("home"))
            try #require(status == 0)
            for mode in ["light", "dark"] {
                let picture = try PNGPixels(repo.appendingPathComponent("build/r/menu-\(mode).png"))
                // A band of aurora crosses the panel inside the blocks' rounded corners, where
                // every pixel shows the aurora's strong color; on a block the glass mutes it.
                func aurora(_ y: Int) -> Bool {
                    (80..<(picture.width - 82)).allSatisfy { picture.color($0, y).chroma >= 0.28 }
                }
                var bands: [Int] = []
                var y = 0
                while y < picture.height {
                    if aurora(y) {
                        let top = y
                        while y + 1 < picture.height && aurora(y + 1) { y += 1 }
                        bands.append(y - top + 1)
                    }
                    y += 1
                }
                // The header, the next pick, five accounts and two menu groups: nine blocks
                // and the margins above and below them.
                #expect(bands.count == 10, "\(mode): \(bands)")
                #expect(bands.allSatisfy { $0 >= 12 }, "\(mode): \(bands) pixels at 2x")
            }
        }
    }
}
