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
    static func key(
        _ code: UInt16, _ characters: String, _ type: NSEvent.EventType = .keyDown,
        _ flags: NSEvent.ModifierFlags = []
    ) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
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

    /// Escape with Command, Option or Control is another shortcut and goes on; Shift and Caps
    /// Lock change nothing, so Escape still closes.
    @Test func onlyAPlainEscapeClosesThePopover() throws {
        for flag: NSEvent.ModifierFlags in [.command, .option, .control, [.command, .shift]] {
            #expect(!TipEscape.closes(try Self.key(53, "\u{1b}", .keyDown, flag)), "\(flag)")
        }
        for flag: NSEvent.ModifierFlags in [.shift, .capsLock, [.shift, .capsLock]] {
            #expect(TipEscape.closes(try Self.key(53, "\u{1b}", .keyDown, flag)), "\(flag)")
        }
    }

    static func window() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    /// Escape in another window than the one the popover opened from goes on to that window. In
    /// the Add sheet, which is a window of its own, it closes the popover and goes no further, so
    /// the sheet is not cancelled and the typed label and email stay.
    @Test func escapeInAnotherWindowGoesOn() throws {
        let manage = Self.window()
        let sheet = ManageCloseSavesDateTests.SheetPanel(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled],
            backing: .buffered, defer: true)
        sheet.isReleasedWhenClosed = false
        sheet.parentSheetWindow = manage
        let other = Self.window()
        let escape = try Self.key(53, "\u{1b}")
        // A popover opened from the sheet, with the sheet key: Escape there closes it.
        #expect(TipEscape.closes(escape, in: sheet, openedFrom: sheet))
        // A popover opened from the window, Escape typed in its sheet, or the other way round.
        #expect(TipEscape.closes(escape, in: sheet, openedFrom: manage))
        #expect(TipEscape.closes(escape, in: manage, openedFrom: sheet))
        #expect(TipEscape.closes(escape, in: manage, openedFrom: manage))
        // Any other window keeps its Escape.
        #expect(!TipEscape.closes(escape, in: other, openedFrom: sheet))
        #expect(!TipEscape.closes(escape, in: other, openedFrom: manage))
        #expect(!TipEscape.closes(escape, in: nil, openedFrom: manage))
        // With no key window when the popover opened, any window's Escape closes it, as before.
        #expect(TipEscape.closes(escape, in: other, openedFrom: nil))
        #expect(TipEscape.closes(escape, in: nil, openedFrom: nil))
    }

    /// The monitor closes the popover on Escape and keeps the key from going on; it passes every
    /// other key, so typing still reaches the window under the popover.
    @Test func theMonitorKeepsEscapeAndPassesEveryOtherKey() throws {
        let meter = ColorSchemeTests.folded(
            NoScreenTests.code(try AppSurfaceTests.source("Meter.swift")))
        let start = try #require(
            AppSurfaceTests.block(
                after: "func start( from opener: NSWindow? = NSApp?.keyWindow,", in: meter))
        #expect(start.contains("NSEvent.addLocalMonitorForEvents(matching: .keyDown)"))
        let guardLine = "guard Self.closes(event, in: event.window, openedFrom: opener) else"
        let pass = try #require(start.range(of: guardLine + " { return event }"))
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
