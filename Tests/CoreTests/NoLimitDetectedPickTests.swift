import Foundation
import Testing

@testable import Core

/// A pool account whose readings show no 5-hour limit ranks by its weekly reset, in `pick` and in
/// the status `next`, with the same answer.
@Suite struct NoLimitDetectedPickTests {
    static let day: TimeInterval = 86_400

    /// Pool token accounts with fresh readings. `a` has no 5-hour window and resets in 2 days,
    /// `b` resets in 3 days and `c` in 1 day, both with a window.
    func setUp(
        main: Bool = false, tune: (inout Config) -> Void = { _ in }
    ) throws -> (TestHome, PickService, Date) {
        let t = try TestHome()
        try t.installFake()
        try t.fakeFixture(auth: "logged_in")
        try t.fakeProbe("ok.jsonl")
        var accounts = ["pool-a", "pool-b", "pool-c"].map {
            Account(
                label: $0, kind: Kind.token, role: Role.pool, accountKey: "key-" + $0)
        }
        if main { accounts[0].role = Role.main }
        var config = Config(accounts: accounts)
        config.fable.probe = false
        tune(&config)
        let context = t.context
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        let now = Date()
        for (label, resets, five) in [
            ("pool-a", 2.0, false), ("pool-b", 3.0, true), ("pool-c", 1.0, true),
        ] {
            _ = try t.makeTokenFile(label: label, secret: Canaries.oauth())
            var windows = [
                WindowName.sevenDay: WindowReading(
                    usedPercent: 40, resetsAt: now.addingTimeInterval(resets * Self.day),
                    readAt: now)
            ]
            if five {
                windows[WindowName.fiveHour] = WindowReading(
                    usedPercent: 10, resetsAt: now.addingTimeInterval(3_600), readAt: now)
            }
            try ReadingStore(context: context).save(
                Reading(readAt: now, windows: windows), label: label)
        }
        return (t, PickService(context: context), now)
    }

    /// 20 full readings over 5 days that carry no window and a weekly rise of 30 points.
    func seed(_ t: TestHome, label: String = "pool-a", key: String = "key-pool-a", now: Date) throws
    {
        let history = ReadingHistory(context: t.context)
        for index in 0..<20 {
            let share = Double(index) / 19
            let line = HistoryLine(
                accountKey: key, at: now.addingTimeInterval(-5 * Self.day * (1 - share)),
                source: ReadingSource.probe, state: "ok",
                weekly: HistoryWindow(usedPercent: 10 + 30 * share, resetsAt: nil),
                fiveHour: nil, fable: nil)
            try history.append(line, label: label)
        }
    }

    func choice(_ service: PickService, exclude: [String] = []) throws -> PickResult {
        try service.pick(PickRequest(exclude: exclude, dryRun: true))
    }

