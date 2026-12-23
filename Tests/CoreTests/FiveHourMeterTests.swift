import Foundation
import Testing

@testable import Core

/// The five-hour meter, the hidden-by-default Fable meter and the new status fields, as the menu
/// builds them.
@Suite(.localZone("America/Los_Angeles")) struct FiveHourMeterTests {
    static let now = ISO8601DateFormatter().date(from: "2026-11-09T21:13:00Z")!

    enum Five: CaseIterable {
        case absent, noPercent
        case used(Double)

        static var allCases: [Five] {
            [.absent, .noPercent] + [0, 12.5, 79.9, 80, 94.9, 95, 99.9, 100].map { .used($0) }
        }

        var json: String {
            switch self {
            case .absent: ""
            case .noPercent:
                #""fiveHour": { "usedPercent": null, "resetsAt": null, "source": "none" },"#
            case .used(let u):
                """
                "fiveHour": { "usedPercent": \(u), "resetsAt": "2026-11-10T02:00:00Z", "source": "probe" },
                """
            }
        }

        var percent: Double? {
            if case .used(let u) = self { return u }
            return nil
        }
    }

    enum FableReading: CaseIterable {
        case absent, null, read, estimate

        var json: String {
            switch self {
            case .absent: ""
            case .null: #""fable": null,"#
            case .read:
                #""fable": { "usedPercent": 12.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" },"#
            case .estimate:
                #""fable": { "usedPercent": null, "guaranteedLeftPercentOfCap": 22.0, "possibleLeftPercentOfCap": 78.0, "source": "estimate" },"#
            }
        }

        var shows: Bool { self == .read || self == .estimate }
    }

    enum Setting: CaseIterable {
        case absent, off, on, wrongType

        var json: String {
            switch self {
            case .absent: ""
            case .off: #""settings": { "showFable": false },"#
            case .on: #""settings": { "showFable": true },"#
            case .wrongType: #""settings": { "showFable": "yes" },"#
            }
        }

        var shown: Bool { self == .on }
    }

    static let noLimits: [[String]?] = [nil, [], ["five_hour"], ["other"], ["other", "five_hour"]]

    enum Kind: CaseIterable { case ok, limited, stale, error }

    static func account(
        _ kind: Kind, five: Five, fable: FableReading, noLimit: [String]?
    ) -> String {
        let limit =
            noLimit.map { #""noLimit": [\#($0.map { "\"\($0)\"" }.joined(separator: ", "))],"# }
            ?? ""
        let state: String
        switch kind {
        case .ok, .stale: state = "ok"
        case .limited: state = "limited"
        case .error: state = "error"
        }
        let extra: String
        switch kind {
        case .limited:
            extra = #""limited": { "window": "weekly", "until": "2026-11-11T00:00:00Z" },"#
        case .error: extra = #""error": { "code": "login_rejected", "text": "Login rejected." },"#
        default: extra = ""
        }
        let age = kind == .stale ? 20000 : 60
        return """
            { "label": "lab", "email": "lab@example.com", "role": "pool", "state": "\(state)",
              \(extra) \(limit) \(five.json) \(fable.json)
              "weekly": { "usedPercent": 41.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" },
              "readingsAge": \(age), "inUse": { "count": 0, "sessions": [] } }
            """
    }

    static func status(_ accounts: [String], setting: Setting = .absent) -> String {
        """
        { "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
          \(setting.json)
          "next": { "all": { "label": null, "reason": "No account has room." },
                    "fable": { "label": null, "reason": "No account has room." } },
          "accounts": [ \(accounts.joined(separator: ",")) ] }
        """
    }

    static func rows(_ text: String) -> [RowModel] {
        let screen = MenuBuilder.screen(
            MenuInputs(
                configExists: true, cliFound: true, cliTried: [],
                status: StatusSnapshot.parse(Data(text.utf8)), now: now, backgroundMinutes: 60))
        guard case .accounts(let a) = screen else { return [] }
        return a.rows
    }

    static func tone(_ used: Double) -> MeterTone {
        used >= 95 ? .crit : used >= 80 ? .warn : .normal
    }

    /// Every combination: the meters shown, in order, each with its tone, value and spoken text.
    @Test func everyCombinationShowsTheRightMetersInTheRightOrder() throws {
        var checked = 0
        for setting in Setting.allCases {
            for kind in Kind.allCases {
                for five in Five.allCases {
                    for fable in FableReading.allCases {
                        for noLimit in Self.noLimits {
                            let text = Self.status(
                                [Self.account(kind, five: five, fable: fable, noLimit: noLimit)],
                                setting: setting)
                            let what =
                                "\(setting) \(kind) \(five) \(fable) \(String(describing: noLimit))"
                            let row = try #require(Self.rows(text).first, "\(what)")
                            checked += 1
                            guard case .meters(let m) = row.body else {
                                #expect(kind == .error, "\(what): no meters")
                                continue
                            }
                            #expect(kind != .error, "\(what): meters on an error row")
                            var names: [String] = []
                            let set = noLimit?.contains("five_hour") == true
                            if five.percent != nil { names.append("5 hours") }
                            names.append("All models")
                            if setting.shown && fable.shows { names.append("Fable") }
                            // `ordered` is the order RowView draws the meters in.
                            #expect(m.ordered.map(\.name) == names, "\(what)")
                            #expect((m.fiveHour != nil) == names.contains("5 hours"), "\(what)")
                            // The words stand in the meter's place, so a row has one or the
                            // other, and a window the tool counts is never said to be none.
                            let words =
                                five.percent != nil
                                ? nil : set ? "No 5-hour limit" : "No 5-hour use reported"
                            #expect(m.noFiveHour == words, "\(what)")
                            #expect((m.fable != nil) == names.contains("Fable"), "\(what)")
                            if let used = five.percent, let meter = m.fiveHour {
                                #expect(meter.tone == Self.tone(used), "\(what)")
                                #expect(meter.kind == .solid(used / 100), "\(what)")
                                #expect(
                                    meter.accessibilityLabel == "lab, 5 hours, resets 6:00 PM",
                                    "\(what): \(meter.accessibilityLabel)")
                                #expect(
                                    meter.accessibilityValue == MenuFormat.percent(used) + " used",
                                    "\(what)")
                                #expect(
                                    meter.valueText == MenuFormat.percent(used) + " used",
                                    "\(what)")
                            }
                            #expect(m.all.tone == .normal && m.all.name == "All models", "\(what)")
                        }
                    }
                }
            }
        }
        #expect(checked == 4 * 4 * 10 * 4 * 5)
    }

    @Test func theFiveHourToneSwitchesAtTheSameMarksAsTheOtherMeters() throws {
        for used in stride(from: 0.0, through: 100.0, by: 0.5) + [79.99, 94.99, 95.01] {
            let a = Self.account(.ok, five: .used(used), fable: .absent, noLimit: nil)
            let weekly = a.replacingOccurrences(
                of: "\"usedPercent\": 41.0", with: "\"usedPercent\": \(used)")
            let row = try #require(Self.rows(Self.status([weekly])).first)
            guard case .meters(let m) = row.body, let five = m.fiveHour else {
                Issue.record("no meters at \(used)")
                continue
            }
            #expect(five.tone == m.all.tone, "five-hour and all models differ at \(used)")
            #expect(five.tone == Self.tone(used), "\(used)")
        }
    }

    @Test func aPercentOutsideZeroToHundredReadsAsNoFiveHourMeter() throws {
        for bad in ["-1", "100.1", "1000"] {
            let a = Self.account(.ok, five: .absent, fable: .absent, noLimit: nil)
                .replacingOccurrences(
                    of: "\"weekly\"",
                    with:
                        "\"fiveHour\": { \"usedPercent\": \(bad), \"source\": \"probe\" }, \"weekly\""
                )
            let row = try #require(Self.rows(Self.status([a])).first)
            guard case .meters(let m) = row.body else { continue }
            #expect(m.fiveHour == nil, "\(bad)")
        }
    }

    @Test func fableIsHiddenByDefaultAndShownOnlyWhenTheSettingIsTrue() throws {
        let a = Self.account(.ok, five: .used(20), fable: .read, noLimit: nil)
        func fable(_ setting: Setting) throws -> MeterModel? {
            let row = try #require(Self.rows(Self.status([a], setting: setting)).first)
            guard case .meters(let m) = row.body else { return nil }
            return m.fable
        }
        #expect(try fable(.absent) == nil)
        #expect(try fable(.off) == nil)
        #expect(try fable(.wrongType) == nil)
        #expect(try fable(.on)?.valueText == "12% used")
    }

    @Test func theNextLaunchFableRowIgnoresTheSetting() throws {
        for setting in Setting.allCases {
            let text = Self.status(
                [Self.account(.ok, five: .absent, fable: .read, noLimit: nil)], setting: setting
            )
            .replacingOccurrences(
                of: #""fable": { "label": null, "reason": "No account has room." }"#,
                with: #""fable": { "label": "lab", "reason": "lab has room." }"#)
            let screen = MenuBuilder.screen(
                MenuInputs(
                    configExists: true, cliFound: true, cliTried: [],
                    status: StatusSnapshot.parse(Data(text.utf8)), now: Self.now,
                    backgroundMinutes: 60))
            guard case .accounts(let a) = screen else {
                Issue.record("not accounts")
                continue
            }
            #expect(a.next?.rows.last?.model == "Fable", "\(setting)")
            #expect(a.next?.rows.last?.account == "lab", "\(setting)")
        }
    }

    @Test func theResetLineNamesEachResetWhenTheFiveHourMeterShows() throws {
        func line(_ five: Five, noLimit: [String]? = nil) throws -> String? {
            let a = Self.account(.ok, five: five, fable: .absent, noLimit: noLimit)
            let row = try #require(Self.rows(Self.status([a])).first)
            guard case .meters(let m) = row.body else { return nil }
            return m.resetText
        }
        #expect(try line(.absent) == "Resets Fri 9:00 AM")
        #expect(try line(.noPercent) == "Resets Fri 9:00 AM")
        #expect(
            try line(.used(20), noLimit: ["five_hour"])
                == "5 hours resets 6:00 PM \u{00B7} All models resets Fri 9:00 AM")
        #expect(try line(.absent, noLimit: ["five_hour"]) == "Resets Fri 9:00 AM")
        #expect(
            try line(.used(20))
                == "5 hours resets 6:00 PM \u{00B7} All models resets Fri 9:00 AM")
    }

    /// The advice of a main account changes no words: the row still says no use is reported, and
    /// the date the advice counts from stays with its command. Only the setting makes the row
    /// say there is no limit. A pool account has no advice: the tool decides it.
    @Test func theAdviceKeepsTheRowsWordsAndItsDate() throws {
        let advised = Self.account(.ok, five: .absent, fable: .absent, noLimit: nil)
            .replacingOccurrences(
                of: "\"weekly\"",
                with:
                    "\"fiveHourSuggestion\": { \"since\": \"2026-11-01T20:00:00Z\", \"command\": \"agent-balancer config set lab no-limit five_hour\" }, \"weekly\""
            )
        let main = advised.replacingOccurrences(
            of: "\"role\": \"pool\"", with: "\"role\": \"main\"")
        let row = try #require(Self.rows(Self.status([main])).first)
        guard case .meters(let m) = row.body else {
            Issue.record("no meters")
            return
        }
        #expect(m.noFiveHour == "No 5-hour use reported")
        #expect(row.fiveHourHint?.rowText == "No 5-hour limit seen since Nov 1")
        #expect(row.fiveHourHint?.command == "agent-balancer config set lab no-limit five_hour")
        #expect(
            row.fiveHourHint?.rowHelp
                == "No 5-hour limit seen since Nov 1. If the plan has none, set that in Manage accounts."
        )
        // No note repeats it.
        #expect(row.notes.isEmpty)
        let pool = try #require(Self.rows(Self.status([advised])).first)
        #expect(pool.fiveHourHint == nil)
    }

    /// A pool account that the tool detected says what the setting says, with a help tag that
    /// names since when and the command that corrects it. The person's word wins over it.
    @Test func aDetectedPlanSaysNoLimitWithAHelpTag() throws {
        let detected = Self.account(.ok, five: .absent, fable: .absent, noLimit: nil)
            .replacingOccurrences(
                of: "\"weekly\"",
                with:
                    "\"noLimitDetected\": [\"five_hour\"], \"noLimitDetectedSince\": \"2026-11-01T20:00:00Z\", \"weekly\""
            )
        let row = try #require(Self.rows(Self.status([detected])).first)
        guard case .meters(let m) = row.body else {
            Issue.record("no meters")
            return
        }
        #expect(m.noFiveHour == "No 5-hour limit")
        #expect(
            m.noFiveHourHelp
                == "The tool detected this from the readings since Nov 1. If the plan has the limit, run in Terminal: agent-balancer config set lab no-limit none."
        )
        #expect(row.fiveHourHint == nil)
        // A main account is never lifted by a guess, and a person's word shows as the setting.
        let main = detected.replacingOccurrences(
            of: "\"role\": \"pool\"", with: "\"role\": \"main\"")
        if case .meters(let mm) = try #require(Self.rows(Self.status([main])).first).body {
            #expect(mm.noFiveHour == "No 5-hour use reported" && mm.noFiveHourHelp == nil)
        }
        let said = Self.account(.ok, five: .absent, fable: .absent, noLimit: ["five_hour"])
            .replacingOccurrences(
                of: "\"weekly\"",
                with:
                    "\"noLimitDetected\": [\"five_hour\"], \"noLimitDetectedSince\": \"2026-11-01T20:00:00Z\", \"weekly\""
            )
        if case .meters(let ms) = try #require(Self.rows(Self.status([said])).first).body {
            #expect(ms.noFiveHour == "No 5-hour limit" && ms.noFiveHourHelp == nil)
        }
    }

    /// Another engine's row says nothing of a five-hour window it lacks, since the setting is
    /// for Claude accounts.
    @Test func anotherEnginesRowHasNoWordsForAMissingWindow() throws {
        let text = Self.engineStatus(20, settingsLine: "").replacingOccurrences(
            of: "\"name\": \"five_hour\"", with: "\"name\": \"other_window\"")
        let screen = MenuBuilder.screen(
            MenuInputs(
                configExists: true, cliFound: true, cliTried: [],
                status: StatusSnapshot.parse(Data(text.utf8)), now: Self.now, backgroundMinutes: 60)
        )
        guard case .accounts(let a) = screen,
            let codex = a.sections.first(where: { $0.engine == Engine.codex })?.rows.first,
            case .meters(let theirs) = codex.body, let claude = a.rows.first,
            case .meters(let ours) = claude.body
        else {
            Issue.record("no Codex meters")
            return
        }
        #expect(theirs.fiveHour == nil && theirs.noFiveHour == nil)
        #expect(ours.noFiveHour == "No 5-hour use reported")
    }

    @Test func aFiveHourResetOnAnotherDayNamesTheDay() throws {
        let a = Self.account(.ok, five: .absent, fable: .absent, noLimit: nil)
            .replacingOccurrences(
                of: "\"weekly\"",
                with:
                    "\"fiveHour\": { \"usedPercent\": 20, \"resetsAt\": \"2026-11-11T02:00:00Z\", \"source\": \"probe\" }, \"weekly\""
            )
        let row = try #require(Self.rows(Self.status([a])).first)
        guard case .meters(let m) = row.body, let five = m.fiveHour else {
            Issue.record("no five-hour meter")
            return
        }
        #expect(five.accessibilityLabel == "lab, 5 hours, resets Tue 6:00 PM")
    }

    @Test func aFiveHourMeterWithNoResetSpeaksNoReset() throws {
        let a = Self.account(.ok, five: .absent, fable: .absent, noLimit: nil)
            .replacingOccurrences(
                of: "\"weekly\"",
                with: "\"fiveHour\": { \"usedPercent\": 20, \"source\": \"probe\" }, \"weekly\"")
        let row = try #require(Self.rows(Self.status([a])).first)
        guard case .meters(let m) = row.body, let five = m.fiveHour else {
            Issue.record("no five-hour meter")
            return
        }
        #expect(five.accessibilityLabel == "lab, 5 hours")
        #expect(m.resetText == "Resets Fri 9:00 AM")
    }

    // MARK: status decoding

    static func load(_ text: String) throws -> StatusSnapshot {
        guard case .loaded(let s) = StatusSnapshot.parse(Data(text.utf8)) else {
            throw DecodeFailed()
        }
        return s
    }

    struct DecodeFailed: Error {}

    @Test func anOldStatusFileWithoutTheNewFieldsStillDecodes() throws {
        let old = """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
              "next": { "all": { "label": "a", "reason": "r" }, "fable": { "label": null, "reason": "r" } },
              "accounts": [ { "label": "main", "role": "main", "state": "ok",
                "weekly": { "usedPercent": 41.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" },
                "fable": { "usedPercent": 12.0, "source": "probe" } } ] }
            """
        let s = try Self.load(old)
        let a = try #require(s.accounts.first)
        #expect(s.settings == nil && !s.showFable)
        #expect(a.fiveHour == nil && a.noLimit == nil && a.signIn == nil)
        #expect(a.windows == nil && a.fiveHourSuggestion == nil)
        #expect(a.weekly?.usedPercent == 41)
    }

    @Test func theNewFieldsDecode() throws {
        let text = """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
              "settings": { "showFable": true },
              "accounts": [ { "label": "main", "role": "main", "state": "ok",
                "noLimit": ["five_hour"],
                "fiveHour": { "usedPercent": 18.0, "resetsAt": "2026-11-10T01:00:00Z", "source": "probe" },
                "signIn": { "endsAt": "2027-01-04T00:00:00Z", "latestEndsAt": "2027-01-07T02:29:01.365Z",
                            "endsSource": "auth-text", "level": "notice", "command": "claude auth login" },
                "windows": [ { "name": "five_hour", "usedPercent": 18.0, "resetsAt": "2026-11-10T01:00:00Z",
                               "readAt": "2026-11-09T21:10:00Z", "source": "probe" },
                             { "name": "seven_day", "usedPercent": 41.0, "resetsAt": null,
                               "readAt": "2026-11-09T21:10:00Z", "source": "probe" } ],
                "fiveHourSuggestion": { "since": "2026-11-01T00:00:00Z",
                  "command": "agent-balancer config set main no-limit five_hour" } } ] }
            """
        let s = try Self.load(text)
        let a = try #require(s.accounts.first)
        #expect(s.showFable && s.settings == SnapshotSettings(showFable: true))
        #expect(a.noLimit == ["five_hour"])
        #expect(a.fiveHour?.usedPercent == 18)
        #expect(a.signIn?.level == "notice" && a.signIn?.endsSource == "auth-text")
        #expect(a.signIn?.latestEndsAt != nil && a.signIn?.command == "claude auth login")
        #expect(a.windows?.map(\.name) == ["five_hour", "seven_day"])
        #expect(a.windows?.last?.resetsAt == nil)
        #expect(
            a.fiveHourSuggestion?.command == "agent-balancer config set main no-limit five_hour")
    }

    @Test func aSignInWithNoLatestEndOrCommandDecodes() throws {
        let text = """
            { "schemaVersion": 1, "accounts": [ { "label": "a", "signIn":
              { "endsAt": "2027-01-04T00:00:00Z", "latestEndsAt": null, "endsSource": "token-estimate",
                "level": "ok", "command": null } } ] }
            """
        let a = try #require(try Self.load(text).accounts.first)
        #expect(a.signIn?.latestEndsAt == nil && a.signIn?.command == nil)
        #expect(a.signIn?.level == "ok")
    }

    @Test func aMalformedNewFieldReadsAsMissingAndTheRestLoads() throws {
        let text = """
            { "schemaVersion": 1, "settings": 7, "accounts": [ { "label": "a", "role": "pool",
              "state": "ok", "signIn": "soon", "windows": 3, "fiveHourSuggestion": [], "noLimit": "x",
              "fiveHour": "high",
              "weekly": { "usedPercent": 10, "source": "probe" } } ] }
            """
        let s = try Self.load(text)
        let a = try #require(s.accounts.first)
        #expect(!s.showFable)
        #expect(a.signIn == nil && a.windows == nil && a.fiveHourSuggestion == nil)
        #expect(a.noLimit == nil && a.fiveHour == nil)
        #expect(a.weekly?.usedPercent == 10)
    }

    @Test func showFableReadsFalseWhenAbsentNullOrNotABoolean() throws {
        for settings in [
            #""settings": {},"#, #""settings": null,"#, #""settings": { "showFable": null },"#,
            #""settings": { "showFable": 1 },"#, "",
        ] {
            let text = #"{ "schemaVersion": 1, \#(settings) "accounts": [] }"#
            #expect(try !Self.load(text).showFable, "\(settings)")
        }
    }

    // MARK: the critical tone and limitedAtPercent

    /// A status as `status(_:setting:)` writes it, with this `settings` line, or none.
    static func status(_ accounts: [String], settingsLine: String) -> String {
        """
        { "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
          \(settingsLine)
          "next": { "all": { "label": null, "reason": "No account has room." },
                    "fable": { "label": null, "reason": "No account has room." } },
          "accounts": [ \(accounts.joined(separator: ",")) ] }
        """
    }

    static func limit(_ value: String) -> String {
        #""settings": { "showFable": false, "limitedAtPercent": \#(value) },"#
    }

    /// Each boundary, one step before it and at it: critical from the lower of 95 and the limit,
    /// warning from 80 below that, and no warning band with a limit of 80 or less.
    @Test func theToneTurnsCriticalAtTheLowerOf95AndTheLimit() {
        let grid: [(limit: Double, used: Double, tone: MeterTone)] = [
            (95, 79.9, .normal), (95, 80, .warn), (95, 94.9, .warn), (95, 95, .crit),
            (100, 79.9, .normal), (100, 80, .warn), (100, 94.9, .warn), (100, 95, .crit),
            (100, 99.9, .crit), (85, 79.9, .normal), (85, 80, .warn), (85, 84.9, .warn),
            (85, 85, .crit), (81, 79.9, .normal), (81, 80, .warn), (81, 80.9, .warn),
            (81, 81, .crit), (80, 79.9, .normal), (80, 80, .crit), (70, 69.9, .normal),
            (70, 70, .crit), (70, 79.9, .crit), (70, 80, .crit), (1, 0.9, .normal), (1, 1, .crit),
        ]
        for c in grid {
            #expect(
                MenuBuilder.tone(c.used, limitedAt: c.limit) == c.tone, "\(c.used) at \(c.limit)")
        }
    }

    /// The weekly and 5-hour tones of one row at `used`, under this `settings` line.
    static func barTones(_ used: Double, settingsLine: String) throws -> [MeterTone] {
        let a = Self.account(.ok, five: .used(used), fable: .absent, noLimit: nil)
            .replacingOccurrences(of: "\"usedPercent\": 41.0", with: "\"usedPercent\": \(used)")
        let row = try #require(Self.rows(Self.status([a], settingsLine: settingsLine)).first)
        guard case .meters(let m) = row.body, let five = m.fiveHour else { return [] }
        return [m.all.tone, five.tone]
    }

    /// The weekly and 5-hour bars follow the status's limit; a status without it, or with one
    /// that is not a number from 1 to 100, draws them as 95 does.
    @Test func theWeeklyAndFiveHourBarsFollowTheStatusLimit() throws {
        let cases: [(settings: String, used: Double, tone: MeterTone)] = [
            (Self.limit("85"), 79.9, .normal), (Self.limit("85"), 84.9, .warn),
            (Self.limit("85"), 85, .crit), (Self.limit("70"), 69.9, .normal),
            (Self.limit("70"), 70, .crit), (Self.limit("100"), 94.9, .warn),
            (Self.limit("100"), 95, .crit), ("", 79.9, .normal), ("", 85, .warn), ("", 94.9, .warn),
            ("", 95, .crit), (#""settings": { "showFable": false },"#, 85, .warn),
            (Self.limit("0"), 85, .warn), (Self.limit("101"), 85, .warn),
            (Self.limit("\"85\""), 85, .warn), (Self.limit("null"), 85, .warn),
            (Self.limit("true"), 85, .warn),
        ]
        for c in cases {
            #expect(
                try Self.barTones(c.used, settingsLine: c.settings) == [c.tone, c.tone],
                "\(c.settings) \(c.used)")
        }
    }

    /// The menu's Fable bar stays normal under a limit below 95, beside weekly and 5-hour bars
    /// the same limit turns critical.
    @Test func theMenuFableBarStaysNormalUnderALimitBelow95() throws {
        for (limit, used) in [(85, 85.0), (85, 100), (70, 70), (94, 94.5)] {
            let a = Self.account(.ok, five: .used(used), fable: .read, noLimit: nil)
                .replacingOccurrences(of: "\"usedPercent\": 41.0", with: "\"usedPercent\": \(used)")
                .replacingOccurrences(of: "\"usedPercent\": 12.0", with: "\"usedPercent\": \(used)")
            let settings = #""settings": { "showFable": true, "limitedAtPercent": \#(limit) },"#
            let row = try #require(Self.rows(Self.status([a], settingsLine: settings)).first)
            guard case .meters(let m) = row.body, let five = m.fiveHour, let fable = m.fable else {
                Issue.record("no Fable bar at \(used) with \(limit)")
                continue
            }
            #expect(m.all.tone == .crit && five.tone == .crit, "\(used) at \(limit)")
            #expect(
                fable.tone == .normal && fable.kind == .solid(used / 100), "\(used) at \(limit)")
        }
    }

    /// The settings object reads the limit from 1 to 100 and anything else, or none, as 95, and
    /// an odd value of one field never changes the other.
    @Test func theLimitReadsFrom1To100AndElseAs95() throws {
        let values: [(String, Double)] = [
            ("1", 1), ("85", 85), ("85.5", 85.5), ("100", 100), ("0", 95), ("0.99", 95),
            ("100.01", 95), ("101", 95), ("-5", 95), ("1e300", 95), ("null", 95), ("\"85\"", 95),
            ("true", 95), ("[85]", 95), ("{}", 95),
        ]
        for (value, expected) in values {
            let text =
                #"{ "schemaVersion": 1, "settings": { "showFable": true, "limitedAtPercent": \#(value) }, "accounts": [] }"#
            let s = try Self.load(text)
            #expect(s.limitedAtPercent == expected, "\(value)")
            #expect(s.showFable, "\(value)")
        }
        for settings in [#""settings": {},"#, #""settings": null,"#, #""settings": 7,"#, ""] {
            let text = #"{ "schemaVersion": 1, \#(settings) "accounts": [] }"#
            #expect(try Self.load(text).limitedAtPercent == 95, "\(settings)")
        }
        let odd = try Self.load(
            #"{ "schemaVersion": 1, "settings": { "showFable": "yes", "limitedAtPercent": 85 }, "accounts": [] }"#
        )
        #expect(!odd.showFable && odd.limitedAtPercent == 85)
        #expect(SnapshotSettings(limitedAtPercent: 150).limitedAtPercent == 95)
    }

    /// A limited row at 88 with a limit of 85 draws a critical bar beside its note, where a
    /// status without the limit draws a warning one.
    @Test func aLimitedRowAt88With85ShowsACriticalBarAndTheLimitedNote() throws {
        let a = Self.account(.limited, five: .absent, fable: .absent, noLimit: nil)
            .replacingOccurrences(of: "\"usedPercent\": 41.0", with: "\"usedPercent\": 88")
        for (settings, tone) in [(Self.limit("85"), MeterTone.crit), ("", .warn)] {
            let row = try #require(Self.rows(Self.status([a], settingsLine: settings)).first)
            guard case .meters(let m) = row.body else {
                Issue.record("no meters with \(settings)")
                continue
            }
            #expect(m.all.tone == tone, "\(settings)")
            #expect(
                row.notes.contains { $0.style == .limit && $0.text.hasPrefix("Limited until ") },
                "\(settings)")
        }
    }

    /// A status with a Codex account beside a Claude one, the Codex windows at `used`.
    static func engineStatus(_ used: Double, settingsLine: String) -> String {
        """
        { "schemaVersion": 1, "generatedAt": "2026-11-09T21:11:00Z", "banner": null,
          \(settingsLine)
          "next": { "all": { "label": null, "reason": "No account has room." },
                    "fable": { "label": null, "reason": "No account has room." } },
          "accounts": [ \(account(.ok, five: .absent, fable: .absent, noLimit: nil)) ],
          "engines": { "codex": { "accounts": [
            { "label": "spare-a", "kind": "login", "signIn": "ok",
              "windows": [
                { "name": "five_hour", "usedPercent": \(used), "resetsAt": "2026-11-10T01:00:00Z", "readAt": "2026-11-09T21:10:00Z", "source": "app_server" },
                { "name": "seven_day", "usedPercent": \(used), "resetsAt": "2026-11-12T02:00:00Z", "readAt": "2026-11-09T21:10:00Z", "source": "app_server" } ],
              "allowed": true, "plan": null, "vendorVersion": "0.177.4", "unavailable": null } ] } },
          "tasks": {} }
        """
    }

    /// Another engine's VoiceOver words say a passed reset as past, as the visible words do.
    @Test func anotherEnginesPassedResetIsSpokenAsPast() throws {
        let text = Self.engineStatus(20, settingsLine: "")
        func labels(at now: Date) throws -> (five: String, week: String) {
            let screen = MenuBuilder.screen(
                MenuInputs(
                    configExists: true, cliFound: true, cliTried: [],
                    status: StatusSnapshot.parse(Data(text.utf8)), now: now, backgroundMinutes: 60))
            guard case .accounts(let a) = screen,
                let codex = a.sections.first(where: { $0.engine == Engine.codex })?.rows.first,
                case .meters(let m) = codex.body, let five = m.fiveHour
            else { throw ViewModelTestsNoMeters() }
            return (five.accessibilityLabel, m.all.accessibilityLabel)
        }
        let ahead = try labels(at: Self.now)
        #expect(ahead.five.contains(", resets "))
        #expect(ahead.week.contains(", resets "))
        let fiveGone = ISO8601DateFormatter().date(from: "2026-11-10T01:30:00Z")!
        let mid = try labels(at: fiveGone)
        #expect(mid.five.contains(", reset at "))
        #expect(mid.week.contains(", resets "))
        let weekGone = ISO8601DateFormatter().date(from: "2026-11-12T03:00:00Z")!
        #expect(try labels(at: weekGone).week.contains(", reset at "))
    }

    /// Another engine's weekly and 5-hour bars follow the limit as Claude's do.
    @Test func theEngineBarsFollowTheStatusLimit() throws {
        let cases: [(settings: String, used: Double, tone: MeterTone)] = [
            (Self.limit("85"), 84.9, .warn), (Self.limit("85"), 85, .crit),
            (Self.limit("70"), 69.9, .normal), (Self.limit("70"), 70, .crit), ("", 85, .warn),
            ("", 94.9, .warn), ("", 95, .crit),
        ]
        for c in cases {
            let screen = MenuBuilder.screen(
                MenuInputs(
                    configExists: true, cliFound: true, cliTried: [],
                    status: StatusSnapshot.parse(
                        Data(Self.engineStatus(c.used, settingsLine: c.settings).utf8)),
                    now: Self.now, backgroundMinutes: 60))
            guard case .accounts(let a) = screen,
                let codex = a.sections.first(where: { $0.engine == Engine.codex }),
                let row = codex.rows.first, case .meters(let m) = row.body,
                let five = m.fiveHour
            else {
                Issue.record("no Codex meters with \(c.settings) at \(c.used)")
                continue
            }
            #expect(m.all.name == "Weekly", "\(c.settings) \(c.used)")
            #expect(m.all.tone == c.tone && five.tone == c.tone, "\(c.settings) \(c.used)")
        }
    }

    /// The Manage panel's 5-hour, weekly and other bars follow the limit as the menu's do, and
    /// its Fable bar stays normal.
    @Test func theManageBarsFollowTheLimit() throws {
        let cases: [(used: Double, limit: Double, tone: MeterTone)] = [
            (84.9, 85, .warn), (85, 85, .crit), (94.9, 95, .warn), (95, 95, .crit),
            (69.9, 70, .normal), (70, 70, .crit), (94.9, 100, .warn), (95, 100, .crit),
        ]
        for c in cases {
            let text = """
                { "schemaVersion": 1, "accounts": [ { "label": "lab", "role": "pool", "kind": "folder",
                  "state": "ok",
                  "fiveHour": { "usedPercent": \(c.used), "resetsAt": "2026-11-10T01:00:00Z", "source": "probe" },
                  "weekly": { "usedPercent": \(c.used), "resetsAt": "2026-11-16T17:00:00Z", "source": "probe" },
                  "fable": { "usedPercent": \(c.used), "resetsAt": "2026-11-16T17:00:00Z", "source": "probe" },
                  "windows": [ { "name": "seven_day_opus", "usedPercent": \(c.used), "resetsAt": null,
                                 "readAt": "2026-11-09T21:10:00Z", "source": "probe" } ] } ] }
                """
            let account = try #require(try Self.load(text).accounts.first)
            let panel = ManageBuilder.panel(
                account, settings: ManageSettings(), now: Self.now, checked: nil,
                limitedAt: c.limit)
            let tones = panel.usage.map { $0.meter?.tone }
            #expect(tones == [c.tone, c.tone, .normal, c.tone], "\(c.used) at \(c.limit)")
        }
    }
}
