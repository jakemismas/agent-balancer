import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// The five-hour meter as drawn: it takes the other meters' tones, marks, floors and spoken
/// text because it goes through the same views, and it sits above All models.
@Suite struct FiveHourMeterLookTests {
    static func account(five: Double?, weekly: Double, stale: Bool, fable: Bool = false) -> String {
        let fiveJson =
            five.map {
                #""fiveHour": { "usedPercent": \#($0), "resetsAt": "2026-11-10T02:00:00Z", "source": "probe" },"#
            } ?? ""
        let fableJson =
            fable
            ? #""fable": { "usedPercent": 12.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },"#
            : ""
        return """
            { "label": "lab", "email": "lab@example.com", "role": "pool", "state": "ok",
              \(fiveJson) \(fableJson)
              "weekly": { "usedPercent": \(weekly), "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": \(stale ? 20000 : 60), "inUse": { "count": 0, "sessions": [] } }
            """
    }

    static func status(_ accounts: [String], showFable: Bool = false) -> String {
        """
        { "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
          "settings": { "showFable": \(showFable) },
          "next": { "all": { "label": null, "reason": "No account has room." },
                    "fable": { "label": null, "reason": "No account has room." } },
          "accounts": [ \(accounts.joined(separator: ",")) ] }
        """
    }

    @MainActor static func models(_ text: String) throws -> [RowModel] {
        guard case .accounts(let accounts) = RenderScenes.screen(text) else {
            throw PNGPixels.Unreadable(description: "not an accounts screen")
        }
        return accounts.rows
    }

    @MainActor static func picture(_ account: String, _ scheme: ColorScheme) throws -> PNGPixels {
        let model = try #require(try models(status([account])).first)
        let view = RowView(model: model, palette: Palette.of(scheme), copy: { _ in })
            .frame(width: MenuMetrics.width - 28).padding(14).environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return try PNGPixels(try #require(renderer.cgImage))
    }

    /// The value column: the row's percentage column, at 2x.
    static let column = 2 * (Int(MenuMetrics.width) - 28 + 14 - Int(MenuMetrics.valueColumn))

    /// Each percent in a grid, including each mark and the point just before it, gives the
    /// five-hour meter the mark every other meter gets, and the limit's octagon only at 100.
    @MainActor @Test func theFiveHourMeterTakesTheOtherMetersMarkAtEveryPercent() throws {
        var grid = Array(stride(from: 0.0, through: 100.0, by: 1.0))
        grid += [79.9, 79.99, 94.9, 94.99, 99.94, 99.95, 99.96, 99.99]
        for used in grid {
            let rows = try Self.models(
                Self.status([Self.account(five: used, weekly: used, stale: false)]))
            guard case .meters(let m) = try #require(rows.first).body, let five = m.fiveHour else {
                Issue.record("no five-hour meter at \(used)")
                continue
            }
            let expected: StatusMark.Kind? =
                used < 80
                ? nil
                : used < 95 ? .warning : (used * 10).rounded() >= 1000 ? .limitReached : .nearLimit
            #expect(MeterLine.mark(for: five) == expected, "\(used)")
            #expect(MeterLine.mark(for: five) == MeterLine.mark(for: m.all), "\(used)")
        }
    }

