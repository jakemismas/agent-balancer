import Foundation

/// What `signin-check` says about each account's check and how it exits.
public enum SignInCheckReport {
    /// Why the check of an account did not happen, or nil when `claude auth status` answered
    /// (a signed-out answer is a check with a bad result, not a failed one).
    public static func failure(_ observation: AuthObservation) -> String? {
        guard observation.seen == nil else { return nil }
        let text = observation.error?.text ?? "claude gave no answer."
        let prefix = "Check failed: "
        return Display.safe(
            text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text,
            limit: Picker.reasonLimit)
    }

    /// 1 when any account's check failed, else 0.
    public static func exitCode(failedCount: Int) -> Int32 {
        failedCount > 0 ? 1 : 0
    }

    /// True when `claude auth status` said the account is signed out.
    public static func signedOut(_ observation: AuthObservation) -> Bool {
        observation.seen == .signedOut
    }

    /// True when `claude auth status` found another account signed in, in the account's own
    /// folder.
    public static func otherAccount(_ observation: AuthObservation) -> Bool {
        observation.seen == .otherAccount
    }
}
