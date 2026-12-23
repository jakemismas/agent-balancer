import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// The ? beside a label in Manage accounts and its Add sheet. Hovering shows its sentences as the
/// system's help tag, a click shows them in a popover, and VoiceOver reads the button and the
/// sentences. These tests read the views' values by reflection and lay the popover's text out off
/// screen; none of them shows a popover, a help tag or a window. Where nothing off screen can see
/// a rule, a test reads the source with its comments and string text blanked.
@MainActor
@Suite struct TipMarkTests {
    /// Every value a view value holds, depth first, read by reflection, so a body's parts can be
    /// checked without a window.
    static func parts(of root: Any) -> [Any] {
        var out: [Any] = []
        var seen: Set<ObjectIdentifier> = []
        func walk(_ value: Any, _ depth: Int) {
            guard depth < 64 else { return }
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle == .class {
                guard seen.insert(ObjectIdentifier(value as AnyObject)).inserted else { return }
            }
            // A cast unwraps an optional, so only the value inside one counts.
            if mirror.displayStyle != .optional { out.append(value) }
            for child in mirror.children { walk(child.value, depth + 1) }
        }
        walk(root, 0)
        return out
    }

    static func strings(in value: Any) -> [String] { parts(of: value).compactMap { $0 as? String } }

    /// The text of every ? in a view's body, in the order the view lays them out.
    static func tips(in value: Any) -> [String] {
        parts(of: value).compactMap { ($0 as? TipMark)?.text }
    }

    /// The closures a button in `value` holds that take no argument, as a button stores its
    /// action.
    static func actions(in value: Any) -> [Any] {
        let shapes: Set = [
            "@MainActor () -> ()", "@MainActor @Sendable () -> ()", "@Sendable () -> ()",
            "() -> ()",
        ]
        let buttons = parts(of: value).filter {
            String(describing: type(of: $0)).hasPrefix("Button<")
        }
        return buttons.flatMap(parts(of:)).filter {
            shapes.contains(String(describing: type(of: $0)))
        }
    }

    /// Runs one of those closures, as the button does on a click. SwiftUI keeps the action as a
    /// main actor closure not marked Sendable, a type Swift 6 code cannot name to cast to, so it
    /// is called through the same function shape.
    static func run(_ action: Any) {
        func call<F>(_ function: F) {
            guard MemoryLayout<F>.size == MemoryLayout<@MainActor () -> Void>.size else { return }
            unsafeBitCast(function, to: (@MainActor () -> Void).self)()
        }
        call(action)
    }

    /// The accessibility entries in `value`, each as its key's name with the strings it holds.
    static func accessibility(in value: Any) -> [(key: String, texts: [String])] {
        parts(of: value).compactMap { part in
            let children = Mirror(reflecting: part).children
            guard String(describing: type(of: part)) == "Entry",
                let key = children.first(where: { $0.label == "key" })?.value,
                let held = children.first(where: { $0.label == "value" })?.value
            else { return nil }
            return (String(describing: key), strings(in: held))
        }
    }

    /// The key of the one entry a modifier writes, read from a plain view that uses it, so the
    /// checks below do not depend on SwiftUI's own names.
    static func entryKey(_ view: some View) -> String? {
        let keys = accessibility(in: view).map(\.key)
        return keys.count == 1 ? keys[0] : nil
    }

    /// The strings of each help tag in `value`: the text `.help` keeps beside the view it wraps.
    static func helpTags(in value: Any) -> [[String]] {
        let wrapper = String(describing: type(of: Color.clear.help("a"))).prefix { $0 != "<" }
        return parts(of: value).filter {
            String(describing: type(of: $0)).hasPrefix(wrapper + "<")
        }.map { tag in
            Mirror(reflecting: tag).children.filter { $0.label == "text" }
                .flatMap { strings(in: $0.value) }
        }
    }

