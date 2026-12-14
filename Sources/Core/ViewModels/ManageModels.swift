import Foundation

/// Every tip text the window shows. A test lists them and sees none longer than two sentences.
public enum ManageTips {
    public static let tokenEmail =
        "Typed when you added it. A token cannot report its email, so this is not checked."
    public static let tokenFile =
        "Its token, once saved, sits in a file under ~/.agent-balancer. The tool uses it only while no other user can read that file."
    public static let endingSoon =
        "Used up first unless it has no 5-hour reading. Treated as ended once its plan drops."
    public static let endsOn = "Set only a date you know, because launches stop after that day."
    public static let addFolder =
        "Full sign-in in its own folder. Needed for connectors and Remote Control."
    public static let addTokenRun =
        "Opens your browser. The token goes straight to its file and is never shown, then one short check reads its use."
    public static let addTokenCommand =
        "Adds the account, then shows the command that signs it in. The token goes straight to its file and is never shown."
    /// Add main role's tip: `config set-main` adds the role and moves it from no other account.
    public static let addMainRole =
        "Gives this account the main role and its reserve. Other main accounts keep theirs."

    public static func tokenSignIn(mode: SignInMode, email: String?) -> String {
        let who = email.map { " Sign in as \($0)." } ?? ""
        switch mode {
        case .run: return "Opens your browser for a new one-year token." + who
        case .showCommand: return "Shows the command that gets a new one-year token." + who
        }
    }

    public static func folderSignIn(email: String?) -> String {
        "Opens your browser." + (email.map { " Sign in as \($0)." } ?? "")
    }

    public static func sharedSettings(label: String) -> String {
        "Approve linking in Terminal: agent-balancer link \(label)"
    }

    /// Samples of every tip, with the longest dynamic parts, for the length test.
    public static func all(email: String = "spare-b@example.com", label: String = "spare-b")
        -> [String]
    {
        [
            tokenEmail, tokenFile, endingSoon, endsOn, addFolder, addTokenRun, addTokenCommand,
            addMainRole,
            tokenSignIn(mode: .run, email: email), tokenSignIn(mode: .showCommand, email: email),
            folderSignIn(email: email), sharedSettings(label: label),
        ]
    }
}

/// One line of the account list.
public struct ManageListRow: Equatable, Sendable, Identifiable {
    public var id: String { label }
    public var label: String
    public var subtitle: String
    public var signedIn: Bool
    public var isMain: Bool
    public var accessibilityLabel: String
}

/// The sign-in control of a panel. In `showCommand` mode the view shows `command` with a Copy
/// button and starts nothing.
public struct SignInControl: Equatable, Sendable {
    public var title: String
    public var mode: SignInMode
    public var command: String
    public var enabled: Bool
}

public struct RemoveControl: Equatable, Sendable {
    public var enabled: Bool
    /// Set for a main account: the command to run in Terminal instead.
    public var terminalCommand: String?
}

/// Add main role, on a pool account's Role row: it runs `config set-main <label>`, which adds the
/// main role and takes it from no other account.
public struct AddMainRoleControl: Equatable, Sendable {
    public var enabled: Bool
}

/// One line of a group in an account's details: its name and its value in words, never blank.
/// VoiceOver reads it as one element, name first.
public struct DetailRow: Equatable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }

    public var spoken: String { "\(name), \(value)" }
}

/// The Account group of an account's details.
public struct AccountRows: Equatable, Sendable {
    public var label: DetailRow
    public var kind: DetailRow
    public var role: DetailRow
    public var email: DetailRow
    public var plan: DetailRow

    public var all: [DetailRow] { [label, kind, role, email, plan] }
}

/// One usage window in an account's details: its bar as the menu draws it, its percentage used
/// and its reset, or words for a window the status holds no reading for.
public struct UsageRow: Equatable, Sendable, Identifiable {
    /// The window's name as the reading stores it.
    public var id: String
    public var name: String
    /// Nil when the status holds no reading for the window.
    public var meter: MeterModel?
    /// The percentage used, or why there is none.
    public var value: String
    /// "Resets Mon 9:00 AM", or nil when the reading holds no reset.
    public var reset: String?
    /// The row as one element: "Weekly all models, 42 percent used, resets Monday 9 AM".
    public var spoken: String
}

