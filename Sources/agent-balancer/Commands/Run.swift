import ArgumentParser
import Core
import Foundation

struct RunCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "run",
        abstract:
            "Start Claude Code or Codex on one account. Claude Code gets that account's launch file."
    )

    @Flag(name: .customLong("print-command"), help: "Print the launch line and start nothing.")
    var printCommand = false

    @Argument(help: "The label of the account.") var label: String

    @Argument(
        parsing: .postTerminator, help: "Arguments for claude, after a double dash.")
    var arguments: [String] = []

    func run() throws {
        let context = try ToolContext.current()
        let service = PickService(context: context)
        // A chat shell gets the line to type in your own terminal and nothing else: no launch file,
        // no lease, no token read and no session, with or without --print-command.
        if context.inChatShell {
            print(try service.chatShellLine(label: label, arguments: arguments))
            throw ToolError(Messages.chatShellRefusal)
        }
        let launch = try service.prepareRun(
            label: label, arguments: arguments, printOnly: printCommand)

        if printCommand {
            print(launch.line)
            return
        }
        // The session shares this output, so nothing is added to one that a program reads.
        if let line = launch.trustLine, isatty(STDOUT_FILENO) != 0 { print(line) }
        let status: Int32
        do {
            if launch.program == .codex {
                status = try service.launchCodex(launch)
            } else {
                status = try ProviderSeam.make(context: context).runner.launchAttached(
                    arguments: launch.arguments, configDir: launch.configDir)
            }
        } catch {
            throw service.abandoned(launch, after: error)
        }
        // Codex is read again once its session ends, so a limit it reached is recorded.
        if launch.program == .codex, let line = service.afterCodexRun(label: launch.label) {
            print(line)
        }
        if status != 0 { throw ExitCode(status) }
    }
}
