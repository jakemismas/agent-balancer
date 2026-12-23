import AppKit
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// A row shows what a refresh changed. While the menu is on screen, a row with a changed value
/// sharpens from a brief blur and its changed words roll; with Reduce Motion its changed words
/// cross-fade where they stand, with no blur or movement. Nothing moves for an unchanged value, a
/// row that appears, goes or switches to an error, or a change made while the menu was closed.
/// Every view is hosted in a window that is never ordered in.
@MainActor
@Suite(.serialized) struct RowRevealTests {
    typealias Stage = ChangeMotionTests.Stage

    /// Source text with its white space taken out, so a pin holds however a line wraps.
    static func squeezed(_ text: some StringProtocol) -> String {
        String(text.filter { !$0.isWhitespace })
    }

    // MARK: The rule

    /// A meter with the words the menu gives its value.
    static func meter(_ name: String, _ kind: MeterModel.Kind) -> MeterModel {
        let words: String
        switch kind {
        case .solid(let used): words = MenuFormat.percent(used * 100) + " used"
        case .estimate(_, let possible):
            words = "up to " + MenuFormat.percent(possible * 100) + " used (est.)"
        }
        return MeterModel(
            name: name, kind: kind, tone: .normal, valueText: words,
            accessibilityLabel: "lab, \(name)", accessibilityValue: words)
    }

    static func row(
        all: MeterModel.Kind = .solid(0.41), five: MeterModel.Kind? = nil,
        fable: MeterModel.Kind? = nil, reset: String? = "Resets Wed 9:00 AM",
        label: String = "lab", email: String? = "lab@example.com", inUse: String? = nil,
        dimmed: Bool = false, notes: [RowNote] = []
    ) -> RowModel {
        RowModel(
            label: label, email: email, roleBadge: "pool", isMain: false, endBadge: nil,
            inUseText: inUse,
            body: .meters(
                MetersModel(
                    fiveHour: five.map { meter("5 hours", $0) }, all: meter("All models", all),
                    fable: fable.map { meter("Fable", $0) }, resetText: reset)),
            notes: notes, dimmed: dimmed)
    }

    /// Rows that differ from the plain one in each value, at the edges of the percent's rounding,
    /// and in every part that is not a value; plus an error and a note, which draw no meters.
    static var variants: [RowModel] {
        var rows: [RowModel] = []
        for used in [0, 0.125, 0.41, 0.4104, 0.9996, 1] { rows.append(row(all: .solid(used))) }
        let fables: [MeterModel.Kind?] = [nil, .estimate(free: 0.41, possible: 0.59), .solid(0.12)]
        for fable in fables { rows.append(row(fable: fable)) }
        for five in [nil, .solid(0.05), .solid(0.5)] as [MeterModel.Kind?] {
            rows.append(row(five: five))
        }
        for reset in [nil, "Resets Wed 9:00 AM", "Resets Thu 9:00 AM"] as [String?] {
            rows.append(row(reset: reset))
        }
        rows.append(row(label: "other"))
        rows.append(row(email: nil))
        rows.append(row(inUse: "2 in use"))
        rows.append(row(dimmed: true))
        rows.append(row(notes: [RowNote(text: "Limited until 9:00 AM", style: .limit)]))
        var main = row()
        (main.isMain, main.roleBadge, main.endBadge) = (true, "main", "ends Fri")
        rows.append(main)
        var error = row()
        error.body = .error(
            ErrorModel(title: "Sign in again", text: "", steps: StepsModel(steps: [], command: nil))
        )
        rows.append(error)
        var note = row()
        note.body = .note("No reading yet")
        rows.append(note)
        return rows
    }

    /// Whether a refresh from `a` to `b` changed a value: the fill or words of a meter both rows
    /// draw, or the reset line's words. Stated apart from RowChange.
    static func valueChanged(_ a: RowModel, _ b: RowModel) -> Bool {
        guard case .meters(let x) = a.body, case .meters(let y) = b.body else { return false }
        let meters = [(x.fiveHour, y.fiveHour), (x.all, y.all), (x.fable, y.fable)]
        for case (let m?, let n?) in meters where m.kind != n.kind || m.valueText != n.valueText {
            return true
        }
        return x.resetText != y.resetText
    }

