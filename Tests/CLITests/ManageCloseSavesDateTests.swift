import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// An end date edit, however it ends, saves exactly the date the field shows, and nothing when
/// that is before today: a part year among them. The picker hands on digits still being typed
/// only when it loses focus, at a key that completes a part, or about a second after the last
/// key, so every route that ends the edit takes focus from it first. These tests type into the
/// real picker of the real window content, in the app's own window type, never ordered in or
/// made key, end the edit by each route (a close, focus moving to another control, the window
/// no longer key), and read the commands a fake agent-balancer received.
@MainActor
@Suite(.serialized) struct ManageCloseSavesDateTests {
    nonisolated static let label = "pool-a"
    nonisolated static let start = "2040-06-15"

    /// A temporary home whose fake agent-balancer logs each call and, as the real tool does,
    /// writes a new end date into the status file. Its `login` takes a second, so a test can
    /// close the window while a command runs.
    final class Home {
        let root: URL
        let log: URL
        let tool: URL

        init(
            start: String, second: Bool = false, failing: Bool = false, loginSeconds: Int = 1
        ) throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("ab-close-date-\(UUID().uuidString)")
            log = root.appendingPathComponent("calls.log")
            tool = root.appendingPathComponent("bin/agent-balancer")
            let data = root.appendingPathComponent(".agent-balancer")
            let state = data.appendingPathComponent("state")
            // The status reader takes only folders that no one else can open.
            for folder in [root, data, state] {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            }
            try FileManager.default.createDirectory(
                at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
            let status = state.appendingPathComponent("status.json")
            let template = root.appendingPathComponent("status.template")
            try Self.status(ends: "ENDS_AT", second: second).write(
                to: template, atomically: true, encoding: .utf8)
            try Self.status(ends: start, second: second).write(
                to: status, atomically: true, encoding: .utf8)
            let script = """
                #!/bin/sh
                echo "$*" >> "\(log.path)"
                if [ "$1" = "login" ]; then
                  /bin/sleep \(loginSeconds)
                fi
                if [ "$1" = "config" ] && [ "\(failing ? "fail" : "ok")" = "fail" ]; then
                  echo "Refused: $5" >&2
                  exit 1
                fi
                if [ "$1 $2 $4" = "config set ends" ]; then
                  /usr/bin/sed "s/ENDS_AT/$5/" "\(template.path)" > "\(status.path).new"
                  /bin/mv "\(status.path).new" "\(status.path)"
                fi
                echo "Fine: $1"
                exit 0
                """
            let source = root.appendingPathComponent("agent-balancer.sh")
            try script.write(to: source, atomically: true, encoding: .utf8)
            // Copied, not written in place, so no process started meanwhile holds it open to write.
            try FileManager.default.copyItem(at: source, to: tool)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: tool.path)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        static func status(ends: String, second: Bool = false) -> String {
            let other =
                second
                ? """
                , { "label": "pool-b", "email": "pool-b@example.com",
                    "role": "pool", "kind": "token", "state": "ok",
                    "loginExpiresAt": "2041-10-27T10:00:00Z", "loginExpiresSource": "estimate" }
                """ : ""
            return """
                { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
                  "accounts": [
                    { "label": "\(ManageCloseSavesDateTests.label)", "email": "pool-a@example.com",
                      "role": "pool", "kind": "token", "state": "ok",
                      "loginExpiresAt": "2041-10-27T10:00:00Z", "loginExpiresSource": "estimate",
                      "endsAt": "\(ends)" }\(other)
                  ] }
                """
        }

        var context: ToolContext { ToolContext(home: root, ambient: [:]) }

        /// The calls made, without the version check the runner makes before each one.
        func calls() -> [String] {
            ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
                .split(separator: "\n").map(String.init).filter { $0 != "--version" }
        }
    }

    /// Where the picker runs: a locale, which sets the order of its parts, a time zone, and the
    /// calendar it shows, given to the content as the app's own come from the system. Days the
    /// tests write are Gregorian, as the stored date is.
    struct Place: CustomStringConvertible {
        var locale = "en_US"
        var zone = TimeZone.current
        var shown = Calendar.Identifier.gregorian

        var calendar: Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            return calendar
        }

        var shownCalendar: Calendar {
            var calendar = Calendar(identifier: shown)
            calendar.timeZone = zone
            return calendar
        }

        var description: String { "\(locale) \(zone.identifier) \(shown)" }

        func iso(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(
                format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }

        func today() -> String { iso(Date()) }

        /// The day `days` after today here.
        func day(_ days: Int) -> String {
            iso(calendar.date(byAdding: .day, value: days, to: Date()) ?? Date())
        }
    }

    /// The app's own window type around the content, with the app's delegate. It is never ordered
    /// in or made key, so it stays off the screen; `reopened` stands in for a newer open being on
    /// screen, and no window holds key status unless a test says one does.
    @MainActor final class OffScreenWindow: ManageWindowHandle {
        let window: ManageNSWindow
        let closer: ManageWindowCloser
        /// Another control in the window, which takes focus as a click elsewhere or Tab out does.
        let other = NSTextField(string: "")
        var reopened = false

