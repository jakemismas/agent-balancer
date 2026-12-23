import AppKit
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// How a refresh's changes move: the style each change takes, the owner's lengths, and Reduce
/// Motion's cross-fade with no blur or movement. Hosted in windows that are never ordered in, a
/// changed bar slides, or with Reduce Motion cross-fades in place, a value rolls, a row sharpens
/// from a blur, and nothing unchanged or off screen moves.
@MainActor
@Suite(.serialized) struct ChangeMotionTests {
    // MARK: The rule and the lengths

    /// Every case of the three inputs, with the style it takes.
    static let styles: [(changed: Bool, reduce: Bool, shown: Bool, style: ChangeStyle)] = [
        (false, false, false, .still), (false, false, true, .still),
        (false, true, false, .still), (false, true, true, .still),
        (true, false, false, .still), (true, true, false, .still),
        (true, false, true, .reveal), (true, true, true, .crossFade),
    ]

    @Test func eachOfTheEightCasesTakesItsStyle() {
        #expect(Self.styles.count == 8)
        #expect(Set(Self.styles.map { "\($0.changed) \($0.reduce) \($0.shown)" }).count == 8)
        for c in Self.styles {
            let style = ChangeMotion.style(
                changed: c.changed, reduceMotion: c.reduce, shown: c.shown)
            #expect(style == c.style, "changed \(c.changed), reduce \(c.reduce), shown \(c.shown)")
        }
        #expect(Set(Self.styles.map(\.style)) == Set(ChangeStyle.allCases))
    }

