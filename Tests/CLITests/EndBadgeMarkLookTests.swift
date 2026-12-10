import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// The end badge draws its warning triangle for an end within 3 days and none for one further out.
@Suite struct EndBadgeMarkLookTests {
    /// One row with this end, drawn as the menu draws it at 2x, from the render scenes' clock.
    @MainActor static func picture(endsAt: String, _ scheme: ColorScheme) throws -> PNGPixels {
        let status = """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
              "next": { "all": { "label": null, "reason": "No account has room." },
                        "fable": { "label": null, "reason": "No account has room." } },
              "accounts": [
                { "label": "lab", "email": "lab@example.com", "role": "pool", "state": "ok",
                  "endsAt": "\(endsAt)",
                  "weekly": { "usedPercent": 41.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
                  "readingsAge": 60, "inUse": { "count": 0, "sessions": [] } } ] }
            """
        guard case .accounts(let accounts) = RenderScenes.screen(status),
            let model = accounts.rows.first
        else { throw PNGPixels.Unreadable(description: "not one row") }
        let view = RowView(model: model, palette: Palette.of(scheme), copy: { _ in })
            .frame(width: MenuMetrics.width - 28).padding(14).environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return try PNGPixels(try #require(renderer.cgImage))
    }

    @MainActor @Test func theTriangleDrawsForANearEndOnly() throws {
        for (mode, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let warn = try ColorSchemeTests.token(try ColorSchemeTests.palette(mode), "warn", mode)
            let near = try Self.picture(endsAt: "2026-11-11", scheme)
            #expect(
                near.box(of: warn, from: 0) != nil, "\(mode) an end in 2 days draws no triangle")
            for far in ["2026-11-16", "2027-11-20"] {
                let picture = try Self.picture(endsAt: far, scheme)
                #expect(picture.box(of: warn, from: 0) == nil, "\(mode) \(far) draws a triangle")
            }
        }
    }
}
