import Foundation
import Testing

@testable import Core

/// The selected account's details in Manage accounts: the Account, Usage, Sign-in, Warnings and
/// Details rows built from the status the tool writes, for a login, a token and a folder account,
/// with each value and without it. A value the status lacks reads as words, never blank, and each row
/// has the words VoiceOver reads for it, its name first.
@Suite(.serialized, .localZone("America/Los_Angeles")) struct ManageDetailTests {
    /// Monday, Nov 9, 2026, 1:13 PM in Los Angeles.
    static let now = ISO8601DateFormatter().date(from: "2026-11-09T21:13:00Z")!
    static let generated = ISO8601DateFormatter().date(from: "2026-11-09T21:10:00Z")!

    static func account(_ fields: String) throws -> AccountSnapshot {
        let text = #"{ "schemaVersion": 1, "accounts": [ { \#(fields) } ] }"#
        guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(text.utf8)),
            let first = snapshot.accounts.first
        else { throw Unread(text: text) }
        return first
    }

    struct Unread: Error { let text: String }

    @MainActor static func panel(
        _ fields: String, settings: ManageSettings = ManageSettings(), checked: Date? = generated
    ) throws -> ManagePanel {
        ManageBuilder.panel(
            try account(fields), settings: settings, now: now, checked: checked,
            folderPath: "~/.agent-balancer/accounts/lab/.claude")
    }

    // MARK: Fixtures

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

    /// The usage rows every fixture above gives, the menu's three first and then the rest.
    static let usage: [(name: String, value: String, reset: String?, spoken: String)] = [
        ("5 hours", "18% used", "Resets 5:00 PM", "5 hours, 18 percent used, resets 5 PM"),
        (
            "Weekly all models", "42% used", "Resets Nov 16",
            "Weekly all models, 42 percent used, resets November 16"
        ),
        ("Fable", "7.5% used", "Resets Nov 16", "Fable, 7.5 percent used, resets November 16"),
        (
            "Weekly opus", "96% used", "Resets Nov 16",
            "Weekly opus, 96 percent used, near limit, resets November 16"
        ),
    ]

    static func expectUsage(_ panel: ManagePanel, _ place: String) {
        #expect(panel.usage.map(\.name) == Self.usage.map(\.name), "\(place)")
        #expect(panel.usage.map(\.value) == Self.usage.map(\.value), "\(place)")
        #expect(panel.usage.map(\.reset) == Self.usage.map(\.reset), "\(place)")
        #expect(panel.usage.map(\.spoken) == Self.usage.map(\.spoken), "\(place)")
        #expect(panel.usage.allSatisfy { $0.meter != nil }, "\(place)")
        #expect(
            panel.usage.map(\.id) == [
                "five_hour", "seven_day", "seven_day_overage_included", "seven_day_opus",
            ], "\(place)")
    }

    // MARK: Each kind with every value

    @Test @MainActor func aLoginAccountShowsEveryGroupsRows() throws {
        let panel = try Self.panel(Self.login)
        #expect(
            panel.account.all.map(\.spoken) == [
                "Label, me", "Kind, Login, the default folder's own sign-in", "Role, Main",
                "Email, me@example.com", "Plan, max_20x",
            ])
        Self.expectUsage(panel, "login")
        #expect(panel.lastChecked.spoken == "Last checked, 1:06 PM")
        #expect(panel.expires.spoken == "Expires, Nov 12, 2026")
        #expect(panel.warning.spoken == "Warning level, Warning: Login expires Nov 12.")
        #expect(panel.warningLevel == .warning)
        #expect(panel.fixCommand == "claude auth login")
        #expect(panel.noLimit.spoken == "No 5-hour limit, Off")
        #expect(panel.folderPath == nil)
    }

    @Test @MainActor func aTokenAccountShowsEveryGroupsRows() throws {
        let panel = try Self.panel(Self.token)
        #expect(
            panel.account.all.map(\.spoken) == [
                "Label, lab", "Kind, Token, a sign-in token that lasts a year", "Role, Pool",
                "Email, lab@example.com", "Plan, Not reported for a token",
            ])
        Self.expectUsage(panel, "token")
        #expect(panel.expires.spoken == "Expires, Oct 27, 2027, estimated")
        #expect(panel.warning.spoken == "Warning level, None" && panel.warningLevel == nil)
        #expect(panel.fixCommand == nil)
        #expect(panel.noLimit.spoken == "No 5-hour limit, On")
        #expect(panel.tokenTip == ManageTips.tokenFile && panel.emailTip == ManageTips.tokenEmail)
    }

    @Test @MainActor func aFolderAccountShowsEveryGroupsRows() throws {
        let panel = try Self.panel(Self.folder)
        #expect(
            panel.account.all.map(\.spoken) == [
                "Label, lab", "Kind, Folder, a full sign-in in its own folder", "Role, Pool",
                "Email, lab@example.com", "Plan, max_5x",
            ])
        Self.expectUsage(panel, "folder")
        #expect(panel.expires.spoken == "Expires, Nov 20, 2026")
        #expect(panel.warning.spoken == "Warning level, Notice: Login expires Nov 20.")
        #expect(panel.warningLevel == .notice)
        // Signed in, so no Sign in button: the command shows as the fix.
        #expect(panel.signIn == nil && panel.fixCommand == "agent-balancer login lab")
        #expect(panel.folderPath == "~/.agent-balancer/accounts/lab/.claude")
        #expect(panel.sharedText == "Linked \u{00B7} checked 3 min ago")
        #expect(panel.sharedSessions?.row.spoken == "Shared sessions, On")
    }

    // MARK: Without each value

    /// Each optional field of a row, so every mix of them can be left out.
    static let optional: [String] = [
        #""email": "lab@example.com""#, #""planTier": "max_20x""#,
        #""fiveHour": { "usedPercent": 18.0, "resetsAt": "2026-11-10T01:00:00Z", "source": "probe" }"#,
        #""weekly": { "usedPercent": 42.0, "resetsAt": "2026-11-16T17:00:00Z", "source": "probe" }"#,
        #""fable": { "usedPercent": null, "guaranteedLeftPercentOfCap": 40, "source": "estimate" }"#,
        #""windows": [ { "name": "seven_day_opus", "usedPercent": 10, "resetsAt": null, "readAt": "2026-11-09T20:00:00Z", "source": "probe" } ]"#,
        #""readingsAge": 600"#,
        #""signIn": { "endsAt": "2026-11-12T08:00:00Z", "latestEndsAt": null, "endsSource": "auth-json", "level": "error", "command": "agent-balancer login lab" }"#,
        #""noLimit": ["five_hour"]"#,
    ]

    /// Every kind with every mix of the optional fields, 3 times 512 rows: no row of any group is
    /// blank, the menu's three windows always lead, and a value the row lacks reads in words.
    @Test @MainActor func aValueTheStatusLacksReadsInWordsNeverBlank() throws {
        var checked = 0
        for kind in [Kind.login, Kind.token, Kind.folder] {
            for bits in 0..<(1 << Self.optional.count) {
                let picked = Self.optional.indices.filter { bits & (1 << $0) != 0 }
                    .map { Self.optional[$0] }
                let fields =
                    #""label": "lab", "role": "pool", "kind": "\#(kind)", "state": "ok""#
                    + picked.map { ", " + $0 }.joined()
                let panel = try Self.panel(fields)
                var rows =
                    panel.account.all + [
                        panel.lastChecked, panel.expires, panel.warning, panel.noLimit,
                        panel.limited, panel.inUse, panel.latestEnd, panel.endsText,
                    ]
                rows += panel.warnings
                rows += panel.sharedSessions.map { [$0.row] } ?? []
                let place = "\(kind) \(bits)"
                #expect((panel.sharedSessions != nil) == (kind == Kind.folder), "\(place)")
                for row in rows {
                    #expect(!row.name.isEmpty && !row.value.isEmpty, "\(place): \(row)")
                    #expect(row.spoken == row.name + ", " + row.value, "\(place)")
                }
                #expect(
                    Array(panel.usage.prefix(3).map(\.name)) == [
                        "5 hours", "Weekly all models", "Fable",
                    ], "\(place)")
                for row in panel.usage {
                    #expect(!row.value.isEmpty && row.spoken.hasPrefix(row.name + ", "), "\(place)")
                    if row.meter == nil {
                        #expect(row.reset == nil, "\(place): no reading, no reset")
                    }
                }
                let has = { (key: String) in picked.contains { $0.hasPrefix("\"\(key)\"") } }
                #expect(
                    panel.account.email.value == (has("email") ? "lab@example.com" : "Not set"),
                    "\(place)")
                let plan =
                    kind == Kind.token
                    ? "Not reported for a token" : (has("planTier") ? "max_20x" : "Not known")
                #expect(panel.account.plan.value == plan, "\(place)")
                #expect(
                    panel.usage[1].value == (has("weekly") ? "42% used" : "No reading yet"),
                    "\(place)")
                // A week with a reading had a reply, so the menu's words stand in for the window.
                let unread = has("weekly") ? "No 5-hour use reported" : "No reading yet"
                let five =
                    has("fiveHour")
                    ? "18% used" : (has("noLimit") ? "No limit, by your setting" : unread)
                #expect(panel.usage[0].value == five, "\(place)")
                #expect(
                    panel.usage[2].value
                        == (has("fable") ? "up to 60% used (est.)" : "No reading yet"),
                    "\(place)")
                #expect(panel.usage.count == (has("windows") ? 4 : 3), "\(place)")
                let read = has("windows") || has("readingsAge")
                #expect((panel.lastChecked.value == "Not checked yet") == !read, "\(place)")
                #expect(
                    panel.expires.value == (has("signIn") ? "Nov 12, 2026" : "Not known"),
                    "\(place)")
                #expect(
                    panel.warning.value == (has("signIn") ? "Error" : "None"), "\(place)")
                #expect(panel.noLimit.value == (has("noLimit") ? "On" : "Off"), "\(place)")
                checked += 1
            }
        }
        #expect(checked == 3 * 512)
    }

    // MARK: Usage

    /// The weekly row as VoiceOver reads it, word for word.
    @Test @MainActor func theWeeklyRowReadsAsOneSentence() throws {
        let panel = try Self.panel(
            #""label": "lab", "role": "pool", "kind": "token", "state": "ok", "#
                + #""weekly": { "usedPercent": 42, "resetsAt": "2026-11-16T17:00:00Z", "source": "probe" }"#
        )
        #expect(panel.usage[1].spoken == "Weekly all models, 42 percent used, resets November 16")
        #expect(panel.usage[1].reset == "Resets Nov 16")
    }

    /// Every window the status holds shows, after the menu's three, once, in the status's order,
    /// by its own words; the menu's three never show twice.
    @Test @MainActor func everyOtherWindowTheStatusHoldsShowsAfterTheMenusThree() throws {
        let names = [
            "five_hour", "seven_day", "seven_day_overage_included", "seven_day_opus",
            "seven_day_oauth_apps", "five_hour_sonnet", "monthly_extra",
        ]
        let windows = names.enumerated().map { index, name in
            #"{ "name": "\#(name)", "usedPercent": \#(index * 10), "resetsAt": null, "#
                + #""readAt": "2026-11-09T20:00:00Z", "source": "probe" }"#
        }
        let panel = try Self.panel(
            #""label": "lab", "role": "pool", "kind": "token", "state": "ok", "windows": [ "#
                + windows.joined(separator: ", ") + " ]")
        #expect(
            panel.usage.map(\.name) == [
                "5 hours", "Weekly all models", "Fable", "Weekly opus", "Weekly oauth apps",
                "5 hours sonnet", "Monthly extra",
            ])
        #expect(panel.usage.map(\.id) == names)
        // The menu's three read from their own fields, which this row lacks.
        #expect(panel.usage.prefix(3).allSatisfy { $0.meter == nil })
        #expect(
            panel.usage.dropFirst(3).map(\.value) == [
                "30% used", "40% used", "50% used", "60% used",
            ])
        #expect(panel.usage[3].spoken == "Weekly opus, 30 percent used")
        #expect(panel.lastChecked.value == "12:00 PM")
    }

    /// The bars are the menu's: for every value on a grid across the tone lines, each of the
    /// menu's three meters, Fable with its setting on, has the menu's fill, tone and words, and
    /// the spoken row names the mark the menu draws beside it.
    @Test @MainActor func theBarsAreTheMenusWithTheirMarksSpoken() throws {
        let values: [Double] = [
            0, 0.04, 12.5, 41, 79.94, 79.95, 80, 94.9, 94.95, 95, 99.94, 99.95, 100,
        ]
        for used in values {
            let fields =
                #""label": "lab", "role": "pool", "kind": "folder", "state": "ok", "#
                + #""fiveHour": { "usedPercent": \#(used), "resetsAt": "2026-11-10T01:00:00Z", "source": "probe" }, "#
                + #""weekly": { "usedPercent": \#(used), "resetsAt": "2026-11-16T17:00:00Z", "source": "probe" }, "#
                + #""fable": { "usedPercent": \#(used), "resetsAt": "2026-11-16T17:00:00Z", "source": "probe" }"#
            let account = try Self.account(fields)
            let panel = try Self.panel(fields)
            let weekly = try #require(account.weekly)
            let menu = MenuBuilder.meters(
                account, weekly: weekly, used: used, showFable: true, now: Self.now)
            let ours = panel.usage.prefix(3).compactMap(\.meter)
            try #require(ours.count == 3)
            for (mine, theirs) in zip(ours, [menu.fiveHour, menu.all, menu.fable]) {
                let theirs = try #require(theirs)
                #expect(mine.kind == theirs.kind && mine.tone == theirs.tone, "\(used)")
                #expect(mine.valueText == theirs.valueText, "\(used)")
            }
            for row in panel.usage.prefix(3) {
                let meter = try #require(row.meter)
                let mark: String?
                switch meter.tone {
                case .normal: mark = nil
                case .warn: mark = "warning"
                case .crit:
                    // At 100 percent as the row shows it, rounded to a tenth, as the menu marks it.
                    guard case .solid(let fraction) = meter.kind else {
                        Issue.record("\(used): a critical bar that is not solid")
                        continue
                    }
                    mark = (fraction * 1000).rounded() >= 1000 ? "limit reached" : "near limit"
                }
                let words = row.spoken.components(separatedBy: ", ")
                #expect(words[1] == meter.valueText.replacingOccurrences(of: "%", with: " percent"))
                #expect((words.count == 4) == (mark != nil), "\(used) \(row.spoken)")
                if let mark { #expect(words[2] == mark, "\(used) \(row.spoken)") }
            }
        }
    }

    /// The Fable row shows whatever the menu's setting, its reading or its estimate.
    @Test @MainActor func fableShowsWhateverTheMenusSetting() throws {
        let estimate = try Self.panel(
            #""label": "lab", "role": "pool", "kind": "token", "state": "ok", "#
                + #""fable": { "usedPercent": null, "guaranteedLeftPercentOfCap": 75, "source": "estimate" }"#
        )
        #expect(estimate.usage[2].value == "up to 25% used (est.)")
        #expect(estimate.usage[2].spoken == "Fable, up to 25 percent used, estimated")
        guard case .estimate(let free, let possible)? = estimate.usage[2].meter?.kind else {
            Issue.record("no estimate")
            return
        }
        #expect(free == 0.75 && possible == 0.25)
    }

    /// A five-hour reset that day reads as its time alone; one on another day, and every other
    /// reset, with the day.
    @Test @MainActor func aResetReadsAsTheMenuShowsIt() throws {
        let fields = { (five: String) in
            #""label": "lab", "role": "pool", "kind": "token", "state": "ok", "#
                + #""fiveHour": { "usedPercent": 5, "resetsAt": "\#(five)", "source": "probe" }"#
        }
        let today = try Self.panel(fields("2026-11-10T01:30:00Z"))
        #expect(today.usage[0].reset == "Resets 5:30 PM")
        #expect(today.usage[0].spoken == "5 hours, 5 percent used, resets 5:30 PM")
        let tomorrow = try Self.panel(fields("2026-11-10T17:00:00Z"))
        #expect(tomorrow.usage[0].reset == "Resets Tue 9:00 AM")
        #expect(tomorrow.usage[0].spoken == "5 hours, 5 percent used, resets Tuesday 9 AM")
    }

    /// A reset that has passed with no newer reading is said in the past, with the day when it is
    /// not today.
    @Test @MainActor func aPassedResetReadsAsPast() throws {
        let fields = { (five: String, weekly: String) in
            #""label": "lab", "role": "pool", "kind": "token", "state": "ok", "#
                + #""fiveHour": { "usedPercent": 5, "resetsAt": "\#(five)", "source": "probe" }, "#
                + #""weekly": { "usedPercent": 42, "resetsAt": "\#(weekly)", "source": "probe" }"#
        }
        let panel = try Self.panel(fields("2026-11-09T20:43:00Z", "2026-11-08T20:00:00Z"))
        #expect(panel.usage[0].reset == "Reset at 12:43 PM")
        #expect(panel.usage[0].spoken == "5 hours, 5 percent used, reset at 12:43 PM")
        #expect(panel.usage[1].reset == "Reset at Sun 12:00 PM")
        #expect(
            panel.usage[1].spoken == "Weekly all models, 42 percent used, reset at Sunday 12 PM")
    }

    // MARK: Last checked

    @Test @MainActor func lastCheckedIsTheNewestReading() throws {
        let base = #""label": "lab", "role": "pool", "kind": "token", "state": "ok""#
        func window(_ at: String) -> String {
            #"{ "name": "seven_day", "usedPercent": 1, "resetsAt": null, "readAt": "\#(at)", "source": "probe" }"#
        }
        let newest = try Self.panel(
            base
                + #", "readingsAge": 99999, "windows": [ \#(window("2026-11-09T20:00:00Z")), \#(window("2026-11-09T20:30:00Z")) ]"#
        )
        #expect(newest.lastChecked.value == "12:30 PM")
        // With no window times, the status's age of the reading from when it was written.
        let aged = try Self.panel(base + #", "readingsAge": 3600"#)
        #expect(aged.lastChecked.value == "12:10 PM")
        let noTime = try Self.panel(base + #", "readingsAge": 3600"#, checked: nil)
        #expect(noTime.lastChecked.value == "Not checked yet")
        let earlier = try Self.panel(base + #", "windows": [ \#(window("2026-11-03T18:05:00Z")) ]"#)
        #expect(earlier.lastChecked.value == "Nov 3, 10:05 AM")
        #expect(try Self.panel(base).lastChecked.value == "Not checked yet")
    }

    // MARK: Sign-in

    /// Over every level and command, on every kind: the warning row names the level the status
    /// gives, with the row's own warning words; and the fix shows the status's command only
    /// while there is a level, the command is one this app accepts, and no other line of the
    /// panel shows it already.
    @Test @MainActor func theSignInRowsFollowTheStatusSignIn() throws {
        let levels: [String?] = [nil, "ok", "notice", "warning", "error", "later"]
        let commands: [String?] = [
            nil, "claude auth login", "agent-balancer login lab", "agent-balancer login other",
            "rm -rf /",
        ]
        for kind in [Kind.login, Kind.token, Kind.folder] {
            for level in levels {
                for command in commands {
                    for mode in [SignInMode.run, .showCommand] {
                        let sign =
                            level.map { level in
                                let shown = command.map { #""\#($0)""# } ?? "null"
                                return
                                    #", "signIn": { "endsAt": "2026-11-12T08:00:00Z", "latestEndsAt": null, "endsSource": "auth-json", "level": "\#(level)", "command": \#(shown) }"#
                            } ?? ""
                        let fields =
                            #""label": "lab", "role": "pool", "kind": "\#(kind)", "state": "ok", "linked": true, "signInCheck": "signed_out""#
                            + sign
                        let panel = try Self.panel(
                            fields, settings: ManageSettings(tokenSignIn: mode, folderSignIn: mode))
                        let place = "\(kind) \(level ?? "none") \(command ?? "none") \(mode)"
                        let known: [String: (SignInShown, String)] = [
                            "notice": (.notice, "Notice"), "warning": (.warning, "Warning"),
                            "error": (.error, "Error"),
                        ]
                        let expected = level.flatMap { known[$0] }
                        #expect(panel.warningLevel == expected?.0, "\(place)")
                        #expect(panel.warning.value == expected?.1 ?? "None", "\(place)")
                        let allowed = MenuBuilder.allowedSignInCommand(command, label: "lab")
                        let elsewhere = [
                            panel.signIn?.mode == .showCommand ? panel.signIn?.command : nil,
                            panel.problem?.steps.command, panel.signInNoteCommand,
                        ].contains(allowed)
                        let fix = expected != nil && allowed != nil && !elsewhere ? allowed : nil
                        #expect(panel.fixCommand == fix, "\(place)")
                        #expect(
                            panel.expires.value == (level == nil ? "Not known" : "Nov 12, 2026"))
                    }
                }
            }
        }
        // A token in the mode that shows its command keeps the one line, and the mode that runs
        // it shows the fix.
        let warning =
            #""label": "lab", "role": "pool", "kind": "token", "state": "ok", "signIn": { "endsAt": "2026-11-12T08:00:00Z", "latestEndsAt": null, "endsSource": "token-estimate", "level": "warning", "command": "agent-balancer login lab" }"#
        let shown = try Self.panel(warning, settings: ManageSettings(tokenSignIn: .showCommand))
        #expect(shown.signIn?.command == "agent-balancer login lab" && shown.fixCommand == nil)
        let run = try Self.panel(warning, settings: ManageSettings(tokenSignIn: .run))
        #expect(run.fixCommand == "agent-balancer login lab")
        #expect(run.expires.value == "Nov 12, 2026, estimated")
    }

    /// A signed-out sign-in whose end was never read: the status writes its error level and
    /// command with no end, which this app's reader keeps, and a row from a status written
    /// before `signIn` gives the error from its own code and the command the status gives such
    /// a row. Without that code or a level, none.
    @Test @MainActor func aSignedOutRowWithNoEndKnownReadsAsAnError() throws {
        let noEnd =
            #", "signIn": { "endsAt": null, "latestEndsAt": null, "endsSource": null, "level": "error", "command": "claude auth login" }"#
        let out =
            #", "state": "error", "error": { "code": "login_rejected", "text": "Signed out." }"#
        let login = try Self.panel(#""label": "me", "role": "main", "kind": "login""# + out + noEnd)
        #expect(login.warning.value == "Error" && login.warningLevel == .error)
        #expect(login.expires.value == "Not known")
        #expect(login.fixCommand == "claude auth login")
        for kind in [Kind.token, Kind.folder] {
            for mode in [SignInMode.run, .showCommand] {
                let panel = try Self.panel(
                    #""label": "lab", "role": "pool", "kind": "\#(kind)", "linked": true, "signInCheck": "signed_out""#
                        + out, settings: ManageSettings(tokenSignIn: mode, folderSignIn: mode))
                #expect(panel.warningLevel == .error, "\(kind) \(mode)")
                // The token's command line shows it already in that mode.
                let shown = kind == Kind.token && mode == .showCommand
                #expect(
                    panel.fixCommand == (shown ? nil : "agent-balancer login lab"),
                    "\(kind) \(mode)")
            }
        }
        let fine = try Self.panel(#""label": "me", "role": "main", "kind": "login", "state": "ok""#)
        #expect(fine.warningLevel == nil && fine.fixCommand == nil)
    }

    /// The end is the status's earliest documented one, or, from a status written before it,
    /// the one end the row holds; a token's is estimated from when it was made.
    @Test @MainActor func theEndIsTheEarliestDocumentedOne() throws {
        let base = #""label": "lab", "role": "pool", "state": "ok""#
        let cases: [(String, String)] = [
            (
                #", "kind": "login", "loginExpiresAt": "2026-12-12T08:00:00Z", "signIn": { "endsAt": "2026-11-12T08:00:00Z", "latestEndsAt": "2026-12-12T08:00:00Z", "endsSource": "auth-text", "level": "ok", "command": null }"#,
                "Nov 12, 2026"
            ),
            (
                #", "kind": "folder", "signIn": { "endsAt": "2026-12-12T08:00:00Z", "latestEndsAt": null, "endsSource": "auth-json", "level": "ok", "command": null }"#,
                "Dec 12, 2026"
            ),
            (
                #", "kind": "token", "signIn": { "endsAt": "2027-10-27T10:00:00Z", "latestEndsAt": null, "endsSource": "token-estimate", "level": "ok", "command": null }"#,
                "Oct 27, 2027, estimated"
            ),
            (
                #", "kind": "login", "signIn": { "endsAt": null, "latestEndsAt": null, "endsSource": null, "level": "error", "command": "claude auth login" }"#,
                "Not known"
            ),
            (#", "kind": "folder", "loginExpiresAt": "2026-12-12T08:00:00Z""#, "Dec 12, 2026"),
            (
                #", "kind": "token", "loginExpiresAt": "2027-10-27T10:00:00Z", "loginExpiresSource": "estimate""#,
                "Oct 27, 2027, estimated"
            ),
            (#", "kind": "token""#, "Not known"),
        ]
        for (fields, value) in cases {
            #expect(try Self.panel(base + fields).expires.value == value, "\(fields)")
        }
    }

    // MARK: Details

    @Test @MainActor func theNoLimitRowReadsTheFiveHourSetting() throws {
        let base = #""label": "lab", "role": "pool", "kind": "token", "state": "ok""#
        let cases: [(String, String)] = [
            ("", "Off"), (#", "noLimit": []"#, "Off"), (#", "noLimit": ["five_hour"]"#, "On"),
            (#", "noLimit": ["seven_day"]"#, "Off"), (#", "noLimit": "five_hour""#, "Off"),
        ]
        for (fields, value) in cases {
            #expect(try Self.panel(base + fields).noLimit.value == value, "\(fields)")
        }
    }

    /// The window's model builds the details from the status it read, dated by when that status
    /// was written.
    @Test @MainActor func theWindowBuildsTheDetailsFromTheStatusItRead() throws {
        let json = """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
              "accounts": [ { \(Self.token) } ] }
            """
        let fake = try ManageViewModelTests.Fake(statusJson: json)
        let vm = ManageViewModelTests.model(fake)
        vm.selection = "lab"
        let panel = try #require(vm.panel)
        Self.expectUsage(panel, "window")
        #expect(panel.lastChecked.value == "1:06 PM")
        #expect(panel.account.kind.value == "Token, a sign-in token that lasts a year")
        #expect(fake.calls().isEmpty)
    }
}
