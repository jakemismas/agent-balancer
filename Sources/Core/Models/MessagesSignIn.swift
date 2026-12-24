import Foundation

extension Messages {
    /// The warning `login` prints before it starts Claude Code while the saved settings check shows
    /// hooks off. It never refuses: that would keep a signed-out account out until they are mended.
    public static func loginWithHooksOff(_ hooksOff: String) -> String {
        "Warning: \(hooksOff) The chat that starts here runs without your hooks. The sign-in goes on all the same."
    }

    /// What `login --browser` says when `claude auth login` ended with an error and the folder is
    /// still signed out. A person who cancelled gets it too, so it does not blame the network alone.
    public static let signInDidNotFinish =
        "The sign-in did not finish. If you did not cancel it, check the internet connection. Then sign in again."
}

extension Messages {
    /// What the sign-in check says when Claude Code answers signed out and nothing gave it a user
    /// name, so the answer may only mean that it could not find the sign-in.
    public static let signedOutWithNoUserName =
        "Check failed: this Mac gave no user name and USER is not set, so Claude Code cannot find the sign-in. Set USER to your user name, then try again."
}

extension Messages {
    /// What the row of an account says when another account that is not a main account has the same
    /// email. Both are left out of every pick, so the text names the other label and the two ways to end it.
    public static func duplicateEmail(_ label: String, other: String) -> String {
        let safe = Display.safe(label, limit: 32)
        let otherSafe = Display.safe(other, limit: 32)
        return
            "'\(otherSafe)' has the same email as '\(safe)', so both are left out of every pick. Run `agent-balancer remove \(otherSafe)` to keep '\(safe)', or `agent-balancer config set \(safe) email <address>` to give it its own."
    }
}

extension Messages {
    /// What `doctor` and the status row say of an account that shares its email with a main account: the main account
    /// stays in every pick, this one does not.
    public static func duplicateEmailMainStays(_ label: String, main: String) -> String {
        let safe = Display.safe(label, limit: 32)
        let mainSafe = Display.safe(main, limit: 32)
        return
            "'\(mainSafe)' is a main account with the same email as '\(safe)', so '\(safe)' is left out of every pick. Run `agent-balancer remove \(safe)`, or `agent-balancer config set \(safe) email <address>` to give it its own."
    }
}

extension Messages {
    /// What `login` says when the account it signs in was removed and added again while the
    /// person signed in: the label is another account's now, so the token is not saved into it.
    public static func accountChangedTokenNotSaved(_ label: String) -> String {
        let safe = Display.safe(label, limit: 32)
        return
            "'\(safe)' was removed and added again while you signed in, so the token was not saved. Run `agent-balancer login \(safe)` to sign in the new account."
    }
}

extension Messages {
    /// What `logout` says when Codex did not sign a folder account out: the step to take again and
    /// what `pick` does until a refresh reads the account. The stored reading is gone by then.
    public static func codexLogoutFailed(_ label: String, why: String) -> String {
        let safe = Display.safe(label, limit: 32)
        return
            "Codex did not sign '\(safe)' out: \(why). Run `agent-balancer logout \(safe)` again once Codex can sign it out. Its stored reading was deleted, so `pick` skips it until `agent-balancer refresh` reads it again."
    }
}
