import Foundation
import Testing

@testable import Core

/// `state/signin-notices.json`: the record of the sign-in end each label was last noticed for,
/// its place in the status rows, and what a rename, a sign-in change and a remove do to it.
@Suite(.localZone("UTC")) final class SignInNoticeRecordTests {
    /// Held so each test's home folder stays until the test ends.
    private var homes: [TestHome] = []

    static let day = 86_400.0
    let now = StatusBuilderTests.now

    func account(_ label: String = "main") -> Account {
        Account(
            label: label, kind: label == "main" ? Kind.login : Kind.token, role: Role.pool,
            email: "\(label)@example.com",
            expectedPlanTier: "max_20x", accountKey: "key-\(label)")
    }

    func home(_ labels: [String] = ["main"]) throws -> (TestHome, ToolContext) {
        let home = try TestHome()
        homes.append(home)
        let context = home.context
        try FileManager.default.createDirectory(
            at: context.dataRoot, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try ConfigStore(context: context).save(Config(accounts: labels.map { account($0) }))
        try HookRecord(context: context).record(.empty)
        return (home, context)
    }

    /// A check that leaves the label's earliest sign-in end `days` from the real clock.
    func check(_ context: ToolContext, _ label: String = "main", days: Double) throws {
        var observations = StatusObservations()
        let ends = Date().addingTimeInterval(days * Self.day)
        observations.auth[label] = AuthObservation(
            error: nil, planTier: "max_20x", loginExpiresAt: ends.addingTimeInterval(2 * Self.day),
            signedIn: true, signInEndsFirst: ends)
        _ = try StatusBuilder.rebuild(context: context, observations: observations)
    }

    func build(_ notices: [String: Date], days: Double = 2) -> AccountStatus {
        var observations = StatusObservations()
        observations.auth["main"] = AuthObservation(
            error: nil, planTier: "max_20x",
            loginExpiresAt: now.addingTimeInterval((days + 2) * Self.day), signedIn: true,
            signInEndsFirst: now.addingTimeInterval(days * Self.day))
        return StatusBuilder.build(
            config: Config(accounts: [account()]), readings: [:], previous: CurrentFile(),
            observations: observations, sessions: .empty, tokens: [:],
            launchExists: { _ in true }, now: now, notices: notices,
            settingsFile: statusFileShown
        ).document.accounts[0]
    }

    func json(_ row: AccountStatus) throws -> [String: Any] {
        let data = try StatusDocument.encoder().encode(row)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func file(_ context: ToolContext) -> String {
        let url = context.dataRoot.appendingPathComponent("state/signin-notices.json")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    // MARK: the record

    @Test func theRecordHoldsLabelsAndDatesOnlyAtModePrivate() throws {
        let (_, context) = try home(["main", "pool-a"])
        let end = Date(timeIntervalSince1970: 1_800_000_000.75)
        try SignInNoticeRecord(context: context).record(
            label: "pool-a", end: end, keeping: ["main", "pool-a"])
        let text = file(context)
        #expect(text.contains("\"pool-a\""))
        #expect(!text.contains("@") && !text.contains("/") && !text.contains("key-"), "\(text)")
        let url = context.dataRoot.appendingPathComponent("state/signin-notices.json")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
        #expect((mode as? NSNumber)?.intValue == 0o600)
        // Whole seconds, so what the status document encodes reads back equal.
        let back = SignInNoticeRecord(context: context).load()
        #expect(back["pool-a"] == Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test func aMissingOrDamagedFileReadsAsNoRecordAndAWriteRepairsIt() throws {
        let (_, context) = try home()
        let record = SignInNoticeRecord(context: context)
        #expect(record.load().isEmpty)
        let writer = NoFollowWriter(root: context.dataRoot)
        for bad in [
            "not json", "{\"schemaVersion\":2,\"notified\":{\"main\":\"2027-01-01T00:00:00Z\"}}",
            "",
        ] {
            try writer.put(
                Data(bad.utf8), folders: Layout.stateFolders, name: "signin-notices.json")
            #expect(record.load().isEmpty, "\(bad)")
        }
        try record.record(label: "main", end: now, keeping: ["main"])
        #expect(record.load()["main"] == now)
    }

    @Test func aRecordForALabelNoAccountHoldsIsDroppedWithTheNextWrite() throws {
        let (_, context) = try home()
        let record = SignInNoticeRecord(context: context)
        try record.record(label: "main", end: now, keeping: ["main", "gone"])
        try record.record(label: "gone", end: now, keeping: ["main", "gone"])
        #expect(Set(record.load().keys) == ["main", "gone"])
        try record.record(label: "main", end: now.addingTimeInterval(Self.day), keeping: ["main"])
        #expect(Set(record.load().keys) == ["main"])
    }

    @Test func recordingKeepsTheLaterEndInEitherOrder() throws {
        let (_, context) = try home()
        let record = SignInNoticeRecord(context: context)
        let older = now
        let newer = now.addingTimeInterval(Self.day)
        try record.record(label: "main", end: older, keeping: ["main"])
        try record.record(label: "main", end: newer, keeping: ["main"])
        #expect(record.load()["main"] == newer)
        try record.drop(label: "main")
        try record.record(label: "main", end: newer, keeping: ["main"])
        try record.record(label: "main", end: older, keeping: ["main"])
        #expect(record.load()["main"] == newer)
        // An older end still drops the entries of labels the registry no longer holds.
        try record.record(label: "gone", end: older, keeping: ["main", "gone"])
        try record.record(label: "main", end: older, keeping: ["main"])
        #expect(record.load() == ["main": newer])
    }

    @Test func dropAndMoveChangeOnlyTheNamedLabels() throws {
        let (_, context) = try home()
        let record = SignInNoticeRecord(context: context)
        let a = now
        let b = now.addingTimeInterval(Self.day)
        try record.record(label: "a", end: a, keeping: ["a", "b", "c"])
        try record.record(label: "b", end: b, keeping: ["a", "b", "c"])
        try record.move(from: "a", to: "c")
        #expect(record.load() == ["b": b, "c": a])
        // A move from a label with no entry clears what the new label held.
        try record.move(from: "a", to: "c")
        #expect(record.load() == ["b": b])
        try record.drop(label: "b")
        #expect(record.load().isEmpty)
        // Nothing to change writes nothing new.
        try record.drop(label: "b")
        #expect(record.load().isEmpty)
    }

    @Test func changingNothingWritesNoFile() throws {
        let (_, context) = try home()
        let record = SignInNoticeRecord(context: context)
        try record.drop(label: "main")
        try record.move(from: "main", to: "primary")
        #expect(file(context).isEmpty)
        try record.record(label: "main", end: now, keeping: ["main"])
        let written = file(context)
        try record.record(label: "main", end: now, keeping: ["main"])
        #expect(file(context) == written)
    }

    @Test func aLinkInPlaceOfTheFileIsNeverFollowed() throws {
        let (_, context) = try home()
        let outside = context.home.appendingPathComponent("outside.txt")
        try "keep".write(to: outside, atomically: true, encoding: .utf8)
        let state = context.dataRoot.appendingPathComponent("state")
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        let link = state.appendingPathComponent("signin-notices.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        #expect(throws: (any Error).self) {
            try SignInNoticeRecord(context: context).record(
                label: "main", end: now, keeping: ["main"])
        }
        #expect(try String(contentsOf: outside, encoding: .utf8) == "keep")
        #expect(SignInNoticeRecord(context: context).load().isEmpty)
    }

    // MARK: the status field

    @Test func theFieldHoldsTheRecordedEndOrNullAndIsAlwaysEncoded() throws {
        let ends = now.addingTimeInterval(2 * Self.day)
        let none = try json(build([:]))
        let sign = try #require(none["signIn"] as? [String: Any])
        #expect(sign.keys.contains("notifiedEndsAt") && sign["notifiedEndsAt"] is NSNull)
        let held = try #require(try json(build(["main": ends]))["signIn"] as? [String: Any])
        #expect(held["notifiedEndsAt"] as? String == "2026-11-11T21:10:00Z")
        // Another label's entry is not this row's.
        let other = try #require(try json(build(["pool-a": ends]))["signIn"] as? [String: Any])
        #expect(other["notifiedEndsAt"] is NSNull)
    }

    @Test func theFieldIsEncodedForEveryLevelAndNeverChangesTheOtherFields() throws {
        // Property: across ends from long past to far ahead, with and without a record, the key
        // is always present, equals the record, and the other signIn fields are the same.
        for days in stride(from: -20.0, through: 40.0, by: 0.5) {
            let bare = build([:], days: days)
            let ends = bare.signIn?.endsAt
            for notices in [[:], ["main": ends ?? now], ["main": now.addingTimeInterval(-9)]] {
                let row = build(notices, days: days)
                let sign = try #require(try json(row)["signIn"] as? [String: Any], "\(days)")
                #expect(sign.keys.contains("notifiedEndsAt"), "\(days)")
                #expect(row.signIn?.notifiedEndsAt == notices["main"], "\(days)")
                var plain = row.signIn
                plain?.notifiedEndsAt = nil
                #expect(plain == bare.signIn, "\(days)")
            }
        }
    }

    @Test func aRowWithNoSignInStaysNull() throws {
        let row = StatusBuilder.build(
            config: Config(accounts: [account()]), readings: [:], previous: CurrentFile(),
            observations: StatusObservations(), sessions: .empty, tokens: [:],
            launchExists: { _ in true }, now: now, notices: ["main": now],
            settingsFile: statusFileShown
        ).document.accounts[0]
        #expect(row.signIn == nil)
    }

    @Test func aRebuildReadsTheRecordFromTheDataFolder() throws {
        let (_, context) = try home()
        try check(context, days: 2)
        let first = try #require(try StatusBuilder.rebuild(context: context)).accounts[0]
        #expect(first.signIn?.notifiedEndsAt == nil)
        let end = try #require(first.signIn?.endsAt)
        try SignInNoticeRecord(context: context).record(label: "main", end: end, keeping: ["main"])
        let second = try #require(try StatusBuilder.rebuild(context: context)).accounts[0]
        #expect(second.signIn?.notifiedEndsAt == end)
        #expect(
            file(context).contains("\"main\"")
                && (try? String(
                    contentsOf: context.dataRoot.appendingPathComponent("state/status.json"),
                    encoding: .utf8))?.contains("\"notifiedEndsAt\" : \"") == true
        )
    }

    // MARK: the command's work

    @Test func markingRecordsTheGivenEndAndTheStatusShowsIt() throws {
        let (_, context) = try home()
        try check(context, days: 2)
        let seen = try #require(try StatusBuilder.rebuild(context: context)).accounts[0]
            .signIn?.endsAt
        let end = try SignInNoticeRecord.markNoticed(
            context: context, label: "main", endsAt: try #require(seen))
        let row = try #require(try StatusBuilder.rebuild(context: context)).accounts[0]
        #expect(row.signIn?.endsAt.map { SignInNoticeRecord.whole($0) } == end)
        #expect(row.signIn?.notifiedEndsAt == end)
    }

    @Test func markingRecordsTheGivenEndEvenWhenTheRowsEndHasChangedSince() throws {
        let (_, context) = try home()
        try check(context, days: 2)
        let seen = try #require(try StatusBuilder.rebuild(context: context)).accounts[0]
            .signIn?.endsAt
        // Signed in again between the notice and the record: the row shows a later end.
        try check(context, days: 40)
        let current = try #require(try StatusBuilder.rebuild(context: context)).accounts[0]
            .signIn?.endsAt
        let oldEnd = try #require(seen)
        #expect(try #require(current) > oldEnd)
        let noted = try SignInNoticeRecord.markNoticed(
            context: context, label: "main", endsAt: try #require(seen))
        #expect(noted == SignInNoticeRecord.whole(try #require(seen)))
        #expect(SignInNoticeRecord(context: context).load() == ["main": noted])
        let row = try #require(try StatusBuilder.rebuild(context: context)).accounts[0]
        #expect(row.signIn?.notifiedEndsAt == noted)
        #expect(row.signIn?.notifiedEndsAt != current.map { SignInNoticeRecord.whole($0) })
        // The next record replaces it, and the record keeps one entry.
        let later = try SignInNoticeRecord.markNoticed(
            context: context, label: "main", endsAt: try #require(current))
        #expect(later > noted)
        #expect(SignInNoticeRecord(context: context).load() == ["main": later])
    }

    /// The person signs in again with a sign-in that ends sooner than the one noticed before: the
    /// notice for the one the account has now is recorded, though its end is lower.
    @Test func markingTheCurrentSignInRecordsItsEndEvenBelowTheStoredOne() throws {
        let (_, context) = try home()
        try check(context, days: 40)
        let later = try #require(try StatusBuilder.rebuild(context: context)).accounts[0].signIn
        let laterKey = later.flatMap { $0.latestEndsAt ?? $0.endsAt }
        _ = try SignInNoticeRecord.markNoticed(
            context: context, label: "main", endsAt: try #require(laterKey))
        try check(context, days: 2)
        let current = try #require(try StatusBuilder.rebuild(context: context)).accounts[0].signIn
        let currentKey = current.flatMap { $0.latestEndsAt ?? $0.endsAt }
        let end = try #require(currentKey)
        let stored = try #require(laterKey)
        #expect(end < stored)
        let noted = try SignInNoticeRecord.markNoticed(
            context: context, label: "main", endsAt: end)
        #expect(SignInNoticeRecord(context: context).load() == ["main": noted])
        let row = try #require(try StatusBuilder.rebuild(context: context)).accounts[0]
        #expect(row.signIn?.notifiedEndsAt == noted)
    }

    @Test func markingAnUnknownLabelThrowsAndRecordsNothing() throws {
        let (_, context) = try home(["main", "pool-a"])
        try check(context, days: 2)
        do {
            _ = try SignInNoticeRecord.markNoticed(
                context: context, label: "nobody", endsAt: now)
            Issue.record("an unknown label was recorded")
        } catch let error as ToolError {
            #expect(error.message == Messages.noAccountLabelled("nobody"))
        }
        #expect(SignInNoticeRecord(context: context).load().isEmpty)
        #expect(file(context).isEmpty)
    }

    @Test func theEndsAtTextReadsAsTheInstantStatusWritesAndNothingElse() {
        let whole = SignInNoticeRecord.parseEndsAt("2027-01-07T02:29:01Z")
        #expect(whole == Date(timeIntervalSince1970: 1_799_288_941))
        let fraction = SignInNoticeRecord.parseEndsAt("2027-01-07T02:29:01.365Z")
        #expect(fraction.map { SignInNoticeRecord.whole($0) } == whole)
        for bad in [
            "", " ", "2027-01-07", "2027-01-07T02:29", "soon", "1799288941", "2027-13-01T00:00:00Z",
        ] {
            #expect(SignInNoticeRecord.parseEndsAt(bad) == nil, "\(bad)")
        }
    }

    // MARK: rename, sign-in change and remove

    @Test func aRenameCarriesTheEntryToTheNewLabel() throws {
        let (_, context) = try home()
        let end = now
        try SignInNoticeRecord(context: context).record(label: "main", end: end, keeping: ["main"])
        _ = try TokenAccounts.changeAccount(context: context, label: "main") { config in
            config.accounts[0].label = "primary"
        }
        #expect(SignInNoticeRecord(context: context).load() == ["primary": end])
    }

    @Test func aRefusedRenameLeavesTheEntryWhereItWas() throws {
        let (_, context) = try home(["main", "pool-a"])
        try SignInNoticeRecord(context: context).record(
            label: "main", end: now, keeping: ["main", "pool-a"])
        #expect(throws: (any Error).self) {
            _ = try TokenAccounts.changeAccount(context: context, label: "main") { config in
                config.accounts[0].label = "pool-a"
            }
        }
        #expect(SignInNoticeRecord(context: context).load() == ["main": now])
    }

    @Test func aNewSignInDropsTheEntryEvenWithTheLabelKept() throws {
        let (_, context) = try home()
        try SignInNoticeRecord(context: context).record(label: "main", end: now, keeping: ["main"])
        _ = try TokenAccounts.changeAccount(context: context, label: "main") { config in
            config.accounts[0].email = "other@example.com"
        }
        #expect(SignInNoticeRecord(context: context).load().isEmpty)
    }

    @Test func aRenameWithANewSignInDropsTheOldEntryAndMakesNoNewOne() throws {
        let (_, context) = try home()
        try SignInNoticeRecord(context: context).record(label: "main", end: now, keeping: ["main"])
        _ = try TokenAccounts.changeAccount(context: context, label: "main") { config in
            config.accounts[0].label = "primary"
            config.accounts[0].email = "other@example.com"
        }
        #expect(SignInNoticeRecord(context: context).load().isEmpty)
    }

    @Test func anEditThatKeepsTheSignInKeepsTheEntry() throws {
        let (_, context) = try home()
        try SignInNoticeRecord(context: context).record(label: "main", end: now, keeping: ["main"])
        _ = try TokenAccounts.changeAccount(context: context, label: "main") { config in
            config.accounts[0].expectedPlanTier = "max_5x"
        }
        #expect(SignInNoticeRecord(context: context).load() == ["main": now])
    }

    @Test func aRemoveDropsTheEntryAndKeepsTheOthers() throws {
        let (_, context) = try home(["main", "pool-a"])
        let record = SignInNoticeRecord(context: context)
        try record.record(label: "main", end: now, keeping: ["main", "pool-a"])
        try record.record(
            label: "pool-a", end: now.addingTimeInterval(Self.day), keeping: ["main", "pool-a"])
        let config = try ConfigStore(context: context).loadRequired()
        _ = try TokenAccounts.removeAccount(context: context, label: "pool-a", config: config)
        #expect(record.load() == ["main": now])
    }
}