    /// A normal, a warning and a critical five-hour bar, fresh and stale, light and dark: the bar
    /// and its mark are drawn at full strength, hold 3:1 on every measured surface and on their
    /// track, and sit above the All models bar.
    @MainActor @Test func theFiveHourBarAndMarkHoldTheirFloorsAboveAllModels() throws {
        for (mode, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let tokens = try ColorSchemeTests.palette(mode)
            let accent = try ColorSchemeTests.token(tokens, "accent", "\(mode)")
            let track = try ColorSchemeTests.token(tokens, "track", "\(mode)")
            for stale in [false, true] {
                for (name, used) in [("accent", 20.0), ("warn", 85.0), ("crit", 97.0)] {
                    let token = try ColorSchemeTests.token(tokens, name, "\(mode)")
                    let what = "\(mode) \(stale ? "stale" : "fresh") \(name)"
                    // The weekly bar is normal, so a warning or critical color is the five-hour's.
                    let picture = try Self.picture(
                        Self.account(five: used, weekly: 41, stale: stale), scheme)
                    let alpha = picture.strongest(token)
                    #expect(alpha >= 0.99, "\(what) drawn at \(alpha)")
                    let bar = RGBA(r: token.r, g: token.g, b: token.b, a: alpha)
                    let groove = RGBA(r: track.r, g: track.g, b: track.b, a: track.a * alpha)
                    for surface in try LookContrastTests.allSurfaces(mode) {
                        let s = surface.color
                        for (under, on) in [(s, "the surface"), (groove.over(s), "its track")] {
                            let ratio = RGBA.contrast(bar.over(under), under)
                            #expect(
                                ratio >= 3 * LookContrastTests.headroom,
                                "\(what) on \(on) over \(surface.name): \(ratio)")
                        }
                    }
                    if name == "accent" {
                        #expect(picture.box(of: token, from: Self.column) == nil, "\(what)")
                        continue
                    }
                    let mark = try #require(picture.box(of: token, from: Self.column), "\(what)")
                    let allBar = try #require(picture.box(of: accent, from: 0), "\(what)")
                    #expect(mark.maxY < allBar.minY, "\(what): the mark is not above All models")
                }
            }
        }
    }

    /// With the five-hour bar normal and the weekly one critical, the critical mark sits below
    /// the five-hour bar: the five-hour line is the first one.
    @MainActor @Test func theFiveHourLineIsTheFirstMeterLine() throws {
        for (mode, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let tokens = try ColorSchemeTests.palette(mode)
            let accent = try ColorSchemeTests.token(tokens, "accent", "\(mode)")
            let crit = try ColorSchemeTests.token(tokens, "crit", "\(mode)")
            let picture = try Self.picture(
                Self.account(five: 20, weekly: 97, stale: false), scheme)
            let fiveBar = try #require(picture.box(of: accent, from: 0), "\(mode)")
            let mark = try #require(picture.box(of: crit, from: Self.column), "\(mode)")
            #expect(fiveBar.maxY < mark.minY, "\(mode): five-hour bar \(fiveBar), mark \(mark)")
        }
    }

    /// The one row of `account`, read as a view value.
    @MainActor static func body(_ account: String, copy: @escaping (String) -> Void = { _ in })
        throws -> Any
    {
        RowView(
            model: try #require(try models(status([account])).first), palette: .light, copy: copy
        ).body
    }

    /// The line of words in the code, so it holds on every system: the words where the meter would
    /// be, then, with the advice, a Copy button for its command, with the date the advice counts
    /// from as the line's help tag and the button's hint.
    static func expectWordsInTheCode() throws {
        let row = ColorSchemeTests.folded(try AppSurfaceTests.source("RowView.swift"))
        #expect(
            row.contains(
                "if let note = m.noFiveHour { fiveHourNote(note) } ForEach(m.ordered, id: \\.name)")
        )
        let line = try #require(
            AppSurfaceTests.block(after: "private func fiveHourNote(", in: row))
        #expect(
            line
                == #"{ HStack(spacing: 8) { Text(note).font(.ui(11)).foregroundStyle(palette.text2).opacity(dim) Spacer(minLength: 0) if let hint = model.fiveHourHint { CopyChip(text: hint.command, what: "command", copy: copy, outlined: true) .accessibilityHint(hint.rowText) } } .help(model.fiveHourHint?.rowText ?? "") }"#
        )
    }

    /// With no five-hour use reported the words stand where the meter would be, over the All
    /// models bar, which keeps its place; with the setting they say there is no limit. A row with
    /// the meter has no words, the setting or not. The model, the code and the picture prove it on
    /// every system; the built line is read on macOS 27 and later.
    @MainActor @Test func aRowWithNoFiveHourMeterSaysWhyInTheMetersPlace() throws {
        try Self.expectWordsInTheCode()
        let reported = Self.account(five: 20, weekly: 41, stale: false)
        let missing = Self.account(five: nil, weekly: 41, stale: false)
        func set(_ account: String) -> String {
            account.replacingOccurrences(
                of: #""state": "ok","#, with: #""state": "ok", "noLimit": ["five_hour"],"#)
        }
        let use = "No 5-hour use reported"
        let limit = "No 5-hour limit"
        let cases: [(account: String, words: String?)] = [
            (reported, nil), (missing, use), (set(missing), limit), (set(reported), nil),
        ]
        for (account, words) in cases {
            let model = try #require(try Self.models(Self.status([account])).first)
            guard case .meters(let meters) = model.body else {
                Issue.record("the row draws no meters")
                continue
            }
            #expect(meters.noFiveHour == words)
            // Below macOS 27 the tree readers cannot follow the line's help tag.
            if #available(macOS 27, *) {
                let texts = ViewTree.texts(in: try Self.body(account))
                #expect(
                    texts.filter { $0.contains("5-hour") } == (words.map { [$0] } ?? []),
                    "\(texts)")
            }
        }
        for (mode, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let accent = try ColorSchemeTests.token(
                try ColorSchemeTests.palette(mode), "accent", mode)
            let with = try Self.picture(reported, scheme)
            let without = try Self.picture(missing, scheme)
            let both = try #require(with.box(of: accent, from: 0), "\(mode)")
            let one = try #require(without.box(of: accent, from: 0), "\(mode)")
            // At 2x: the box of the two bars ends where the one bar does and starts a line higher.
            #expect(abs(both.maxY - one.maxY) <= 8, "\(mode): \(both) \(one)")
            #expect(one.minY - both.minY >= 20, "\(mode): \(both) \(one)")
        }
    }

    /// With the advice, the one line of words ends with a Copy button for exactly the advised
    /// command, and the help tag and the button's hint keep the date the advice counts from. The
    /// model and the code prove it on every system; the built line is read on macOS 27 and later.
    @MainActor @Test(.localZone("America/Los_Angeles"))
    func theAdviceAddsACopyButtonToTheWordsAndNoSecondLine() throws {
        try Self.expectWordsInTheCode()
        final class Copied { var made: [String] = [] }
        let copied = Copied()
        let advised = SignInRowLookTests.account(level: nil, suggestion: true, warning: false)
        let plain = SignInRowLookTests.account(level: nil, suggestion: false, warning: false)
        let since = "No 5-hour limit seen since Nov 20"
        let command = "agent-balancer config set lab no-limit five_hour"
        let given = try [advised, plain].map {
            try #require(try Self.models(Self.status([$0])).first).fiveHourHint
        }
        #expect(given[0]?.rowText == since && given[0]?.command == command && given[1] == nil)
        let grown =
            SignInRowLookTests.height(try SignInRowLookTests.row(advised))
            - SignInRowLookTests.height(try SignInRowLookTests.row(plain))
        #expect(grown <= 8, "\(grown)")
        // Below macOS 27 the tree readers cannot follow a help tag or a hint.
        guard #available(macOS 27, *) else { return }
        let body = try Self.body(advised) { copied.made.append($0) }
        // The date is the help tag's text, never a line of its own.
        #expect(
            ViewTree.texts(in: body).filter { $0.contains("5-hour") && $0 != since }
                == ["No 5-hour use reported"])
        let chips = ViewTree.all(CopyChip.self, in: body)
        try #require(chips.count == 1)
        chips[0].copy(chips[0].text)
        #expect(copied.made == [command])
        #expect(ViewTree.all(CopyChip.self, in: try Self.body(plain)).isEmpty)
        #expect(TipMarkTests.helpTags(in: body).contains([since]))
        let hint = try #require(TipMarkTests.entryKey(Color.clear.accessibilityHint("x")))
        #expect(
            TipMarkTests.accessibility(in: body).filter { $0.key == hint }.flatMap(\.texts)
                .contains(since))
    }

    /// The words take the meter's line, so only the Fable meter makes the row taller.
    @MainActor @Test func theWordsTakeTheMetersLineAndFableAddsOne() throws {
        func height(five: Double?, fable: Bool) throws -> Int {
            let model = try #require(
                try Self.models(
                    Self.status(
                        [Self.account(five: five, weekly: 41, stale: false, fable: fable)],
                        showFable: fable)
                ).first)
            let view = RowView(model: model, palette: Palette.of(.light), copy: { _ in })
                .frame(width: MenuMetrics.width - 28)
            return Int(NSHostingView(rootView: view).fittingSize.height)
        }
        let one = try height(five: nil, fable: false)
        let two = try height(five: 20, fable: false)
        let three = try height(five: 20, fable: true)
        #expect(abs(two - one) <= 4, "\(one) and \(two)")
        #expect(three - two >= 14 && three - two <= 24, "step \(three - two)")
    }

    /// The meter views are drawn in the order `MetersModel.ordered` holds, five hours, All models,
    /// Fable, and the five-hour meter is a MeterLine like the others, so it is spoken by its bar
    /// and silent in its texts.
    @Test func theRowDrawsItsMetersInTheModelsOrderThroughOneMeterLine() throws {
        try Self.expectWordsInTheCode()
        let row = ColorSchemeTests.folded(try AppSurfaceTests.source("RowView.swift"))
        #expect(row.components(separatedBy: "MeterLine(").count - 1 == 1)
        let meter = try AppSurfaceTests.source("Meter.swift")
        let bar = try #require(AppSurfaceTests.block(after: "struct MeterBar: View", in: meter))
        #expect(bar.contains(".accessibilityLabel(model.accessibilityLabel)"))
        #expect(!row.contains("m.fiveHour?."))
    }
}
