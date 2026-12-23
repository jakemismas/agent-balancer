import Foundation

extension Messages {
    /// The way back from a config.json that cannot be read. The folder can be empty, and its
    /// newest file is older than the last `init` or `config set`.
    public static let configBackupAdvice =
        "If ~/.agent-balancer/backups holds a file, the newest is the config before your last add, login, remove or rename. Copying it back loses later edits."

    /// What `init` says when the default folder holds no sign-in.
    public static let initSignedOut =
        "The default folder is not logged in. Run `claude auth login`, sign in, then run init again."

    /// The same, when the shell sets the variable that moves Claude Code to another folder.
    public static let initSignedOutConfigDirSet =
        "CLAUDE_CONFIG_DIR is set in this shell, so `claude` uses another folder than ~/.claude. Run `claude auth login` in a shell without it, sign in once, then run init again."

    /// What `init` says when the sign-in of the default folder names no email, as a Claude Console
    /// sign-in does, so no later check could confirm it.
    public static let initSignInNoEmail =
        "This sign-in reports no claude.ai email. Run `claude auth login`, choose your Claude subscription, then run init again."

    /// What `init` adds after it registered the sign-in of ~/.claude while the shell sets the
    /// variable that moves Claude Code elsewhere.
    public static func initConfigDirSet(label: String) -> String {
        "CLAUDE_CONFIG_DIR is set in this shell, so `claude` here uses another folder than ~/.claude. \(label) is the sign-in of ~/.claude."
    }

    /// What `init` says when the home folder's path has a character that no command line may
    /// hold, so a typed pick and a folder account are refused later.
    public static let initOddHome =
        "Typed picks and folder accounts do not work with this home folder, because its path holds a character other than letters, digits, dots, hyphens and underscores. `agent-balancer run` and a launcher's pick still work."

    /// What `init` says when the sign-in names no plan the tool can read.
    public static let initNoPlan =
        "No plan was recorded: the sign-in names none that the tool can read. A later `agent-balancer refresh` records it."
}