    /// Every pair of rows, with Reduce Motion on and off and the menu shown and not: a row
    /// reveals exactly when a value changed, the menu is shown and Reduce Motion is off.
    @Test func aRowRevealsOnlyWhenAValueChangedWhileShownWithoutReduceMotion() {
        let rows = Self.variants
        var wrong: [String] = []
        var (reveals, cases) = (0, 0)
        for (i, a) in rows.enumerated() {
            for (j, b) in rows.enumerated() {
                for reduce in [false, true] {
                    for shown in [false, true] {
                        cases += 1
                        let expected = Self.valueChanged(a, b) && shown && !reduce
                        let got = RowView.reveals(
                            from: RowValues.of(a), to: RowValues.of(b), reduceMotion: reduce,
                            shown: shown)
                        if got { reveals += 1 }
                        if got != expected { wrong.append("\(i) to \(j) \(reduce) \(shown)") }
                    }
                }
            }
        }
        #expect(wrong.isEmpty, "\(wrong.count) of \(cases), first \(wrong.prefix(5))")
        #expect(reveals > 100 && reveals < cases / 4, "\(reveals) of \(cases)")
        // The edges: a fill that moves under the same words, a reset line that changes or goes,
        // a meter that only one side draws, a part that is not a value, and an error.
        let plain = Self.row()
        let edges: [(RowModel, Bool)] = [
            (plain, false), (Self.row(all: .solid(0.4104)), true),
            (Self.row(reset: "Resets Thu 9:00 AM"), true), (Self.row(reset: nil), true),
            (Self.row(fable: .solid(0.12)), false), (Self.row(label: "other"), false),
            (Self.row(dimmed: true), false), (rows[rows.count - 2], false),
        ]
        for (new, expected) in edges {
            let got = RowView.reveals(
                from: RowValues.of(plain), to: RowValues.of(new), reduceMotion: false, shown: true)
            #expect(got == expected, "\(new)")
        }
    }

    // MARK: Sources

