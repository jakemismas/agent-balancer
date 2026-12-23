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

/// The thirteen command shapes the window runs, and no others. `arguments` is nil when an input
/// fails the same rules the tool applies, so nothing odd reaches the tool as an argument. No case
/// holds a token, and none can build `unlink`, `config clear-main`, a change of email or label,
/// or `--paste`. The three `link` cases never change anything without a digest: each lists first,
/// and only the yes of a sheet that shows that list holds its digest. `config set-main` is here because it gives an account the main role with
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
    /// Starts or stops sharing a folder account's sessions.
    case shareSessions(label: String, on: Bool)
    /// Reads the settings file and saves what it saw: `link --accept-source-change` changes
    /// nothing unless there is no difference to accept.
    case checkSettings
    /// `link <label> --repair`: with no digest it lists what it would do and changes nothing, with
    /// the digest of that list it does that list and no other.
    case shareSettings(label: String, digest: String?)
    /// The same for the default folder's hook record, which every linked folder account shares.
    case acceptHooks(digest: String?)
    /// `config set <label> plan <plan>`: the plan the last sign-in check saw, which the tool
    /// takes only when that check did see it.
    case acceptPlan(label: String, plan: String)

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
        case .shareSessions(let label, let on):
            guard ConfigValidator.isValidLabel(label) else { return nil }
            return ["share-sessions", label, on ? "on" : "off"]
        case .checkSettings:
            return ["link", "--accept-source-change"]
        case .shareSettings(let label, let digest):
            guard ConfigValidator.isValidLabel(label), let plan = Self.plan(digest) else {
                return nil
            }
            // A broken link is made good only by `--repair`, which also makes a missing one.
            return ["link", label, "--repair"] + plan
        case .acceptHooks(let digest):
            guard let plan = Self.plan(digest) else { return nil }
            return ["link", "--accept-source-change", "--all"] + plan
        case .acceptPlan(let label, let plan):
            guard ConfigValidator.isValidLabel(label), AuthStatusReader.isPlainTier(plan) else {
                return nil
            }
            return ["config", "set", label, "plan", plan]
        }
    }

    /// The listing form, or the form that applies the list with `digest`; nil for a digest that is
    /// not the 64 characters a listing prints.
    private static func plan(_ digest: String?) -> [String]? {
        guard let digest else { return ["--dry-run"] }
        return HookEntry.isHash(digest) ? ["--plan-digest", digest] : nil
    }

    /// True for the forms that only list or only read: they leave the bar alone.
    var listsOnly: Bool {
        switch self {
        case .checkSettings: return true
        case .shareSettings(_, let digest), .acceptHooks(let digest): return digest == nil
        default: return false
        }
    }

    /// The command as a person would type it, for the bottom bar and for Copy.
    /// A digest is left out, since a screen reader reads the bar's command whole.
    public func display(now: Date = Date()) -> String? {
        guard var args = arguments(now: now) else { return nil }
        if let at = args.firstIndex(of: "--plan-digest") { args.removeSubrange(at...) }
        return ([Self.toolName] + args.map(Self.typed)).joined(separator: " ")
    }

    /// One argument as a shell reads it back whole: left alone when it holds only plain
    /// characters, otherwise in single quotes with each apostrophe closed, escaped and reopened.
    private static func typed(_ argument: String) -> String {
        if argument.range(of: #"\A[A-Za-z0-9._%+@=:/,-]+\z"#, options: .regularExpression) != nil {
            return argument
        }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
