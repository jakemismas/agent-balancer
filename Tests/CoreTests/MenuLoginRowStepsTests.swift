import Foundation
import Testing

@testable import Core

/// A login account is the default folder's own sign-in: its menu row shows no folder step, no
/// "Open Manage accounts" fix action and no `agent-balancer login <label>` step, which refuses a
/// login account. A folder row with the same codes keeps them.
@Suite struct MenuLoginRowStepsTests {
    static func row(kind: String, code: String) throws -> ErrorModel {
        let json = """
            { "schemaVersion": 1, "accounts": [ { "label": "main", "role": "main",
              "kind": "\(kind)", "state": "error", "error": { "code": "\(code)", "text": "Text." } } ] }
            """
        guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(json.utf8)) else {
            throw LoginRowError(text: "\(kind) \(code) did not load")
        }
        guard case .error(let model) = MenuBuilder.row(snapshot.accounts[0], staleAfter: 3600).body
        else { throw LoginRowError(text: "\(kind) \(code) is not an error row") }
        return model
    }

    struct LoginRowError: Error { var text: String }

    @Test func aLoginRowShowsOnlyStepsThatApplyToALoginAccount() throws {
        let rejected = try Self.row(kind: Kind.login, code: "login_rejected")
        #expect(!rejected.manageable)
        // The launcher picks an account for a bare `claude`, so the row gives the command that
        // signs in to the default folder itself.
        #expect(rejected.steps.command == "claude auth login")
        #expect(!rejected.steps.steps.joined(separator: " ").contains("agent-balancer login"))
        #expect(
            rejected.steps.steps == [
                "Open Terminal.", "Run the command below and sign in.", "Choose Refresh now.",
            ])

        let wrong = try Self.row(kind: Kind.login, code: "wrong_account")
        #expect(!wrong.steps.steps.contains(Messages.signExpectedBackIn))
        #expect(!wrong.steps.steps.joined(separator: " ").contains("relabel"))
        #expect(
            wrong.steps.steps == [
                "Open Terminal.", Messages.signExpectedBackInLogin, "Choose Refresh now.",
            ])
        #expect(
            Messages.signExpectedBackInLogin
                == "Run the command below and sign the expected account back in.")
        #expect(wrong.steps.command == "claude auth login")

        // A folder row keeps the fix action, the login command and its folder step.
        let folder = try Self.row(kind: Kind.folder, code: "login_rejected")
        #expect(folder.manageable && folder.steps.command == "agent-balancer login main")
        let folderWrong = try Self.row(kind: Kind.folder, code: "wrong_account")
        #expect(folderWrong.steps.steps.first == Messages.signExpectedBackIn)
        #expect(folderWrong.steps.command == "agent-balancer login main --browser")
    }

    /// The text of a wrong account and the step beside it name the one same command, and the head
    /// that `login` prints for its own failure names none.
    @Test func theWrongAccountTextAndItsStepNameOneCommand() throws {
        for kind in [Kind.login, Kind.folder] {
            let text = Messages.wrongAccount("main", kind: kind)
            let command = try Self.row(kind: kind, code: "wrong_account").steps.command
            #expect(text.contains("`" + (command ?? "none") + "`"), "\(kind): \(text)")
            #expect(text.hasPrefix(Messages.wrongAccountHead), "\(kind)")
        }
        #expect(!Messages.wrongAccountHead.contains("`"))
    }

    /// No text of a signed-out login account says to run `claude` alone: it opens on whichever
    /// account the launcher picks.
    @Test func noTextForASignedOutLoginAccountSaysToRunClaudeAlone() {
        let texts = [
            Messages.loginAccountRejected, Messages.signExpectedBackInLogin,
            Messages.initSignedOut, Messages.initSignedOutConfigDirSet,
        ]
        for text in texts {
            for bare in ["Run `claude`", "Start `claude`", "Run claude ", "with `claude`,"] {
                #expect(!text.contains(bare), "\(text)")
            }
        }
        #expect(Messages.loginAccountRejected.contains("`claude auth login`"))
        #expect(Messages.initSignedOut.contains("`claude auth login`"))
        #expect(Messages.initSignedOutConfigDirSet.contains("`claude auth login`"))
    }
}
