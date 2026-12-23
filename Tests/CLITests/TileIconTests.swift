import Foundation
import Testing

/// The tile icon as the render tool draws it alone: below 64 points the eyes and chevrons keep
/// their smallest sizes, and from 64 points they are the design file's 17 and 26 units.
@Suite struct TileIconTests {
    static let face = RGBA(hex: 0xF5F5F7)
    static let ink = RGBA(hex: 0x2A2A2E)

    /// How much of a pixel the ink covers, read against the face.
    static func coverage(_ color: RGBA) -> Double {
        min(1, max(0, (face.g - color.g) / (face.g - ink.g)))
    }

    /// The ink's length along a line of pixels, edge pixels counted by their coverage.
    static func inkLength(_ pixels: [RGBA]) -> Double {
        pixels.map(coverage).reduce(0, +)
    }

    /// Each size the render draws, with whether the smallest sizes apply there. The menu header
    /// draws the tile at 27 points, the Manage window's title at 18 and its sheets at 22.
    static let sizes = [
        (16, true), (18, true), (22, true), (27, true), (32, true), (48, true), (64, false),
        (1024, false),
    ]

    @Test func theSmallestSizesApplyToEverySizeBelow64Points() throws {
        // No render falls between 48 and 64 points, so the threshold is read from the source.
        let icons = try AppSurfaceTests.source("Icons.swift")
        let tile = ColorSchemeTests.folded(
            try #require(AppSurfaceTests.block(after: "struct TileIcon: View", in: icons)))
        #expect(tile.contains("static let opticalBelow: CGFloat = 64 "))
        #expect(tile.contains("guard points > 0, points < opticalBelow else { return (17, 26) }"))
    }

    /// A ratio as the other contrast tests print it.
    static func shown(_ ratio: Double) -> String { String(format: "%.2f", ratio) }

    /// The tile drawn at full size, read where it meets the header glass and where the face meets
    /// the tile. Each ratio is pinned so a lighter or darker copper in Icons.swift fails here.
    @Test func theTileAndItsFaceKeepTheirContrastAgainstTheHeaderGlass() throws {
        try AppSurfaceTests.withRenderRoot { root in
            let repo = root.appendingPathComponent("repo")
            let (status, _) = try AppSurfaceTests.renderFlag(
                ["--render", "build/r"], cwd: repo, home: root.appendingPathComponent("home"))
            try #require(status == 0)
            let picture = try PNGPixels(repo.appendingPathComponent("build/r/tile-1024.png"))
            try #require(picture.width == 1024)
            // The tile spans 100 to 924 down the middle; the face's upper blocks start at 205.
            let lowerEdge = picture.color(512, 915)
            let topEdge = picture.color(512, 105)
            let aboveFace = picture.color(365, 200)
            let face = picture.color(365, 250)
            func glass(_ mode: String) throws -> RGBA {
                try #require(
                    try LookContrastTests.allSurfaces(mode).first { $0.name == "panel top" }
                ).color
            }
            let light = RGBA.contrast(lowerEdge, try glass("light"))
            #expect(light >= 3, "the lower edge on the light header glass: \(Self.shown(light)):1")
            let dark = RGBA.contrast(topEdge, try glass("dark"))
            #expect(dark >= 2, "the tile on the dark header glass: \(Self.shown(dark)):1")
            let inner = RGBA.contrast(face, aboveFace)
            #expect(inner >= 1.9, "the face on the tile: \(Self.shown(inner)):1")
        }
    }

