import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// On a row that also has a sign-in line, the five-hour hint or the Fable meter, the end badge
/// still draws its warning triangle for an end within 3 days and none for one a year out.
@Suite struct EndBadgeRowLinesLookTests {
    /// One folder row with this end, the sign-in line at `level`, the hint and a Fable reading
    /// when asked, under this Fable setting, drawn as the menu draws it at 2x, from the render
    /// scenes' clock.
    @MainActor static func picture(
        endsAt: String, level: String?, hint: Bool, showFable: Bool = false, fable: Bool = false,
        _ scheme: ColorScheme
    ) throws -> PNGPixels {
        let sign =
            level.map {
                """
                "signIn": { "endsAt": "2026-11-20T00:00:00Z", "latestEndsAt": null,
                  "endsSource": "auth-text", "level": "\($0)", "command": "agent-balancer login lab" },
                "warnings": [ { "code": "login_expiring", "text": "Login expires Nov 20." } ],
                """
            } ?? ""
        let suggestion =
            hint
            ? """
            "fiveHourSuggestion": { "since": "2026-11-01T20:00:00Z",
              "command": "agent-balancer config set lab no-limit five_hour" },
            """ : ""
        let reading =
            fable
            ? #""fable": { "usedPercent": 31.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },"#
            : ""
        let status = """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
              "settings": { "showFable": \(showFable) },
              "next": { "all": { "label": null, "reason": "No account has room." },
                        "fable": { "label": null, "reason": "No account has room." } },
              "accounts": [
                { "label": "lab", "email": "lab@example.com", "role": "pool", "kind": "folder",
                  "state": "ok", "endsAt": "\(endsAt)", \(sign) \(suggestion) \(reading)
                  "weekly": { "usedPercent": 41.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
                  "readingsAge": 60, "inUse": { "count": 0, "sessions": [] } } ] }
            """
        guard case .accounts(let accounts) = RenderScenes.screen(status),
            let model = accounts.rows.first
        else { throw PNGPixels.Unreadable(description: "not one row") }
        guard case .meters(let meters) = model.body, (meters.fable != nil) == (showFable && fable)
        else { throw PNGPixels.Unreadable(description: "the Fable meter is not as asked") }
        let view = RowView(model: model, palette: Palette.of(scheme), copy: { _ in })
            .frame(width: MenuMetrics.width - 28).padding(14).environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return try PNGPixels(try #require(renderer.cgImage))
    }

    /// Whether an opaque pixel on one of `rows` is drawn in `color`, read without its alpha.
    static func drawn(_ color: RGBA, in picture: PNGPixels, rows: ClosedRange<Int>) -> Bool {
        for y in rows where y >= 0 && y < picture.height {
            for x in 0..<picture.width {
                let c = picture.color(x, y)
                guard c.a >= 0.99 else { continue }
                if RGBA(r: c.r / c.a, g: c.g / c.a, b: c.b / c.a).isNear(color) { return true }
            }
        }
        return false
    }

    /// The badge's line is found from a row whose one warning triangle is the badge's, so a
    /// warning-level sign-in line's own triangle further down never counts.
    @MainActor @Test func theBadgesTriangleFollowsTheEndBesideALineTheHintOrFable() throws {
        let rows: [(level: String?, hint: Bool, showFable: Bool, fable: Bool)] = [
            ("notice", false, false, false), ("warning", false, false, false),
            ("error", false, false, false), (nil, true, false, false),
            ("warning", true, false, false),
            // The Fable setting on with a reading draws the meter; on with none, or off with one,
            // draws none.
            (nil, false, true, true), (nil, false, true, false), (nil, false, false, true),
            ("warning", true, true, true),
        ]
        for (mode, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let warn = try ColorSchemeTests.token(try ColorSchemeTests.palette(mode), "warn", mode)
            let alone = try Self.picture(endsAt: "2026-11-11", level: nil, hint: false, scheme)
            let badge = try #require(alone.box(of: warn, from: 0), "\(mode) no badge triangle")
            let line = badge.minY...badge.maxY
            for (ends, near) in [("2026-11-11", true), ("2027-11-20", false)] {
                for row in rows {
                    let picture = try Self.picture(
                        endsAt: ends, level: row.level, hint: row.hint, showFable: row.showFable,
                        fable: row.fable, scheme)
                    let what =
                        "\(mode) \(ends) \(row.level ?? "no line") \(row.hint ? "hint" : "no hint")"
                        + " Fable \(row.showFable ? "shown" : "hidden")"
                        + (row.fable ? " with a reading" : " with no reading")
                    #expect(
                        Self.drawn(warn, in: picture, rows: line) == near, Comment(rawValue: what))
                }
            }
        }
    }
}