        init(content: AnyView, closed: @escaping @MainActor @Sendable () -> Void, place: Place) {
            closer = ManageWindowCloser(closed: closed)
            let controller = NSHostingController(
                rootView: AnyView(
                    content.environment(\.locale, Locale(identifier: place.locale))
                        .environment(\.timeZone, place.zone)
                        .environment(\.calendar, place.shownCalendar)))
            window = ManageNSWindow(contentViewController: controller)
            window.keyHolder = { nil }
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.title = "Manage accounts"
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 720, height: 900))
            window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
            window.delegate = closer
            other.frame = NSRect(x: 0, y: 0, width: 80, height: 22)
            window.contentView?.addSubview(other)
        }

        var isVisible: Bool { reopened || window.isVisible }
        var isMiniaturized: Bool { window.isMiniaturized }
        func restore() {}
        func bringToFront() {}
    }

    @MainActor final class Rig {
        let home: Home
        let model: ManageViewModel
        let opener: ManageOpener
        let place: Place
        var made: [OffScreenWindow] = []

        init(
            start: String = ManageCloseSavesDateTests.start, place: Place = Place(),
            failing: Bool = false, loginSeconds: Int = 1
        ) throws {
            home = try Home(start: start, failing: failing, loginSeconds: loginSeconds)
            self.place = place
            let context = home.context
            model = ManageViewModel(
                context: context, runner: CLIRunner(context: context, candidates: [home.tool]))
            var rig: Rig?
            opener = ManageOpener(
                model: model, copy: { _ in },
                host: ManageWindowHost(
                    makeWindow: { content, closed in
                        let window = OffScreenWindow(content: content, closed: closed, place: place)
                        rig?.made.append(window)
                        return window
                    },
                    activate: {}))
            rig = self
        }

        var window: ManageNSWindow { made[0].window }

        /// Opens the window on the account and returns its date picker once the content is built.
        func openOnPicker() async throws -> NSDatePicker {
            opener.present()
            model.selection = ManageCloseSavesDateTests.label
            var found: NSDatePicker?
            await Self.wait(seconds: 30) {
                window.contentView?.layoutSubtreeIfNeeded()
                found = window.contentView.flatMap { Self.picker(in: $0) }
                return found != nil
            }
            return try #require(found)
        }

        static func picker(in view: NSView) -> NSDatePicker? {
            if let picker = view as? NSDatePicker { return picker }
            for sub in view.subviews {
                if let picker = picker(in: sub) { return picker }
            }
            return nil
        }

        /// Types `keys` into the picker as key presses, the way the keyboard reaches it.
        func press(_ keys: String, into picker: NSDatePicker) {
            for event in Self.keyEvents(keys, windowNumber: window.windowNumber) {
                picker.keyDown(with: event)
            }
        }

        static func keyEvents(_ keys: String, windowNumber: Int) -> [NSEvent] {
            let codes: [Character: UInt16] = [
                "0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28,
                "9": 25, "/": 44, "\t": 48, "\u{7f}": 51, "\u{F700}": 126, "\u{F701}": 125,
            ]
            var events: [NSEvent] = []
            for key in keys {
                let arrow = key == "\u{F701}" || key == "\u{F700}"
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero,
                    modifierFlags: arrow ? [.numericPad, .function] : [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: windowNumber, context: nil, characters: String(key),
                    charactersIgnoringModifiers: String(key), isARepeat: false,
                    keyCode: codes[key] ?? 0)
                if let event { events.append(event) }
            }
            return events
        }

        /// Waits for the save the route starts and for its command to finish, then checks the
        /// commands the fake tool ran. Under a full test run the command can take many seconds.
        func waitForCalls(_ expected: [String], _ note: String = "") async {
            await Self.wait(seconds: 30) { model.busy || model.bar != nil }
            await Self.wait(seconds: 60) { !model.busy && home.calls() == expected }
            #expect(home.calls() == expected, "\(note) bar: \(model.bar?.text ?? "none")")
        }

        /// Checks that nothing is saved: the window settles, the save the route started has run,
        /// and no command starts and no edit is left. Every route has taken focus from the picker
        /// by now, which stops its own timer.
        func expectNothingSaved(_ note: String) async {
            await Self.wait(seconds: 1) {
                window.contentView?.layoutSubtreeIfNeeded()
                return model.busy || model.bar != nil || !home.calls().isEmpty
            }
            #expect(home.calls().isEmpty, "\(note)")
            #expect(!model.busy && model.bar == nil, "\(note) bar: \(model.bar?.text ?? "none")")
            #expect(model.endDateEdit == nil, "\(note)")
        }

        /// Waits for the picker to show `day`, letting the window lay out its content meanwhile.
        func expectShown(_ day: String, by picker: NSDatePicker, _ note: String = "") async {
            await Self.wait(seconds: 10) {
                window.contentView?.layoutSubtreeIfNeeded()
                return place.iso(picker.dateValue) == day
            }
            #expect(place.iso(picker.dateValue) == day, "\(note)")
        }

        /// Waits until `condition` holds, or until `seconds` have passed and it was asked five
        /// times: the checks share the main thread, which can stay busy past a short wait.
        static func wait(seconds: Double, until condition: () -> Bool) async {
            let deadline = Date().addingTimeInterval(seconds)
            var asked = 0
            while !condition(), asked < 5 || Date() < deadline {
                asked += 1
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    /// Each way an edit ends.
    enum Route: CaseIterable {
        /// The close button and Command-W both send `performClose`.
        case closeButton
        /// Any other close of the window.
        case close
        /// Focus moves to another control, as a click elsewhere or Tab out does.
        case focusLeaves
        /// The window stops being key while digits are still being typed: a tip's popover,
        /// another app, a sheet or the menu panel takes key status.
        case notKey
        /// The same once the picker's own second has passed.
        case notKeyAfterAPause

        var closes: Bool { self == .closeButton || self == .close }
        var leavesKey: Bool { self == .notKey || self == .notKeyAfterAPause }

        @MainActor func run(_ rig: Rig) {
            switch self {
            case .closeButton: rig.window.performClose(nil)
            case .close: rig.window.close()
            case .focusLeaves:
                _ = rig.window.makeFirstResponder(rig.made[0].other)
                // SwiftUI reports a field's lost focus only in a key window, so the test ends the
                // edit as the field's `ended` does.
                Task { await rig.model.finishEndDate() }
            case .notKey, .notKeyAfterAPause:
                NotificationCenter.default.post(
                    name: NSWindow.didResignKeyNotification, object: rig.window)
            }
        }
    }

    /// One entry of the grid: the account's date, the keys typed after the picker takes focus on
    /// its first part, the date the picker has handed on as they are typed, the one it has handed
    /// on once its own second has passed when that differs, and the date the field shows when the
    /// edit ends, which is the one saved. `saved` is nil when that day is before today, or a
    /// part was emptied: nothing is saved, and the field shows its own date.
    struct Entry {
        let name: String
        var start = ManageCloseSavesDateTests.start
        let keys: String
        var before: String?
        var paused: String??
        var saved: String?
    }

    static let down = "\u{F701}"
    static let up = "\u{F700}"

    /// The grid for a month-first locale. Days that depend on today are worked out in `place`.
    static func entries(_ place: Place) -> [Entry] {
        let today = place.today()
        let parts = place.calendar.dateComponents([.year, .month, .day], from: Date())
        let year = parts.year ?? 2026
        let todayKeys = "\(parts.month ?? 1)/\(parts.day ?? 1)/\(year)"
        // The tool takes today or later in this Mac's own zone.
        let host = Place().today()
        let january31 = "\(year)-01-31"
        let past = place.day(-9)
        return [
            Entry(name: "whole month", keys: "12", before: "2040-12-15", saved: "2040-12-15"),
            Entry(name: "whole year", keys: "\t\t2041", before: "2041-06-15", saved: "2041-06-15"),
            Entry(
                name: "today in full", keys: todayKeys, before: today,
                saved: today >= host ? today : nil),
            // A whole year before today is handed on as it is and refused at the end of the edit.
            Entry(name: "whole year before today", keys: "\t\t2025", before: "2025-06-15"),
            Entry(name: "part year 2", keys: "\t\t2", paused: "0002-06-15"),
            Entry(name: "part year 20", keys: "\t\t20", paused: "0020-06-15"),
            Entry(name: "part year 27", keys: "\t\t27", paused: "0027-06-15"),
            Entry(name: "part year 204", keys: "\t\t204", paused: "0204-06-15"),
            Entry(name: "part month", keys: "1", paused: "2040-01-15", saved: "2040-01-15"),
            // January of this year is before today, so it is held but saved nothing, from
            // February on.
            Entry(
                name: "part month before today", start: "\(year)-12-31", keys: "1",
                paused: january31,
                saved: january31 < today ? nil : january31),
            Entry(name: "month 01", keys: "01", paused: "2040-01-15", saved: "2040-01-15"),
            Entry(name: "part day", keys: "\t3", paused: "2040-06-03", saved: "2040-06-03"),
            Entry(name: "day 01", keys: "\t01", paused: "2040-06-01", saved: "2040-06-01"),
            Entry(name: "day 02", keys: "\t02", paused: "2040-06-02", saved: "2040-06-02"),
            Entry(name: "day 03", keys: "\t03", paused: "2040-06-03", saved: "2040-06-03"),
            Entry(
                name: "whole month then part day", keys: "12\t1", before: "2040-12-15",
                paused: "2040-12-01", saved: "2040-12-01"),
            Entry(
                name: "12/1", keys: "12/1", before: "2040-12-15", paused: "2040-12-01",
                saved: "2040-12-01"),
            Entry(
                name: "12/01", keys: "12/01", before: "2040-12-15", paused: "2040-12-01",
                saved: "2040-12-01"),
            // Saved is the date the field shows once the edit ends. Delete drops the last digit,
            // which the picker hands on only when it loses focus. A part left empty is no date:
            // the picker would fill it back in from its own date, so the edit saves nothing and
            // the field shows the stored date, until a digit goes into the part again.
            Entry(name: "one Delete in the month 6", keys: "\u{7f}"),
            Entry(
                name: "whole month then emptied day", keys: "12\t\u{7f}\u{7f}",
                before: "2040-12-15"),
            Entry(
                name: "emptied day then a digit", keys: "12\t\u{7f}\u{7f}4",
                before: "2040-12-04", saved: "2040-12-04"),
            Entry(
                name: "emptied day then an arrow", keys: "12\t\u{7f}\u{7f}\(up)",
                before: "2040-12-16", saved: "2040-12-16"),
            Entry(
                name: "whole day then emptied day", keys: "\t12\u{7f}\u{7f}", before: "2040-06-12"),
            Entry(
                name: "whole month then emptied year", keys: "12\t\t\u{7f}\u{7f}\u{7f}\u{7f}",
                before: "2040-12-15"),
            Entry(
                name: "one Delete in the month 12", start: "2040-12-15", keys: "\u{7f}",
                saved: "2040-01-15"),
            Entry(name: "one Delete in the day 15", keys: "\t\u{7f}", saved: "2040-06-01"),
            Entry(
                name: "one Delete in the day 31", start: "2040-05-31", keys: "\t\u{7f}",
                saved: "2040-05-03"),
            Entry(name: "one Delete in the year", keys: "\t\t\u{7f}"),
            Entry(name: "emptied year", keys: "\t\t\u{7f}\u{7f}\u{7f}\u{7f}"),
            Entry(name: "nothing typed", keys: ""),
            // The month was handed on whole; the year then raised drops the whole edit.
            Entry(
                name: "whole month then part year", keys: "12\t\t20", before: "2040-12-15",
                paused: "0020-12-15"),
            // Stepped back to the stored date, which is not saved again.
            Entry(
                name: "back to the stored date", keys: "12" + String(repeating: down, count: 6),
                before: "2040-06-15"),
            // A date already past stays in the field as it is, and nothing is saved.
            Entry(name: "already past", start: past, keys: ""),
        ]
    }

    /// The grid for a locale that puts the year first, where a whole date typed in field order
    /// ends with its day.
    static let yearFirstEntries: [Entry] = [
        Entry(
            name: "2041 06 01", keys: "2041\t06\t01", before: "2041-06-15", paused: "2041-06-01",
            saved: "2041-06-01"),
        Entry(
            name: "2041 06 03", keys: "2041\t06\t03", before: "2041-06-15", paused: "2041-06-03",
            saved: "2041-06-03"),
        Entry(
            name: "2041 06 04", keys: "2041\t06\t04", before: "2041-06-04", saved: "2041-06-04"),
        Entry(
            name: "2041 6 1", keys: "2041\t6\t1", before: "2041-06-15", paused: "2041-06-01",
            saved: "2041-06-01"),
        Entry(name: "whole month", keys: "\t12", before: "2040-12-15", saved: "2040-12-15"),
        Entry(name: "part year 20", keys: "20", paused: "0020-06-15"),
        Entry(
            name: "emptied day after a whole month", keys: "\t12\t\u{7f}\u{7f}",
            before: "2040-12-15"),
        Entry(
            name: "emptied month after a whole year", keys: "2041\t\u{7f}\u{7f}",
            before: "2041-06-15"),
    ]

    /// Regions that put the day first: an emptied month after a whole day saves nothing, with the
    /// month written with one digit or two.
    static let dayFirstEntries: [Entry] = [
        Entry(
            name: "emptied month after a whole day", keys: "12\t\u{7f}\u{7f}", before: "2040-06-12"),
        Entry(
            name: "emptied month then a digit", keys: "12\t\u{7f}\u{7f}3", before: "2040-03-12",
            saved: "2040-03-12"),
    ]

    static func edit(_ date: String?) -> EndDateEdit? {
        date.map { EndDateEdit(label: label, date: $0) }
    }

    /// Waits past midnight when it is less than `seconds` away here or in this Mac's own zone, so
    /// a case that counts on today does not cross into tomorrow.
    static func clearOfMidnight(_ place: Place, within seconds: Double = 60) async {
        for zone in [place.zone, TimeZone.current] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let now = Date()
            guard
                let next = calendar.nextDate(
                    after: now, matching: DateComponents(hour: 0, minute: 0, second: 0),
                    matchingPolicy: .nextTime)
            else { continue }
            let left = next.timeIntervalSince(now)
            if left < seconds { try? await Task.sleep(for: .seconds(left + 1)) }
        }
    }

    /// One check of a grid: the entry of `list` named `name`, ended by `route` in `place`.
    struct Check {
        let name: String
        let route: Route
        let place: Place
        var list: @MainActor (Place) -> [Entry] = ManageCloseSavesDateTests.entries
    }

    /// Runs the checks of a grid, eight at once: each spends nearly all its time waiting, on a
    /// home, window and model of its own. Returns the notes of those that ran to their end, so
    /// a grid sees one that was dropped, or replaced by a second run of another.
    static func run(_ checks: [Check]) async -> Set<String> {
        var ran: Set<String> = []
        mostEditsOpen = 0
        // The content hears of any Manage window that stops being key and saves its own edit, as
        // the app has only one. So no check stops being key while another counts on its edit.
        for some in [checks.filter { !$0.route.leavesKey }, checks.filter(\.route.leavesKey)] {
            await withTaskGroup(of: Set<String>.self) { group in
                let atOnce = 8
                for first in 0..<atOnce {
                    group.addTask {
                        var ran: Set<String> = []
                        for index in stride(from: first, to: some.count, by: atOnce) {
                            let check = some[index]
                            // Recorded, not thrown, so the checks after it still run.
                            do { ran.insert(try await Self.check(check)) } catch {
                                Issue.record(error, "\(check.place) \(check.route) \(check.name)")
                            }
                        }
                        return ran
                    }
                }
                for await notes in group { ran.formUnion(notes) }
            }
        }
        // One after another, the checks take more than twice as long and nothing else fails.
        #expect((2...8).contains(mostEditsOpen), "\(mostEditsOpen) edits open at once")
        return ran
    }

    /// True while a check whose window stops being key is between its first key and its save.
    static var keyTurnTaken = false
    /// The edits open now, and the most open at once in the grid that runs.
    static var editsOpen = 0
    static var mostEditsOpen = 0

    /// Types one entry, ends the edit by one route, and checks the save, the field, the window
    /// reopened after a close, and that a second end saves nothing more. Returns its note.
    static func check(_ check: Check) async throws -> String {
        let (route, place) = (check.route, check.place)
        // Up to seven other checks can take their turn first.
        await clearOfMidnight(place, within: route.leavesKey ? 300 : 60)
        let entry = try #require(check.list(place).first { $0.name == check.name })
        let note = "\(place) \(route) \(entry.name)"
        let rig = try Rig(start: entry.start, place: place)
        let picker = try await rig.openOnPicker()
        #expect(picker.timeZone?.identifier == place.zone.identifier, "\(note)")
        if route.leavesKey {
            while keyTurnTaken { try await Task.sleep(for: .milliseconds(25)) }
            keyTurnTaken = true
        }
        editsOpen += 1
        mostEditsOpen = max(mostEditsOpen, editsOpen)
        #expect(rig.window.makeFirstResponder(picker), "\(note)")
        rig.press(entry.keys, into: picker)
        #expect(rig.model.endDateEdit == edit(entry.before), "\(note): as typed")
        if route == .notKeyAfterAPause {
            let handedOn = entry.paused ?? entry.before
            let paused = Date().addingTimeInterval(1.5)
            await Rig.wait(seconds: 10) {
                Date() >= paused && rig.model.endDateEdit == edit(handedOn)
            }
            #expect(rig.model.endDateEdit == edit(handedOn), "\(note): after a second")
        }
        route.run(rig)
        // Every route takes focus from the picker, so it hands on the date it shows.
        await Rig.wait(seconds: 10) { !(rig.window.firstResponder is NSDatePicker) }
        #expect(!(rig.window.firstResponder is NSDatePicker), "\(note): focus")
        if let saved = entry.saved {
            await rig.waitForCalls(["config set \(label) ends \(saved)"], note)
            #expect(rig.model.endDateEdit == nil, "\(note)")
            #expect(
                rig.model.bar?.command == "agent-balancer config set \(label) ends \(saved)",
                "\(note)")
        } else {
            await rig.expectNothingSaved(note)
        }
        editsOpen -= 1
        if route.leavesKey { keyTurnTaken = false }
        if route.closes {
            rig.opener.present()
            #expect(rig.made.count == 1, "\(note)")
            #expect(!(rig.window.firstResponder is NSDatePicker), "\(note)")
        }
        #expect(rig.model.panel?.ends == .on(entry.saved ?? entry.start), "\(note)")
        await rig.expectShown(entry.saved ?? entry.start, by: picker, note)
        #expect(!rig.window.isVisible, "\(note): on screen")
        // A second end, here a close, has nothing left to save.
        let calls = rig.home.calls()
        rig.window.performClose(nil)
        await Rig.wait(seconds: 0.5) { rig.model.busy || rig.home.calls() != calls }
        #expect(rig.home.calls() == calls && !rig.model.busy, "\(note): second close")
        return note
    }

    /// The end of an edit takes two turns of the main thread, which another check can hold for
    /// longer than a short wait lasts.
    @Test func aWaitLeavesABusyMainThreadTimeForTheTurnsItWaitsFor() async {
        var ended = false
        Task {
            usleep(200_000)
            Task { ended = true }
        }
        await Rig.wait(seconds: 0.05) { ended }
        #expect(ended)
    }

    @Test func everyRouteSavesTheDateTheFieldShows() async throws {
        let place = Place()
        let names = Self.entries(place).map(\.name)
        let ran = await Self.run(
            Route.allCases.flatMap { route in
                names.map { Check(name: $0, route: route, place: place) }
            })
        #expect(ran.count == 165)
    }

    @Test func yearFirstRegionsSaveTheDateTheFieldShows() async throws {
        var checks: [Check] = []
        for locale in ["sv_SE", "en_CA", "ja_JP"] {
            let place = Place(locale: locale)
            for route in Route.allCases {
                checks += Self.yearFirstEntries.map {
                    Check(
                        name: $0.name, route: route, place: place,
                        list: { _ in Self.yearFirstEntries })
                }
            }
        }
        let ran = await Self.run(checks)
        #expect(ran.count == 120)
    }

    @Test func dayFirstRegionsSaveNothingForAnEmptiedMonth() async throws {
        var checks: [Check] = []
        for locale in ["en_GB", "de_DE"] {
            let place = Place(locale: locale)
            for route in Route.allCases {
                checks += Self.dayFirstEntries.map {
                    Check(
                        name: $0.name, route: route, place: place,
                        list: { _ in Self.dayFirstEntries })
                }
            }
        }
        let ran = await Self.run(checks)
        #expect(ran.count == 20)
    }

    /// Today picked in the calendar arrives as the start of today. It is a day like any other, and
    /// each way of ending the edit saves it once.
    @Test func todayPickedAsTheStartOfTheDayIsSavedByEachRoute() async throws {
        let place = Place()
        for route in Route.allCases {
            await Self.clearOfMidnight(place)
            let note = "\(route)"
            let rig = try Rig()
            let picker = try await rig.openOnPicker()
            let today = place.today()
            #expect(rig.window.makeFirstResponder(picker), "\(note)")
            picker.dateValue = place.calendar.startOfDay(for: Date())
            picker.sendAction(picker.action, to: picker.target)
            #expect(rig.model.endDateEdit == Self.edit(today), "\(note): as picked")
            route.run(rig)
            await Rig.wait(seconds: 10) { !(rig.window.firstResponder is NSDatePicker) }
            await rig.waitForCalls(["config set \(Self.label) ends \(today)"], note)
            await rig.expectShown(today, by: picker, note)
        }
    }

    /// A January date typed in December saves as typed: the month alone lands before today on the
    /// way, and the field must not raise it.
    @Test func aWholeDateTypedInFieldOrderSavesWhenAPartLiesBeforeToday() async throws {
        let place = Place()
        await Self.clearOfMidnight(place)
        let year = place.calendar.component(.year, from: Date())
        let rig = try Rig(start: "\(year)-12-31")
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("1/31/\(year + 1)", into: picker)
        rig.window.performClose(nil)
        await rig.waitForCalls(["config set \(Self.label) ends \(year + 1)-01-31"])
    }

    /// The field's dates sit at noon in the picker's own zone, so the day saved is the day shown
    /// in a zone far either side of UTC, whatever this Mac's own zone is.
    @Test func zonesFarFromUTCSaveTheDateTheFieldShows() async throws {
        let names = ["whole month", "part day", "today in full", "part year 20", "already past"]
        var checks: [Check] = []
        for zone in ["Pacific/Kiritimati", "Etc/GMT+12"] {
            let place = Place(zone: try #require(TimeZone(identifier: zone)))
            for route in Route.allCases {
                checks += names.map { Check(name: $0, route: route, place: place) }
            }
        }
        let ran = await Self.run(checks)
        #expect(ran.count == 50)
    }

    /// The first day of 2040 on which a clock change skips midnight in `place`.
    static func skippedMidnight(in place: Place) -> String? {
        let calendar = place.calendar
        var day = calendar.date(from: DateComponents(year: 2040, month: 1, day: 1, hour: 12))
        while let noon = day, calendar.component(.year, from: noon) == 2040 {
            if calendar.component(.hour, from: calendar.startOfDay(for: noon)) != 0 {
                return place.iso(noon)
            }
            day = calendar.date(byAdding: .day, value: 1, to: noon)
        }
        return nil
    }

    /// On a day whose midnight a clock change skips, the field still shows that day, and an
    /// edit saves the day shown.
    @Test func aDayWhoseMidnightIsSkippedIsShownAndSavedAsItIs() async throws {
        for zone in ["America/Santiago", "Atlantic/Azores"] {
            let place = Place(zone: try #require(TimeZone(identifier: zone)))
            let day = try #require(Self.skippedMidnight(in: place), "\(zone)")
            let cases: [(String, String?)] = [("", nil), ("\t\t2041", "2041" + day.dropFirst(4))]
            for (keys, saved) in cases {
                let note = "\(zone) \(day) \(keys.isEmpty ? "nothing typed" : "year 2041")"
                let rig = try Rig(start: day, place: place)
                let picker = try await rig.openOnPicker()
                await rig.expectShown(day, by: picker, note)
                #expect(rig.window.makeFirstResponder(picker), "\(note)")
                rig.press(keys, into: picker)
                rig.window.performClose(nil)
                if let saved {
                    await rig.waitForCalls(["config set \(Self.label) ends \(saved)"], note)
                } else {
                    await rig.expectNothingSaved(note)
                }
            }
        }
    }

    /// A Mac set to another calendar shows the picker in it, but the stored date stays Gregorian:
    /// the field opens on the stored day, and a year typed in that calendar saves its Gregorian day.
    @Test func anotherCalendarOpensOnTheStoredDayAndSavesTheGregorianDay() async throws {
        // 2584 in the Buddhist calendar, and year 23 of the Reiwa era, are 2041. The Japanese
        // calendar shows its era as a part of its own before the year: 6/15/R22.
        let cases: [(Calendar.Identifier, String)] = [
            (.buddhist, "\t\t2584"), (.japanese, "\t\t\t23"),
        ]
        for (shown, keys) in cases {
            let place = Place(shown: shown)
            let note = "\(place)"
            let rig = try Rig(place: place)
            let picker = try await rig.openOnPicker()
            #expect(picker.calendar?.identifier == shown, "\(note)")
            await rig.expectShown(Self.start, by: picker, note)
            #expect(rig.window.makeFirstResponder(picker), "\(note)")
            rig.press(keys, into: picker)
            rig.window.performClose(nil)
            await rig.waitForCalls(["config set \(Self.label) ends 2041-06-15"], note)
            rig.opener.present()
            await rig.expectShown("2041-06-15", by: picker, note)
        }
    }

    /// Key status coming back to the window ends nothing, and going to a tip's popover, a sheet or
    /// another window ends the edit with the date the field shows.
    @Test func keyStatusGoingAnywhereButBackToTheWindowEndsTheEdit() async throws {
        let rig = try Rig()
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("12", into: picker)
        rig.window.keyHolder = { rig.window }
        NotificationCenter.default.post(
            name: NSWindow.didResignKeyNotification, object: rig.window)
        await Rig.wait(seconds: 0.5) { !(rig.window.firstResponder is NSDatePicker) }
        #expect(rig.window.firstResponder === picker)
        #expect(rig.home.calls().isEmpty && !rig.model.busy)
        // A day still being typed, well inside the picker's own second, is handed on and saved.
        rig.press("\t1", into: picker)
        #expect(rig.model.endDateEdit == Self.edit("2040-12-15"))
        let popover = Self.panel()
        rig.window.keyHolder = { popover }
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: rig.window)
        await rig.waitForCalls(["config set \(Self.label) ends 2040-12-01"])
        #expect(!(rig.window.firstResponder is NSDatePicker))
    }

    /// A sheet stand-in: a panel attached to another window.
    final class SheetPanel: NSPanel {
        var parentSheetWindow: NSWindow?
        override var sheetParent: NSWindow? { parentSheetWindow }
    }

    static func panel(sheetOf parent: NSWindow? = nil) -> NSPanel {
        let panel = SheetPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 200), styleMask: [.titled],
            backing: .buffered, defer: true)
        panel.parentSheetWindow = parent
        panel.isReleasedWhenClosed = false
        return panel
    }

    /// The Add sheet is a window of its own: when it becomes key it shows help tags while the app
    /// is inactive too, as the Manage accounts window does. A window of no account of the app's
    /// is left as it is.
    @Test func aSheetOfTheManageWindowShowsHelpTagsWhileTheAppIsInactive() async throws {
        let rig = try Rig()
        _ = try await rig.openOnPicker()
        let sheet = Self.panel(sheetOf: rig.window)
        let stranger = Self.panel()
        #expect(!sheet.allowsToolTipsWhenApplicationIsInactive)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: stranger)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: sheet)
        await Rig.wait(seconds: 10) { sheet.allowsToolTipsWhenApplicationIsInactive }
        #expect(sheet.allowsToolTipsWhenApplicationIsInactive, "the sheet")
        #expect(!stranger.allowsToolTipsWhenApplicationIsInactive, "another window")
    }

    /// Key status that goes to no window, a popover, a sheet or another window has left the window.
    @Test func keyStatusHasLeftTheWindowWhereverElseItIs() {
        let manage = ManageNSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled],
            backing: .buffered, defer: true)
        manage.isReleasedWhenClosed = false
        let other = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled],
            backing: .buffered, defer: true)
        other.isReleasedWhenClosed = false
        for (holder, left) in [
            (nil, true), (manage, false), (Self.panel(), true), (Self.panel(sheetOf: manage), true),
            (other, true),
        ] as [(NSWindow?, Bool)] {
            manage.keyHolder = { holder }
            #expect(EndDateEditEnd.keyLeft(manage) == left, "\(String(describing: holder))")
        }
    }

    /// The field's days sit at noon in its own zone and read back as the same day, every day of
    /// three years in zones far from UTC and zones whose clock change skips midnight.
    @Test func theFieldsDaysSitAtNoon() throws {
        let zones = [
            "America/Los_Angeles", "Pacific/Kiritimati", "Etc/GMT+12", "America/Santiago",
            "Atlantic/Azores", "Asia/Beirut",
        ]
        for name in zones {
            let place = Place(zone: try #require(TimeZone(identifier: name)))
            let calendar = place.calendar
            let days = EndDateDays(timeZone: place.zone)
            #expect(days.calendar.identifier == .gregorian)
            let now = try #require(
                calendar.date(from: DateComponents(year: 2040, month: 6, day: 15, hour: 15)))
            var probe = try #require(
                calendar.date(from: DateComponents(year: 2039, month: 1, day: 1, hour: 12)))
            var counted = 0
            while calendar.component(.year, from: probe) < 2042 {
                let iso = place.iso(probe)
                let noon = try #require(days.noon(iso), "\(name) \(iso)")
                #expect(place.iso(noon) == iso && days.iso(noon) == iso, "\(name) \(iso)")
                #expect(calendar.component(.hour, from: noon) == 12, "\(name) \(iso)")
                probe = try #require(calendar.date(byAdding: .day, value: 1, to: noon))
                counted += 1
            }
            #expect(counted > 1000)
            #expect(days.noon(of: now) == days.noon(place.iso(now)))
        }
        let days = EndDateDays(timeZone: .gmt)
        for bad in [
            "", "2040-6-15", "2040-02-30", "2041-02-29", "2040-13-01", "2040-00-10", "2040-01-00",
            "20400-01-01", "abcd-ef-gh", "2040-06-15 ",
        ] {
            #expect(days.noon(bad) == nil, "\(bad)")
        }
        #expect(days.noon("2040-02-29") != nil)
    }

    @Test func aCloseThatArrivesAfterAReopenStillSavesTheEditAndLeavesTheWindowOpen() async throws {
        let rig = try Rig()
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("12", into: picker)
        rig.window.performClose(nil)
        // Opened again before the close is told.
        rig.made[0].reopened = true
        await rig.waitForCalls(["config set \(Self.label) ends 2040-12-15"])
        #expect(rig.model.isOpen)
    }

    @Test func aCloseWhileACommandRunsSavesTheDateWhenTheCommandEnds() async throws {
        let rig = try Rig()
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("12\t1", into: picker)
        let command = Task { await rig.model.run(.login(label: Self.label)) }
        await Rig.wait(seconds: 15) { rig.model.busy }
        #expect(rig.model.busy)
        rig.window.performClose(nil)
        #expect(await command.value)
        await Rig.wait(seconds: 60) {
            rig.home.calls().count == 2 && !rig.model.busy && rig.model.endDateEdit == nil
        }
        #expect(
            rig.home.calls() == ["login \(Self.label)", "config set \(Self.label) ends 2040-12-01"])
        #expect(rig.model.endDateEdit == nil && !rig.model.isOpen)
    }

    // MARK: Quitting with an end date being typed

    /// What a quit does: the reply it gives, whether it was told to go on, and the calls the tool
    /// had seen when it was.
    struct Quit {
        var reply: NSApplication.TerminateReply
        var ready: @MainActor () -> [String]?
    }

    @MainActor static func quit(_ rig: Rig, limit: Duration = .seconds(10)) -> Quit {
        final class Seen { var calls: [String]? }
        let seen = Seen()
        let reply = QuitSave.reply(model: rig.model, windows: [rig.window], limit: limit) {
            seen.calls = rig.home.calls()
        }
        return Quit(reply: reply, ready: { seen.calls })
    }

    @Test func aQuitWithAWholeDateTypedSavesItOnceAndGoesOnAfterTheSave() async throws {
        let rig = try Rig()
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("12", into: picker)
        let quit = Self.quit(rig)
        #expect(quit.reply == .terminateLater)
        await Rig.wait(seconds: 60) { quit.ready() != nil }
        let command = "config set \(Self.label) ends 2040-12-15"
        #expect(quit.ready() == [command])
        #expect(rig.model.endDateEdit == nil && !rig.model.busy)
        // The edit's own end, which the hand-on queued, saves nothing more.
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.home.calls() == [command])
    }

    @Test func aQuitWithAPartTypedYearOrAPastDateSavesNothingAndGoesOn() async throws {
        for keys in ["\t\t20", "\t\t2025", "\u{7f}\u{7f}"] {
            let rig = try Rig()
            let picker = try await rig.openOnPicker()
            #expect(rig.window.makeFirstResponder(picker))
            rig.press(keys, into: picker)
            let quit = Self.quit(rig)
            if quit.reply == .terminateLater { await Rig.wait(seconds: 60) { quit.ready() != nil } }
            #expect(quit.reply == .terminateNow || quit.ready() == [], "\(keys.unicodeScalars)")
            try await Task.sleep(for: .milliseconds(300))
            #expect(rig.home.calls().isEmpty && rig.model.endDateEdit == nil)
        }
    }

    @Test func aQuitWithNoEditOpenGoesOnAtOnce() async throws {
        let rig = try Rig()
        let picker = try await rig.openOnPicker()
        #expect(Self.quit(rig).reply == .terminateNow)
        #expect(rig.window.makeFirstResponder(picker))
        // Focus in the field with nothing typed is no edit either.
        let quit = Self.quit(rig)
        #expect(quit.reply == .terminateNow && quit.ready() == nil)
        #expect(rig.home.calls().isEmpty)
    }

    @Test func aQuitWhileACommandRunsWaitsForItAndThenSaves() async throws {
        let rig = try Rig()
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("12\t1", into: picker)
        let command = Task { await rig.model.run(.login(label: Self.label)) }
        await Rig.wait(seconds: 15) { rig.model.busy }
        #expect(rig.model.busy)
        let quit = Self.quit(rig)
        #expect(quit.reply == .terminateLater)
        #expect(quit.ready() == nil, "the quit waits for the command")
        await Rig.wait(seconds: 60) { quit.ready() != nil }
        #expect(
            quit.ready() == ["login \(Self.label)", "config set \(Self.label) ends 2040-12-01"])
        #expect(await command.value)
    }

    @Test func aQuitGivesUpWhenTheCommandOutlastsTheLimit() async throws {
        // The limit and the bounds leave room for a machine several times slower.
        let rig = try Rig(loginSeconds: 5)
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("12\t1", into: picker)
        let command = Task { await rig.model.run(.login(label: Self.label)) }
        await Rig.wait(seconds: 15) { rig.model.busy }
        let started = ContinuousClock.now
        let quit = Self.quit(rig, limit: .seconds(1))
        #expect(quit.reply == .terminateLater)
        await Rig.wait(seconds: 60) { quit.ready() != nil }
        #expect(quit.ready() == ["login \(Self.label)"], "the quit went on before the save")
        #expect(rig.model.busy, "the command still ran")
        #expect(ContinuousClock.now - started < .seconds(4))
        #expect(await command.value)
    }

    @Test func aSaveThatFailsDoesNotBlockTheQuit() async throws {
        let rig = try Rig(failing: true)
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("12", into: picker)
        let started = ContinuousClock.now
        let quit = Self.quit(rig)
        #expect(quit.reply == .terminateLater)
        await Rig.wait(seconds: 60) { quit.ready() != nil }
        #expect(ContinuousClock.now - started < .seconds(5), "the quit did not wait out its limit")
        #expect(quit.ready() == ["config set \(Self.label) ends 2040-12-15"])
        #expect(rig.model.bar?.ok == false)
    }

    @Test func theAppAsksTheQuitHookBeforeItQuits() throws {
        let app = try AppSurfaceTests.source("AppModel.swift")
        let hook = try #require(
            AppSurfaceTests.block(after: "func applicationShouldTerminate(_ sender", in: app))
        #expect(hook.contains("QuitSave.reply(model: model.manage"))
        #expect(hook.contains("sender.reply(toApplicationShouldTerminate: true)"))
    }

    /// An edit that ends on an emptied part while a command runs saves nothing once the command
    /// is done, and the field shows the stored date.
    @Test func anEmptiedPartLeftWhileACommandRunsSavesNothingWhenTheCommandEnds() async throws {
        let rig = try Rig()
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("12\t\u{7f}\u{7f}", into: picker)
        let command = Task { await rig.model.run(.login(label: Self.label)) }
        await Rig.wait(seconds: 15) { rig.model.busy }
        #expect(rig.model.busy)
        rig.window.performClose(nil)
        #expect(await command.value)
        await Rig.wait(seconds: 60) { !rig.model.busy && rig.model.endDateEdit == nil }
        // Time for a wrong save to start.
        try await Task.sleep(for: .milliseconds(500))
        #expect(rig.home.calls() == ["login \(Self.label)"])
        #expect(rig.model.endDateEdit == nil)
        await rig.expectShown(Self.start, by: picker)
    }

    // MARK: The field with arrows and no calendar

    /// The panel's content on its own, so a test can press what a click on a row or a choice
    /// presses, in a window of the app's own type that is never ordered in.
    @MainActor final class ViewRig {
        let home: Home
        let model: ManageViewModel
        let view: ManageWindowView
        let window: ManageNSWindow

        init() throws {
            home = try Home(start: ManageCloseSavesDateTests.start, second: true)
            let context = home.context
            model = ManageViewModel(
                context: context, runner: CLIRunner(context: context, candidates: [home.tool]))
            view = ManageWindowView(model: model, copy: { _ in })
            window = ManageNSWindow(contentViewController: NSHostingController(rootView: view))
            window.keyHolder = { nil }
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 720, height: 900))
            window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        }

        func openOnPicker() async throws -> NSDatePicker {
            model.windowOpened()
            model.selection = ManageCloseSavesDateTests.label
            var found: NSDatePicker?
            await Rig.wait(seconds: 30) {
                window.contentView?.layoutSubtreeIfNeeded()
                found = window.contentView.flatMap { Rig.picker(in: $0) }
                return found != nil
            }
            return try #require(found)
        }

        func waitForCalls(_ expected: [String]) async {
            await Rig.wait(seconds: 30) { model.busy || model.bar != nil }
            await Rig.wait(seconds: 60) { !model.busy && home.calls() == expected }
            #expect(home.calls() == expected, "bar: \(model.bar?.text ?? "none")")
        }

        func press(_ keys: String, into picker: NSDatePicker) {
            let keyed = Rig.keyEvents(keys, windowNumber: window.windowNumber)
            for event in keyed { picker.keyDown(with: event) }
        }
    }

    /// Opens no calendar on a click, after a step or when it turns on again, in the panel and in
    /// the Add sheet, and keeps its arrows.
    @Test func theFieldHasArrowsAndOpensNoCalendar() async throws {
        let rig = try Rig()
        let picker = try await rig.openOnPicker()
        #expect(picker.datePickerStyle == .textFieldAndStepper)
        #expect(!picker.presentsCalendarOverlay, "after opening")
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("\u{F700}", into: picker)
        #expect(!picker.presentsCalendarOverlay, "after a step")
        #expect(picker.accessibilityLabel() == "End date")
        let command = Task { await rig.model.run(.login(label: Self.label)) }
        await Rig.wait(seconds: 15) { rig.model.busy }
        await Rig.wait(seconds: 15) {
            rig.window.contentView?.layoutSubtreeIfNeeded()
            return !picker.isEnabled
        }
        #expect(!picker.isEnabled, "turned off while a command runs")
        _ = await command.value
        await Rig.wait(seconds: 15) {
            rig.window.contentView?.layoutSubtreeIfNeeded()
            return picker.isEnabled
        }
        #expect(picker.isEnabled)
        #expect(!picker.presentsCalendarOverlay, "turned off and on")

        var draft = AddDraft(endDate: Place().today())
        draft.end = .on(draft.endDate)
        let sheet = NSHostingController(
            rootView: AddSheetContent(
                draft: .constant(draft), problem: nil, steps: [], busy: false, tokenMode: .run,
                actions: AddSheetActions()))
        let host = NSWindow(contentViewController: sheet)
        host.isReleasedWhenClosed = false
        host.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        var found: NSDatePicker?
        await Rig.wait(seconds: 30) {
            host.contentView?.layoutSubtreeIfNeeded()
            found = host.contentView.flatMap { Rig.picker(in: $0) }
            return found != nil
        }
        let inSheet = try #require(found)
        #expect(!inSheet.presentsCalendarOverlay, "in the Add sheet")
        #expect(inSheet.datePickerStyle == .textFieldAndStepper)
    }

    /// The field has no earliest day, so no step is a picker's raise to a minimum that the view
    /// model would have to tell from a typed day: a day before today is refused by the view model
    /// alone, and today saves.
    @Test func theFieldHasNoEarliestDayAndTheModelRefusesADayBeforeToday() async throws {
        let rig = try Rig()
        let picker = try await rig.openOnPicker()
        #expect(picker.minDate == nil && picker.maxDate == nil, "in the panel")
        let place = Place()
        await Self.clearOfMidnight(place)
        for (name, day, saved) in [
            ("yesterday", place.day(-1), false), ("today", place.today(), true),
        ] {
            let stepped = EndDateDays(timeZone: place.zone).noon(day)
            #expect(rig.window.makeFirstResponder(picker), "\(name)")
            picker.dateValue = stepped ?? Date()
            picker.sendAction(picker.action, to: picker.target)
            #expect(rig.model.endDateEdit == Self.edit(day), "\(name)")
            await rig.model.finishEndDate()
            if saved {
                await rig.waitForCalls(["config set \(Self.label) ends \(day)"], "\(name)")
            } else {
                #expect(rig.home.calls().isEmpty && rig.model.endDateEdit == nil, "\(name)")
            }
        }
        var draft = AddDraft(endDate: place.today())
        draft.end = .on(draft.endDate)
        let sheet = NSHostingController(
            rootView: AddSheetContent(
                draft: .constant(draft), problem: nil, steps: [], busy: false, tokenMode: .run,
                actions: AddSheetActions()))
        let host = NSWindow(contentViewController: sheet)
        host.isReleasedWhenClosed = false
        host.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        var found: NSDatePicker?
        await Rig.wait(seconds: 30) {
            host.contentView?.layoutSubtreeIfNeeded()
            found = host.contentView.flatMap { Rig.picker(in: $0) }
            return found != nil
        }
        let inSheet = try #require(found)
        #expect(inSheet.minDate == nil && inSheet.maxDate == nil, "in the Add sheet")
    }

    /// An arrow clicked with no focus in the field takes the focus, so each way of ending the
    /// edit saves it once, with no help from the window.
    @Test func aStepWithNoFocusIsSavedWhenFocusLeavesTheField() async throws {
        let rig = try Rig()
        let picker = try await rig.openOnPicker()
        #expect(!(rig.window.firstResponder is NSDatePicker))
        picker.dateValue =
            place().calendar.date(
                from: DateComponents(year: 2041, month: 1, day: 5, hour: 12)) ?? Date()
        picker.sendAction(picker.action, to: picker.target)
        #expect(rig.window.firstResponder === picker)
        #expect(rig.model.endDateEdit == Self.edit("2041-01-05"))
        _ = rig.window.makeFirstResponder(rig.made[0].other)
        await rig.waitForCalls(["config set \(Self.label) ends 2041-01-05"])
    }

    func place() -> Place { Place() }

    /// A command that starts while digits are open takes none of them away: the field hands them
    /// on as it is turned off, before it shows the stored date, and the command's end saves them.
    @Test func aCommandThatStartsWhileDigitsAreOpenLosesNoneOfThem() async throws {
        let rig = try Rig()
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("12\t1", into: picker)
        let command = Task { await rig.model.run(.login(label: Self.label)) }
        await Rig.wait(seconds: 15) { rig.model.busy }
        await Rig.wait(seconds: 15) {
            rig.window.contentView?.layoutSubtreeIfNeeded()
            return !(rig.window.firstResponder is NSDatePicker)
        }
        #expect(rig.model.endDateEdit == Self.edit("2040-12-01"))
        #expect(await command.value)
        await Rig.wait(seconds: 60) { rig.home.calls().count == 2 && !rig.model.busy }
        #expect(
            rig.home.calls() == ["login \(Self.label)", "config set \(Self.label) ends 2040-12-01"])
    }

    /// The window draws again while someone types. That must not drop the digits still open.
    @Test func aRedrawBetweenTheDigitsOfAMonthKeepsTheFirstDigit() async throws {
        let rig = try Rig()
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("1", into: picker)
        rig.model.endsDate = "2040-06-20"
        for _ in 0..<5 {
            rig.window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        rig.press("2", into: picker)
        rig.window.performClose(nil)
        await rig.waitForCalls(["config set \(Self.label) ends 2040-12-15"])
    }

    /// A click on a row hands on the open digits before the selection moves, so the date is saved
    /// for the account it was typed for, and the other account gets nothing.
    @Test func aClickOnARowSavesTheOpenDigitsForTheAccountTheyWereTypedFor() async throws {
        let rig = try ViewRig()
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("12\t1", into: picker)
        rig.view.actions.select("pool-b")
        #expect(rig.model.selection == "pool-b")
        await rig.waitForCalls(["config set \(Self.label) ends 2040-12-01"])
    }

    /// A choice made within the picker's second replaces the edit and is not overwritten by the
    /// digits still open.
    @Test func aChoiceMadeWhileDigitsAreOpenIsNotOverwrittenByThem() async throws {
        let rig = try ViewRig()
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("12\t1", into: picker)
        rig.view.actions.changeEnds(.never)
        await rig.waitForCalls(["config set \(Self.label) ends none"])
        try await Task.sleep(for: .milliseconds(1500))
        rig.window.makeFirstResponder(nil)
        await rig.waitForCalls(["config set \(Self.label) ends none"])
        #expect(rig.model.endDateEdit == nil)
    }

    /// A click on On while digits are open keeps the day that was typed, not the day drawn before.
    @Test func aClickOnOnWhileDigitsAreOpenKeepsTheDayThatWasTyped() async throws {
        let rig = try ViewRig()
        let picker = try await rig.openOnPicker()
        #expect(rig.window.makeFirstResponder(picker))
        rig.press("12\t1", into: picker)
        rig.view.actions.changeEnds(.on(Self.start))
        await rig.waitForCalls(["config set \(Self.label) ends 2040-12-01"])
    }

    /// The Add sheet sends the day the field shows: the digits still open are handed on first.
    @Test func theAddSheetHandsOnTheOpenDigitsBeforeItSubmits() throws {
        let window = try AppSurfaceTests.source("Manage/ManageWindow.swift")
        let submit = try #require(AppSurfaceTests.block(after: "submit:", in: window))
        let hand = try #require(submit.range(of: "handOnDate()"))
        let send = try #require(submit.range(of: "model.submitAdd()"))
        #expect(hand.lowerBound < send.lowerBound)
        let select = try #require(AppSurfaceTests.block(after: "select:", in: window))
        let first = try #require(select.range(of: "handOnDate()"))
        let move = try #require(select.range(of: "model.selection = label"))
        #expect(first.lowerBound < move.lowerBound)
    }

    /// The zone the field reads is the Mac's as the window opens, not as the app started, and
    /// the window reads it on each opening only.
    @Test func theFieldReadsTheZoneAsTheWindowOpens() async throws {
        let first = try #require(TimeZone(identifier: "America/New_York"))
        let second = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let opening = LocalTime.$taskZone.withValue(first) { OpeningZone() }
        let content = AnyView(
            EndDateField(iso: .constant(Self.start), enabled: true, changed: { _ in }))
        let window = NSWindow(
            contentViewController: NSHostingController(
                rootView: ZonedContent(content: content, opening: opening)))
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        func shownZone() async -> String? {
            var found: NSDatePicker?
            await Rig.wait(seconds: 30) {
                window.contentView?.layoutSubtreeIfNeeded()
                found = window.contentView.flatMap { Rig.picker(in: $0) }
                return found != nil
            }
            await Rig.wait(seconds: 5) { found?.timeZone?.identifier == opening.zone.identifier }
            return found?.timeZone?.identifier
        }
        #expect(await shownZone() == first.identifier)
        // The zone changes while the window is closed, and the next opening reads it.
        LocalTime.$taskZone.withValue(second) { opening.read() }
        #expect(await shownZone() == second.identifier)
        let live = try AppSurfaceTests.source("Manage/ManageWindow.swift")
        let real = try #require(
            AppSurfaceTests.block(after: "final class LiveManageWindow", in: live))
        let front = try #require(AppSurfaceTests.block(after: "func bringToFront()", in: real))
        let read = try #require(front.range(of: "if !window.isVisible { opening.read() }"))
        let order = try #require(front.range(of: "EndDateEditEnd.front(window)"))
        #expect(read.lowerBound < order.lowerBound)
        #expect(live.contains("ZonedContent(content: content, opening: opening)"))
    }

    @Test func everyRouteHandsOnTheDateShown() throws {
        let window = try AppSurfaceTests.source("Manage/ManageWindow.swift")
        let real = try #require(
            AppSurfaceTests.block(after: "final class LiveManageWindow", in: window))
        #expect(real.contains("window = ManageNSWindow(contentViewController: controller)"))
        #expect(real.contains("closer = ManageWindowCloser(closed: closed)"))
        #expect(real.contains("window.delegate = closer"))
        #expect(!real.contains("windowWillClose"))
        let closer = try #require(
            AppSurfaceTests.block(
                after: "func windowWillClose(_ notification: Notification)", in: window))
        #expect(closer.contains("(notification.object as? NSWindow)?.makeFirstResponder(nil)"))
        // The window stopping being key hands the date on, then saves it, a turn later.
        let resigned = try #require(
            AppSurfaceTests.block(after: "NSWindow.didResignKeyNotification))", in: window))
        let later = try #require(
            AppSurfaceTests.block(after: "DispatchQueue.main.async", in: resigned))
        let left = try #require(later.range(of: "guard EndDateEditEnd.keyLeft(window) else"))
        let handOn = try #require(later.range(of: "EndDateEditEnd.handOn(window)"))
        let save = try #require(later.range(of: "Task { await model.finishEndDate() }"))
        #expect(left.lowerBound < handOn.lowerBound && handOn.lowerBound < save.lowerBound)
        let end = try #require(AppSurfaceTests.block(after: "static func handOn", in: window))
        #expect(
            end.contains(
                "if window.firstResponder is NSDatePicker { window.makeFirstResponder(nil) }"))
        // No judge of the date handed on, and exactly one window delegate and one window type.
        #expect(!window.contains("validateProposedDateValue"))
        #expect(!window.contains("override func makeFirstResponder"))
        #expect(window.components(separatedBy: "NSWindowDelegate").count == 2)
        #expect(!window.contains("= NSWindow("))
        let closed = try #require(AppSurfaceTests.block(after: "private func closed()", in: window))
        let opener = try #require(closed.range(of: "Task { await model.finishEndDate() }"))
        let stale = try #require(closed.range(of: "window.isVisible || window.isMiniaturized"))
        #expect(opener.lowerBound < stale.lowerBound)
        let content = try AppSurfaceTests.source("Manage/ManageContent.swift")
        let field = try #require(
            AppSurfaceTests.block(after: "struct EndDateField: View", in: content))
        // No earliest day, no raised date: every step the picker reports is a day.
        #expect(!field.contains("in: days.minimum"))
        #expect(!field.contains("isRaised"))
        #expect(field.contains("date: days.noon(iso) ?? days.noon(of: Date())"))
        let step = try #require(AppSurfaceTests.block(after: "private func step(", in: field))
        #expect(step.contains("changed(text)"))
    }
}
