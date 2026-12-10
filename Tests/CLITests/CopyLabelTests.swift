import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// A Copy button for a command says what the command does, so VoiceOver does not read only
/// "Copy command".
@MainActor
@Suite struct CopyLabelTests {
    nonisolated static let cases: [(String, String)] = [
        (
            "agent-balancer config set lab no-limit five_hour",
            "Copy the command that sets no five-hour limit for lab"
        ),
        ("claude auth login", "Copy the command that signs in to Claude Code"),
        ("agent-balancer login lab", "Copy the command that signs in lab"),
        ("agent-balancer login lab --browser", "Copy the command that signs in lab"),
        ("agent-balancer link lab", "Copy the command that links lab"),
        ("agent-balancer remove lab", "Copy the command that removes lab"),
        ("agent-balancer run lab", "Copy the command that runs lab"),
        (
            "agent-balancer config set lab email <address>",
            "Copy the command that sets the email for lab"
        ),
        (
            "agent-balancer link --accept-source-change",
            "Copy the command that accepts the changed hooks of the default folder"
        ),
        (
            "agent-balancer link --accept-source-change --all",
            "Copy the command that accepts the changed hooks of every linked folder account"
        ),
        ("agent-balancer link --repair", "Copy the command agent-balancer link --repair"),
        ("agent-balancer login --browser", "Copy the command agent-balancer login --browser"),
        ("agent-balancer remove -x", "Copy the command agent-balancer remove -x"),
        ("agent-balancer run --all", "Copy the command agent-balancer run --all"),
        ("agent-balancer add -n", "Copy the command agent-balancer add -n"),
        (
            "agent-balancer config set -x no-limit five_hour",
            "Copy the command agent-balancer config set -x no-limit five_hour"
        ),
        ("something unknown", "Copy the command something unknown"),
    ]

    @Test(arguments: cases) func eachCommandIsSpokenByWhatItDoes(command: String, spoken: String) {
        #expect(CopyLabel.command(command) == spoken)
        let chip = CopyChip(text: command, what: "command", copy: { _ in })
        #expect(chip.spoken == spoken)
    }

    @Test func aChipForAPathStillNamesWhatItCopies() {
        let chip = CopyChip(text: "/tmp/x", what: "folder path", copy: { _ in })
        #expect(chip.spoken == "Copy folder path")
    }

    @Test func theRowsFiveHourAdviceChipSpeaksItsCommandForThatAccount() throws {
        let model = try SignInRowLookTests.row(
            SignInRowLookTests.account(level: nil, suggestion: true, warning: false))
        let hint = try #require(model.fiveHourHint)
        #expect(
            CopyLabel.command(hint.command)
                == "Copy the command that sets no five-hour limit for lab")
        let row = ColorSchemeTests.folded(try AppSurfaceTests.source("RowView.swift"))
        #expect(
            row.contains(
                "CopyChip(text: hint.command, what: \"command\", copy: copy, outlined: true)"))
    }

    @Test func everySignInStepAndManageCommandGoesThroughTheSpokenLabel() throws {
        // Every command chip reads its label from the command, none from a fixed phrase.
        for (path, text) in try AppSurfaceTests.appSources() {
            for line in text.components(separatedBy: "\n") where line.contains("CopyChip(text:") {
                #expect(
                    line.contains("what: \"command\"") || line.contains("what: \"folder path\""),
                    "\(path): \(line)")
            }
        }
    }
}