    @Test func theAccountRanksLastUntilTheReadingsShowTheLimitIsMissing() throws {
        let (t, service, now) = try setUp()
        // Known accounts first, so the account that resets in 2 days comes after pool-c and pool-b.
        let before = try choice(service, exclude: ["pool-c"])
        #expect(before.label == "pool-b")
        #expect(
            before.candidates.first { $0.label == "pool-a" }?.reason.hasSuffix(
                "5-hour use unknown.") == true)
        try seed(t, now: now)
        let after = try choice(service, exclude: ["pool-c"])
        #expect(after.label == "pool-a")
        let reason = try #require(after.candidates.first { $0.label == "pool-a" }?.reason)
        #expect(!reason.contains("5-hour use unknown"))
        // The account that resets sooner still wins, the one that resets later does not.
        #expect(try choice(service).label == "pool-c")
        #expect(try choice(service, exclude: ["pool-a"]).label == "pool-c")
    }

    @Test func statusNextAndPickNeverDisagree() throws {
        let (t, service, now) = try setUp { $0.accounts.removeLast() }
        for step in 0..<2 {
            if step == 1 { try seed(t, now: now) }
            let picked = try choice(service).label
            let document = try #require(
                try StatusBuilder.rebuild(context: t.context, now: now, lockWait: 5))
            let row = try #require(document.accounts.first { $0.label == "pool-a" })
            #expect((row.noLimitDetected != nil) == (step == 1))
            #expect(document.next.all.label == picked)
            #expect(picked == (step == 1 ? "pool-a" : "pool-b"))
        }
    }

    @Test func aMainAccountKeepsItsGuard() throws {
        let (t, service, now) = try setUp(main: true)
        try seed(t, now: now)
        let result = try choice(service)
        let reason = try #require(result.candidates.first { $0.label == "pool-a" }?.reason)
        #expect(reason == "No 5-hour reading, which the main account needs.")
        let document = try #require(
            try StatusBuilder.rebuild(context: t.context, now: now, lockWait: 5))
        #expect(document.accounts.first { $0.label == "pool-a" }?.noLimitDetected == nil)
    }

    @Test func aPersonsWordWinsInBothDirections() throws {
        let (t, service, now) = try setUp { config in
            config.accounts[0].detectNoLimit = false
        }
        try seed(t, now: now)
        #expect(try choice(service, exclude: ["pool-c"]).label == "pool-b")
        let document = try #require(
            try StatusBuilder.rebuild(context: t.context, now: now, lockWait: 5))
        #expect(document.accounts.first { $0.label == "pool-a" }?.noLimitDetected == nil)
        // The setting names it too: the person's word is used, no detection is shown.
        var config = try ConfigStore(context: t.context).loadRequired()
        config.accounts[0].noLimit = [WindowName.fiveHour]
        try ConfigStore(context: t.context).save(config)
        let named = try #require(
            try StatusBuilder.rebuild(context: t.context, now: now, lockWait: 5))
        let row = try #require(named.accounts.first { $0.label == "pool-a" })
        #expect(row.noLimit == [WindowName.fiveHour])
        #expect(row.noLimitDetected == nil)
        #expect(try choice(service, exclude: ["pool-c"]).label == "pool-a")
    }

    @Test func aNewKeyOrAnAccountWithAWindowIsNotDetected() throws {
        let (t, service, now) = try setUp()
        try seed(t, key: "key-old", now: now)
        #expect(try choice(service, exclude: ["pool-c"]).label == "pool-b")
        let document = try #require(
            try StatusBuilder.rebuild(context: t.context, now: now, lockWait: 5))
        #expect(document.accounts.first { $0.label == "pool-a" }?.noLimitDetected == nil)
    }

    @Test func aMissingOrUnreadableFileIsNotDetected() throws {
        let (t, service, _) = try setUp()
        try NoFollowWriter(root: t.context.dataRoot).put(
            Data("{not json\n\u{0}\n".utf8), folders: ReadingHistory.folders,
            name: ReadingHistory.fileName("pool-a"))
        #expect(try choice(service, exclude: ["pool-c"]).label == "pool-b")
    }

    /// The decision is worked out each time from the stored readings, so a role that changes to
    /// main and back takes the guard and gives the rank again with nothing written to the config.
    @Test func aRoleChangeFromPoolToMainAndBackFollowsTheRole() throws {
        let (t, service, now) = try setUp { $0.accounts.removeLast() }
        try seed(t, now: now)
        #expect(try choice(service).label == "pool-a")
        var config = try ConfigStore(context: t.context).loadRequired()
        config.accounts[0].role = Role.main
        config.accounts[0].reserve = .standard
        try ConfigStore(context: t.context).save(config)
        let asMain = try choice(service)
        let reason = try #require(asMain.candidates.first { $0.label == "pool-a" }?.reason)
        #expect(reason.hasSuffix("5-hour reading, which the main account needs."))
        let row = try #require(
            try StatusBuilder.rebuild(context: t.context, now: now, lockWait: 5)?.accounts.first {
                $0.label == "pool-a"
            })
        #expect(row.noLimitDetected == nil)
        config.accounts[0].role = Role.pool
        config.accounts[0].reserve = nil
        try ConfigStore(context: t.context).save(config)
        #expect(try choice(service).label == "pool-a")
        let raw = try String(contentsOf: t.context.dataRoot.appendingPathComponent("config.json"))
        #expect(!raw.contains("noLimit"))
    }

    /// A new sign-in or a changed plan drops the account's reading, which ends the detection at
    /// once, in the status and in a pick.
    @Test func aDroppedReadingEndsTheDetectionInTheStatusAndInAPick() throws {
        let (t, service, now) = try setUp { $0.accounts.removeLast() }
        try seed(t, now: now)
        #expect(try choice(service).label == "pool-a")
        var drop = StatusObservations()
        drop.readingDropped = ["pool-a"]
        let document = try #require(
            try StatusBuilder.rebuild(
                context: t.context, observations: drop, now: now, lockWait: 5))
        #expect(document.accounts.first { $0.label == "pool-a" }?.noLimitDetected == nil)
        #expect(try choice(service).label == "pool-b")
        // The readings that follow start the count again: one more week of them detects it.
        let later = now.addingTimeInterval(4 * Self.day)
        let history = ReadingHistory(context: t.context)
        for index in 0..<14 {
            let line = HistoryLine(
                accountKey: "key-pool-a",
                at: now.addingTimeInterval(Double(index + 1) * 6 * 3_600),
                source: ReadingSource.probe, state: "ok",
                weekly: HistoryWindow(usedPercent: 40 + Double(index), resetsAt: nil),
                fiveHour: nil, fable: nil)
            try history.append(line, label: "pool-a")
        }
        let again = try #require(
            try StatusBuilder.rebuild(context: t.context, now: later, lockWait: 5))
        #expect(again.accounts.first { $0.label == "pool-a" }?.noLimitDetected != nil)
    }

    /// What an older tool reads afterwards: the config and the state carry no new key, and the
    /// history line of a reading without a window has the shape of every other line.
    @Test func theFilesCarryNoKeyAnEarlierVersionDoesNotKnow() throws {
        let (t, _, now) = try setUp { $0.accounts.removeLast() }
        try seed(t, now: now)
        _ = try StatusBuilder.rebuild(context: t.context, now: now, lockWait: 5)
        func object(_ name: String) throws -> [String: Any] {
            let data = try Data(contentsOf: t.context.dataRoot.appendingPathComponent(name))
            return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let known: Set<String> = [
            "label", "kind", "role", "email", "expectedPlanTier", "accountKey", "reserve",
            "endsAt", "endingSoon", "fable", "tokenCreatedAt", "noLimit", "freePersonal",
            "modelGroup",
        ]
        for account in try #require(try object("config.json")["accounts"] as? [[String: Any]]) {
            #expect(Set(account.keys).isSubset(of: known))
        }
        let state = try String(
            contentsOf: t.context.dataRoot.appendingPathComponent("state/current.json"))
        #expect(!state.contains("etected"))
        let line = try #require(
            try String(
                contentsOf: t.context.dataRoot.appendingPathComponent("state/history/pool-a.jsonl")
            ).split(separator: "\n").last)
        let keys = try #require(
            JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
        ).keys
        #expect(
            Set(keys) == ["accountKey", "at", "source", "state", "weekly", "fiveHour", "fable"])
    }

    /// A window line dated after the readings, early in the file: the pick and the status read it
    /// the same way, so neither names the account as detected.
    @Test func aLaterDatedWindowLineEarlyInTheFileGivesPickAndStatusOneAnswer() throws {
        let (t, service, now) = try setUp { $0.accounts.removeLast() }
        try ReadingHistory(context: t.context).append(
            HistoryLine(
                accountKey: "key-pool-a", at: now.addingTimeInterval(Self.day),
                source: ReadingSource.probe, state: "ok",
                weekly: HistoryWindow(usedPercent: 5, resetsAt: nil),
                fiveHour: HistoryWindow(usedPercent: 3, resetsAt: nil), fable: nil),
            label: "pool-a")
        // 30 readings: the newest 24 already show 4 days of use, so an early stop would say yes.
        try put(t, label: "pool-a", lines: windowless("key-pool-a", now: now, count: 30))
        let picked = try choice(service)
        let reason = try #require(picked.candidates.first { $0.label == "pool-a" }?.reason)
        #expect(reason.hasSuffix("5-hour use unknown."))
        let document = try #require(
            try StatusBuilder.rebuild(context: t.context, now: now, lockWait: 5))
        #expect(document.accounts.first { $0.label == "pool-a" }?.noLimitDetected == nil)
        #expect(document.next.all.label == picked.label)
    }

    func loginAccount() -> Account {
        Account(label: "renamed", kind: Kind.login, role: Role.pool, accountKey: "key-moved")
    }

    func put(_ t: TestHome, label: String, lines: [HistoryLine]) throws {
        let history = ReadingHistory(context: t.context)
        for line in lines { try history.append(line, label: label) }
    }

    func windowless(_ key: String, now: Date, count: Int = 20, base: Double = 10) -> [HistoryLine] {
        (0..<count).map { index in
            let share = Double(index) / Double(count - 1)
            return HistoryLine(
                accountKey: key, at: now.addingTimeInterval(-5 * Self.day * (1 - share)),
                source: ReadingSource.probe, state: "ok",
                weekly: HistoryWindow(usedPercent: base + 30 * share, resetsAt: nil),
                fiveHour: nil, fable: nil)
        }
    }

    /// The history of a login account that was renamed stays in the old label's file; the
    /// detection goes on from it, and from the lines that follow under the new label.
    @Test func aRenamedLoginAccountKeepsItsDetection() throws {
        let t = try TestHome()
        let now = Date()
        let lines = windowless("key-moved", now: now)
        try put(t, label: "before", lines: Array(lines[0..<12]))
        try put(t, label: "renamed", lines: Array(lines[12...]))
        let found = NoLimitDetection.fromFile(
            account: loginAccount(), context: t.context, now: now, from: nil, early: false)
        #expect(found != nil)
        // Only the old file: the new label has no file yet.
        let t2 = try TestHome()
        try put(t2, label: "before", lines: lines)
        #expect(
            NoLimitDetection.fromFile(
                account: loginAccount(), context: t2.context, now: now, from: nil, early: false)
                != nil)
    }

    /// Two lines of one time in the file of a renamed account are read in the order of a file that
    /// was never renamed: the same lines give the same answer.
    @Test func linesOfOneTimeInARenamedAccountsFileAreReadAsInAPlainFile() throws {
        let now = Date()
        func line(_ days: Double, _ weekly: Double) -> HistoryLine {
            HistoryLine(
                accountKey: "key-moved", at: now.addingTimeInterval(-days * Self.day),
                source: ReadingSource.probe, state: "ok",
                weekly: HistoryWindow(usedPercent: weekly, resetsAt: nil), fiveHour: nil,
                fable: nil)
        }
        let flat = (0..<13).map { line(6 - Double($0) * 0.4, 20 - Double($0 % 2) * 0.1) }
        let tie = [line(0.5, 25), line(0.5, 15)]
        let plain = try TestHome()
        try put(plain, label: "renamed", lines: flat + tie)
        let moved = try TestHome()
        try put(moved, label: "before", lines: [flat[0]])
        try put(moved, label: "renamed", lines: Array(flat.dropFirst()) + tie)
        let account = loginAccount()
        // A login account with no other label's lines reads the plain way.
        let alone = NoLimitDetection.fromFile(
            account: account, context: plain.context, now: now, from: nil, early: false)
        let joined = NoLimitDetection.fromFile(
            account: account, context: moved.context, now: now, from: nil, early: false)
        #expect(
            (alone != nil) == (joined != nil),
            "plain \(String(describing: alone)), joined \(String(describing: joined))")
    }

    /// Lines of another account under the label's old file never count, and a label that another
    /// account used before keeps its own lines out of the answer.
    @Test func linesOfAnotherKeyInAnotherFileDoNotCountForARenamedAccount() throws {
        let t = try TestHome()
        let now = Date()
        try put(t, label: "before", lines: windowless("key-other", now: now))
        try put(t, label: "renamed", lines: windowless("key-older", now: now))
        #expect(
            NoLimitDetection.fromFile(
                account: loginAccount(), context: t.context, now: now, from: nil, early: false)
                == nil)
        // A window line of the account in the old file closes the case, whichever file holds it.
        try put(
            t, label: "before",
            lines: [
                HistoryLine(
                    accountKey: "key-moved", at: now.addingTimeInterval(-Self.day),
                    source: ReadingSource.probe, state: "ok",
                    weekly: HistoryWindow(usedPercent: 5, resetsAt: nil),
                    fiveHour: HistoryWindow(usedPercent: 3, resetsAt: nil), fable: nil)
            ])
        try put(t, label: "renamed", lines: windowless("key-moved", now: now, count: 12))
        #expect(
            NoLimitDetection.fromFile(
                account: loginAccount(), context: t.context, now: now, from: nil, early: false)
                == nil)
    }

    /// An hourly rebuild over an unchanged stored reading adds no copy of its line: the lines of a
    /// window that reset are one for the reading and one for the reset, then none, as long as the
    /// clock only runs forward.
    @Test func hourlyRebuildsOfOneStoredReadingAddNoCopies() throws {
        let (t, _, now) = try setUp {
            $0.accounts = $0.accounts.filter { $0.label == "pool-b" }
        }
        for hour in 0..<30 {
            _ = try StatusBuilder.rebuild(
                context: t.context, now: now.addingTimeInterval(Double(hour) * 3_600 + 60),
                lockWait: 5)
        }
        let lines = try ReadingHistory(context: t.context).read(label: "pool-b")
        #expect(lines.count <= 2, "\(lines.count)")
    }

    /// The picker alone: a detection counts for a pool account and for no main account, whatever
    /// the caller hands it.
    @Test func thePickerLiftsNoMainAccountOnADetection() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let week = WindowReading(
            usedPercent: 10, resetsAt: now.addingTimeInterval(86_400), readAt: now)
        let reading = Reading(readAt: now, windows: [WindowName.sevenDay: week])
        func reason(role: String, detected: Bool) -> String {
            var account = Account(label: "x", kind: Kind.token, role: role)
            account.reserve = role == Role.main ? .standard : nil
            let decision = Picker.decide(
                inputs: [
                    PickInput(
                        account: account, reading: reading,
                        noLimitDetected: detected ? NoLimitDetected(since: now) : nil)
                ], config: Config(accounts: [account]), model: .other, openLeases: [:], now: now)
            return decision.candidates.first?.reason ?? ""
        }
        #expect(reason(role: Role.pool, detected: false).hasSuffix("5-hour use unknown."))
        #expect(!reason(role: Role.pool, detected: true).contains("5-hour use unknown"))
        #expect(reason(role: Role.main, detected: true) == reason(role: Role.main, detected: false))
    }
}
