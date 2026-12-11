import Foundation
import Testing

@testable import Core

/// The setup shows only while no account is registered, counted from the files the app reads:
/// the accounts a status file that loads lists, and, when it is missing or cannot be read,
/// whether `config.json` is there; a status file too new to read counts as holding accounts. Its
/// one step registers the signed-in account with `agent-balancer init`. From the first account on,
/// no kind, role, reading or sign-in state brings it back.
@Suite struct SetupChecklistTests {
    /// One account state the status writer can give, with what it must mean, by hand.
    struct Shape: CustomStringConvertible {
        let name: String
        let kind: String?
        /// The row's fields after its label, role, kind and reading age.
        let fields: String
        /// How the Manage accounts window reads the row's sign-in.
        let reading: ManageBuilder.SignIn
        /// True for an account `add` made, not the one `init` registered.
        let added: Bool

        var description: String { name }

        init(
            _ name: String, _ kind: String?, _ fields: String, _ reading: ManageBuilder.SignIn,
            added: Bool
        ) {
            self.name = name
            self.kind = kind
            self.fields = fields
            self.reading = reading
            self.added = added
        }
    }

    static func error(_ code: String, state: String = "error") -> String {
        #""state": "\#(state)", "error": { "code": "\#(code)", "text": "Fix it." }"#
    }

    static func warning(_ code: String) -> String {
        #""state": "ok", "warnings": [ { "code": "\#(code)", "text": "Fix it." } ]"#
    }

    static let signInLine =
        #""state": "ok", "warnings": [ { "code": "login_expiring", "text": "Ends soon." } ], "#
        + #""signIn": { "endsAt": "2027-01-07T02:29:01Z", "endsSource": "token-estimate", "#
        + #""level": "warning", "command": "agent-balancer login lab" }"#

