import Foundation

/// The setup the menu and the Manage accounts window show while no account is registered: the
/// one command that registers the signed-in account, with its Copy button. Once an account exists
/// no setup shows anywhere: Add account... adds the others and Manage accounts chooses the main
/// one. Nothing is stored, and the app runs none of it.
public struct SetupChecklist: Equatable, Sendable {
    /// A command the setup shows, and what its Copy button copies.
    public struct Command: Equatable, Hashable, Sendable {
        /// The command as shown.
        public var shown: String
        /// What Copy puts on the clipboard.
        public var copied: String

        public init(shown: String, copied: String) {
            self.shown = shown
            self.copied = copied
        }
    }

    /// What to do, on its own line above the command.
    public var step: String
    public var command: Command

    public init(step: String, command: Command) {
        self.step = step
        self.command = command
    }

    public static let title = "Set up agent-balancer"
    public static let registerStep = "Register the signed-in account"
    /// The mark that stands for a label in a command shown with one; Copy leaves it out.
    public static let placeholder = "<label>"

    /// The setup itself: `agent-balancer init`, shown and copied as it is.
    public static let first = SetupChecklist(
        step: registerStep,
        command: Command(shown: MenuBuilder.initCommand, copied: MenuBuilder.initCommand))

    /// True while no account is registered, by the files the app reads. `configAccounts` is the
    /// number of accounts in `config.json` when it reads as a valid config: that number alone
    /// decides, whatever the status file lists, since the tool registers accounts there. When
    /// `config.json` is missing or cannot be read (nil), the status file decides: one that loads
    /// lists the accounts, since the tool writes it from `config.json`; when it is missing or
    /// cannot be read, a `config.json` that is there counts as holding accounts, so a failed read
    /// never shows the setup to someone set up; and one too new for this app counts as holding
    /// them too, since only a set-up tool writes one.
    public static func noAccountRegistered(
        configExists: Bool, configAccounts: Int? = nil, status: StatusLoad
    ) -> Bool {
        if let configAccounts { return configAccounts == 0 }
        switch status {
        case .loaded(let snapshot): return snapshot.accounts.isEmpty
        case .missing, .unreadable: return !configExists
        case .newerSchema: return false
        }
    }

    /// The setup while no account is registered, or nil once one is.
    public static func make(configExists: Bool, configAccounts: Int? = nil, status: StatusLoad)
        -> SetupChecklist?
    {
        noAccountRegistered(
            configExists: configExists, configAccounts: configAccounts, status: status)
            ? first : nil
    }

    /// The refresh state a screen shows: the tool's not-set-up failure is what the setup already
    /// says, so it shows as idle while the setup shows.
    public static func shownRefresh(_ state: RefreshState, checklist: SetupChecklist?)
        -> RefreshState
    {
        guard case .failed(let text) = state, text.contains(Messages.notSetUp), checklist != nil
        else { return state }
        return .idle
    }
}
