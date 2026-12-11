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
        ("agent-balancer init", "Copy the command that registers the signed-in account"),
        ("agent-balancer add ", "Copy the command that adds an account"),
        ("agent-balancer add <label>", "Copy the command that adds an account"),
        ("agent-balancer login ", "Copy the command that signs in an account"),
        ("agent-balancer login <label>", "Copy the command that signs in an account"),
        // Add main role runs this one in the window, so no Copy speaks for it.
        (
            "agent-balancer config set-main <label>",
            "Copy the command agent-balancer config set-main <label>"
        ),
        // A main account's Role row shows this one, which only Terminal runs.
        (
            "agent-balancer config clear-main lab",
            "Copy the command that removes the main role from lab"
        ),
        (
            "agent-balancer config clear-main -x",
            "Copy the command agent-balancer config clear-main -x"
        ),
        (
            "agent-balancer config clear-main lab extra",
            "Copy the command agent-balancer config clear-main lab extra"
        ),
        ("agent-balancer add lab", "Copy the command that adds lab"),
        ("agent-balancer init --label lab", "Copy the command agent-balancer init --label lab"),
    ]

    /// The setup commands that take a label, and what each says with its label left out.
    nonisolated static let forAnAccount: [(String, String)] = [
        ("agent-balancer add", "Copy the command that adds an account"),
        ("agent-balancer login", "Copy the command that signs in an account"),
    ]

    /// Only the stem with one space, or with the placeholder, speaks for an account; the stem
    /// alone, a second space, a trailing space after the placeholder or a real label do not.
    @Test(arguments: forAnAccount) func aCommandLeftWithoutItsLabelSaysItActsOnAnAccount(
        stem: String, spoken: String
    ) {
        let endings: [(String, Bool)] = [
            ("", false), (" ", true), ("  ", false), (" <label>", true), (" <label> ", false),
            (" <label", false), (" lab", false), (" lab ", false),
        ]
        for (ending, forAccount) in endings {
            let command = stem + ending
            #expect((CopyLabel.command(command) == spoken) == forAccount, "\"\(command)\"")
        }
    }

    /// The setup's one command copies as shown and says what it does.
    @Test func theSetupCommandCopiesAsShownAndSaysWhatItDoes() throws {
        let command = SetupChecklist.first.command
        #expect(command.copied == "agent-balancer init" && command.shown == command.copied)
        let chip = CopyChip(text: command.copied, what: "command", copy: { _ in })
        #expect(chip.spoken == "Copy the command that registers the signed-in account")
        #expect(CopyLabel.command(command.shown) == chip.spoken)
    }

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
