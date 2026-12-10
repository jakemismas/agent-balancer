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
        LocalTime.zone = TimeZone(identifier: "America/Los_Angeles")!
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
                            let hidden = noLimit?.contains("five_hour") == true
                            if five.percent != nil && !hidden { names.append("5 hours") }
                            names.append("All models")
                            if setting.shown && fable.shows { names.append("Fable") }
                            #expect(m.ordered.map(\.name) == names, "\(what)")
                            #expect((m.fiveHour != nil) == names.contains("5 hours"), "\(what)")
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
            LocalTime.zone = TimeZone(identifier: "America/Los_Angeles")!
            let screen = MenuBuilder.screen(
                MenuInputs(
                    configExists: true, cliFound: true, cliTried: [],
                    status: StatusSnapshot.parse(Data(text.utf8)), now: Self.now,
                    backgroundMinutes: 60))
            guard case .accounts(let a) = screen else {
                Issue.record("not accounts")
                continue
            }
            #expect(a.next?.rows.last?.detail == "Fable", "\(setting)")
            #expect(a.next?.rows.last?.title == "lab", "\(setting)")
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
        #expect(try line(.used(20), noLimit: ["five_hour"]) == "Resets Fri 9:00 AM")
        #expect(
            try line(.used(20))
                == "5 hours resets 6:00 PM \u{00B7} All models resets Fri 9:00 AM")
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
}
