import Foundation

extension Messages {
    /// What `refresh` says when the status or its record of changes could not be written. The
    /// cause names the file and the fix. A pick says nothing: it runs for the launch.
    public static func statusNotSaved(_ cause: String) -> String {
        "The status was not saved, so the menu keeps its old rows. \(cause)"
    }
}

extension Messages {
    /// What `refresh` prints for an account whose check never began: its sign-in changed, or the
    /// data folder went (`uninstall`), while the check waited.
    public static let refreshNotChecked =
        "not checked: the account or the data folder changed while the check waited"
}

extension Messages {
    /// What a command says of a label that no account holds: the sentence and the command that
    /// lists the labels.
    public static func noAccountLabelled(_ label: String) -> String {
        "No account is labelled '\(Display.typed(label))'. Run `agent-balancer status` to see the labels."
    }

    /// What `events` says of a type that is not one of the eight.
    public static let eventTypeUnknown =
        "--type must be one of: limited, limit_cleared, error, recovered, login_expiring, account_added, account_removed, token_replaced."
}

extension Messages {
    /// What `events` prints when the cursor it was given is older than the oldest event kept or
    /// beyond the newest, so events are missing and the cursor it prints starts a new record.
    public static let eventsGap =
        "Events are missing from this answer. Run `agent-balancer status`, then go on from this cursor."

    /// What `events` prints when more events match than one answer holds.
    public static func eventsMore(cursor: Int) -> String {
        "More events follow. Run it again with --after \(cursor)."
    }
}
