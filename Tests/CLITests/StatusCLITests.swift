import Foundation
import Testing

@testable import Core

/// status, events and history end to end against the fake `claude`.
@Suite struct StatusCLITests {
    func login() -> Account {
        Account(
            label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
            expectedPlanTier: "max_20x")
    }

    func setUp(_ accounts: [Account]? = nil, tune: (inout Config) -> Void = { _ in }) throws
        -> CLIHome
    {
        let cli = try CLIHome()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: accounts ?? [login()])
        config.fable.probe = false
        tune(&config)
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        return cli
    }

    func object(_ out: Support.Output) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
    }

    func stderrText(_ out: Support.Output) -> String { String(decoding: out.stderr, as: UTF8.self) }

    func rows(_ out: Support.Output) throws -> [[String: Any]] {
        try #require(object(out)["accounts"] as? [[String: Any]])
    }

    func argsLog(_ cli: CLIHome) -> [String] {
        cli.fakeRecord("args.log").split(separator: "\n").map(String.init)
    }

    func generatedAt(_ cli: CLIHome) throws -> String {
        let data = try #require(cli.read("state/status.json").data(using: .utf8))
        let doc = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(doc["generatedAt"] as? String)
    }

    /// A status read right after several picks says what a pick would do now.
    @Test func nextCountsTheOpenPicksAndNotEndedOnes() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        let at = Date()
        try ReadingStore(context: context).save(
            Reading(
                readAt: at,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 45.6, resetsAt: at.addingTimeInterval(86_400), readAt: at),
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 5, resetsAt: at.addingTimeInterval(9_000), readAt: at),
                ]), label: "main")
        func nextLabel() throws -> String? {
            let document = try #require(try StatusBuilder.rebuild(context: context))
            return document.next.all.label
        }
        #expect(try nextLabel() == "main")
        let leases = LeaseStore(context: context)
        func opened(ago: TimeInterval) -> [Lease] {
            (0..<9).map {
                Lease(
                    id: "id\($0)", label: "main", model: "other",
                    at: Date().addingTimeInterval(-ago))
            }
        }
        try leases.save(opened(ago: 5))
        #expect(try nextLabel() == nil)
        // Picks older than the lease time no longer count.
        try leases.save(opened(ago: 3_600))
        #expect(try nextLabel() == "main")
    }

    @Test func statusAndDoctorNameTheNextStepWhenNoAccountIsSetUp() throws {
        let cli = try setUp([])
        defer { cli.cleanup() }
        let status = try cli.run(["status"])
        #expect(status.status == 0)
        let shown = String(decoding: status.stdout, as: UTF8.self)
        #expect(shown.contains(Messages.noAccountsSetUp), Comment(rawValue: shown))
        #expect(Messages.noAccountsSetUp.contains("agent-balancer add <label>"))
        let doctor = String(decoding: try cli.run(["doctor"]).stdout, as: UTF8.self)
        #expect(doctor.contains(Messages.noAccountsSetUp), Comment(rawValue: doctor))
    }

    // MARK: status

    @Test func statusJsonCarriesTheSchemaFields() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let out = try cli.run(["status", "--json"])
        #expect(out.status == 0)
        let doc = try object(out)
        #expect(doc["schemaVersion"] as? Int == 1)
        let row = try #require(try rows(out).first)
        for key in [
            "label", "email", "role", "kind", "fullLogin", "configDir", "state", "stateSince",
            "limited", "error", "warnings", "planTier", "weekly", "fable", "fiveHour", "inUse",
            "endsAt", "loginExpiresAt", "reserve", "accountKey", "endingSoon", "linked",
            "readingsAge",
        ] {
            #expect(row[key] != nil, "missing \(key)")
        }
        #expect(row["state"] as? String == "ok")
        #expect(row["kind"] as? String == "login" && row["fullLogin"] as? Bool == true)
        #expect(row["planTier"] as? String == "max_20x")
        let next = try #require(doc["next"] as? [String: Any])
        #expect((next["all"] as? [String: Any])?["label"] as? String == "main")
        #expect(cli.expectPrivateModes().isEmpty)
        // The file the menu reads is the same document.
        #expect(cli.read("state/status.json").contains("\"label\" : \"main\""))
    }

    @Test func everyStateFileIsPrivateAfterRefreshAndStatus() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        _ = try cli.run(["status", "--json"])
        for name in ["status.json", "events.jsonl", "current.json", "history/main.jsonl"] {
            let url = cli.dataRoot.appendingPathComponent("state/\(name)")
            #expect(FileManager.default.fileExists(atPath: url.path), "missing \(name)")
            #expect(cli.mode(url) == 0o600, "\(name) mode")
        }
        #expect(cli.mode(cli.dataRoot.appendingPathComponent("state/history")) == 0o700)
    }

    @Test func eventsRefusesABadLabelLimitOrTypeWithExitOne() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        for args in [
            ["--label", "../x"], ["--limit", "0"], ["--limit", "1001"], ["--type", "A b"],
        ] {
            let out = try cli.run(["events", "--json"] + args)
            #expect(out.status == 1, "\(args)")
        }
        #expect(try cli.run(["events", "--json", "--limit", "1000"]).status == 0)
        #expect(try cli.run(["events", "--json", "--limit", "1"]).status == 0)
    }

    @Test func aDamagedEventsRecordNeverChangesAPickOrItsExitCode() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let baseline = try cli.run(["pick", "--json"])
        #expect(baseline.status == 0)
        let label = try object(baseline)["label"] as? String
        let events = cli.dataRoot.appendingPathComponent("state/events.jsonl")
        let good = try String(contentsOf: events, encoding: .utf8)
        let first = try object(try cli.run(["events", "--json"]))["recordId"] as? String

        func check(_ note: String) throws {
            let out = try cli.run(["pick", "--json"])
            #expect(out.status == 0, "\(note)")
            #expect(try object(out)["label"] as? String == label, "\(note)")
            #expect(try cli.run(["refresh"]).status == 0, "\(note) refresh")
            #expect(try cli.run(["status", "--json"]).status == 0, "\(note) status")
        }
        // A torn last line.
        try (good + "{\"seq\":9,\"at\":").write(to: events, atomically: true, encoding: .utf8)
        try check("torn")
        // A broken sequence.
        try (good + good.split(separator: "\n").dropFirst().joined(separator: "\n") + "\n")
            .write(to: events, atomically: true, encoding: .utf8)
        try check("sequence")
        // Garbage.
        try "not json\nnot json\n".write(to: events, atomically: true, encoding: .utf8)
        try check("garbage")
        // Deleted: a new record id starts.
        try FileManager.default.removeItem(at: events)
        try check("deleted")
        let after = try object(try cli.run(["events", "--json"]))
        #expect(after["recordId"] as? String != first)
        #expect(after["recordId"] as? String != nil)
    }

    @Test func aFailingHistoryStepChangesNoExitCode() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let history = cli.dataRoot.appendingPathComponent("state/history")
        try FileManager.default.removeItem(at: history)
        try "x".write(to: history, atomically: true, encoding: .utf8)
        #expect(try cli.run(["pick", "--json"]).status == 0)
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(try cli.run(["status", "--json"]).status == 0)
    }

    @Test func statusWithoutJsonPrintsATable() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let out = try cli.run(["status"])
        let text = String(decoding: out.stdout, as: UTF8.self)
        #expect(text.contains("main [login, pool]") && text.contains("week 45.6%"))
        #expect(text.contains("next: main"))
        #expect(!text.contains("main@example.com"))
    }

    @Test func statusBeforeSetupSaysSo() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        let out = try cli.run(["status"])
        #expect(out.status == 1)
        #expect(String(decoding: out.stderr, as: UTF8.self).contains("init"))
    }

    /// A refresh that finds the same use shows its own time; a lower reply in the same window
    /// changes neither the value nor the time.
    @Test func aRefreshThatFindsTheSameUseShowsItsOwnTimeAndALowerOneChangesNothing() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let store = ReadingStore(context: ToolContext(home: cli.home, ambient: [:]))
        /// Moves the stored reading back, as if it was read `minutes` ago.
        func age(_ minutes: Double) throws -> Date {
            let at = Date(
                timeIntervalSince1970: (Date().timeIntervalSince1970 - minutes * 60).rounded(.down))
            var reading = try #require(try store.load(label: "main"))
            reading.readAt = at
            for name in reading.windows.keys { reading.windows[name]?.readAt = at }
            try store.save(reading, label: "main")
            return at
        }
        /// The use and the read time of every place a window has in the status.
        func shown() throws -> [String: (used: Double?, readAt: Date?)] {
            let out = try cli.run(["status", "--json"])
            #expect(out.status == 0)
            let row = try #require(try rows(out).first)
            var found: [String: (used: Double?, readAt: Date?)] = [:]
            func add(_ name: String, _ value: Any?) {
                let value = value as? [String: Any]
                found[name] = (
                    value?["usedPercent"] as? Double,
                    (value?["readAt"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
                )
            }
            add("weekly", row["weekly"])
            add("fiveHour", row["fiveHour"])
            for window in try #require(row["windows"] as? [[String: Any]]) {
                add("windows." + (window["name"] as? String ?? "?"), window)
            }
            return found
        }
        let use = [
            "weekly": 45.6, "windows.seven_day": 45.6, "fiveHour": 12.3, "windows.five_hour": 12.3,
        ]
        let before = try age(60)
        let same = try cli.run(["refresh"])
        #expect(same.status == 0)
        let moved = try shown()
        #expect(moved.mapValues(\.used) == use)
        for (name, value) in moved {
            #expect(try #require(value.readAt) > before.addingTimeInterval(50 * 60), "\(name)")
        }
        let kept = try age(60)
        let lower = cli.fakeRecord("probe.jsonl").replacingOccurrences(of: "0.456", with: "0.4")
            .replacingOccurrences(of: "0.123", with: "0.1")
        try cli.fake("probe.jsonl", lower)
        #expect(try cli.run(["refresh"]).status == 0)
        let held = try shown()
        #expect(held.mapValues(\.used) == use)
        for (name, value) in held { #expect(value.readAt == kept, "\(name)") }
        #expect(try #require(try store.load(label: "main")).readAt > kept)
    }

    /// The service puts every use back before its reset time. The first low refresh changes nothing
    /// the status shows, nor does a forced one right after it; the next one shows the new use. The
    /// Fable meter, read when little of the old week was used, shows its new use too, or the most
    /// that the new week allows when its probe fails.
    @Test(arguments: [true, false])
    func limitsThatResetEarlyShowAtTheSecondLowRefresh(fableAnswers: Bool) throws {
        let cli = try setUp { $0.fable.probe = true }
        defer { cli.cleanup() }
        let store = ReadingStore(context: ToolContext(home: cli.home, ambient: [:]))
        let start = Int(Date().timeIntervalSince1970)
        /// What the next probes answer. The week and the Fable window reset at `resets`.
        func answer(five: Double, week: Double, fable: Double, resets: Int) throws {
            let plain =
                "\"five_hour\":{\"utilization\":\(five),\"resetsAt\":\(start + 10_000)},"
                + "\"seven_day\":{\"utilization\":\(week),\"resetsAt\":\(resets)}"
            let meter =
                "\"\(WindowName.fable)\":{\"utilization\":\(fable),\"resetsAt\":\(resets)}"
            for (name, windows) in [
                ("probe.jsonl", plain), ("probe-fable.jsonl", plain + "," + meter),
            ] {
                try cli.fake(
                    name,
                    "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"unifiedWindows\":{"
                        + windows + "}}}\n")
            }
        }
        /// Moves the times of the stored reading back, as if the last refresh ran an hour ago.
        func anHourPasses() throws {
            var reading = try #require(try store.load(label: "main"))
            reading.readAt.addTimeInterval(-3_600)
            for name in reading.windows.keys {
                reading.windows[name]?.readAt.addTimeInterval(-3_600)
                reading.windows[name]?.lowerSince?.addTimeInterval(-3_600)
            }
            reading.fable?.readAt?.addTimeInterval(-3_600)
            reading.fable?.lowerSince?.addTimeInterval(-3_600)
            reading.fableProbedAt?.addTimeInterval(-3_600)
            try store.save(reading, label: "main")
        }
        /// The row of the account, without the age that each refresh sets back.
        func row() throws -> [String: Any] {
            let out = try cli.run(["status", "--json"])
            #expect(out.status == 0)
            var row = try #require(try rows(out).first)
            row["readingsAge"] = nil
            return row
        }
        /// The use and the reset time of each meter.
        func meters(_ row: [String: Any]) -> [String: [String]] {
            ["fiveHour", "weekly", "fable"].reduce(into: [:]) { found, name in
                let meter = row[name] as? [String: Any]
                found[name] = ["usedPercent", "resetsAt"].map { "\(meter?[$0] ?? "none")" }
            }
        }
        func limitsCleared() throws -> Int {
            let out = try cli.run(["events", "--json", "--type", EventType.limitCleared])
            return try #require(object(out)["events"] as? [Any]).count
        }
        func fableProbes() -> Int {
            cli.fakeRecord("models.log").split(separator: "\n").filter { $0 == "fable" }.count
        }

        for (week, fable) in [(0.03, 0.06), (0.96, 0.9)] {
            try answer(five: 0.5, week: week, fable: fable, resets: start + 200_000)
            #expect(try cli.run(["refresh"]).status == 0)
            try anHourPasses()
        }
        let full = try row()
        #expect(full["state"] as? String == "limited")
        let before = meters(full)
        // The Fable meter is read once a day, so it shows the use it had at 3 percent of the week.
        #expect(before.mapValues(\.first) == ["fiveHour": "50", "weekly": "96", "fable": "6"])

        try answer(five: 0.03, week: 0.01, fable: 0.02, resets: start + 600_000)
        if !fableAnswers { try cli.fake("probe-fable.jsonl", "not json\n") }
        for arguments in [["refresh"], ["refresh", "--force"]] {
            #expect(try cli.run(arguments).status == 0)
            #expect(try row() as NSDictionary == full as NSDictionary, "\(arguments)")
        }
        #expect(try limitsCleared() == 0 && fableProbes() == 1)

        try anHourPasses()
        #expect(try cli.run(["refresh"]).status == (fableAnswers ? 0 : 1))
        let free = try row()
        #expect(free["state"] as? String == "ok")
        let after = meters(free)
        #expect(after["fiveHour"]?.first == "3" && after["weekly"]?.first == "1")
        // The replies kept the five-hour reset time and named a later one for the other two.
        #expect(after["fiveHour"]?.last == before["fiveHour"]?.last)
        #expect(after["weekly"]?.last != before["weekly"]?.last)
        let fable = try #require(free["fable"] as? [String: Any])
        if fableAnswers {
            #expect(after["fable"]?.first == "2")
            #expect(after["fable"]?.last == after["weekly"]?.last)
        } else {
            #expect(fable["source"] as? String == ReadingSource.estimate)
            #expect(fable["usedPercent"] is NSNull && fable["resetsAt"] is NSNull)
            #expect(fable["guaranteedLeftPercentOfCap"] as? Double == 98)
        }
        #expect(fableProbes() == 2)
        #expect(try cli.run(["refresh", "--force"]).status == 0)
        #expect(try limitsCleared() == 1 && fableProbes() == 2)
    }

    @Test func theLimitLineOfAPassedLimitSaysItWasNotReadSince() {
        let until = Date(timeIntervalSince1970: 1_000_000)
        let words = { (now: Date) in MenuFormat.limitEnd("Mon 1:00 PM", until: until, now: now) }
        #expect(words(until.addingTimeInterval(-1)) == "until Mon 1:00 PM")
        #expect(words(until.addingTimeInterval(1_800)) == "reset Mon 1:00 PM, not read since")
    }

    /// The status a probe's reply carries marks nothing: only the use of the weekly and 5-hour
    /// windows, against `limitedAtPercent`, makes an account limited.
    @Test func aProbeStatusOfRejectedMarksNoAccountLimited() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let now = Int(Date().timeIntervalSince1970)
        try cli.fake(
            "probe.jsonl",
            "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"status\":\"rejected\","
                + "\"unifiedWindows\":{\"five_hour\":{\"utilization\":0.1,\"resetsAt\":\(now + 3_600)},"
                + "\"seven_day\":{\"utilization\":0.2,\"resetsAt\":\(now + 3 * 86_400)}}}}\n")
        #expect(try cli.run(["refresh"]).status == 0)
        let row = try #require(try rows(try cli.run(["status", "--json", "--cached"])).first)
        #expect(row["state"] as? String == "ok")
        #expect(row["limited"] is NSNull || row["limited"] == nil)
    }

    /// A launcher reads `kind` from the cached form, which starts no child process.
    @Test func theCachedStatusCarriesTheKindOfEveryAccount() throws {
        let kinds = ["main": "login", "pool-a": "token", "spare": "folder"]
        let cli = try setUp([
            login(), Account(label: "pool-a", kind: Kind.token, role: Role.pool),
            Account(label: "spare", kind: Kind.folder, role: Role.pool),
        ])
        defer { cli.cleanup() }
        let out = try cli.run(["status", "--json", "--cached"])
        #expect(out.status == 0)
        let shown = try rows(out).map { ($0["label"] as? String, $0["kind"] as? String) }
        #expect(shown.count == 3)
        for (label, kind) in shown {
            #expect(kind == kinds[label ?? ""], "\(label ?? "no label")")
        }
    }

    @Test func cachedStartsNoChildProcess() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let before = argsLog(cli).count
        let out = try cli.run(["status", "--cached", "--json"])
        #expect(out.status == 0)
        #expect(argsLog(cli).count == before)
    }

    @Test func plainStatusRunsAuthStatusAndNeverAProbe() throws {
        let token = Account(label: "pool-a", kind: Kind.token, role: Role.pool)
        let cli = try setUp([login(), token])
        defer { cli.cleanup() }
        let out = try cli.run(["status", "--json"])
        #expect(out.status == 0)
        let calls = argsLog(cli)
        // One call for the JSON and one for the text form, both of the login account only.
        #expect(calls.count == 2 && calls.allSatisfy { $0.hasPrefix("auth status") })
        #expect(!calls.contains { $0.contains("-p") })
        let pool = try #require(try rows(out).first { $0["label"] as? String == "pool-a" })
        #expect((pool["error"] as? [String: Any])?["code"] as? String == "token_missing")
    }

    @Test func aLoggedOutLoginShowsLoginRejectedThenRecovers() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fake("auth.json", "{\"loggedIn\":false}")
        try cli.fake("auth.exit", "1")
        let first = try cli.run(["status", "--json"])
        let error = try #require(try rows(first).first?["error"] as? [String: Any])
        #expect(error["code"] as? String == "login_rejected")

        try cli.fakeFixture("logged_in")
        let refresh = try cli.run(["refresh"])
        #expect(refresh.status == 0)
        let events = try object(try cli.run(["events", "--json"]))
        let list = try #require(events["events"] as? [[String: Any]])
        #expect(
            list.compactMap { $0["type"] as? String } == ["account_added", "error", "recovered"])
        #expect(list[1]["code"] as? String == "login_rejected")
        let cursor = try #require(events["cursor"] as? Int)
        let none = try object(try cli.run(["events", "--json", "--after", "\(cursor)"]))
        #expect((none["events"] as? [Any])?.isEmpty == true)
        #expect(none["gap"] as? Bool == false)
        #expect(none["cursor"] as? Int == cursor)
    }

    @Test func anEndingSoonAccountWithADroppedPlanIsEnded() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fakeFixture("plan_changed")
        var out = try cli.run(["status", "--json"])
        #expect(try rows(out).first?["state"] as? String == "error")
        #expect(try cli.run(["config", "set", "main", "ending-soon", "true"]).status == 0)
        out = try cli.run(["status", "--json"])
        let row = try #require(try rows(out).first)
        #expect(row["state"] as? String == "ended")
        #expect((row["error"] as? [String: Any])?["code"] as? String == "account_ended")
    }

    @Test func aChangedHookRecordShowsTheBannerAfterAPick() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.settings("{\"disableAllHooks\":true}")
        let pick = try cli.run(["pick", "--json"])
        #expect(pick.status == 2)
        let out = try cli.run(["status", "--cached", "--json"])
        let banner = try #require(try object(out)["banner"] as? [String: Any])
        #expect(banner["code"] as? String == "settings_changed")
        // Hooks that are off name the flag to remove, since recording them again cannot clear it.
        #expect(
            banner["text"] as? String
                == "Hooks are off: `disableAllHooks` is set in `~/.claude/settings.json`. Remove it from that file, then run `agent-balancer doctor` in Terminal."
        )
    }

    // MARK: generatedAt advances after every writing command

    @Test func everyWritingCommandRebuildsTheStatusFile() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["status", "--cached"])
        var last = try generatedAt(cli)
        func advanced(_ args: [String], _ label: String) throws {
            Thread.sleep(forTimeInterval: 1.1)
            let out = try cli.run(args)
            #expect(out.status == 0, "\(label): \(String(decoding: out.stderr, as: UTF8.self))")
            let now = try generatedAt(cli)
            #expect(now > last, "\(label) did not rebuild status.json")
            last = now
        }
        try advanced(["refresh", "--force"], "refresh")
        try advanced(["pick", "--json"], "pick")
        try advanced(["config", "set", "main", "ending-soon", "true"], "config set")
        try advanced(["config", "set-main", "main"], "set-main")
        try advanced(["config", "clear-main", "main"], "clear-main")
        try advanced(["status", "--cached"], "status --cached")
    }

    // MARK: history

    @Test func historyHoldsTheReadingsRefreshTookAndEventsHoldNoPersonalData() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let out = try cli.run(["history", "--json"])
        #expect(out.status == 0)
        let accounts = try rows(out)
        let readings = try #require(accounts.first?["readings"] as? [[String: Any]])
        #expect(readings.count == 1)
        #expect((readings[0]["weekly"] as? [String: Any])?["usedPercent"] as? Double == 45.6)
        let text = String(decoding: out.stdout, as: UTF8.self)
        #expect(!text.contains("accountKey") && !text.contains("main@example.com"))
        let unknown = try cli.run(["history", "--json", "--label", "nobody"])
        #expect(unknown.status == 1 && unknown.stdout.isEmpty)
        #expect(try cli.run(["history", "--json", "--limit", "0"]).status == 1)
        #expect(try cli.run(["events", "--json", "--label", "Bad Label"]).status == 1)
    }

    @Test func aLabelThatNoAccountHoldsIsRefusedByHistoryAndEventsWithTheNextStep() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let refusal =
            "Error: No account is labelled 'nosuch'. Run `agent-balancer status` to see the labels.\n"
        for args in [
            ["history", "--label", "nosuch"], ["history", "--json", "--label", "nosuch"],
            ["events", "--label", "nosuch"], ["events", "--json", "--label", "nosuch"],
        ] {
            let out = try cli.run(args)
            #expect(out.status == 1 && out.stdout.isEmpty, "\(args)")
            #expect(stderrText(out) == refusal, "\(args)")
        }
        // The label of an account in the registry stays readable, with or without events.
        #expect(try cli.run(["events", "--label", "main"]).status == 0)
        #expect(try cli.run(["history", "--label", "main"]).status == 0)
    }

    @Test func aLabelThatNoAccountHoldsIsRefusedByRunAndConfigSetWithTheNextStep() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let refusal =
            "Error: No account is labelled 'nosuch'. Run `agent-balancer status` to see the labels.\n"
        for args in [
            ["run", "nosuch"], ["config", "set", "nosuch", "ends", "2027-01-01"],
        ] {
            let out = try cli.run(args)
            #expect(out.status == 1 && out.stdout.isEmpty, "\(args)")
            #expect(stderrText(out) == refusal, "\(args)")
        }
    }

    @Test func aRemovedAccountsOldEventsStayReadableByLabel() throws {
        let token = Account(
            label: "pool-a", kind: Kind.token, role: Role.pool, email: "note@example.com")
        let cli = try setUp([login(), token])
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        #expect(try cli.run(["remove", "pool-a"]).status == 0)
        let all = try object(try cli.run(["events", "--json"]))
        let known = (all["events"] as? [[String: Any]] ?? []).contains {
            $0["label"] as? String == "pool-a"
        }
        let out = try cli.run(["events", "--json", "--label", "pool-a"])
        #expect(known, "the removal leaves an event for its label")
        #expect(out.status == 0, "\(stderrText(out))")
    }

    @Test func anEventTypeThatDoesNotExistIsRefusedWithTheTypesThatDo() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        for args in [["events", "--type", "bogus"], ["events", "--json", "--type", "Limited"]] {
            let out = try cli.run(args)
            #expect(out.status == 1 && out.stdout.isEmpty, "\(args)")
            #expect(
                stderrText(out)
                    == "Error: --type must be one of: limited, limit_cleared, error, recovered, login_expiring, account_added, account_removed, token_replaced.\n",
                "\(args)")
        }
        #expect(try cli.run(["events", "--type", "limited"]).status == 0)
    }

    @Test func historyAndEventsRefuseWithTheSetupTextWhenSetupHasNotRun() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        for args in [["history"], ["history", "--json"], ["events"], ["events", "--json"]] {
            let out = try cli.run(args)
            #expect(out.status == 1 && out.stdout.isEmpty, "\(args)")
            #expect(stderrText(out) == "Error: " + Messages.notSetUp + "\n", "\(args)")
        }
    }

    @Test func eventsBeforeAnyRebuildIsAnEmptyUnnamedRecord() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(["events", "--json"])
        #expect(out.status == 0)
        let doc = try object(out)
        #expect(doc["recordId"] is NSNull && doc["cursor"] as? Int == 0)
    }

    // MARK: Leaks

    @Test func noCanaryLeaksIntoStatusEventsOrHistory() throws {
        let email =
            "pat." + String((0..<8).map { _ in "abcdef0123456789".randomElement()! }) + "@"
            + "contoso" + ".test"
        let org = UUID().uuidString.lowercased()
        let secret = "sk-" + "ant-" + "oat01-" + String(repeating: "Zq7", count: 14)
        let token = Account(
            label: "pool-a", kind: Kind.token, role: Role.pool, email: "note@example.com")
        let cli = try setUp([login(), token])
        defer { cli.cleanup() }
        try cli.fake(
            "auth.json",
            "{\"loggedIn\":false,\"email\":\"\(email)\",\"orgId\":\"\(org)\",\"detail\":\"\(secret)\"}"
        )
        try cli.fake("auth.exit", "1")
        let context = ToolContext(home: cli.home, ambient: [:])
        let url = try TokenPaths.fileURL(context: context, label: "pool-a")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let body = "{\"env\":{\"\(ProtectedEnv.tokenVariable)\":\"\(secret)\"}}"
        try body.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)

        var seen = ""
        for args in [
            ["status", "--json"], ["status"], ["status", "--cached"], ["refresh"],
            ["pick", "--json"], ["events", "--json"], ["history", "--json"],
        ] {
            let out = try cli.run(args)
            seen +=
                String(decoding: out.stdout, as: UTF8.self)
                + String(decoding: out.stderr, as: UTF8.self)
        }
        let launchFolder = LaunchFiles.rootURL(context: context).resolvingSymlinksInPath().path
        let tokenPath = url.resolvingSymlinksInPath().path
        for entry in cli.dataEntries() {
            let path = entry.resolvingSymlinksInPath().path
            if path == tokenPath || path.hasPrefix(launchFolder) { continue }
            seen += (try? String(contentsOf: entry, encoding: .utf8)) ?? ""
        }
        for (name, needle) in [("secret", secret), ("org", org)] {
            #expect(!seen.contains(needle), "\(name)")
        }
        #expect(!seen.contains(email))
        #expect(!seen.contains(cli.home.path))
        #expect(cli.expectPrivateModes().isEmpty)
    }

    // MARK: Lock order

    /// Polls `condition` for at most two minutes.
    func waitUntil(_ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(120)
        while Date() < end {
            if condition() { return true }
            usleep(20_000)
        }
        return condition()
    }

    /// Takes the status lock, trying again for at most two minutes while it stays held or does
    /// not open, as on a loaded machine. Returns nil when it stayed held, and throws what the
    /// last try met when it did not open.
    func takeStatusLock(_ context: ToolContext) throws -> FileLock? {
        let writer = NoFollowWriter(root: context.dataRoot)
        let end = Date().addingTimeInterval(120)
        while true {
            do {
                if let lock = try writer.acquireLock(
                    folders: Layout.locksFolders, name: StatusBuilder.lockName,
                    wait: min(5, end.timeIntervalSinceNow))
                {
                    return lock
                }
                if Date() >= end { return nil }
            } catch {
                if Date() >= end { throw error }
                usleep(50_000)
            }
        }
    }

    @Test func aReadingThatLandsWhileTheLockIsHeldIsSeenOnceByTwoRebuilds() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        let store = ReadingStore(context: context)
        func reading(_ weekly: Double) -> Reading {
            let at = Date()
            return Reading(
                readAt: at,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: weekly, resetsAt: at.addingTimeInterval(86_400), readAt: at)
                ])
        }
        try store.save(reading(40), label: "main")
        try StatusBuilder.rebuild(context: context)
        let lock = try #require(
            try takeStatusLock(context), "the status lock stayed held for two minutes")
        // A rebuild opens the lock to wait on it, and the writer's trace notes each open.
        let root = context.dataRoot
        let lockFile = NoFollowWriter.joined(Layout.locksFolders + [StatusBuilder.lockName])
        NoFollowWriter.trace.watch(root)
        defer { NoFollowWriter.trace.stop(root) }
        let group = DispatchGroup()
        let failures = Counter()
        let gaveUp = Counter()
        for _ in 0..<2 {
            group.enter()
            Thread {
                do {
                    // Longer than the wait below for both to come to the lock.
                    let built = try StatusBuilder.rebuild(context: context, lockWait: 240)
                    if built == nil { gaveUp.add() }
                } catch {
                    failures.add()
                }
                group.leave()
            }.start()
        }
        let bothWait = waitUntil {
            NoFollowWriter.trace.events(root).filter { $0 == .file(lockFile, .lockOpen) }.count
                >= 2
        }
        try #require(bothWait, "the two rebuilds did not both wait on the lock within two minutes")
        try store.save(reading(98), label: "main")
        lock.release()
        #expect(
            group.wait(timeout: .now() + 300) == .success,
            "the rebuilds still ran after five minutes")
        #expect(failures.value == 0)
        #expect(gaveUp.value == 0, "a rebuild stopped waiting for the lock and saved nothing")
        let types = try EventLog(context: context).answer(EventsQuery(), now: Date()).events
            .map(\.type)
        #expect(types == ["account_added", "limited"])
        #expect(!types.contains("limit_cleared"))
    }

    /// The state file goes after the events and the status file last, so a rebuild that let the
    /// lock go before any of its writes no longer holds it at one of these two.
    @Test func aRebuildHoldsTheStatusLockUntilItsLastWrite() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        let writer = NoFollowWriter(root: context.dataRoot)
        let names = [StatusBuilder.currentName, StatusBuilder.statusName]
        let writes = Counter()
        let unlocked = Counter()
        // Other tests write files of these names at the same time, each on another thread.
        let mine = pthread_mach_thread_np(pthread_self())
        for name in names {
            NoFollowWriter.beforeRename.set(name) {
                guard pthread_mach_thread_np(pthread_self()) == mine else { return }
                writes.add()
                if let free = try writer.acquireLock(
                    folders: Layout.locksFolders, name: StatusBuilder.lockName, wait: 0)
                {
                    free.release()
                    unlocked.add()
                }
            }
        }
        defer { for name in names { NoFollowWriter.beforeRename.set(name, nil) } }
        #expect(try StatusBuilder.rebuild(context: context, lockWait: 240) != nil)
        #expect(writes.value == names.count)
        #expect(unlocked.value == 0, "the rebuild wrote after it let the status lock go")
        #expect(try takeStatusLock(context) != nil, "the rebuild kept the status lock")
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() {
        lock.lock()
        count += 1
        lock.unlock()
    }
    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

