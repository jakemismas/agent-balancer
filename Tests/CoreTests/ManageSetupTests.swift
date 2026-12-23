import Foundation
import Testing

@testable import Core

/// The setup in Manage accounts shows only while no account is registered, by the menu's own
/// rule over the same files, so both show it together. A `config.json` that reads decides by its
/// own accounts, whatever the status lists; without one that reads, the status decides, and a
/// failed or newer status read beside `config.json` never shows it. Once an account exists it
/// never shows, whatever the account's kind, role or sign-in. It says no "No accounts yet" beside
/// it, and before `init` the Add sheet never opens and the plus button is off, since `add` fails
/// then.
@Suite(.serialized, .localZone("America/Los_Angeles")) struct ManageSetupTests {
    typealias Fake = ManageViewModelTests.Fake

    /// The config.json the window can meet.
    enum ConfigFile: CaseIterable, CustomStringConvertible {
        /// None, as before `init`.
        case missing
        /// One that registers no account, as `remove` of the last one leaves it.
        case empty
        /// One that registers one account, as `init` leaves it.
        case one
        /// One that is there and does not read as a valid config.
        case unreadable

        var description: String {
            switch self {
            case .missing: return "no config"
            case .empty: return "config with no account"
            case .one: return "config with an account"
            case .unreadable: return "an unreadable config"
            }
        }

        /// The number of accounts the window reads from it, nil when it does not read.
        var accounts: Int? {
            switch self {
            case .empty: return 0
            case .one: return 1
            case .missing, .unreadable: return nil
            }
        }
    }

    // MARK: Files

    /// An account row as the tool writes it.
    static func row(
        _ label: String, _ role: String, _ kind: String?, _ fields: String = #""state": "ok""#
    ) -> String {
        let named = kind.map { #""kind": "\#($0)", "# } ?? ""
        return #"{ "label": "\#(label)", "email": "\#(label)@example.com", "role": "\#(role)", "#
            + named + fields + " }"
    }

    static func status(_ rows: [String]) -> String {
        """
        { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
          "accounts": [ \(rows.joined(separator: ", ")) ] }
        """
    }

    /// The account `init` registers, signed in: in the pool, or made main.
    static let loginPool = row(
        "me", Role.pool, Kind.login, #""state": "ok", "planTier": "max_20x""#)
    static let loginMain = row(
        "me", Role.main, Kind.login, #""state": "ok", "planTier": "max_20x""#)
    /// A token account `add` just registered: no token yet, never read.
    static let tokenAdded = row(
        "lab", Role.pool, Kind.token,
        #""state": "error", "error": { "code": "token_missing", "text": "No token." }"#)
    /// The same account signed in, with a reading.
    static let tokenRead = row("lab", Role.pool, Kind.token, #""state": "ok", "readingsAge": 60"#)
    static let tokenMain = row("lab", Role.main, Kind.token, #""state": "ok", "readingsAge": 60"#)
    /// A folder account `add` just registered, not linked yet.
    static let folderAdded = row(
        "dev", Role.pool, Kind.folder,
        #""state": "error", "linked": false, "error": { "code": "not_linked", "text": "Link it." }"#
    )
    /// A main account under a label the window does not list, as only a rewritten file holds.
    static let oddMain = row("Me!", Role.main, Kind.login)

    static let garbage = "not a status document"
    static let garbageText = "The status file is not a status document."
    static let linkText = "The status file could not be read."
    static let newer = #"{ "schemaVersion": 99, "accounts": [] }"#
    static let newerText = "Update agent-balancer."
    static let noAccounts = "No accounts yet. Use the plus button."
    static let reading = "Reading accounts. The first reading takes a minute."

    /// A home with this config.json and status file.
    static func fake(
        _ config: ConfigFile, status: String?, ambient: [String: String] = [:]
    ) throws -> Fake {
        let fake = try Fake(ambient: ambient, statusJson: status, config: false)
        try fake.write(config)
        return fake
    }

    @MainActor static func model(config: ConfigFile, status: String?) throws
        -> (Fake, ManageViewModel)
    {
        let fake = try Self.fake(config, status: status)
        return (fake, ManageViewModelTests.model(fake))
    }

    // MARK: Each state

    struct Case: CustomStringConvertible {
        let name: String
        let config: ConfigFile
        let status: String?
        /// True when the setup shows.
        let setup: Bool
        let notice: String?
        let listed: [String]
        var description: String { "\(config): \(name)" }

        init(
            _ name: String, _ config: ConfigFile, _ status: String?, setup: Bool,
            notice: String? = nil, listed: [String] = []
        ) {
            self.name = name
            self.config = config
            self.status = status
            self.setup = setup
            self.notice = notice
            self.listed = listed
        }
    }

    static let cases: [Case] = [
        Case("no status", .missing, nil, setup: true),
        Case("a status that names no account", .missing, status([]), setup: true),
        Case(
            "an old status that lists accounts", .missing, status([loginMain, tokenRead]),
            setup: false, listed: ["me", "lab"]),
        Case("an unreadable status", .missing, garbage, setup: true, notice: garbageText),
        Case("a newer status", .missing, newer, setup: false, notice: newerText),
        Case("no status", .one, nil, setup: false, notice: reading),
        Case("an unreadable status", .one, garbage, setup: false, notice: garbageText),
        Case("a newer status", .one, newer, setup: false, notice: newerText),
        // `init` registered the account before its status was written.
        Case("a status that names no account yet", .one, status([]), setup: false, notice: reading),
        Case(
            "after init: the signed-in account in the pool", .one, status([loginPool]),
            setup: false, listed: ["me"]),
        Case("main only", .one, status([loginMain]), setup: false, listed: ["me"]),
        Case(
            "main plus a second account just registered", .one, status([loginMain, tokenAdded]),
            setup: false, listed: ["me", "lab"]),
        Case(
            "main plus a folder account not linked yet", .one, status([loginMain, folderAdded]),
            setup: false, listed: ["me", "dev"]),
        Case(
            "a second account and no main", .one, status([loginPool, tokenRead]), setup: false,
            listed: ["me", "lab"]),
        Case(
            "an added token account alone", .one, status([tokenAdded]), setup: false,
            listed: ["lab"]),
        Case(
            "an added folder account alone", .one, status([folderAdded]), setup: false,
            listed: ["dev"]),
        // The menu reads every row, so an account under a label the window does not list still
        // counts here, as it does there.
        Case(
            "only an account under a label the window does not list", .one, status([oddMain]),
            setup: false, notice: noAccounts),
        // config.json registers no account: the setup, whatever the status lists.
        Case("no status", .empty, nil, setup: true),
        Case("a status that names no account", .empty, status([]), setup: true),
        Case(
            "an older status that still lists accounts", .empty,
            status([loginMain, tokenRead]), setup: true),
        Case("an unreadable status", .empty, garbage, setup: true, notice: garbageText),
        Case("a newer status", .empty, newer, setup: true, notice: newerText),
        // A config.json that does not read: the status decides, as with none.
        Case("no status", .unreadable, nil, setup: false, notice: noAccounts),
        Case("a status that names no account", .unreadable, status([]), setup: true),
        Case(
            "a status that lists an account", .unreadable, status([loginPool]), setup: false,
            listed: ["me"]),
        Case("a newer status", .unreadable, newer, setup: false, notice: newerText),
    ]

    @Test @MainActor func eachStateShowsItsSetupItsNoticeAndItsPlusButton() throws {
        for c in Self.cases {
            let (fake, vm) = try Self.model(config: c.config, status: c.status)
            let present = c.config != .missing
            #expect((vm.setup != nil) == c.setup, "\(c)")
            if let setup = vm.setup { #expect(setup == SetupChecklist.first, "\(c)") }
            #expect(vm.notice == c.notice, "\(c)")
            #expect(vm.rows.map(\.label) == c.listed, "\(c)")
            #expect(vm.isOn && vm.canAct, "\(c)")
            #expect(vm.registered == present, "\(c)")
            #expect(vm.canAdd == present, "\(c): the plus button")
            vm.openAdd()
            #expect((vm.add != nil) == present, "\(c): the Add sheet")
            #expect(fake.calls().isEmpty, "\(c)")
        }
    }

    /// Every state above, once each, whatever order the window met them in.
    @Test @MainActor func oneWindowGoesThroughEveryStateAndShowsWhatEachGives() throws {
        let fake = try Fake(statusJson: nil, config: false)
        let vm = ManageViewModelTests.model(fake)
        vm.windowOpened()
        for c in Self.cases + Self.cases.reversed() {
            try fake.files(config: c.config, status: c.status)
            vm.statusMayHaveChanged()
            #expect((vm.setup != nil) == c.setup, "\(c)")
            #expect(vm.notice == c.notice, "\(c)")
            #expect(vm.rows.map(\.label) == c.listed, "\(c)")
            #expect(vm.canAdd == (c.config != .missing), "\(c)")
        }
    }

    // MARK: A read that failed

    /// With `config.json` registering an account, or there and not reading, a status file that
    /// then goes missing, cannot be read, turns out to be a link or comes from a newer tool shows
    /// no setup, whatever the state before, and the right one again once the file reads. With
    /// `config.json` registering none, the setup shows through every such read.
    @Test @MainActor func aFailedOrNewerStatusReadWithConfigNeverShowsTheSetup() throws {
        let failures: [(String, (Fake) throws -> Void)] = [
            ("missing", { try $0.deleteStatus() }),
            ("unreadable", { try $0.status(Self.garbage) }),
            ("a link", { try $0.linkStatus() }),
            ("newer", { try $0.status(Self.newer) }),
        ]
        func notice(_ config: ConfigFile, _ failure: String) -> String? {
            switch failure {
            case "missing":
                return config == .one ? Self.reading : (config == .empty ? nil : Self.noAccounts)
            case "unreadable": return Self.garbageText
            case "a link": return Self.linkText
            default: return Self.newerText
            }
        }
        var checked = 0
        let loaded = Self.cases.filter {
            $0.config == .one && $0.status?.hasPrefix(#"{ "schemaVersion": 1"#) == true
        }
        for c in loaded {
            for config in [ConfigFile.one, .empty, .unreadable] {
                let (fake, vm) = try Self.model(config: config, status: c.status)
                vm.windowOpened()
                let before = vm.setup != nil
                for (name, fail) in failures {
                    try fail(fake)
                    vm.statusMayHaveChanged()
                    let place = "\(c), \(config), then \(name)"
                    #expect((vm.setup != nil) == (config == .empty), "\(place)")
                    #expect(vm.notice == notice(config, name), "\(place)")
                    #expect(vm.canAdd, "\(place)")
                    try fake.deleteStatus()
                    try fake.status(try #require(c.status))
                    vm.statusMayHaveChanged()
                    #expect((vm.setup != nil) == before, "\(place), read again")
                    checked += 1
                }
            }
        }
        #expect(checked == 9 * 3 * failures.count, "\(checked)")
    }

    // MARK: Sign-in problems

    /// From the first account on, no sign-in problem on any account brings the setup back:
    /// every state the tool writes for an account of any kind, read or never read, as a pool
    /// account and as the main one, alone and beside the account `init` registered.
    @Test @MainActor func noAccountStateOrRoleEverShowsTheSetup() throws {
        let shapes = SetupChecklistTests.shapes
        let signedIn = try #require(shapes.first { $0.name == "login signed in" })
        var readings: Set<String> = []
        var checked = 0
        for shape in shapes {
            for read in [false, true] {
                for role in [Role.pool, Role.main] {
                    let row = SetupChecklistTests.object(
                        shape, label: "lab", role: role, read: read)
                    let beside = SetupChecklistTests.object(
                        signedIn, label: "me", role: Role.pool, read: true)
                    for rows in [[row], [beside, row]] {
                        let (fake, vm) = try Self.model(config: .one, status: Self.status(rows))
                        #expect(vm.setup == nil, "\(shape) in \(rows)")
                        #expect(vm.notice == nil, "\(shape)")
                        #expect(vm.canAdd, "\(shape)")
                        vm.openAdd()
                        #expect(vm.add != nil, "\(shape)")
                        #expect(fake.calls().isEmpty, "\(shape)")
                        checked += 1
                    }
                }
            }
            readings.insert("\(shape.reading)")
        }
        #expect(
            readings == [
                "signedIn", "signedOut", "notSignedIn", "otherAccount", "ended", "notConfirmed",
            ])
        #expect(checked == shapes.count * 8)
    }

    // MARK: The notice

    /// "No accounts yet. Use the plus button." never shows beside the setup: the setup says what
    /// to run first. A status that could not be read keeps its own notice, so the window still
    /// says why it lists nothing; and while config.json registers an account the status does
    /// not list yet, the window says it is reading.
    @Test @MainActor func noNoAccountsYetNoticeShowsBesideTheSetup() throws {
        var seen: Set<String> = []
        for config in ConfigFile.allCases {
            for status in Self.statuses {
                let (_, vm) = try Self.model(config: config, status: status.json)
                let place = "\(config), \(status.name)"
                if vm.setup != nil {
                    #expect(vm.notice != Self.noAccounts && vm.notice != Self.reading, "\(place)")
                    #expect(
                        [nil, Self.garbageText, Self.newerText].contains(vm.notice), "\(place)")
                    seen.insert(vm.notice == nil ? "setup alone" : "setup and notice")
                } else if vm.rows.isEmpty {
                    #expect(vm.notice != nil, "\(place): the window says why it lists nothing")
                    if vm.notice == Self.reading { #expect(config == .one, "\(place)") }
                    seen.insert("notice alone")
                } else {
                    #expect(vm.notice == nil, "\(place)")
                    seen.insert("rows")
                }
            }
        }
        #expect(seen == ["setup alone", "setup and notice", "notice alone", "rows"])
        // The notices are the window's own texts, word for word.
        #expect(try Self.model(config: .unreadable, status: nil).1.notice == Self.noAccounts)
        #expect(Self.noAccounts == "No accounts yet. Use the plus button.")
        #expect(try Self.model(config: .one, status: nil).1.notice == Self.reading)
        #expect(Self.reading == "Reading accounts. The first reading takes a minute.")
    }

    // MARK: Add before init

    /// Before `init` the Add sheet never opens, by the plus button or by the menu's Add
    /// account, which opens the window on the setup; nothing runs. Once `config.json` is there
    /// the sheet opens, with no account yet or with some, and once it is deleted the plus is
    /// off again.
    @Test @MainActor func theAddSheetOpensOnlyOnceInitHasRun() async throws {
        let fake = try Fake(statusJson: nil, config: false)
        let vm = ManageViewModelTests.model(fake)
        #expect(!vm.canAdd && vm.canAct)
        vm.openAdd()
        #expect(vm.add == nil)
        await vm.submitAdd()
        // The menu's Add account: Manage first, then its Add sheet when nothing is in the way.
        vm.reload()
        vm.windowOpened()
        #expect(vm.add == nil && vm.removeSheet == nil && !vm.busy)
        vm.openAdd()
        #expect(vm.isOpen && vm.add == nil)
        #expect(vm.setup == SetupChecklist.first)
        #expect(fake.calls().isEmpty)

        // config.json with no account and a status that lists none: the setup and the plus.
        try fake.files(config: .empty, status: Self.status([]))
        vm.statusMayHaveChanged()
        #expect(vm.canAdd && vm.setup == SetupChecklist.first)

        // `init` in Terminal, then the window reads on its next beat.
        try fake.files(config: .one, status: Self.status([Self.loginPool]))
        vm.statusMayHaveChanged()
        #expect(vm.canAdd && vm.setup == nil)
        vm.openAdd()
        #expect(vm.add != nil)
        vm.add?.kind = Kind.token
        vm.add?.label = "lab"
        await vm.submitAdd()
        #expect(fake.calls() == ["add lab"])
        vm.closeAdd()
        #expect(vm.add == nil)

        // config.json deleted: the status still lists the account, so no setup, and the plus
        // is off since `add` would fail.
        try fake.deleteConfig()
        vm.statusMayHaveChanged()
        #expect(!vm.canAdd && vm.setup == nil)
        vm.openAdd()
        #expect(vm.add == nil)
        #expect(fake.calls() == ["add lab"])
    }

    /// Management being off turns the plus off whatever setup says, and never changes whether
    /// the setup shows; with the tool there again, only `init` decides the plus.
    @Test @MainActor func managementOffChangesNoSetupAndKeepsThePlusOff() throws {
        for c in Self.cases {
            for off in ["chat", "no tool"] {
                let fake = try Self.fake(
                    c.config, status: c.status,
                    ambient: off == "chat" ? ["CLAUDE_CODE_CHILD_SESSION": "1"] : [:])
                let runner =
                    off == "chat"
                    ? fake.runner
                    : CLIRunner(
                        context: fake.context, candidates: [fake.home.appendingPathComponent("x")])
                let vm = ManageViewModel(
                    context: fake.context, runner: runner, clock: { ManageViewModelTests.now })
                #expect(!vm.isOn, "\(c), \(off)")
                #expect((vm.setup != nil) == c.setup, "\(c), \(off)")
                #expect(!vm.canAdd, "\(c), \(off)")
                vm.openAdd()
                #expect(vm.add == nil, "\(c), \(off)")
            }
        }
    }

    // MARK: Step by step

    /// One window through a whole setup and after it, each change made as the tool makes it:
    /// the setup goes with the first account and stays gone while any is left, whatever the
    /// roles and sign-ins, a failed read in between shows none, and it comes back only once
    /// no account is left.
    @Test @MainActor func theWindowShowsTheSetupOnlyUntilTheFirstAccount() async throws {
        let fake = try Fake(statusJson: nil, config: false)
        let vm = ManageViewModelTests.model(fake)
        vm.windowOpened()
        func step(
            _ name: String, config: ConfigFile = .one, _ rows: [String]?, _ shown: Bool,
            notice: String? = nil
        ) throws {
            try fake.files(config: config, status: rows.map { Self.status($0) })
            vm.statusMayHaveChanged()
            #expect((vm.setup != nil) == shown, "\(name)")
            #expect(vm.notice == notice, "\(name)")
            #expect(vm.canAdd == (config != .missing), "\(name)")
        }
        let signedOut = Self.row(
            "lab", Role.pool, Kind.token,
            #""state": "error", "error": { "code": "login_rejected", "text": "Rejected." }"#)
        let rejectedMain = Self.row(
            "me", Role.main, Kind.login,
            #""state": "error", "error": { "code": "login_rejected", "text": "Signed out." }"#)
        try step("before init", config: .missing, nil, true)
        try step("init, before its status", [], false, notice: Self.reading)
        try step("init", [Self.loginPool], false)
        try step("add lab", [Self.loginPool, Self.tokenAdded], false)
        try step("login lab", [Self.loginPool, Self.tokenRead], false)
        try step("config set-main me", [Self.loginMain, Self.tokenRead], false)
        try step("lab signed out", [Self.loginMain, signedOut], false)
        try step("me signed out", [rejectedMain, signedOut], false)
        try step("status gone", nil, false, notice: Self.reading)
        try fake.status(Self.garbage)
        vm.statusMayHaveChanged()
        #expect(vm.setup == nil && vm.notice == Self.garbageText)
        try step("status back", [Self.loginMain, Self.tokenRead], false)
        try step("config clear-main me", [Self.loginPool, Self.tokenRead], false)
        try step("remove lab", [Self.loginPool], false)
        try step("remove me, before the status is rebuilt", config: .empty, [Self.loginPool], true)
        try step("remove me, the last account", config: .empty, [], true)
        try step("init again", [Self.loginMain], false)
        try step("config.json deleted", config: .missing, [Self.loginMain], false)
        try step("both files gone", config: .missing, nil, true)
        #expect(fake.calls().isEmpty)
    }

    // MARK: Every file state, and the menu

    /// Each kind of status file the window can meet.
    static let statuses: [(name: String, json: String?)] = [
        ("no status", nil), ("unreadable", garbage), ("newer", newer),
        ("no account", status([])), ("init's account", status([loginPool])),
        ("main only", status([loginMain])), ("just added", status([loginPool, tokenAdded])),
        ("main and added", status([loginMain, tokenAdded])),
        ("main and signed in", status([loginMain, tokenRead])),
        ("added made main", status([loginPool, tokenMain])),
        ("folder not linked", status([loginPool, folderAdded])),
        ("unlisted main", status([oddMain, tokenRead])),
        ("unlisted main alone", status([oddMain])),
    ]

    /// The config.json the agreement grid walks: each one above, one with two accounts, one that
    /// reads as JSON but fails the config's rules, and a link the reader cannot check, which
    /// counts as there and does not read.
    static let configStates = ["missing", "empty", "one", "two", "unreadable", "invalid", "a link"]

    /// Over every config.json and every status file: the window's setup is the menu's, read by
    /// the menu's own controller from the same files, every time, and both follow the rule
    /// written out by hand: a config.json that reads decides by its account count alone, and
    /// without one the status decides, a failed or newer read beside a config.json never zero.
    @Test @MainActor func theMenuAndTheWindowAgreeInEveryFileState() throws {
        var shown: Set<String> = []
        var checked = 0
        for config in Self.configStates {
            for status in Self.statuses + [("a link", "link")] {
                let fake = try Fake(statusJson: nil, config: false)
                switch config {
                case "missing": break
                case "empty": try fake.write(.empty)
                case "one": try fake.write(.one)
                case "two":
                    try fake.writeConfig(accounts: [
                        Account(label: "me", kind: Kind.login, role: Role.main, email: nil),
                        Account(label: "lab", kind: Kind.token, role: Role.pool, email: nil),
                    ])
                case "unreadable": try fake.write(.unreadable)
                case "invalid": try fake.writeInvalidConfig()
                default: try fake.linkConfig()
                }
                switch status.json {
                case nil: break
                case "link": try fake.linkStatus()
                case let json?: try fake.status(json)
                }
                let vm = ManageViewModelTests.model(fake)
                let menu = MenuController(context: fake.context, runner: fake.runner)
                let place = "config \(config), \(status.name)"
                let reader = StatusReader(context: fake.context)
                let present = reader.configExists()
                #expect(present == (config != "missing"), "\(place)")
                let counts = ["empty": 0, "one": 1, "two": 2]
                let count = counts[config]
                #expect(reader.validConfig()?.accounts.count == count, "\(place)")
                let load = reader.load()
                let rule: Bool
                if let count {
                    rule = count == 0
                } else {
                    switch load {
                    case .loaded(let snapshot): rule = snapshot.accounts.isEmpty
                    case .missing, .unreadable: rule = !present
                    case .newerSchema: rule = false
                    }
                }
                #expect((vm.setup != nil) == rule, "\(place): the rule")
                #expect(vm.setup == menu.screen.checklist, "\(place): the menu's setup")
                #expect(
                    vm.setup
                        == SetupChecklist.make(
                            configExists: present, configAccounts: count, status: load),
                    "\(place)")
                #expect(vm.registered == present && vm.canAdd == present, "\(place)")
                if rule {
                    #expect(menu.screen == .setup(SetupChecklist.first), "\(place)")
                    #expect(vm.rows.isEmpty, "\(place): no account listed beside the setup")
                    #expect(vm.notice != Self.noAccounts, "\(place)")
                    shown.insert(place)
                } else if case .loaded(let snapshot) = load,
                    snapshot.accounts.contains(where: { ConfigValidator.isValidLabel($0.label) })
                {
                    #expect(!vm.rows.isEmpty, "\(place): the accounts the status lists")
                }
                vm.openAdd()
                #expect((vm.add != nil) == present, "\(place)")
                checked += 1
            }
        }
        #expect(checked == Self.configStates.count * (Self.statuses.count + 1))
        // A config.json with no account shows the setup beside every status file, an older one
        // that lists accounts included; one with an account shows it beside none.
        for status in Self.statuses.map(\.name) + ["a link"] {
            #expect(shown.contains("config empty, \(status)"), "\(status)")
            #expect(!shown.contains("config one, \(status)"), "\(status)")
            #expect(!shown.contains("config two, \(status)"), "\(status)")
        }
        #expect(
            shown.subtracting(
                Self.statuses.map { "config empty, \($0.name)" } + ["config empty, a link"])
                == [
                    "config missing, no status", "config missing, unreadable",
                    "config missing, no account", "config missing, a link",
                    "config unreadable, no account", "config invalid, no account",
                    "config a link, no account",
                ], "\(shown)")
    }
}

extension ManageViewModelTests.Fake {
    var statusURL: URL { context.dataRoot.appendingPathComponent("state/status.json") }
    var configURL: URL { context.dataRoot.appendingPathComponent(ConfigStore.fileName) }

    func deleteStatus() throws {
        if FileManager.default.fileExists(atPath: statusURL.path)
            || (try? FileManager.default.destinationOfSymbolicLink(atPath: statusURL.path)) != nil
        {
            try FileManager.default.removeItem(at: statusURL)
        }
    }

    func deleteConfig() throws {
        if FileManager.default.fileExists(atPath: configURL.path)
            || (try? FileManager.default.destinationOfSymbolicLink(atPath: configURL.path)) != nil
        {
            try FileManager.default.removeItem(at: configURL)
        }
    }

    /// A config.json with these accounts, as `remove` of the last one leaves it with none.
    func writeConfig(accounts: [Account]) throws {
        try ConfigStore(context: context).save(Config(accounts: accounts))
    }

    /// Sets the files the window reads: this config.json, and this status file or none.
    func files(config: ManageSetupTests.ConfigFile, status json: String?) throws {
        try write(config)
        try deleteStatus()
        if let json { try status(json) }
    }

    /// Puts this config.json in place, or takes it away.
    func write(_ config: ManageSetupTests.ConfigFile) throws {
        try deleteConfig()
        switch config {
        case .missing: break
        case .empty: try writeConfig(accounts: [])
        case .one: try writeConfig()
        case .unreadable:
            try NoFollowWriter(root: context.dataRoot).put(
                Data("not a config".utf8), folders: [], name: ConfigStore.fileName)
        }
    }

    /// A config.json that reads as JSON and fails the config's rules: a label the tool refuses.
    func writeInvalidConfig() throws {
        try deleteConfig()
        let text =
            #"{ "schemaVersion": 1, "accounts": [ { "label": "Bad Label", "kind": "token", "role": "pool" } ] }"#
        try NoFollowWriter(root: context.dataRoot).put(
            Data(text.utf8), folders: [], name: ConfigStore.fileName)
    }

    /// A link where the status file goes, to a sound status file: the window refuses to read it.
    func linkStatus() throws {
        let target = home.appendingPathComponent("linked-status.json")
        try Data(ManageSetupTests.status([ManageSetupTests.loginMain]).utf8).write(to: target)
        try deleteStatus()
        try NoFollowWriter(root: context.dataRoot).prepare(folders: ["state"])
        try FileManager.default.createSymbolicLink(at: statusURL, withDestinationURL: target)
    }

    /// A link where config.json goes: the reader cannot check it, so it counts as there.
    func linkConfig() throws {
        let target = home.appendingPathComponent("linked-config.json")
        try Data("{}".utf8).write(to: target)
        try deleteConfig()
        try NoFollowWriter(root: context.dataRoot).prepare(folders: [])
        try FileManager.default.createSymbolicLink(at: configURL, withDestinationURL: target)
    }
}
