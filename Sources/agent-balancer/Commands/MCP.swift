import ArgumentParser
import Core
import Foundation

struct MCPCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mcp",
        abstract:
            "Serve the status and pick tools to an MCP client over standard input and output.")

    @Flag(
        name: .customLong("print-config"),
        help: "Print the setup lines for Claude Code and Codex. Writes nothing.")
    var printConfig = false

    func run() throws {
        let context = try ToolContext.current()
        if printConfig {
            print(MCPSetup.text(program: MCPSetup.program(context: context)), terminator: "")
            return
        }
        // A client may end the server with the terminate signal; a running pick's probes end first.
        TerminateGate.shared.install()
        // Standard output carries the replies and nothing else, each flushed as it is made.
        MCPServer(context: context).serve(MCPLineReader { getchar() }) { line in
            print(line)
            fflush(stdout)
        }
    }
}