    /// The row's count rises in one place: when the row's values change, through RowChange and
    /// the one style rule, with the menu's shown state read at that moment.
    @Test func theRevealComesOnlyFromARowChangeAndTheMenuBeingShown() throws {
        let source = try AppSurfaceTests.source("RowView.swift")
        let view = try #require(AppSurfaceTests.block(after: "struct RowView: View", in: source))
        #expect(view.contains("@State private var revealCount = 0"))
        #expect(
            view.contains("@Environment(\\.accessibilityReduceMotion) private var reduceMotion"))
        #expect(view.contains("@Environment(\\.menuIsShown) private var menuIsShown"))
        let change = try #require(
            AppSurfaceTests.block(after: ".onChange(of: RowValues.of(model))", in: view))
        #expect(
            Self.squeezed(change)
                == Self.squeezed(
                    "{ old, new in if Self.reveals(from: old, to: new, reduceMotion: reduceMotion,"
                        + " shown: menuIsShown()) { revealCount += 1 } }"))
        let rule = try #require(AppSurfaceTests.block(after: "static func reveals(", in: view))
        #expect(
            Self.squeezed(rule)
                == Self.squeezed(
                    "{ let change = RowChange.between(old, new) let style = ChangeMotion.style("
                        + " changed: change.changed, reduceMotion: reduceMotion, shown: shown)"
                        + " return style == .reveal }"))
        // Declared, raised and read once each, and nothing else sets it.
        let code = NoScreenTests.code(source)
        #expect(code.components(separatedBy: "revealCount").count - 1 == 3)
        #expect(code.components(separatedBy: "revealCount += 1").count - 1 == 1)
        #expect(code.components(separatedBy: ".changeReveal(trigger: revealCount)").count - 1 == 1)
        #expect(code.components(separatedBy: ".changeReveal(").count - 1 == 1)
        #expect(code.components(separatedBy: ".onChange(of: RowValues.of(model))").count - 1 == 1)
    }

    /// The reveal is the last thing inside the row's one container element, so the element, its
    /// children and their labels are the ones the row had; the words stay silent, the mark stays
    /// one element outside the fading words, no identity is swapped, and nothing new is spoken.
    @Test func theRevealStaysInsideTheRowsOwnElementAndSpeaksNothingNew() throws {
        let source = try AppSurfaceTests.source("RowView.swift")
        let view = try #require(AppSurfaceTests.block(after: "struct RowView: View", in: source))
        let body = Self.squeezed(
            NoScreenTests.code(
                try #require(AppSurfaceTests.block(after: "var body: some View", in: view))))
        let tail = try #require(body.range(of: ".frame(maxWidth:.infinity,alignment:.leading)"))
        #expect(
            body[tail.lowerBound...].hasPrefix(
                ".frame(maxWidth:.infinity,alignment:.leading).changeReveal(trigger:revealCount)"
                    + ".onChange(of:RowValues.of(model))"))
        #expect(body.hasSuffix(".accessibilityElement(children:.contain)}"))
        let modifiers = [
            ".accessibilityElement(", ".accessibilityHidden(", ".accessibilityLabel(",
            ".accessibilityValue(", ".accessibilityHint(", ".accessibilityAddTraits(",
        ]
        #expect(modifiers.map { body.components(separatedBy: $0).count - 1 } == [1, 0, 0, 0, 0, 0])
        // The words are silent in every layer; the mark is drawn once, before the layers.
        for marker in ["struct MeterWords: View", "struct ResetLine: View"] {
            let words = Self.squeezed(
                try #require(AppSurfaceTests.block(after: marker, in: source)))
            #expect(
                modifiers.map { words.components(separatedBy: $0).count - 1 }
                    == [0, 1, 0, 0, 0, 0], "\(marker)")
            #expect(words.contains(".accessibilityHidden(true)"), "\(marker)")
        }
        let value = Self.squeezed(
            try #require(AppSurfaceTests.block(after: "struct MeterValue: View", in: source)))
        let mark = try #require(value.range(of: "StatusMark(kind:kind,palette:palette)"))
        let layers = try #require(value.range(of: "ZStack(alignment:.trailing)"))
        #expect(mark.upperBound < layers.lowerBound)
        #expect(value.components(separatedBy: "StatusMark(").count - 1 == 1)
        #expect(modifiers.allSatisfy { !value.contains($0) })
        // A reveal never fades the row out, so it stays where VoiceOver can reach it.
        #expect(ChangeMotion.revealOpacity >= 0.5)
        let code = NoScreenTests.code(source)
        for word in [
            ".id(", "Announcement", "announce", "AccessibilityNotification", "UserDefaults",
            "AppStorage",
        ] {
            #expect(!code.contains(word), "RowView.swift holds \(word)")
        }
    }

    /// The value's words and the reset line roll through the one modifier, each once, and the
    /// row adds no animation of its own.
    @Test func theValueAndResetWordsRollThroughTheOneModifier() throws {
        let source = try AppSurfaceTests.source("RowView.swift")
        let words = Self.squeezed(
            try #require(AppSurfaceTests.block(after: "struct MeterWords: View", in: source)))
        #expect(
            words.contains(
                Self.squeezed(
                    ".lineLimit(1) .valueRoll(model.valueText,"
                        + " value: ChangeMotion.rollValue(model.kind)) .help(help ?? \"\")"
                        + ".opacity(textOpacity)")))
        let reset = Self.squeezed(
            try #require(AppSurfaceTests.block(after: "struct ResetLine: View", in: source)))
        #expect(reset.contains(".valueRoll(reset,key:rollKey).opacity(textOpacity)"))
        let code = Self.squeezed(NoScreenTests.code(source))
        #expect(code.components(separatedBy: ".valueRoll(").count - 1 == 2)
        for word in [".contentTransition(", "withAnimation", "keyframeAnimator", ".id("] {
            #expect(!code.contains(word), "RowView.swift holds \(word)")
        }
        // The one animation the row names: a layer of words fades in or out over the
        // cross-fade's length, and nothing else in the row animates.
        let fade = ".transition(.opacity.animation(ChangeMotion.crossFade))"
        #expect(code.components(separatedBy: fade).count - 1 == 1)
        #expect(code.components(separatedBy: ".animation(").count - 1 == 1)
        let value = Self.squeezed(
            try #require(AppSurfaceTests.block(after: "struct MeterValue: View", in: source)))
        #expect(value.contains("@Environment(\\.accessibilityReduceMotion)privatevarreduceMotion"))
        #expect(value.contains("@Environment(\\.menuIsShown)privatevarmenuIsShown"))
        #expect(value.contains("shown:menuIsShown())"))
        #expect(value.contains("guardstyle==.crossFadeelse{layers[front]=newreturn}"))
        #expect(value.contains("letback=1-frontlayers[back]=newfront=back"))
    }

    // MARK: A hosted row

    @Observable final class Box {
        var row: RowModel
        var shown = true
        init(_ row: RowModel) { self.row = row }
    }

    /// Each height the row is laid out at.
    final class Heights {
        var seen: [CGFloat] = []
    }

    static let width = Double(MenuMetrics.width - 2 * MenuMetrics.margin)

    struct Host: View {
        let box: Box
        /// A fixed height for a row whose height changes, so the stage keeps its size.
        var height: CGFloat?
        var heights = Heights()
        var body: some View {
            RowView(model: box.row, palette: Palette.of(.light), copy: { _ in })
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { [heights] in
                    heights.seen.append($0)
                }
                .frame(width: RowRevealTests.width, height: height, alignment: .top)
                .environment(\.menuIsShown) { [box] in box.shown }
        }
    }

    /// A row with three meters and a reset line, as the menu draws one.
    static func sample(_ used: Double, reset: String = "Resets Wed 9:00 AM") -> RowModel {
        ChangeMotionTests.row(used, five: used / 4, fable: used / 2, reset: reset)
    }

    /// The row as it draws at rest, on its own stage.
    static func still(_ row: RowModel, reduce: Bool = false) async throws -> PNGPixels {
        let stage = Stage(Host(box: Box(row)), reduce: reduce)
        defer { stage.close() }
        await stage.settle()
        return try stage.picture()
    }

    /// A part of a picture: its columns and rows.
    struct Area {
        let columns: Range<Int>
        let rows: Range<Int>
    }

    static func scale(_ p: PNGPixels) -> Double { Double(p.width) / width }

    /// The label line's top, which no value touches.
    static func labelLine(_ p: PNGPixels) -> Area {
        Area(columns: 0..<p.width, rows: 0..<Int(12 * scale(p)))
    }

    /// The value column under the label line.
    static func valueColumn(_ p: PNGPixels) -> Area {
        let left = Int((width - Double(MenuMetrics.valueColumn)) * scale(p))
        return Area(columns: left..<p.width, rows: Int(16 * scale(p))..<p.height)
    }

    /// The reset line: the row's last 12 points, left of the value column.
    static func resetLine(_ p: PNGPixels) -> Area {
        let right = Int((width - Double(MenuMetrics.valueColumn)) * scale(p))
        return Area(columns: 0..<right, rows: (p.height - Int(12 * scale(p)))..<p.height)
    }

    /// The largest difference of any channel over an area; 1 when the sizes differ.
    static func difference(_ a: PNGPixels, _ b: PNGPixels, in area: Area) -> Double {
        guard a.width == b.width, a.height == b.height else { return 1 }
        var worst = 0.0
        for y in area.rows {
            for x in area.columns {
                let (p, q) = (a.color(x, y), b.color(x, y))
                worst = max(worst, abs(p.r - q.r), abs(p.g - q.g), abs(p.b - q.b), abs(p.a - q.a))
            }
        }
        return worst
    }

    /// True when the area of `frame` is neither the `from` picture's nor the `to` picture's.
    static func between(_ frame: PNGPixels, _ from: PNGPixels, _ to: PNGPixels, in area: Area)
        -> Bool
    {
        difference(frame, from, in: area) > 0.1 && difference(frame, to, in: area) > 0.1
    }

    /// The pixels of `frame` with ink where neither `a` nor `b` has any: a blur's spread, a slide
    /// or a roll. A cross-fade puts ink only where one of the two has it.
    static func strayInk(_ frame: PNGPixels, _ a: PNGPixels, _ b: PNGPixels) -> Int {
        guard frame.width == a.width, frame.height == a.height, a.width == b.width,
            a.height == b.height
        else { return frame.width * frame.height }
        var stray = 0
        for y in 0..<frame.height {
            for x in 0..<frame.width where frame.color(x, y).a > 0.1 {
                if a.color(x, y).a <= 0.03 && b.color(x, y).a <= 0.03 { stray += 1 }
            }
        }
        return stray
    }

    /// Films a change from `old` to `new` back and forth, each film `seconds` long, until `seen`
    /// holds for some frame, up to the main actor's ceiling; `each` checks every frame of every
    /// try against the pictures at rest it goes from and to, and says whether it held. True when
    /// `seen` held.
    static func watch(
        _ stage: Stage, _ box: Box, from old: RowModel, to new: RowModel,
        rest: (PNGPixels, PNGPixels), seconds: Double = 0.8,
        each: (PNGPixels, PNGPixels, PNGPixels) -> Bool,
        seen: (PNGPixels, PNGPixels, PNGPixels) -> Bool
    ) async throws -> Bool {
        let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
        var attempt = 0
        while Date() < deadline, !Task.isCancelled {
            await stage.settle()
            let forward = attempt % 2 == 0
            let (from, to) = forward ? rest : (rest.1, rest.0)
            box.row = forward ? new : old
            var (held, failed) = (false, false)
            for frame in try await stage.film(seconds) {
                if !each(frame.picture, from, to) { failed = true }
                if seen(frame.picture, from, to) { held = true }
            }
            // A frame that failed its check has failed the test, so no try follows it.
            if held || failed { return held }
            attempt += 1
        }
        return false
    }

    /// Whether `a` and `b` agree to within `tolerance` in every channel at one pixel of every
    /// point, which no blur, slide, roll or fade escapes; false for sizes that differ.
    static func near(_ a: PNGPixels, _ b: PNGPixels, within tolerance: Double = 1.5 / 255) -> Bool {
        guard a.width == b.width, a.height == b.height else { return false }
        // Every second pixel at 2x and every pixel at 1x, so each is checked as closely.
        let step = max(1, Int(scale(a).rounded()))
        for y in stride(from: 0, to: a.height, by: step) {
            for x in stride(from: 0, to: a.width, by: step) {
                let (p, q) = (a.color(x, y), b.color(x, y))
                let gap = max(abs(p.r - q.r), abs(p.g - q.g), abs(p.b - q.b), abs(p.a - q.a))
                if gap > tolerance { return false }
            }
        }
        return true
    }

    /// Films one change and checks that every frame is the picture before it or the one after.
    static func expectStill(
        _ stage: Stage, _ what: String, sourceLocation: SourceLocation = #_sourceLocation,
        change: () -> Void
    ) async throws {
        await stage.settle()
        let before = try stage.picture()
        change()
        let frames = try await stage.film(0.6)
        await stage.settle()
        let after = try stage.picture()
        // Each check is a plain Bool, so a failure never prints the pictures.
        for frame in frames where !Self.near(frame.picture, before) {
            let still = Self.near(frame.picture, after)
            #expect(still, "\(what) moved at \(frame.at)", sourceLocation: sourceLocation)
        }
    }

    /// While the menu is shown and Reduce Motion is off, a changed value blurs the whole row,
    /// its unchanged label line too, and the row comes to rest sharp at the new values; a change
    /// to anything that is not a value redraws at once.
    @Test func aChangedValueRevealsTheRowAndAnUnchangedOneLeavesItStill() async throws {
        let (old, new) = (Self.sample(20), Self.sample(64, reset: "Resets Thu 9:00 AM"))
        let rest = (try await Self.still(old), try await Self.still(new))
        let box = Box(old)
        let stage = Stage(Host(box: box))
        defer { stage.close() }
        let revealed = try await Self.watch(
            stage, box, from: old, to: new, rest: rest, each: { _, _, _ in true },
            seen: { frame, from, _ in
                Self.difference(frame, from, in: Self.labelLine(frame)) > 0.15
            })
        #expect(revealed, "no frame blurred the row")
        box.row = new
        await stage.settle(on: rest.1, within: 1.5 / 255)
        let end = ChangeMotionTests.difference(try stage.picture(), rest.1)
        #expect(end <= 1.5 / 255, "ended \(end * 255) steps from the new row at rest")
        // The label, email, badge, in-use count and dim are not values.
        var other = new
        (other.inUseText, other.email, other.dimmed) = ("2 in use", "other@example.com", true)
        (other.label, other.isMain, other.roleBadge) = ("lab2", true, "main")
        try await Self.expectStill(stage, "a change of no value") { box.row = other }
        try await Self.expectStill(stage, "no change") { box.row = other }
    }

    /// With Reduce Motion a changed value never blurs or moves anything: the label line stays as
    /// it was, every frame's ink lies where the old or the new row has ink, and the value's
    /// words and the reset line each pass through a blend of the two.
    @Test func withReduceMotionAChangedValueCrossFadesInPlaceAndAnUnchangedOneStaysStill()
        async throws
    {
        // The value words change width ("20%" to "64.5%"), which a plain cross-fade would shift.
        let (old, new) = (Self.sample(20), Self.sample(64.5, reset: "Resets Thu 10:00 AM"))
        let rest = (
            try await Self.still(old, reduce: true), try await Self.still(new, reduce: true)
        )
        let box = Box(old)
        let stage = Stage(Host(box: box), reduce: true)
        defer { stage.close() }
        var (valueBlend, resetBlend) = (false, false)
        let faded = try await Self.watch(
            stage, box, from: old, to: new, rest: rest,
            each: { frame, from, to in
                let label = Self.difference(frame, from, in: Self.labelLine(frame))
                #expect(label <= 1.5 / 255, "the label line changed by \(label * 255) steps")
                let stray = Self.strayInk(frame, from, to)
                #expect(stray == 0, "\(stray) pixels of ink where neither row has any")
                if Self.between(frame, from, to, in: Self.valueColumn(frame)) { valueBlend = true }
                if Self.between(frame, from, to, in: Self.resetLine(frame)) { resetBlend = true }
                return label <= 1.5 / 255 && stray == 0
            },
            seen: { _, _, _ in valueBlend && resetBlend })
        #expect(faded, "value blend \(valueBlend), reset blend \(resetBlend)")
        box.row = new
        await stage.settle(on: rest.1, within: 1.5 / 255)
        let end = ChangeMotionTests.difference(try stage.picture(), rest.1)
        #expect(end <= 1.5 / 255, "ended \(end * 255) steps from the new row at rest")
        var other = new
        (other.inUseText, other.dimmed) = ("2 in use", true)
        try await Self.expectStill(stage, "a change of no value") { box.row = other }
    }

    /// A change that a busy main thread draws late is still waited for: the wait ends on the new
    /// row at rest, never on the old row that two equal pictures show first.
    @Test func aRowSetAfterTheWaitBeganEndsAtTheNewRowAtRest() async throws {
        let (old, new) = (Self.sample(20), Self.sample(64, reset: "Resets Thu 9:00 AM"))
        let rest = (try await Self.still(old), try await Self.still(new))
        let box = Box(old)
        let stage = Stage(Host(box: box))
        defer { stage.close() }
        await stage.settle()
        let later = Task {
            try? await Task.sleep(for: .milliseconds(300))
            box.row = new
        }
        await stage.settle(on: rest.1, within: 1.5 / 255)
        await later.value
        let end = ChangeMotionTests.difference(try stage.picture(), rest.1)
        #expect(end <= 1.5 / 255, "ended \(end * 255) steps from the new row at rest")
    }

    /// A change made while the menu is closed draws at once, with Reduce Motion on or off, and
    /// nothing catches up when the menu then opens.
    @Test func aChangeWhileTheMenuIsClosedNeverMovesEvenOnceItOpens() async throws {
        for reduce in [false, true] {
            let box = Box(Self.sample(20))
            box.shown = false
            let stage = Stage(Host(box: box), reduce: reduce)
            defer { stage.close() }
            try await Self.expectStill(stage, "reduce \(reduce), closed") {
                box.row = Self.sample(64, reset: "Resets Thu 9:00 AM")
            }
            let latest = Self.sample(87.5, reset: "Resets Fri 9:00 AM")
            let drawn = try await Self.still(latest, reduce: reduce)
            box.row = latest
            // The menu's own updates land while it is closed, however late; then it opens.
            let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
            while Date() < deadline, !Self.near(try stage.picture(), drawn) {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(Self.near(try stage.picture(), drawn), "reduce \(reduce): closed, not drawn")
            box.shown = true
            let open = try stage.picture()
            for frame in try await stage.film(0.6) {
                let same = Self.near(frame.picture, open, within: 0)
                #expect(same, "reduce \(reduce) moved on opening at \(frame.at)")
            }
        }
    }

    /// A row that switches between its meters and an error, a meter that appears in a row, and
    /// a row that appears in or goes from a list have no values to compare and draw at once.
    @Test func aRowThatAppearsGoesOrSwitchesToAnErrorNeverMoves() async throws {
        var error = Self.sample(20)
        error.body = .error(
            ErrorModel(
                title: "Sign in again", text: "The account's sign-in ended.",
                steps: StepsModel(steps: ["Sign in."], command: nil)))
        // The same values with no five-hour meter, which then appears.
        var fewer = Self.sample(20)
        if case .meters(var meters) = fewer.body {
            meters.fiveHour = nil
            fewer.body = .meters(meters)
        }
        let box = Box(Self.sample(20))
        let stage = Stage(Host(box: box, height: 160))
        defer { stage.close() }
        try await Self.expectStill(stage, "to an error") { box.row = error }
        try await Self.expectStill(stage, "from an error") { box.row = fewer }
        try await Self.expectStill(stage, "a meter that appears") { box.row = Self.sample(20) }
        let list = ListBox([Self.sample(20)])
        let listStage = Stage(ListHost(box: list))
        defer { listStage.close() }
        try await Self.expectStill(listStage, "a row that appears") {
            list.rows = [Self.sample(20), Self.other(40)]
        }
        try await Self.expectStill(listStage, "a row that goes") { list.rows = [Self.other(40)] }
    }

    /// A second account's row, for a list.
    static func other(_ used: Double) -> RowModel {
        var row = Self.sample(used)
        row.label = "work"
        row.email = "work@example.com"
        return row
    }

    @Observable final class ListBox {
        var rows: [RowModel]
        init(_ rows: [RowModel]) { self.rows = rows }
    }

    struct ListHost: View {
        let box: ListBox
        var body: some View {
            VStack(alignment: .leading, spacing: MenuMetrics.accountGap) {
                ForEach(box.rows) { row in
                    RowView(model: row, palette: Palette.of(.light), copy: { _ in })
                }
            }
            .frame(width: RowRevealTests.width, height: 260, alignment: .top)
        }
    }

    /// The row is laid out at one height before, through and after a reveal or a cross-fade,
    /// which shows in frames that the wiring alone draws.
    @Test func theRowKeepsItsHeightWhileItRevealsOrCrossFades() async throws {
        for reduce in [false, true] {
            let (old, new) = (Self.sample(9), Self.sample(87.5, reset: "Resets Thu 10:00 AM"))
            let rest = (
                try await Self.still(old, reduce: reduce), try await Self.still(new, reduce: reduce)
            )
            let tall = rest.0.height
            let box = Box(old)
            let host = Host(box: box)
            let stage = Stage(host, reduce: reduce)
            defer { stage.close() }
            await stage.settle()
            let size = stage.host.fittingSize
            #expect(size.height > 60, "\(size)")
            let moved = try await Self.watch(
                stage, box, from: old, to: new, rest: rest,
                each: { frame, _, _ in
                    let (fitting, high) = (stage.host.fittingSize, frame.height)
                    #expect(fitting == size, "reduce \(reduce)")
                    #expect(high == tall, "reduce \(reduce)")
                    return fitting == size && high == tall
                },
                seen: { frame, from, to in
                    reduce
                        ? Self.between(frame, from, to, in: Self.valueColumn(frame))
                        : Self.difference(frame, from, in: Self.labelLine(frame)) > 0.15
                })
            #expect(moved, "reduce \(reduce): no frame showed the change")
            #expect(Set(host.heights.seen).count == 1, "reduce \(reduce): \(host.heights.seen)")
            #expect(abs((host.heights.seen.first ?? 0) - size.height) < 0.5)
        }
    }

    // MARK: Words alone

    struct ValueHost: View {
        let box: ChangeMotionTests.MeterBox
        let shown: Bool
        var body: some View {
            MeterValue(model: box.meter, palette: Palette.of(.light))
                .frame(width: MenuMetrics.valueColumn, alignment: .trailing).padding(6)
                .environment(\.menuIsShown) { [shown] in shown }
        }
    }

    @Observable final class ResetBox {
        var text: String
        var moments: [Date?]
        init(_ text: String, moments: [Date?] = []) {
            self.text = text
            self.moments = moments
        }
    }

    struct ResetHost: View {
        let box: ResetBox
        let shown: Bool
        var body: some View {
            ResetLine(reset: box.text, palette: Palette.of(.light), moments: box.moments)
                .frame(width: 200, alignment: .leading).padding(6)
                .environment(\.menuIsShown) { [shown] in shown }
        }
    }

    /// The rows of a picture that hold ink.
    static func inkRows(_ picture: PNGPixels) -> Set<Int> {
        Set(
            (0..<picture.height).filter { y in
                (0..<picture.width).contains { picture.color($0, y).a > 0.1 }
            })
    }

    /// What a change of words looked like, filmed up to five times back and forth.
    struct Seen {
        /// Some frame put ink on a row neither the old nor the new words use: a roll.
        var rolled = false
        /// Some frame was neither the old words nor the new.
        var blended = false
        /// The most pixels of ink any frame put where neither the old nor the new words have
        /// any.
        var stray = 0
        /// Some frame was neither the old picture nor the new, to within 1.5 steps.
        var moved = false
    }

    /// Films a change of words back and forth until `enough` holds, up to the main actor's
    /// ceiling.
    static func filmWords(
        _ pictures: (PNGPixels, PNGPixels), stage: Stage, apply: (Bool) -> Void,
        enough: (Seen, _ tries: Int) -> Bool
    ) async throws -> Seen {
        var seen = Seen()
        let rows = Self.inkRows(pictures.0).union(Self.inkRows(pictures.1))
        let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
        var attempt = 0
        while Date() < deadline, !Task.isCancelled {
            defer { attempt += 1 }
            await stage.settle()
            let forward = attempt % 2 == 0
            let (from, to) = forward ? pictures : (pictures.1, pictures.0)
            apply(forward)
            for frame in try await stage.film(0.6) {
                let p = frame.picture
                if !Self.inkRows(p).isSubset(of: rows) { seen.rolled = true }
                let (a, b) = (
                    ChangeMotionTests.difference(p, from), ChangeMotionTests.difference(p, to)
                )
                if a > 0.1 && b > 0.1 { seen.blended = true }
                if min(a, b) > 1.5 / 255 { seen.moved = true }
                seen.stray = max(seen.stray, Self.strayInk(p, from, to))
            }
            if enough(seen, attempt + 1) { break }
        }
        return seen
    }

    /// The value's words and the reset line roll only in the reveal: with Reduce Motion they
    /// fade where they stand, and with the menu closed they change at once.
    @Test func theValueAndResetWordsRollOnlyInTheReveal() async throws {
        let values = [("9% used", 0.09), ("10.5% used", 0.105)]
        let resets = ["Resets Wed 9:00 AM", "Resets Thu 10:00 AM"]
        func meter(_ i: Int) -> MeterModel {
            ChangeMotionTests.meter(values[i].1, words: values[i].0)
        }
        // At rest the words draw the same whatever the style.
        var valueRest: [PNGPixels] = []
        var resetRest: [PNGPixels] = []
        for i in 0..<2 {
            let value = Stage(ValueHost(box: .init(meter(i)), shown: true))
            let reset = Stage(ResetHost(box: .init(resets[i]), shown: true))
            await value.settle()
            await reset.settle()
            valueRest.append(try value.picture())
            resetRest.append(try reset.picture())
            value.close()
            reset.close()
        }
        for (reduce, shown) in [(false, true), (true, true), (false, false), (true, false)] {
            let style = ChangeMotion.style(changed: true, reduceMotion: reduce, shown: shown)
            // A roll is seen once it shows; a fade is watched both ways; a still change once. A
            // fade that rolled or strayed has failed, so no try follows it.
            let enough: (Seen, Int) -> Bool = { seen, tries in
                switch style {
                case .reveal: seen.rolled && seen.blended
                case .crossFade: seen.rolled || seen.stray > 0 || (seen.blended && tries >= 2)
                case .still: tries >= 1
                }
            }
            let box = ChangeMotionTests.MeterBox(meter(0))
            let stage = Stage(ValueHost(box: box, shown: shown), reduce: reduce)
            let value = try await Self.filmWords(
                (valueRest[0], valueRest[1]), stage: stage,
                apply: { box.meter = meter($0 ? 1 : 0) }, enough: enough)
            stage.close()
            let resetBox = ResetBox(resets[0])
            let resetStage = Stage(ResetHost(box: resetBox, shown: shown), reduce: reduce)
            let reset = try await Self.filmWords(
                (resetRest[0], resetRest[1]), stage: resetStage,
                apply: { resetBox.text = resets[$0 ? 1 : 0] }, enough: enough)
            resetStage.close()
            for (name, seen) in [("value", value), ("reset", reset)] {
                switch style {
                case .reveal:
                    #expect(seen.rolled && seen.blended, "\(name) did not roll: \(seen)")
                case .crossFade:
                    #expect(!seen.rolled && seen.stray == 0, "\(name) moved: \(seen)")
                    #expect(seen.blended, "\(name) did not fade: \(seen)")
                case .still:
                    #expect(!seen.moved, "\(name) moved while closed: \(seen)")
                }
            }
        }
    }

    /// A reset line whose words change with the same instant, as at midnight, changes at once and
    /// shows no roll; the same words with another instant roll.
    @Test func resetWordsRollWhenTheirInstantMovesAndNotWhenOnlyTheDayTurned() async throws {
        let words = ["5 hours resets Wed 12:30 AM", "5 hours resets 12:30 AM"]
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        var rest: [PNGPixels] = []
        for text in words {
            let stage = Stage(ResetHost(box: .init(text, moments: [moment]), shown: true))
            await stage.settle()
            rest.append(try stage.picture())
            stage.close()
        }
        for (second, rolls) in [(moment, false), (moment.addingTimeInterval(900), true)] {
            let box = ResetBox(words[0], moments: [moment])
            let stage = Stage(ResetHost(box: box, shown: true))
            defer { stage.close() }
            let seen = try await Self.filmWords(
                (rest[0], rest[1]), stage: stage,
                apply: { forward in
                    box.moments = [forward ? second : moment]
                    box.text = words[forward ? 1 : 0]
                },
                enough: { seen, tries in rolls ? seen.rolled && seen.blended : tries >= 2 })
            if rolls {
                #expect(seen.rolled && seen.blended, "\(seen)")
            } else {
                #expect(!seen.moved && !seen.rolled, "\(seen)")
            }
        }
    }

    /// The pixels of the warning mark's fill: its columns, or nil when none is drawn.
    static func markColumns(_ picture: PNGPixels) -> ClosedRange<Int>? {
        let warn = RGBA(hex: 0x785200)
        var columns: [Int] = []
        for y in 0..<picture.height {
            for x in 0..<picture.width {
                let c = picture.color(x, y)
                guard c.a > 0.99 else { continue }
                if c.isNear(warn) { columns.append(x) }
            }
        }
        guard let low = columns.min(), let high = columns.max() else { return nil }
        return low...high
    }

    /// With Reduce Motion, words that change width fade where each stands, at the column's
    /// trailing edge, and the warning mark before them moves to its new place at once, never
    /// through the places between.
    @Test func withReduceMotionTheMarkBeforeWordsOfANewWidthNeverSlides() async throws {
        try await Self.markNeverSlides(hold: 0)
    }

    /// A main thread that is busy for longer than the fade lets the first change pass unseen, so
    /// the change goes back and forth until one fade is filmed.
    @Test func aBusyMainThreadRightAfterTheChangeStillLeavesAFadeToFilm() async throws {
        try await Self.markNeverSlides(hold: 0.7)
    }

    static func markNeverSlides(hold: Double) async throws {
        for (a, b) in [("85% used", "85.5% used"), ("85.5% used", "85% used")] {
            let old = ChangeMotionTests.meter(0.85, tone: .warn, words: a)
            let new = ChangeMotionTests.meter(0.855, tone: .warn, words: b)
            var ends: [ClosedRange<Int>] = []
            var pictures: [PNGPixels] = []
            for meter in [old, new] {
                let alone = Stage(ValueHost(box: .init(meter), shown: true), reduce: true)
                await alone.settle()
                let picture = try alone.picture()
                pictures.append(picture)
                let columns = Self.markColumns(picture)
                ends.append(try #require(columns))
                alone.close()
            }
            #expect(ends[0] != ends[1], "the mark does not move between \(a) and \(b)")
            let box = ChangeMotionTests.MeterBox(old)
            let stage = Stage(ValueHost(box: box, shown: true), reduce: true)
            defer { stage.close() }
            // Each try changes the meter to the other one and films the fade; a frame that
            // fails its check has failed the test, so no try follows it.
            var (blended, failed, attempt) = (false, false, 0)
            let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
            while !blended, !failed, Date() < deadline, !Task.isCancelled {
                await stage.settle()
                let forward = attempt % 2 == 0
                let (from, to) = forward ? (pictures[0], pictures[1]) : (pictures[1], pictures[0])
                box.meter = forward ? new : old
                if attempt == 0, hold > 0 {
                    await MainActor.run { Thread.sleep(forTimeInterval: hold) }
                }
                for frame in try await stage.film(0.6) {
                    let place = Self.markColumns(frame.picture)
                    let onEnd = place == ends[0] || place == ends[1]
                    #expect(onEnd, "\(a) to \(b): \(String(describing: place))")
                    let stray = Self.strayInk(frame.picture, from, to)
                    #expect(stray == 0, "\(a) to \(b)")
                    if !onEnd || stray != 0 { failed = true }
                    if ChangeMotionTests.difference(frame.picture, from) > 0.1
                        && ChangeMotionTests.difference(frame.picture, to) > 0.1
                    {
                        blended = true
                    }
                }
                attempt += 1
            }
            #expect(blended || failed, "\(a) to \(b) did not fade")
        }
    }

    /// A meter whose words did not change never fades or rolls them, whatever else changed.
    @Test func unchangedWordsNeverFadeOrRoll() async throws {
        for reduce in [false, true] {
            let box = ChangeMotionTests.MeterBox(ChangeMotionTests.meter(0.41))
            let stage = Stage(ValueHost(box: box, shown: true), reduce: reduce)
            defer { stage.close() }
            await stage.settle()
            let start = try stage.picture()
            var other = ChangeMotionTests.meter(0.4104)
            other.accessibilityValue = "41% used, resets Fri 9:00 AM"
            box.meter = other
            for frame in try await stage.film(0.6) {
                let moved = ChangeMotionTests.difference(frame.picture, start)
                #expect(moved == 0, "reduce \(reduce) at \(frame.at)")
            }
        }
    }
}