    static let shapes: [Shape] = [
        Shape(
            "login signed in", Kind.login, #""state": "ok", "planTier": "max_20x""#, .signedIn,
            added: false),
        Shape("login signed out", Kind.login, error("login_rejected"), .signedOut, added: false),
        Shape("login with no tier", Kind.login, #""state": "ok""#, .notConfirmed, added: false),
        Shape(
            "login ended", Kind.login, error("account_ended", state: "ended"), .ended,
            added: false),
        // A row that names no kind is not one `add` made.
        Shape(
            "kind not named", nil, #""state": "ok", "planTier": "max_20x""#, .signedIn,
            added: false),
        Shape("token signed in", Kind.token, #""state": "ok""#, .signedIn, added: true),
        Shape("token limited", Kind.token, #""state": "limited""#, .signedIn, added: true),
        Shape("token with a sign-in line", Kind.token, signInLine, .signedIn, added: true),
        Shape(
            "token with no usable token", Kind.token, error("token_missing"), .signedOut,
            added: true),
        Shape("token rejected", Kind.token, error("login_rejected"), .signedOut, added: true),
        Shape(
            "token under changed settings", Kind.token, error("settings_changed"), .notConfirmed,
            added: true),
        Shape(
            "token whose probe failed", Kind.token, error("check_failed"), .notConfirmed,
            added: true),
        Shape(
            "token on a duplicate login", Kind.token, error("duplicate_login"), .notConfirmed,
            added: true),
        Shape(
            "token ended", Kind.token, error("account_ended", state: "ended"), .ended,
            added: true),
        Shape(
            "folder not linked", Kind.folder, error("not_linked") + #", "linked": false"#,
            .notSignedIn, added: true),
        Shape(
            "folder linked with no sign-in seen", Kind.folder, #""state": "ok", "linked": true"#,
            .notSignedIn, added: true),
        Shape(
            "folder signed in", Kind.folder,
            #""state": "ok", "linked": true, "planTier": "max_20x", "signInCheck": "signed_in""#,
            .signedIn, added: true),
        Shape(
            "folder signed out", Kind.folder,
            error("login_rejected") + #", "linked": true, "signInCheck": "signed_out""#,
            .signedOut, added: true),
        Shape(
            "folder as another account", Kind.folder,
            error("wrong_account") + #", "linked": true, "signInCheck": "other_account""#,
            .otherAccount, added: true),
        Shape(
            "folder sign-in not placed", Kind.folder,
            error("check_failed") + #", "linked": true, "signInCheck": "not_confirmed""#,
            .notConfirmed, added: true),
        Shape(
            "folder placed, doubted since", Kind.folder,
            error("check_failed") + #", "linked": true, "signInCheck": "signed_in""#,
            .notConfirmed, added: true),
    ]

    /// One shape with a role and with or without a stored reading, read through the app's own
    /// status parser.
    struct Row: CustomStringConvertible {
        let shape: Shape
        let main: Bool
        /// True when the row carries a reading age, which the tool writes only for a stored
        /// reading.
        let read: Bool
        let snapshot: AccountSnapshot

        var description: String {
            "\(shape.name) (\(main ? "main" : "pool"), \(read ? "read" : "never read"))"
        }
    }

    static func snapshots(_ objects: [String]) throws -> [AccountSnapshot] {
        let text = #"{ "schemaVersion": 1, "accounts": [ \#(objects.joined(separator: ", ")) ] }"#
        guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(text.utf8)) else {
            throw Unparsed(text: text)
        }
        return snapshot.accounts
    }

    struct Unparsed: Error { let text: String }

    /// The tool writes `readingsAge` as a number for a stored reading and as null with none.
    static func object(_ shape: Shape, label: String, role: String, read: Bool) -> String {
        let kind = shape.kind.map { #""kind": "\#($0)", "# } ?? ""
        let age = read ? "60" : "null"
        return #"{ "label": "\#(label)", "role": "\#(role)", "readingsAge": \#(age), "#
            + #"\#(kind)\#(shape.fields) }"#
    }

    /// Every shape as a pool and as a main account, each with and without a stored reading.
    static func rows() throws -> [Row] {
        var out: [Row] = []
        for (index, shape) in shapes.enumerated() {
            for main in [false, true] {
                for read in [false, true] {
                    let role = main ? Role.main : Role.pool
                    let parsed = try snapshots([
                        object(shape, label: "a\(index)", role: role, read: read)
                    ])
                    out.append(
                        Row(
                            shape: shape, main: main, read: read,
                            snapshot: try #require(parsed.first)))
                }
            }
        }
        return out
    }

    /// The empty mix, every row alone, every pair (a row twice included) and, up to three, every
    /// three rows.
    static func mixes(_ rows: [Row], upTo size: Int = 2) -> [[Row]] {
        var out: [[Row]] = [[]]
        for i in rows.indices {
            out.append([rows[i]])
            for j in i..<rows.count {
                out.append([rows[i], rows[j]])
                guard size >= 3, j > i else { continue }
                for k in (j + 1)..<rows.count { out.append([rows[i], rows[j], rows[k]]) }
            }
        }
        return out
    }

    /// Which accounts a status file lists: `missing`, `unreadable` and `newer` list none the app
    /// can read.
    enum Listed: CustomStringConvertible {
        case missing, unreadable, newer
        case rows([Row])

        var description: String {
            switch self {
            case .missing: return "no status"
            case .unreadable: return "an unreadable status"
            case .newer: return "a newer status"
            case .rows(let rows): return "\(rows)"
            }
        }

        func load() throws -> StatusLoad {
            switch self {
            case .missing: return .missing
            case .unreadable: return StatusSnapshot.parse(Data("not a status".utf8))
            case .newer: return StatusSnapshot.parse(Data(#"{ "schemaVersion": 2 }"#.utf8))
            case .rows(let rows):
                let objects = rows.enumerated().map { index, row in
                    SetupChecklistTests.object(
                        row.shape, label: "a\(index)", role: row.main ? Role.main : Role.pool,
                        read: row.read)
                }
                let text =
                    #"{ "schemaVersion": 1, "accounts": [ \#(objects.joined(separator: ", ")) ] }"#
                return StatusSnapshot.parse(Data(text.utf8))
            }
        }
    }

    /// The rule written out by hand: no account while a loaded status lists none, or while no
    /// status loads and `config.json` is missing.
    static func expected(config: Bool, _ listed: Listed) -> Bool {
        switch listed {
        case .rows(let rows): return rows.isEmpty
        case .missing, .unreadable: return !config
        case .newer: return false
        }
    }

    // MARK: The one step

    @Test func theSetupIsTheOneStepThatRegistersTheSignedInAccount() throws {
        let setup = SetupChecklist.first
        #expect(SetupChecklist.title == "Set up agent-balancer")
        #expect(setup.step == "Register the signed-in account")
        #expect(setup.command.shown == "agent-balancer init")
        #expect(setup.command.copied == "agent-balancer init")
        #expect(MenuBuilder.initCommand == "agent-balancer init")
        #expect(!setup.command.copied.contains("<") && !setup.command.copied.contains(">"))
        // Nothing but registering the first account: no add, login or main-account step.
        for word in ["add", "login", "set-main", "main", SetupChecklist.placeholder] {
            #expect(!setup.step.lowercased().contains(word + " "), "\(word)")
            #expect(!setup.command.shown.contains(word), "\(word)")
        }
        #expect(SetupChecklist.make(configExists: false, status: .missing) == setup)
    }

    // MARK: Every state, as a property grid

    /// Every status kind and every mix of up to two rows of every shape, as a pool and as the
    /// main account, read and never read, with config.json there and not: the setup shows
    /// exactly while the rule says no account is registered, and is then the one step.
    @Test func theSetupShowsExactlyWhileNoAccountIsRegistered() throws {
        let rows = try Self.rows()
        var listings: [Listed] = [.missing, .unreadable, .newer]
        listings += Self.mixes(rows).map { .rows($0) }
        var shown = 0
        var hidden = 0
        for config in [false, true] {
            for listed in listings {
                let load = try listed.load()
                let rule = Self.expected(config: config, listed)
                let made = SetupChecklist.make(configExists: config, status: load)
                let name = "config \(config), \(listed)"
                #expect(
                    SetupChecklist.noAccountRegistered(configExists: config, status: load) == rule,
                    "\(name)")
                #expect(made == (rule ? SetupChecklist.first : nil), "\(name)")
                if rule { shown += 1 } else { hidden += 1 }
            }
        }
        // A status that lists none, with config.json and without, and a missing or unreadable
        // status without it.
        #expect(shown == 4, "\(shown)")
        #expect(hidden > 2000, "\(hidden)")
    }

    /// A config.json that reads decides by its account count alone: none shows the setup and
    /// any number hides it, beside every status kind and every mix of up to two rows; one that
    /// does not read (nil) leaves the status's rule as it was.
    @Test func theConfigsAccountCountDecidesWheneverItReads() throws {
        let rows = try Self.rows()
        var listings: [Listed] = [.missing, .unreadable, .newer]
        listings += Self.mixes(rows).map { .rows($0) }
        var checked = 0
        for count in [nil, 0, 1, 2, 7] as [Int?] {
            for listed in listings {
                let load = try listed.load()
                let rule = count.map { $0 == 0 } ?? Self.expected(config: true, listed)
                let name = "\(count.map(String.init) ?? "unread") accounts, \(listed)"
                #expect(
                    SetupChecklist.noAccountRegistered(
                        configExists: true, configAccounts: count, status: load) == rule,
                    "\(name)")
                #expect(
                    SetupChecklist.make(configExists: true, configAccounts: count, status: load)
                        == (rule ? SetupChecklist.first : nil), "\(name)")
                checked += 1
            }
        }
        #expect(checked == 5 * listings.count)
        // A count beside a status that lists accounts, and none beside one that lists none.
        let listing = try Listed.rows(Array(rows.prefix(2))).load()
        #expect(
            SetupChecklist.make(configExists: true, configAccounts: 0, status: listing)
                == SetupChecklist.first)
        let empty = try Listed.rows([]).load()
        #expect(SetupChecklist.make(configExists: true, configAccounts: 1, status: empty) == nil)
    }

    /// One account of each kind, in every state the writer gives it, as a pool and as the main
    /// account, read or not, ends the setup, with or without `config.json` beside it.
    @Test func oneAccountOfEachKindEndsTheSetup() throws {
        let rows = try Self.rows()
        #expect(Set(rows.compactMap(\.shape.kind)) == [Kind.login, Kind.token, Kind.folder])
        for row in rows {
            for config in [false, true] {
                let load = try Listed.rows([row]).load()
                #expect(
                    SetupChecklist.make(configExists: config, status: load) == nil,
                    "\(row), config \(config)")
            }
        }
        // A kind this app does not know, or none, is an account all the same.
        for kind in [nil, "team"] as [String?] {
            let named = kind.map { #""kind": "\#($0)", "# } ?? ""
            let text =
                #"{ "schemaVersion": 1, "accounts": [ { "label": "x", "role": "pool", "#
                + named + #""state": "ok" } ] }"#
            #expect(
                SetupChecklist.make(
                    configExists: true, status: StatusSnapshot.parse(Data(text.utf8)))
                    == nil, "\(kind ?? "no kind")")
        }
    }

    /// A status that failed to read or is too new, beside a `config.json` that is there, is not
    /// zero accounts; without `config.json` a failed read is, and a newer status still is not.
    @Test func aFailedOrNewerStatusReadWithConfigIsNotZero() throws {
        let failed: [StatusLoad] = [
            .missing, .unreadable("The status file is not a status document."),
            .unreadable("The status file could not be read."),
            .unreadable("The status file has a missing or wrong-typed field."),
        ]
        for load in failed {
            #expect(SetupChecklist.make(configExists: true, status: load) == nil, "\(load)")
            #expect(
                SetupChecklist.make(configExists: false, status: load) == SetupChecklist.first,
                "\(load)")
        }
        for version in [2, 3, 99] {
            for config in [false, true] {
                #expect(
                    SetupChecklist.make(configExists: config, status: .newerSchema(version))
                        == nil, "\(version) \(config)")
            }
        }
    }

