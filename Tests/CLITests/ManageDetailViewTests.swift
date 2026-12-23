import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// The selected account's details as Manage accounts draws them: five titled groups, Account,
/// Usage, Sign-in, Warnings and Details, in that order, under the heading with Open usage page
/// and above Remove; each row one VoiceOver element that reads its name and then its value; Make
/// main on a pool account's Role row; every bar the menu's own and as wide as the next; and
/// nothing drawn behind them. Views are read by reflection or drawn into a bitmap in a window
/// never ordered in.
@MainActor
@Suite(.serialized) struct ManageDetailViewTests {
    /// The window's clock and when the status was written. The words a time reads as are the
    /// model's, which CoreTests check in a fixed zone.
    static let now = ISO8601DateFormatter().date(from: "2026-11-09T21:13:00Z")!
    static let generated = ISO8601DateFormatter().date(from: "2026-11-09T21:10:00Z")!

    static func account(_ fields: String) throws -> AccountSnapshot {
        let text = #"{ "schemaVersion": 1, "accounts": [ { \#(fields) } ] }"#
        guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(text.utf8)) else {
            return try #require(nil as AccountSnapshot?, "\(text)")
        }
        return try #require(snapshot.accounts.first)
    }

    static func panel(_ fields: String, settings: ManageSettings = ManageSettings()) throws
        -> ManagePanel
    {
        ManageBuilder.panel(
            try account(fields), settings: settings, now: now, checked: generated,
            folderPath: "~/.agent-balancer/accounts/lab/.claude")
    }

    // MARK: Fixtures, a login, a token and a folder account with every value

    static let readings = """
        "fiveHour": { "usedPercent": 18.0, "resetsAt": "2026-11-10T01:00:00Z", "source": "probe" },
        "weekly": { "usedPercent": 42.0, "resetsAt": "2026-11-16T17:00:00Z", "source": "probe" },
        "fable": { "usedPercent": 7.5, "resetsAt": "2026-11-16T17:00:00Z", "source": "probe" },
        "windows": [
          { "name": "five_hour", "usedPercent": 18.0, "resetsAt": "2026-11-10T01:00:00Z",
            "readAt": "2026-11-09T21:05:00Z", "source": "probe" },
          { "name": "seven_day", "usedPercent": 42.0, "resetsAt": "2026-11-16T17:00:00Z",
            "readAt": "2026-11-09T21:05:00Z", "source": "probe" },
          { "name": "seven_day_overage_included", "usedPercent": 7.5,
            "resetsAt": "2026-11-16T17:00:00Z", "readAt": "2026-11-09T21:06:00Z",
            "source": "probe" },
          { "name": "seven_day_opus", "usedPercent": 96.0, "resetsAt": "2026-11-16T17:00:00Z",
            "readAt": "2026-11-09T21:06:00Z", "source": "probe" }
        ],
        "readingsAge": 240
        """

    static let login = #"""
        "label": "me", "email": "me@example.com", "role": "main", "kind": "login", "state": "ok",
        "planTier": "max_20x",
        "signIn": { "endsAt": "2026-11-12T08:00:00Z", "latestEndsAt": "2026-12-12T08:00:00Z",
          "endsSource": "auth-text", "level": "warning", "command": "claude auth login" },
        "warnings": [ { "code": "login_expiring", "text": "Login expires Nov 12." } ],
        """# + readings

    static let token = #"""
        "label": "lab", "email": "lab@example.com", "role": "pool", "kind": "token", "state": "ok",
        "loginExpiresAt": "2027-10-27T10:00:00Z", "loginExpiresSource": "estimate",
        "signIn": { "endsAt": "2027-10-27T10:00:00Z", "latestEndsAt": null,
          "endsSource": "token-estimate", "level": "ok", "command": null },
        "noLimit": ["five_hour"],
        """# + readings

    static let folder = #"""
        "label": "lab", "email": "lab@example.com", "role": "pool", "kind": "folder", "state": "ok",
        "linked": true, "sessionsShared": true, "planTier": "max_5x", "signInCheck": "signed_in",
        "signIn": { "endsAt": "2026-11-20T08:00:00Z", "latestEndsAt": null,
          "endsSource": "auth-json", "level": "notice", "command": "agent-balancer login lab" },
        "warnings": [ { "code": "login_expiring", "text": "Login expires Nov 20." } ],
        """# + readings

    static func view(_ panel: ManagePanel) -> ManagePanelView {
        ManagePanelView(
            panel: panel, endsDate: .constant("2026-12-01"), actions: ManageActions(),
            removeEnabled: true)
    }

    /// The accessibility labels a view value sets itself, in the order it declares them.
    static func labels(in value: Any) throws -> [String] {
        let key = try #require(TipMarkTests.entryKey(Color.clear.accessibilityLabel("x")))
        return TipMarkTests.accessibility(in: value).filter { $0.key == key }.flatMap(\.texts)
    }

    /// The rows VoiceOver reads, from the code, so it holds on every system: each label the panel
    /// and a usage row set names an element that ignores the views inside it, but the fix's and
    /// the end choices', which hold controls and contain them; each reads its row's name, then
    /// its value; and the groups lay the rows out in the order the labels are read.
    static func expectRowElementsInTheCode() throws {
        #expect(DetailRow(name: "Role", value: "Pool").spoken == "Role, Pool")
        let source = try AppSurfaceTests.source("Manage/ManageContent.swift")
        let code = NoScreenTests.code(source)
        func block(_ marker: String) throws -> String {
            ColorSchemeTests.folded(
                try #require(AppSurfaceTests.block(after: marker, in: code), "\(marker)"))
        }
        let panel = try block("struct ManagePanelView: View")
        let shapes = panel.components(separatedBy: ".accessibilityLabel(").dropLast().map {
            $0.hasSuffix(".accessibilityElement(children: .ignore) ")
                ? "ignore"
                : $0.hasSuffix(".accessibilityElement(children: .contain) ") ? "contain" : "other"
        }
        #expect(
            shapes == ["ignore", "ignore", "contain", "ignore", "ignore", "ignore", "contain"],
            "\(shapes)")
        let row = try block("struct UsageRowView: View")
        #expect(
            row.hasSuffix(
                ".accessibilityElement(children: .ignore) .accessibilityLabel(row.spoken) } }"))
        // The words each label reads, with its string text kept.
        let words = ColorSchemeTests.folded(source)
        for labelled in [
            ".accessibilityElement(children: .ignore) .accessibilityLabel(row.spoken) trailing()",
            #".accessibilityLabel(DetailRow(name: "State", value: panel.signInText).spoken)"#,
            #".accessibilityElement(children: .contain) .accessibilityLabel("Fix")"#,
            #"DetailRow( name: "Shared settings", value: panel.sharedText ?? ManageBuilder.notKnown ).spoken)"#,
            #"DetailRow(name: "Folder", value: panel.folderPath ?? ManageBuilder.notKnown).spoken)"#,
            #".accessibilityElement(children: .contain) .accessibilityLabel("Ends")"#,
            #"group("Account") { account } group("Usage") { usage } group("Sign-in", focused: $signInFocused) { signIn }.id(Self.signInID) group("Warnings") { warnings } group("Details") { details }"#,
        ] {
            #expect(words.contains(labelled), "\(labelled)")
        }
        // Within each group, the rows in the order they are read.
        let account = try block("private var account: some View")
        for part in [
            "detailRow(panel.account.label) detailRow(panel.account.kind) detailRow(panel.account.role) {",
            "if let reserve = panel.reserve { detailRow(reserve) } detailRow(panel.account.email) {",
        ] {
            #expect(account.contains(part), "\(part)")
        }
        #expect(
            account.hasSuffix(
                "detailRow(panel.account.plan) { if let enabled = panel.acceptPlan { acceptPlanButton(enabled: enabled) } } } }"
            ))
        #expect(
            try block("private var usage: some View").contains(
                "UsageRowView(row: row, palette: palette) } detailRow(panel.limited) detailRow(panel.inUse) detailRow(panel.lastChecked) }"
            ))
        let signIn = try block("private var signIn: some View")
        let state = try #require(
            signIn.range(
                of:
                    ".accessibilityElement(children: .ignore) .accessibilityLabel(DetailRow(name: , value: panel.signInText).spoken)"
            ))
        let expires = try #require(signIn.range(of: "detailRow(panel.expires) {"))
        #expect(state.upperBound < expires.lowerBound)
        #expect(
            signIn.contains(
                "detailRow(panel.latestEnd) warningRow if let command = panel.fixCommand {"))
        #expect(
            signIn.hasSuffix(
                "if panel.kind == .folder { shared } if let sharing = panel.sharedSessions { sharedSessions(sharing) } problemBox } }"
            ))
        #expect(
            try block("private func sharedSessions(").hasPrefix("{ detailRow(control.row) {"))
        #expect(
            try block("private var warningRow: some View").hasSuffix(
                ".accessibilityElement(children: .ignore) .accessibilityLabel(panel.warning.spoken) }"
            ))
        let details = try block("private var details: some View")
        #expect(details.contains("if panel.kind != .login {"))
        #expect(
            details.hasSuffix(
                "} else { detailRow(panel.endsText) } detailRow(panel.noLimit) fiveHourBox if panel.kind == .folder { folder } } }"
            ))
    }

    static let kinds: [(String, String)] = [("login", login), ("token", token), ("folder", folder)]

    // MARK: The groups

    /// For each kind, the group titles in order, each after the heading and before the rows it
    /// heads, and each a header for VoiceOver.
    @Test func theDetailsAreFiveTitledGroupsInOrder() throws {
        for (name, fields) in Self.kinds {
            let panel = try Self.panel(fields)
            let texts = ViewTree.texts(in: Self.view(panel).body)
            let titles = ["Account", "Usage", "Sign-in", "Warnings", "Details"]
            let at = titles.compactMap { texts.firstIndex(of: $0) }
            #expect(at.count == 5 && at == at.sorted(), "\(name): \(texts)")
            // Each group's first row comes right after its title.
            #expect(texts[at[0] + 1] == "Label", "\(name)")
            #expect(texts[at[2] + 1] == "State", "\(name)")
            for row in ["Limited", "In use", "Last checked"] {
                #expect(texts.firstIndex(of: row).map { $0 > at[1] && $0 < at[2] } == true)
            }
            #expect(texts.firstIndex(of: "Latest end").map { $0 > at[2] && $0 < at[3] } == true)
            #expect(texts.firstIndex(of: "No 5-hour limit").map { $0 > at[4] } == true, "\(name)")
            #expect(!texts.contains(""), "\(name): a blank text")
        }
        let content = ColorSchemeTests.folded(
            try AppSurfaceTests.source("Manage/ManageContent.swift"))
        let sections = try #require(
            AppSurfaceTests.block(
                after: "@ViewBuilder private var sections: some View", in: content))
        #expect(
            sections.contains(
                #"group("Account") { account } group("Usage") { usage } group("Sign-in", focused: $signInFocused) { signIn }.id(Self.signInID) group("Warnings") { warnings } group("Details") { details } if panel.kind != .login { removeGroup }"#
            ))
        let group = try #require(
            AppSurfaceTests.block(after: "private func group<Content: View>", in: content))
        #expect(
            group.contains("Text(title).sectionHeaderStyle().accessibilityAddTraits(.isHeader)"))
        // Each warning is a row of its own, read as the others are.
        let warnings = try #require(
            AppSurfaceTests.block(after: "private var warnings: some View", in: content))
        #expect(warnings.contains("{ _, row in detailRow(row) }"))
    }

    /// Open usage page stays in the heading and Remove at the end, for every kind it was on.
    @Test func openUsagePageAndRemoveStay() throws {
        for (name, fields) in Self.kinds {
            let panel = try Self.panel(fields)
            let body = Self.view(panel).body
            #expect(ViewTree.all(UsagePageButton.self, in: body).count == 1, "\(name)")
            let remove = ViewTree.all(ChromeButton.self, in: body).filter {
                $0.title == "Remove account\u{2026}"
            }
            #expect(remove.count == (panel.kind == .login ? 0 : 1), "\(name)")
        }
    }

    // MARK: What VoiceOver reads

    /// Each row the panel draws itself is one element that reads its name, then its value, in
    /// the order the groups lay them out; the choices of Ends and the fix carry their names.
    @Test func eachRowReadsItsNameThenItsValueAsOneElement() throws {
        try Self.expectRowElementsInTheCode()
        for (name, fields) in Self.kinds {
            let panel = try Self.panel(fields)
            var expected = [panel.account.label, panel.account.kind, panel.account.role]
                .map(\.spoken)
            if let reserve = panel.reserve { expected.append(reserve.spoken) }
            expected += [panel.account.email, panel.account.plan].map(\.spoken)
            expected += [panel.limited, panel.inUse, panel.lastChecked].map(\.spoken)
            expected.append("State, \(panel.signInText)")
            expected.append(panel.expires.spoken)
            expected.append(panel.latestEnd.spoken)
            expected.append(panel.warning.spoken)
            if panel.fixCommand != nil { expected.append("Fix") }
            if panel.kind == .folder {
                expected.append("Shared settings, \(panel.sharedText ?? "")")
                expected.append("Shared sessions, On")
            }
            expected.append(panel.kind != .login ? "Ends" : panel.endsText.spoken)
            expected.append(panel.noLimit.spoken)
            if panel.kind == .folder { expected.append("Folder, \(panel.folderPath ?? "")") }
            // Below macOS 27 SwiftUI keeps the labels where no reader can follow.
            if #available(macOS 27, *) {
                let got = try Self.labels(in: Self.view(panel).body)
                #expect(got == expected, "\(name): \(got)")
            }
        }
        #expect(
            try Self.panel(Self.login).warning.spoken
                == "Warning level, Warning: Login expires Nov 12.")
    }

    /// Each usage row is one element that reads the row's own sentence, and hides the bar's and
    /// the words' own elements inside it.
    @Test func eachUsageRowReadsAsOneSentence() throws {
        for (name, fields) in Self.kinds {
            let panel = try Self.panel(fields)
            // Below macOS 27 SwiftUI keeps the labels where no reader can follow.
            if #available(macOS 27, *) {
                for row in panel.usage {
                    let view = UsageRowView(row: row, palette: .light)
                    #expect(try Self.labels(in: view.body) == [row.spoken], "\(name) \(row.name)")
                }
            }
            #expect(panel.usage[1].spoken.hasPrefix("Weekly all models, 42 percent used, resets "))
        }
        let code = ColorSchemeTests.folded(
            NoScreenTests.code(try AppSurfaceTests.source("Manage/ManageContent.swift")))
        let row = try #require(AppSurfaceTests.block(after: "struct UsageRowView: View", in: code))
        #expect(
            row.hasSuffix(
                ".accessibilityElement(children: .ignore) .accessibilityLabel(row.spoken) } }"))
        #expect(
            code.contains(
                "ForEach(panel.usage) { row in UsageRowView(row: row, palette: palette) }"))
    }

    /// The mark the row speaks is the mark the menu draws beside the same bar, on a grid across
    /// the tone lines.
    @Test func aUsageRowSpeaksTheMarkTheMenuDraws() throws {
        for used in [0, 41, 79.95, 80, 94.95, 95, 99.94, 99.95, 100] as [Double] {
            let panel = try Self.panel(
                #""label": "lab", "role": "pool", "kind": "token", "state": "ok", "#
                    + #""weekly": { "usedPercent": \#(used), "resetsAt": "2026-11-16T17:00:00Z", "source": "probe" }"#
            )
            let row = panel.usage[1]
            let meter = try #require(row.meter)
            let words = row.spoken.components(separatedBy: ", ")
            if let mark = MeterLine.mark(for: meter) {
                #expect(words.count == 4 && words[2] == mark.spoken, "\(used): \(row.spoken)")
            } else {
                #expect(words.count == 3, "\(used): \(row.spoken)")
            }
        }
    }

    /// The tips of the panel are the ones it had, each on its row: the email's, the sign-in's,
    /// the token file's on the token's end, the shared settings' and the two of Ends.
    @Test func theHelpTipsKeepTheirRows() throws {
        for (name, fields) in Self.kinds {
            let panel = try Self.panel(fields)
            #expect(
                TipMarkTests.tips(in: Self.view(panel).body) == TipMarkTests.expectedTips(panel),
                "\(name)")
        }
    }

    // MARK: Drawn

    /// The panel of each kind with every value, its bars included, drawn in a window never
    /// ordered in, light and dark: no band of the pane is mostly drawn, so nothing sits behind
    /// the groups.
    @Test(arguments: ["light", "dark"]) func theDetailsDrawNothingBehindTheirGroups(mode: String)
        throws
    {
        let source = try AppSurfaceTests.source("Manage/ManageContent.swift")
        #expect(source.components(separatedBy: ".frame(width: ManageMetrics.barWidth)").count == 2)
        for (name, fields) in Self.kinds {
            let panel = try Self.panel(fields)
            let content = ManageContent(
                rows: [ManageBuilder.listRow(try Self.account(fields), now: Self.now)],
                selection: "lab", panel: panel, notice: nil, bar: nil, offReason: nil,
                canAdd: true, removeEnabled: true, endsDate: .constant("2026-12-01"),
                actions: ManageActions())
            let size = CGSize(width: ManageWindowView.openingSize.width, height: 1200)
            let (picture, s, resolved) = try ManageLookTests.drawn(content, size: size, mode)
            let left = 197 * s
            let right = Int(size.width) * s
            let width = right - left - 4 * s
            // No band taller than a line of text is mostly drawn, as a fill would be.
            var band = 0
            for y in 0..<(Int(size.height) - 40) * s {
                var plain = 0
                for x in (left + 2 * s)..<(right - 2 * s)
                where picture.color(x, y).isNear(resolved) {
                    plain += 1
                }
                band = plain * 2 >= width ? 0 : band + 1
                #expect(band <= 8 * s, "\(mode) \(name): rows to \(y / s) \(plain)/\(width)")
            }
        }
    }

    /// Each usage bar starts past the one name column and is one width, whatever the window's
    /// name, so every bar in the panel ends at the same point: a full bar, drawn alone for names
    /// of each length, fills the same span.
    @Test func everyBarStartsAndEndsAtTheSamePoint() throws {
        var spans: Set<[Int]> = []
        for name in ["five_hour", "seven_day", "seven_day_oauth_apps", "x"] {
            let meter = ManageBuilder.meter(name: ManageBuilder.windowName(name), used: 100)
            let row = UsageRow(
                id: name, name: ManageBuilder.windowName(name), meter: meter,
                value: meter.valueText, reset: "Resets Mon 9:00 AM", spoken: "")
            let view = UsageRowView(row: row, palette: .light).frame(width: 500)
                .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let picture = try PNGPixels(try #require(renderer.cgImage))
            // The longest unbroken run of drawn pixels on any line is the full bar's fill.
            var best: [Int] = [0, -1]
            for y in 0..<picture.height {
                var start = -1
                for x in 0...picture.width {
                    let drawn = x < picture.width && picture.color(x, y).a > 0.5
                    if drawn, start < 0 { start = x }
                    if !drawn, start >= 0 {
                        if x - 1 - start > best[1] - best[0] { best = [start, x - 1] }
                        start = -1
                    }
                }
            }
            #expect(
                abs(Double(best[0]) / 2 - (ManageMetrics.nameColumn + ManageMetrics.nameGap)) <= 1,
                "\(name): \(best)")
            #expect(abs(Double(best[1] - best[0] + 1) / 2 - ManageMetrics.barWidth) <= 1, "\(name)")
            spans.insert(best)
        }
        #expect(spans.count == 1, "\(spans)")
        let source = ColorSchemeTests.folded(
            try AppSurfaceTests.source("Manage/ManageContent.swift"))
        let row = try #require(
            AppSurfaceTests.block(after: "struct UsageRowView: View", in: source))
        #expect(row.contains(".frame(width: ManageMetrics.nameColumn, alignment: .leading)"))
        #expect(
            row.contains(
                "MeterBar(model: meter, palette: palette) .frame(width: ManageMetrics.barWidth)"))
    }
}
