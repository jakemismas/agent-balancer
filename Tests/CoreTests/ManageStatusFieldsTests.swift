import Foundation
import Testing

@testable import Core

/// The fields of `status --json` the details show besides the first groups: a window's limit,
/// the sessions in use, the main account's reserve, every warning, the later documented end and
/// a login account's end. Each reads in words, never blank, and nothing secret reaches a row.
/// An ended or signed-out account never reads "Warning level, None", and a sign-in record with
/// no end is kept.
extension ManageDetailTests {
    /// A token-shaped string, made at run time so no source holds one.
    static let canary = "sk-" + "ant-" + "oat01-" + String(repeating: "a1B2c3D4", count: 6)

    static let allWarnings = """
        "warnings": [
          { "code": "possible_duplicate", "text": "Same reset times as pool-a. If this is the same account, remove one." },
          { "code": "stale", "text": "Last read 2 h ago." },
          { "code": "fable_limited", "text": "Fable limited until Thu 9:00 AM." },
          { "code": "key_in_settings", "text": "Settings carry an API key or key helper. Every account is skipped." },
          { "code": "login_expiring", "text": "Login expires Nov 12." },
          { "code": "launch_file_missing", "text": "1 live session names a launch file that is gone." },
          { "code": "launch_file_unchecked", "text": "1 live session names a launch file that cannot be checked. Run `agent-balancer doctor` in Terminal." }
        ]
        """