    /// Adding any account to a state never brings the setup back, and taking the last one away
    /// from a loaded status always does.
    @Test func anotherAccountNeverBringsTheSetupBack() throws {
        let rows = try Self.rows()
        for config in [false, true] {
            for mix in Self.mixes(rows, upTo: 2) where !mix.isEmpty {
                for extra in rows {
                    let load = try Listed.rows(mix + [extra]).load()
                    #expect(
                        SetupChecklist.make(configExists: config, status: load) == nil,
                        "config \(config) \(mix) plus \(extra)")
                }
            }
            #expect(
                SetupChecklist.make(configExists: config, status: try Listed.rows([]).load())
                    == SetupChecklist.first)
        }
    }

    // MARK: The refresh line

    @Test func theNotSetUpFailureShowsAsIdleOnlyWhileTheSetupShows() throws {
        // Each text, and whether it holds the tool's not-set-up message.
        let texts: [(String, Bool)] = [
            (Messages.notSetUp, true),
            ("Error: " + Messages.notSetUp, true),
            (Messages.notSetUp + " Then refresh.", true),
            ("refresh failed: probe timed out", false),
            ("", false),
            ("Setup has not run.", false),
            ("Run `agent-balancer init`.", false),
        ]
        var states: [(RefreshState, Bool)] = [(.idle, false), (.running, false)]
        states += texts.map { (RefreshState.failed($0.0), $0.1) }
        let rejection = ToolRejection(tool: nil)
        states.append((.rejected(rejection), false))
        for (state, holds) in states {
            for list in [nil, SetupChecklist.first] as [SetupChecklist?] {
                let shown = SetupChecklist.shownRefresh(state, checklist: list)
                let hidden = holds && list != nil
                #expect(
                    shown == (hidden ? .idle : state), "\(state) with \(String(describing: list))")
            }
        }
    }

    // MARK: Through the real status writer

    /// From a new home through `init`, `add`, `remove` and back, each file as the tool writes
    /// it: the setup shows before `init`, goes with the first account, never shows while one is
    /// left, comes back once the last is removed, follows config.json before the status catches
    /// up, and stays away while a status still lists accounts after `config.json` is deleted.
    @Test func theSetupFollowsWhatTheToolWrites() throws {
        let t = try TestHome()
        let context = t.context
        let reader = StatusReader(context: context)
        func setup() -> SetupChecklist? {
            SetupChecklist.make(
                configExists: reader.configExists(),
                configAccounts: reader.validConfig()?.accounts.count, status: reader.load())
        }
        func listed() -> [String] {
            guard case .loaded(let snapshot) = reader.load() else { return [] }
            return snapshot.accounts.map(\.label)
        }
        func rebuild() throws {
            let observations = StatusObservations(
                settings: SettingsObservation(issue: nil, carriesKey: false))
            try #require(
                try StatusBuilder.rebuild(context: context, observations: observations) != nil)
        }
        func add(_ label: String, _ kind: String, role: String = Role.pool) throws {
            try TokenAccounts.updateConfig(context: context) { config in
                try ReadingStore(context: context).deleteBeforeChange(label: label)
                if kind == Kind.folder {
                    try NoFollowWriter(root: context.dataRoot).prepare(
                        folders: FolderPaths.folders(label: label))
                }
                config.accounts.append(
                    Account(label: label, kind: kind, role: role, email: "\(label)@example.com"))
                if role == Role.main {
                    config.accounts[config.accounts.count - 1].reserve = .standard
                }
            }
            try rebuild()
        }
        func remove(_ label: String) throws {
            try TokenAccounts.updateConfig(context: context) { config in
                config.accounts.removeAll { $0.label == label }
            }
            try rebuild()
        }

        #expect(setup() == SetupChecklist.first)
        // `init`: the signed-in account, a login account in the pool.
        try TokenAccounts.setUpConfig(context: context) { _ in
            Config(accounts: [
                Account(label: "me", kind: Kind.login, role: Role.pool, email: "me@example.com")
            ])
        }
        try rebuild()
        #expect(listed() == ["me"] && setup() == nil)
        try add("lab", Kind.token)
        try add("dev", Kind.folder)
        #expect(setup() == nil)
        // No main account is no setup: choosing it stays in Manage accounts.
        try remove("me")
        #expect(listed() == ["lab", "dev"] && setup() == nil)
        try remove("lab")
        #expect(setup() == nil)
        // The last account removed: config.json is there with none, and the status lists none.
        try remove("dev")
        #expect(listed().isEmpty && reader.configExists())
        #expect(setup() == SetupChecklist.first)
        try add("me", Kind.login, role: Role.main)
        #expect(setup() == nil)
        // config.json first: the last account taken out before the status is rebuilt shows the
        // setup though the status still lists it, and one put back before its status hides it.
        try TokenAccounts.updateConfig(context: context) { config in config.accounts.removeAll() }
        #expect(listed() == ["me"] && setup() == SetupChecklist.first)
        try TokenAccounts.updateConfig(context: context) { config in
            config.accounts.append(
                Account(label: "me", kind: Kind.login, role: Role.main, email: "me@example.com"))
            config.accounts[0].reserve = .standard
        }
        try FileManager.default.removeItem(
            at: context.dataRoot.appendingPathComponent("state/status.json"))
        #expect(listed().isEmpty && setup() == nil)
        try rebuild()
        #expect(listed() == ["me"] && setup() == nil)
        // config.json deleted while the status still lists the account: it is still counted.
        try FileManager.default.removeItem(
            at: context.dataRoot.appendingPathComponent(ConfigStore.fileName))
        #expect(!reader.configExists() && listed() == ["me"])
        #expect(setup() == nil)
        // Both files gone, as before `init`.
        try FileManager.default.removeItem(
            at: context.dataRoot.appendingPathComponent("state/status.json"))
        #expect(setup() == SetupChecklist.first)
    }
}
