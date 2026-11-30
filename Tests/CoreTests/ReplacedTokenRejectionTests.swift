import Foundation
import Testing

@testable import Core

/// A probe's rejection is tied to the token file the label had when it was recorded, and a stored
/// reading to the token file its probe ran with, so a reading made with a later token ends the
/// rejection of an earlier one whatever the clock read, and nothing else the stamps say does.
@Suite struct ReplacedTokenRejectionTests {
    let lab = Account(label: "lab", kind: Kind.token, role: Role.pool)
    let rejection = Issue(.loginRejected, .error, "Login rejected.")
    let old = "11-1700000000-1-1700000005-1"
    let new = "12-1700000100-2-1700000105-2"
    /// A reading stored while the clock ran an hour ahead dated the rejections here.
    let ahead = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 3600)

    func rejected(stamp: String?) -> CurrentEntry {
        var entry = CurrentEntry(
            accountKey: lab.accountKey, state: "error", code: "login_rejected", since: Date(),
            endedByPlan: false)
        entry.probeError = IssueRecord(Issue(.loginRejected, .error, "Login rejected."))
        entry.lastReadingAt = ahead
        entry.rejectedTokenStamp = stamp
        return entry
    }

    /// `entry` once a rebuild that read a stored reading dated now folds `probe`.
    func folded(
        _ entry: CurrentEntry, probe: ProbeObservation? = nil, token: Transitions.TokenSeen
    ) -> CurrentEntry {
        Transitions.observed(
            entry, account: lab, auth: nil, probe: probe, storedReadAt: Date(), token: token,
            now: Date())
    }

    @Test func aReadingMadeWithTheTokenNowEndsARejectionOfAnEarlierToken() {
        let worked = Transitions.TokenSeen(stamp: new, worked: true)
        let ended = folded(rejected(stamp: old), token: worked)
        #expect(ended.probeError == nil && ended.rejectedTokenStamp == nil)
        // No reading of the token now, a rejection of the token now, or of a token not known, such
        // as one whose stamp has the earlier shape, without the change time.
        let cases: [(String?, Transitions.TokenSeen)] = [
            (old, Transitions.TokenSeen(stamp: new, worked: false)), (new, worked), (nil, worked),
            ("not a stamp", worked), (old, Transitions.TokenSeen(stamp: nil, worked: true)),
            ("11-1700000000-1", worked),
        ]
        for (stamp, token) in cases {
            let kept = folded(rejected(stamp: stamp), token: token)
            #expect(kept.probeError?.code == "login_rejected", "\(String(describing: stamp))")
        }
    }

    @Test func aReadingCountsOnlyForTheTokenItWasMadeWith() {
        var reading = Reading(readAt: Date())
        #expect(!Transitions.TokenSeen(stamp: new, reading: reading).worked)
        reading.tokenStamp = old
        // Made before the token file last changed, by a save or anything else.
        #expect(!Transitions.TokenSeen(stamp: new, reading: reading).worked)
        #expect(!Transitions.TokenSeen(stamp: nil, reading: reading).worked)
        #expect(!Transitions.TokenSeen(stamp: new, reading: nil).worked)
        reading.tokenStamp = new
        #expect(Transitions.TokenSeen(stamp: new, reading: reading).worked)
    }

    @Test func aRejectionOfTheTokenNowStandsWhateverJoinsIt() {
        let worked = Transitions.TokenSeen(stamp: new, worked: true)
        // A late rejection of the earlier token, folded over one of the token now.
        let late = ProbeObservation(error: rejection, tokenStamp: old)
        let kept = folded(rejected(stamp: new), probe: late, token: worked)
        #expect(kept.probeError?.code == "login_rejected" && kept.rejectedTokenStamp == new)
        // A rejection of the token now, or of one not known, folded over one of the earlier token.
        for found in [new, nil] {
            let probe = ProbeObservation(error: rejection, tokenStamp: found)
            let now = folded(rejected(stamp: old), probe: probe, token: worked)
            #expect(now.probeError?.code == "login_rejected", "\(String(describing: found))")
            #expect(now.rejectedTokenStamp == new, "\(String(describing: found))")
        }
        // The late rejection of the earlier token alone is over at once.
        var clear = rejected(stamp: nil)
        clear.probeError = nil
        #expect(folded(clear, probe: late, token: worked).probeError == nil)
    }

    @Test func aRejectionWhoseProbeStampIsNotKnownIsCountedAsOfTheTokenNow() {
        var clear = rejected(stamp: nil)
        clear.probeError = nil
        let probe = ProbeObservation(error: rejection, tokenStamp: nil)
        let found = folded(
            clear, probe: probe, token: Transitions.TokenSeen(stamp: new, worked: true))
        #expect(found.probeError?.code == "login_rejected" && found.rejectedTokenStamp == new)
    }

    @Test func aTokenFilesStampIsItsNumberAndBothItsTimesToTheNanosecond() throws {
        let t = try TestHome()
        try NoFollowWriter(root: t.context.dataRoot).put(
            Data("{}\n".utf8), folders: TokenPaths.folders, name: "lab.json")
        let path = try TokenPaths.fileURL(context: t.context, label: "lab").path
        // Two modification times in one second, so only their nanoseconds tell them apart.
        for nanoseconds in [100_000_001, 900_000_009] {
            let times = [
                timespec(tv_sec: 1_700_000_000, tv_nsec: nanoseconds),
                timespec(tv_sec: 1_700_000_000, tv_nsec: nanoseconds),
            ]
            try #require(utimensat(AT_FDCWD, path, times, AT_SYMLINK_NOFOLLOW) == 0)
            var st = stat()
            try #require(lstat(path, &st) == 0)
            let stamp = try TokenPaths.facts(context: t.context, label: "lab").stamp
            let changed = "\(st.st_ctimespec.tv_sec)-\(st.st_ctimespec.tv_nsec)"
            #expect(stamp == "\(st.st_ino)-1700000000-\(nanoseconds)-\(changed)")
            #expect(TokenPaths.isStamp(stamp))
        }
    }

    /// A home whose config holds lab, with `records` as the durable rejections and, when given,
    /// `previous` as lab's entry in `state/current.json`.
    func home(_ records: [String: StatusBuilder.RejectionRecord], previous: CurrentEntry?)
        throws -> TestHome
    {
        let t = try TestHome()
        try ConfigStore(context: t.context).save(Config(accounts: [lab]))
        let writer = NoFollowWriter(root: t.context.dataRoot)
        if let previous {
            var file = CurrentFile()
            file.accounts["lab"] = previous
            try writer.put(
                try EventLog.encoder().encode(file), folders: Layout.stateFolders,
                name: StatusBuilder.currentName)
        }
        var rejections = StatusBuilder.RejectionsFile()
        rejections.tokens = records
        try writer.put(
            try EventLog.encoder().encode(rejections), folders: Layout.stateFolders,
            name: StatusBuilder.rejectionsName)
        return t
    }

    func record(_ t: TestHome) -> StatusBuilder.RejectionRecord? {
        StatusBuilder.loadRecords(
            NoFollowReader(root: t.context.dataRoot), name: StatusBuilder.rejectionsName
        ).file.tokens["lab"]
    }

    /// Records what a rebuild whose entry for lab shows no rejection writes.
    func recordCleared(_ t: TestHome, token: Transitions.TokenSeen) {
        var current = CurrentFile()
        current.accounts["lab"] = CurrentEntry(
            accountKey: lab.accountKey, state: "ok", code: nil, since: Date(), endedByPlan: false)
        StatusBuilder.recordRejections(
            context: t.context, config: Config(accounts: [lab]), current: current,
            observations: StatusObservations(), seen: ["lab": token])
    }

    @Test func aDurableRejectionEndsOnlyWithAReadingOfALaterToken() throws {
        let worked = Transitions.TokenSeen(stamp: new, worked: true)
        // With no `state/current.json`, the stamps alone end the earlier token's record.
        let t = try home(
            ["lab": .init(accountKey: lab.accountKey, at: ahead, tokenStamp: old)], previous: nil)
        recordCleared(t, token: worked)
        #expect(record(t) == nil)
        // Without a reading of the token now, it stands.
        let u = try home(
            ["lab": .init(accountKey: lab.accountKey, at: ahead, tokenStamp: old)], previous: nil)
        recordCleared(u, token: Transitions.TokenSeen(stamp: new, worked: false))
        #expect(record(u)?.tokenStamp == old)
        // A record of the token now stands, though the last rebuild showed the earlier token's
        // rejection at the same time and this one ended it.
        let v = try home(
            ["lab": .init(accountKey: lab.accountKey, at: ahead, tokenStamp: new)],
            previous: rejected(stamp: old))
        recordCleared(v, token: worked)
        #expect(record(v)?.tokenStamp == new)
        // A record of that same token goes with that rejection, as before.
        let w = try home(
            ["lab": .init(accountKey: lab.accountKey, at: ahead, tokenStamp: old)],
            previous: rejected(stamp: old))
        recordCleared(w, token: Transitions.TokenSeen(stamp: new, worked: false))
        #expect(record(w) == nil)
    }

    @Test func aRebuildGivesADurableRecordTheStampOfTheRejectionItRecords() throws {
        let worked = Transitions.TokenSeen(stamp: new, worked: true)
        let t = try home(
            ["lab": .init(accountKey: lab.accountKey, at: ahead, tokenStamp: old)],
            previous: rejected(stamp: old))
        // A rejection of the token now at the record's time, as when `refresh` could not keep it.
        var current = CurrentFile()
        current.accounts["lab"] = rejected(stamp: new)
        StatusBuilder.recordRejections(
            context: t.context, config: Config(accounts: [lab]), current: current,
            observations: StatusObservations(), seen: ["lab": worked])
        #expect(record(t) == .init(accountKey: lab.accountKey, at: ahead, tokenStamp: new))
        // Once `state/current.json` is lost, the reading of the token now ends nothing.
        try NoFollowWriter(root: t.context.dataRoot).put(
            Data("not a record\n".utf8), folders: Layout.stateFolders,
            name: StatusBuilder.currentName)
        recordCleared(t, token: worked)
        #expect(StatusBuilder.probeRejection(context: t.context, account: lab) != nil)
    }

    @Test func aKeptRejectionIsForTheTokenItsProbeRanWith() throws {
        let t = try home(
            ["lab": .init(accountKey: lab.accountKey, at: ahead, tokenStamp: old)], previous: nil)
        #expect(StatusBuilder.keepRejection(context: t.context, account: lab, tokenStamp: new))
        // Never dated earlier than the record it joins.
        #expect(record(t) == .init(accountKey: lab.accountKey, at: ahead, tokenStamp: new))
    }

    @Test func aRebuildLeavesADurableFileItCannotReadAsItIs() throws {
        let files = [
            Data("not a record\n".utf8), Data("{\"schemaVersion\":2,\"tokens\":{}}\n".utf8),
        ]
        for bytes in files {
            let t = try TestHome()
            try ConfigStore(context: t.context).save(Config(accounts: [lab]))
            let writer = NoFollowWriter(root: t.context.dataRoot)
            try writer.put(bytes, folders: Layout.stateFolders, name: StatusBuilder.rejectionsName)
            // A probe finds lab's token rejected.
            let probe = ProbeObservation(error: rejection, tokenStamp: new)
            try StatusBuilder.rebuild(
                context: t.context, observations: StatusObservations(probe: ["lab": probe]))
            let kept = try NoFollowReader(root: t.context.dataRoot).read(
                folders: Layout.stateFolders, name: StatusBuilder.rejectionsName)
            #expect(kept == bytes)
            #expect(StatusBuilder.tokenRejectionsUnreadable(context: t.context))
            let found = StatusBuilder.probeRejection(context: t.context, account: lab)
            #expect(found == .distantFuture)
        }
    }
}
