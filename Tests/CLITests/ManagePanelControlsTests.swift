import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// What the panel adds to its rows: each row one VoiceOver element that ignores the views inside
/// it, Add main role on a pool account's Role row and the Terminal command that takes the role
/// off on a main account's, a State that wraps whole, a folder account's Shared sessions row with
/// the sheet its buttons open, and the reveal of the Sign-in group when the menu's fix opens the
/// window. Views are read by reflection or laid out off screen, and the reveal is hosted in a
/// borderless window placed off every screen and never ordered in.
extension ManageDetailViewTests {
    // MARK: One element per row

    /// The type names of a modifier's parts, which name an element's child behavior.
    static func behavior(of modifier: Any) -> [String] {
        TipMarkTests.parts(of: modifier).map { String(describing: type(of: $0)) }
    }

    /// The modifier a plain view's one modifier is, read from `view`.
    static func modifier(of view: Any) -> Any? {
        Mirror(reflecting: view).children.first { $0.label == "modifier" }?.value
    }

    /// Each accessibility label `value` sets, with whether the element it labels ignores the
    /// views inside it, as `.accessibilityElement(children: .ignore)` makes it.
    static func labelledElements(in value: Any) throws -> [(label: String, ignores: Bool)] {
        let key = try #require(TipMarkTests.entryKey(Color.clear.accessibilityLabel("x")))
        let ignore = try #require(
            modifier(of: Color.clear.accessibilityElement(children: .ignore)).map(behavior(of:)))
        let contain = try #require(
            modifier(of: Color.clear.accessibilityElement(children: .contain)).map(behavior(of:)))
        // The two behaviors read apart, so the check below can tell them apart.
        try #require(ignore != contain)
        var found: [(String, Bool)] = []
        for part in TipMarkTests.parts(of: value) {
            let children = Mirror(reflecting: part).children
            guard String(describing: type(of: part)).hasPrefix("ModifiedContent<"),
                let content = children.first(where: { $0.label == "content" })?.value,
                let modifier = children.first(where: { $0.label == "modifier" })?.value
            else { continue }
            let labels = TipMarkTests.accessibility(in: modifier).filter { $0.key == key }
                .flatMap(\.texts)
            guard !labels.isEmpty else { continue }
            let inner = Self.modifier(of: content).map(behavior(of:))
            found.append((labels.joined(), inner == ignore))
        }
        return found
    }

    /// For every kind and state, each row the panel draws itself is one element that ignores
    /// the views inside it, so VoiceOver reads its name and value once; only the end choices and
    /// the fix, which hold controls, are groups that contain them.
    @Test func eachDetailRowIsOneElementThatIgnoresItsParts() throws {
        try Self.expectRowElementsInTheCode()
        // Below macOS 27 SwiftUI keeps the elements where no reader can follow.
        guard #available(macOS 27, *) else { return }
        let states = [
            #""state": "ok""#,
            #""state": "error", "error": { "code": "login_rejected", "text": "Out." }"#,
            #""state": "ended", "error": { "code": "account_ended", "text": "Ended." }"#,
        ]
        var rows = 0
        for (name, fields) in Self.kinds {
            for state in states {
                let panel = try Self.panel(
                    fields.replacingOccurrences(of: #""state": "ok""#, with: state))
                let found = try Self.labelledElements(in: Self.view(panel).body)
                let place = "\(name) \(state)"
                #expect(found.count >= 12, "\(place): \(found.map(\.label))")
                for (label, ignores) in found {
                    let group = label == "Fix" || label == "Ends"
                    #expect(ignores == !group, "\(place): \(label)")
                }
                // The rows the panel draws by hand, each among them.
                var named = [
                    panel.account.role.spoken, panel.limited.spoken, panel.inUse.spoken,
                    "State, \(panel.signInText)", panel.latestEnd.spoken, panel.warning.spoken,
                ]
                if panel.kind == .folder {
                    named += [
                        "Shared settings, \(panel.sharedText ?? "")", "Shared sessions, On",
                        "Folder, \(panel.folderPath ?? "")",
                    ]
                }
                for label in named {
                    #expect(
                        found.contains { $0.label == label && $0.ignores }, "\(place): \(label)")
                }
                rows += found.count
            }
        }
        #expect(rows > 100)
        // A usage row too.
        let panel = try Self.panel(Self.token)
        for row in panel.usage {
            let found = try Self.labelledElements(in: UsageRowView(row: row, palette: .light).body)
            #expect(found.count == 1 && found[0].label == row.spoken && found[0].ignores)
        }
    }

    /// The code of the window's content from the brace after `marker` to the one that closes it, on
    /// one line and with its string text.
    static func codeBlock(_ marker: String) throws -> String {
        ColorSchemeTests.folded(
            try #require(
                AppSurfaceTests.block(
                    after: marker, in: try AppSurfaceTests.source("Manage/ManageContent.swift")),
                "\(marker)"))
    }

    // MARK: The main role

    /// The texts and buttons of a view in the order its body declares them, a button as its
    /// title in brackets.
    static func sequence(in value: Any) -> [String] {
        TipMarkTests.parts(of: value).compactMap { part in
            if let text = part as? Text { return ViewTree.texts(in: text).first }
            if let button = part as? ChromeButton { return "[\(button.title)]" }
            return nil
        }
    }

    /// A pool account's Role row ends with Add main role, which VoiceOver names with the account
    /// and hints, as its tip says, that other main accounts keep theirs, and which calls the
    /// window's action; a main account's row has none, and the button is off while nothing can
    /// run.
    @Test func addMainRoleSitsOnAPoolAccountsRoleRow() throws {
        // On every system: the control from the view model, and its row, words, tip and action
        // from the code.
        for (name, fields) in Self.kinds {
            for canAct in [true, false] {
                let panel = ManageBuilder.panel(
                    try Self.account(fields), settings: ManageSettings(), now: Self.now,
                    checked: Self.generated, canAct: canAct)
                let place = "\(name) \(canAct)"
                let control = panel.isMain ? nil : AddMainRoleControl(enabled: canAct)
                #expect(panel.addMainRole == control, "\(place)")
                // The button's name for VoiceOver ends with this label.
                if control != nil { #expect(panel.label == "lab", "\(place)") }
            }
        }
        let account = try Self.codeBlock("private var account: some View")
        #expect(
            account.contains(
                #"detailRow(panel.account.role) { if let control = panel.addMainRole { ChromeButton( title: "Add main role", small: true, enabled: control.enabled, accessibility: "Add the main role to \(panel.label)", outlined: true, action: actions.addMainRole ) .help(ManageTips.addMainRole) .accessibilityHint(ManageTips.addMainRole)"#
            ))
        for call in ["ChromeButton(", ".help(", ".accessibilityHint("] {
            #expect(account.components(separatedBy: call).count == 2, "\(call)")
        }
        try Self.expectRowElementsInTheCode()
        #expect(ManageTips.addMainRole == Self.mainRoleTip)
        // The window's own words never name the command it runs or the one it shows.
        let source = try AppSurfaceTests.source("Manage/ManageContent.swift")
        #expect(!source.contains("set-main") && !source.contains("clear-main"))
        // Below macOS 27 the tree readers cannot follow the button's help tag.
        guard #available(macOS 27, *) else { return }
        final class Count { var made = 0 }
        for (name, fields) in Self.kinds {
            for canAct in [true, false] {
                let count = Count()
                var actions = ManageActions()
                actions.addMainRole = { count.made += 1 }
                let panel = ManageBuilder.panel(
                    try Self.account(fields), settings: ManageSettings(), now: Self.now,
                    checked: Self.generated, canAct: canAct)
                let body = ManagePanelView(
                    panel: panel, endsDate: .constant("2026-12-01"), actions: actions,
                    removeEnabled: true
                ).body
                let buttons = ViewTree.all(ChromeButton.self, in: body).filter {
                    $0.title == "Add main role"
                }
                let place = "\(name) \(canAct)"
                guard panel.addMainRole != nil else {
                    #expect(buttons.isEmpty && panel.isMain, "\(place)")
                    continue
                }
                try #require(buttons.count == 1, "\(place)")
                let button = buttons[0]
                #expect(button.accessibility == "Add the main role to lab", "\(place)")
                #expect(button.enabled == canAct && button.small && button.outlined, "\(place)")
                button.action()
                #expect(count.made == 1, "\(place)")
                // Its tip, as a help tag and as what VoiceOver hints, word for word.
                #expect(
                    TipMarkTests.helpTags(in: body).contains([Self.mainRoleTip]), "\(place)")
                let hint = try #require(
                    TipMarkTests.entryKey(Color.clear.accessibilityHint("x")))
                // A folder account's Stop sharing hints its own tip further down.
                let others = panel.kind == .folder ? [[ManageTips.stopSharing]] : []
                #expect(
                    TipMarkTests.accessibility(in: body).filter { $0.key == hint }.map(\.texts)
                        == [[Self.mainRoleTip]] + others, "\(place)")
                // On the Role row: after the role's words and before the email's row.
                let order = Self.sequence(in: body)
                let made = try #require(order.firstIndex(of: "[Add main role]"), "\(place)")
                let role = try #require(order.firstIndex(of: "Role"), "\(place)")
                let email = try #require(order.firstIndex(of: "Email"), "\(place)")
                #expect(role < made && made < email, "\(place): \(order)")
                #expect(
                    order[role..<made].allSatisfy { ["Role", "Pool", "Role, Pool"].contains($0) },
                    "\(place): \(order)")
            }
        }
    }

    static let mainRoleTip =
        "Gives this account the main role and its reserve, and turns its Fable launches off unless you allowed them. Other main accounts keep theirs."

    /// A main account's Role row says how the role comes off, in Terminal only: the line, then
    /// `agent-balancer config clear-main <label>` with Copy, which VoiceOver names. Its Copy
    /// copies and does nothing else, so the window never runs it; no pool account shows it.
    @Test func aMainAccountsRoleRowShowsTheClearMainCommand() throws {
        final class Calls { var made: [String] = [] }
        let line = "To remove the main role, run this in Terminal."
        for (name, fields) in Self.kinds {
            for role in [Role.main, Role.pool] {
                let calls = Calls()
                var actions = ManageActions()
                actions.copy = { calls.made.append("copy " + $0) }
                actions.select = { _ in calls.made.append("select") }
                actions.openAdd = { calls.made.append("openAdd") }
                actions.openRemove = { calls.made.append("openRemove") }
                actions.signIn = { calls.made.append("signIn") }
                actions.changeEnds = { _ in calls.made.append("changeEnds") }
                actions.stepEndDate = { _ in calls.made.append("stepEndDate") }
                actions.finishEndDate = { calls.made.append("finishEndDate") }
                actions.openUsagePage = { _ in calls.made.append("openUsagePage") }
                actions.addMainRole = { calls.made.append("addMainRole") }
                actions.revealedSignIn = { calls.made.append("revealedSignIn") }
                let roled =
                    fields.replacingOccurrences(
                        of: #""role": "pool""#, with: #""role": "\#(role)""#
                    )
                    .replacingOccurrences(of: #""role": "main""#, with: #""role": "\#(role)""#)
                let panel = try Self.panel(roled)
                let body = ManagePanelView(
                    panel: panel, endsDate: .constant("2026-12-01"), actions: actions,
                    removeEnabled: true
                ).body
                let label = panel.label
                let command = "agent-balancer config clear-main \(label)"
                let shown = ViewTree.all(CommandField.self, in: body).filter {
                    $0.command.contains("clear-main")
                }
                let texts = ViewTree.texts(in: body)
                let place = "\(name) \(role)"
                guard role == Role.main else {
                    #expect(shown.isEmpty && !texts.contains(line), "\(place)")
                    continue
                }
                try #require(shown.count == 1, "\(place)")
                #expect(shown[0].command == command, "\(place)")
                #expect(
                    CopyChip(text: command, what: "command", copy: { _ in }).spoken
                        == "Copy the command that removes the main role from \(label)")
                shown[0].copy(shown[0].command)
                #expect(calls.made == ["copy " + command], "\(place): \(calls.made)")
                // Under the Role row, before the email's row.
                let order = Self.sequence(in: body)
                let roleAt = try #require(order.firstIndex(of: "Role"), "\(place)")
                let said = try #require(order.firstIndex(of: line), "\(place)")
                let email = try #require(order.firstIndex(of: "Email"), "\(place)")
                #expect(roleAt < said && said < email, "\(place): \(order)")
                #expect(!order.contains("[Add main role]"), "\(place)")
            }
        }
    }

    // MARK: The State, whole at the smallest width

    /// A folder account signed out since another day, with its ? and Sign in again..., in the
    /// detail pane of the window at its smallest width, drawn off screen: the State wraps to a
    /// second line rather than cutting "Signed out since ..." short, so the panel grows over the
    /// same account with a short state, and the State's text sets no line limit.
    @Test func theStateWrapsWholeAtTheSmallestWidth() throws {
        let folder =
            #""label": "lab", "email": "lab@example.com", "role": "pool", "kind": "folder", "linked": true, "state": "error", "error": { "code": "login_rejected", "text": "Logged out." }"#
        let long = try Self.panel(folder + #", "stateSince": "2026-11-03T20:40:00Z""#)
        let short = try Self.panel(folder)
        #expect(long.signInText.hasPrefix("Signed out since ") && long.signInText.count >= 30)
        #expect(short.signInText == "Signed out")
        #expect(long.signIn?.mode == .run && long.signInTip != nil)
        // The detail pane beside the 196-point list and its separator.
        func height(_ panel: ManagePanel, window: CGFloat) throws -> CGFloat {
            let view = ManagePanelView(
                panel: panel, endsDate: .constant("2026-12-01"), actions: ManageActions(),
                removeEnabled: true
            )
            .environment(\.flatMaterials, true).environment(\.colorScheme, .light)
            .frame(width: window - 197)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            return CGFloat(try #require(renderer.cgImage).height) / 2
        }
        // A second line of the state, less the Sign in button's height it now outgrows.
        let smallest = ManageWindowView.minimumSize.width
        let grown = try height(long, window: smallest) - height(short, window: smallest)
        #expect(grown >= 8 && grown <= 20, "\(grown)")
        // At the opening width the state takes the room before the button and keeps one line.
        let opening = ManageWindowView.openingSize.width
        #expect(try height(long, window: opening) == height(short, window: opening))
        let source = ColorSchemeTests.folded(
            try AppSurfaceTests.source("Manage/ManageContent.swift"))
        let state = try #require(
            source.range(of: "Text(panel.signInText).font(.ui(13))").map {
                String(source[$0.lowerBound...].prefix(120))
            })
        #expect(state.contains(".fixedSize(horizontal: false, vertical: true)"), "\(state)")
        #expect(!source.contains("Text(panel.signInText).font(.ui(13)).lineLimit"))
    }

    /// Through the window: Add main role runs `config set-main` for the selected account and the
    /// bar names it, and the panel offers it no more once the status says main.
    @Test func addMainRoleRunsThroughTheWindowsModel() async throws {
        let status = """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
              "accounts": [ { "label": "me", "role": "main", "kind": "login", "state": "ok" },
                { "label": "lab", "role": "pool", "kind": "token", "state": "ok" } ] }
            """
        let home = try ManageLookTests.SetupHome(config: true, status: status)
        home.model.selection = "lab"
        let content = try ManageLookTests.windowContent(home.model)
        #expect(content.panel?.addMainRole == AddMainRoleControl(enabled: true))
        content.actions.addMainRole()
        let deadline = Date().addingTimeInterval(MainActorWait.ceiling)
        while home.model.bar == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(home.model.bar?.command == "agent-balancer config set-main lab")
        #expect(home.model.bar?.ok == true)
        try home.files(config: true, status: status.replacingOccurrences(of: "pool", with: "main"))
        home.model.reload()
        #expect(try ManageLookTests.windowContent(home.model).panel?.addMainRole == nil)
    }

    // MARK: No 5-hour limit

    /// `fields` with the status's advice to set no-limit for `label`.
    static func advised(_ fields: String, label: String) -> String {
        #""fiveHourSuggestion": { "since": "2026-11-01T20:00:00Z", "command": "agent-balancer config set \#(label) no-limit five_hour" }, "#
            + fields
    }

    /// Where the status advises the setting, a main account shows the sentence the CLI prints and
    /// the command to copy. A pool account shows neither, and no account has a button: the tool
    /// decides the setting for a pool account. With no advice there is nothing.
    @Test(.localZone("America/Los_Angeles"))
    func theAdviceShowsTheCommandOnAMainAccountOnly() throws {
        #expect(
            try Self.codeBlock("private var fiveHourBox: some View").contains(
                "if let hint = panel.fiveHour { VStack(alignment: .leading, spacing: 4) { Text(hint.text)"
            ))
        for (name, fields) in Self.kinds {
            for advice in [true, false] {
                for canAct in [true, false] {
                    let place = "\(name) \(advice) \(canAct)"
                    let label = name == "login" ? "me" : "lab"
                    let panel = ManageBuilder.panel(
                        try Self.account(advice ? Self.advised(fields, label: label) : fields),
                        settings: ManageSettings(), now: Self.now, checked: Self.generated,
                        canAct: canAct)
                    let body = ManagePanelView(
                        panel: panel, endsDate: .constant("2026-12-01"), actions: ManageActions(),
                        removeEnabled: true
                    ).body
                    let buttons = ViewTree.all(ChromeButton.self, in: body).filter {
                        $0.title == "Set no 5-hour limit"
                    }
                    let commands = ViewTree.all(CommandField.self, in: body).map(\.command)
                        .filter { $0.hasSuffix("no-limit five_hour") }
                    let texts = Self.sequence(in: body).filter { $0.contains("since Nov 1") }
                    #expect(buttons.isEmpty, "\(place)")
                    guard advice, panel.isMain else {
                        #expect(commands.isEmpty && texts.isEmpty, "\(place)")
                        continue
                    }
                    #expect(
                        commands == ["agent-balancer config set me no-limit five_hour"], "\(place)")
                    #expect(
                        texts == [
                            "No five-hour window seen since Nov 1. If this plan has none, run:"
                        ], "\(place)")
                }
            }
        }
    }

    /// The setting would leave a main account without its guard, so while it is on, a pool
    /// account's Role row says so under Add main role, with the Terminal command that takes the
    /// setting off, its Copy, and nothing that runs it. No other account shows it.
    @Test func whileTheSettingIsOnAddMainRoleSaysTheGuardIsOff() throws {
        final class Calls { var made: [String] = [] }
        let line =
            "While No 5-hour limit is on, the main role has no guard for 5-hour use the tool cannot read. To put the guard back, run this in Terminal."
        for role in [Role.pool, Role.main, "reserve"] {
            for kind in [Kind.login, Kind.token, Kind.folder] {
                for set in [true, false] {
                    let calls = Calls()
                    var actions = ManageActions()
                    actions.copy = { calls.made.append("copy " + $0) }
                    let place = "\(role) \(kind) \(set)"
                    let panel = try Self.panel(
                        #""label": "lab", "role": "\#(role)", "kind": "\#(kind)", "state": "ok""#
                            + (set ? #", "noLimit": ["five_hour"]"# : ""))
                    let body = ManagePanelView(
                        panel: panel, endsDate: .constant("2026-12-01"), actions: actions,
                        removeEnabled: true
                    ).body
                    let shown = ViewTree.all(CommandField.self, in: body).filter {
                        $0.command.contains("no-limit")
                    }
                    let order = Self.sequence(in: body)
                    guard role == Role.pool, set else {
                        #expect(shown.isEmpty && !order.contains(line), "\(place)")
                        continue
                    }
                    try #require(shown.count == 1, "\(place)")
                    #expect(
                        shown[0].command == "agent-balancer config set lab no-limit none",
                        "\(place)")
                    shown[0].copy(shown[0].command)
                    #expect(
                        calls.made == ["copy agent-balancer config set lab no-limit none"],
                        "\(place)")
                    let role = try #require(order.firstIndex(of: "Role"), "\(place)")
                    let said = try #require(order.firstIndex(of: line), "\(place)")
                    let email = try #require(order.firstIndex(of: "Email"), "\(place)")
                    #expect(role < said && said < email, "\(place): \(order)")
                    // Below macOS 27 the tree readers cannot follow the button's help tag.
                    if #available(macOS 27, *) {
                        let button = try #require(
                            order.firstIndex(of: "[Add main role]"), "\(place)")
                        #expect(role < button && button < said, "\(place): \(order)")
                    }
                }
            }
        }
    }

    /// A pool account the tool detected gets its 5-hour guard back with the main role, so its Role
    /// row says so under Add main role, with the Terminal command that keeps it in picks without
    /// the guard. A main account and an account with the limit show nothing.
    @Test func aDetectedAccountsAddMainRoleSaysTheGuardComesBack() throws {
        let line =
            "The readings show no 5-hour limit. With the main role it gets its 5-hour guard back and is left out of picks until a reading shows a 5-hour window. To keep it in picks without the guard, run this in Terminal."
        let detected =
            #", "noLimitDetected": ["five_hour"], "noLimitDetectedSince": "2026-11-01T20:00:00Z""#
        for role in [Role.pool, Role.main] {
            for found in [true, false] {
                let place = "\(role) \(found)"
                let panel = try Self.panel(
                    #""label": "lab", "role": "\#(role)", "kind": "token", "state": "ok""#
                        + (found ? detected : ""))
                let body = ManagePanelView(
                    panel: panel, endsDate: .constant("2026-12-01"), actions: ManageActions(),
                    removeEnabled: true
                ).body
                let shown = ViewTree.all(CommandField.self, in: body).filter {
                    $0.command.contains("no-limit")
                }
                let order = Self.sequence(in: body)
                guard role == Role.pool, found else {
                    #expect(shown.isEmpty && !order.contains(line), "\(place)")
                    continue
                }
                try #require(shown.count == 1, "\(place)")
                #expect(shown[0].command == "agent-balancer config set lab no-limit five_hour")
                let said = try #require(order.firstIndex(of: line), "\(place)")
                let email = try #require(order.firstIndex(of: "Email"), "\(place)")
                #expect(said < email)
            }
        }
    }

    /// A pool account that the tool detected shows Detected in its No 5-hour limit row, the row
    /// of the setting shows On, and neither has a button.
    @Test func theNoLimitRowSaysDetectedAndHasNoButton() throws {
        func status(_ fields: String) -> String {
            """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
              "accounts": [ { "label": "me", "role": "main", "kind": "login", "state": "ok" },
                { \(fields) "label": "lab", "role": "pool", "kind": "token", "state": "ok" } ] }
            """
        }
        let week =
            #""weekly": { "usedPercent": 12.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" }, "#
        let detected =
            #""noLimitDetected": ["five_hour"], "noLimitDetectedSince": "2026-11-01T20:00:00Z", "#
            + week
        let home = try ManageLookTests.SetupHome(config: true, status: status(detected))
        home.model.selection = "lab"
        let panel = try #require(try ManageLookTests.windowContent(home.model).panel)
        #expect(panel.noLimit.value == "Detected" && panel.fiveHour == nil)
        try home.files(config: true, status: status(#""noLimit": ["five_hour"],"# + detected))
        home.model.reload()
        let set = try #require(try ManageLookTests.windowContent(home.model).panel)
        #expect(set.noLimit.value == "On")
        try home.files(config: true, status: status(#""noLimit": [],"# + week))
        home.model.reload()
        let none = try #require(try ManageLookTests.windowContent(home.model).panel)
        #expect(none.noLimit.value == "Off")
    }

    // MARK: Shared sessions

    /// Off holds Share sessions, On holds Stop sharing, and a broken link both, right after the
    /// row's words, in the Sign-in group under Shared settings. VoiceOver names each with the
    /// account and hints its tip. A click only asks, for the change its button names, and no other
    /// kind of account has a button. The model and the code prove it on every system; the built
    /// buttons are read on macOS 27 and later.
    @Test func theSharedSessionsRowHoldsTheButtonThatAsks() throws {
        try Self.expectRowElementsInTheCode()
        #expect(
            try Self.codeBlock("private func sharedSessions(")
                == "{ detailRow(control.row) { if control.offersShare { sharingButton(on: true, enabled: control.enabled) } if control.offersStop { sharingButton(on: false, enabled: control.enabled) } } }"
        )
        #expect(
            try Self.codeBlock("private func sharingButton(").hasPrefix(
                #"{ let title = ConfirmSheet.button(on: on) let tip = on ? ManageTips.shareSessions : ManageTips.stopSharing return ChromeButton( title: title, small: true, enabled: enabled, accessibility: "\(title) for \(panel.label)", outlined: true, action: { actions.openSharing(on) } ) .fixedSize() .help(tip).accessibilityHint(tip)"#
            ))
        final class Calls { var made: [String] = [] }
        let broken = #""warnings": [ { "code": "sessions_link_broken", "text": "Broken." } ]"#
        let states: [(fields: String, value: String, titles: [String])] = [
            (#""sessionsShared": false"#, "Off", ["Share sessions"]),
            (#""sessionsShared": true"#, "On", ["Stop sharing"]),
            (#""sessionsShared": false, "# + broken, "Broken", ["Share sessions", "Stop sharing"]),
            (#""sessionsShared": null"#, "Not known", ["Share sessions"]),
        ]
        let tips = [
            "Share sessions":
                "Chats on this account, your login account, your token accounts and any other account that shares can then list and message each other.",
            "Stop sharing":
                "This account's chats then list and message only each other. Chats on your other accounts no longer see them.",
        ]
        #expect([true, false].map(ConfirmSheet.button) == ["Share sessions", "Stop sharing"])
        #expect(
            [ManageTips.shareSessions, ManageTips.stopSharing]
                == [tips["Share sessions"], tips["Stop sharing"]])
        for kind in [Kind.folder, Kind.token, Kind.login] {
            for state in states {
                for canAct in [true, false] {
                    let place = "\(kind) \(state.value) \(canAct)"
                    let panel = ManageBuilder.panel(
                        try Self.account(
                            #""label": "lab", "role": "pool", "kind": "\#(kind)", "state": "ok", "#
                                + state.fields),
                        settings: ManageSettings(), now: Self.now, checked: Self.generated,
                        canAct: canAct)
                    let calls = Calls()
                    var actions = ManageActions()
                    actions.copy = { calls.made.append("copy " + $0) }
                    actions.openSharing = { calls.made.append("ask \($0)") }
                    let body = ManagePanelView(
                        panel: panel, endsDate: .constant("2026-12-01"), actions: actions,
                        removeEnabled: true
                    ).body
                    let buttons = ViewTree.all(ChromeButton.self, in: body).filter {
                        tips.keys.contains($0.title)
                    }
                    let order = Self.sequence(in: body)
                    guard kind == Kind.folder else {
                        #expect(panel.sharedSessions == nil && buttons.isEmpty, "\(place)")
                        #expect(!order.contains("Shared sessions"), "\(place)")
                        continue
                    }
                    #expect(
                        panel.sharedSessions
                            == SharedSessionsControl(
                                row: DetailRow(name: "Shared sessions", value: state.value),
                                offersShare: state.titles.contains("Share sessions"),
                                offersStop: state.titles.contains("Stop sharing"),
                                enabled: canAct), "\(place)")
                    let settings = try #require(
                        order.firstIndex(of: "Shared settings"), "\(place)")
                    let row = try #require(order.firstIndex(of: "Shared sessions"), "\(place)")
                    let warnings = try #require(order.firstIndex(of: "Warnings"), "\(place)")
                    #expect(settings < row && row < warnings, "\(place): \(order)")
                    // Below macOS 27 the tree readers cannot follow the buttons' help tags.
                    guard #available(macOS 27, *) else { continue }
                    #expect(buttons.map(\.title) == state.titles, "\(place)")
                    #expect(
                        buttons.allSatisfy { $0.enabled == canAct && $0.small && $0.outlined },
                        "\(place)")
                    #expect(
                        buttons.map(\.accessibility) == state.titles.map { $0 + " for lab" },
                        "\(place)")
                    for button in buttons { button.action() }
                    #expect(
                        calls.made == state.titles.map { "ask \($0 == "Share sessions")" },
                        "\(place): \(calls.made)")
                    let first = try #require(
                        order.firstIndex(of: "[\(state.titles[0])]"), "\(place)")
                    let words = ["Shared sessions", state.value, "Shared sessions, \(state.value)"]
                    #expect(
                        row < first && first < warnings
                            && order[row..<first].allSatisfy(words.contains),
                        "\(place): \(order)")
                    let expected = state.titles.compactMap { tips[$0] }
                    let tags = TipMarkTests.helpTags(in: body).flatMap { $0 }
                    #expect(tags.filter(tips.values.contains) == expected, "\(place)")
                    let hint = try #require(
                        TipMarkTests.entryKey(Color.clear.accessibilityHint("x")))
                    let hints = TipMarkTests.accessibility(in: body).filter { $0.key == hint }
                        .flatMap(\.texts)
                    #expect(hints.filter(tips.values.contains) == expected, "\(place)")
                }
            }
        }
    }

    /// A folder account that is not linked has Share settings, or Repair when its link broke,
    /// under the row's words, with its tip. A click only asks. A linked folder, a token account
    /// and a login account have no such button.
    @Test func theSharedSettingsRowHoldsTheButtonThatListsFirst() throws {
        final class Calls { var made: [String] = [] }
        let broken = #""error": { "code": "settings_changed", "text": "Broken." }"#
        let cases: [(kind: String, fields: String, title: String?)] = [
            (Kind.folder, #""linked": false"#, "Share settings"),
            (Kind.folder, #""linked": false, "# + broken, "Repair"),
            (Kind.folder, #""linked": true"#, nil), (Kind.token, #""linked": false"#, nil),
            (Kind.login, #""linked": false"#, nil),
        ]
        for item in cases {
            for canAct in [true, false] {
                let place = "\(item.kind) \(item.fields) \(canAct)"
                let panel = ManageBuilder.panel(
                    try Self.account(
                        #""label": "lab", "role": "pool", "kind": "\#(item.kind)", "state": "ok", "#
                            + item.fields),
                    settings: ManageSettings(), now: Self.now, checked: Self.generated,
                    canAct: canAct)
                let calls = Calls()
                var actions = ManageActions()
                actions.openLink = { calls.made.append("ask") }
                let body = ManagePanelView(
                    panel: panel, endsDate: .constant("2026-12-01"), actions: actions,
                    removeEnabled: true
                ).body
                let titles = ["Share settings", "Repair"]
                let buttons = ViewTree.all(ChromeButton.self, in: body).filter {
                    titles.contains($0.title)
                }
                #expect(panel.linkButton == item.title, "\(place)")
                // Below macOS 27 the tree readers cannot follow the buttons' help tags.
                guard #available(macOS 27, *) else { continue }
                guard let title = item.title else {
                    #expect(buttons.isEmpty, "\(place)")
                    continue
                }
                #expect(buttons.map(\.title) == [title], "\(place)")
                #expect(buttons.allSatisfy { $0.enabled == canAct && $0.small && $0.outlined })
                #expect(buttons.map(\.accessibility) == [title + " for lab"], "\(place)")
                for button in buttons { button.action() }
                #expect(calls.made == ["ask"], "\(place)")
                let tip = ManageTips.sharedSettings(repair: title == "Repair")
                #expect(TipMarkTests.helpTags(in: body).flatMap { $0 }.contains(tip), "\(place)")
            }
        }
    }

    /// The sheet draws the words the model gives it, each live session on a line of its own, then
    /// Cancel and one button for yes. Both wait for a running command, and yes needs management on.
    @Test func theSharingSheetAsksOnceInTheModelsWords() throws {
        final class Calls { var made: [String] = [] }
        let allows =
            "Any chat on lab, on your login account, on a token account and on any other account that shares can then send instructions to any of the others. This includes a chat that skips permission prompts."
        let live =
            #", "inUse": { "count": 2, "sessions": [ { "id": "1a2b3c4d", "name": "build" }, { "id": "5e6f7a8b" } ] }"#
        for on in [true, false] {
            for use in ["", live, #", "inUse": { "count": 0, "sessions": [] }"#] {
                let sheet = ManageBuilder.sharingSheet(
                    SharingDraft(label: "lab", on: on),
                    accounts: [
                        try Self.account(
                            #""label": "lab", "role": "pool", "kind": "folder", "state": "ok""#
                                + use)
                    ])
                for (management, busy) in [(true, false), (true, true), (false, false)] {
                    let place = "\(on) \(use) \(management) \(busy)"
                    let calls = Calls()
                    let body = ConfirmSheetContent(
                        sheet: sheet, canConfirm: management, busy: busy,
                        cancel: { calls.made.append("cancel") },
                        confirm: { calls.made.append("confirm") }
                    ).body
                    let said = TipMarkTests.strings(in: body)
                    let words = [sheet.title, sheet.text] + [sheet.listTitle].compactMap { $0 }
                    for text in words + sheet.list {
                        #expect(said.contains(text), "\(place): \(text)")
                    }
                    #expect(said.contains(allows) == on, "\(place)")
                    #expect(said.contains(Self.working) == busy, "\(place)")
                    #expect(
                        said.contains("build (1a2b3c4d)") == (use == live)
                            && said.contains("5e6f7a8b") == (use == live), "\(place)")
                    let buttons = ViewTree.all(ChromeButton.self, in: body)
                    try #require(buttons.count == 2, "\(place)")
                    #expect(
                        buttons.map(\.title) == ["Cancel", on ? "Share sessions" : "Stop sharing"],
                        "\(place)")
                    #expect(
                        buttons.map(\.enabled) == [!busy, management && !busy], "\(place)")
                    for button in buttons { button.action() }
                    #expect(calls.made == ["cancel", "confirm"], "\(place)")
                }
            }
        }
    }

    static let working = "Working. This can take up to two minutes."

    /// Each sheet that waits for its command says so while it runs. The line keeps its room, so
    /// neither sheet jumps when the command is quick.
    @Test func aSheetSaysThatItsCommandRunsAndKeepsItsSize() {
        func remove(_ busy: Bool) -> RemoveSheetContent {
            RemoveSheetContent(
                draft: .constant(RemoveDraft(label: "lab", text: "It stops getting workers.")),
                canConfirm: true, busy: busy, actions: RemoveSheetActions())
        }
        func share(_ busy: Bool) -> ConfirmSheetContent {
            ConfirmSheetContent(
                sheet: ManageBuilder.sharingSheet(
                    SharingDraft(label: "lab", on: true), accounts: []),
                canConfirm: true, busy: busy)
        }
        for busy in [true, false] {
            for said in [
                TipMarkTests.strings(in: remove(busy).body),
                TipMarkTests.strings(in: share(busy).body),
            ] {
                #expect(said.contains(Self.working) == busy, "\(busy): \(said)")
            }
        }
        #expect(
            NSHostingView(rootView: remove(true)).fittingSize
                == NSHostingView(rootView: remove(false)).fittingSize)
        #expect(
            NSHostingView(rootView: share(true)).fittingSize
                == NSHostingView(rootView: share(false)).fittingSize)
    }

    /// The sheet for the longest label keeps its width and wraps the title whole, and however many
    /// sessions run, it stays inside the window at its smallest size.
    @Test func theSharingSheetStaysInsideTheSmallestWindow() throws {
        func size(_ label: String, sessions: Int, on: Bool) throws -> CGSize {
            let name = String(repeating: "wide name ", count: 8)
            let list = (0..<sessions).map {
                #"{ "id": "\#(String(format: "%08d", $0))", "name": "\#(name)" }"#
            }
            let sheet = ManageBuilder.sharingSheet(
                SharingDraft(label: label, on: on),
                accounts: [
                    try Self.account(
                        #""label": "\#(label)", "role": "pool", "kind": "folder", "state": "ok", "inUse": { "count": \#(sessions), "sessions": [ \#(list.joined(separator: ", ")) ] }"#
                    ),
                    // Another account that shares gives the sheet for stopping its longest words.
                    try Self.account(
                        #""label": "other", "role": "pool", "kind": "folder", "state": "ok", "sessionsShared": true"#
                    ),
                ])
            #expect(sheet.list.count == sessions)
            return NSHostingView(rootView: ConfirmSheetContent(sheet: sheet, canConfirm: true))
                .fittingSize
        }
        let longest = String(repeating: "m", count: 32)
        #expect(ConfigValidator.isValidLabel(longest))
        for on in [true, false] {
            let short = try size("lab", sessions: 0, on: on)
            let long = try size(longest, sessions: 0, on: on)
            #expect(short.width == 418 && long.width == 418, "\(on): \(short) \(long)")
            #expect(long.height >= short.height + 12, "\(on): the title is cut")
            // Each name takes two lines: two of them show whole, eight and forty scroll.
            var heights: [CGFloat] = [long.height]
            for sessions in [1, 2, 8, 40] {
                heights.append(try size(longest, sessions: sessions, on: on).height)
                #expect(
                    heights[heights.count - 1] <= ManageWindowView.minimumSize.height,
                    "\(on) \(sessions): \(heights)")
            }
            #expect(heights[0] < heights[1] && heights[1] + 24 < heights[2], "\(on): \(heights)")
            #expect(heights[2] < heights[3] && heights[3] == heights[4], "\(on): \(heights)")
        }
    }

    /// The questions about linking and about the hooks keep their width, wrap the longest label
    /// and a list line of 300 characters, and stay inside the smallest window however long the
    /// list is, since the list scrolls.
    @Test func theReviewSheetsStayInsideTheSmallestWindow() {
        let longest = String(repeating: "m", count: 32)
        let line = "  PreToolUse [" + String(repeating: "Bash|Read|", count: 30) + "] 0123456789ab"
        func size(_ ask: ReviewDraft.Ask, lines: Int) -> CGSize {
            let sheet = ManageBuilder.reviewSheet(
                ReviewDraft(
                    ask: ask, label: longest, kind: Kind.folder, email: nil,
                    command: .acceptHooks(digest: nil), lines: Array(repeating: line, count: lines))
            )
            return NSHostingView(rootView: ConfirmSheetContent(sheet: sheet, canConfirm: true))
                .fittingSize
        }
        for ask in [ReviewDraft.Ask.share(repair: false), .share(repair: true), .hooks] {
            let heights = [0, 1, 3, 40].map { size(ask, lines: $0).height }
            for lines in [0, 1, 40] {
                #expect(size(ask, lines: lines).width == 418, "\(ask) \(lines)")
            }
            for height in heights {
                #expect(height <= ManageWindowView.minimumSize.height, "\(ask): \(heights)")
            }
            // A long list scrolls, so forty lines take no more room than the most the list gets.
            #expect(heights[2] <= heights[3], "\(ask): \(heights)")
        }
    }

    /// Through the window: a click asks in the window's sheet and runs nothing, and the answer
    /// runs one `share-sessions` for the account it was asked about, whichever is selected since.
    /// The row then offers the way back. No view names the command, so none can run it past the
    /// sheet.
    @Test func sharingRunsThroughTheWindowsModel() async throws {
        func status(_ shared: Bool) -> String {
            """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
              "accounts": [ { "label": "me", "role": "main", "kind": "login", "state": "ok" },
                { "label": "lab", "role": "pool", "kind": "folder", "state": "ok",
                  "linked": true, "sessionsShared": \(shared) } ] }
            """
        }
        let home = try ManageLookTests.SetupHome(config: true, status: status(false))
        var heard: [String] = []
        let view = ManageWindowView(
            model: home.model, copy: { _ in }, announce: { heard.append($0) })
        for on in [true, false] {
            home.model.selection = "lab"
            let content = try ManageLookTests.windowContent(home.model)
            #expect(content.panel?.sharedSessions?.row.value == (on ? "Off" : "On"))
            let before = home.model.bar
            content.actions.openSharing(on)
            // Time enough for a command that the click had started to show.
            await AuthorizationGateTests.settle()
            #expect(home.model.sharing == SharingDraft(label: "lab", on: on))
            #expect(home.model.bar == before && !home.model.busy, "\(on): a click ran it")
            home.model.selection = "me"
            heard = []
            await view.answer { await home.model.confirmSharing() }
            #expect(
                home.model.bar?.command
                    == "agent-balancer share-sessions lab " + (on ? "on" : "off"))
            #expect(home.model.bar?.ok == true && home.model.sharing == nil, "\(on)")
            // The sheet is gone, so VoiceOver is told what the bar says now, once.
            #expect(heard == [ManageContent.barSpoken(home.model.bar)], "\(on)")
            #expect(heard.first?.hasSuffix("Done: Fine: share-sessions") == true, "\(heard)")
            await view.answer { await home.model.confirmSharing() }
            #expect(heard.count == 1, "\(on): nothing ran")
            try home.files(config: true, status: status(on))
            home.model.reload()
        }
        let window = ColorSchemeTests.folded(
            try AppSurfaceTests.source("Manage/ManageWindow.swift"))
        #expect(
            window.contains(
                ".sheet( isPresented: Binding( get: { model.sharing != nil }, set: { if !$0 { model.closeSharing() } }) ) { ConfirmSheetContent( sheet: model.sharingSheet, canConfirm: model.isOn, busy: model.busy, cancel: { model.closeSharing() }, confirm: { Task { await answer { await model.confirmSharing() } } } )"
            ))
        #expect(
            window.contains("confirm: { Task { await answer { await model.confirmRemove() } } }"))
        for (path, text) in try AppSurfaceTests.appSources() {
            for name in ["share-sessions", ".shareSessions("] {
                #expect(!text.contains(name), "\(path): \(name)")
            }
        }
    }

    /// The documents say what the window may do with a link, in the words of the sheet and the
    /// commands it builds, and that the tool refuses a chat it can recognize, never that no chat
    /// can do it: they name the two ways past that check through the window. The rule for a sheet
    /// whose command runs and the list of the outlined buttons name the ones about sharing too.
    @Test func theDocsSayHowTheWindowSharesSessions() throws {
        let menu = try ContractAndArchitectureTextTests.section("## 11. Menu bar", level: "##")
        let on = ManageBuilder.sharingSheet(SharingDraft(label: "<label>", on: true), accounts: [])
        for phrase in [
            "the window runs thirteen command shapes only:",
            "`share-sessions <label> on|off` (Share sessions and Stop sharing, a folder account) and three forms of `link`, described below.",
            "The window makes the sessions link by `share-sessions`, after one confirmation. The tool makes that link, which shares no hooks, and the window makes none itself. Stop sharing takes the link out again, and so does Remove, whose sheet says so while the account shares its sessions.",
            "For Share sessions the sheet says \"\(on.text)\"; for Stop sharing",
            "and, while another account shares, that chats on your login account, your token accounts and any other account that shares still reach each other.",
            "the tool reads the sessions again and decides, and the bar shows its refusal whole.",
            "so the app starts the tool with no shell or helper between them.",
            "The tool refuses a chat that it can recognize (5.1). An app opened from a chat without the chat-shell variable, or a chat that controls the screen, is not detected.",
            "Share sessions and Stop sharing only while the label still names a folder account with the email the sheet was opened for",
            "Share sessions and Stop sharing, which need interface 4, and Share settings, Review hooks, Accept hooks and Accept new plan, which need interface 5, then fail with that one line in the Manage accounts bar,",
            "The third sheet, which asks about sharing sessions, follows the same rule: its Cancel and Esc are off while `share-sessions` runs.",
            "apart from the outlined Remove, Copy, Open usage page, Add main role, Share sessions and Stop sharing buttons,",
            "Only the email-note frame's folder row carries `sessionsShared`, as true, so its Shared sessions row reads \"On\"; the other folder rows leave it out, as one written before that field does, so theirs read \"Not known\".",
        ] {
            #expect(menu.contains(phrase), "\(phrase)")
        }
        let scenes = try AppSurfaceTests.source("Manage/ManageScenes.swift")
        #expect(scenes.components(separatedBy: "sessionsShared").count == 2)
        let threats = try ContractAndArchitectureTextTests.section(
            "## 14. Threat model", level: "##")
        for phrase in [
            "The window runs thirteen command shapes only: its one role change is `config set-main`,",
            "it makes the sessions link only through `share-sessions`, after one confirmation that says what sharing lets chats do, and takes that link out again only for Stop sharing and Remove;",
            "the tool also looks at the programs that started the app and refuses a chat it can recognize (5.1);",
            "that check is the window's own, because the app starts the tool without the variable; an app opened from a chat without the variable, or a chat that controls the screen, is not detected;",
        ] {
            #expect(threats.contains(phrase), "\(phrase)")
        }
        // The app starts the tool without the chat-shell variable, so the tool refuses nothing for it.
        #expect(!threats.contains("where `config set-main` refuses too"))
        let guide = try ContractAndArchitectureTextTests.prose("docs/GUIDE.md")
        for phrase in [
            "press Share sessions on its Shared sessions row.",
            "Its chats and those on your login account, your token accounts and any other account that shares can then list and message each other.",
            "Stop sharing, on the same row, turns it off again.",
        ] {
            #expect(guide.contains(phrase), "\(phrase)")
        }
    }

    // MARK: The reveal of the Sign-in group

    /// A token account signed out, with `windows` extra usage rows above its Sign-in group and
    /// `warnings` rows below it. Its sign-in mode decides whether the group holds the line with
    /// the Terminal command.
    static func signedOut(windows: Int, warnings: Int, mode: SignInMode = .showCommand) throws
        -> ManagePanel
    {
        let extra = (0..<windows).map {
            #"{ "name": "seven_day_extra\#($0)", "usedPercent": 10, "resetsAt": null, "readAt": "2026-11-09T20:00:00Z", "source": "probe" }"#
        }
        let notes = (0..<warnings).map {
            #"{ "code": "stale", "text": "Last read \#($0 + 2) h ago." }"#
        }
        return try Self.panel(
            #""label": "lab", "role": "pool", "kind": "token", "state": "error", "#
                + #""error": { "code": "token_missing", "text": "No token." }, "#
                + #""windows": [ \#(extra.joined(separator: ", ")) ], "#
                + #""warnings": [ \#(notes.joined(separator: ", ")) ]"#,
            settings: ManageSettings(tokenSignIn: mode))
    }

    /// Hosts the panel in a borderless window off every screen, never ordered in, lets it lay
    /// out and run its tasks, and gives the column's scroll offset and how often the panel said
    /// it had revealed the group.
    static func revealed(_ panel: ManagePanel, reveal: Bool) throws -> (offset: CGFloat, told: Int)
    {
        final class Count { var told = 0 }
        let count = Count()
        var actions = ManageActions()
        actions.revealedSignIn = { count.told += 1 }
        let view = ManagePanelView(
            panel: panel, endsDate: .constant("2026-12-01"), actions: actions,
            removeEnabled: true, revealSignIn: reveal
        )
        .environment(\.colorScheme, .light)
        let size = CGSize(width: 520, height: 300)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(x: -6000, y: -6000, width: size.width, height: size.height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        // Without the reveal the same turns show that none comes.
        let end = Date().addingTimeInterval(reveal ? MainActorWait.ceiling : 2)
        while Date() < end, count.told == 0 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            host.layoutSubtreeIfNeeded()
        }
        // A few more turns, so a second reveal would have come.
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        func scrollViews(_ view: NSView) -> [NSScrollView] {
            if let scroll = view as? NSScrollView { return [scroll] }
            return view.subviews.flatMap(scrollViews)
        }
        let scroll = try #require(scrollViews(host).first)
        let offset = scroll.contentView.bounds.origin.y
        window.close()
        return (offset, count.told)
    }

    /// When the menu's fix opens the window, the column scrolls so the Sign-in group's top is
    /// the column's top, and says so once: the offset grows with each row above the group,
    /// keeps still for rows added below it or inside it, and is nothing without the reveal.
    @Test func theMenusFixScrollsTheSignInGroupToTheTop() throws {
        let still = try Self.revealed(try Self.signedOut(windows: 2, warnings: 10), reveal: false)
        #expect(still.offset == 0 && still.told == 0)
        let base = try Self.revealed(try Self.signedOut(windows: 2, warnings: 10), reveal: true)
        #expect(base.offset > 100 && base.told == 1, "\(base)")
        let below = try Self.revealed(try Self.signedOut(windows: 2, warnings: 16), reveal: true)
        #expect(abs(below.offset - base.offset) < 0.5, "\(base) \(below)")
        // The run mode drops the Terminal line from the group itself: its top stays put.
        let shorter = try Self.revealed(
            try Self.signedOut(windows: 2, warnings: 10, mode: .run), reveal: true)
        #expect(abs(shorter.offset - base.offset) < 0.5, "\(base) \(shorter)")
        let four = try Self.revealed(try Self.signedOut(windows: 6, warnings: 10), reveal: true)
        let eight = try Self.revealed(try Self.signedOut(windows: 10, warnings: 10), reveal: true)
        #expect(four.offset > base.offset + 40, "\(base) \(four)")
        #expect(abs((eight.offset - four.offset) - (four.offset - base.offset)) < 1)
        #expect(four.told == 1 && eight.told == 1)
        // VoiceOver goes to the group's title as the column moves.
        let source = ColorSchemeTests.folded(
            try AppSurfaceTests.source("Manage/ManageContent.swift"))
        let reveal = try #require(
            AppSurfaceTests.block(after: "ScrollView(.vertical) { column }", in: source))
        #expect(reveal.contains("signInFocused = true actions.revealedSignIn()"))
        let group = try #require(
            AppSurfaceTests.block(after: "private func group<Content: View>", in: source))
        #expect(group.contains(".accessibilityFocused(focused)"))
    }

    /// The window passes the model's ask to the panel only for the account it is on, and the
    /// panel's answer clears it.
    @Test func theWindowAsksThePanelToRevealOnlyForTheSelectedAccount() throws {
        let status = """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
              "accounts": [ { "label": "me", "role": "main", "kind": "login", "state": "ok" },
                { "label": "lab", "role": "pool", "kind": "token", "state": "error",
                  "error": { "code": "token_missing", "text": "No token." } } ] }
            """
        let home = try ManageLookTests.SetupHome(config: true, status: status)
        #expect(try !ManageLookTests.windowContent(home.model).revealSignIn)
        home.model.select("lab")
        var content = try ManageLookTests.windowContent(home.model)
        #expect(content.revealSignIn && home.model.revealSignIn == "lab")
        let panel = try #require(ViewTree.all(ManagePanelView.self, in: content.body).first)
        #expect(panel.revealSignIn)
        // A click on another account in the list leaves the ask with its own account.
        home.model.selection = "me"
        #expect(try !ManageLookTests.windowContent(home.model).revealSignIn)
        home.model.selection = "lab"
        content = try ManageLookTests.windowContent(home.model)
        content.actions.revealedSignIn()
        #expect(home.model.revealSignIn == nil)
        #expect(try !ManageLookTests.windowContent(home.model).revealSignIn)
    }
}
