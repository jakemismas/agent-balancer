import Foundation
import Testing

@testable import Core

@MainActor final class RecordingNotifier: SignInNotifier {
    var delivered: [SignInNotice] = []
    func deliver(_ notice: SignInNotice) { delivered.append(notice) }
}

@Suite(.localZone("America/Los_Angeles")) @MainActor struct SignInNoticeTests {
    typealias F = SignInFixtures

    static func center() -> (SignInNoticeCenter, RecordingNotifier) {
        let notifier = RecordingNotifier()
        return (SignInNoticeCenter(notifier: notifier), notifier)
    }

    nonisolated static let levels = ["ok", "notice", "warning", "error"]
    nonisolated static let end = "2027-01-04T00:00:00Z"
    nonisolated static let later = "2027-12-30T00:00:00Z"

    @Test(arguments: levels)
    func onlyAWarningOrAnErrorPostsANotice(level: String) {
        let (center, notifier) = Self.center()
        let fresh = center.process(F.status([F.account(level: level)]))
        let posts = level == "warning" || level == "error"
        #expect(notifier.delivered.count == (posts ? 1 : 0))
        #expect(fresh == (posts ? ["main"] : []))
    }

    @Test func anAccountWithNoSignInPostsNothing() {
        let (center, notifier) = Self.center()
        #expect(center.process(F.status([F.account(level: nil)])).isEmpty)
        #expect(notifier.delivered.isEmpty)
    }

    @Test func theNoticeNamesTheAccountAndTheEndAndTheCommand() throws {
        let (center, notifier) = Self.center()
        _ = center.process(
            F.status([
                F.account(
                    label: "spare-a", kind: "folder", level: "warning",
                    command: "agent-balancer login spare-a")
            ]))
        let notice = try #require(notifier.delivered.first)
        #expect(notice.title == "spare-a sign-in ends soon")
        #expect(notice.body == "Ends Jan 3. Run: agent-balancer login spare-a")
        #expect(notice.account == "spare-a")
    }

    @Test func anErrorNoticeSaysItEndedAndUsesTheLaterEnd() throws {
        let json = """
            { "label": "main", "role": "main", "kind": "login", "state": "ok",
              "signIn": { "endsAt": "2027-01-04T00:00:00Z", "latestEndsAt": "2027-01-07T02:29:01Z",
                "endsSource": "auth-text", "level": "error", "command": "claude auth login" } }
            """
        let (center, notifier) = Self.center()
        _ = center.process(F.status([json]))
        let notice = try #require(notifier.delivered.first)
        #expect(notice.title == "main sign-in has ended")
        #expect(notice.body == "Ended Jan 6. Run: claude auth login")
    }

    @Test func aCommandThisAppDoesNotAcceptIsLeftOutOfTheNotice() throws {
        let (center, notifier) = Self.center()
        _ = center.process(F.status([F.account(level: "warning", command: "rm -rf /")]))
        let notice = try #require(notifier.delivered.first)
        #expect(notice.body == "Ends Jan 3.")
    }

    @Test func noNoticeCarriesAnEmailAPathOrAToken() throws {
        let json = """
            { "label": "main", "email": "who@example.com", "role": "main", "kind": "folder",
              "configDir": "/Users/someone/.agent-balancer/accounts/main/.claude",
              "state": "ok", "signIn": { "endsAt": "2027-01-04T00:00:00Z", "latestEndsAt": null,
                "endsSource": "auth-text", "level": "warning",
                "command": "agent-balancer login main" } }
            """
        let (center, notifier) = Self.center()
        _ = center.process(F.status([json]))
        let notice = try #require(notifier.delivered.first)
        let text = notice.title + " " + notice.body
        for banned in ["@", "/Users", ".claude", "sk-ant", "example.com"] {
            #expect(!text.contains(banned), "\(banned)")
        }
    }

    @Test func theToolsRecordDecidesWhatIsDue() {
        // notifiedEndsAt: none, the same end, an older end.
        for (notified, posts) in [(nil, true), (Self.end, false), ("2026-06-01T00:00:00Z", true)]
            as [(String?, Bool)]
        {
            let (center, notifier) = Self.center()
            _ = center.process(F.status([F.account(level: "warning", notified: notified)]))
            #expect(notifier.delivered.count == (posts ? 1 : 0), "\(notified ?? "nil")")
        }
    }

    @Test func oneNoticePerEndInThisProcessWhateverTheLevel() {
        let (center, notifier) = Self.center()
        for _ in 0..<5 { _ = center.process(F.status([F.account(level: "warning")])) }
        #expect(notifier.delivered.count == 1)
        _ = center.process(F.status([F.account(level: "error")]))
        _ = center.process(F.status([F.account(level: "notice")]))
        _ = center.process(F.status([F.account(level: "warning")]))
        #expect(notifier.delivered.count == 1)
        // Signed in again: a new end posts once more.
        let again = F.status([F.account(level: "warning", endsAt: Self.later)])
        _ = center.process(again)
        _ = center.process(again)
        #expect(notifier.delivered.count == 2)
    }

    @Test func eachAccountHasItsOwnEntry() {
        let (center, notifier) = Self.center()
        let both = F.status([
            F.account(label: "a", level: "warning"), F.account(label: "b", level: "error"),
        ])
        #expect(center.process(both) == ["a", "b"])
        #expect(center.process(both).isEmpty)
        let next = F.status([
            F.account(label: "a", level: "warning"),
            F.account(label: "b", level: "warning", endsAt: "2028-01-01T00:00:00Z"),
        ])
        #expect(center.process(next) == ["b"])
        #expect(notifier.delivered.map(\.account) == ["a", "b", "b"])
    }

    @Test func aRemovedAccountsPendingNoticeIsDropped() {
        let (center, _) = Self.center()
        _ = center.process(
            F.status([
                F.account(label: "a", level: "warning"), F.account(label: "b", level: "warning"),
            ]))
        #expect(center.pending.keys.sorted() == ["a", "b"])
        _ = center.process(F.status([F.account(label: "a", level: "warning")]))
        #expect(center.pending.keys.sorted() == ["a"])
        _ = center.process(F.status([]))
        #expect(center.pending.isEmpty)
    }

    @Test func aPostedNoticeWaitsAsPendingUntilTheToolRecordsIt() {
        let (center, _) = Self.center()
        let snapshot = F.status([F.account(level: "warning")])
        _ = center.process(snapshot)
        #expect(center.pending.keys.sorted() == ["main"])
        _ = center.process(snapshot)
        #expect(center.pending.keys.sorted() == ["main"])
        // A record for another end leaves the entry; the one for its own end clears it.
        center.recorded("main", end: ISO8601DateFormatter().date(from: Self.later)!)
        #expect(center.pending.keys.sorted() == ["main"])
        center.recorded("main", end: ISO8601DateFormatter().date(from: Self.end)!)
        #expect(center.pending.isEmpty)
    }

    @Test func aPendingEntryFollowsTheStatus() {
        let first = F.status([F.account(level: "warning")])
        let laterDate = ISO8601DateFormatter().date(from: Self.later)!
        // The tool's record shows the end: nothing waits any more.
        var (center, _) = Self.center()
        _ = center.process(first)
        _ = center.process(F.status([F.account(level: "warning", notified: Self.end)]))
        #expect(center.pending.isEmpty)
        // A new end that is already past 14 days away: the old entry goes.
        (center, _) = Self.center()
        _ = center.process(first)
        _ = center.process(F.status([F.account(level: "ok", endsAt: Self.later)]))
        #expect(center.pending.isEmpty)
        // A new end that warns: the old entry goes and the new one waits.
        (center, _) = Self.center()
        _ = center.process(first)
        _ = center.process(F.status([F.account(level: "warning", endsAt: Self.later)]))
        #expect(center.pending == ["main": laterDate])
        // No row for the account: it was removed, so the entry goes.
        (center, _) = Self.center()
        _ = center.process(first)
        _ = center.process(F.status([]))
        #expect(center.pending.isEmpty)
    }

    @Test func aLabelTheToolWouldNotAcceptPostsNothing() {
        let (center, notifier) = Self.center()
        #expect(center.process(F.status([F.account(label: "Bad Label", level: "warning")])).isEmpty)
        #expect(notifier.delivered.isEmpty)
    }

    @Test func theRuleIsAGridOverLevelEndAndTheToolsRecordAndThisProcessesPosts() {
        let ends = [Self.end, "2027-02-01T00:00:00Z"]
        let parse = { (t: String) in ISO8601DateFormatter().date(from: t)! }
        for level in Self.levels {
            for end in ends {
                for notified in [nil] + (ends.map { Optional($0) }) {
                    for alreadyPosted in [false, true] {
                        let snapshot = F.status([
                            F.account(level: level, endsAt: end, notified: notified)
                        ])
                        let posted: Set<PostedNotice> =
                            alreadyPosted ? [PostedNotice(account: "main", endsAt: parse(end))] : []
                        let due = SignInNotices.due(snapshot, posted: posted)
                        let expected =
                            (level == "warning" || level == "error") && notified != end
                            && !alreadyPosted
                        #expect(
                            due.count == (expected ? 1 : 0),
                            "\(level) \(end) \(notified ?? "-") \(alreadyPosted)")
                    }
                }
            }
        }
    }

    // The one sign-in of the notice key tests: Claude Code's `--text` gives the earlier end,
    // `--json` the later one. A failed `--text` read leaves only the later one, as endsAt.
    nonisolated static let earlier = "2027-01-04T00:00:00Z"
    nonisolated static let json = "2027-01-07T02:29:01Z"
    nonisolated static let nextJson = "2028-01-07T02:29:01Z"

    static func read(
        _ textWorked: Bool, level: String = "warning", json: String = SignInNoticeTests.json,
        earlier: String = SignInNoticeTests.earlier, notified: String? = nil
    ) -> String {
        textWorked
            ? F.account(
                level: level, endsAt: earlier, notified: notified, latest: json,
                source: "auth-text")
            : F.account(level: level, endsAt: json, notified: notified, source: "auth-json")
    }

    @Test func theNoticeKeyIsTheLaterEndOrTheOnlyEnd() throws {
        let both = try #require(F.status([Self.read(true)]).accounts[0].signIn)
        let fallback = try #require(F.status([Self.read(false)]).accounts[0].signIn)
        let only = try #require(F.status([F.account(level: "warning")]).accounts[0].signIn)
        let parse = { (t: String) in ISO8601DateFormatter().date(from: t)! }
        #expect(both.noticeKey == parse(Self.json))
        #expect(fallback.noticeKey == parse(Self.json))
        #expect(only.noticeKey == parse(Self.end))
    }

    @Test func aFailedTextReadAndItsReturnNeverPostASecondNoticeForOneSignIn() {
        let (center, notifier) = Self.center()
        // text worked, then failed, then worked again, over many reads
        for worked in [true, false, false, true, false, true, true] {
            _ = center.process(F.status([Self.read(worked)]))
        }
        #expect(notifier.delivered.count == 1)
        #expect(center.pending.count == 1)
        // The reverse start: the read fails first.
        let (other, otherNotifier) = Self.center()
        for worked in [false, true, false] { _ = other.process(F.status([Self.read(worked)])) }
        #expect(otherNotifier.delivered.count == 1)
    }

    @Test func theToolsRecordHoldsForBothReadsOfOneSignInAndNewProcesses() {
        let record = Self.json
        for worked in [true, false] {
            let (center, notifier) = Self.center()
            _ = center.process(F.status([Self.read(worked, notified: record)]))
            #expect(notifier.delivered.isEmpty, "worked \(worked)")
            #expect(center.pending.isEmpty)
        }
    }

    @Test func aNewSignInPostsWhicheverWayItsEndIsRead() {
        for oldWorked in [true, false] {
            for newWorked in [true, false] {
                let (center, notifier) = Self.center()
                _ = center.process(F.status([Self.read(oldWorked)]))
                // The tool's record holds the old sign-in; the new one has a later end.
                let next = Self.read(
                    newWorked, json: Self.nextJson, earlier: "2028-01-04T00:00:00Z",
                    notified: Self.json)
                _ = center.process(F.status([next]))
                #expect(notifier.delivered.count == 2, "\(oldWorked) \(newWorked)")
                let key = ISO8601DateFormatter().date(from: Self.nextJson)!
                #expect(center.pending["main"] == key)
            }
        }
    }

    @Test func theKeyRuleOverAGridOfReadsRecordsLevelsAndPosts() {
        let parse = { (t: String) in ISO8601DateFormatter().date(from: t)! }
        let records: [String?] = [
            nil, Self.json, Self.earlier, Self.nextJson, "2026-01-01T00:00:00Z",
        ]
        for worked in [true, false] {
            for level in Self.levels {
                for notified in records {
                    for postedFor in [nil, Self.json, Self.earlier, Self.nextJson] as [String?] {
                        let snapshot = F.status([
                            Self.read(worked, level: level, notified: notified)
                        ])
                        let posted: Set<PostedNotice> =
                            postedFor.map { [PostedNotice(account: "main", endsAt: parse($0))] }
                            ?? []
                        let due = SignInNotices.due(snapshot, posted: posted)
                        // Only a record or a post for the notice key (the later end) holds a
                        // notice back; any other value leaves the rule notifying.
                        let held = notified == Self.json || postedFor == Self.json
                        let expected = (level == "warning" || level == "error") && !held
                        #expect(
                            due.count == (expected ? 1 : 0),
                            "\(worked) \(level) \(notified ?? "-") \(postedFor ?? "-")")
                        #expect(due.first.map { $0.endsAt } == (expected ? parse(Self.json) : nil))
                    }
                }
            }
        }
    }

    @Test func aMalformedRecordFieldReadsAsNoRecordAndTheSignInStillLoads() throws {
        let json = """
            { "label": "main", "role": "main", "kind": "login", "state": "ok",
              "signIn": { "endsAt": "2027-01-04T00:00:00Z", "latestEndsAt": null,
                "endsSource": "auth-text", "level": "warning", "command": "claude auth login",
                "notifiedEndsAt": 7 } }
            """
        let sign = try #require(F.status([json]).accounts[0].signIn)
        #expect(sign.notifiedEndsAt == nil)
        #expect(sign.level == "warning")
    }
}
