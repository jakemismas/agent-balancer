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

    @Flag(
        name: .customLong("report-limit"),
        help:
            "After the program ends, read the account's usage once and tell on standard error whether a limit is hit. Exits 75 on a hit."
    )
    var reportLimit = false

    @Argument(help: "The label of the account.") var label: String

    @Argument(
        parsing: .postTerminator, help: "Arguments for claude, after a double dash.")
    var arguments: [String] = []

    func run() throws {
        let context = try ToolContext.current()
        let service = PickService(context: context)
        if reportLimit && printCommand { throw ToolError(LimitReport.refusedWithPrintCommand) }
        // A chat shell gets the line to type in your own terminal and nothing else: no launch file,
        // no lease, no token read and no session, with or without --print-command.
        if context.inChatShell {
            print(
                try service.chatShellLine(
                    label: label, arguments: arguments, reportLimit: reportLimit))
            throw ToolError(Messages.chatShellRefusal)
        }
        if reportLimit { try service.checkReportable(label: label) }
        let launch = try service.prepareRun(
            label: label, arguments: arguments, printOnly: printCommand)

        if printCommand {
            print(launch.line)
            return
        }
        // The session shares this output, so nothing is added to one that a program reads.
        if let line = launch.trustLine, isatty(STDOUT_FILENO) != 0 { print(line) }
        // The program never outlives the tool when it is told to end.
        let ends = reportLimit ? ProgramEnds.begin() : nil
        let status: Int32
        do {
            if launch.program == .codex {
                status = try service.launchCodex(launch)
            } else {
                status = try ProviderSeam.make(context: context).runner.launchAttached(
                    arguments: launch.arguments, configDir: launch.configDir)
            }
        } catch {
            ends?.finish()
            throw service.abandoned(launch, after: error)
        }
        ends?.finish()
        if reportLimit {
            // Standard output is the program's own, so the report is one line on standard error.
            let report = service.limitReport(for: launch, programStatus: status)
            report.emit()
            if report.exitStatus != 0 { throw ExitCode(report.exitStatus) }
            return
        }
        // Codex is read again once its session ends, so a limit it reached is recorded.
        if launch.program == .codex, let line = service.afterCodexRun(label: launch.label) {
            print(line)
        }
        if status != 0 { throw ExitCode(status) }
    }
}
