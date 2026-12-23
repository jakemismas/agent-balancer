import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// The panel's width and its percentage column, measured: every reset line the app formats fits
/// on one line, and every bar ends one gap before a column as wide as the widest value text. The
/// reset lines are written in one zone, bound to each test's task.
@MainActor
@Suite(.serialized, .localZone("America/Los_Angeles")) struct MenuWidthTests {
    /// The room a reset line keeps spare, for a system font that measures a little wider.
    static let slack: CGFloat = 4

    /// The room the percentage column keeps spare past its widest text, for the same reason.
    static let valueSlack: CGFloat = 2

    /// The width the rows get: the panel less its two margins.
    static let rowWidth = MenuMetrics.width - 2 * MenuMetrics.margin

    /// Every reset line with both meters over a week of minutes, the five-hour reset on another
    /// day than now, so it takes the long form with its weekday. A clock change can skip only an
    /// hour after midnight, never the widest times, which have two-digit hours.
    static func resetLines() throws -> [String] {
        let start = try #require(ISO8601DateFormatter().date(from: "2026-11-16T00:00:00Z"))
        let now = start.addingTimeInterval(-30 * 86_400)
        return try (0..<(7 * 1440)).map { minute in
            let date = start.addingTimeInterval(Double(minute) * 60)
            return try #require(MenuBuilder.resetText(five: date, weekly: date, now: now))
        }
    }

    /// A text's width in the reset line's font.
    static func width(_ text: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 10.5)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [.font: font]))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    /// The widest reset line, measured once for the tests that need it.
    static var widestFound: (text: String, width: CGFloat)?

    static func widestResetLine() throws -> (text: String, width: CGFloat) {
        if let found = widestFound { return found }
        var widest = ("", CGFloat(0))
        for line in Set(try resetLines()) {
            let width = Self.width(line)
            if width > widest.1 { widest = (line, width) }
        }
        widestFound = widest
        return widest
    }

    @Test func everyResetLineFitsOnOneLineAndThePanelIsSizedToTheLongest() throws {
        let lines = try Self.resetLines()
        // Each weekday shows in the long form, and so does each time of day.
        let days = Set(lines.compactMap { $0.split(separator: " ").dropFirst(3).first })
        #expect(days == ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], "\(days)")
        #expect(Set(lines).count >= 7 * 1440 - 60)
        let widest = try Self.widestResetLine()
        let room = Self.rowWidth - MenuMetrics.resetInset
        #expect(widest.width + Self.slack <= room, "\(widest.text): \(widest.width) in \(room)")
        // No wider than that line, its spare room and a point or two of rounding need.
        #expect(room - widest.width - Self.slack <= 2, "\(widest.width) in \(room)")
    }

    /// A row with the longest reset line, hosted at the panel's width, is exactly as tall as the
    /// same row with a short one: the long line never wraps, in either appearance.
    @Test func aRowWithTheLongestResetLineIsAsTallAsOneWithAShortOne() throws {
        let widest = try Self.widestResetLine()
        let rows = try FiveHourMeterLookTests.models(
            FiveHourMeterLookTests.status([
                FiveHourMeterLookTests.account(five: 30, weekly: 41, stale: false)
            ]))
        let model = try #require(rows.first)
        guard case .meters(let meters) = model.body else {
            Issue.record("not a row of meters")
            return
        }
        func height(_ reset: String, _ scheme: ColorScheme) -> CGFloat {
            var changed = meters
            changed.resetText = reset
            var row = model
            row.body = .meters(changed)
            let view = RowView(model: row, palette: Palette.of(scheme), copy: { _ in })
                .frame(width: Self.rowWidth).environment(\.colorScheme, scheme)
            return NSHostingView(rootView: view).fittingSize.height
        }
        for scheme in [ColorScheme.light, .dark] {
            let long = height(widest.text, scheme)
            let short = height("Resets Wed 9:00 AM", scheme)
            #expect(long == short, "\(scheme): \(long) against \(short) for \(widest.text)")
        }
    }

    /// One account per tenth of a percent, each with its All models meter and its Fable
    /// estimate, so every value text the menu can show is drawn once.
    static func everyValue() throws -> [MeterModel] {
        let accounts = (0...1000).map { tenth -> String in
            let used = Double(tenth) / 10
            return """
                { "label": "a\(tenth)", "role": "pool", "state": "ok",
                  "weekly": { "usedPercent": \(used), "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
                  "fable": { "usedPercent": null, "guaranteedLeftPercentOfCap": \(used), "source": "estimate" },
                  "readingsAge": 60 }
                """
        }
        let rows = try FiveHourMeterLookTests.models(
            FiveHourMeterLookTests.status(accounts, showFable: true))
        try #require(rows.count == 1001)
        return rows.flatMap { row -> [MeterModel] in
            guard case .meters(let m) = row.body else { return [] }
            return m.ordered
        }
    }

    /// The percentage column holds every value text with its mark and its spare room, and it is
    /// no wider than the widest of them needs.
    @Test func thePercentageColumnHoldsEveryValueAndIsSizedToTheWidest() throws {
        let meters = try Self.everyValue()
        #expect(meters.count == 2002)
        #expect(meters.contains { MeterLine.mark(for: $0) == .warning })
        #expect(meters.contains { MeterLine.mark(for: $0) == .nearLimit })
        #expect(meters.contains { MeterLine.mark(for: $0) == .limitReached })
        let room = MenuMetrics.valueColumn - Self.valueSlack
        var widest = (CGFloat(0), "")
        for meter in meters {
            let cell = MeterValue(model: meter, palette: Palette.light).fixedSize()
            let width = NSHostingView(rootView: cell).fittingSize.width
            #expect(width <= room, "\(meter.valueText): \(width) in \(room)")
            if width > widest.0 { widest = (width, meter.valueText) }
        }
        #expect(widest.1.hasPrefix("up to ") && widest.1.hasSuffix(" used (est.)"), "\(widest)")
        #expect(room - widest.0 <= 1, "\(widest) in \(room)")
    }

    /// A palette whose track is opaque blue, so a bar's whole length shows in a picture.
    static let tracked: Palette = {
        let p = Palette.light
        return Palette(
            accent: p.accent, accentFill: p.accentFill, onAccent: p.onAccent,
            onAccentSoft: p.onAccentSoft, track: Palette.rgb(0x0000FF), warn: p.warn,
            crit: p.crit, good: p.good, markInk: p.markInk,
            selectedRing: p.selectedRing, badgeBg: p.badgeBg, badgeMainBg: p.badgeMainBg,
            badgeMainInk: p.badgeMainInk, endsBg: p.endsBg)
    }()

    /// The last column, at 2x, that a meter line draws in left of its percentage column: the
    /// end of its bar, whose track is opaque blue here, so a bar that is not full still shows
    /// its length. A rounded end covers its last column only in part.
    static func barEnd(_ meter: MeterModel) throws -> Int {
        let line = MeterLine(model: meter, palette: tracked).frame(width: rowWidth)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: line)
        renderer.scale = 2
        let picture = try PNGPixels(try #require(renderer.cgImage))
        let column = 2 * Int(rowWidth - MenuMetrics.valueColumn)
        var end = -1
        for y in 0..<picture.height {
            for x in 0..<min(column, picture.width) where picture.color(x, y).a >= 0.5 {
                end = max(end, x)
            }
        }
        return end
    }

    /// Every meter kind, at the panel's width: each bar ends at one x, one gap before the
    /// percentage column, whatever its value, its mark or its text.
    @Test func everyBarEndsOneGapBeforeThePercentageColumn() throws {
        let meters = try Self.everyValue()
        func pick(_ text: String) throws -> MeterModel {
            try #require(meters.first { $0.valueText == text }, "\(text)")
        }
        let kinds = [
            try pick("4% used"), try pick("41% used"), try pick("85% used"),
            try pick("99.9% used"), try pick("100% used"), try pick("up to 100% used (est.)"),
            try pick("up to 99.9% used (est.)"), try pick("up to 0% used (est.)"),
        ]
        #expect(MeterLine.mark(for: kinds[2]) == .warning)
        #expect(MeterLine.mark(for: kinds[3]) == .nearLimit)
        #expect(MeterLine.mark(for: kinds[4]) == .limitReached)
        let expected = 2 * Int(Self.rowWidth - MenuMetrics.valueColumn - MenuMetrics.valueGap) - 1
        var ends: Set<Int> = []
        for meter in kinds {
            let end = try Self.barEnd(meter)
            ends.insert(end)
            #expect(end == expected, "\(meter.valueText): the bar ends at \(end), not \(expected)")
        }
        #expect(ends.count == 1, "\(ends)")
    }

    /// The lines a text breaks into at a width, in the problem text's font.
    static func lines(_ text: String, width: CGFloat) -> [String] {
        let attributed = NSAttributedString(
            string: text, attributes: [.font: NSFont.systemFont(ofSize: 11.5)])
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        let frame = CTFramesetterCreateFrame(
            setter, CFRange(location: 0, length: 0),
            CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 10_000), transform: nil), nil)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        return lines.map {
            let range = CTLineGetStringRange($0)
            return (text as NSString).substring(
                with: NSRange(location: range.location, length: range.length))
        }
    }

    /// The command name never breaks at its hyphen in a row's problem text, at any width, while the
    /// words the row copies and selects keep the real hyphen.
    @Test func aRowsProblemTextNeverBreaksTheCommandNameAtItsHyphen() {
        let sentences = [
            Messages.folderLoginRejected("spare-b"),
            "This account's folder is logged out. Run agent-balancer login spare-b in Terminal.",
        ]
        for sentence in sentences {
            let shown = RowView.problemText(sentence)
            var broken: [Double] = []
            for width in stride(from: 120.0, through: 330.0, by: 1.0) {
                for line in Self.lines(shown, width: CGFloat(width))
                where line.trimmingCharacters(in: .whitespaces).hasSuffix("agent-") {
                    broken.append(width)
                }
            }
            #expect(broken.isEmpty, "breaks at the hyphen at widths \(broken)")
            #expect(shown.replacingOccurrences(of: "\u{2011}", with: "-") == sentence)
        }
        #expect(RowView.problemText("Nothing to change.") == "Nothing to change.")
    }
}
