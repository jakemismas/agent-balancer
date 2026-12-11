import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// The menu's room around its separators, measured on the drawn panel as on the system's own
/// Battery and Wi-Fi menus: there, the center of the text next to a separator sits 16 to 17 points
/// from it on either side, and a row that holds a control sits a little farther. The panel
/// keeps that measure for its rows and for its free text, and ends in one section of four actions.
@MainActor
@Suite struct MenuSpacingTests {
    /// The separators and text lines of a picture, in points from its top.
    struct Rhythm {
        var separators: [Double] = []
        /// Each text line's center, halfway between its top and its baseline.
        var lines: [Double] = []

        /// How far each separator is from the text centers next to it: below each one, and
        /// above each but the first, under the title.
        var gaps: [(separator: Double, above: Double?, below: Double?)] {
            separators.enumerated().map { index, at in
                let above = lines.last { $0 < at }.map { at - $0 }
                let below = lines.first { $0 > at }.map { $0 - at }
                return (at, index == 0 ? nil : above, below)
            }
        }
    }

    /// The panel drawn flat in light mode at 2x, read row by row. Ink is a dark gray pixel, so
    /// the bars and the colored marks do not count as text.
    static func rhythm(_ screen: MenuScreen) throws -> Rhythm {
        let view = RenderScenes.panel(screen).environment(\.colorScheme, .light)
            .environment(\.flatMaterials, true)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let (width, height) = (image.width, image.height)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        try #require(drawn)
        let side = 2 * Int(MenuMetrics.margin)
        var ink: [Int] = []
        var shade: [Int] = []
        for y in 0..<height {
            var count = 0
            var total = 0
            var seen = 0
            for x in side..<(width - side) {
                let i = (y * width + x) * 4
                // The panel's rounded corners leave clear pixels, which are no part of it.
                guard bytes[i + 3] >= 253 else { continue }
                let (r, g, b) = (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
                let light = (299 * r + 587 * g + 114 * b) / 1000
                total += light
                seen += 1
                if light < 170 && max(r, g, b) - min(r, g, b) < 40 { count += 1 }
            }
            ink.append(count)
            shade.append(seen == 0 ? 255 : total / seen)
        }
        var rhythm = Rhythm()
        var y = 0
        while y < height {
            guard ink[y] > 0 else {
                y += 1
                continue
            }
            let top = y
            while y < height && ink[y] > 0 { y += 1 }
            let peak = ink[top..<y].max() ?? 0
            let base = (top..<y).last { ink[$0] * 5 >= peak } ?? top
            rhythm.lines.append(Double(top + base) / 4)
        }
        // A separator: rows with no ink, darker than the rows two away on both sides.
        var runs: [(first: Int, last: Int)] = []
        for y in 2..<(height - 2) {
            guard ink[y] == 0, shade[y] < shade[y - 2] - 6, shade[y] < shade[y + 2] - 6 else {
                continue
            }
            if let tail = runs.last, tail.last == y - 1 {
                runs[runs.count - 1].last = y
            } else {
                runs.append((y, y))
            }
        }
        rhythm.separators = runs.map { Double($0.first + $0.last) / 4 }
        return rhythm
    }

    /// Menus whose sections all end in a line of text: the room is the system's 16 to 18 points
    /// on both sides of every separator.
    @Test func everySeparatorSitsAsFarFromItsTextAsTheSystemMenusDo() throws {
        let screens: [(String, MenuScreen)] = [
            ("sample", PanelHeightTests.sample),
            ("two accounts", PanelHeightTests.menu(count: 2, meters: 2)),
            ("readme", RenderScenes.screen(ReadmeScenes.menu)),
        ]
        for (name, screen) in screens {
            let rhythm = try Self.rhythm(screen)
            #expect(rhythm.separators.count == 3, "\(name): \(rhythm.separators)")
            for gap in rhythm.gaps {
                for (side, value) in [("above", gap.above), ("below", gap.below)] {
                    guard let value else { continue }
                    #expect(
                        value >= 16 && value <= 18,
                        "\(name): text \(value) pt \(side) the separator at \(gap.separator)")
                }
            }
        }
    }

    /// A notice, a banner or a card that ends in a command and its Copy button keeps the same
    /// room above, and at most the room of a system row that holds a control below.
    @Test func aSectionThatEndsInACommandKeepsTheSystemsRoomAroundIt() throws {
        var noticed = PanelHeightTests.sample
        noticed.notice = BannerModel(
            text: "This agent-balancer is older than the app. Update it in Terminal.",
            command: "agent-balancer doctor")
        let screens: [(String, MenuScreen)] = [
            ("notice", noticed),
            ("banner", RenderScenes.screen(RenderScenes.moreStates)),
            ("set-up card", RenderScenes.inputs(status: .missing, config: false)),
        ]
        for (name, screen) in screens {
            let rhythm = try Self.rhythm(screen)
            for gap in rhythm.gaps {
                if let below = gap.below {
                    #expect(below >= 16 && below <= 18, "\(name): \(below) below \(gap.separator)")
                }
                if let above = gap.above {
                    #expect(above >= 16 && above <= 20, "\(name): \(above) above \(gap.separator)")
                }
            }
        }
    }

    /// The rhythm inside the accounts, center to center, as measured at the chosen spacing: the
    /// name to the first meter 20.75 points, meter to meter 20, the last meter to the reset line
    /// 18.25, and the reset line to the next account's name 29, so an account reads as one group.
    @Test func theAccountRowsKeepTheirMeasuredRhythm() throws {
        let rhythm = try Self.rhythm(PanelHeightTests.menu(count: 2, meters: 2))
        try #require(rhythm.separators.count == 3, "\(rhythm.separators)")
        let (top, bottom) = (rhythm.separators[1], rhythm.separators[2])
        let lines = rhythm.lines.filter { $0 > top && $0 < bottom }
        try #require(lines.count == 8, "\(lines)")
        let pitches = zip(lines, lines.dropFirst()).map { $1 - $0 }
        let expected = [20.75, 20, 18.25, 29, 20.75, 20, 18.25]
        for (index, (seen, want)) in zip(pitches, expected).enumerated() {
            #expect(abs(seen - want) <= 0.75, "pitch \(index): \(seen), not \(want) in \(lines)")
        }
        let inside = pitches.prefix(3).max() ?? 0
        #expect(pitches[3] > inside + 6, "accounts \(pitches[3]) apart, lines \(inside)")
    }

    /// The actions are one section, the last: four rows 22 points apart under the last separator,
    /// on a screen of accounts and on the set-up card.
    @Test func theMenuEndsInOneSectionOfFourActionRows() throws {
        for screen in [
            PanelHeightTests.sample, RenderScenes.inputs(status: .missing, config: false),
        ] {
            let rhythm = try Self.rhythm(screen)
            let last = try #require(rhythm.separators.last)
            let rows = rhythm.lines.filter { $0 > last }
            #expect(rows.count == 4, "\(rows)")
            for (upper, lower) in zip(rows, rows.dropFirst()) {
                #expect(abs(lower - upper - Double(MenuMetrics.row)) <= 0.5, "\(rows)")
            }
        }
    }
}