    /// The main login account with every field the status can give it.
    static let everyField = #"""
        "label": "me", "email": "me@example.com", "role": "main", "kind": "login",
        "state": "limited", "planTier": "max_20x", "endsAt": "2026-12-31",
        "limited": { "window": "weekly", "since": "2026-11-09T18:00:00Z", "until": "2026-11-16T17:00:00Z" },
        "inUse": { "count": 2, "sessions": [ { "id": "1a2b3c4d", "name": "build-worker-1" },
          { "id": "5e6f7a8b", "name": "review" } ] },
        "reserve": { "linePercent": 63.3, "marginPercent": 5, "launchAllowed": true, "daysLeft": 4.0 },
        "signIn": { "endsAt": "2026-11-12T08:00:00Z", "latestEndsAt": "2026-12-12T08:00:00Z",
          "endsSource": "auth-text", "level": "warning", "command": "claude auth login" },
        """# + allWarnings + ", " + readings

    @Test @MainActor func aLimitWhoseTimeHasPassedReadsAsLastRead() throws {
        for (window, words) in [
            ("weekly", "Weekly, reset Mon 12:43 PM, not read since"),
            ("fiveHour", "5 hours, reset 12:43 PM, not read since"),
        ] {
            let panel = try Self.panel(
                #""label": "lab", "role": "main", "kind": "folder", "state": "limited", "#
                    + #""limited": { "window": "\#(window)", "until": "2026-11-09T20:43:00Z" }"#)
            #expect(panel.limited.value == words, "\(window)")
        }
    }

    /// A row that shows a red problem never reads "None" for its warning level.
    @Test @MainActor func aRowWithAProblemAndNoSignInLevelReadsItsStateInRed() throws {
        let wrong = try Self.panel(
            #""label": "lab", "role": "pool", "kind": "folder", "state": "error", "#
                + #""signInCheck": "other_account", "#
                + #""error": { "code": "wrong_account", "text": "Folder is logged in as another account." }"#
        )
        #expect(wrong.problem != nil)
        #expect(wrong.warning.value == "Signed in as another account")
        #expect(wrong.warningLevel == .error)
        // No problem and no level: still "None".
        let fine = try Self.panel(
            #""label": "lab", "role": "pool", "kind": "token", "state": "ok", "#
                + #""weekly": { "usedPercent": 1, "resetsAt": "2026-11-16T17:00:00Z", "source": "probe" }"#
        )
        #expect(fine.problem == nil && fine.warning.value == "None" && fine.warningLevel == nil)
    }

    @Test @MainActor func everyFieldTheStatusGivesShowsInWords() throws {
        let panel = try Self.panel(Self.everyField)
        #expect(
            panel.reserve?.spoken
                == "Reserve, Weekly use under the line: line 63.3%, margin 5 points, 4 days to the weekly reset"
        )
        #expect(panel.limited.spoken == "Limited, Weekly, until Nov 16")
        #expect(
            panel.inUse.spoken == "In use, 2 sessions: build-worker-1 (1a2b3c4d), review (5e6f7a8b)"
        )
        #expect(panel.expires.spoken == "Expires, Nov 12, 2026")
        #expect(panel.latestEnd.spoken == "Latest end, Dec 12, 2026")
        #expect(panel.endsText.spoken == "Ends, On Dec 31, 2026")
        #expect(panel.ends == .on("2026-12-31"))
        #expect(
            panel.warnings.map(\.spoken) == [
                "Possible duplicate, Same reset times as pool-a. If this is the same account, remove one.",
                "Stale, Last read 2 h ago.", "Fable limited, Fable limited until Thu 9:00 AM.",
                "Key in settings, Settings carry an API key or key helper. Every account is skipped.",
                "Login expiring, Login expires Nov 12.",
                "Launch file missing, 1 live session names a launch file that is gone.",
                "Launch file unchecked, 1 live session names a launch file that cannot be checked. Run agent-balancer doctor in Terminal.",
            ])
        // The main account offers no Add main role; its role reads as main.
        #expect(panel.addMainRole == nil && panel.account.role.value == "Main")
    }

    /// A pool account has no reserve row, a login account's end reads in words, and every kind
    /// shows the same rows for the same fields.
    @Test @MainActor func eachKindShowsTheFieldsItHas() throws {
        for kind in [Kind.login, Kind.token, Kind.folder] {
            for role in [Role.main, Role.pool] {
                let fields =
                    #""label": "lab", "role": "\#(role)", "kind": "\#(kind)", "state": "ok", "endingSoon": true, "inUse": { "count": 0, "sessions": [] }"#
                let panel = try Self.panel(fields)
                let place = "\(kind) \(role)"
                #expect((panel.reserve != nil) == (role == Role.main), "\(place)")
                // The main account's reserve the status left out reads as not known.
                if role == Role.main { #expect(panel.reserve?.value == "Not known", "\(place)") }
                #expect((panel.addMainRole != nil) == (role == Role.pool), "\(place)")
                #expect(panel.endsText.spoken == "Ends, Soon, date unknown", "\(place)")
                #expect(panel.inUse.spoken == "In use, None", "\(place)")
                #expect(panel.limited.spoken == "Limited, No", "\(place)")
                #expect(panel.latestEnd.spoken == "Latest end, Not known", "\(place)")
                #expect(panel.warnings.map(\.spoken) == ["Warnings, None"], "\(place)")
            }
        }
    }

    // MARK: Every variant of each new field

    static let inUses: [(String, String)] = [
        ("", "Not known"),
        (#", "inUse": { "count": null, "sessions": [], "unknown": true }"#, "Not known"),
        (#", "inUse": { "count": 4, "sessions": [], "unknown": true }"#, "Not known"),
        (#", "inUse": { "count": 0, "sessions": [] }"#, "None"),
        (
            #", "inUse": { "count": 1, "sessions": [ { "id": "1a2b3c4d", "name": "mine" } ] }"#,
            "1 session: mine (1a2b3c4d)"
        ),
        (
            #", "inUse": { "count": 3, "sessions": [ { "id": "1a2b3c4d" } ] }"#,
            "3 sessions: 1a2b3c4d"
        ),
        (#", "inUse": { "count": 2 }"#, "2 sessions"),
        (#", "inUse": { "count": 2, "sessions": 7 }"#, "2 sessions"),
        (
            #", "inUse": { "count": 1, "sessions": [ { "id": "1a2b3c4d", "name": "" } ] }"#,
            "1 session: 1a2b3c4d"
        ),
    ]

    /// Over every variant of the sessions in use: the sheet that asks about sharing names the
    /// sessions the In use row names, one by one, and asks for them to be closed; for none it asks
    /// nothing, and where the tool could not count them it says so.
    @Test func theSharingSheetNamesTheSessionsOfTheInUseRow() throws {
        let uncounted =
            "The last check could not count the sessions on lab. Close any that run there first, because the tool changes nothing while one runs."
        for (use, words) in Self.inUses {
            let account = try Self.account(
                #""label": "lab", "role": "pool", "kind": "folder", "state": "ok""# + use)
            for on in [true, false] {
                let sheet = ManageBuilder.sharingSheet(
                    SharingDraft(label: "lab", on: on), accounts: [account])
                switch words {
                case "Not known":
                    #expect(sheet.listTitle == uncounted && sheet.list.isEmpty, "\(use)")
                case "None": #expect(sheet.listTitle == nil && sheet.list.isEmpty, "\(use)")
                default:
                    let count = try #require(words.split(separator: " ").first)
                    let which = count == "1" ? "this session" : "these \(count) sessions"
                    #expect(
                        sheet.listTitle?.hasPrefix("Close \(which) first, ") == true, "\(use)")
                    let lead = words.prefix { $0 != ":" }
                    let list = sheet.list.joined(separator: ", ")
                    #expect(words == lead + (list.isEmpty ? "" : ": " + list), "\(use)")
                }
            }
        }
        // An account the status no longer lists has no count either.
        let gone = ManageBuilder.sharingSheet(SharingDraft(label: "lab", on: true), accounts: [])
        #expect(gone.listTitle == uncounted && gone.list.isEmpty)
    }

    static let limits: [(String, String)] = [
        ("", "No"),
        (#", "state": "limited""#, "Yes, until not known"),
        (
            #", "state": "limited", "limited": { "window": "weekly", "until": "2026-11-16T17:00:00Z" }"#,
            "Weekly, until Nov 16"
        ),
        (
            #", "state": "limited", "limited": { "window": "fiveHour", "until": "2026-11-10T01:00:00Z" }"#,
            "5 hours, until 5:00 PM"
        ),
        (
            #", "state": "limited", "limited": { "window": "fiveHour", "until": "2026-11-11T01:00:00Z" }"#,
            "5 hours, until Tue 5:00 PM"
        ),
        (#", "state": "limited", "limited": { "window": "weekly" }"#, "Weekly, until not known"),
        (
            #", "state": "limited", "limited": { "until": "2026-11-16T17:00:00Z" }"#,
            "Yes, until Nov 16"
        ),
        (
            #", "state": "limited", "limited": { "window": "monthly", "until": "2026-11-16T17:00:00Z" }"#,
            "Monthly, until Nov 16"
        ),
    ]

    /// A row in error hides the `limited` object, so its Limited row judges the row's own use.
    @Test @MainActor func anErrorRowWhoseOwnUseIsAtTheLimitStillSaysLimited() throws {
        let error =
            #""label": "lab", "role": "pool", "kind": "folder", "state": "error", "error": { "code": "check_failed", "text": "Check failed." }"#
        func limited(_ more: String, base: String? = nil) throws -> String {
            try Self.panel((base ?? error) + more).limited.value
        }
        let ahead = "2026-11-16T17:00:00Z"
        let passed = "2026-11-01T17:00:00Z"
        #expect(
            try limited(#", "weekly": { "usedPercent": 97, "resetsAt": "\#(ahead)" }"#)
                == "Weekly, until Nov 16")
        #expect(
            try limited(#", "fiveHour": { "usedPercent": 97, "resetsAt": "2026-11-10T01:00:00Z" }"#)
                == "5 hours, until 5:00 PM")
        // Below the limit, past its reset or with no reset to count, nothing holds it.
        #expect(
            try limited(#", "weekly": { "usedPercent": 40, "resetsAt": "\#(ahead)" }"#) == "No")
        #expect(
            try limited(#", "weekly": { "usedPercent": 97, "resetsAt": "\#(passed)" }"#) == "No")
        #expect(try limited(#", "weekly": { "usedPercent": 97 }"#) == "No")
        // An ended account has no limit to show.
        #expect(
            try limited(
                #", "weekly": { "usedPercent": 97, "resetsAt": "\#(ahead)" }"#,
                base: #""label": "lab", "role": "pool", "kind": "folder", "state": "ended""#)
                == "No")
    }

    /// `launchAllowed` is the weekly line's answer alone, and a pick refuses a main account for other
    /// reasons too, so the words speak of the line and never promise a launch.
    @Test @MainActor func theReserveRowSpeaksOfTheLineAndNeverPromisesALaunch() throws {
        let use =
            #""weekly": { "usedPercent": 30, "resetsAt": "2026-11-16T17:00:00Z", "source": "probe" }, "#
        let five =
            #""fiveHour": { "usedPercent": 91, "resetsAt": "2026-11-10T01:00:00Z", "source": "probe" }, "#
        let reserve =
            #""reserve": { "linePercent": 50, "marginPercent": 5, "launchAllowed": true, "daysLeft": 4 }"#
        for state in [#""state": "ok""#, #""state": "limited""#, #""state": "error""#] {
            for fiveHour in ["", five] {
                let panel = try Self.panel(
                    #""label": "lab", "role": "main", "kind": "login", "# + state + ", " + use
                        + fiveHour + reserve)
                let value = try #require(panel.reserve?.value)
                #expect(!value.contains("Launches allowed"), "\(state) \(value)")
                #expect(value.hasPrefix("Weekly use under the line"), "\(state) \(value)")
            }
        }
        let held = try Self.panel(
            #""label": "lab", "role": "main", "kind": "login", "state": "ok", "reserve": { "launchAllowed": false }"#
        )
        #expect(held.reserve?.value == "Weekly use not under the line by the margin, held for you")
    }

    static let reserves: [(String, String)] = [
        ("", "Not known"),
        (
            #", "reserve": { "linePercent": 90, "marginPercent": 1, "launchAllowed": false, "daysLeft": 1 }"#,
            "Weekly use not under the line by the margin, held for you: line 90%, margin 1 point, 1 day to the weekly reset"
        ),
        (
            #", "reserve": { "linePercent": 56.7, "marginPercent": 5, "launchAllowed": true, "daysLeft": 4.5 }"#,
            "Weekly use under the line: line 56.7%, margin 5 points, 4.5 days to the weekly reset"
        ),
        (
            #", "reserve": { "launchAllowed": false }"#,
            "Weekly use not under the line by the margin, held for you"
        ),
        (
            #", "reserve": { "linePercent": 50, "daysLeft": -0.2 }"#,
            "Line 50%, 0 days to the weekly reset"
        ),
        (#", "reserve": {}"#, "Not known"),
        (#", "reserve": "full""#, "Not known"),
        (#", "reserve": { "linePercent": "a lot", "launchAllowed": "yes" }"#, "Not known"),
    ]

    static let warningSets: [(String, [String])] = [
        ("", ["Warnings, None"]),
        (#", "warnings": []"#, ["Warnings, None"]),
        (
            #", "warnings": [ { "code": "stale", "text": "Last read `2 h` ago." } ]"#,
            ["Stale, Last read 2 h ago."]
        ),
        (#", "warnings": [ { "code": "stale", "text": "" } ]"#, ["Stale, Not known"]),
        (#", "warnings": [ { "code": "", "text": "Odd." } ]"#, ["Warning, Odd."]),
        (
            #", "warnings": [ { "code": "new_thing", "text": "A\u0007B" }, { "code": "stale", "text": "Old." } ]"#,
            ["New thing, A\\u{7}B", "Stale, Old."]
        ),
    ]

    /// The new rows of one panel, each of which must read in words.
    @MainActor static func newRows(_ panel: ManagePanel) -> [DetailRow] {
        var rows = [panel.inUse, panel.limited, panel.latestEnd, panel.endsText, panel.warning]
        rows += panel.warnings + (panel.reserve.map { [$0] } ?? [])
        return rows
    }

    @MainActor static func expectWords(_ panel: ManagePanel, _ place: String) {
        for row in newRows(panel) {
            #expect(!row.name.isEmpty && !row.value.isEmpty, "\(place): \(row)")
            #expect(row.spoken == row.name + ", " + row.value, "\(place)")
        }
    }

    /// Each variant of each field alone, on every kind as the main and as a pool account, reads
    /// its own words; then every mix of the four fields' variants on one account reads each
    /// field's words unchanged by the others, and no row of any mix is blank.
    @Test @MainActor func theNewRowsReadEachVariantInWordsNeverBlank() throws {
        var checked = 0
        for kind in [Kind.login, Kind.token, Kind.folder] {
            for role in [Role.main, Role.pool] {
                let base = #""label": "lab", "role": "\#(role)", "kind": "\#(kind)""#
                let ok = #", "state": "ok""#
                for (use, words) in Self.inUses {
                    let panel = try Self.panel(base + ok + use)
                    #expect(panel.inUse.value == words, "\(kind) \(role) \(use)")
                    Self.expectWords(panel, "\(kind) \(role) \(use)")
                    checked += 1
                }
                for (limit, words) in Self.limits {
                    let panel = try Self.panel(base + (limit.contains("state") ? "" : ok) + limit)
                    #expect(panel.limited.value == words, "\(kind) \(role) \(limit)")
                    Self.expectWords(panel, "\(kind) \(role) \(limit)")
                    checked += 1
                }
                for (reserve, words) in Self.reserves {
                    let panel = try Self.panel(base + ok + reserve)
                    let expected = role == Role.main ? words : nil
                    #expect(panel.reserve?.value == expected, "\(kind) \(role) \(reserve)")
                    Self.expectWords(panel, "\(kind) \(role) \(reserve)")
                    checked += 1
                }
                for (warning, rows) in Self.warningSets {
                    let panel = try Self.panel(base + ok + warning)
                    #expect(panel.warnings.map(\.spoken) == rows, "\(kind) \(role) \(warning)")
                    Self.expectWords(panel, "\(kind) \(role) \(warning)")
                    checked += 1
                }
            }
        }
        let alone = Self.inUses.count + Self.limits.count + Self.reserves.count
        #expect(checked == 6 * (alone + Self.warningSets.count))
        var mixes = 0
        for (use, useWords) in Self.inUses {
            for (limit, limitWords) in Self.limits {
                for (reserve, reserveWords) in Self.reserves {
                    for (warning, warningRows) in Self.warningSets {
                        let state = limit.contains("state") ? "" : #", "state": "ok""#
                        let fields =
                            #""label": "lab", "role": "main", "kind": "folder""# + state + use
                            + limit + reserve + warning
                        let panel = try Self.panel(fields)
                        let place = "\(use)\(limit)\(reserve)\(warning)"
                        #expect(panel.inUse.value == useWords, "\(place)")
                        #expect(panel.limited.value == limitWords, "\(place)")
                        #expect(panel.reserve?.value == reserveWords, "\(place)")
                        #expect(panel.warnings.map(\.spoken) == warningRows, "\(place)")
                        Self.expectWords(panel, place)
                        mixes += 1
                    }
                }
            }
        }
        #expect(
            mixes
                == Self.inUses.count * Self.limits.count * Self.reserves.count
                * Self.warningSets.count)
    }

    /// The later end: a day when Claude Code documents a range, "Not documented" for one end
    /// alone, a token's estimate included, and "Not known" with no end at all.
    @Test @MainActor func theLatestEndIsTheRangesLaterDay() throws {
        let base = #""label": "lab", "role": "pool", "state": "ok""#
        let cases: [(String, String)] = [
            (
                #", "kind": "login", "signIn": { "endsAt": "2026-11-12T08:00:00Z", "latestEndsAt": "2026-12-12T08:00:00Z", "endsSource": "auth-text", "level": "ok", "command": null }"#,
                "Dec 12, 2026"
            ),
            (
                #", "kind": "folder", "signIn": { "endsAt": "2026-12-12T08:00:00Z", "latestEndsAt": null, "endsSource": "auth-json", "level": "ok", "command": null }"#,
                "Not documented"
            ),
            (
                #", "kind": "token", "signIn": { "endsAt": "2027-10-27T10:00:00Z", "latestEndsAt": null, "endsSource": "token-estimate", "level": "ok", "command": null }"#,
                "Not documented"
            ),
            (
                #", "kind": "login", "signIn": { "endsAt": null, "latestEndsAt": null, "endsSource": null, "level": "error", "command": "claude auth login" }"#,
                "Not known"
            ),
            (#", "kind": "folder", "loginExpiresAt": "2026-12-12T08:00:00Z""#, "Not known"),
        ]
        for (fields, value) in cases {
            #expect(try Self.panel(base + fields).latestEnd.value == value, "\(fields)")
        }
    }

    /// A login account's end reads as the end choices name it; the window changes it for none.
    @Test @MainActor func aLoginAccountsEndReadsInWords() throws {
        let base = #""label": "me", "role": "main", "kind": "login", "state": "ok""#
        let cases: [(String, String)] = [
            ("", "Never"), (#", "endingSoon": true"#, "Soon, date unknown"),
            (#", "endsAt": "2026-12-31""#, "On Dec 31, 2026"),
            (#", "endsAt": "2026-12-31", "endingSoon": true"#, "On Dec 31, 2026"),
            (#", "endsAt": "someday""#, "On someday"),
        ]
        for (fields, value) in cases {
            let panel = try Self.panel(base + fields)
            #expect(panel.endsText.value == value, "\(fields)")
            #expect(!panel.canChangeEnds, "\(fields)")
        }
    }

    // MARK: Nothing secret

    /// A token-shaped string in a warning's words, a session's name or a window's name never
    /// reaches a row: the token pass cuts it.
    @Test @MainActor func noRowCarriesATokenShapedString() throws {
        let fields =
            #""label": "lab", "role": "main", "kind": "token", "state": "ok", "#
            + #""warnings": [ { "code": "stale", "text": "Read with \#(Self.canary) once." } ], "#
            + #""inUse": { "count": 1, "sessions": [ { "id": "1a2b3c4d", "name": "\#(Self.canary)" } ] }"#
        let panel = try Self.panel(fields)
        var rows = panel.account.all + panel.warnings + [panel.inUse, panel.limited]
        rows += [panel.lastChecked, panel.expires, panel.latestEnd, panel.warning]
        rows += [panel.noLimit, panel.endsText] + (panel.reserve.map { [$0] } ?? [])
        let words = rows.map(\.spoken) + panel.usage.map(\.spoken)
        for text in words { #expect(!text.contains("sk-" + "ant-"), "\(text.count)") }
        #expect(panel.warnings.first?.value == "Read with [redacted] once.")
        #expect(panel.inUse.value == "1 session: [redacted] (1a2b3c4d)")
        // Nor the sheet that names the same sessions.
        let sheet = ManageBuilder.sharingSheet(
            SharingDraft(label: "lab", on: true), accounts: [try Self.account(fields)])
        #expect(sheet.list == ["[redacted] (1a2b3c4d)"])
    }

    // MARK: The display-safe pass on other window names

    /// A window name the status can carry, rewritten or not, reads through the display-safe
    /// pass: a control or format character shows as its escape, never raw, and a long name is
    /// cut at 48 characters.
    @Test @MainActor func everyOtherWindowNameGoesThroughTheDisplaySafePass() throws {
        let names: [(String, String)] = [
            ("seven_day_\u{1B}[31mred", "Weekly \\u{1b}[31mred"),
            ("seven_day_\u{202E}esrever", "Weekly \\u{202e}esrever"),
            ("monthly\u{0007}bell", "Monthly\\u{7}bell"),
            (String(repeating: "x", count: 60), "X" + String(repeating: "x", count: 47) + "..."),
        ]
        for (raw, shown) in names {
            let name = ManageBuilder.windowName(raw)
            #expect(name == shown, "\(raw.debugDescription): \(name.debugDescription)")
            for scalar in name.unicodeScalars {
                let category = scalar.properties.generalCategory
                #expect(category != .control && category != .format, "\(raw.debugDescription)")
            }
        }
        // Through a status file, as the panel reads it.
        let window =
            #"{ "name": "seven_day_\u001b[31mred", "usedPercent": 5, "resetsAt": null, "readAt": "2026-11-09T20:00:00Z", "source": "probe" }"#
        let panel = try Self.panel(
            #""label": "lab", "role": "pool", "kind": "token", "state": "ok", "windows": [ \#(window) ]"#
        )
        #expect(panel.usage.last?.name == "Weekly \\u{1b}[31mred")
        #expect(panel.usage.last?.spoken.hasPrefix("Weekly \\u{1b}[31mred, 5 percent used") == true)
    }

    // MARK: The warning level's words

    /// The warning level takes its words from the row's `login_expiring` warning alone, wherever
    /// it stands in the list, and from no other warning.
    @Test @MainActor func theWarningLevelsWordsComeOnlyFromLoginExpiring() throws {
        let sign =
            #", "signIn": { "endsAt": "2026-11-12T08:00:00Z", "latestEndsAt": null, "endsSource": "auth-json", "level": "warning", "command": "claude auth login" }"#
        let expiring = #"{ "code": "login_expiring", "text": "Login expires Nov 12." }"#
        let stale = #"{ "code": "stale", "text": "Last read 2 h ago." }"#
        let fable = #"{ "code": "fable_limited", "text": "Fable limited until Thu 9:00 AM." }"#
        let cases: [([String], String)] = [
            ([], "Warning"), ([stale], "Warning"), ([stale, fable], "Warning"),
            ([expiring], "Warning: Login expires Nov 12."),
            ([stale, expiring], "Warning: Login expires Nov 12."),
            ([expiring, stale, fable], "Warning: Login expires Nov 12."),
        ]
        for (warnings, value) in cases {
            let fields =
                #""label": "me", "role": "main", "kind": "login", "state": "ok""# + sign
                + #", "warnings": [ \#(warnings.joined(separator: ", ")) ]"#
            let panel = try Self.panel(fields)
            #expect(panel.warning.value == value, "\(warnings)")
            // Every warning still shows in words in its own row.
            #expect(panel.warnings.count == max(1, warnings.count), "\(warnings)")
        }
    }

    // MARK: An ended or signed-out account

    /// Over every kind, an ended or signed-out state and every sign-in record the writer gives:
    /// the warning level never reads "None". A sign-in with a level reads that level, and the
    /// fix offers its command; an ended account whose sign-in has none reads as ended, with no
    /// fix, since signing in again does not bring a plan back.
    @Test @MainActor func anEndedOrSignedOutAccountNeverReadsNone() throws {
        let states: [(String, String)] = [
            (
                "ended",
                #""state": "ended", "error": { "code": "account_ended", "text": "Account ended." }"#
            ),
            (
                "rejected",
                #""state": "error", "error": { "code": "login_rejected", "text": "Signed out." }"#
            ),
            (
                "no token",
                #""state": "error", "error": { "code": "token_missing", "text": "No token." }"#
            ),
        ]
        let signIns: [(String, String, String?)] = [
            ("none", "", nil),
            (
                "rejected, no end",
                #", "signIn": { "endsAt": null, "latestEndsAt": null, "endsSource": null, "level": "error", "command": "COMMAND" }"#,
                "Error"
            ),
            (
                "ok",
                #", "signIn": { "endsAt": "2027-01-12T08:00:00Z", "latestEndsAt": null, "endsSource": "auth-json", "level": "ok", "command": null }"#,
                nil
            ),
            // A rewritten file can name a command beside level ok; an end still offers no fix.
            (
                "ok with a command",
                #", "signIn": { "endsAt": "2027-01-12T08:00:00Z", "latestEndsAt": null, "endsSource": "auth-json", "level": "ok", "command": "COMMAND" }"#,
                nil
            ),
            (
                "notice",
                #", "signIn": { "endsAt": "2026-11-20T08:00:00Z", "latestEndsAt": null, "endsSource": "auth-json", "level": "notice", "command": "COMMAND" }"#,
                "Notice"
            ),
            (
                "error with an end",
                #", "signIn": { "endsAt": "2026-11-01T08:00:00Z", "latestEndsAt": null, "endsSource": "auth-json", "level": "error", "command": "COMMAND" }"#,
                "Error"
            ),
        ]
        for kind in [Kind.login, Kind.token, Kind.folder] {
            let command = kind == Kind.login ? "claude auth login" : "agent-balancer login lab"
            for (state, stateFields) in states {
                for (name, sign, level) in signIns {
                    for mode in [SignInMode.run, .showCommand] {
                        let fields =
                            #""label": "lab", "role": "pool", "kind": "\#(kind)", "linked": true, "#
                            + stateFields
                            + sign.replacingOccurrences(of: "COMMAND", with: command)
                        let panel = try Self.panel(
                            fields, settings: ManageSettings(tokenSignIn: mode, folderSignIn: mode))
                        let place = "\(kind) \(state) \(name) \(mode)"
                        #expect(panel.warning.value != "None", "\(place)")
                        #expect(panel.warningLevel != nil, "\(place)")
                        let signedOut = state != "ended"
                        let words = level ?? (signedOut ? "Error" : "Account ended")
                        #expect(panel.warning.value == words, "\(place)")
                        if level == nil && !signedOut {
                            #expect(panel.fixCommand == nil, "\(place): no fix for an end")
                        } else {
                            let shown = [
                                panel.signIn?.mode == .showCommand ? panel.signIn?.command : nil,
                                panel.problem?.steps.command, panel.signInNoteCommand,
                            ].contains(command)
                            #expect(panel.fixCommand == (shown ? nil : command), "\(place)")
                        }
                    }
                }
            }
        }
    }

    /// The case the review found: an ended account whose sign-in the tool found rejected, its
    /// `signIn` an error with no end, as the status writer gives it.
    @Test @MainActor func anEndedAccountWithARejectedSignInReadsAsAnErrorWithItsFix() throws {
        let panel = try Self.panel(
            #""label": "lab", "role": "pool", "kind": "token", "state": "ended", "#
                + #""error": { "code": "account_ended", "text": "Account ended." }, "#
                + #""signIn": { "endsAt": null, "latestEndsAt": null, "endsSource": null, "level": "error", "command": "agent-balancer login lab" }"#,
            settings: ManageSettings(tokenSignIn: .run))
        #expect(panel.warning.spoken == "Warning level, Error" && panel.warningLevel == .error)
        #expect(panel.fixCommand == "agent-balancer login lab")
        #expect(panel.expires.value == "Not known" && panel.latestEnd.value == "Not known")
    }

    // MARK: The status reader

    /// A sign-in rejected or signed out before its end was read keeps its record: its level
    /// and command, with no end and no source, as the contract writes it. A malformed field
    /// added later reads as missing, and the rest of the row loads.
    @Test func aSignInWithNoEndIsKeptAndLaterFieldsReadLeniently() throws {
        let account = try Self.account(
            #""label": "lab", "role": "pool", "kind": "token", "state": "error", "#
                + #""signIn": { "endsAt": null, "latestEndsAt": null, "endsSource": null, "level": "error", "command": "agent-balancer login lab", "notifiedEndsAt": null }, "#
                + #""reserve": [1, 2], "inUse": { "count": 1, "sessions": "many", "unknown": "no" }"#
        )
        let sign = try #require(account.signIn)
        #expect(sign.endsAt == nil && sign.latestEndsAt == nil && sign.endsSource == nil)
        #expect(sign.level == "error" && sign.command == "agent-balancer login lab")
        #expect(sign.noticeKey == nil)
        #expect(account.reserve == nil)
        #expect(account.inUse?.count == 1 && account.inUse?.sessions == nil)
        #expect(account.inUse?.unknown == false)
        // Without the keys at all.
        let bare = try Self.account(
            #""label": "lab", "role": "pool", "state": "ok", "signIn": { "level": "error" }"#)
        #expect(bare.signIn?.level == "error" && bare.signIn?.endsAt == nil)
    }

    /// No notice for a sign-in with no end: it has no key, whatever the record says was noticed
    /// last; a dated one still gets its notice.
    @Test func aSignInWithNoEndGetsNoNotice() throws {
        func status(_ signIn: String) throws -> StatusSnapshot {
            let text =
                #"{ "schemaVersion": 1, "accounts": [ { "label": "lab", "role": "pool", "kind": "token", "state": "error", "signIn": \#(signIn) } ] }"#
            guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(text.utf8)) else {
                throw Unread(text: text)
            }
            return snapshot
        }
        for noticed in ["null", #""2026-11-01T00:00:00Z""#] {
            let none = try status(
                #"{ "endsAt": null, "latestEndsAt": null, "endsSource": null, "level": "error", "command": "agent-balancer login lab", "notifiedEndsAt": \#(noticed) }"#
            )
            #expect(SignInNotices.due(none, posted: []).isEmpty, "\(noticed)")
        }
        let dated = try status(
            #"{ "endsAt": "2026-11-01T00:00:00Z", "latestEndsAt": null, "endsSource": "auth-json", "level": "error", "command": "agent-balancer login lab", "notifiedEndsAt": null }"#
        )
        let due = SignInNotices.due(dated, posted: [])
        #expect(due.count == 1 && due.first?.title == "lab sign-in has ended")
        #expect(due.first?.endsAt == ISO8601DateFormatter().date(from: "2026-11-01T00:00:00Z"))
    }
}