public struct ManagePanel: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case token, folder, login }

    public var label: String
    public var kind: Kind
    public var roleBadge: String
    public var isMain: Bool
    public var emailTip: String?
    public var signInText: String
    public var signedIn: Bool
    public var signInTip: String?
    public var signIn: SignInControl?
    /// A problem to show under Sign-in, such as `wrong_account`, with its steps.
    public var problem: ErrorModel?
    public var tokenTip: String?
    public var folderPath: String?
    public var sharedText: String?
    public var sharedOK: Bool
    public var sharedTip: String?
    public var linkCommand: String?
    public var ends: EndChoice
    public var canChangeEnds: Bool
    public var endingSoonTip: String
    public var endsOnTip: String
    public var remove: RemoveControl?
    /// Why a folder that is not signed in offers no Sign in, shown in the button's place.
    public var signInNote: String? = nil
    /// The Terminal command that fixes what `signInNote` says, shown with a Copy button.
    public var signInNoteCommand: String? = nil
    /// The sign-in's end warning, with the command that signs in again.
    public var expiring: SignInNoteModel? = nil
    /// The advice to set no-limit for five hours, with its command.
    public var fiveHour: FiveHourHintModel? = nil
    /// Label, kind, role, email and plan.
    public var account = AccountRows(
        label: DetailRow(name: "Label", value: ""), kind: DetailRow(name: "Kind", value: ""),
        role: DetailRow(name: "Role", value: ""), email: DetailRow(name: "Email", value: ""),
        plan: DetailRow(name: "Plan", value: ""))
    /// Five hours, weekly all models and Fable, then every other window the status holds.
    public var usage: [UsageRow] = []
    /// When the usage was last read.
    public var lastChecked = DetailRow(name: "Last checked", value: ManageBuilder.notYet)
    /// The earliest end Claude Code documents for the sign-in.
    public var expires = DetailRow(name: "Expires", value: ManageBuilder.notKnown)
    /// How near that end is, with the warning's words when the row has one.
    public var warning = DetailRow(name: "Warning level", value: ManageBuilder.noWarning)
    /// The level the warning's mark shows, nil for none.
    public var warningLevel: SignInShown? = nil
    /// The command that signs the account in again, when one applies and no other line shows it.
    public var fixCommand: String? = nil
    /// The five-hour no-limit setting.
    public var noLimit = DetailRow(name: "No 5-hour limit", value: "Off")
    /// Add main role, on a pool account only.
    public var addMainRole: AddMainRoleControl? = nil
    /// On a main account, the Terminal command that takes its main role off, which the window
    /// shows with a Copy button and never runs.
    public var clearMainCommand: String? = nil
    /// The main account's reserve line, nil on any other account.
    public var reserve: DetailRow? = nil
    /// The live sessions on the account.
    public var inUse = DetailRow(name: "In use", value: ManageBuilder.notKnown)
    /// Whether a window's limit holds the account, and until when.
    public var limited = DetailRow(name: "Limited", value: ManageBuilder.notLimited)
    /// The later end Claude Code documents for the sign-in, when it gives a range.
    public var latestEnd = DetailRow(name: "Latest end", value: ManageBuilder.notKnown)
    /// The end marker in words, which a login account's panel shows in place of the choices.
    public var endsText = DetailRow(name: "Ends", value: "Never")
    /// Every warning the row carries, by its kind with its own words, or one row for none.
    public var warnings = [DetailRow(name: "Warnings", value: ManageBuilder.noWarning)]
}

public struct ManageBar: Equatable, Sendable {
    public var command: String
    public var ok: Bool
    /// The tool's first output line on success, or its scrubbed error text.
    public var text: String
    public var at: Date
    /// Set when a current tool did not accept the command: the bar shows its lines, and `text`
    /// holds them as one line.
    public var rejection: ToolRejection?

    public init(
        command: String, ok: Bool, text: String, at: Date, rejection: ToolRejection? = nil
    ) {
        self.command = command
        self.ok = ok
        self.text = text
        self.at = at
        self.rejection = rejection
    }
}

/// The line under the Add form: a run's error in red, or why Add is off.
public struct AddNote: Equatable, Sendable {
    public var text: String
    public var isError: Bool

    public init(text: String, isError: Bool) {
        self.text = text
        self.isError = isError
    }
}

/// An end date the panel's date picker is part way through editing. Nothing runs until the edit
/// ends.
public struct EndDateEdit: Equatable, Sendable {
    public var label: String
    public var date: String

    public init(label: String, date: String) {
        self.label = label
        self.date = date
    }
}

public struct AddDraft: Equatable, Sendable {
    public enum Stage: Equatable, Sendable { case form, added }

    public var label = ""
    public var email = ""
    public var kind = Kind.token
    public var end: EndChoice = .never
    public var endDate = ""
    public var stage = Stage.form
    public var error: String?

    public init(endDate: String = "") { self.endDate = endDate }
}

public struct AddStep: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable { case done, todo }

    public var id: Int
    public var title: String
    public var command: String?
    public var state: State
    /// A button that runs the step: nil when the step shows a command to copy or has no action.
    public var action: ManageCommand?
    public var actionTitle: String?
    public var actionEnabled: Bool
    /// Why the step's button is off when the panel says why too.
    public var note: String?

    public init(
        id: Int, title: String, command: String?, state: State, action: ManageCommand?,
        actionTitle: String?, actionEnabled: Bool, note: String? = nil
    ) {
        self.id = id
        self.title = title
        self.command = command
        self.state = state
        self.action = action
        self.actionTitle = actionTitle
        self.actionEnabled = actionEnabled
        self.note = note
    }
}

public struct RemoveDraft: Equatable, Sendable {
    public var label: String
    public var typed = ""
    public var text: String
    /// The kind and email of the account the sheet was opened for, so the consent text and the
    /// account removed stay the same one.
    public var kind: String?
    public var email: String?

    public init(label: String, text: String, kind: String? = nil, email: String? = nil) {
        self.label = label
        self.text = text
        self.kind = kind
        self.email = email
    }
}
