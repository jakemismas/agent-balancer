import Foundation
import Testing

@testable import Core

/// The advice start time and the last-line check of the status rebuild follow the account key, so
/// a rename of a login account keeps both.
@Suite struct NoLimitRenameFollowTests {
    let now = StatusBuilderTests.now
    let from = StatusBuilderTests.now.addingTimeInterval(-5 * 86_400)

    func entry(key: String, from: Date?) -> CurrentEntry {
        var e = CurrentEntry(
            accountKey: key, state: "ok", code: nil, since: now, endedByPlan: false)
        e.adviceFrom = from
        return e
    }

    func login(_ label: String, key: String) -> Account {
        Account(label: label, kind: Kind.login, role: Role.main, accountKey: key)
    }

    func advice(for account: Account, previous: [String: CurrentEntry], in config: Config)
        -> Date?
    {
        var file = CurrentFile()
        file.accounts = previous
        return StatusBuilder.adviceFrom(
            account: account, previous: file, config: config, observations: StatusObservations(),
            reading: nil, now: now)
    }

    @Test func theAdviceStartFollowsTheKeyAfterARename() {
        let renamed = login("new", key: "key-a")
        let config = Config(accounts: [renamed])
        let kept = advice(
            for: renamed, previous: ["old": entry(key: "key-a", from: from)], in: config)
        #expect(kept == from)
    }

    @Test func aLabelAnotherAccountUsedBeforeKeepsItsOwnDate() {
        // "old" is now another account, with another key: it takes no date from the account that
        // was renamed away, and the renamed account takes the date of its own key.
        let other = login("old", key: "key-b")
        let renamed = login("new", key: "key-a")
        let config = Config(accounts: [other, renamed])
        let previous = ["old": entry(key: "key-a", from: from)]
        #expect(advice(for: other, previous: previous, in: config) == nil)
        #expect(advice(for: renamed, previous: previous, in: config) == from)
        // Both labels in the old file with their own keys and dates stay apart.
        let later = from.addingTimeInterval(3_600)
        let both = [
            "old": entry(key: "key-b", from: later), "gone": entry(key: "key-a", from: from),
        ]
        #expect(advice(for: other, previous: both, in: config) == later)
        #expect(advice(for: renamed, previous: both, in: config) == from)
    }

    @Test func twoAccountsOfOneKeyTakeNothingFromEachOther() {
        let a = login("a", key: "key-a")
        let b = login("b", key: "key-a")
        let config = Config(accounts: [a, b])
        #expect(
            advice(for: b, previous: ["a": entry(key: "key-a", from: from)], in: config) == nil)
    }

    func line(_ key: String, ago: TimeInterval, five: Bool) -> HistoryLine {
        HistoryLine(
            accountKey: key, at: now.addingTimeInterval(-ago), source: ReadingSource.probe,
            state: "ok", weekly: HistoryWindow(usedPercent: 10, resetsAt: nil),
            fiveHour: five ? HistoryWindow(usedPercent: 3, resetsAt: nil) : nil, fable: nil)
    }

    @Test func theLastLineCheckFollowsTheKeyAfterARename() throws {
        let t = try TestHome()
        let history = ReadingHistory(context: t.context)
        _ = try history.append(line("key-a", ago: 3_600, five: false), label: "old")
        let renamed = login("new", key: "key-a")
        #expect(StatusBuilder.lastLineHadNoWindow(account: renamed, context: t.context))
        // A newer line with a window under the new label is the last one.
        _ = try history.append(line("key-a", ago: 60, five: true), label: "new")
        #expect(!StatusBuilder.lastLineHadNoWindow(account: renamed, context: t.context))
    }

    @Test func theLastLineCheckIgnoresOtherKeysAndOtherKinds() throws {
        let t = try TestHome()
        let history = ReadingHistory(context: t.context)
        _ = try history.append(line("key-b", ago: 3_600, five: false), label: "old")
        #expect(
            !StatusBuilder.lastLineHadNoWindow(
                account: login("new", key: "key-a"), context: t.context))
        _ = try history.append(line("key-a", ago: 3_600, five: false), label: "old")
        var folder = login("new", key: "key-a")
        folder.kind = Kind.folder
        #expect(!StatusBuilder.lastLineHadNoWindow(account: folder, context: t.context))
    }
}
