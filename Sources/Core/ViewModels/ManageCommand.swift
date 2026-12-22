import Foundation

/// How a Sign in button behaves. `run` starts the command. `showCommand` starts nothing and shows
/// the command with a Copy button.
public enum SignInMode: Equatable, Sendable {
    case run
    case showCommand
}

/// The sign-in mode per panel. A token account signs in with `claude setup-token`, which hung with
/// no terminal in the one run observed, so its button shows the command. A folder account signs in
/// with `claude auth login`, which does finish, so its button runs `login <label> --browser`.
public struct ManageSettings: Equatable, Sendable {
    public var tokenSignIn: SignInMode
    public var folderSignIn: SignInMode

    public init(tokenSignIn: SignInMode = .showCommand, folderSignIn: SignInMode = .run) {
        self.tokenSignIn = tokenSignIn
        self.folderSignIn = folderSignIn
    }
}

public enum EndChoice: Equatable, Sendable {
    case never
    case soon
    /// A day written `YYYY-MM-DD`.
    case on(String)
}

/// The ten command shapes the window runs, and no others. `arguments` is nil when an input
/// fails the same rules the tool applies, so nothing odd reaches the tool as an argument. No case
/// holds a token, and none can build `link`, `unlink`, `config clear-main`, a change of email or
/// label, or `--paste`. `config set-main` is here because it gives an account the main role with
/// its reserve and Fable default, and takes protection from no account; whatever shares hooks or
/// moves protection keeps its typed consent in a terminal. `no-limit` is here with its one value
/// because the window offers it for pool accounts only, where no 5-hour guard is lifted.
/// `share-sessions` is the one command here that makes a link, and `remove` takes that link out
/// with the account. It shares no hooks, and the window runs `share-sessions` only for a yes to a
/// sheet that says what sharing lets chats do.
public enum ManageCommand: Equatable, Sendable {
    case add(label: String, email: String?, kind: String, end: EndChoice)
    case removeAccount(label: String)
    case setEnds(label: String, date: String?)
    case setEndingSoon(label: String, on: Bool)
    case login(label: String)
    case loginBrowser(label: String)
    case setShowFable(Bool)
    case setMain(label: String)
    /// Says the account's plan has no 5-hour limit, as the status advises.
    case setNoFiveHourLimit(label: String)
    /// Starts or stops sharing a folder account's sessions.
    case shareSessions(label: String, on: Bool)

    public static let toolName = "agent-balancer"

    /// The argument array after the tool's name, or nil when an input is not acceptable.
    public func arguments(now: Date = Date()) -> [String]? {
        switch self {
        case .add(let label, let email, let kind, let end):
            guard ConfigValidator.isValidLabel(label), Kind.addable.contains(kind)
            else { return nil }
            var args = ["add", label]
            if kind == Kind.folder { args += ["--kind", Kind.folder] }
            if let email, !email.isEmpty {
                guard ConfigValidator.isPlainEmail(email) else { return nil }
                args += ["--email", email]
            }
            switch end {
            case .never: break
            case .soon: args.append("--ending-soon")
            case .on(let date):
                guard ConfigValidator.isTodayOrLater(date, now: now) else { return nil }
                args += ["--ends", date]
            }
            return args
        case .removeAccount(let label):
            return ConfigValidator.isValidLabel(label) ? ["remove", label] : nil
        case .setEnds(let label, let date):
            guard ConfigValidator.isValidLabel(label) else { return nil }
            guard let date else { return ["config", "set", label, "ends", "none"] }
            guard ConfigValidator.isTodayOrLater(date, now: now) else { return nil }
            return ["config", "set", label, "ends", date]
        case .setEndingSoon(let label, let on):
            guard ConfigValidator.isValidLabel(label) else { return nil }
            return ["config", "set", label, "ending-soon", on ? "true" : "false"]
        case .login(let label):
            return ConfigValidator.isValidLabel(label) ? ["login", label] : nil
        case .loginBrowser(let label):
            return ConfigValidator.isValidLabel(label) ? ["login", label, "--browser"] : nil
        case .setShowFable(let on):
            return ["config", "set", MenuSettings.showFableKey, on ? "true" : "false"]
        case .setMain(let label):
            return ConfigValidator.isValidLabel(label) ? ["config", "set-main", label] : nil
        case .setNoFiveHourLimit(let label):
            guard ConfigValidator.isValidLabel(label) else { return nil }
            return ["config", "set", label, "no-limit", WindowName.fiveHour]
        case .shareSessions(let label, let on):
            guard ConfigValidator.isValidLabel(label) else { return nil }
            return ["share-sessions", label, on ? "on" : "off"]
        }
    }

    /// The command as a person would type it, for the bottom bar and for Copy.
    public func display(now: Date = Date()) -> String? {
        arguments(now: now).map { ([Self.toolName] + $0).joined(separator: " ") }
    }
}
