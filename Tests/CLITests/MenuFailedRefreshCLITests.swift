import Foundation
import Testing

@testable import Core

/// Refresh now in the menu against the real tool, so the line the menu shows for a failed refresh
/// follows what `refresh` prints.
extension TokenAccountsCLITests {
    /// `main` is read first each time. Then `lab`, which has no token, fails, or the Fable check of
    /// `main` does.
    @Test(arguments: [
        (rejectsFable: false, shown: "lab: Error token_missing: "),
        (rejectsFable: true, shown: "main: fable Error login_rejected: "),
    ])
    @MainActor func theMenuShowsWhatFailedInARealRefresh(
        rejectsFable: Bool, shown: String
    ) async throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        if rejectsFable {
            try fableAnswers(cli, "auth_error.jsonl")
        } else {
            try addLab(cli)
        }
        let context = ToolContext(home: cli.home, ambient: [:])
        let controller = MenuController(
            context: context, runner: CLIRunner(context: context, candidates: [cli.exe]))
        await controller.refreshNow()
        guard case .failed(let line) = controller.refreshState else {
            Issue.record("\(controller.refreshState)")
            return
        }
        #expect(line.hasPrefix(shown), "\(line)")
        #expect(cli.read("state/readings/main.json").contains("\"usedPercent\""))
    }
}