    /// The keys of the label, hint and value entries, or nil when this system's SwiftUI keeps a
    /// help tag or those entries in a shape the readers above cannot follow, as macOS 26 does.
    /// It is read off a plain button with the tip button's chain of modifiers.
    static func readableKeys() -> (label: String, hint: String, value: String)? {
        guard let label = entryKey(Color.clear.accessibilityLabel("b")),
            let hint = entryKey(Color.clear.accessibilityHint("b")),
            let value = entryKey(Color.clear.accessibilityValue("b")),
            Set([label, hint, value]).count == 3
        else { return nil }
        let probe = Button {
        } label: {
            Text("x")
        }
        .buttonStyle(.plain).focusEffectDisabled(false)
        .help("h").accessibilityLabel("l").accessibilityHint("t")
        let entries = accessibility(in: probe)
        guard helpTags(in: probe) == [["h"]],
            entries.filter({ $0.key == label }).map(\.texts) == [["l"]],
            entries.filter({ $0.key == hint }).map(\.texts) == [["t"]],
            !entries.contains(where: { $0.key == value })
        else { return nil }
        return (label, hint, value)
    }

    /// The text inside the parentheses of each call that `head`, which ends at the opening
    /// parenthesis, matches in `source`. Calls are found in the code, so one in a comment or a
    /// string does not count, and their arguments are read from the source, string text included.
    static func arguments(_ head: String, in source: String) -> [String] {
        let code = NoScreenTests.code(source)
        let (blanked, text) = (Array(code), Array(source))
        guard blanked.count == text.count, let regex = try? NSRegularExpression(pattern: head)
        else { return [] }
        return regex.matches(in: code, range: NSRange(code.startIndex..., in: code)).compactMap {
            match in
            guard let found = Range(match.range, in: code) else { return nil }
            let start = code.distance(from: code.startIndex, to: found.upperBound)
            var (end, depth) = (start, 1)
            while end < blanked.count {
                if blanked[end] == "(" { depth += 1 }
                if blanked[end] == ")" { depth -= 1 }
                if depth == 0 { break }
                end += 1
            }
            guard depth == 0 else { return nil }
            return String(text[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Each change `value` makes to a true-or-false environment setting, with its key path.
    static func switches(in value: Any) -> [(key: AnyKeyPath, change: (inout Bool) -> Void)] {
        parts(of: value).compactMap { part in
            let children = Mirror(reflecting: part).children
            guard
                let key = children.first(where: { $0.label == "keyPath" })?.value as? AnyKeyPath,
                let change = children.first(where: { $0.label == "transform" })?.value
                    as? (inout Bool) -> Void
            else { return nil }
            return (key, change)
        }
    }

    /// The first capture group of each match of `pattern` in `text`.
    static func captures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
        else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            match in
            guard match.numberOfRanges > 1, let found = Range(match.range(at: 1), in: text) else {
                return nil
            }
            return String(text[found])
        }
    }

    /// How many times `pattern` matches in `text`, or -1 when the pattern does not compile.
    static func count(_ pattern: String, in text: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
        else { return -1 }
        return regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    @MainActor final class Flag {
        var value = false
        var sets: [Bool] = []
    }

    static let sample = ManageTips.tokenFile

    // MARK: The mark

    @Test func theMarkIsAButtonThatOpensAPopover() {
        let mark = String(describing: TipMark.Body.self)
        #expect(mark.contains("TipButton"), "\(mark)")
        #expect(mark.contains("Popover") && mark.contains("TipPopover"), "\(mark)")
        let button = String(describing: TipButton.Body.self)
        #expect(button.contains("Button<"), "\(button)")
    }

    final class IdleWindow: NSWindow {
        var key = false
        override var isKeyWindow: Bool { key }
    }

    /// A window that is never key, as one is while another app is in front, around `view` laid out
    /// at `size`. Nothing is ordered in.
    static func idleWindow<V: View>(
        around view: V, size: CGSize, key: Bool = false
    ) -> (window: NSWindow, host: NSHostingView<V>) {
        let host = NSHostingView(rootView: view)
        let window = IdleWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.key = key
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return (window, host)
    }

    /// The view that takes a click at `point`, in the host's own coordinates.
    static func hit(_ host: NSView, at point: NSPoint) -> NSView? {
        host.hitTest(host.convert(point, to: host.superview))
    }

    /// A mouse-down event for a click at `point` of `window`, as the window hands it out.
    static func click(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) -> NSEvent
    {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: 1)!
    }

    /// With another app in front, the first click on the mark is the one that opens it: the view
    /// under the click takes the first mouse and acts when the click is released over it. Any
    /// other part of the window keeps what it did, and a key window's click goes to the button.
    @Test func theMarkTakesTheFirstClickWhileTheWindowIsNotKey() throws {
        let flag = Flag()
        let shown = Binding(get: { flag.value }, set: { flag.value = $0 })
        let rig = Self.idleWindow(
            around: HStack { TipButton(text: Self.sample, palette: .light, shown: shown) }
                .frame(width: 200, height: 100),
            size: CGSize(width: 200, height: 100))
        defer { rig.window.close() }
        let centre = NSPoint(x: 100, y: 50)
        let target = try #require(Self.hit(rig.host, at: centre) as? FirstClickView)
        #expect(
            target.acceptsFirstMouse(for: Self.click(.leftMouseDown, at: centre, in: rig.window)))
        target.mouseDown(with: Self.click(.leftMouseDown, at: centre, in: rig.window))
        #expect(flag.value == false)
        target.mouseUp(with: Self.click(.leftMouseUp, at: centre, in: rig.window))
        #expect(flag.value == true)
        // A release away from the mark acts on nothing.
        flag.value = false
        target.mouseUp(with: Self.click(.leftMouseUp, at: NSPoint(x: 5, y: 5), in: rig.window))
        #expect(flag.value == false)
        // The rest of the window does not take the first click.
        let corner = NSPoint(x: 5, y: 5)
        #expect(Self.hit(rig.host, at: corner) is FirstClickView == false)
        #expect(
            rig.host.acceptsFirstMouse(for: Self.click(.leftMouseDown, at: corner, in: rig.window))
                == false)
        // A key window's click goes to the button, which toggles as before.
        rig.window.close()
        let key = Self.idleWindow(
            around: HStack { TipButton(text: Self.sample, palette: .light, shown: shown) }
                .frame(width: 200, height: 100),
            size: CGSize(width: 200, height: 100), key: true)
        defer { key.window.close() }
        #expect(Self.hit(key.host, at: centre) is FirstClickView == false)
    }

