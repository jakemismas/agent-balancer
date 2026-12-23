import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// The setup in the menu: alone where the set-up card was while no account is registered, never
/// beside rows and never on another card. The tool's not-set-up failure, which the setup already
/// says, shows nothing red and says nothing while the setup shows. Panels are drawn with no
/// window, or hosted in one that is never ordered in.
@MainActor
@Suite(.serialized) struct MenuSetupTests {
    static let setupError = RefreshState.failed("Error: " + Messages.notSetUp)
    static let probeError = RefreshState.failed("Refresh failed: a probe timed out.")

    /// An account row as the tool writes it, with its kind and a reading when given.
    static func row(_ label: String, role: String, kind: String?, read: Bool) -> String {
        var fields = [
            #""label": "\#(label)""#, #""email": "\#(label)@example.com""#,
            #""role": "\#(role)""#, #""state": "ok""#,
        ]
        if let kind { fields.append(#""kind": "\#(kind)""#) }
        if read { fields.append(#""readingsAge": 60"#) }
        fields.append(
            #""weekly": { "usedPercent": 41.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" }"#
        )
        return "{ " + fields.joined(separator: ", ") + " }"
    }

    /// Rows of each kind and role: the account `init` made alone and with an added account,
    /// read or not, with no main account, an added account alone as main, and a status written
    /// before rows carried their kind.
    static let accountSets: [[String]] = [
        [row("main", role: "main", kind: "login", read: true)],
        [row("main", role: "pool", kind: "login", read: false)],
        [
            row("main", role: "main", kind: "login", read: true),
            row("lab", role: "pool", kind: "token", read: true),
        ],
        [
            row("main", role: "pool", kind: "login", read: true),
            row("lab", role: "pool", kind: "folder", read: false),
        ],
        [row("lab", role: "main", kind: "token", read: true)],
        [row("lab", role: "pool", kind: "folder", read: false)],
        [row("lab", role: "pool", kind: nil, read: true)],
    ]

    static func snapshot(_ rows: [String]) throws -> StatusSnapshot {
        guard
            case .loaded(let snapshot) = StatusSnapshot.parse(
                Data(FiveHourMeterLookTests.status(rows).utf8))
        else { return try #require(nil as StatusSnapshot?) }
        return snapshot
    }

    /// Every kind of status: none, unreadable, too new, one that names no account, and rows of
    /// each kind and role.
    static func loads() throws -> [(String, StatusLoad)] {
        var empty = try snapshot(accountSets[0])
        empty.accounts = []
        var out: [(String, StatusLoad)] = [
            ("missing", .missing), ("unreadable", .unreadable("x")), ("newer", .newerSchema(9)),
            ("no accounts", .loaded(empty)),
        ]
        for (index, rows) in accountSets.enumerated() {
            out.append(("rows \(index)", .loaded(try snapshot(rows))))
        }
        return out
    }

    // MARK: Which screen shows the setup

    /// Over every status, tool state, config state and older-tool notice: the setup alone takes
    /// exactly the old set-up card's place while the rule says no account is registered; a
    /// missing or refused tool and a status too new still win; rows never carry it; and the
    /// older tool's notice shows on every screen it did, the setup included.
    @Test func theSetupTakesTheSetUpCardsPlaceOnlyWhileNoAccountIsRegistered() throws {
        let older = ToolMismatch(tool: ToolVersion(release: "1.3.0", interface: nil))
        var seen: Set<String> = []
        for (name, load) in try Self.loads() {
            for found in [true, false] {
                for config in [true, false] {
                    for refusal in [nil, "Refused x."] as [String?] {
                        for tool in [nil, older] as [ToolMismatch?] {
                            let inputs = MenuInputs(
                                configExists: config, cliFound: found, cliTried: ["/x"],
                                status: load, now: RenderScenes.now, backgroundMinutes: 60,
                                cliRefusal: refusal, olderTool: tool)
                            let screen = MenuBuilder.screen(inputs)
                            let place =
                                "\(name), found \(found), config \(config), "
                                + "refused \(refusal != nil), older \(tool != nil)"
                            let notice = found ? tool.map(MenuBuilder.toolNotice) : nil
                            #expect(screen.notice == notice, "\(place)")
                            let none = SetupChecklist.noAccountRegistered(
                                configExists: config, status: load)
                            switch (load, screen) {
                            case (.loaded(let s), .accounts(let a)) where !s.accounts.isEmpty:
                                #expect(a.setup == nil && screen.checklist == nil, "\(place)")
                                #expect(!none, "\(place)")
                                seen.insert("rows")
                            case (.newerSchema, .card(let c)):
                                #expect(c.title == "Update agent-balancer", "\(place)")
                                #expect(!none, "\(place)")
                                seen.insert("newer")
                            case (_, .card(let c)) where !found:
                                let title =
                                    refusal == nil
                                    ? "agent-balancer not found" : "agent-balancer refused"
                                #expect(c.title == title, "\(place)")
                                seen.insert("tool card")
                            case (_, .setup(let list, _)) where found:
                                #expect(none, "\(place)")
                                #expect(list == SetupChecklist.first, "\(place)")
                                #expect(screen.checklist == list, "\(place)")
                                seen.insert("setup alone")
                            case (.unreadable, .card(let c)) where found && config:
                                #expect(c.title == "Status unavailable", "\(place)")
                                #expect(!none, "\(place)")
                                seen.insert("own card")
                            case (.missing, .card(let c)) where found && config:
                                #expect(c.title == "Reading accounts", "\(place)")
                                #expect(!none, "\(place)")
                                seen.insert("own card")
                            default:
                                Issue.record("\(place) gave \(screen)")
                            }
                            if case .card(let c) = screen {
                                #expect(c.title != SetupChecklist.title, "\(place)")
                                #expect(screen.checklist == nil, "\(place)")
                            }
                        }
                    }
                }
            }
        }
        #expect(seen == ["rows", "newer", "tool card", "setup alone", "own card"])
    }

    /// The same rows read with and without config.json give the same screen, with no setup
    /// either way: an account the status lists is registered.
    @Test func rowsAreTheSameScreenWithOrWithoutConfig() throws {
        for rows in Self.accountSets {
            let text = FiveHourMeterLookTests.status(rows)
            let with = RenderScenes.screen(text, config: true)
            let without = RenderScenes.screen(text, config: false)
            #expect(with == without, "\(rows.count) rows")
            #expect(with.checklist == nil, "\(rows.count) rows")
            guard case .accounts = with else {
                Issue.record("no rows for \(rows)")
                continue
            }
        }
    }

    /// The render tool's first-run scene is the setup alone; the screen after `init` and every
    /// menu mock and README scene show none.
    @Test func theScenesShowTheSetupOnlyBeforeTheFirstAccount() throws {
        #expect(
            RenderScenes.inputs(status: .missing, config: false) == .setup(SetupChecklist.first))
        let afterInit = RenderScenes.screen(RenderScenes.mainAlone)
        #expect(afterInit.checklist == nil)
        if case .accounts(let a) = afterInit {
            #expect(a.rows.map(\.label) == ["main"] && a.next != nil)
        } else {
            Issue.record("expected the rows")
        }
        for json in [
            RenderScenes.sample, RenderScenes.moreStates, ReadmeScenes.menu, ReadmeScenes.hero,
        ] {
            #expect(RenderScenes.screen(json).checklist == nil)
        }
    }

    // MARK: How the panel draws it

    /// The panel's content height with no window: the flat path draws it whole.
    static func height(_ screen: MenuScreen, _ state: RefreshState = .idle) -> CGFloat {
        let flat = PanelView(screen: screen, refreshState: state, actions: PanelActions())
        return NSHostingView(rootView: flat.environment(\.flatMaterials, true)).fittingSize.height
    }

    /// The setup's own height at the panel's width.
    static func ownHeight(_ list: SetupChecklist) -> CGFloat {
        let view = SetupChecklistView(model: list, palette: Palette.of(.light), copy: { _ in })
            .frame(width: MenuMetrics.width - 2 * MenuMetrics.margin)
        return NSHostingView(rootView: view).fittingSize.height
    }

    static let setupScreen = MenuScreen.setup(SetupChecklist.first)

    /// The setup is one section, as tall as the setup itself, its room and one separator, and
    /// the only section between the title and the actions.
    @Test func theSetupIsOneSectionBetweenTheTitleAndTheActions() throws {
        let empty = MenuScreen.accounts(
            AccountsScreen(updatedText: nil, next: nil, banner: nil, rows: []))
        let section =
            Self.ownHeight(SetupChecklist.first) + MenuMetrics.sectionPad
            + MenuMetrics.textSectionPad + 1
        let alone = Self.height(Self.setupScreen) - Self.height(empty)
        #expect(abs(alone - section) < 0.5, "alone \(alone), section \(section)")
        let rhythm = try MenuSpacingTests.rhythm(Self.setupScreen)
        // Under the title, under the setup, and the actions after it.
        #expect(rhythm.separators.count == 2, "\(rhythm.separators)")
    }

    /// Around the setup's separators the panel keeps the system menus' room: 16 to 18 points
    /// from a separator to the text below it, and up to 20 above it where a line holds a Copy
    /// button; the menu still ends in its four action rows.
    @Test func theSetupKeepsTheSystemsRoomAroundItsSeparators() throws {
        let rhythm = try MenuSpacingTests.rhythm(Self.setupScreen)
        for gap in rhythm.gaps {
            if let below = gap.below { #expect(below >= 16 && below <= 18, "\(below) below") }
            if let above = gap.above { #expect(above >= 16 && above <= 20, "\(above) above") }
        }
        let last = try #require(rhythm.separators.last)
        #expect(rhythm.lines.filter { $0 > last }.count == 4)
    }

    /// The not-set-up failure takes no line while the setup shows, and shows as any failure
    /// does on rows, set up or read with no config.json. Another failure always shows.
    @Test func theNotSetUpFailureTakesNoLineExactlyWhileTheSetupShows() throws {
        let idle = Self.height(Self.setupScreen)
        #expect(Self.height(Self.setupScreen, Self.setupError) == idle)
        #expect(Self.height(Self.setupScreen, Self.probeError) > idle)
        let rows: [(String, MenuScreen)] = [
            ("rows with no config", RenderScenes.screen(RenderScenes.mainAlone, config: false)),
            ("after init", RenderScenes.screen(RenderScenes.mainAlone)),
            ("set up", PanelHeightTests.sample),
        ]
        for (name, screen) in rows {
            #expect(screen.checklist == nil, "\(name)")
            #expect(Self.height(screen, Self.setupError) > Self.height(screen), "\(name)")
        }
    }

    /// The panel drawn with no window, at 2x.
    static func picture(_ screen: MenuScreen, _ state: RefreshState, _ scheme: ColorScheme)
        throws -> PNGPixels
    {
        let view = PanelView(screen: screen, refreshState: state, actions: PanelActions())
            .environment(\.flatMaterials, true).environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return try PNGPixels(try #require(renderer.cgImage))
    }

    static func same(_ a: PNGPixels, _ b: PNGPixels) -> Bool {
        guard a.width == b.width, a.height == b.height else { return false }
        for y in 0..<a.height {
            for x in 0..<a.width {
                let (p, q) = (a.color(x, y), b.color(x, y))
                if p.r != q.r || p.g != q.g || p.b != q.b || p.a != q.a { return false }
            }
        }
        return true
    }

    /// While the setup shows, the panel with the not-set-up failure is the panel at rest, pixel
    /// for pixel, in both appearances: no error mark, no error color and no line. The same panel
    /// with another failure draws the error mark, so the check can see one.
    @Test func theNotSetUpFailureDrawsNothingRedWhileTheSetupShows() throws {
        for (mode, scheme) in SetupChecklistViewTests.modes {
            let crit = try ColorSchemeTests.token(try ColorSchemeTests.palette(mode), "crit", mode)
            let rest = try Self.picture(Self.setupScreen, .idle, scheme)
            let hidden = try Self.picture(Self.setupScreen, Self.setupError, scheme)
            let failed = try Self.picture(Self.setupScreen, Self.probeError, scheme)
            #expect(Self.same(rest, hidden), "\(mode)")
            #expect(hidden.strongest(crit) < 0.2, "\(mode)")
            #expect(
                SetupChecklistViewTests.alarmPixels(hidden)
                    == SetupChecklistViewTests.alarmPixels(rest), "\(mode)")
            #expect(failed.strongest(crit) > 0.9, "\(mode): the control")
        }
    }

    // MARK: What VoiceOver hears

    @Observable final class Box {
        var state: RefreshState = .idle
    }

    final class Heard {
        var lines: [String] = []
        /// Each refresh state the panel was drawn with after the first, in order.
        var drawn: [RefreshState] = []
    }

    struct Speaking: View {
        let screen: MenuScreen
        let box: Box
        let heard: Heard

        var body: some View {
            PanelView(
                screen: screen, refreshState: box.state, actions: PanelActions(),
                announce: { [heard] in heard.lines.append($0) }
            )
            .environment(\.menuIsShown) { true }
            .onChange(of: box.state) { _, state in heard.drawn.append(state) }
        }
    }

    /// True once `condition` holds, or false after `seconds`.
    static func within(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// What VoiceOver hears while the refresh state steps through `states` on an open menu
    /// showing `screen`, hosted in a window never ordered in. Each state is drawn before the next
    /// is set, so no change is skipped however busy the machine is.
    static func heard(_ screen: MenuScreen, _ states: [RefreshState]) async -> [String] {
        let box = Box()
        let heard = Heard()
        let host = NSHostingView(rootView: Speaking(screen: screen, box: box, heard: heard))
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: MenuMetrics.width, height: 1400),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(200))
        for state in states {
            box.state = state
            let drawn = await Self.within(MainActorWait.ceiling) { heard.drawn.last == state }
            #expect(drawn, "the panel never drew \(state)")
            // The panel's own change action runs in the same update, so a moment covers its order.
            try? await Task.sleep(for: .milliseconds(150))
        }
        return heard.lines
    }

    /// A refresh before setup says "Refreshing" and then the setup's title for the not-set-up
    /// failure, not "Refresh failed" and not "Updated", while the setup shows; the next refresh
    /// speaks as usual. Another failure there, and the same failure on rows, say "Refresh failed".
    @Test func theNotSetUpFailureSaysTheSetupTitleWhileTheSetupShows() async throws {
        let failing = ["Refreshing", "Refresh failed", "Refreshing", "Updated"]
        let quiet = await Self.heard(
            Self.setupScreen, [.running, Self.setupError, .running, .idle])
        #expect(quiet == ["Refreshing", SetupChecklist.title, "Refreshing", "Updated"])
        let other = await Self.heard(
            Self.setupScreen, [.running, Self.probeError, .running, .idle])
        #expect(other == failing, "the control")
        let shown: [(String, MenuScreen)] = [
            ("rows with no config", RenderScenes.screen(RenderScenes.mainAlone, config: false)),
            ("after init", RenderScenes.screen(RenderScenes.mainAlone)),
            ("set up", PanelHeightTests.sample),
        ]
        for (name, screen) in shown {
            let said = await Self.heard(screen, [.running, Self.setupError, .running, .idle])
            #expect(said == failing, "\(name)")
        }
    }

    // MARK: The 75 percent cap

    /// The setup screen is its content's height while it fits within 75% of the visible height
    /// and the cap past it, scrolling only then.
    @Test func theCapAndTheNoScrollRuleHoldOnTheSetupScreen() async throws {
        let content = PanelHeightTests.contentHeight(Self.setupScreen)
        #expect(content > 0.75 * 160 && content < 0.75 * 1600, "\(content)")
        var checked = 0
        for visible in [160, 200, 240, 320, 400, 600, 900, 1600] as [CGFloat] {
            let cap = 0.75 * visible
            let hosted = PanelHeightTests.host(Self.setupScreen, PanelHeightTests.Screen(visible))
            await PanelHeightTests.expectPanel(
                hosted, height: min(content, cap), scrolls: content > cap, "visible \(visible)")
            hosted.window.close()
            checked += 1
        }
        #expect(checked == 8)
    }

    // MARK: Source

    /// One view draws the setup, copying through the menu's own copy action, and the title line
    /// reads the shown refresh state.
    @Test func thePanelDrawsTheSetupFromOneSectionAndReadsTheShownState() throws {
        let panel = ColorSchemeTests.folded(try AppSurfaceTests.source("PanelView.swift"))
        #expect(panel.components(separatedBy: "SetupChecklistView(").count - 1 == 1)
        #expect(
            panel.contains("SetupChecklistView(model: model, palette: palette, copy: actions.copy)")
        )
        #expect(panel.components(separatedBy: "setupSection(setup)").count - 1 == 2)
        #expect(panel.contains("switch shownRefresh {"))
        #expect(
            panel.contains("SetupChecklist.shownRefresh(refreshState, checklist: screen.checklist)")
        )
    }
}
