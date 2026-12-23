import ArgumentParser
import Core
import Foundation

struct AgentBalancer: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "agent-balancer",
        abstract: "Spread Claude Code work across your subscription accounts.",
        // The second line is the interface the menu app checks (docs/CONTRACT.md).
        version: ToolInterface.versionText,
        subcommands: [
            InitCommand.self, DoctorCommand.self, ConfigCommand.self, LinkCommand.self,
            UnlinkCommand.self, VerifyCommand.self, ShareSessionsCommand.self,
            RefreshCommand.self, PickCommand.self, StatusCommand.self, EventsCommand.self,
            HistoryCommand.self, AddCommand.self, LoginCommand.self, LogoutCommand.self,
            RemoveCommand.self,
            RunCommand.self, UninstallCommand.self, SignInCheckCommand.self,
            SignInNotedCommand.self, MCPCommand.self, TrustCommand.self,
        ]
    )
}

// Files the tool makes are private to the user; a session it starts keeps the person's own mask.
PersonsMask.record(umask(0o077))

// A word that the parser rejects can be a token pasted in the wrong place, so its message is
// cut like every other text the tool prints. Help, version and every other message go on as the
// parser's main() sends them.
let parsedCommand: ParsableCommand
do {
    parsedCommand = try AgentBalancer.parseAsRoot()
} catch {
    let message = AgentBalancer.message(for: error)
    let cut = Scrubber.tokenPass(message)
    // Only a message that held a token is replaced, so every other one keeps its own usage text.
    guard cut != message else { AgentBalancer.exit(withError: error) }
    AgentBalancer.exit(withError: ValidationError(cut))
}
do {
    var command = parsedCommand
    try command.run()
    AgentBalancer.exit()
} catch {
    AgentBalancer.exit(withError: error)
}
