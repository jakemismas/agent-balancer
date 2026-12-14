import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// Escape closes a tip's popover. The popover does not take key status on macOS 14, so Escape
/// reaches the window under it; the app's key monitor, there only while the popover shows, closes
/// the popover and keeps the key from going on. Every other key goes on.
@MainActor
@Suite struct TipEscapeTests {
    static func key(_ code: UInt16, _ characters: String, _ type: NSEvent.EventType = .keyDown)
        throws -> NSEvent
    {
        try #require(
            NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code))
    }

    @Test func onlyEscapeClosesThePopover() throws {
        #expect(TipEscape.closes(try Self.key(53, "\u{1b}")))
        let others: [(UInt16, String)] = [
            (36, "\r"), (49, " "), (48, "\t"), (0, "a"), (125, "\u{F701}"), (51, "\u{7f}"),
        ]
        for (code, characters) in others {
            #expect(!TipEscape.closes(try Self.key(code, characters)), "\(code)")
        }
        #expect(!TipEscape.closes(try Self.key(53, "\u{1b}", .keyUp)))
    }

    /// The monitor closes the popover on Escape and keeps the key from going on; it passes every
    /// other key, so typing still reaches the window under the popover.
    @Test func theMonitorKeepsEscapeAndPassesEveryOtherKey() throws {
        let meter = ColorSchemeTests.folded(
            NoScreenTests.code(try AppSurfaceTests.source("Meter.swift")))
        let start = try #require(
            AppSurfaceTests.block(
                after: "func start(close: @escaping @MainActor () -> Void)", in: meter))
        #expect(start.contains("NSEvent.addLocalMonitorForEvents(matching: .keyDown)"))
        let pass = try #require(start.range(of: "guard Self.closes(event) else { return event }"))
        let close = try #require(start.range(of: "MainActor.assumeIsolated { close() }"))
        let keep = try #require(start.range(of: "return nil"))
        #expect(pass.lowerBound < close.lowerBound && close.lowerBound < keep.lowerBound)
        #expect(!meter.contains("addGlobalMonitorForEvents"))
    }

    @Test func theMonitorIsThereOnlyBetweenStartAndStop() {
        let escape = TipEscape()
        #expect(!escape.isWatching)
        escape.start {}
        #expect(escape.isWatching)
        // A second start replaces the first monitor rather than adding one.
        escape.start {}
        #expect(escape.isWatching)
        escape.stop()
        #expect(!escape.isWatching)
        escape.stop()
        #expect(!escape.isWatching)
    }

    /// The mark starts watching when its popover shows and stops when it closes or the mark goes.
    @Test func theMarkWatchesForEscapeOnlyWhileItsPopoverShows() throws {
        let meter = ColorSchemeTests.folded(
            NoScreenTests.code(try AppSurfaceTests.source("Meter.swift")))
        let mark = try #require(AppSurfaceTests.block(after: "struct TipMark: View", in: meter))
        #expect(mark.contains("@State private var escape = TipEscape()"))
        #expect(
            mark.contains(
                ".onChange(of: shown) { _, now in if now { escape.start { shown = false } } else { escape.stop() } }"
            ))
        #expect(mark.contains(".onDisappear { escape.stop() }"))
    }
}
