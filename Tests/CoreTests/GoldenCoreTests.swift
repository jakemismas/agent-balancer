import Foundation
import Testing

@testable import Core

/// What the pure core produces today at a fixed `now`: the pick, the status document and the
/// bytes of a stored account and reading. The files are written for UTC.
@Suite(.localZone("UTC")) struct GoldenCoreTests {
    static let now = ISO8601DateFormatter().date(from: "2026-11-09T21:10:00Z") ?? Date()
    let now = GoldenCoreTests.now
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/golden")

    func check(_ name: String, _ text: String) {
        let url = Self.folder.appendingPathComponent("engine-core-\(name).txt")
        guard let saved = FileManager.default.contents(atPath: url.path) else {
            try? Data(text.utf8).write(to: url)
            Issue.record(
                "Recorded the golden file engine-core-\(name).txt. Review it and run again.")
            return
        }
        #expect(String(decoding: saved, as: UTF8.self) == text, "golden engine-core-\(name).txt")
    }

    func account(
        _ label: String, kind: String = Kind.login, role: String = Role.pool
    ) -> Account {
        Account(
            label: label, kind: kind, role: role, email: "\(label)@example.com",
            expectedPlanTier: "max_20x", accountKey: "key-\(label)")
    }

    func reading(weekly: Double, five: Double?, resetDays: Double) -> Reading {
        let at = now.addingTimeInterval(-240)
        var windows = [
            WindowName.sevenDay: WindowReading(
                usedPercent: weekly, resetsAt: now.addingTimeInterval(resetDays * 86_400),
                readAt: at)
        ]
        if let five {
            windows[WindowName.fiveHour] = WindowReading(
                usedPercent: five, resetsAt: now.addingTimeInterval(9_000), readAt: at)
        }
        return Reading(readAt: at, windows: windows)
    }

    var accounts: [Account] {
        [
            account("main", role: Role.main), account("pool-a", kind: Kind.token),
            account("pool-b"), account("pool-c"), account("pool-d"),
        ]
    }

    var readings: [String: Reading] {
        [
            "main": reading(weekly: 22, five: 9, resetDays: 2),
            "pool-a": reading(weekly: 40, five: 30, resetDays: 1),
            "pool-b": reading(weekly: 95, five: 10, resetDays: 3),
            "pool-c": reading(weekly: 10, five: 99, resetDays: 5),
            // No reading for pool-d.
        ]
    }

    @Test func thePickAtAFixedNow() throws {
        let inputs = accounts.map { PickInput(account: $0, reading: readings[$0.label]) }
        for (name, model) in [("other", PickModel.other), ("fable", .fable), ("unknown", .unknown)]
        {
            let decision = Picker.decide(
                inputs: inputs, config: Config(accounts: accounts), model: model,
                openLeases: ["pool-a": 1], now: now)
            let candidates = decision.candidates.map {
                "\($0.label) \($0.eligible) \($0.reason)"
            }
            let chosen = decision.chosen.map { inputs[$0].account.label } ?? "none"
            check(
                "pick-\(name)",
                "chosen \(chosen)\nreason \(decision.reason)\n" + candidates.joined(separator: "\n")
                    + "\n")
        }
    }

    @Test func theStatusDocumentAtAFixedNow() throws {
        let built = StatusBuilder.build(
            config: Config(accounts: accounts), readings: readings, previous: CurrentFile(),
            observations: StatusObservations(), sessions: .empty, tokens: [:],
            launchExists: { _ in true }, launchUnchecked: { _ in false }, now: now,
            settingsFile: statusFileShown)
        let data = try StatusDocument.encoder().encode(built.document)
        check("status", String(decoding: data, as: UTF8.self) + "\n")
    }

    @Test func theStoredBytesOfAnAccountAndAReading() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var full = account("main", role: Role.main)
        full.reserve = .standard
        full.endsAt = "2026-12-01"
        full.endingSoon = true
        full.noLimit = ["five_hour"]
        full.fable = AccountFable(allowLaunches: false)
        let plain = try encoder.encode(account("pool-a", kind: Kind.token))
        let rich = try encoder.encode(full)
        check(
            "account",
            String(decoding: plain, as: UTF8.self) + "\n" + String(decoding: rich, as: UTF8.self)
                + "\n")
        var stored = reading(weekly: 22, five: 9, resetDays: 2)
        stored.tokenStamp = "stamp-1"
        let bytes = try Reading.encoder().encode(stored)
        check("reading", String(decoding: bytes, as: UTF8.self) + "\n")
        let config = try encoder.encode(Config(accounts: accounts))
        check("config", String(decoding: config, as: UTF8.self) + "\n")
    }
}