    @Test func theLengthsAreTheOwnersAndEachIsBrief() {
        #expect(ChangeMotion.barSeconds == 0.6)
        #expect(ChangeMotion.numberSeconds == 0.5)
        #expect(ChangeMotion.revealSeconds == 0.55)
        #expect(ChangeMotion.crossFadeSeconds == 0.25)
        let lengths = [
            ChangeMotion.barSeconds, ChangeMotion.numberSeconds, ChangeMotion.revealSeconds,
            ChangeMotion.crossFadeSeconds,
        ]
        for length in lengths { #expect(length > 0 && length <= 1, "\(length)") }
        #expect(ChangeMotion.crossFadeSeconds < lengths.dropLast().min() ?? 0)
        #expect(ChangeMotion.revealBlur == 6)
        #expect(ChangeMotion.revealOpacity == 0.6)
        #expect(ChangeMotion.bar == .smooth(duration: 0.6))
        #expect(ChangeMotion.number == .smooth(duration: 0.5))
        #expect(ChangeMotion.crossFade == .easeInOut(duration: 0.25))
        #expect(ChangeMotion.valueAnimation(.reveal) == ChangeMotion.number)
        #expect(ChangeMotion.valueAnimation(.crossFade) == ChangeMotion.crossFade)
        #expect(ChangeMotion.valueAnimation(.still) == nil)
    }

    static func timeline(reduceMotion: Bool) -> KeyframeTimeline<RevealLook> {
        KeyframeTimeline(initialValue: RevealLook.sharp) {
            ChangeMotion.revealKeyframes(reduceMotion: reduceMotion)
        }
    }

    @Test func aRevealJumpsToABlurAndEasesBackToSharpOverItsLength() {
        let timeline = Self.timeline(reduceMotion: false)
        #expect(abs(timeline.duration - 0.55) < 1e-9, "\(timeline.duration)")
        #expect(timeline.value(time: 0) == RevealLook(blur: 6, opacity: 0.6))
        for end in [0.55, 0.6, 2.0] {
            let look = timeline.value(time: end)
            #expect(abs(look.blur) < 1e-9 && abs(look.opacity - 1) < 1e-9, "\(end): \(look)")
        }
        var before = timeline.value(time: 0)
        for step in 1...130 {
            let look = timeline.value(time: Double(step) * 0.005)
            #expect(look.blur <= before.blur + 1e-9 && look.blur >= -1e-9, "\(step): \(look)")
            #expect(look.opacity >= before.opacity - 1e-9 && look.opacity <= 1 + 1e-9)
            before = look
        }
        // It eases out: more of the blur and the fade go in the first half than in the second.
        let half = timeline.value(time: 0.55 / 2)
        #expect(half.blur < 3 && half.opacity > 0.8, "\(half)")
    }

    @Test func reduceMotionNeverBlursMovesOrRolls() {
        for c in Self.styles where c.reduce {
            #expect(c.style != .reveal)
            let style = ChangeMotion.style(changed: c.changed, reduceMotion: true, shown: c.shown)
            #expect(style != .reveal, "changed \(c.changed), shown \(c.shown)")
        }
        #expect(ChangeMotion.revealStart(reduceMotion: true) == .sharp)
        let timeline = Self.timeline(reduceMotion: true)
        for step in 0...160 {
            #expect(timeline.value(time: Double(step) * 0.005) == .sharp, "\(step)")
        }
        for value in [nil, 0, 0.41, 1] as [Double?] {
            #expect(ChangeMotion.valueTransition(.crossFade, value: value) == .opacity)
        }
    }

    @Test func aValueRollsOnlyInTheRevealAndCountsTowardTheNumberItShows() {
        #expect(ChangeMotion.valueTransition(.reveal, value: 0.41) == .numericText(value: 0.41))
        #expect(ChangeMotion.valueTransition(.reveal, value: nil) == .numericText())
        #expect(ChangeMotion.valueTransition(.reveal, value: 0.41) != .opacity)
        #expect(ChangeMotion.valueTransition(.still, value: 0.41) == .opacity)
        #expect(ChangeMotion.rollValue(.estimate(free: 0.41, possible: 0.59)) == 0.59)
        let percents = stride(from: 0.0, through: 100, by: 0.5).map { $0 / 100 }
        for (a, b) in zip(percents, percents.dropFirst()) {
            #expect(ChangeMotion.rollValue(.solid(a)) < ChangeMotion.rollValue(.solid(b)))
        }
    }

    // MARK: Sources

    /// The bar and the two modifiers read their motion from the one rule and the system's Reduce
    /// Motion setting; the bar never swaps its element by identity, and nothing new is spoken.
    @Test func theMotionComesFromTheRuleAndTheSettingAndSaysNothingNew() throws {
        let meter = try AppSurfaceTests.source("Meter.swift")
        let motion = try AppSurfaceTests.source("ChangeMotion.swift")
        let bar = try #require(AppSurfaceTests.block(after: "struct MeterBar: View", in: meter))
        #expect(bar.contains("@Environment(\\.accessibilityReduceMotion) private var reduceMotion"))
        #expect(bar.contains("@Environment(\\.menuIsShown) private var menuIsShown"))
        #expect(bar.contains("ChangeMotion.style("))
        #expect(bar.contains("shown: menuIsShown())"))
        #expect(bar.contains("withAnimation(ChangeMotion.bar) { layers[front] = new }"))
        #expect(bar.contains("withAnimation(ChangeMotion.crossFade) { front = back }"))
        #expect(bar.contains(".transition(.opacity)"))
        #expect(bar.contains(".accessibilityElement(children: .ignore)"))
        let reveal = try #require(
            AppSurfaceTests.block(after: "struct ChangeReveal: ViewModifier", in: motion))
        #expect(reveal.contains("@Environment(\\.accessibilityReduceMotion)"))
        #expect(
            reveal.contains("keyframeAnimator(initialValue: RevealLook.sharp, trigger: trigger)"))
        #expect(reveal.contains("ChangeMotion.revealKeyframes(reduceMotion: reduceMotion)"))
        let roll = try #require(
            AppSurfaceTests.block(after: "struct ValueRoll: ViewModifier", in: motion))
        #expect(roll.contains("@Environment(\\.accessibilityReduceMotion)"))
        #expect(roll.contains("shown: menuIsShown())"))
        #expect(
            roll.contains(".contentTransition(ChangeMotion.valueTransition(style, value: value))"))
        #expect(
            roll.contains(
                ".animation(ChangeMotion.valueAnimation(style), value: key ?? AnyHashable(text))"))
        for (name, text) in [("Meter.swift", meter), ("ChangeMotion.swift", motion)] {
            let code = NoScreenTests.code(text)
            for word in [".id(", "Announcement", "announce", "UserDefaults", "AppStorage"] {
                #expect(!code.contains(word), "\(name) holds \(word)")
            }
        }
    }

    /// The package builds for macOS 14 and these files hold no availability check, so every
    /// animation call they make (numeric text, keyframes, blur, the completion-free animations)
    /// exists on macOS 14; a newer call would not compile.
    @Test func everyAnimationCallIsOneMacOS14Has() throws {
        let package = try String(
            contentsOf: Support.root.appendingPathComponent("Package.swift"), encoding: .utf8)
        #expect(package.contains("platforms: [.macOS(.v14)]"))
        for name in ["Meter.swift", "ChangeMotion.swift"] {
            let text = try AppSurfaceTests.source(name)
            #expect(!text.contains("#available") && !text.contains("@available"), "\(name)")
        }
    }

    // MARK: Hosted

    /// A view hosted in a window that is never ordered in, drawn into a bitmap on request. Reduce
    /// Motion is set either way, so the Mac's own setting never decides a test.
    @MainActor final class Stage {
        let host: NSHostingView<AnyView>
        let window: NSWindow
        /// Pixels per point of each picture; nil draws at the window's backing scale.
        let scale: CGFloat?

        init(_ view: some View, reduce: Bool = false, dark: Bool = false, scale: CGFloat? = nil) {
            self.scale = scale
            let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host = NSHostingView(
                rootView: AnyView(
                    view.environment(\.colorScheme, dark ? .dark : .light)
                        .environment(\._accessibilityReduceMotion, reduce)))
            host.appearance = appearance
            let size = host.fittingSize
            window = NSWindow(
                contentRect: NSRect(x: -4000, y: -4000, width: size.width, height: size.height),
                styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = appearance
            window.contentView = host
            host.layoutSubtreeIfNeeded()
        }

        func picture() throws -> PNGPixels {
            host.layoutSubtreeIfNeeded()
            let rep = try #require(bitmap())
            host.cacheDisplay(in: host.bounds, to: rep)
            return try PNGPixels(try #require(rep.cgImage))
        }

        /// An empty bitmap of the host at the stage's scale, or at the window's without one.
        func bitmap() -> NSBitmapImageRep? {
            let bounds = host.bounds
            guard let scale else { return host.bitmapImageRepForCachingDisplay(in: bounds) }
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int((bounds.width * scale).rounded()),
                pixelsHigh: Int((bounds.height * scale).rounded()), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
            )?.retagging(with: .sRGB)
            // The bitmap's size in points against its pixels sets the scale it is drawn at.
            rep?.size = bounds.size
            return rep
        }

        /// Pictures taken every few milliseconds for `seconds`, each with its time.
        func film(_ seconds: Double) async throws -> [(at: Double, picture: PNGPixels)] {
            let start = Date()
            var frames: [(at: Double, picture: PNGPixels)] = []
            while Date().timeIntervalSince(start) < seconds {
                frames.append((Date().timeIntervalSince(start), try picture()))
                try? await Task.sleep(for: .milliseconds(6))
            }
            return frames
        }

        /// Waits until the view is at rest: two pictures 40 ms apart match, up to the main
        /// actor's ceiling, so no check depends on how soon the main thread runs an animation.
        func settle() async {
            try? await Task.sleep(for: .milliseconds(60))
            // A stage that can no longer draw, or a test that ended, stops the wait.
            guard var last = try? picture() else { return }
            let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
            while Date() < deadline, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
                guard let now = try? picture() else { return }
                if ChangeMotionTests.difference(now, last) == 0 { return }
                last = now
            }
        }

        /// Waits until the view shows `end` within `gap`, up to the main actor's ceiling, and is
        /// then at rest. After a change a busy main thread can draw the old picture for a while,
        /// which `settle` alone takes for rest.
        func settle(on end: PNGPixels, within gap: Double) async {
            let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
            while Date() < deadline, !Task.isCancelled {
                guard let now = try? picture() else { return }
                if ChangeMotionTests.difference(now, end) <= gap { break }
                try? await Task.sleep(for: .milliseconds(40))
            }
            await settle()
        }

        func close() { window.close() }
    }

    /// The largest difference of any channel of any pixel; 1 when the sizes differ.
    static func difference(_ a: PNGPixels, _ b: PNGPixels) -> Double {
        guard a.width == b.width, a.height == b.height else { return 1 }
        var worst = 0.0
        for y in 0..<a.height {
            for x in 0..<a.width {
                let (p, q) = (a.color(x, y), b.color(x, y))
                worst = max(worst, abs(p.r - q.r), abs(p.g - q.g), abs(p.b - q.b), abs(p.a - q.a))
            }
        }
        return worst
    }

    // MARK: Bars

    @Observable final class MeterBox {
        var meter: MeterModel
        init(_ meter: MeterModel) { self.meter = meter }
    }

    struct BarHost: View {
        let box: MeterBox
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            MeterBar(model: box.meter, palette: Palette.of(scheme)).frame(width: 200).padding(4)
        }
    }

    static func meter(_ used: Double, tone: MeterTone = .normal, words: String? = nil) -> MeterModel
    {
        let shown = words ?? (MenuFormat.percent(used * 100) + " used")
        return MeterModel(
            name: "All models", kind: .solid(used), tone: tone, valueText: shown,
            accessibilityLabel: "lab, all models", accessibilityValue: shown)
    }

    static let estimate = MeterModel(
        name: "Fable", kind: .estimate(free: 0.41, possible: 0.59), tone: .normal,
        valueText: "up to 59% used (est.)", accessibilityLabel: "lab, Fable, estimate",
        accessibilityValue: "up to 59% used (est.) of the Fable cap")

    static func stage(
        _ box: MeterBox, reduce: Bool = false, shown: Bool = true, dark: Bool = false,
        scale: CGFloat? = nil
    ) -> Stage {
        Stage(
            BarHost(box: box).environment(\.menuIsShown) { shown }, reduce: reduce, dark: dark,
            scale: scale)
    }

    /// The bar as it draws a meter at rest, on its own stage.
    static func still(_ meter: MeterModel, dark: Bool = false, scale: CGFloat? = nil) async throws
        -> PNGPixels
    {
        let stage = Self.stage(MeterBox(meter), dark: dark, scale: scale)
        defer { stage.close() }
        await stage.settle()
        return try stage.picture()
    }

    /// Where the bar lies in a picture of BarHost: its columns and its middle row.
    struct BarPlace {
        /// The picture's pixels per point: its backing scale.
        let scale: Double
        let x0: Int
        let width: Int
        let row: Int

        init(_ picture: PNGPixels) {
            scale = Double(picture.width) / 208
            x0 = Int((4 * scale).rounded())
            width = Int((200 * scale).rounded())
            row = picture.height / 2
        }

        /// A length in points as this picture's pixels.
        func pixels(_ points: Double) -> Int { Int((points * scale).rounded()) }

        /// The columns from `from` to `to` of the bar's length.
        func columns(_ from: Double, _ to: Double) -> Range<Int> {
            (x0 + Int(Double(width) * from))..<(x0 + Int(Double(width) * to))
        }
    }

    static let copper = RGBA(hex: 0x944010)

    /// Opaque copper pixels on the bar's middle row: the fill's length.
    static func run(_ picture: PNGPixels) -> Int {
        let place = BarPlace(picture)
        return (0..<picture.width).filter {
            let c = picture.color($0, place.row)
            return c.a > 0.99 && c.isNear(copper)
        }.count
    }

    /// The least and most alpha on the middle row over the given part of the bar.
    static func alphas(_ picture: PNGPixels, _ from: Double, _ to: Double) -> (Double, Double) {
        let place = BarPlace(picture)
        let values = place.columns(from, to).map { picture.color($0, place.row).a }
        return (values.min() ?? 0, values.max() ?? 0)
    }

    /// At rest the bar draws what it drew before it could move: its plain drawing under the
    /// same geometry, apart from rounding on a few edge pixels of the fill.
    @Test func aBarAtRestDrawsAsItAlwaysHas() throws {
        for dark in [false, true] {
            let scheme: ColorScheme = dark ? .dark : .light
            let palette = Palette.of(scheme)
            let meters = [
                Self.meter(0), Self.meter(0.41), Self.meter(0.85, tone: .warn),
                Self.meter(1, tone: .crit), Self.estimate,
            ]
            for meter in meters {
                let bar = MeterBar(model: meter, palette: palette)
                let reference = GeometryReader { g in bar.drawing(meter, width: g.size.width) }
                    .frame(width: 200, height: 6).padding(4).environment(\.colorScheme, scheme)
                let drawn = bar.frame(width: 200, height: 6).padding(4)
                    .environment(\.colorScheme, scheme)
                let a = ImageRenderer(content: drawn)
                a.scale = 2
                let b = ImageRenderer(content: reference)
                b.scale = 2
                let gap = Self.difference(
                    try PNGPixels(try #require(a.cgImage)), try PNGPixels(try #require(b.cgImage)))
                #expect(gap <= 2.5 / 255, "\(scheme) \(meter.kind): \(gap * 255) steps")
            }
        }
    }

    /// Films a change from `old` to `new` back and forth, each film `seconds` long, until `seen`
    /// holds for some frame, up to the main actor's ceiling; `each` checks every frame of every
    /// try and says whether it held. True when `seen` held.
    static func watch(
        _ box: MeterBox, _ stage: Stage, from old: MeterModel, to new: MeterModel,
        seconds: Double = 0.9, each: (PNGPixels, Bool) -> Bool, seen: (PNGPixels, Bool) -> Bool
    ) async throws -> Bool {
        let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
        var attempt = 0
        while Date() < deadline, !Task.isCancelled {
            await stage.settle()
            let forward = attempt % 2 == 0
            box.meter = forward ? new : old
            var (held, failed) = (false, false)
            for frame in try await stage.film(seconds) {
                if !each(frame.picture, forward) { failed = true }
                if seen(frame.picture, forward) { held = true }
            }
            // A frame that failed its check has failed the test, so no try follows it.
            if held || failed { return held }
            attempt += 1
        }
        return false
    }

    /// The slide is measured in points, so a 1x picture asks of the bar what a 2x one does; it
    /// runs at the screen's own scale and drawn at 1x and at 2x.
    @Test(arguments: [nil, 1, 2] as [CGFloat?])
    func aChangedBarSlidesToItsNewLength(scale: CGFloat?) async throws {
        let (old, new) = (Self.meter(0.2), Self.meter(0.8))
        let newPicture = try await Self.still(new, scale: scale)
        let oldRun = Self.run(try await Self.still(old, scale: scale))
        let newRun = Self.run(newPicture)
        let place = BarPlace(newPicture)
        if let scale { #expect(place.scale == Double(scale), "drawn at \(place.scale)x") }
        #expect(newRun - oldRun > place.pixels(100), "\(oldRun) to \(newRun) at \(place.scale)x")
        let box = MeterBox(old)
        let stage = Self.stage(box, scale: scale)
        defer { stage.close() }
        await stage.settle()
        var last = oldRun
        var lastForward = true
        let slid = try await Self.watch(
            box, stage, from: old, to: new,
            each: { picture, forward in
                let run = Self.run(picture)
                if forward != lastForward { last = forward ? oldRun : newRun }
                lastForward = forward
                // A steady slide, never past either end.
                let inside = run >= min(oldRun, newRun) - 1 && run <= max(oldRun, newRun) + 1
                let steady = forward ? run >= last - 1 : run <= last + 1
                #expect(inside, "\(run) outside \(oldRun) to \(newRun)")
                #expect(steady, "\(last) then \(run)")
                last = run
                return inside && steady
            },
            seen: { picture, _ in
                let run = Self.run(picture)
                return run > oldRun + place.pixels(10) && run < newRun - place.pixels(10)
            })
        #expect(slid, "no frame between \(oldRun) and \(newRun)")
        box.meter = new
        await stage.settle(on: newPicture, within: 1.5 / 255)
        #expect(Self.difference(try stage.picture(), newPicture) <= 1.5 / 255)
    }

    /// With Reduce Motion the new fill fades in over the old one in place: no frame has an edge
    /// between the two ends, the part both fills cover never thins, and the bar ends drawn as
    /// the new value draws at rest.
    @Test func withReduceMotionAChangedBarCrossFadesInPlace() async throws {
        for (old, new) in [(Self.meter(0.2), Self.meter(0.8)), (Self.meter(0.8), Self.meter(0.2))] {
            let newPicture = try await Self.still(new)
            let box = MeterBox(old)
            let stage = Self.stage(box, reduce: true)
            defer { stage.close() }
            await stage.settle()
            let faded = try await Self.watch(
                box, stage, from: old, to: new,
                each: { picture, _ in
                    let shared = Self.alphas(picture, 0.03, 0.17)
                    let between = Self.alphas(picture, 0.25, 0.75)
                    let beyond = Self.alphas(picture, 0.85, 0.97)
                    let held = (shared.0 > 0.99, between.1 - between.0 <= 3 / 255, beyond.1 < 0.2)
                    #expect(held.0, "the shared fill thins to \(shared.0)")
                    #expect(held.1, "an edge moves: \(between)")
                    #expect(held.2, "the track changed: \(beyond)")
                    return held.0 && held.1 && held.2
                },
                seen: { picture, _ in
                    let between = Self.alphas(picture, 0.25, 0.75)
                    return between.0 > 0.2 && between.1 < 0.85
                })
            #expect(faded, "no frame showed the two fills blended")
            box.meter = new
            await stage.settle(on: newPicture, within: 1.5 / 255)
            #expect(Self.difference(try stage.picture(), newPicture) <= 1.5 / 255)
        }
    }

    /// A change while the menu is off screen draws at once, with or without Reduce Motion: every
    /// frame is the old bar or the new one.
    @Test func aBarChangedWhileTheMenuIsOffScreenDrawsAtOnce() async throws {
        let (old, new) = (Self.meter(0.2), Self.meter(0.8))
        let oldPicture = try await Self.still(old)
        let newPicture = try await Self.still(new)
        for reduce in [false, true] {
            let box = MeterBox(old)
            let stage = Self.stage(box, reduce: reduce, shown: false)
            defer { stage.close() }
            await stage.settle()
            box.meter = new
            for frame in try await stage.film(0.7) {
                let near = min(
                    Self.difference(frame.picture, oldPicture),
                    Self.difference(frame.picture, newPicture))
                #expect(near <= 1.5 / 255, "reduce \(reduce) at \(frame.at): \(near * 255) steps")
            }
            #expect(Self.difference(try stage.picture(), newPicture) <= 1.5 / 255)
        }
    }

    /// A tone that changes with no change of length still eases from one color to the other.
    @Test func aBarWhoseToneAloneChangesEasesItsColor() async throws {
        let (old, new) = (Self.meter(0.5), Self.meter(0.5, tone: .warn))
        let warn = RGBA(hex: 0x785200)
        let box = MeterBox(old)
        let stage = Self.stage(box)
        defer { stage.close() }
        await stage.settle()
        let eased = try await Self.watch(
            box, stage, from: old, to: new, each: { _, _ in true },
            seen: { picture, _ in
                let place = BarPlace(picture)
                let c = picture.color(place.columns(0.2, 0.21).lowerBound, place.row)
                return !c.isNear(Self.copper) && !c.isNear(warn)
            })
        #expect(eased, "the color changed at once")
    }

    /// A meter whose fill did not change never moves, whatever else about it changed.
    @Test func anUnchangedBarNeverMoves() async throws {
        for reduce in [false, true] {
            let box = MeterBox(Self.meter(0.41))
            let stage = Self.stage(box, reduce: reduce)
            defer { stage.close() }
            await stage.settle()
            let start = try stage.picture()
            var other = Self.meter(0.41, words: "41.0% used")
            other.accessibilityLabel = "lab, all models, resets Fri 9:00 AM"
            box.meter = other
            for frame in try await stage.film(0.7) {
                #expect(
                    Self.difference(frame.picture, start) == 0, "reduce \(reduce) at \(frame.at)")
            }
        }
    }

    // MARK: A whole row

    @Observable final class RowBox {
        var row: RowModel
        init(_ row: RowModel) { self.row = row }
    }

    struct RowHost: View {
        let box: RowBox
        var body: some View {
            RowView(model: box.row, palette: Palette.of(.light), copy: { _ in })
                .frame(width: MenuMetrics.width - 2 * MenuMetrics.margin)
        }
    }

    static func row(_ used: Double, five: Double, fable: Double, reset: String) -> RowModel {
        func m(_ name: String, _ u: Double) -> MeterModel {
            let words = MenuFormat.percent(u) + " used"
            return MeterModel(
                name: name, kind: .solid(u / 100), tone: MenuBuilder.tone(u, limitedAt: 95),
                valueText: words,
                accessibilityLabel: "lab, \(name)", accessibilityValue: words)
        }
        return RowModel(
            label: "lab", email: "lab@example.com", roleBadge: "pool", isMain: false,
            endBadge: nil, inUseText: "1 in use",
            body: .meters(
                MetersModel(
                    fiveHour: m("5 hours", five), all: m("All models", used),
                    fable: m("Fable", fable), resetText: reset)),
            notes: [], dimmed: false)
    }

    @Test func aHostedRowKeepsItsHeightWhileItsValuesChange() async throws {
        let box = RowBox(Self.row(20, five: 5, fable: 12, reset: "Resets Wed 9:00 AM"))
        let stage = Stage(RowHost(box: box))
        defer { stage.close() }
        await stage.settle()
        let height = stage.host.fittingSize.height
        #expect(height > 60, "\(height)")
        box.row = Self.row(87.5, five: 100, fable: 64, reset: "Resets Thu 9:00 AM")
        let start = Date()
        while Date().timeIntervalSince(start) < 0.9 {
            stage.host.layoutSubtreeIfNeeded()
            #expect(stage.host.fittingSize.height == height)
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: The reveal

    @Observable final class TriggerBox {
        var trigger = 0
    }

    /// Words and a fill with hard edges, which a blur softens.
    static var sample: some View {
        HStack(spacing: 8) {
            Text("41% used").font(.system(size: 13)).foregroundStyle(Palette.of(.light).text1)
            Rectangle().fill(Palette.of(.light).accent).frame(width: 40, height: 6)
        }
    }

    struct RevealHost: View {
        let box: TriggerBox
        var body: some View {
            ChangeMotionTests.sample.changeReveal(trigger: box.trigger).padding(12)
        }
    }

    @Test func aRevealAtRestDrawsTheContentAsItIs() async throws {
        let plain = Stage(Self.sample.padding(12))
        defer { plain.close() }
        let revealed = Stage(RevealHost(box: TriggerBox()))
        defer { revealed.close() }
        await plain.settle()
        await revealed.settle()
        #expect(plain.host.fittingSize == revealed.host.fittingSize)
        #expect(Self.difference(try plain.picture(), try revealed.picture()) == 0)
    }

    @Test func aRevealBlursThenSharpensWithoutChangingSize() async throws {
        let box = TriggerBox()
        let stage = Stage(RevealHost(box: box))
        defer { stage.close() }
        await stage.settle()
        let rest = try stage.picture()
        let size = stage.host.fittingSize
        var (blurred, resized) = (false, false)
        let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
        // Tries until a frame shows the blur, up to the ceiling; a size that changed has failed
        // the test, so no try follows it.
        while !blurred, !resized, Date() < deadline, !Task.isCancelled {
            await stage.settle()
            box.trigger += 1
            let start = Date()
            while Date().timeIntervalSince(start) < 0.8 {
                let fitting = stage.host.fittingSize
                #expect(fitting == size)
                if fitting != size { resized = true }
                if Self.difference(try stage.picture(), rest) > 0.15 { blurred = true }
                try? await Task.sleep(for: .milliseconds(6))
            }
        }
        #expect(blurred, "no frame showed the blur")
        // The reveal ends by itself, sharp.
        await stage.settle(on: rest, within: 1 / 255)
        #expect(Self.difference(try stage.picture(), rest) <= 1 / 255)
    }

    @Test func withReduceMotionARevealLeavesTheContentStill() async throws {
        let box = TriggerBox()
        let stage = Stage(RevealHost(box: box), reduce: true)
        defer { stage.close() }
        await stage.settle()
        let rest = try stage.picture()
        box.trigger += 1
        for frame in try await stage.film(0.8) {
            #expect(Self.difference(frame.picture, rest) == 0, "moved at \(frame.at)")
        }
    }

    // MARK: Rolling words

    @Observable final class WordsBox {
        var text = "41% used"
        var value = 0.41
    }

    struct WordsHost: View {
        let box: WordsBox
        var body: some View {
            Text(box.text).font(.system(size: 13)).monospacedDigit()
                .foregroundStyle(Palette.of(.light).text1)
                .valueRoll(box.text, value: box.value)
                .frame(width: 120, height: 24, alignment: .trailing).padding(4)
        }
    }

    static func words(_ text: String) async throws -> PNGPixels {
        let box = WordsBox()
        box.text = text
        let stage = Stage(WordsHost(box: box))
        defer { stage.close() }
        await stage.settle()
        return try stage.picture()
    }

    /// The rows of a picture that hold any ink.
    static func inkRows(_ picture: PNGPixels) -> Set<Int> {
        Set(
            (0..<picture.height).filter { y in
                (0..<picture.width).contains { picture.color($0, y).a > 0.05 }
            })
    }

    @Test func changedWordsRollToTheirNewValue() async throws {
        let old = try await Self.words("41% used")
        let new = try await Self.words("48% used")
        let box = WordsBox()
        let stage = Stage(WordsHost(box: box))
        defer { stage.close() }
        await stage.settle()
        var rolled = false
        var attempt = 0
        let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
        // Tries back and forth until a frame catches the roll, up to the ceiling.
        while !rolled, Date() < deadline, !Task.isCancelled {
            await stage.settle()
            let forward = attempt % 2 == 0
            box.text = forward ? "48% used" : "41% used"
            box.value = forward ? 0.48 : 0.41
            for frame in try await stage.film(0.9) {
                let (a, b) = (
                    Self.difference(frame.picture, old), Self.difference(frame.picture, new)
                )
                if a > 0.1 && b > 0.1 { rolled = true }
            }
            attempt += 1
        }
        #expect(rolled, "no frame between the old and new words")
        box.text = "48% used"
        box.value = 0.48
        await stage.settle(on: new, within: 1 / 255)
        #expect(Self.difference(try stage.picture(), new) <= 1 / 255)
    }

    /// With Reduce Motion the words fade in place: some frame blends them, and no frame puts ink
    /// on a row neither the old nor the new words use.
    @Test func withReduceMotionChangedWordsFadeInPlace() async throws {
        let old = try await Self.words("41% used")
        let new = try await Self.words("48% used")
        let rows = Self.inkRows(old).union(Self.inkRows(new))
        let box = WordsBox()
        let stage = Stage(WordsHost(box: box), reduce: true)
        defer { stage.close() }
        await stage.settle()
        var (blended, moved) = (false, false)
        var attempt = 0
        let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
        // Tries back and forth until a frame blends the words, up to the ceiling; ink that moved
        // has failed the test, so no try follows it.
        while !blended, !moved, Date() < deadline, !Task.isCancelled {
            await stage.settle()
            let forward = attempt % 2 == 0
            box.text = forward ? "48% used" : "41% used"
            box.value = forward ? 0.48 : 0.41
            for frame in try await stage.film(0.6) {
                let inPlace = Self.inkRows(frame.picture).isSubset(of: rows)
                #expect(inPlace, "ink moved at \(frame.at)")
                if !inPlace { moved = true }
                let (a, b) = (
                    Self.difference(frame.picture, old), Self.difference(frame.picture, new)
                )
                if a > 0.1 && b > 0.1 { blended = true }
            }
            attempt += 1
        }
        #expect(blended, "no frame blended the old and new words")
    }

    @Test func wordsChangedOffScreenOrNotAtAllNeverMove() async throws {
        let old = try await Self.words("41% used")
        let new = try await Self.words("48% used")
        let box = WordsBox()
        let stage = Stage(WordsHost(box: box).environment(\.menuIsShown) { false })
        defer { stage.close() }
        await stage.settle()
        box.text = "48% used"
        box.value = 0.48
        for frame in try await stage.film(0.7) {
            let near = min(Self.difference(frame.picture, old), Self.difference(frame.picture, new))
            #expect(near <= 1 / 255, "off screen at \(frame.at)")
        }
        let shown = WordsBox()
        let same = Stage(WordsHost(box: shown))
        defer { same.close() }
        await same.settle()
        let start = try same.picture()
        shown.value = 0.42
        for frame in try await same.film(0.7) {
            #expect(Self.difference(frame.picture, start) == 0, "unchanged words at \(frame.at)")
        }
    }
}
