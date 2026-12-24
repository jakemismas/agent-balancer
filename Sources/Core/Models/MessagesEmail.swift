import Foundation

/// The texts about the email an account records.
extension Messages {
    /// `add` and `config set <label> email` refuse an address that another account has, because
    /// a pick skips an account that shares its address unless it is a main account.
    public static func emailTaken(by label: String) -> String {
        let name = Display.safe(label, limit: 32)
        return
            "'\(name)' already has this email. A pick leaves out every account that shares its email with another, unless it is a main account. Run `agent-balancer remove \(name)` first, or use another email."
    }

    /// The refusal of a setting that only a Claude Code account has, such as an email or the main
    /// role, for an account of another engine.
    public static func appliesOnlyToClaude(_ setting: String) -> String {
        "\(setting) applies only to Claude Code accounts."
    }
}
