import Core
import Foundation
import Testing

@testable import AgentBalancerBar

/// The render scenes of the menu by engine: each engine's section, the Expiring soon lines and
/// an unreadable Codex row, from made-up accounts and example.com addresses only.
@Suite(.localZone("America/Los_Angeles")) struct MenuEngineScenesTests {
    static let fixtureLabels: Set<String> = ["main", "personal", "lab", "spare-a", "spare-b"]

    @MainActor static func accounts(_ json: String) -> AccountsScreen? {
        guard case .accounts(let a) = RenderScenes.screen(json) else { return nil }
        return a
    }

    @MainActor @Test func theEngineScenesShowEachEngineWithMadeUpAccountsOnly() throws {
        let grouped = try #require(Self.accounts(RenderScenes.engines))
        #expect(grouped.sections.map(\.title) == ["Claude", "Codex"])
        #expect(grouped.sections.map(\.ageText) == ["Read 10 min ago", "Read 42 min ago"])
        #expect(
            grouped.expiring == [
                "Codex spare-a: 60% of this week resets in 5 h",
                "Claude personal: 53% of this week resets in 20 h",
            ])
        let unread = try #require(Self.accounts(RenderScenes.enginesUnread))
        guard case .error(let e) = unread.sections.last?.rows.first?.body else {
            Issue.record("the unread Codex row shows no reason")
            return
        }
        #expect(e.title == "No reading" && e.steps.command == "agent-balancer refresh")
        let rows = (grouped.sections + unread.sections).flatMap(\.rows)
        #expect(Set(rows.map(\.label)).isSubset(of: Self.fixtureLabels))
        #expect(rows.compactMap(\.email).allSatisfy { $0.hasSuffix("@example.com") })
        for json in [RenderScenes.engines, RenderScenes.enginesUnread] {
            let mails = json.split(whereSeparator: { $0 == "\"" }).filter { $0.contains("@") }
            #expect(mails.allSatisfy { $0.hasSuffix("@example.com") })
        }
    }

    /// The scenes of Claude alone keep drawing the menu they always drew: no section header and
    /// no Expiring soon line.
    @MainActor @Test func theClaudeOnlyScenesDrawNoSectionAndNoExpiringLine() throws {
        for json in [
            RenderScenes.sample, RenderScenes.moreStates, RenderScenes.mainAlone,
            ReadmeScenes.hero, ReadmeScenes.menu,
        ] {
            let a = try #require(Self.accounts(json))
            #expect(a.sections.isEmpty && a.expiring.isEmpty)
        }
    }
}
