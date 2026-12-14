import ArgumentParser
import Core
import Foundation

struct SignInCheckCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "signin-check",
        abstract: "Re-check when every account's sign-in ends. Starts no usage probe.",
        discussion:
            "Runs `claude auth status` for each login and folder account, recomputes each token account's estimated end, and updates the status. A usage probe is never started."
    )

    func run() throws {
        let started = Date()
        let context = try ToolContext.current()
        let config = try ConfigStore(context: context).loadRequired()
        // The menu ends this command with the terminate signal; its children end first.
        TerminateGate.shared.install()
        var observations = StatusObservations()
        var failures: [String: String] = [:]
        var signedOut: Set<String> = []
        let runner = ClaudeRunner(context: context)
        let now = Date()
        // The checks share one end, earlier than the menu's, so the rebuild below still runs.
        let end = CommandDeadline.end(
            context: context, started: started, seconds: CommandDeadline.signInCheckSeconds)
        ChildDeadline.within(until: end) {
            for account in config.accounts where Kind.signInChecked.contains(account.kind) {
                guard let handler = AccountKinds.handler(for: account.kind) else { continue }
                guard Date() < end else {
                    failures[account.label] = "the deadline passed before this check started."
                    continue
                }
                let check = handler.check(account: account, runner: runner, now: now)
                let observation = AuthObservation(check)
                observations.auth[account.label] = observation
                if let why = SignInCheckReport.failure(observation) {
                    failures[account.label] = why
                } else if SignInCheckReport.signedOut(observation) {
                    signedOut.insert(account.label)
                }
            }
        }
        guard let document = try StatusBuilder.rebuild(context: context, observations: observations)
        else { throw ToolError("status busy: another command is updating the status. Try again.") }
        Self.printLines(document, failures: failures, signedOut: signedOut)
        let code = SignInCheckReport.exitCode(failedCount: failures.count)
        if code != 0 { throw ExitCode(code) }
    }

    /// One line per account. An account whose check failed says so and why; what is stored is
    /// named as an earlier check's result, never as a fresh one.
    static func printLines(
        _ document: StatusDocument, failures: [String: String] = [:],
        signedOut: Set<String> = []
    ) {
        if document.accounts.isEmpty { print("No accounts are set up.") }
        for a in document.accounts {
            let name = Display.safe(a.label)
            let stored = a.signIn.map { stateText($0) }
            if let why = failures[a.label] {
                var line = "\(name): sign-in check failed: \(why)"
                if !line.hasSuffix(".") { line += "." }
                line +=
                    stored.map { " Not checked now. Stored from an earlier check: \($0)." }
                    ?? " Not checked now. No earlier sign-in end is stored."
                print(line)
                continue
            }
            if signedOut.contains(a.label) {
                let command = a.signIn?.command ?? SignIn.command(kind: a.kind, label: a.label)
                print("\(name): signed out, sign-in error. Run `\(Display.safe(command))`.")
                continue
            }
            guard let sign = a.signIn else {
                print("\(name): no sign-in end known")
                continue
            }
            var line = "\(name): \(stateText(sign))"
            if let command = sign.command { line += ". Run `\(Display.safe(command))`." }
            print(line)
        }
    }

    static func stateText(_ sign: SignInStatus) -> String {
        var text = "sign-in \(Display.safe(sign.level))"
        if let ends = sign.endsAt {
            text += ", ends \(day(ends))"
            if let latest = sign.latestEndsAt { text += " to \(day(latest))" }
        }
        return text
    }

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }
}
