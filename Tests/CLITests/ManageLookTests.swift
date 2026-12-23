import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// Manage accounts on one background: no form, section, box or fill of the app's own, only the
/// system's window background and its controls, with the copper highlight kept on the selected
/// account; each account's heading offers claude.ai's usage page; and the room between groups
/// is the named spacing, measured on the drawn window. Every window here is hosted off screen and
/// never ordered in.
@MainActor
@Suite struct ManageLookTests {
    // MARK: No box or fill of the app's own

    /// The files that draw the window and App Settings, as code with comments and strings out.
    static func code(_ file: String) throws -> String {
        NoScreenTests.code(try AppSurfaceTests.source(file))
    }

    static let files = ["Manage/ManageContent.swift", "Manage/AppSettings.swift"]

    @Test func neitherWindowHoldsAFormSectionOrBox() throws {
        let banned: [(String, Regex<Substring>)] = [
            ("Form", /\bForm\s*[({]/), ("formStyle", /\.formStyle\(/), ("Section", /\bSection\b/),
            ("GroupBox", /\bGroupBox\b/), ("List", /\bList\s*[({]/),
            ("listStyle", /\.listStyle\(/), ("material", /Material\b/),
            ("containerBackground", /\.containerBackground\(/),
        ]
        for file in Self.files {
            let code = try Self.code(file)
            for (name, pattern) in banned {
                #expect(!code.contains(pattern), "\(file) holds \(name)")
            }
        }
    }

    /// The one fill behind content is the selected account's copper; every other fill is a
    /// status dot or the line between the list and the panel.
    @Test func theOnlyFillBehindContentIsTheSelectedAccountsCopper() throws {
        let content = try Self.code("Manage/ManageContent.swift")
        let backgrounds = content.matches(of: /\.background\(/).count
        #expect(backgrounds == 1, "\(backgrounds)")
        let row = try #require(
            AppSurfaceTests.block(after: "struct AccountListRow: View", in: content))
        let selection = try #require(row.range(of: ".background("))
        #expect(
            ColorSchemeTests.folded(row[selection.lowerBound...]).hasPrefix(
                ".background( RoundedRectangle(cornerRadius: MenuMetrics.highlightRadius) .fill(selected ? palette.accentFill : .clear)"
            ))
        let fills = content.matches(of: /(\w+)\(\)\s*\.fill\(([^\n]*)/).map {
            "\($0.output.1).fill(\(ColorSchemeTests.folded($0.output.2))"
        }
        #expect(
            fills == [
                "Rectangle.fill(palette.separator).frame(width: 1)",
                "Circle.fill(row.signedIn ? palette.good : palette.crit).frame(width: 8, height: 8)",
                "Circle.fill(panel.signedIn ? palette.good : palette.crit).frame(",
                "Circle.fill(panel.sharedOK ? palette.good : palette.crit).frame(",
            ], "\(fills)")
        let settings = try Self.code("Manage/AppSettings.swift")
        #expect(!settings.contains(".background(") && !settings.contains(".fill("))
        #expect(!settings.contains(".overlay("))
    }

    /// The main badge of an account whose subtitle wraps to two lines stays beside the name, not
    /// centered on both lines, and the subtitle keeps the room of the whole row.
    @Test func theMainBadgeStaysOnTheNameLineOfARowWithATwoLineSubtitle() throws {
        let row = ManageListRow(
            label: "main", subtitle: "Sign-in not confirmed. Check it again in Terminal.",
            signedIn: false, isMain: true, accessibilityLabel: "main")
        let tokens = try ColorSchemeTests.palette("light")
        let accent = try ColorSchemeTests.token(tokens, "accent", "light")
        let view = AccountListRow(row: row, selected: false, select: {})
            .environment(\.colorScheme, .light).frame(width: 200).padding(4)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let picture = try PNGPixels(try #require(renderer.cgImage))
        let name = try #require(
            picture.box(of: RGBA(hex: 0x000000), from: 0, alpha: 0.8), "no name text")
        let dot = try #require(picture.box(of: accent, from: 0), "no badge mark")
        #expect(
            dot.minY >= name.minY - 2 && dot.maxY <= name.maxY + 2,
            "badge rows \(dot.minY)-\(dot.maxY) beside name rows \(name.minY)-\(name.maxY)")
    }

    // MARK: The drawn window

    /// The window content hosted in a borderless window never ordered in, drawn with the
    /// window's own background into a bitmap in `mode`'s appearance.
    static func drawn(_ content: some View, size: CGSize, _ mode: String) throws -> (
        picture: PNGPixels, scale: Int, background: RGBA
    ) {
        let appearance = try #require(NSAppearance(named: mode == "dark" ? .darkAqua : .aqua))
        let host = NSHostingView(
            rootView: AnyView(content.environment(\.colorScheme, mode == "dark" ? .dark : .light)))
        host.appearance = appearance
        let window = NSWindow(
            contentRect: NSRect(x: -5000, y: -5000, width: size.width, height: size.height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.backgroundColor = .windowBackgroundColor
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let frame = try #require(host.superview)
        let rep = try #require(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
        frame.cacheDisplay(in: frame.bounds, to: rep)
        var resolved: NSColor?
        appearance.performAsCurrentDrawingAppearance {
            resolved = NSColor.windowBackgroundColor.usingColorSpace(.sRGB)
        }
        let color = try #require(resolved)
        window.close()
        return (
            try PNGPixels(try #require(rep.cgImage)), rep.pixelsWide / Int(size.width),
            RGBA(r: color.redComponent, g: color.greenComponent, b: color.blueComponent)
        )
    }

    /// The Manage content of a scene document, its last account selected, as the window has it.
    static func content(_ json: String) -> ManageContent {
        let status = ManageScenes.document(json)
        let accounts = status?.accounts ?? []
        let selected = accounts.last
        let panel = selected.map {
            ManageBuilder.panel(
                $0, settings: ManageSettings(), now: ManageScenes.now, checked: status?.generatedAt,
                folderPath: ManageBuilder.folderPath($0.label, context: ManageScenes.home))
        }
        return ManageContent(
            rows: accounts.map { ManageBuilder.listRow($0, now: ManageScenes.now) },
            selection: selected?.label, panel: panel, notice: nil, bar: nil, offReason: nil,
            canAdd: true, removeEnabled: panel?.remove?.enabled ?? false,
            endsDate: .constant("2026-11-16"), actions: ManageActions())
    }

    /// In both appearances, for a token and a folder account, in a window tall enough to show
    /// the whole panel: the panel's margins, the bands between its groups and the room below
    /// them are the window background itself, and no row of the panel is mostly anything else,
    /// as a box or a fill behind a group would make it.
    @Test(arguments: ["light", "dark"])
    func theEmptyAreasBetweenGroupsAreTheWindowBackground(mode: String) throws {
        for json in [ManageScenes.tokenAccounts, ManageScenes.folderAccounts] {
            let size = CGSize(width: ManageWindowView.openingSize.width, height: 1000)
            let (picture, s, resolved) = try Self.drawn(Self.content(json), size: size, mode)
            // The panel: right of the list and its line, above the footer's line.
            let left = 197 * s
            let right = Int(size.width) * s
            let bottom = (Int(size.height) - 40) * s
            let background = picture.color(right - 4 * s, bottom - 4 * s)
            #expect(background.isNear(resolved), "\(mode) \(background) \(resolved)")
            func isBackground(_ x: Int, _ y: Int) -> Bool { picture.color(x, y).isNear(background) }
            // The 16-point margins at both sides, top to bottom, hold nothing.
            for y in 0..<bottom {
                for x in (left + 2 * s)..<(left + 14 * s) where !isBackground(x, y) {
                    Issue.record("\(mode) left margin drawn at \(x / s), \(y / s)")
                    return
                }
                for x in (right - 14 * s)..<(right - 2 * s) where !isBackground(x, y) {
                    Issue.record("\(mode) right margin drawn at \(x / s), \(y / s)")
                    return
                }
            }
            // No band taller than a line of text is mostly drawn, as a box or a fill behind a
            // group would be; the densest line, a state with its button, crosses half for a few
            // rows of its letters at most. Blank rows part the groups.
            var blankRuns: [Int] = []
            var run = 0
            var lastInk = 0
            var drawnBand = 0
            for y in 0..<bottom {
                let width = right - left - 4 * s
                var plain = 0
                for x in (left + 2 * s)..<(right - 2 * s) where isBackground(x, y) { plain += 1 }
                drawnBand = plain * 2 >= width ? 0 : drawnBand + 1
                #expect(
                    drawnBand <= 8 * s,
                    "\(mode) rows to \(y / s) are mostly drawn: \(plain)/\(width)")
                if plain == width {
                    run += 1
                } else {
                    if run > 0 && lastInk > 0 { blankRuns.append(run) }
                    run = 0
                    lastInk = y
                }
            }
            // Between the heading and the last group, each gap of a group's room or more is
            // blank: the heading's, then one before each group after Account, and Remove's.
            let gaps = blankRuns.filter { $0 >= (Int(ManageMetrics.groupGap) - 2) * s }
            #expect(gaps.count >= 5, "\(mode) \(blankRuns.map { $0 / s })")
            // Below the last group, the rest of the panel is background.
            #expect(run >= 60 * s, "\(mode) \(run / s)")
        }
    }

    /// At the window's smallest width, with the longest label, a folder account's Shared sessions
    /// row is one line high with either button and with both, and with both it ends before the
    /// panel's right margin.
    @Test(arguments: ["light", "dark"])
    func theSharedSessionsRowFitsTheSmallestWidth(mode: String) throws {
        let label = String(repeating: "m", count: 32)
        let status = try #require(
            ManageScenes.document(
                #"{ "schemaVersion": 1, "accounts": [ { "label": "\#(label)", "role": "pool", "kind": "folder", "linked": true, "state": "ok" } ] }"#
            ))
        let account = try #require(status.accounts.first)
        func panel(_ value: String?, share: Bool, stop: Bool) -> ManagePanel {
            var panel = ManageBuilder.panel(
                account, settings: ManageSettings(), now: ManageScenes.now, checked: nil)
            panel.sharedSessions = value.map {
                SharedSessionsControl(
                    row: DetailRow(name: "Shared sessions", value: $0), offersShare: share,
                    offersStop: stop, enabled: true)
            }
            return panel
        }
        let width = ManageWindowView.minimumSize.width
        func height(_ panel: ManagePanel) -> CGFloat {
            // The panel's whole column, beside the 196-point list and its separator.
            let view = ManagePanelView(
                panel: panel, endsDate: .constant("2026-11-16"), actions: ManageActions(),
                removeEnabled: true
            )
            .environment(\.flatMaterials, true)
            .environment(\.colorScheme, mode == "dark" ? .dark : .light)
            .frame(width: width - 197)
            return NSHostingView(rootView: view).fittingSize.height
        }
        let words = height(panel("On", share: false, stop: false))
        let line = words - height(panel(nil, share: false, stop: false))
        #expect(line >= 20 && line <= 25, "\(mode) \(line)")
        for (value, share, stop) in [
            ("Off", true, false), ("On", false, true), ("Not known", true, false),
            ("Broken", true, true),
        ] {
            let row = height(panel(value, share: share, stop: stop))
            #expect(abs(row - words) <= 1, "\(mode) \(value): \(row) \(words)")
        }
        let content = ManageContent(
            rows: [ManageBuilder.listRow(account, now: ManageScenes.now)], selection: label,
            panel: panel("Broken", share: true, stop: true), notice: nil, bar: nil, offReason: nil,
            canAdd: true, removeEnabled: true, endsDate: .constant("2026-11-16"),
            actions: ManageActions())
        let (picture, s, background) = try Self.drawn(
            content, size: CGSize(width: width, height: 1000), mode)
        let margin = (picture.width - 14 * s)..<(picture.width - 2 * s)
        let drawn = (0..<(picture.height - 40 * s)).filter { y in
            margin.contains { !picture.color($0, y).isNear(background) }
        }
        #expect(drawn.isEmpty, "\(mode): the margin is drawn at \(drawn.prefix(3))")
    }

    /// The copper highlight stays on the selected account, the one fill the window keeps.
    @Test(arguments: ["light", "dark"])
    func theSelectedAccountKeepsItsCopperHighlight(mode: String) throws {
        let fill = try ColorSchemeTests.token(
            try ColorSchemeTests.palette(mode), "accentFill", mode)
        let (picture, s, _) = try Self.drawn(
            Self.content(ManageScenes.tokenAccounts), size: ManageWindowView.openingSize, mode)
        let box = try #require(picture.box(of: fill, from: 0), "\(mode) no copper")
        // The list row's highlight: in the list, nearly its width, one row tall.
        #expect(box.maxX < 197 * s, "\(mode) \(box)")
        #expect((box.maxX - box.minX) / s >= 170, "\(mode) \(box)")
        let tall = (box.maxY - box.minY) / s
        #expect(tall >= 36 && tall <= 48, "\(mode) \(box)")
        // No copper fill in the panel beyond its one primary button, which this account lacks.
        #expect(picture.box(of: fill, from: 198 * s) == nil, "\(mode)")
    }

    /// App Settings draws nothing of its own either: around its checkboxes, in light and dark,
    /// with its lines up or not, the window background shows through, and the render tool's
    /// stand-in draws the same two settings at the window's width.
    @Test(arguments: ["light", "dark"])
    func appSettingsSitsOnTheWindowBackground(mode: String) throws {
        let views = [
            AppSettingsView(showFable: true, loginOn: true, actions: AppSettingsActions()),
            AppSettingsView(
                fableError: "Could not save that.", loginError: "Could not change Open at login.",
                actions: AppSettingsActions()),
            AppSettingsView(
                olderTool: ToolInterfaceCLITests.older, fableBlocked: true,
                actions: AppSettingsActions()),
        ]
        for (index, view) in views.enumerated() {
            let size = NSHostingView(rootView: view).fittingSize
            let (picture, s, resolved) = try Self.drawn(view, size: size, mode)
            let pad = Int(AppSettingsView.padding) - 2
            var drawn = 0
            for y in 0..<picture.height {
                for x in 0..<picture.width {
                    let inside =
                        x >= pad * s && x < picture.width - pad * s && y >= pad * s
                        && y < picture.height - pad * s
                    if !inside && !picture.color(x, y).isNear(resolved) { drawn += 1 }
                }
            }
            #expect(drawn == 0, "\(mode) case \(index): \(drawn) pixels drawn in the margin")
        }
        let scene = ManageScenes.settings().environment(\.flatMaterials, true)
            .environment(\.colorScheme, mode == "dark" ? .dark : .light)
        let renderer = ImageRenderer(content: scene)
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        #expect(CGFloat(image.width) == AppSettingsView.width, "\(image.width)")
        #expect(TipMarkTests.strings(in: ManageScenes.settings()).contains("App Settings"))
    }

    // MARK: Open usage page

    static func panels() throws -> [ManagePanel] {
        let token = ManageScenes.snapshot(ManageScenes.tokenAccounts)
        let folder = ManageScenes.snapshot(ManageScenes.folderAccounts)
        let all = token + folder.filter { $0.label != "main" }
        #expect(Set(all.map { ManageBuilder.panelKind($0) }) == [.login, .token, .folder])
        var out: [ManagePanel] = []
        for account in all {
            for canAct in [true, false] {
                out.append(
                    ManageBuilder.panel(
                        account, settings: ManageSettings(), now: ManageScenes.now, checked: nil,
                        canAct: canAct, folderPath: "~/x/.claude"))
            }
        }
        return out
    }

    /// Every account's heading, of every kind, whether or not the window can act, offers the
    /// usage page once: an outlined small button that says whose page it opens, with its ?.
    @Test func everyAccountsHeadingOffersTheUsagePage() throws {
        let panels = try Self.panels()
        #expect(panels.count == 18)
        for panel in panels {
            var asked: [String] = []
            let view = ManagePanelView(
                panel: panel, endsDate: .constant("2026-12-01"),
                actions: ManageActions(openUsagePage: { asked.append($0) }), removeEnabled: true)
            let buttons = ViewTree.all(UsagePageButton.self, in: view.body)
            #expect(buttons.count == 1, "\(panel.label)")
            guard let usage = buttons.first else { continue }
            #expect(usage.label == panel.label)
            let chrome = ViewTree.all(ChromeButton.self, in: usage.body)
            #expect(chrome.count == 1, "\(panel.label)")
            guard let button = chrome.first else { continue }
            #expect(button.title == "Open usage page" && button.small && button.outlined)
            #expect(button.style == .normal && button.enabled)
            #expect(button.accessibility == nil)
            #expect(
                TipMarkTests.tips(in: usage.body) == [
                    "Opens claude.ai's usage page for the account signed in to your browser."
                ])
            button.action()
            #expect(asked == [panel.label], "\(panel.label)")
        }
    }

    /// The heading puts the button at the end of the name's line, before the groups.
    @Test func theUsageButtonSitsInTheHeading() throws {
        let content = ColorSchemeTests.folded(
            try AppSurfaceTests.source("Manage/ManageContent.swift"))
        let heading = try #require(
            AppSurfaceTests.block(after: "private var heading: some View", in: content))
        #expect(
            heading.contains("UsagePageButton(label: panel.label, openPage: actions.openUsagePage)")
        )
        #expect(content.components(separatedBy: "UsagePageButton(label:").count - 1 == 1)
    }

    /// The window opens one address for every account, the usage page's, through the system's
    /// handler unless a test hands it another; no other address is in the app.
    @Test func everyAccountOpensTheOneUsagePageAddress() throws {
        #expect(UsagePage.url.absoluteString == "https://claude.ai/settings/usage")
        let home = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let model = ManageViewModel(context: ToolContext(home: home, ambient: [:]))
        var opened: [URL] = []
        let window = ManageWindowView(model: model, copy: { _ in }, openPage: { opened.append($0) })
        let content = try #require(ViewTree.all(ManageContent.self, in: window.body).first)
        let labels =
            ManageScenesWriterTests.labels + ["pool-a", "x", "a-very-long-label-0123456789"]
        for label in labels { content.actions.openUsagePage(label) }
        #expect(opened == Array(repeating: UsagePage.url, count: labels.count))
        let code = ColorSchemeTests.folded(try AppSurfaceTests.source("Manage/ManageWindow.swift"))
        #expect(
            code.contains("openUsagePage: { _ in (openPage ?? { openURL($0) })(UsagePage.url) },"))
        #expect(code.contains("@Environment(\\.openURL) private var openURL"))
        // The usage page is the one web address in the app.
        for (path, text) in try AppSurfaceTests.appSources() {
            let count = text.components(separatedBy: "https://").count - 1
            #expect(count == (path == "UsagePage.swift" ? 1 : 0), "\(path)")
        }
    }

    // MARK: Spacing

    /// The named room, within the ranges set for it, and nothing in the panel spaced by hand.
    @Test func theSpacingIsNamedAndModerate() throws {
        #expect((14...18).contains(ManageMetrics.groupGap))
        #expect((5...7).contains(ManageMetrics.rowGap))
        #expect((2...4).contains(ManageMetrics.listRowGap))
        #expect(ManageMetrics.detailInset == 16)
        #expect(ManageMetrics.headingBottom == ManageMetrics.groupGap)
        let content = ColorSchemeTests.folded(
            try AppSurfaceTests.source("Manage/ManageContent.swift"))
        #expect(
            content.contains(
                "VStack(alignment: .leading, spacing: ManageMetrics.groupGap) { sections }"))
        #expect(content.contains("let list = VStack(spacing: ManageMetrics.listRowGap) {"))
        let group = try #require(
            AppSurfaceTests.block(after: "private func group<Content: View>", in: content))
        #expect(group.contains("VStack(alignment: .leading, spacing: ManageMetrics.rowGap)"))
    }

