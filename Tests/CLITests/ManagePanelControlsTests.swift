import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// What the panel adds to its rows: each row one VoiceOver element that ignores the views inside
/// it, Add main role on a pool account's Role row and the Terminal command that takes the role
/// off on a main account's, a State that wraps whole, and the reveal of the Sign-in group when
/// the menu's fix opens the window. Views are read by reflection or laid out off screen, and the
/// reveal is hosted in a borderless window placed off every screen and never ordered in.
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
                        "Shared settings, \(panel.sharedText ?? "")",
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
        let account = ColorSchemeTests.folded(
            try #require(
                AppSurfaceTests.block(
                    after: "private var account: some View",
                    in: try AppSurfaceTests.source("Manage/ManageContent.swift"))))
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
                #expect(
                    TipMarkTests.accessibility(in: body).filter { $0.key == hint }.map(\.texts)
                        == [[Self.mainRoleTip]], "\(place)")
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
        "Gives this account the main role and its reserve. Other main accounts keep theirs."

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
