import ArgumentParser
import Core
import Foundation

struct LogoutCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "logout",
        abstract: "Sign a Codex folder account out with Codex's own logout.",
        discussion:
            "It runs `codex logout` in the account's own folder and keeps the account, which counts as not read until a refresh reads it again. What Codex prints is not shown."
    )

    @Argument(help: "The label of a Codex folder account.") var label: String

    func run() throws {
        let context = try ToolContext.current()
        // A vendor program never starts in a chat shell.
        try Shared.requireOwnTerminal(context)
        let config = try ConfigStore(context: context).loadRequired()
        guard let account = config.account(label) else {
            throw ToolError("No account is labelled '\(Display.safe(label))'.")
        }
        guard account.resolvedEngine == Engine.codex, account.kind == Kind.folder else {
            throw ToolError(
                account.resolvedEngine == Engine.codex
                    ? "'\(Display.safe(label))' uses Codex's own folder. Sign it out with `codex logout` in Terminal."
                    : "logout is for a Codex folder account. '\(Display.safe(label))' is a Claude Code account."
            )
        }
        let safe = Display.safe(label, limit: 32)
        let done = CodexSignIn.logout(
            context: context, account: account, runner: CodexRunner(context: context))
        Shared.rebuildStatus(context)
        var failed = false
        if case .notSignedOut(let why) = done.signOut {
            print("Error: Codex did not sign '\(safe)' out: " + why)
            failed = true
        }
        if let left = done.readingLeft {
            print("Error: The stored reading of '\(safe)' could not be deleted. " + left)
            failed = true
        }
        if failed { throw ExitCode.failure }
        print(
            "Codex signed '\(safe)' out. The account stays; sign it in again with `agent-balancer login \(label)`."
        )
    }
}