    /// Each text line's center, in points from the top, in the panel of a drawn window.
    static func lines(_ picture: PNGPixels, scale s: Int, from left: Int) -> [Double] {
        var out: [Double] = []
        var start: Int?
        for y in 0..<picture.height {
            var ink = false
            for x in left..<picture.width where picture.color(x, y).luminance < 0.45 {
                ink = true
                break
            }
            if ink, start == nil { start = y }
            if !ink, let first = start {
                out.append(Double(first + y) / 2 / Double(s))
                start = nil
            }
        }
        return out
    }

    /// Measured on the drawn window, light: a title sits about 22 points above its first row, as
    /// the system's rows are 22 points apart, rows of a group sit a row apart, and the last line
    /// of a group (or the heading) sits about 34 points above the next title, as the system's
    /// menus set lines 16 to 17 points either side of a separator. The account has no reading,
    /// so each of its first two groups is one line per row.
    @Test func theMeasuredRhythmMatchesTheSystemsRowsAndSections() throws {
        let size = CGSize(width: ManageWindowView.openingSize.width, height: 1000)
        let (picture, s, _) = try Self.drawn(
            Self.content(ManageScenes.tokenAccounts), size: size, "light")
        let lines = Self.lines(picture, scale: s, from: 200 * s)
        // The name; Account and its five rows, Add main role on the Role row; Usage, its three
        // windows, Limited, In use and Last checked; Sign-in.
        try #require(lines.count >= 15, "\(lines)")
        let titleToRow = [lines[2] - lines[1], lines[8] - lines[7]]
        let groupPitch = [lines[1] - lines[0], lines[7] - lines[6], lines[14] - lines[13]]
        let rows = Array(zip(lines[2...6], lines[3...6])) + Array(zip(lines[8...13], lines[9...13]))
        for gap in titleToRow { #expect(gap >= 20 && gap <= 24, "title to row \(titleToRow)") }
        for gap in groupPitch { #expect(gap >= 32 && gap <= 36, "group pitch \(groupPitch)") }
        for (a, b) in rows { #expect(b - a >= 20 && b - a <= 25, "row pitch \(a) \(b)") }
        // Groups stand apart from each other more than rows within a group do.
        #expect(groupPitch.min()! - titleToRow.max()! >= 8, "\(groupPitch) \(titleToRow)")
    }
}

// MARK: The setup

/// While no account is registered, Manage accounts draws the menu's setup alone in the detail
/// pane, and never above an account: one titled group on the window background with the menu's
/// words, Copy button and VoiceOver reading, no error color or mark, and the plus button off
/// before `init`.
extension ManageLookTests {
    /// The account `init` registers, signed in, in the pool or made main, and an added token.
    static let loginPool =
        #"{ "label": "me", "email": "me@example.com", "role": "pool", "kind": "login", "state": "ok", "planTier": "max_20x" }"#
    static let loginMain =
        #"{ "label": "me", "email": "me@example.com", "role": "main", "kind": "login", "state": "ok", "planTier": "max_20x" }"#
    static let tokenRead =
        #"{ "label": "lab", "email": "lab@example.com", "role": "pool", "kind": "token", "state": "ok", "readingsAge": 60, "loginExpiresAt": "2027-10-27T10:00:00Z", "loginExpiresSource": "estimate" }"#

    static func status(_ rows: [String]) -> String {
        """
        { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
          "accounts": [ \(rows.joined(separator: ", ")) ] }
        """
    }

    /// A home with config.json or not, this status file or none, and a stand-in tool, with the
    /// window's model over it.
    @MainActor final class SetupHome {
        let root: URL
        let model: ManageViewModel
        var context: ToolContext { ToolContext(home: root, ambient: [:]) }

        init(config: Bool, registered: Bool = true, status: String?) throws {
            root = try Support.makeTempDir()
            let tool = root.appendingPathComponent("bin/agent-balancer")
            try FileManager.default.createDirectory(
                at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "#!/bin/sh\necho \"Fine: $1\"\n".write(to: tool, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: tool.path)
            let context = ToolContext(home: root, ambient: [:])
            model = ManageViewModel(
                context: context, runner: CLIRunner(context: context, candidates: [tool]),
                clock: { ManageScenes.now })
            try files(config: config, registered: registered, status: status)
            model.reload()
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        /// Puts config.json in place or not, registering the signed-in account and a pool one
        /// unless `registered` is false, and this status file or none.
        func files(config: Bool, registered: Bool = true, status: String?) throws {
            let data = context.dataRoot
            for name in [ConfigStore.fileName, "state/status.json"] {
                let url = data.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
            }
            if let status {
                try NoFollowWriter(root: data).put(
                    Data(status.utf8), folders: ["state"], name: "status.json")
            }
            if config {
                let me = Account(
                    label: "me", kind: Kind.login, role: Role.pool, email: "me@example.com")
                let lab = Account(label: "lab", kind: Kind.token, role: Role.pool)
                try ConfigStore(context: context).save(
                    Config(accounts: registered ? [me, lab] : []))
            }
        }
    }

    /// The content the window hands its views, as the window builds it from its model.
    static func windowContent(
        _ model: ManageViewModel, copy: @escaping (String) -> Void = { _ in }
    ) throws -> ManageContent {
        try #require(
            ViewTree.all(ManageContent.self, in: ManageWindowView(model: model, copy: copy).body)
                .first)
    }

    /// Whether each button `value` holds is enabled once the `.disabled` modifiers around it
    /// apply, in the order the body declares them. A view's own body is not stepped into.
    static func buttonsEnabled(in value: Any) -> [Bool] {
        var found: [Bool] = []
        func walk(_ value: Any, enabled: Bool, _ depth: Int) {
            guard depth < 200 else { return }
            if String(describing: type(of: value)).hasPrefix("Button<") {
                found.append(enabled)
                return
            }
            let parts = ViewTree.children(value)
            if String(describing: type(of: value)).hasPrefix("ModifiedContent<"),
                let content = parts.first(where: { $0.label == "content" })?.value,
                let modifier = parts.first(where: { $0.label == "modifier" })?.value
            {
                var next = enabled
                ViewTree.isEnabledTransform(modifier)?(&next)
                walk(content, enabled: next, depth + 1)
                return
            }
            for part in parts { walk(part.value, enabled: enabled, depth + 1) }
        }
        walk(value, enabled: true, 0)
        return found
    }

    /// The list's plus and minus, read from the code with the comments and string text blanked,
    /// so it holds on every system: the plus is on while the content can add and the minus while
    /// it can remove, as the window's model says.
    static func expectPlusAndMinusInTheCode() throws {
        let content = ColorSchemeTests.folded(try Self.code("Manage/ManageContent.swift"))
        let tools = try #require(
            AppSurfaceTests.block(after: "private var tools: some View", in: content))
        #expect(
            tools.contains(
                "plusMinus( , label: , enabled: canAdd, action: actions.openAdd) plusMinus( , label: , enabled: removeEnabled, action: actions.openRemove)"
            ))
        let button = try #require(
            AppSurfaceTests.block(after: "private func plusMinus(", in: content))
        #expect(button.hasPrefix("{ Button(action: action) {"))
        #expect(button.contains("} .buttonStyle(.plain).disabled(!enabled)"))
        let window = ColorSchemeTests.folded(try Self.code("Manage/ManageWindow.swift"))
        for passed in [
            "canAdd: model.canAdd, removeEnabled: removeEnabled,",
            "private var removeEnabled: Bool { model.panel?.remove?.enabled ?? false }",
        ] {
            #expect(window.contains(passed), "\(passed)")
        }
    }

    /// The window from its model: before `init` the setup and the plus button off; with a
    /// config.json that registers no account the setup and the plus on; from the first account
    /// on no setup. The setup's Copy button copies through the window's own copy. The code and
    /// the model prove the buttons on every system; the built buttons are read on macOS 27 and
    /// later, where the tree readers can follow their help tags.
    @Test func theWindowTakesTheSetupAndThePlusButtonFromItsModel() throws {
        try Self.expectPlusAndMinusInTheCode()
        let home = try SetupHome(config: false, status: nil)
        var copied: [String] = []
        let before = try Self.windowContent(home.model, copy: { copied.append($0) })
        #expect(home.model.canAct)
        #expect(before.setup == SetupChecklist.first && before.setup == home.model.setup)
        #expect(before.panel == nil && !before.canAdd && !before.removeEnabled)
        if #available(macOS 27, *) {
            #expect(Self.buttonsEnabled(in: before.body) == [false, false])
        }
        let list = try #require(
            ViewTree.all(ManageSetupSection.self, in: before.body).first.flatMap {
                ViewTree.all(SetupChecklistView.self, in: $0.body).first
            })
        #expect(list.model == before.setup)
        list.copy("agent-balancer init")
        #expect(copied == ["agent-balancer init"])

