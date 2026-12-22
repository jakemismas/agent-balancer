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

// Files the tool makes are private to the user.
umask(0o077)
AgentBalancer.main()
