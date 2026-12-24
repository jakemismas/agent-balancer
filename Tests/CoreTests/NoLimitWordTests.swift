import Foundation
import Testing

@testable import Core

/// A person's word on the 5-hour limit: `five_hour` is the list, `none` is the key
/// `detectNoLimit` false (the released 1.5.0 refuses an empty list), and `auto` has neither.
@Suite struct NoLimitWordTests {
    let now = StatusBuilderTests.now
    static let day: TimeInterval = 86_400

    func account(
        role: String = Role.main, list: [String]? = nil, detect: Bool? = nil
    ) -> Account {
        var a = Account(
            label: "main", kind: Kind.login, role: role, accountKey: "key-main", noLimit: list)
        a.detectNoLimit = detect
        return a
    }

    func lines() -> [HistoryLine] {
        [
            HistoryLine(
                accountKey: "key-main", at: now.addingTimeInterval(-9 * Self.day),
                source: ReadingSource.probe, state: "ok",
                weekly: HistoryWindow(usedPercent: 10, resetsAt: nil), fiveHour: nil, fable: nil)
        ]
    }

    @Test func aMainAccountSetToNoneGetsNoAdvice() throws {
        let t = try TestHome()
        #expect(
            FiveHourSuggestion.evaluate(account: account(), lines: lines(), now: now) != nil)
        let none = account(detect: false)
        #expect(FiveHourSuggestion.evaluate(account: none, lines: lines(), now: now) == nil)
        let bytes = Data(
            (lines().map {
                String(decoding: try! EventLog.encoder().encode($0), as: UTF8.self)
            }.joined(separator: "\n") + "\n").utf8)
        #expect(FiveHourSuggestion.evaluate(account: account(), data: bytes, now: now) != nil)
        #expect(FiveHourSuggestion.evaluate(account: none, data: bytes, now: now) == nil)
        let history = ReadingHistory(context: t.context)
        for line in lines() { _ = try history.append(line, label: "main") }
        #expect(FiveHourSuggestion.load(account: account(), context: t.context, now: now) != nil)
        #expect(FiveHourSuggestion.load(account: none, context: t.context, now: now) == nil)
    }

    @Test func configShowNamesTheStoredReadingNotThePlan() throws {
        let t = try TestHome()
        var stored = Reading(
            readAt: now.addingTimeInterval(-3_600),
            windows: [
                WindowName.sevenDay: WindowReading(
                    usedPercent: 10, resetsAt: now.addingTimeInterval(Self.day), readAt: now),
                WindowName.fiveHour: WindowReading(
                    usedPercent: 5, resetsAt: now.addingTimeInterval(3_600), readAt: now),
            ])
        let pool = account(role: Role.pool)
        try ReadingStore(context: t.context).save(stored, label: "main")
        #expect(
            NoLimitDetection.summary(of: pool, context: t.context, now: now)
                == "auto (not detected: the stored reading holds a 5-hour window)")
        stored.plainFailedAt = now
        try ReadingStore(context: t.context).save(stored, label: "main")
        #expect(
            NoLimitDetection.summary(of: pool, context: t.context, now: now)
                == "auto (not detected: the stored reading holds a 5-hour window; the last check failed)"
        )
    }

    @Test func theListWinsOverTheKeyAndAutoHasNeither() {
        #expect(account(role: Role.pool).toolDecidesNoLimit)
        #expect(account(role: Role.pool, detect: true).toolDecidesNoLimit)
        #expect(!account(role: Role.pool, detect: false).toolDecidesNoLimit)
        #expect(!account(role: Role.pool, list: ["five_hour"]).toolDecidesNoLimit)
        #expect(!account(role: Role.pool, list: ["five_hour"], detect: true).toolDecidesNoLimit)
    }

    @Test func theKeyIsSavedAndVanishesWithAuto() throws {
        let t = try TestHome()
        let store = ConfigStore(context: t.context)
        var config = Config(accounts: [account(role: Role.pool, detect: false)])
        try store.save(config)
        #expect(try store.load() == config)
        func stored() throws -> [String: Any] {
            let raw = try Data(
                contentsOf: t.context.dataRoot.appendingPathComponent(ConfigStore.fileName))
            let object = try #require(try JSONSerialization.jsonObject(with: raw) as? [String: Any])
            return try #require((object["accounts"] as? [[String: Any]])?.first)
        }
        #expect(try stored()["detectNoLimit"] as? Bool == false)
        #expect(try stored()["noLimit"] == nil)
        config.accounts[0].detectNoLimit = nil
        try store.save(config)
        #expect(try stored()["detectNoLimit"] == nil)
    }

    /// A tool that does not know the key rewrites the file and keeps the keys it does not know.
    @Test func aRewriteThatDoesNotKnowTheKeyKeepsIt() throws {
        let t = try TestHome()
        let store = ConfigStore(context: t.context)
        try store.save(Config(accounts: [account(role: Role.pool, detect: false)]))
        let url = t.context.dataRoot.appendingPathComponent(ConfigStore.fileName)
        var object = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var accounts = try #require(object["accounts"] as? [[String: Any]])
        accounts[0]["keyOfALaterTool"] = "kept"
        object["accounts"] = accounts
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        var config = try store.loadRequired()
        #expect(config.accounts[0].detectNoLimit == false)
        config.accounts[0].endingSoon = true
        try store.save(config)
        let again = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let first = try #require((again["accounts"] as? [[String: Any]])?.first)
        #expect(first["keyOfALaterTool"] as? String == "kept")
        #expect(first["detectNoLimit"] as? Bool == false)
    }
}