    @Test func aClickOpensThePopoverAndASecondClickClosesIt() throws {
        let flag = Flag()
        let shown = Binding(
            get: { flag.value },
            set: {
                flag.value = $0
                flag.sets.append($0)
            })
        let button = TipButton(text: Self.sample, palette: .light, shown: shown)
        let actions = Self.actions(in: button.body)
        #expect(actions.count == 1)
        let click = try #require(actions.first)
        Self.run(click)
        #expect(flag.sets == [true])
        Self.run(click)
        #expect(flag.sets == [true, false])
    }

    /// The binding a click toggles and the binding the popover shows from are one state of the
    /// mark's, so the click opens the popover. Off screen the state is never installed, so both
    /// bindings read as constants and a value check cannot tell them apart; this reads the code.
    @Test func theButtonAndThePopoverShareTheMarksOneState() throws {
        let meter = NoScreenTests.code(try AppSurfaceTests.source("Meter.swift"))
        let mark = try #require(AppSurfaceTests.block(after: "struct TipMark: View", in: meter))
        #expect(Self.count(#"\bTipButton\s*\("#, in: mark) == 1, "\(mark)")
        #expect(Self.count(#"\.popover\s*\("#, in: mark) == 1, "\(mark)")
        let button = Self.captures(#"\bTipButton\s*\([^()]*\bshown:\s*\$(\w+)\s*\)"#, in: mark)
        let popover = Self.captures(#"\.popover\s*\(\s*isPresented:\s*\$(\w+)\s*\)"#, in: mark)
        #expect(button.count == 1 && button == popover, "\(mark)")
        // That state is the mark's own, and the popover starts closed.
        let state = try #require(button.first)
        let declared = #"@State\s+(?:private\s+)?var\s+"# + state + #"\s*=\s*false\b"#
        #expect(Self.count(declared, in: mark) == 1, "\(mark)")
        // The popover shows the mark's own sentences.
        #expect(
            Self.captures(#"\{\s*TipPopover\s*\(\s*text:\s*(\w+)\s*\)\s*\}"#, in: mark) == ["text"],
            "\(mark)")
    }

    /// The help tag holds the sentences once, and VoiceOver gets the name "More info" and the
    /// sentences as its one hint, never as the button's value. The button's code proves it on
    /// every system. The built button is checked too on macOS 27 and later, and on an earlier
    /// system whose SwiftUI keeps those values in a shape a test can read.
    @Test func theHelpTagAndVoiceOverCarryTheSentences() throws {
        let meter = try AppSurfaceTests.source("Meter.swift")
        let button = try #require(AppSurfaceTests.block(after: "struct TipButton: View", in: meter))
        let body = try #require(AppSurfaceTests.block(after: "var body: some View", in: button))
        let code = NoScreenTests.code(body)
        try #require(code.count == body.count, "\(body)")
        #expect(Self.arguments(#"(?<![\w.])Text\s*\("#, in: body) == [#""?""#], "\(body)")
        #expect(Self.arguments(#"\.help\s*\("#, in: body) == ["text"], "\(body)")
        #expect(Self.arguments(#"\.accessibilityLabel\s*\("#, in: body) == [#""More info""#])
        #expect(Self.arguments(#"\.accessibilityHint\s*\("#, in: body) == ["text"], "\(body)")
        #expect(Self.count(#"\.accessibility(Value)?\s*\("#, in: code) == 0, "\(body)")
        // Each one is on the button itself, after its label.
        let label = try #require(AppSurfaceTests.block(after: "label:", in: code))
        let chain = String(code[try #require(code.range(of: label)).upperBound...])
        for call in [#"\.help\s*\("#, #"\.accessibilityLabel\s*\("#, #"\.accessibilityHint\s*\("#] {
            #expect(Self.count(call, in: chain) == 1, "\(call) in \(chain)")
        }
        let keys: (label: String, hint: String, value: String)
        if #available(macOS 27, *) {
            keys = try #require(Self.readableKeys(), "SwiftUI's stored values no longer read back")
        } else {
            // macOS 26 keeps them where no reader can follow, so below 27 they may be skipped.
            guard let readable = Self.readableKeys() else { return }
            keys = readable
        }
        for palette in [Palette.light, Palette.dark] {
            for text in ManageTips.all() {
                let built = TipButton(text: text, palette: palette, shown: .constant(false)).body
                #expect(Self.helpTags(in: built) == [[text]], "\(text)")
                let entries = Self.accessibility(in: built)
                #expect(entries.filter { $0.key == keys.label }.map(\.texts) == [["More info"]])
                #expect(
                    entries.filter { $0.key == keys.hint }.map(\.texts) == [[text]], "\(entries)")
                #expect(!entries.contains { $0.key == keys.value }, "\(entries)")
            }
        }
    }

    /// With keyboard navigation on, the focus ring draws around the circle: nothing in the
    /// button turns the focus effect off.
    @Test func nothingInTheButtonTurnsItsFocusRingOff() throws {
        // The setting `.focusEffectDisabled` writes, found on a view that turns it off.
        let off = try #require(Self.switches(in: Color.clear.focusEffectDisabled(true)).first)
        var reference = true
        off.change(&reference)
        #expect(!reference)
        let body = TipButton(text: Self.sample, palette: .light, shown: .constant(false)).body
        for found in Self.switches(in: body) where found.key == off.key {
            var on = true
            found.change(&on)
            #expect(on)
        }
    }

    @Test func theWholeCircleTakesTheClickTheHoverAndTheFocusRing() {
        let button = String(describing: TipButton.Body.self)
        #expect(button.contains("_ContentShapeModifier<Circle>"), "\(button)")
        #expect(button.contains("_ContentShapeKindModifier<Circle>"), "\(button)")
        #expect(button.contains("PlainButtonStyle"), "\(button)")
    }

    /// The button draws exactly the mark the window drew before, in light and dark.
    @Test func theMarkDrawsAsBefore() throws {
        for mode in DangerButtonInkTests.modes {
            let palette = mode == "dark" ? Palette.dark : Palette.light
            let before = Text("?").font(.ui(9, .bold)).foregroundStyle(palette.text1)
                .frame(width: 14, height: 14)
                .overlay(Circle().stroke(palette.text1, lineWidth: 1))
            let old = try DangerButtonInkTests.drawn(before.padding(4), mode)
            let new = try DangerButtonInkTests.drawn(
                TipMark(text: Self.sample, palette: palette).padding(4), mode)
            #expect(old.width == new.width && old.height == new.height, "\(mode)")
            var worst = 0.0
            for y in 0..<min(old.height, new.height) {
                for x in 0..<min(old.width, new.width) {
                    let (a, b) = (old.color(x, y), new.color(x, y))
                    worst = max(
                        worst, abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b), abs(a.a - b.a))
                }
            }
            #expect(worst <= 1.0 / 255, "\(mode): differs by \(worst)")
        }
    }

    // MARK: The popover

    /// The size `view` takes when nothing limits it.
    static func fitted<V: View>(_ view: V) -> NSSize { NSHostingView(rootView: view).fittingSize }

    /// Every tip, and a short and a long one, shows whole in the same narrow column: never wider,
    /// and at least as many lines as its text needs at that width.
    @Test func thePopoverShowsTheWholeTextOfEveryTipInANarrowColumn() {
        // A 240-point column inside 12 points of padding.
        let (column, pad): (CGFloat, CGFloat) = (240, 12)
        #expect(TipPopover.width == column && TipPopover.padding == pad)
        let line = Self.fitted(TipPopover(text: "Short.")).height - 2 * pad
        #expect(line > 8 && line < 30)
        let long = String(repeating: "A sentence that keeps going. ", count: 6)
        for text in ManageTips.all() + ["Short.", long] {
            let size = Self.fitted(TipPopover(text: text))
            #expect(size.width == column + 2 * pad, "\(text): \(size)")
            let oneLine = Self.fitted(Text(text).font(.ui(12)).fixedSize()).width
            let needed = (oneLine / column).rounded(.up)
            let lines = ((size.height - 2 * pad) / line).rounded()
            #expect(lines >= needed && lines <= needed + 1, "\(text): \(lines) lines for \(needed)")
            #expect(Self.strings(in: TipPopover(text: text).body).contains(text))
        }
        #expect(Self.fitted(TipPopover(text: long)).height > 3 * line)
    }

    /// Offered less room than it needs, the popover keeps its column and every line of its text,
    /// so no sentence is cut short.
    @Test func offeredLessRoomThePopoverKeepsItsColumnAndEveryLine() {
        let long = String(repeating: "A sentence that keeps going. ", count: 6)
        for text in ManageTips.all() + [long] {
            let squeezed = NSHostingController(rootView: TipPopover(text: text))
                .sizeThatFits(in: NSSize(width: 50, height: 1))
            #expect(squeezed == Self.fitted(TipPopover(text: text)), "\(text): \(squeezed)")
        }
    }

    // MARK: Every ? in Manage

    static let now = ISO8601DateFormatter().date(from: "2026-11-09T21:13:00Z")!

    static let accountsJson = """
        { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
          "accounts": [
            { "label": "main", "email": "main@example.com", "role": "main", "kind": "login",
              "fullLogin": true, "planTier": "max_20x", "state": "ok", "weekly": null },
            { "label": "tok-ok", "email": "tok-ok@example.com", "role": "pool", "kind": "token",
              "state": "ok", "loginExpiresAt": "2027-10-27T10:00:00Z", "loginExpiresSource": "estimate" },
            { "label": "tok-date", "role": "pool", "kind": "token", "state": "ok",
              "endsAt": "2026-11-16" },
            { "label": "tok-out", "email": "tok-out@example.com", "role": "pool", "kind": "token",
              "state": "error", "endingSoon": true,
              "error": { "code": "token_missing", "text": "No token." } },
            { "label": "fol-ok", "email": "fol-ok@example.com", "role": "pool", "kind": "folder",
              "fullLogin": true, "configDir": "~/.agent-balancer/accounts/fol-ok/.claude",
              "linked": true, "state": "ok", "planTier": "max_20x" },
            { "label": "fol-out", "email": "fol-out@example.com", "role": "pool", "kind": "folder",
              "fullLogin": true, "configDir": "~/.agent-balancer/accounts/fol-out/.claude",
              "linked": true, "state": "error",
              "error": { "code": "login_rejected", "text": "Logged out." } },
            { "label": "fol-unlinked", "email": "fol-unlinked@example.com", "role": "pool",
              "kind": "folder", "fullLogin": true, "configDir": "~/x/.claude", "linked": false,
              "state": "error", "error": { "code": "login_rejected", "text": "Logged out." } },
            { "label": "fol-main", "email": "fol-main@example.com", "role": "main",
              "kind": "folder", "fullLogin": true, "configDir": "~/y/.claude", "linked": true,
              "state": "ok" }
          ] }
        """

    static func accounts() throws -> [AccountSnapshot] {
        guard case .loaded(let status) = StatusSnapshot.parse(Data(accountsJson.utf8)) else {
            return try #require(nil as [AccountSnapshot]?)
        }
        return status.accounts
    }

    /// The tips a panel holds, in the order the window lays out their rows.
    static func expectedTips(_ panel: ManagePanel) -> [String] {
        var tips = [panel.emailTip, panel.signInTip].compactMap { $0 }
        if panel.kind == .token, let tip = panel.tokenTip { tips.append(tip) }
        if panel.kind == .folder, let tip = panel.sharedTip { tips.append(tip) }
        if panel.kind != .login { tips += [panel.endingSoonTip, panel.endsOnTip] }
        return tips
    }

    /// For every kind, state and sign-in mode, each tip the panel holds has its own ? with that
    /// text, in place, and no ? stands without one.
    @Test func everyQuestionMarkInThePanelCarriesItsOwnTip() throws {
        let all = try Self.accounts()
        #expect(all.count == 8)
        var marks = 0
        for account in all {
            for mode in [SignInMode.run, .showCommand] {
                for canAct in [true, false] {
                    let panel = ManageBuilder.panel(
                        account, settings: ManageSettings(tokenSignIn: mode), now: Self.now,
                        checked: nil, canAct: canAct, folderPath: "~/x/.claude")
                    let view = ManagePanelView(
                        panel: panel, endsDate: .constant("2026-12-01"), actions: ManageActions(),
                        removeEnabled: canAct)
                    let shown = Self.tips(in: view.body)
                    let name = "\(account.label) \(mode) \(canAct)"
                    #expect(shown == Self.expectedTips(panel), "\(name): \(shown)")
                    #expect(shown.allSatisfy { !$0.isEmpty }, "\(name)")
                    marks += shown.count
                }
            }
        }
        #expect(marks > 0)
    }

    /// The rows that carry a ?: the email, "Signed in", "Expires", "Soon, date unknown", "On" and
    /// "Linked", each with its own tip.
    @Test func theNamedLinesCarryTheirTips() throws {
        let all = try Self.accounts()
        func shown(_ label: String, _ mode: SignInMode) throws -> [String] {
            let account = try #require(all.first { $0.label == label })
            let panel = ManageBuilder.panel(
                account, settings: ManageSettings(tokenSignIn: mode), now: Self.now, checked: nil)
            return Self.tips(
                in: ManagePanelView(
                    panel: panel, endsDate: .constant("2026-12-01"), actions: ManageActions(),
                    removeEnabled: true
                ).body)
        }
        let ends = [ManageTips.endingSoon, ManageTips.endsOn]
        for mode in [SignInMode.run, .showCommand] {
            #expect(
                try shown("tok-ok", mode)
                    == [
                        ManageTips.tokenEmail,
                        ManageTips.tokenSignIn(mode: mode, email: "tok-ok@example.com"),
                        ManageTips.tokenFile,
                    ] + ends)
            #expect(
                try shown("tok-date", mode)
                    == [ManageTips.tokenSignIn(mode: mode, email: nil), ManageTips.tokenFile] + ends
            )
        }
        #expect(
            try shown("fol-unlinked", .run)
                == [
                    ManageTips.folderSignIn(email: "fol-unlinked@example.com"),
                    ManageTips.sharedSettings(repair: false),
                ] + ends)
        #expect(try shown("fol-ok", .run) == [ManageTips.sharedLinked] + ends)
        #expect(try shown("main", .run).isEmpty)
    }

    @Test func everyQuestionMarkInTheSheetsCarriesItsOwnTip() {
        for kind in [Kind.token, Kind.folder] {
            for mode in [SignInMode.run, .showCommand] {
                var draft = AddDraft()
                draft.kind = kind
                let sheet = AddSheetContent(
                    draft: .constant(draft), problem: nil, steps: [], busy: false,
                    tokenMode: mode, actions: AddSheetActions())
                var expected = [ManageTips.addFolder]
                if kind == Kind.token {
                    expected.append(
                        mode == .run ? ManageTips.addTokenRun : ManageTips.addTokenCommand)
                }
                #expect(Self.tips(in: sheet.body) == expected, "\(kind) \(mode)")
            }
        }
        let remove = RemoveSheetContent(
            draft: .constant(RemoveDraft(label: "work", text: "Removes the account.")),
            canConfirm: true, actions: RemoveSheetActions())
        #expect(Self.tips(in: remove.body).isEmpty)
    }

    // MARK: The window

    /// Activation is a request the system may turn down, so the window shows its help tags
    /// whether or not the app became active. The flag is set before the window is first shown.
    /// No test may build the app's window (ManageOpenTests), so this reads its code, where a
    /// line that is commented out does not count.
    @Test func theManageWindowShowsHelpTagsWhileTheAppIsInactive() throws {
        let window = NoScreenTests.code(try AppSurfaceTests.source("Manage/ManageWindow.swift"))
        let real = try #require(
            AppSurfaceTests.block(after: "final class LiveManageWindow", in: window))
        let setUp = try #require(AppSurfaceTests.block(after: "init(content: AnyView", in: real))
        let set = #"^\s*window\.allowsToolTipsWhenApplicationIsInactive\s*=\s*true\s*$"#
        #expect(Self.count(set, in: setUp) == 1, "\(setUp)")
        // Nothing in the file turns it off later.
        let unset = #"\ballowsToolTipsWhenApplicationIsInactive\s*=\s*false\b"#
        #expect(Self.count(unset, in: window) == 0)
    }

    enum Step: CaseIterable { case open, close, minimize, staleClose }

    /// Every sequence of up to three opens, closes and minimizes: each open activates the app and
    /// then fronts the window, and nothing else ever activates it.
    @Test func onlyAnOpenActivatesTheAppAndEachOpenActivatesThenFronts() throws {
        var sequences: [[Step]] = [[]]
        var longest: [[Step]] = [[]]
        for _ in 0..<3 {
            longest = longest.flatMap { steps in Step.allCases.map { steps + [$0] } }
            sequences += longest
        }
        #expect(sequences.count == 1 + 4 + 16 + 64)
        for steps in sequences {
            let rig = try ManageOpenTests.Rig()
            var opens = 0
            for step in steps {
                let before = rig.log.count
                switch step {
                case .open:
                    rig.opener.present()
                    opens += 1
                    #expect(Array(rig.log.suffix(2)) == ["activate", "front"], "\(steps)")
                case .close:
                    rig.made.first?.visible = false
                    rig.closed?()
                case .minimize:
                    rig.made.first?.visible = false
                    rig.made.first?.minimized = true
                case .staleClose:
                    rig.closed?()
                }
                if step != .open {
                    #expect(!rig.log[before...].contains("activate"), "\(steps)")
                }
            }
            #expect(rig.log.filter { $0 == "activate" }.count == opens, "\(steps)")
        }
    }
}
