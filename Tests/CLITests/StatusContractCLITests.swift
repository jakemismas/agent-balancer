import Foundation
import Testing

@testable import Core

/// The fields `status --json` adds and the one line `status` adds, end to end.
@Suite struct StatusContractCLITests {
    let day = 86_400.0

    func setUp(noLimit: [String]? = nil, role: String = Role.main) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: [
            Account(
                label: "main", kind: Kind.login, role: role, email: "main@example.com",
                expectedPlanTier: "max_20x", accountKey: "key-main", noLimit: noLimit)
        ])
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        return cli
    }

    /// A history of readings from `days` ago, none with a five-hour window.
    func history(_ cli: CLIHome, days: [Double]) throws {
        let context = ToolContext(home: cli.home, ambient: [:])
        let store = ReadingHistory(context: context)
        for (index, ago) in days.enumerated() {
            let at = Date().addingTimeInterval(-ago * day)
            let line = HistoryLine(
                accountKey: "key-main", at: at, source: ReadingSource.probe, state: "ok",
                weekly: HistoryWindow(usedPercent: Double(index + 1), resetsAt: nil),
                fiveHour: nil, fable: nil)
            try store.append(line, label: "main")
        }
    }

    func text(_ out: Support.Output) -> [String] {
        String(decoding: out.stdout, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    func row(_ out: Support.Output) throws -> [String: Any] {
        let doc = try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
        return try #require((doc["accounts"] as? [[String: Any]])?.first)
    }

    static let command = "agent-balancer config set main no-limit five_hour"

    @Test func theSuggestionIsOneLineUnderItsRowAndInTheJson() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try history(cli, days: [9, 5, 1])
        let out = try cli.run(["status", "--cached"])
        #expect(out.status == 0)
        let lines = text(out)
        let first = try #require(lines.firstIndex { $0.hasPrefix("main [login, main]") })
        let suggestion = lines[first + 1]
        #expect(
            suggestion.hasPrefix("  No five-hour window seen since ")
                && suggestion.hasSuffix(". If this plan has none, run: " + Self.command))
        #expect(lines.filter { $0.contains("five-hour window seen") }.count == 1)
        let json = try row(try cli.run(["status", "--json", "--cached"]))
        let found = try #require(json["fiveHourSuggestion"] as? [String: Any])
        #expect(found["command"] as? String == Self.command)
        let since = try #require(found["since"] as? String)
        let date = try #require(ISO8601DateFormatter().date(from: since))
        #expect(abs(date.timeIntervalSinceNow + 9 * day) < 60)
    }

    /// A pool account has no advice: the tool decides it, and the row says so with since when.
    @Test func aDetectedPoolAccountHasALineAndTheJsonKeysInsteadOfTheAdvice() throws {
        let cli = try setUp(role: Role.pool)
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        let now = Date()
        try ReadingStore(context: context).save(
            Reading(
                readAt: now,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 20, resetsAt: now.addingTimeInterval(3 * day), readAt: now)
                ]), label: "main")
        let store = ReadingHistory(context: context)
        for index in 0..<14 {
            let line = HistoryLine(
                accountKey: "key-main",
                at: now.addingTimeInterval(-5 * day + Double(index) * 3_600),
                source: ReadingSource.probe, state: "ok",
                weekly: HistoryWindow(usedPercent: Double(index) + 2, resetsAt: nil),
                fiveHour: nil, fable: nil)
            try store.append(line, label: "main")
        }
        let lines = text(try cli.run(["status", "--cached"]))
        let first = try #require(lines.firstIndex { $0.hasPrefix("main [login, pool]") })
        #expect(
            lines[first + 1].hasPrefix("  No 5-hour limit, detected from the readings since ")
                && lines[first + 1].hasSuffix(
                    "If this plan has one, run: agent-balancer config set main no-limit none")
        )
        #expect(!lines.contains { $0.contains("five-hour window seen") })
        let json = try row(try cli.run(["status", "--json", "--cached"]))
        #expect(json["noLimitDetected"] as? [String] == ["five_hour"])
        let since = try #require(json["noLimitDetectedSince"] as? String)
        let date = try #require(ISO8601DateFormatter().date(from: since))
        #expect(abs(date.timeIntervalSinceNow + 5 * day) < 60)
        #expect(json["noLimit"] == nil && json["fiveHourSuggestion"] is NSNull)
        // The person's word wins, in both directions.
        #expect(try cli.run(["config", "set", "main", "no-limit", "none"]).status == 0)
        let none = try row(try cli.run(["status", "--json", "--cached"]))
        #expect(none["noLimitDetected"] == nil && none["noLimit"] == nil)
        #expect(try cli.run(["config", "set", "main", "no-limit", "five_hour"]).status == 0)
        let set = try row(try cli.run(["status", "--json", "--cached"]))
        #expect(set["noLimitDetected"] == nil && set["noLimit"] as? [String] == ["five_hour"])
        // A new email is a new sign-in, so the readings of the old one count for nothing.
        #expect(try cli.run(["config", "set", "main", "no-limit", "auto"]).status == 0)
        #expect(try cli.run(["config", "set", "main", "email", "other@example.com"]).status == 0)
        let again = try row(try cli.run(["status", "--json", "--cached"]))
        #expect(again["noLimitDetected"] == nil)
    }

    @Test func noSuggestionBeforeSevenDaysAndNoLineInTheText() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try history(cli, days: [6.9, 3, 1])
        let out = try cli.run(["status", "--cached"])
        #expect(!text(out).contains { $0.contains("five-hour window seen") })
        #expect(
            try row(try cli.run(["status", "--json", "--cached"]))["fiveHourSuggestion"] is NSNull)
    }

    @Test func noSuggestionWhenTheFiveHourWindowIsSetToNoLimit() throws {
        let cli = try setUp(noLimit: ["five_hour"])
        defer { cli.cleanup() }
        try history(cli, days: [9, 5, 1])
        let out = try cli.run(["status", "--cached"])
        #expect(!text(out).contains { $0.contains("five-hour window seen") })
        #expect(text(out).contains("  no-limit: five_hour"))
        #expect(
            try row(try cli.run(["status", "--json", "--cached"]))["fiveHourSuggestion"] is NSNull)
    }

    @Test func settingTheNoLimitRemovesTheSuggestion() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try history(cli, days: [9, 5, 1])
        #expect(text(try cli.run(["status", "--cached"])).contains { $0.contains("seen since") })
        #expect(try cli.run(["config", "set", "main", "no-limit", "five_hour"]).status == 0)
        #expect(!text(try cli.run(["status", "--cached"])).contains { $0.contains("seen since") })
    }

    /// A new email is a new sign-in, so the weeks the old one showed no window count for nothing.
    @Test func aNewEmailEndsTheSuggestionOfTheOldSignIn() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try history(cli, days: [9, 5, 1])
        #expect(text(try cli.run(["status", "--cached"])).contains { $0.contains("seen since") })
        #expect(try cli.run(["config", "set", "main", "email", "other@example.com"]).status == 0)
        #expect(!text(try cli.run(["status", "--cached"])).contains { $0.contains("seen since") })
        #expect(
            try row(try cli.run(["status", "--json", "--cached"]))["fiveHourSuggestion"] is NSNull)
    }

    @Test func aRowWithAFiveHourReadingGetsNoSuggestionWhateverTheHistory() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try history(cli, days: [9, 5, 1])
        _ = try cli.run(["refresh"])
        let json = try row(try cli.run(["status", "--json", "--cached"]))
        #expect(json["fiveHourSuggestion"] is NSNull)
        let names = (json["windows"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
        #expect(names == ["five_hour", "seven_day"])
    }

    @Test func windowsAndSettingsComeFromOneJsonDocument() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let out = try cli.run(["status", "--json", "--cached"])
        let doc = try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
        #expect((doc["settings"] as? [String: Any])?["showFable"] as? Bool == false)
        let windows = try #require(try row(out)["windows"] as? [[String: Any]])
        let five = try #require(windows.first)
        #expect(five["name"] as? String == "five_hour")
        #expect(five["usedPercent"] as? Double == 12.3)
        #expect(five["source"] as? String == "probe")
        #expect(five["readAt"] is String && five["resetsAt"] is String)
        #expect(try cli.run(["config", "set", "menu.showFable", "true"]).status == 0)
        let after = try cli.run(["status", "--json", "--cached"])
        let again = try #require(JSONSerialization.jsonObject(with: after.stdout) as? [String: Any])
        #expect((again["settings"] as? [String: Any])?["showFable"] as? Bool == true)
        // The file the app reads carries the same fields.
        let file = try #require(
            JSONSerialization.jsonObject(with: Data(cli.read("state/status.json").utf8))
                as? [String: Any])
        #expect((file["settings"] as? [String: Any])?["showFable"] as? Bool == true)
    }
}