        try home.files(config: true, registered: false, status: Self.status([]))
        home.model.reload()
        let empty = try Self.windowContent(home.model)
        #expect(empty.setup == SetupChecklist.first && empty.panel == nil && empty.canAdd)
        #expect(!empty.removeEnabled)
        if #available(macOS 27, *) {
            #expect(Self.buttonsEnabled(in: empty.body) == [true, false])
        }

        for rows in [[Self.loginPool], [Self.loginMain, Self.tokenRead], [Self.tokenRead]] {
            try home.files(config: true, status: Self.status(rows))
            home.model.reload()
            let after = try Self.windowContent(home.model)
            #expect(after.setup == nil && after.panel != nil && after.canAdd, "\(rows.count)")
            #expect(ViewTree.all(ManageSetupSection.self, in: after.body).isEmpty)
            let panel = try #require(ViewTree.all(ManagePanelView.self, in: after.body).first)
            #expect(ViewTree.all(ManageSetupSection.self, in: panel.body).isEmpty)
        }
    }

    /// The menu's Add account before `init` opens Manage accounts on the setup alone and no Add
    /// sheet; once `init` has run it opens the sheet.
    @Test func theMenusAddAccountOpensTheWindowOnTheSetupBeforeInit() throws {
        let home = try SetupHome(config: false, status: nil)
        var shown = 0
        AddAccount.show(model: home.model) {
            shown += 1
            home.model.windowOpened()
        }
        #expect(shown == 1 && home.model.isOpen && home.model.add == nil)
        let content = try Self.windowContent(home.model)
        let list = try #require(content.setup)
        #expect(content.panel == nil && list == SetupChecklist.first)
        #expect(ViewTree.all(ManageSetupSection.self, in: content.body).map(\.model) == [list])

        try home.files(config: true, status: Self.status([Self.loginPool]))
        home.model.statusMayHaveChanged()
        AddAccount.show(model: home.model) { shown += 1 }
        #expect(shown == 2 && home.model.add != nil)
    }

    /// With no account the setup stands alone, with no "Pick an account." and no "No accounts
    /// yet", and a status that could not be read keeps its line under it. The panel of an
    /// account has no place for it.
    @Test func theSetupStandsAloneAndNeverAboveAnAccount() throws {
        let list = SetupChecklist.first
        func alone(_ notice: String?, _ setup: SetupChecklist?) -> ManageContent {
            ManageContent(
                rows: [], selection: nil, panel: nil, notice: notice, setup: setup, bar: nil,
                offReason: nil, canAdd: false, removeEnabled: false,
                endsDate: .constant("2026-11-16"), actions: ManageActions())
        }
        let bare = alone(nil, list)
        #expect(ViewTree.all(ManagePanelView.self, in: bare.body).isEmpty)
        #expect(ViewTree.all(ManageSetupSection.self, in: bare.body).map(\.model) == [list])
        let texts = ViewTree.texts(in: bare.body)
        #expect(
            !texts.contains("Pick an account.") && !texts.contains { $0.hasPrefix("No accounts") })
        let unread = "The status file could not be read."
        #expect(ViewTree.texts(in: alone(unread, list).body).contains(unread))

        let none = alone(nil, nil)
        #expect(ViewTree.all(ManageSetupSection.self, in: none.body).isEmpty)
        #expect(ViewTree.texts(in: none.body).contains("Pick an account."))
        // Even handed a setup beside an account, the window draws the account alone.
        var both = Self.content(ManageScenes.tokenAccounts)
        both.setup = list
        #expect(ViewTree.all(ManageSetupSection.self, in: both.body).isEmpty)
        let panel = try #require(ViewTree.all(ManagePanelView.self, in: both.body).first)
        #expect(ViewTree.all(ManageSetupSection.self, in: panel.body).isEmpty)
        let code = ColorSchemeTests.folded(
            NoScreenTests.code(try AppSurfaceTests.source("Manage/ManageContent.swift")))
        let view = try #require(
            AppSurfaceTests.block(after: "struct ManagePanelView: View", in: code))
        #expect(!view.contains("setup") && !view.contains("Setup"))
    }

    /// The window draws the setup through the menu's own view and adds nothing VoiceOver reads,
    /// so its words, Copy button and spoken label are the menu's, for every file state where the
    /// menu shows it.
    @Test func theSetupIsTheMenusOwnView() throws {
        let content = ColorSchemeTests.folded(
            NoScreenTests.code(try AppSurfaceTests.source("Manage/ManageContent.swift")))
        let section = try #require(
            AppSurfaceTests.block(after: "struct ManageSetupSection: View", in: content))
        #expect(
            section.contains(
                "SetupChecklistView(model: model, palette: Palette.of(scheme), copy: copy)"))
        #expect(!section.contains("accessibility"))
        #expect(content.components(separatedBy: "SetupChecklistView(").count - 1 == 1)
        #expect(
            content.components(separatedBy: "ManageSetupSection(model: setup, copy: actions.copy)")
                .count - 1 == 1)
        for own in ["SetupStepView(", "StepMarker(", "SectionHeader(", "SetupChecklist.title"] {
            #expect(!content.contains(own), "\(own)")
        }
        let window = ColorSchemeTests.folded(
            NoScreenTests.code(try AppSurfaceTests.source("Manage/ManageWindow.swift")))
        #expect(window.contains("setup: model.setup,"))
        #expect(window.contains("canAdd: model.canAdd,"))
        let states: [(Bool, String?)] = [
            (false, nil), (false, Self.status([])), (true, Self.status([])), (false, "not json"),
            (true, Self.status([Self.loginPool])),
        ]
        for (config, status) in states {
            // config.json there registers no account, as `remove` of the last one leaves it.
            let home = try SetupHome(config: config, registered: false, status: status)
            let reader = StatusReader(context: home.context)
            let menu = MenuBuilder.screen(
                MenuInputs(
                    configExists: reader.configExists(),
                    configAccounts: reader.validConfig()?.accounts.count, cliFound: true,
                    cliTried: [], status: reader.load(), now: ManageScenes.now,
                    backgroundMinutes: 60))
            let shown = try #require(menu.checklist, "\(config) \(status ?? "no status")")
            let drawn = try Self.windowContent(home.model)
            let section = try #require(ViewTree.all(ManageSetupSection.self, in: drawn.body).first)
            let view = try #require(ViewTree.all(SetupChecklistView.self, in: section.body).first)
            #expect(view.model == shown)
            #expect(view.model.command.copied == shown.command.copied)
        }
    }

    /// The Add sheet, drawn with no window, puts a green check mark on each step of a folder
    /// account that is done, and on every step once the folder is linked and signed in, so the
    /// setup shows as complete. The accounts are rows the tool writes.
    @Test(arguments: ["light", "dark"])
    func theAddSheetChecksEveryStepOfALinkedAndSignedInFolder(mode: String) throws {
        let good = try ColorSchemeTests.token(try ColorSchemeTests.palette(mode), "good", mode)
        let cases: [(name: String, document: String, label: String, done: Int)] = [
            ("just added", ManageScenes.addedFolder, "spare-b", 1),
            ("linked and signed out", ManageScenes.folderAccounts, "spare-b", 2),
            ("linked and signed in", ManageScenes.folderAccounts, "lab", 3),
        ]
        for (name, document, label, done) in cases {
            let account = try #require(
                ManageScenes.snapshot(document).first { $0.label == label }, "\(name)")
            var draft = AddDraft()
            draft.label = label
            draft.kind = Kind.folder
            draft.stage = .added
            let steps = ManageBuilder.addSteps(
                draft, account: account, settings: ManageSettings(), canAct: true,
                now: ManageScenes.now)
            let sheet = AddSheetContent(
                draft: .constant(draft), problem: nil, steps: steps, busy: false,
                tokenMode: .run, actions: AddSheetActions()
            )
            .environment(\.flatMaterials, true)
            .environment(\.colorScheme, mode == "dark" ? .dark : .light)
            let renderer = ImageRenderer(content: sheet)
            renderer.scale = 2
            let picture = try PNGPixels(try #require(renderer.cgImage))
            // The marks stand at the sheet's 16-point margin. This column crosses each one beside
            // its tick, so a filled mark is one run of the done color.
            let column = (0..<picture.height).map { picture.color(36, $0).isNear(good) }
            let checked = zip([false] + column, column).filter { !$0 && $1 }.count
            #expect(checked == done, "\(mode) \(name)")
            #expect(steps.count == 3, "\(mode) \(name)")
        }
    }

    /// Each ink run's top and bottom, in points, in the pane right of the list.
    static func runs(_ picture: PNGPixels, scale s: Int) -> [(top: Double, bottom: Double)] {
        var out: [(top: Double, bottom: Double)] = []
        var start: Int?
        for y in 0..<picture.height {
            var ink = false
            for x in (200 * s)..<picture.width where picture.color(x, y).luminance < 0.45 {
                ink = true
                break
            }
            if ink, start == nil { start = y }
            if !ink, let first = start {
                out.append((Double(first) / Double(s), Double(y) / Double(s)))
                start = nil
            }
        }
        return out
    }

    /// The leftmost ink column, in points, of the pane's rows from `top` to `bottom`.
    static func leftEdge(_ picture: PNGPixels, scale s: Int, _ top: Double, _ bottom: Double)
        -> Double?
    {
        var least: Int?
        for y in Int(top * Double(s))..<min(picture.height, Int(bottom * Double(s))) {
            for x in (200 * s)..<picture.width where picture.color(x, y).luminance < 0.45 {
                least = min(least ?? x, x)
                break
            }
        }
        return least.map { Double($0) / Double(s) }
    }

    /// Measured on the drawn window, light: the setup's title starts where an account heading's
    /// name does, at the groups' left edge.
    @Test func theSetupStartsWhereAnAccountsHeadingWould() throws {
        let size = ManageWindowView.openingSize
        let (base, s, _) = try Self.drawn(
            Self.content(ManageScenes.tokenAccounts), size: size, "light")
        let plain = Self.runs(base, scale: s)
        try #require(!plain.isEmpty, "\(plain)")
        let alone = ManageContent(
            rows: [], selection: nil, panel: nil, notice: nil, setup: SetupChecklist.first,
            bar: nil, offReason: nil, canAdd: false, removeEnabled: false,
            endsDate: .constant("2026-11-16"), actions: ManageActions())
        let (picture, _, _) = try Self.drawn(alone, size: size, "light")
        let lines = Self.runs(picture, scale: s)
        // The title, the step and the command with its Copy button.
        try #require(lines.count >= 3, "\(lines)")
        #expect(abs(lines[0].top - plain[0].top) <= 2, "title \(lines[0]) name \(plain[0])")
        let titleLeft = try #require(
            Self.leftEdge(picture, scale: s, lines[0].top, lines[0].bottom))
        let nameLeft = try #require(Self.leftEdge(base, scale: s, plain[0].top, plain[0].bottom))
        #expect(abs(titleLeft - nameLeft) <= 1.5, "\(titleLeft) \(nameLeft)")
    }

    /// Pixels in an error or warning hue in the pane right of the list, above `bottom` points.
    static func alarm(_ picture: PNGPixels, scale s: Int, above bottom: Double) -> Int {
        var count = 0
        for y in 0..<min(picture.height, Int(bottom * Double(s))) {
            for x in (198 * s)..<picture.width {
                let c = picture.color(x, y)
                guard c.chroma >= 0.3 else { continue }
                if c.hue <= 10 || c.hue >= 350 || (35...50).contains(c.hue) { count += 1 }
            }
        }
        return count
    }

    /// In both appearances, for every file state that shows the setup: no error or warning hue,
    /// nothing in the error or warning color, and the pane's margins and most of every row the
    /// window background, so no box or fill sits behind it.
    @Test(arguments: ["light", "dark"])
    func theSetupDrawsNoErrorColorOrMarkOnTheWindowBackground(mode: String) throws {
        let tokens = try ColorSchemeTests.palette(mode)
        let crit = try ColorSchemeTests.token(tokens, "crit", mode)
        let warn = try ColorSchemeTests.token(tokens, "warn", mode)
        let states: [(String, Bool, String?)] = [
            ("first run", false, nil), ("no account registered", true, Self.status([])),
            ("no account registered, an older status", true, Self.status([Self.loginPool])),
            ("no config, no account listed", false, Self.status([])),
            ("no config, an unreadable status", false, "not json"),
        ]
        let size = ManageWindowView.openingSize
        for (name, config, status) in states {
            let home = try SetupHome(config: config, registered: false, status: status)
            let content = try Self.windowContent(home.model)
            #expect(content.setup == SetupChecklist.first, "\(name)")
            let (picture, s, resolved) = try Self.drawn(content, size: size, mode)
            let bottom = Double(size.height) - 40
            #expect(Self.alarm(picture, scale: s, above: bottom) == 0, "\(mode) \(name)")
            let left = 197 * s
            let right = Int(size.width) * s
            var marked = 0
            for y in 0..<Int(bottom * Double(s)) {
                var plain = 0
                for x in (left + 2 * s)..<(right - 2 * s) {
                    let c = picture.color(x, y)
                    if c.isNear(crit) || c.isNear(warn) { marked += 1 }
                    if c.isNear(resolved) { plain += 1 }
                }
                let width = right - left - 4 * s
                #expect(plain * 2 >= width, "\(mode) \(name): row \(y / s) \(plain)/\(width)")
                for x in (left + 2 * s)..<(left + 14 * s)
                where !picture.color(x, y).isNear(resolved) {
                    Issue.record("\(mode) \(name): left margin drawn at \(x / s), \(y / s)")
                    return
                }
                for x in (right - 14 * s)..<(right - 2 * s)
                where !picture.color(x, y).isNear(resolved) {
                    Issue.record("\(mode) \(name): right margin drawn at \(x / s), \(y / s)")
                    return
                }
            }
            #expect(marked == 0, "\(mode) \(name)")
        }
    }

    // MARK: The off primary button

    /// The button drawn off screen over the window's own background; the label is the pixel that
    /// differs most from the pixel inside the button's left padding.
    @Test func theLabelOfAnOffCopperButtonKeepsTwoToOne() throws {
        for (mode, scheme, window) in [
            ("light", ColorScheme.light, RGBA(hex: 0xEDEEEE)),
            ("dark", ColorScheme.dark, RGBA(hex: 0x2B2D2C)),
        ] {
            let view = ChromeButton(title: "Create folder", style: .primary, enabled: false) {}
                .padding(8).background(Color(red: window.r, green: window.g, blue: window.b))
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let picture = try PNGPixels(try #require(renderer.cgImage))
            let y = picture.height / 2
            let ground = picture.color(26, y).over(window)
            var best = 1.0
            for row in 0..<picture.height {
                for x in 24..<(picture.width - 24) {
                    let seen = RGBA.contrast(picture.color(x, row).over(window), ground)
                    if seen > best { best = seen }
                }
            }
            #expect(best >= 2, "\(mode): the off label reads \(best) to 1")
        }
    }

    // MARK: A command is never cut

    @Test func aCommandTooLongForItsRoomWrapsAndIsNotCut() throws {
        let command = "agent-balancer config set a-long-label no-limit five_hour"
        func height(_ width: CGFloat, _ text: String) -> CGFloat {
            NSHostingView(
                rootView: CommandField(command: text, fill: true, copy: { _ in })
                    .frame(width: width)
            ).fittingSize.height
        }
        #expect(height(150, command) > height(150, "agent-balancer status") + 4)
        #expect(height(150, command) > height(900, command) + 4)
    }

    // MARK: The Add button says what it does

    @Test func theTokenButtonSaysSignInOnlyWhenTheSheetSignsIn() {
        #expect(AddSheetContent.submitTitle(token: true, mode: .showCommand) == "Add account")
        #expect(AddSheetContent.submitTitle(token: true, mode: .run) == "Sign in and add\u{2026}")
        #expect(AddSheetContent.submitTitle(token: false, mode: .showCommand) == "Create folder")
    }

    // MARK: The Sign-in group lines up

    /// A hosted test cannot read positions off screen cheaply, so this holds the layout the way
    /// the other look tests hold theirs: State nests its dot and words like Shared settings, and
    /// the problem's mark takes a column of its own.
    @Test func theStateValueAndTheProblemTextStartWhereTheOtherValuesDo() throws {
        let content = ColorSchemeTests.folded(try Self.code("Manage/ManageContent.swift"))
        #expect(
            content.contains(
                /rowName\([^)]*\) HStack\(alignment: \.firstTextBaseline, spacing: 8\) \{ Circle\(\)\.fill\(panel\.signedIn/
            ))
        let box = try #require(
            AppSurfaceTests.block(after: "var problemBox: some View", in: content))
        #expect(
            box.contains(
                "HStack(alignment: .top, spacing: 8) { StatusMark(kind: .error, palette: palette).padding(.top, 2) VStack"
            ))
    }

    // MARK: The last change names its day when it is not today

    @Test func theLastChangeLineNamesTheDayOfAnOlderChange() {
        let now = RenderScenes.now
        let bar = ManageBar(
            command: "agent-balancer config set a ends none", ok: false, text: "Busy.",
            at: now.addingTimeInterval(-13 * 86_400))
        let day = ManageFooter.time(bar.at, now: now)
        #expect(day.contains("Oct 27"), "\(day)")
        #expect(ManageContent.barSpoken(bar, now: now).contains(day))
        let today = ManageFooter.time(now.addingTimeInterval(-60), now: now)
        #expect(!today.contains(","), "\(today)")
    }

    @Test func theUsagePageButtonIsNamedByItsTitleAndHintedByItsTip() throws {
        let content = ColorSchemeTests.folded(try Self.code("Manage/ManageContent.swift"))
        let button = try #require(
            AppSurfaceTests.block(after: "struct UsagePageButton: View", in: content))
        #expect(button.contains(".accessibilityHint(Self.tip)"))
        #expect(!button.contains("spoken"))
    }
}
