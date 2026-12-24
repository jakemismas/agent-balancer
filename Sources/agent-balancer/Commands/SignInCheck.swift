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
        let wasSetUp = ConfigStore(context: context).isSetUp
        // The menu ends this command with the terminate signal; its children end first.
        TerminateGate.shared.install()
        var observations = StatusObservations()
        var failures: [String: String] = [:]
        var signedOut: Set<String> = []
        var otherAccount: Set<String> = []
        let runner = ProviderSeam.make(context: context).runner
        // The checks share one end, earlier than the menu's, so the rebuild below still runs.
        let end = CommandDeadline.end(
            context: context, started: started, seconds: CommandDeadline.signInCheckSeconds)
        // A check may renew the sign-in, so none starts with too little time left to finish it.
        let lastStart = CommandDeadline.lastStart(
            context: context, started: started, seconds: CommandDeadline.signInCheckSeconds,
            leaving: CommandDeadline.signInStartLeaving)
        ChildDeadline.within(until: end) {
            for account in config.claudeOnly.accounts
            where Kind.signInChecked.contains(account.kind) {
                guard let handler = AccountKinds.handler(for: account.kind) else { continue }
                guard Date() < lastStart else {
                    failures[account.label] =
                        "the check was not finished: too little time was left to start it."
                    continue
                }
                // The check is dated when it began, since a slow one may end after a `login`.
                let began = Date()
                let check = handler.check(account: account, runner: runner, now: began)
                let observation = AuthObservation(check, now: began)
                observations.auth[account.label] = observation
                if let why = SignInCheckReport.failure(observation) {
                    failures[account.label] = why
                } else if SignInCheckReport.signedOut(observation) {
                    signedOut.insert(account.label)
                } else if SignInCheckReport.otherAccount(observation) {
                    otherAccount.insert(account.label)
                }
            }
        }
        // A folder that an uninstall took while the checks ran is not made again for a status.
        guard
            let document = try StatusBuilder.rebuild(
                context: context, observations: observations, wasSetUp: wasSetUp)
        else { throw ToolError("status busy: another command is updating the status. Try again.") }
        Self.printLines(
            document, failures: failures, signedOut: signedOut, otherAccount: otherAccount)
        let code = SignInCheckReport.exitCode(failedCount: failures.count)
        if code != 0 { throw ExitCode(code) }
    }

    /// One line per account. An account whose check failed says so and why; what is stored is
    /// named as an earlier check's result, never as a fresh one.
    static func printLines(
        _ document: StatusDocument, failures: [String: String] = [:],
        signedOut: Set<String> = [], otherAccount: Set<String> = []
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
            // An ended account is not signed in again, so no line advises it.
            if a.state == "ended" {
                print("\(name): account ended")
                continue
            }
            if otherAccount.contains(a.label) {
                print(
                    "\(name): another account is signed in here."
                        + (stored == nil ? "" : " The stored end is from an earlier sign-in."))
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
            let zone = Core.SignIn.firstEndZone(sign.endsSource)
            text += ", ends \(day(ends, in: zone))"
            // The later end is an instant, so it shows on the person's own day, as `status` does.
            if let latest = sign.latestEndsAt { text += " to \(day(latest, in: LocalTime.zone))" }
        }
        return text
    }

    static func day(_ date: Date, in zone: TimeZone = TimeFormat.utc) -> String {
        TimeFormat.day(date, in: zone)
    }
}
