import Foundation
import Testing

@testable import Core

/// The aurora's colors, read back into OKLCH by this file's own conversion, its motion and when
/// it runs.
@Suite struct AuroraTests {
    /// An sRGB color in OKLCH: lightness, chroma and hue in degrees from 0 up to 360.
    static func oklch(_ color: SRGBColor) -> (lightness: Double, chroma: Double, hue: Double) {
        func linear(_ v: Double) -> Double {
            v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let (r, g, b) = (linear(color.red), linear(color.green), linear(color.blue))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let hue = atan2(bb, a) * 180 / .pi
        return (lightness, (a * a + bb * bb).squareRoot(), hue < 0 ? hue + 360 : hue)
    }

    /// Whether a part of the color sits on the edge of sRGB, so its chroma could go no higher.
    static func onGamutEdge(_ color: SRGBColor) -> Bool {
        [color.red, color.green, color.blue].contains { $0 <= 0.001 || $0 >= 0.999 }
    }

    /// Checks one shared lightness and chroma, hue order and the hues themselves.
    static func expectShared(
        _ colors: [SRGBColor], hues: [Double], lightness: Double, chroma: Double,
        _ label: String
    ) {
        #expect(colors.count == hues.count, "\(label): \(colors.count) colors")
        let read = colors.map(oklch)
        for (index, (color, hue)) in zip(read, hues).enumerated() {
            #expect(abs(color.lightness - lightness) <= 0.01, "\(label) \(index) \(color)")
            #expect(abs(color.chroma - chroma) <= 0.01, "\(label) \(index) \(color)")
            #expect(abs(color.hue - hue) <= 0.5, "\(label) \(index) \(color)")
        }
        #expect(read.map(\.hue) == read.map(\.hue).sorted(), "\(label) is out of hue order")
        // The chroma came down from 0.20 only because a color met the edge of sRGB.
        #expect(chroma >= 0.199 || colors.contains(where: onGamutEdge), "\(label)")
    }

    @Test func claudeAloneIsCoralWithARoseAndAnAmberCompanionInLightAndDark() {
        #expect(Aurora.hues(of: Aurora.services) == [14, 40, 66])
        // Amber needs the most room, so it sets the shared chroma inside sRGB.
        for (appearance, lightness, chroma) in [
            (Appearance.light, 0.71, 0.158), (.dark, 0.64, 0.143),
        ] {
            let colors = Aurora.colors(for: Aurora.services, in: appearance)
            Self.expectShared(
                colors, hues: [14, 40, 66], lightness: lightness, chroma: chroma,
                "claude \(appearance)")
            #expect(Aurora.target(appearance) == (lightness, 0.20))
        }
    }

    @Test func twoMadeUpServices125DegreesApartGetOneCompanionEachAndOneMidpointStep() {
        let services = [
            AuroraService(id: "service-a", hue: 40), AuroraService(id: "service-b", hue: 165),
        ]
        // Each companion sits 26 degrees along; the 99 degree gap between 66 and 165 gets a step,
        // and the run starts after the widest gap, from 191 around to 40.
        let hues = Aurora.hues(of: services)
        #expect(hues == [40, 66, 115.5, 165, 191])
        for appearance in Appearance.allCases {
            let lightness = Aurora.target(appearance).lightness
            let colors = Aurora.colors(for: services, in: appearance)
            let chroma = colors.map { Self.oklch($0).chroma }.min() ?? 0
            Self.expectShared(
                colors, hues: hues, lightness: lightness, chroma: chroma, "two \(appearance)")
        }
    }

    @Test func aServiceAloneAt350DegreesKeepsItsCompanionsBesideItAcrossZero() {
        // The run starts after the widest gap, from 16 up to 324, so that gap gets no step.
        #expect(Aurora.hues(of: [AuroraService(id: "service-a", hue: 350)]) == [324, 350, 16])
    }

    @Test func onlyAGapWiderThan90DegreesGetsAMidpointStep() {
        func hues(_ a: Double, _ b: Double) -> [Double] {
            Aurora.hues(of: [
                AuroraService(id: "service-a", hue: a), AuroraService(id: "service-b", hue: b),
            ])
        }
        // From 66 to 157 is 91 degrees and gets one step; from 66 to 156 is 90 and gets none.
        #expect(hues(40, 157) == [40, 66, 111.5, 157, 183])
        #expect(hues(40, 156) == [40, 66, 156, 182])
        // From 320 around to 51 is 91 degrees too, and its step lands on the circle at 5.5.
        #expect(hues(294, 51) == [294, 320, 5.5, 51, 77])
    }

    @Test func everyAccountMapsToItsServiceThroughTheTableAndTodayThatIsClaude() {
        #expect(Aurora.services == [AuroraService(id: "claude", hue: 40)])
        #expect(Aurora.service(ofAccount: "main") == Aurora.services[0])
        #expect(Aurora.services(ofAccounts: ["main", "personal", "lab"]) == Aurora.services)
        #expect(Aurora.services(ofAccounts: []) == Aurora.services)
    }

    @Test func noFieldCycleIsShorterThanFifteenSecondsAndEachRepeatsOnItsCycle() {
        #expect(Aurora.fields.count >= 3)
        for (index, field) in Aurora.fields.enumerated() {
            for cycle in field.cycles {
                #expect(cycle >= 15, "field \(index) has a \(cycle) second cycle")
            }
            // A field looks the same after half a turn, so its turn shows a cycle half as long.
            #expect(field.cycleTurn / 2 >= 15, "field \(index) turns in \(field.cycleTurn) seconds")
            let (start, across, down) = (
                field.pose(at: 7), field.pose(at: 7 + field.cycleX),
                field.pose(at: 7 + field.cycleY)
            )
            #expect(abs(start.x - across.x) < 1e-9 && abs(start.y - down.y) < 1e-9)
            let turned = field.pose(at: 7 + field.cycleTurn).angle - start.angle
            #expect(abs(turned - 2 * Double.pi) < 1e-9)
        }
    }

    @Test func theAuroraMovesOnlyWhileItsSurfaceShowsWithReduceMotionOff() {
        let cases: [(String, SurfaceState, SurfaceState, Bool)] = [
            (
                "menu open", SurfaceState(onScreen: true, minimized: false, visible: true),
                .shown, true
            ),
            (
                "menu closed", SurfaceState(onScreen: false, minimized: false, visible: false),
                .closed, false
            ),
            (
                "Manage visible", SurfaceState(onScreen: true, minimized: false, visible: true),
                .shown, true
            ),
            (
                "Manage covered", SurfaceState(onScreen: true, minimized: false, visible: false),
                .hidden, false
            ),
            (
                "Manage hidden with the app",
                SurfaceState(onScreen: false, minimized: false, visible: false), .closed, false
            ),
            (
                "Manage minimized", SurfaceState(onScreen: false, minimized: true, visible: false),
                .minimized, false
            ),
            (
                "Manage minimized, flags late",
                SurfaceState(onScreen: true, minimized: true, visible: true), .minimized, false
            ),
        ]
        for (name, state, expected, moves) in cases {
            #expect(state == expected, "\(name)")
            #expect(Aurora.moves(on: state, reduceMotion: false) == moves, "\(name)")
            #expect(!Aurora.moves(on: state, reduceMotion: true), "\(name) with Reduce Motion")
        }
    }
}
