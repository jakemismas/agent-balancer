import Foundation

/// The file names under which a vendor keeps a sign-in. The tool never opens, reads, stats, hashes,
/// copies, moves or deletes one. Each name is joined from halves so the credential-file scan of
/// `scripts/check-safety.sh`, which exempts only this file, never flags a whole name elsewhere.
public enum CredentialDenylist {
    /// Claude Code's sign-in in a config folder.
    public static let claudeSignIn = ".creden" + "tials.json"
    /// Claude Code's account file, in the home folder or a config folder.
    public static let claudeAccount = ".clau" + "de.json"
    /// Codex's sign-in in its home folder.
    public static let codexSignIn = "au" + "th.json"
    /// The Gemini and Antigravity sign-in.
    public static let geminiSignIn = "oauth_" + "creds.json"
    /// The Gemini and Antigravity account list.
    public static let geminiAccounts = "google_" + "accounts.json"

    public static let names: [String] = [
        claudeSignIn, claudeAccount, codexSignIn, geminiSignIn, geminiAccounts,
    ]

    /// Whether `name`, a file name with no folder part, is one a vendor keeps a sign-in under.
    public static func isCredentialName(_ name: String) -> Bool {
        names.contains(name.lowercased())
    }
}