/// Foreign and read-back text never reaches the terminal raw.
@Suite struct ForeignTextCLITests {
    let esc: UInt8 = 0x1B
    let bel: UInt8 = 0x07

    func setUp() throws -> CLIHome {
        let cli = try CLIHome()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(
            accounts: [
                Account(
                    label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                    expectedPlanTier: "max_20x")
            ])
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        return cli
    }

    func plain(_ out: Support.Output) -> Bool {
        !(out.stdout + out.stderr).contains(esc) && !(out.stdout + out.stderr).contains(bel)
    }

    func text(_ out: Support.Output) -> String { String(decoding: out.stdout, as: UTF8.self) }

    @Test func aSessionIdWithControlCharactersIsNotPrintedAndMakesInUseUnknown() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let sessions = cli.home.appendingPathComponent(".claude/sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let launch =
            cli.dataRoot.appendingPathComponent(["lau", "nch"].joined()).path
            + "/main/l-0a0b0c0d.json"
        let record: [String: Any] = [
            "pid": Int(getpid()), "sessionId": "\u{1B}]0;x\u{07}", "name": "w\u{1B}[31m",
            "args": ["--settings", launch],
        ]
        try JSONSerialization.data(withJSONObject: record).write(
            to: sessions.appendingPathComponent("1.json"))
        _ = try cli.run(["refresh"])
        let doctor = try cli.run(["doctor"])
        let table = try cli.run(["status"])
        let doc = try cli.run(["status", "--json"])
        for out in [doctor, table, doc] {
            #expect(plain(out))
            #expect(!text(out).contains("]0;x"))
        }
        #expect(text(doctor).contains("in-use is unknown"))
        #expect(text(table).contains("in use unknown"))
        #expect(text(doc).contains("\"unknown\" : true") || text(doc).contains("\"unknown\":true"))
        #expect(!cli.read("state/status.json").contains("]0;x"))
    }