    @Test func theEyesAndChevronsReadAtThreeToOneOnTheFaceAtEverySize() throws {
        try AppSurfaceTests.withRenderRoot { root in
            let repo = root.appendingPathComponent("repo")
            let (status, _) = try AppSurfaceTests.renderFlag(
                ["--render", "build/r"], cwd: repo, home: root.appendingPathComponent("home"))
            try #require(status == 0)
            for (points, _) in Self.sizes {
                let picture = try PNGPixels(
                    repo.appendingPathComponent("build/r/tile-\(points).png"))
                let k = Double(picture.width) / 1024
                // The face as drawn, on the bar between the eyes, whatever its color.
                let face = picture.color(Int(512 * k), Int(530 * k))
                func strongest(_ pixels: [RGBA]) -> Double {
                    pixels.map { RGBA.contrast($0, face) }.max() ?? 0
                }
                // Each half of the bar's middle row holds one eye.
                for (from, to) in [(270.0, 512.0), (512.0, 754.0)] {
                    let eye = (Int(from * k)..<Int(to * k)).map { picture.color($0, Int(530 * k)) }
                    #expect(
                        strongest(eye) >= 3,
                        "\(points) points: an eye at \(Self.shown(strongest(eye))):1")
                }
                // A column through each chevron's peak, inside its block of the face.
                for (x, from, to) in [
                    (365.0, 215.0, 445.0), (659.0, 215.0, 445.0), (512.0, 615.0, 815.0),
                ] {
                    let chevron = (Int(from * k)..<Int(to * k)).map {
                        picture.color(Int(x * k), $0)
                    }
                    #expect(
                        strongest(chevron) >= 3,
                        "\(points) points: a chevron at \(Self.shown(strongest(chevron))):1")
                }
            }
        }
    }

    @Test func theEyesAndChevronsShowAtEverySizeAndKeepTheDesignsFrom64Points() throws {
        try AppSurfaceTests.withRenderRoot { root in
            let repo = root.appendingPathComponent("repo")
            let (status, _) = try AppSurfaceTests.renderFlag(
                ["--render", "build/r"], cwd: repo, home: root.appendingPathComponent("home"))
            try #require(status == 0)
            for (points, small) in Self.sizes {
                let picture = try PNGPixels(
                    repo.appendingPathComponent("build/r/tile-\(points).png"))
                try #require(picture.width == picture.height, "\(points)")
                // Pixels per point, and per unit of the 1024 unit design.
                let scale = Double(picture.width) / Double(points)
                let k = Double(picture.width) / 1024
                let eye = small ? max(34 * k, 2 * scale) : 34 * k
                let stroke = small ? max(26 * k, 1.25 * scale) : 26 * k
                // The eyes: the two runs of ink along the middle row of the face's bar.
                let row = Int(530 * k)
                let line = (Int(270 * k)..<Int(754 * k)).map { picture.color($0, row) }
                var runs: [Range<Int>] = []
                var x = 0
                while x < line.count {
                    guard Self.coverage(line[x]) > 0.5 else {
                        x += 1
                        continue
                    }
                    let first = x
                    while x + 1 < line.count && Self.coverage(line[x + 1]) > 0.5 { x += 1 }
                    runs.append(first..<(x + 1))
                    x += 1
                }
                #expect(runs.count == 2, "\(points) points: \(runs.count) eyes")
                for run in runs {
                    let around = max(0, run.lowerBound - 2)..<min(line.count, run.upperBound + 2)
                    let across = Self.inkLength(Array(line[around]))
                    #expect(
                        abs(across - eye) <= 0.75, "\(points) points: eye \(across), not \(eye)")
                    let center = line[(run.lowerBound + run.upperBound) / 2]
                    let off = [center.r - Self.ink.r, center.g - Self.ink.g, center.b - Self.ink.b]
                    #expect(off.allSatisfy { abs($0) <= 3 / 255 }, "\(points) points: \(center)")
                }
                // A chevron: down the column through its peak, above the eyes, the ink runs half
                // the stroke above the peak and the stroke over the square root of two below it.
                let column = (Int(215 * k)..<Int(445 * k)).map { picture.color(Int(365 * k), $0) }
                let thick = Self.inkLength(column) / (0.5 + 0.5.squareRoot())
                #expect(
                    abs(thick - stroke) <= 0.75, "\(points) points: chevron \(thick), not \(stroke)"
                )
            }
        }
    }
}
