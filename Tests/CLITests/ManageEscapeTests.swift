import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// Key status comes back to Manage accounts when the date picker's calendar goes and left it with
/// no window, as Escape did on macOS 14: the window then drew its controls inactive and took no
/// click until the app was switched away and back. Run in the end date suite, since every Manage
/// window hears each window's resign notice by its title. No window here is ordered in or made
/// key: the window's own seams say where key status is and record it being taken back.
extension ManageCloseSavesDateTests {
    /// A calendar stand-in that says it is still on screen.
    final class ShownPanel: NSPanel {
        override var isVisible: Bool { true }
    }

    /// How the calendar goes: it gives up key status, it closes, or it is hidden while it keeps it.
    static let goings: [(String, Notification.Name)] = [
        ("resigns key", NSWindow.didResignKeyNotification),
        ("closes", NSWindow.willCloseNotification),
        ("is hidden", NSWindow.didChangeOcclusionStateNotification),
    ]

    /// Each way the calendar goes, with key status then with no window, with the calendar still,
    /// with another window or with this one: the window takes key status back exactly in the first
    /// two, once, and the edit goes on, saving nothing.
    @Test func keyStatusComesBackWhenThePickersCalendarGoesAndLeftItNowhere() async throws {
        let other = Self.panel(holdingPicker: false)
        var checked = 0
        for (going, name) in Self.goings {
            for after in ["no window", "the calendar", "another window", "this window"] {
                let note = "\(going), then \(after)"
                let rig = try Rig()
                let picker = try await rig.openOnPicker()
                #expect(rig.window.makeFirstResponder(picker), "\(note)")
                rig.press("12", into: picker)
                var taken: [NSWindow] = []
                rig.window.takeKey = { taken.append($0) }
                let calendar = Self.panel(holdingPicker: true)
                rig.window.keyHolder = { calendar }
                NotificationCenter.default.post(
                    name: NSWindow.didResignKeyNotification, object: rig.window)
                await Rig.wait(seconds: MainActorWait.ceiling) {
                    rig.window.calendarWatched === calendar
                }
                #expect(rig.window.calendarWatched === calendar, "\(note)")
                let holder: NSWindow? =
                    switch after {
                    case "no window": nil
                    case "the calendar": calendar
                    case "another window": other
                    default: rig.window
                    }
                rig.window.keyHolder = { holder }
                let back = holder == nil || holder === calendar
                NotificationCenter.default.post(name: name, object: calendar)
                await Rig.wait(seconds: back ? MainActorWait.ceiling : 0.5) { !taken.isEmpty }
                #expect(taken.count == (back ? 1 : 0), "\(note)")
                if back { #expect(taken.first === rig.window, "\(note)") }
                #expect(rig.window.calendarWatched == nil, "\(note)")
                // A later notice of the gone calendar takes nothing more.
                NotificationCenter.default.post(name: name, object: calendar)
                await Rig.wait(seconds: 0.3) { taken.count > (back ? 1 : 0) }
                #expect(taken.count == (back ? 1 : 0), "\(note)")
                // The edit goes on: nothing is saved and the field keeps its focus.
                #expect(rig.window.firstResponder === picker, "\(note)")
                #expect(rig.model.endDateEdit == Self.edit("2040-12-15"), "\(note)")
                #expect(rig.home.calls().isEmpty && !rig.model.busy, "\(note)")
                checked += 1
            }
        }
        #expect(checked == 12)
    }

    /// A calendar still on screen keeps the watch and takes nothing; key status going to a panel
    /// with no date picker, such as a tip's popover, starts no watch, and that panel's notices
    /// take nothing.
    @Test func onlyTheCalendarGoingTakesKeyStatusBack() async throws {
        let rig = try Rig()
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        var taken: [NSWindow] = []
        rig.window.takeKey = { taken.append($0) }
        let shown = ShownPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 200), styleMask: [.titled],
            backing: .buffered, defer: true)
        shown.isReleasedWhenClosed = false
        shown.contentView?.addSubview(NSDatePicker())
        rig.window.keyHolder = { shown }
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: rig.window)
        await Rig.wait(seconds: MainActorWait.ceiling) { rig.window.calendarWatched === shown }
        #expect(rig.window.calendarWatched === shown)
        rig.window.keyHolder = { nil }
        for (_, name) in Self.goings {
            NotificationCenter.default.post(name: name, object: shown)
        }
        await Rig.wait(seconds: 0.5) { !taken.isEmpty }
        #expect(taken.isEmpty && rig.window.calendarWatched === shown)

        let popover = Self.panel(holdingPicker: false)
        rig.window.keyHolder = { popover }
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: rig.window)
        await Rig.wait(seconds: MainActorWait.ceiling) { rig.window.calendarWatched == nil }
        #expect(rig.window.calendarWatched == nil)
        rig.window.keyHolder = { nil }
        for (_, name) in Self.goings {
            NotificationCenter.default.post(name: name, object: popover)
        }
        await Rig.wait(seconds: 0.5) { !taken.isEmpty }
        #expect(taken.isEmpty)
    }

    /// A calendar its owner lets go of as it closes, before the turn the watch waits, is held by
    /// the watch alone: it still counts as gone, key status still comes back, and the end of the
    /// watch lets it go.
    @Test func aCalendarHeldOnlyByTheWatchStillGivesKeyStatusBack() async throws {
        let rig = try Rig()
        _ = try await rig.openOnPicker()
        var taken: [NSWindow] = []
        rig.window.takeKey = { taken.append($0) }
        weak var probe: NSWindow?
        var calendar: NSWindow? = Self.panel(holdingPicker: true)
        probe = calendar
        rig.window.keyHolder = { probe }
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: rig.window)
        await Rig.wait(seconds: MainActorWait.ceiling) { rig.window.calendarWatched != nil }
        #expect(rig.window.calendarWatched != nil && rig.window.calendarWatched === probe)
        rig.window.keyHolder = { nil }
        autoreleasepool {
            NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: calendar)
            calendar = nil
        }
        #expect(probe != nil, "the watch holds the calendar")
        await Rig.wait(seconds: MainActorWait.ceiling) { !taken.isEmpty }
        #expect(taken.count == 1 && taken.first === rig.window)
        #expect(rig.window.calendarWatched == nil)
        await Rig.wait(seconds: MainActorWait.ceiling) { probe == nil }
        #expect(probe == nil, "the end of the watch lets the calendar go")
    }

    /// Closing the window ends the watch, so a calendar that goes with it, just before the close
    /// or after it, takes nothing back to the closed window.
    @Test func closingTheWindowEndsTheWatchAndTakesNothing() async throws {
        let rig = try Rig()
        _ = try await rig.openOnPicker()
        var taken: [NSWindow] = []
        rig.window.takeKey = { taken.append($0) }
        let calendar = Self.panel(holdingPicker: true)
        rig.window.keyHolder = { calendar }
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: rig.window)
        await Rig.wait(seconds: MainActorWait.ceiling) { rig.window.calendarWatched === calendar }
        #expect(rig.window.calendarWatched === calendar)
        rig.window.keyHolder = { nil }
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: calendar)
        rig.window.performClose(nil)
        #expect(rig.window.calendarWatched == nil)
        for (_, name) in Self.goings {
            NotificationCenter.default.post(name: name, object: calendar)
        }
        await Rig.wait(seconds: 0.5) { !taken.isEmpty }
        #expect(taken.isEmpty && rig.window.calendarWatched == nil)
        await Rig.wait(seconds: MainActorWait.ceiling) { !rig.model.isOpen }
        #expect(!rig.model.isOpen)
    }

    /// The live call that takes key status back runs only while the app is active and the window
    /// is on screen, and makes the attached sheet key over its window, which it makes main.
    @Test func theLiveKeyReturnWaitsForTheAppAndPrefersTheSheet() throws {
        let window = try AppSurfaceTests.source("Manage/ManageWindow.swift")
        let take = try #require(
            AppSurfaceTests.block(after: "var takeKey: @MainActor (NSWindow) -> Void =", in: window)
        )
        let active = try #require(take.range(of: "guard NSApp.isActive else { return }"))
        let shown = try #require(take.range(of: "guard window.isVisible else { return }"))
        let main = try #require(take.range(of: "(window.sheetParent ?? window).makeMain()"))
        let key = try #require(take.range(of: "window.makeKey()"))
        #expect(active.lowerBound < shown.lowerBound && shown.lowerBound < main.lowerBound)
        #expect(main.lowerBound < key.lowerBound)
        let went = try #require(AppSurfaceTests.block(after: "func calendarWent()", in: window))
        #expect(went.contains("takeKey(attachedSheet ?? self)"))
    }
}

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
