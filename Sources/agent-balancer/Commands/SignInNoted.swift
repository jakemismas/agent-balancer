import ArgumentParser
import Core
import Foundation

struct SignInNotedCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "signin-noted",
        abstract: "Record that the menu app gave a notice for a sign-in end of an account.",
        discussion:
            "Keeps the label and the end date in state/signin-notices.json so the menu app writes nothing itself. Runs no `claude` and reads no credential."
    )

    @Argument(help: "The label of the account.") var label: String

    @Option(
        name: .customLong("ends-at"),
        help: "The sign-in end the notice was given for, as an ISO 8601 instant.")
    var endsAt: String?

    static let usage = "Usage: signin-noted <label> --ends-at <ISO 8601 instant>"

    func run() throws {
        guard let text = endsAt, let end = SignInNoticeRecord.parseEndsAt(text) else {
            throw ToolError(Self.usage)
        }
        let context = try ToolContext.current()
        let noted = try SignInNoticeRecord.markNoticed(context: context, label: label, endsAt: end)
        print(
            "\(Display.safe(label)): sign-in notice recorded for \(SignInCheckCommand.day(noted)).")
    }
}
