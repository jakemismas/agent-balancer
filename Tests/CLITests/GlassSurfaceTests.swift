import Foundation
import Testing

/// How both surfaces draw the aurora under the glass, read from the app's sources.
@Suite struct GlassSurfaceTests {
    @Test func eachBlockDrawsOnLiquidGlassFromMacOS26AndOnTheTranslucentMaterialBefore() throws {
        let glass = try AppSurfaceTests.source("GlassSurface.swift")
        let system = try #require(
            AppSurfaceTests.block(after: "private struct SystemGlass", in: glass))
        let folded = ColorSchemeTests.folded(system)
        #expect(
            folded.contains(
                "if #available(macOS 26, *) { RoundedRectangle(cornerRadius: Backing.radius).fill(Color.clear) .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Backing.radius)) } else { RoundedRectangle(cornerRadius: Backing.radius).fill(.regularMaterial) }"
            ), "\(folded)")
        // Each block: the system glass, then the kind's tint, behind the block's content.
        let block = try #require(
            AppSurfaceTests.block(after: "private struct BackingGlass", in: glass))
        let order = ["content.background", "if !flat { SystemGlass() }", ".glass(kind))"].map {
            ColorSchemeTests.folded(block).range(of: $0)?.lowerBound
        }
        #expect(order.allSatisfy { $0 != nil } && order == order.sorted { $0! < $1! }, "\(order)")
        // Under the blocks, the aurora, then the surface's light tint.
        let surface = try #require(
            AppSurfaceTests.block(after: "struct GlassSurface: View", in: glass))
        let layers = ["AuroraView(", ".surfaceTint)"].map { surface.range(of: $0)?.lowerBound }
        #expect(layers.allSatisfy { $0 != nil } && layers == layers.sorted { $0! < $1! })
        let panel = try AppSurfaceTests.source("PanelView.swift")
        #expect(panel.components(separatedBy: "GlassSurface(services: services)").count == 3)
        let window = try AppSurfaceTests.source("Manage/ManageContent.swift")
        #expect(
            window.contains(
                ".background(GlassSurface(services: Aurora.services(ofAccounts: rows.map(\\.label))))"
            ))
    }

    @Test func theAuroraTicksOnlyWhileItsSurfaceShowsWithReduceMotionOff() throws {
        let glass = try AppSurfaceTests.source("GlassSurface.swift")
        let folded = ColorSchemeTests.folded(glass)
        // The views read the one decision the core tests pin for each case.
        #expect(
            folded.contains(
                "moving: !flat && Aurora.moves(on: window, reduceMotion: reduceMotion))"))
        #expect(
            folded.contains("@Environment(\\.accessibilityReduceMotion) private var reduceMotion"))
        // The timeline exists only while moving; standing still, the canvas draws once.
        #expect(
            folded.contains("if moving { TimelineView(.animation(minimumInterval: 1.0 / 30)) {"))
        #expect(folded.components(separatedBy: "TimelineView(").count == 2)
        #expect(folded.contains("} else { canvas(at: before) }"))
        // The window's flags feed the state as it opens, closes, is covered or minimized.
        let watch = try #require(
            AppSurfaceTests.block(after: "private final class WatchView", in: glass))
        let list = try #require(watch.range(of: "let names = ["))
        let end = try #require(watch[list.upperBound...].firstIndex(of: "]"))
        let names = watch[list.upperBound..<end]
        for name in [
            "didChangeOcclusionStateNotification", "didMiniaturizeNotification",
            "didDeminiaturizeNotification", "willCloseNotification",
        ] {
            #expect(names.contains("NSWindow.\(name),"), "\(name) in \(names)")
        }
        let send = try #require(
            AppSurfaceTests.block(after: "private func send(closing: Bool)", in: watch))
        let sent = [
            "{ guard let window, !closing else { report(.closed) return }",
            "report( SurfaceState( onScreen: window.isVisible, minimized: window.isMiniaturized,",
            "visible: window.occlusionState.contains(.visible))) }",
        ]
        #expect(
            ColorSchemeTests.folded(send) == sent.joined(separator: " "),
            "\(ColorSchemeTests.folded(send))")
        // Nothing else in the app keeps a clock running.
        for (path, text) in try AppSurfaceTests.appSources() {
            for clock in [
                "Timer", "CADisplayLink", "displayLink", "repeatForever", "CVDisplayLink",
            ] {
                #expect(!text.contains(clock), "\(path) holds \(clock)")
            }
        }
    }
}
