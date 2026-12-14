import Core
import Foundation

/// The spoken label of a Copy button for a command, so the person hears what it does.
enum CopyLabel {
    /// The setup commands that take a label, by the words before it.
    static let forAnAccount: [(stem: String, spoken: String)] = [
        ("agent-balancer add", "Copy the command that adds an account"),
        ("agent-balancer login", "Copy the command that signs in an account"),
    ]

    static func command(_ command: String) -> String {
        // Copy puts these without the placeholder, ending in a space where the label goes.
        for (stem, spoken) in forAnAccount
        where command == stem + " " || command == stem + " " + SetupChecklist.placeholder {
            return spoken
        }
        if command == MenuBuilder.initCommand {
            return "Copy the command that registers the signed-in account"
        }
        let words = command.split(separator: " ").map(String.init)
        let fallback = "Copy the command \(command)"
        if words == ["claude", "auth", "login"] {
            return "Copy the command that signs in to Claude Code"
        }
        if words == ["claude", "setup-token"] {
            return "Copy the command that makes a sign-in token"
        }
        if words == ["brew", "upgrade", "agent-balancer"] {
            return "Copy the command that updates the command line tool"
        }
        if words == ["agent-balancer", "doctor"] {
            return "Copy the command that checks the setup"
        }
        guard words.count >= 3, words[0] == "agent-balancer" else { return fallback }
        let verb = words[1]
        let label = words[2]
        if verb == "link", words == ["agent-balancer", "link", "--accept-source-change"] {
            return "Copy the command that accepts the changed hooks of the default folder"
        }
        if verb == "link", words == ["agent-balancer", "link", "--accept-source-change", "--all"] {
            return "Copy the command that accepts the changed hooks of every linked folder account"
        }
        // A word that starts with a dash is a flag, never a label.
        if label.hasPrefix("-") { return fallback }
        switch verb {
        case "login": return "Copy the command that signs in \(label)"
        case "link": return "Copy the command that links \(label)"
        case "add": return "Copy the command that adds \(label)"
        case "remove": return "Copy the command that removes \(label)"
        case "run": return "Copy the command that runs \(label)"
        case "config":
            if words.count == 4, words[2] == "clear-main", !words[3].hasPrefix("-") {
                return "Copy the command that removes the main role from \(words[3])"
            }
            guard words.count >= 5, words[2] == "set" else { return fallback }
            let account = words[3]
            if account.hasPrefix("-") { return fallback }
            if words[4] == "no-limit", words.count >= 6, words[5] == WindowName.fiveHour {
                return "Copy the command that sets no five-hour limit for \(account)"
            }
            if words[4] == "email" { return "Copy the command that sets the email for \(account)" }
            return fallback
        default: return fallback
        }
    }
}