    @Test func aBadKeyInCurrentJsonIsADamagedRecordAndNeverBecomesALabel() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let url = cli.dataRoot.appendingPathComponent("state/current.json")
        var root = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var accounts = try #require(root["accounts"] as? [String: Any])
        accounts["\u{1B}]0;x\u{07}"] = accounts["main"]
        accounts["main"] = nil
        root["accounts"] = accounts
        try JSONSerialization.data(withJSONObject: root).write(to: url)
        let status = try cli.run(["status"])
        let events = try cli.run(["events"])
        let eventsJson = try cli.run(["events", "--json"])
        for out in [status, events, eventsJson] {
            #expect(plain(out))
            #expect(!text(out).contains("]0;x"))
        }
        #expect(!cli.read("state/events.jsonl").contains("]0;x"))
        #expect(!cli.read("state/current.json").contains("]0;x"))
    }

    /// A token typed in the place of a label is never printed back by a command that refuses it.
    @Test func aTokenTypedInThePlaceOfALabelIsNeverPrintedBack() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let token = Canary.realShapeToken()
        let prefix = String(token.prefix(20))
        let calls: [[String]] = [
            ["login", token], ["logout", token], ["refresh", "--label", token],
            ["init", "--label", token], ["run", token], ["trust", "ensure", token],
            ["link", token],
            ["unlink", token], ["verify", token], ["share-sessions", token, "on"],
            ["signin-noted", token, "--ends-at", "2026-12-31T00:00:00Z"],
            ["pick", "--task", token],
        ]
        for arguments in calls {
            let out = try cli.run(arguments)
            let said = text(out) + String(decoding: out.stderr, as: UTF8.self)
            #expect(!said.contains(prefix), "\(arguments.first ?? ""): printed the token back")
            #expect(out.status != 0, "\(arguments.first ?? "")")
        }
    }

    /// The text form says what the JSON answer's `gap` and `more` say, so a caller that reads on
    /// from its cursor is not told "No events." for a record that started over.
    @Test func theTextOfEventsSaysWhenEventsAreMissingAndWhenMoreFollow() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let state = cli.dataRoot.appendingPathComponent("state")
        try FileManager.default.createDirectory(
            at: state, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var record =
            "{\"createdAt\":\"2026-11-09T21:00:00Z\",\"header\":true,\"recordId\":\"r-x\"}\n"
        for seq in 1...3 {
            record +=
                "{\"accountKey\":\"k\",\"at\":\"2026-11-09T21:0\(seq):00Z\",\"label\":\"main\","
                + "\"seq\":\(seq),\"text\":\"Account added.\",\"type\":\"account_added\"}\n"
        }
        let file = state.appendingPathComponent("events.jsonl")
        try record.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let missing = text(try cli.run(["events", "--after", "120"]))
        #expect(missing.contains(Messages.eventsGap), "\(missing)")
        #expect(!missing.contains("No events."), "\(missing)")
        let more = text(try cli.run(["events", "--limit", "1"]))
        #expect(more.contains(Messages.eventsMore(cursor: 1)), "\(more)")
        let all = text(try cli.run(["events"]))
        #expect(!all.contains(Messages.eventsGap) && !all.contains("More events follow"), "\(all)")
    }

    @Test func eventsAndHistoryTextNeverCarryAStoredControlCharacter() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let events = cli.dataRoot.appendingPathComponent("state/events.jsonl")
        let stored = try String(contentsOf: events, encoding: .utf8)
        try stored.replacingOccurrences(of: "Account added.", with: "hi\\u001b[31m\\u0007")
            .write(to: events, atomically: true, encoding: .utf8)
        let shown = try cli.run(["events"])
        let shownJson = try cli.run(["events", "--json"])
        #expect(plain(shown) && plain(shownJson))
        #expect(text(shown).contains("hi"))

        let history = cli.dataRoot.appendingPathComponent("state/history/main.jsonl")
        let line = try #require(
            String(contentsOf: history, encoding: .utf8).split(separator: "\n").first)
        let bad = line.replacingOccurrences(
            of: "\"state\":\"ok\"", with: "\"state\":\"\\u001b[2J\"")
        let good = try String(contentsOf: history, encoding: .utf8)
        try (good + bad + "\n").write(to: history, atomically: true, encoding: .utf8)
        let hist = try cli.run(["history"])
        let histJson = try cli.run(["history", "--json"])
        #expect(plain(hist) && plain(histJson))
        #expect(!text(histJson).contains("[2J"))
        #expect(text(hist).contains("main: 1 reading"))
    }

    @Test func anEmailWithAHiddenCharacterIsNeverRawInTheStatus() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = try ConfigStore(context: context).loadRequired()
        config.accounts[0].email = "ma\u{200B}in@example.com"
        try ConfigStore(context: context).save(config)
        _ = try cli.run(["refresh"])
        let cached = try cli.run(["status", "--json", "--cached"])
        let file = try Data(contentsOf: cli.dataRoot.appendingPathComponent("state/status.json"))
        for data in [cached.stdout, file] {
            #expect(!String(decoding: data, as: UTF8.self).contains("\u{200B}"))
            #expect(String(decoding: data, as: UTF8.self).contains("ma"))
        }
    }

    @Test func aBadRecordIdInTheEventsHeaderIsNeverPrinted() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        _ = try cli.run(["refresh"])
        let url = cli.dataRoot.appendingPathComponent("state/events.jsonl")
        var lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
            .map(String.init)
        var header = try #require(
            JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
        header["recordId"] = "\u{9B}2J\u{1B}]0;x\u{07}"
        lines[0] = String(
            decoding: try JSONSerialization.data(withJSONObject: header), as: UTF8.self)
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        let shown = try cli.run(["events"])
        let shownJson = try cli.run(["events", "--json"])
        for out in [shown, shownJson] {
            #expect(plain(out))
            #expect(!text(out).contains("]0;x") && !text(out).contains("\u{9B}"))
        }
        let object = try #require(
            JSONSerialization.jsonObject(with: shownJson.stdout) as? [String: Any])
        #expect(object["recordId"] is NSNull)
    }

    @Test func aBadFingerprintInTheHookRecordIsNeverPrinted() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.settings(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"x"}]}]}}"#)
        let record = HookRecord(context: ToolContext(home: cli.home, ambient: [:]))
        try record.record(try record.readSettings())
        let url = cli.dataRoot.appendingPathComponent("links.json")
        var root = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var folder = try #require(root["defaultFolder"] as? [String: Any])
        var hooks = try #require(folder["hooks"] as? [[String: Any]])
        hooks[0]["fingerprint"] = "\u{1B}]0;x\u{07}" + String(repeating: "a", count: 58)
        folder["hooks"] = hooks
        root["defaultFolder"] = folder
        try JSONSerialization.data(withJSONObject: root).write(to: url)
        let out = try cli.runOnTerminal(["link", "--accept-source-change"], typing: "nope\n")
        #expect(plain(out))
        #expect(!text(out).contains("]0;x"))
        #expect(text(out).contains("No hook record exists"))
    }
}
