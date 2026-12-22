import ArgumentParser
import Core
import Foundation

struct TrustCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "trust",
        abstract: "Let your Claude Code accounts honor the trust you gave a folder on one of them.",
        subcommands: [Ensure.self]
    )

    struct Ensure: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "ensure",
            abstract:
                "Make an account trust the current folder when another of your accounts trusts it.",
            discussion:
                "It works in the folder you run it in and takes no path. Claude Code itself reports and records the trust, and the command exits 0 only when the account trusts the folder at the end. When no other account trusts the folder, it records nothing and exits 1: run `agent-balancer run <label>` in this folder once, for any of your accounts, and accept Claude Code's question. If it asks nothing there, a folder above it is already trusted; then start a `claude --bg` session when Claude Code is 2.1.281 or later: it checks trust itself."
        )

        @Argument(help: "The label of a Claude Code account.") var label: String

        func run() throws {
            let context = try ToolContext.current()
            let config = try ConfigStore(context: context).loadRequired()
            // A launcher ends this command with the terminate signal once it has waited long enough.
            TerminateGate.shared.install()
            let outcome = try TrustCarry(context: context, config: config).ensure(label)
            print(outcome.text(for: label))
        }
    }
}
