import Foundation
import Testing

@testable import Core

/// The `engine` field of an account and a reading is plain and optional: absent means `claude`,
/// so every file written before it existed reads as it always did.
@Suite struct EngineFieldTests {
    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    func recorded(_ name: String) throws -> Data {
        try Data(contentsOf: Self.fixtures.appendingPathComponent(name))
    }

    @Test func aConfigRecordedBeforeEnginesDecodesAndReadsAsClaude() throws {
        let t = try TestHome()
        let root = t.context.dataRoot
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = root.appendingPathComponent("config.json")
        try recorded("state/config-before-engines.json").write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let config = try #require(try ConfigStore(context: t.context).load())
        #expect(config.accounts.map(\.label) == ["main", "pool-a"])
        for account in config.accounts {
            #expect(account.engine == nil)
            #expect(account.resolvedEngine == Engine.claude)
        }
    }

    @Test func aReadingRecordedBeforeEnginesDecodesAndReadsAsClaude() throws {
        let data = try recorded("state/reading-before-engines.json")
        let reading = try Reading.decoder().decode(Reading.self, from: data)
        #expect(reading.engine == nil)
        #expect(reading.resolvedEngine == Engine.claude)
        #expect(reading.fiveHour?.usedPercent == 9)
        #expect(reading.sevenDay?.usedPercent == 22)
        #expect(reading.tokenStamp == "stamp-1")
    }

    @Test func anOldReadingWritesBackWithoutAnEngineKey() throws {
        let data = try recorded("state/reading-before-engines.json")
        let reading = try Reading.decoder().decode(Reading.self, from: data)
        let again = try Reading.encoder().encode(reading)
        #expect(
            String(decoding: again, as: UTF8.self) + "\n" == String(decoding: data, as: UTF8.self))
        #expect(!String(decoding: again, as: UTF8.self).contains("engine"))
    }

    @Test func anAccountWithNoEngineWritesNoEngineKey() throws {
        let encoder = JSONEncoder()
        let account = Account(label: "a", kind: Kind.login, role: Role.pool)
        #expect(account.engine == nil && account.resolvedEngine == "claude")
        #expect(!String(decoding: try encoder.encode(account), as: UTF8.self).contains("engine"))
    }

    @Test func anEngineSurvivesAWriteAndARead() throws {
        var account = Account(label: "a", kind: Kind.login, role: Role.pool)
        account.engine = Engine.codex
        let back = try JSONDecoder().decode(Account.self, from: JSONEncoder().encode(account))
        #expect(back.engine == "codex" && back.resolvedEngine == "codex")

        var reading = Reading(readAt: Date(timeIntervalSince1970: 1_800_000_000))
        reading.engine = Engine.antigravity
        let again = try Reading.decoder().decode(
            Reading.self, from: Reading.encoder().encode(reading))
        #expect(again.engine == "antigravity" && again.resolvedEngine == "antigravity")
    }

    @Test func aStoredEngineIsKeptAsWrittenEvenWhenTheTableDoesNotListIt() throws {
        let json = #"{"label":"a","kind":"login","role":"pool","accountKey":"k","engine":"grok"}"#
        let account = try JSONDecoder().decode(Account.self, from: Data(json.utf8))
        #expect(account.resolvedEngine == "grok")
        #expect(EngineTable.spec(for: account.resolvedEngine) == nil)
    }
}
