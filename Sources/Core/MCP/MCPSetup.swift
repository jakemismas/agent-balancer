import Foundation

/// What `agent-balancer mcp --print-config` prints: the line that adds the server to Claude Code
/// and the block that adds it to Codex. A person runs or pastes them; the tool writes neither, so
/// no vendor's config file is ever changed by it.
public enum MCPSetup {
    /// The path the lines name: the first of the tool's fixed paths that holds it and passes the
    /// test of a binary, else Homebrew's path. A path whose tool is refused is passed over. No
    /// path is read from config or any file.
    public static func program(context: ToolContext) -> String {
        program(CLIRunner(context: context))
    }

    /// The first of `runner`'s paths whose tool passes the test, else Homebrew's.
    static func program(_ runner: CLIRunner) -> String {
        runner.firstPassing()?.path ?? CLIRunner.fixedPaths[0]
    }

    /// The setup text for the tool at `program`.
    public static func text(program: String) -> String {
        """
        # Claude Code: run this line in your own terminal.
        claude mcp add --scope user agent-balancer -- \(program) mcp
        # A folder account keeps its own list: run the line once more for each, with CLAUDE_CONFIG_DIR='<its folder>' in front.

        # Codex: add these lines to ~/.codex/config.toml yourself.
        [mcp_servers.agent-balancer]
        command = "\(program)"
        args = ["mcp"]

        """
    }
}
