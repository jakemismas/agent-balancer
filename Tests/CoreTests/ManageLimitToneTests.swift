import Foundation
import Testing

@testable import Core

/// The Manage accounts window reads the status's `limitedAtPercent` for its bars, as the menu
/// does, and reads it again when the file changes.
extension ManageViewModelTests {
    static func limitStatus(_ settings: String) -> String {
        """
        { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
          \(settings)
          "accounts": [ { "label": "main", "email": "main@example.com", "role": "main",
            "kind": "login", "fullLogin": true, "state": "ok",
            "fiveHour": { "usedPercent": 85, "resetsAt": "2026-11-10T01:00:00Z", "source": "probe" },
            "weekly": { "usedPercent": 85, "resetsAt": "2026-11-16T17:00:00Z", "source": "probe" } } ] }
        """
    }

    @Test @MainActor func thePanelsBarsFollowTheStatusLimit() throws {
        let cases: [(settings: String, limit: Double, tone: MeterTone)] = [
            (#""settings": { "showFable": false, "limitedAtPercent": 85 },"#, 85, .crit),
            (#""settings": { "showFable": false, "limitedAtPercent": 86 },"#, 86, .warn),
            (#""settings": { "showFable": false },"#, 95, .warn),
            ("", 95, .warn),
        ]
        for c in cases {
            let fake = try Fake(statusJson: Self.limitStatus(c.settings))
            let model = Self.model(fake)
            #expect(model.limitedAt == c.limit, "\(c.settings)")
            model.selection = "main"
            let panel = try #require(model.panel, "\(c.settings)")
            let tones = panel.usage.prefix(2).map { $0.meter?.tone }
            #expect(tones == [c.tone, c.tone], "\(c.settings)")
        }
    }

    @Test @MainActor func aRewrittenStatusChangesThePanelsBars() throws {
        let fake = try Fake(statusJson: Self.limitStatus(""))
        let model = Self.model(fake)
        model.windowOpened()
        model.selection = "main"
        #expect(model.panel?.usage.first?.meter?.tone == .warn)
        try fake.status(
            Self.limitStatus(#""settings": { "showFable": false, "limitedAtPercent": 85 },"#))
        model.statusMayHaveChanged()
        #expect(model.limitedAt == 85)
        #expect(model.panel?.usage.first?.meter?.tone == .crit)
        model.windowClosed()
    }
}
