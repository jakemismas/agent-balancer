import Foundation
import Testing

@testable import Core

/// The fields `status --json` adds for callers (`windows`, `fiveHourSuggestion`, `settings`) and
/// the old fields they sit beside, pinned by recorded status files.
@Suite(.localZone("UTC")) struct StatusContractTests {
    static let now = StatusBuilderTests.now
    let now = StatusContractTests.now
    static let day = 86_400.0

    func account(
        _ label: String = "main", kind: String = Kind.login, noLimit: [String]? = nil,
        role: String = Role.pool
    ) -> Account {
        Account(
            label: label, kind: kind, role: role, email: "\(label)@example.com",
            expectedPlanTier: "max_20x", accountKey: "key-\(label)", noLimit: noLimit)
    }

    func window(_ used: Double, resets: TimeInterval, ago: TimeInterval = 240) -> WindowReading {
        WindowReading(
            usedPercent: used, resetsAt: now.addingTimeInterval(resets),
            readAt: now.addingTimeInterval(-ago))
    }

    func build(
        _ accounts: [Account], readings: [String: Reading] = [:],
        observations: StatusObservations = .init(), tokens: [String: TokenInfo] = [:],
        suggestions: [String: FiveHourSuggestion] = [:], showFable: Bool = false,
        limitedAt: Int? = nil
    ) -> StatusBuild {
        var config = Config(accounts: accounts)
        config.menu.showFable = showFable
        if let limitedAt { config.picker.limitedAtPercent = limitedAt }
        return StatusBuilder.build(
            config: config, readings: readings, previous: CurrentFile(),
            observations: observations, sessions: .empty, tokens: tokens,
            launchExists: { _ in true }, now: now, suggestions: suggestions,
            settingsFile: statusFileShown)
    }

    func golden(_ name: String, _ document: StatusDocument) throws {
        let data = try StatusDocument.encoder().encode(document) + Data([0x0A])
        let url = StatusBuilderTests.goldenFolder.appendingPathComponent("status-\(name).json")
        guard let saved = FileManager.default.contents(atPath: url.path) else {
            try data.write(to: url)
            Issue.record("Recorded the golden file status-\(name).json. Review it and run again.")
            return
        }
        #expect(
            String(decoding: saved, as: UTF8.self) == String(decoding: data, as: UTF8.self),
            "golden status-\(name).json")
    }

    /// A reading with the three named windows and four others, in no useful order.
    func wideReading() -> Reading {
        var windows: [String: WindowReading] = [
            "seven_day_sonnet": window(4, resets: 3 * Self.day),
            WindowName.sevenDay: window(22, resets: 2 * Self.day),
            "zeta_extra": window(1, resets: 10 * Self.day),
            WindowName.fiveHour: window(9, resets: 9_000),
            "seven_day_opus": window(7.25, resets: 3 * Self.day),
            "alpha_extra": window(0, resets: 5 * Self.day),
        ]
        windows["alpha_extra"]?.resetsAt = nil
        let fable = FableReading(
            source: ReadingSource.probe, usedPercent: 31.04,
            resetsAt: now.addingTimeInterval(4 * Self.day),
            readAt: now.addingTimeInterval(-300), weeklyUsedPercentAtRead: 22)
        return Reading(readAt: now.addingTimeInterval(-240), windows: windows, fable: fable)
    }

    // MARK: windows

    @Test func windowsListsEveryStoredWindowInTheFixedOrder() throws {
        let built = build([account()], readings: ["main": wideReading()])
        let names = built.document.accounts[0].windows.map(\.name)
        #expect(
            names == [
                "five_hour", "seven_day", "seven_day_overage_included", "alpha_extra",
                "seven_day_opus", "seven_day_sonnet", "zeta_extra",
            ])
        try golden("contract-windows", built.document)
    }

    @Test func eachWindowCarriesItsOwnValuesAndTheReadingsSource() throws {
        let row = build([account()], readings: ["main": wideReading()]).document.accounts[0]
        let byName = Dictionary(uniqueKeysWithValues: row.windows.map { ($0.name, $0) })
        #expect(byName["five_hour"]?.usedPercent == 9)
        #expect(byName["seven_day_opus"]?.usedPercent == 7.3)
        #expect(byName["seven_day_opus"]?.resetsAt == now.addingTimeInterval(3 * Self.day))
        #expect(byName["alpha_extra"]?.resetsAt == nil)
        #expect(byName["seven_day"]?.readAt == now.addingTimeInterval(-240))
        #expect(byName["seven_day_overage_included"]?.usedPercent == 31)
        #expect(byName["seven_day_overage_included"]?.readAt == now.addingTimeInterval(-300))
        #expect(row.windows.allSatisfy { $0.source == "probe" })
        #expect(byName["seven_day"]?.usedPercent == row.weekly.usedPercent)
        #expect(byName["five_hour"]?.usedPercent == row.fiveHour?.usedPercent)
    }

    @Test func aRowWithNoReadingHasAnEmptyListAndAnEstimateHasNoFableWindow() {
        #expect(build([account()]).document.accounts[0].windows.isEmpty)
        var estimated = wideReading()
        estimated.fable = FableReading.estimate(weeklyUsedPercent: 22, capPercentOfWeekly: 40)
        estimated.source = ReadingSource.estimate
        let row = build([account()], readings: ["main": estimated]).document.accounts[0]
        #expect(!row.windows.map(\.name).contains("seven_day_overage_included"))
        #expect(row.windows.allSatisfy { $0.source == "estimate" })
    }

    @Test func aRowWithoutAFiveHourWindowListsNoFiveHourEntry() {
        var reading = wideReading()
        reading.windows[WindowName.fiveHour] = nil
        let row = build([account()], readings: ["main": reading]).document.accounts[0]
        #expect(row.windows.first?.name == "seven_day")
        #expect(row.fiveHour == nil)
    }

    @Test func theOrderHoldsForEveryMixOfTheNamedWindows() {
        let named = [WindowName.fiveHour, WindowName.sevenDay, WindowName.fable]
        let others = ["b_two", "a_one", "seven_day_opus", "zz"]
        for mask in 0..<8 {
            for count in 0...others.count {
                let chosen = named.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(
                    \.element)
                let names = (others.prefix(count) + chosen).reversed().map { $0 }
                let ordered = NamedWindowStatus.order(names)
                #expect(Set(ordered) == Set(names), "\(mask) \(count)")
                #expect(ordered.prefix(chosen.count).map { $0 } == chosen, "\(mask) \(count)")
                #expect(Array(ordered.dropFirst(chosen.count)) == others.prefix(count).sorted())
            }
        }
    }

    // MARK: fiveHourSuggestion

    @Test func aSuggestionIsShownOnItsRowAndNowhereElse() throws {
        let since = now.addingTimeInterval(-9 * Self.day)
        let suggestion = FiveHourSuggestion(
            since: since, command: FiveHourSuggestion.command(label: "main"))
        var reading = wideReading()
        reading.windows[WindowName.fiveHour] = nil
        let built = build(
            [account(), account("other")], readings: ["main": reading, "other": reading],
            suggestions: ["main": suggestion])
        #expect(built.document.accounts[0].fiveHourSuggestion == suggestion)
        #expect(built.document.accounts[1].fiveHourSuggestion == nil)
        try golden("contract-suggestion", built.document)
    }

    @Test func theSuggestionKeysAreSinceAndCommandOnly() throws {
        let suggestion = FiveHourSuggestion(
            since: now.addingTimeInterval(-8 * Self.day),
            command: "agent-balancer config set main no-limit five_hour")
        let document = build([account()], suggestions: ["main": suggestion]).document
        let data = try StatusDocument.encoder().encode(document)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let row = try #require((root["accounts"] as? [[String: Any]])?.first)
        let object = try #require(row["fiveHourSuggestion"] as? [String: Any])
        #expect(Set(object.keys) == ["since", "command"])
        #expect(object["since"] as? String == "2026-11-01T21:10:00Z")
        let none = try StatusDocument.encoder().encode(build([account()]).document)
        let bare = try #require(JSONSerialization.jsonObject(with: none) as? [String: Any])
        let bareRow = try #require((bare["accounts"] as? [[String: Any]])?.first)
        #expect(bareRow["fiveHourSuggestion"] is NSNull)
    }

    // MARK: settings

    @Test(arguments: [true, false]) func settingsReportsTheFableSetting(on: Bool) throws {
        let built = build([account()], readings: ["main": wideReading()], showFable: on)
        #expect(built.document.settings.showFable == on)
        try golden("contract-settings-\(on ? "fable-on" : "fable-off")", built.document)
    }

    /// `settings.limitedAtPercent` is the picker's setting, a number, 95 when config.json sets
    /// none, and the app reads back what the status wrote.
    @Test(arguments: [nil, 1, 70, 85, 95, 100] as [Int?])
    func settingsReportsTheLimitSetting(limit: Int?)
        throws
    {
        let built = build([account()], readings: ["main": wideReading()], limitedAt: limit)
        #expect(built.document.settings.limitedAtPercent == limit ?? 95)
        let data = try StatusDocument.encoder().encode(built.document)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let settings = try #require(root["settings"] as? [String: Any])
        #expect(settings["limitedAtPercent"] as? Int == limit ?? 95)
        guard case .loaded(let snapshot) = StatusSnapshot.parse(data) else {
            Issue.record("the status did not load")
            return
        }
        #expect(snapshot.limitedAtPercent == Double(limit ?? 95))
    }

    // MARK: shared sessions

    /// The key is on every row, null where the kind has no sessions of its own to share, and the
    /// app reads back what the status wrote.
    @Test func eachRowSaysWhetherItsSessionsAreShared() throws {
        let accounts = [
            account("main"), account("tok", kind: Kind.token), account("on", kind: Kind.folder),
            account("off", kind: Kind.folder), account("cut", kind: Kind.folder),
        ]
        func info(_ state: SessionsLink.State) -> FolderInfo {
            FolderInfo(
                facts: FolderFacts(verdict: .ok, sharesSettings: true), display: "~/x",
                sessions: state)
        }
        let document = StatusBuilder.build(
            config: Config(accounts: accounts), readings: [:], previous: CurrentFile(),
            observations: .init(), sessions: .empty, tokens: [:], launchExists: { _ in true },
            now: now, folders: ["on": info(.shared), "off": info(.off), "cut": info(.broken)],
            settingsFile: statusFileShown
        ).document
        let expected: [Bool?] = [nil, nil, true, false, false]
        #expect(document.accounts.map(\.sessionsShared) == expected)
        #expect(
            document.accounts.map { $0.warnings.map(\.code).contains("sessions_link_broken") }
                == [false, false, false, false, true])
        let data = try StatusDocument.encoder().encode(document)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try #require(root["accounts"] as? [[String: Any]])
        #expect(rows.allSatisfy { $0["sessionsShared"] != nil })
        #expect(rows[0]["sessionsShared"] is NSNull && rows[2]["sessionsShared"] as? Bool == true)
        guard case .loaded(let snapshot) = StatusSnapshot.parse(data) else {
            Issue.record("the status did not load")
            return
        }
        #expect(snapshot.accounts.map(\.sessionsShared) == expected)
        // A status without the key, or with an odd value, still loads and shares nothing.
        for text in ["\"other\" : true", "\"sessionsShared\" : \"yes\""] {
            let odd = String(decoding: data, as: UTF8.self).replacingOccurrences(
                of: "\"sessionsShared\" : true", with: text)
            guard case .loaded(let older) = StatusSnapshot.parse(Data(odd.utf8)) else {
                Issue.record("the status did not load with \(text)")
                continue
            }
            #expect(older.accounts.count == 5 && older.accounts[2].sessionsShared == nil)
        }
    }

    // MARK: sign-in

    /// One row per level: a login account far from its end, within 14 days, within 3 days and
    /// ended, a folder account with a text end, and a token account near its year.
    func levelsDocument() -> StatusDocument {
        var observations = StatusObservations()
        func check(_ label: String, text: Double, latest: Double?) {
            observations.auth[label] = AuthObservation(
                error: nil, planTier: "max_20x",
                loginExpiresAt: latest.map { now.addingTimeInterval($0 * Self.day) },
                signedIn: true, signInEndsFirst: now.addingTimeInterval(text * Self.day))
        }
        check("ok", text: 30, latest: 33)
        check("notice", text: 10, latest: 13)
        check("warning", text: 2, latest: 5)
        check("ended", text: -4, latest: -1)
        check("folder", text: 2.5, latest: 5)
        let accounts = [
            account("ok"), account("notice"), account("warning"), account("ended"),
            account("folder", kind: Kind.folder), account("token", kind: Kind.token),
        ]
        let tokens = [
            "token": TokenInfo(usable: true, modified: now.addingTimeInterval(-355 * Self.day))
        ]
        return build(accounts, observations: observations, tokens: tokens).document
    }

    @Test func eachSignInLevelAndSourceIsRecorded() throws {
        let document = levelsDocument()
        let levels = document.accounts.map { $0.signIn?.level }
        #expect(levels == ["ok", "notice", "warning", "error", "warning", "notice"])
        #expect(
            document.accounts.map { $0.signIn?.endsSource } == [
                "auth-text", "auth-text", "auth-text", "auth-text", "auth-text", "token-estimate",
            ])
        #expect(
            document.accounts.map { $0.signIn?.command == nil } == [
                true, false, false, false, false, false,
            ])
        try golden("contract-signin-levels", document)
    }

    @Test func theNoticedEndIsRecordedBesideTheLevelsAndOnlyForItsOwnRow() throws {
        let plain = levelsDocument()
        var observations = StatusObservations()
        func check(_ label: String, text: Double, latest: Double?) {
            observations.auth[label] = AuthObservation(
                error: nil, planTier: "max_20x",
                loginExpiresAt: latest.map { now.addingTimeInterval($0 * Self.day) },
                signedIn: true, signInEndsFirst: now.addingTimeInterval(text * Self.day))
        }
        check("ok", text: 30, latest: 33)
        check("notice", text: 10, latest: 13)
        check("warning", text: 2, latest: 5)
        check("ended", text: -4, latest: -1)
        let accounts = ["ok", "notice", "warning", "ended"].map { account($0) }
        // One notice is for the end shown, one for an end the sign-in has moved past.
        let notices = [
            "warning": now.addingTimeInterval(2 * Self.day),
            "ended": now.addingTimeInterval(-9 * Self.day),
        ]
        var config = Config(accounts: accounts)
        config.menu.showFable = false
        let document = StatusBuilder.build(
            config: config, readings: [:], previous: CurrentFile(), observations: observations,
            sessions: .empty, tokens: [:], launchExists: { _ in true }, now: now,
            notices: notices, settingsFile: statusFileShown
        ).document
        let held = document.accounts.map { $0.signIn?.notifiedEndsAt }
        #expect(held == [nil, nil, notices["warning"], notices["ended"]])
        // Nothing else in any row changed from the plain build.
        for (row, bare) in zip(document.accounts, plain.accounts) {
            var copy = row
            copy.signIn?.notifiedEndsAt = nil
            #expect(copy.signIn?.endsAt == bare.signIn?.endsAt)
            #expect(copy.signIn?.level == bare.signIn?.level)
        }
        try golden("contract-signin-notified", document)
    }

    // MARK: the event follows the earliest end

    func expiring(text: Double, latest: Double, previous: CurrentFile = CurrentFile())
        -> StatusBuild
    {
        var observations = StatusObservations()
        observations.auth["main"] = AuthObservation(
            error: nil, planTier: "max_20x",
            loginExpiresAt: now.addingTimeInterval(latest * Self.day), signedIn: true,
            signInEndsFirst: now.addingTimeInterval(text * Self.day))
        return StatusBuilder.build(
            config: Config(accounts: [account()]), readings: [:], previous: previous,
            observations: observations, sessions: .empty, tokens: [:],
            launchExists: { _ in true }, now: now, settingsFile: statusFileShown)
    }

    @Test func theExpiringEventNamesTheEarliestEndNotTheLaterOne() throws {
        // The text end is Dec 11 (2 days), the JSON end Dec 14 (5 days).
        let built = expiring(text: 2, latest: 5)
        let event = try #require(built.events.first { $0.type == "login_expiring" })
        #expect(event.text == "Login expires Nov 11.")
        #expect(built.document.accounts[0].warnings.map(\.text) == ["Login expires Nov 11."])
    }

    @Test func theExpiringEventFiresWhenOnlyTheEarlierEndIsWithinFourteenDays() {
        // The later end is 15 days away, so the old rule on the later end would stay silent.
        let built = expiring(text: 13, latest: 15)
        #expect(built.events.contains { $0.type == "login_expiring" })
        let silent = expiring(text: 15, latest: 17)
        #expect(!silent.events.contains { $0.type == "login_expiring" })
    }

    @Test func theExpiringEventIsOncePerEarliestDayAndRepeatsWhenItMoves() {
        let first = expiring(text: 5, latest: 8)
        #expect(first.events.filter { $0.type == "login_expiring" }.count == 1)
        // The later end moves, the earliest day stays: nothing new.
        let same = expiring(text: 5, latest: 9, previous: first.current)
        #expect(!same.events.contains { $0.type == "login_expiring" })
        // The earliest end moves: a new event.
        let moved = expiring(text: 6, latest: 9, previous: first.current)
        #expect(moved.events.filter { $0.type == "login_expiring" }.count == 1)
    }

    // MARK: a rebuild reads the history for the suggestion

    func history(_ t: TestHome, label: String, key: String, days: [Double], five: Bool = false)
        throws
    {
        let h = ReadingHistory(context: t.context)
        for (index, ago) in days.enumerated() {
            let at = now.addingTimeInterval(-ago * Self.day)
            var windows = [
                WindowName.sevenDay: WindowReading(
                    usedPercent: Double(index + 1), resetsAt: nil, readAt: at)
            ]
            if five {
                windows[WindowName.fiveHour] = WindowReading(
                    usedPercent: 1, resetsAt: nil, readAt: at)
            }
            let line = StatusBuilder.historyLine(
                account: Account(
                    label: label, kind: Kind.login, role: Role.pool, accountKey: key),
                reading: Reading(readAt: at, windows: windows), state: "ok")
            try h.append(line, label: label)
        }
    }

    func rebuilt(
        noLimit: [String]? = nil, current five: Bool = false, showFable: Bool = false,
        limitedAt: Int? = nil, role: String = Role.main
    ) throws -> StatusDocument {
        let t = try TestHome()
        let context = t.context
        var config = Config(accounts: [account("main", noLimit: noLimit, role: role)])
        config.menu.showFable = showFable
        if let limitedAt { config.picker.limitedAtPercent = limitedAt }
        try ConfigStore(context: context).save(config)
        let at = now.addingTimeInterval(-300)
        var windows = [
            WindowName.sevenDay: WindowReading(usedPercent: 20, resetsAt: nil, readAt: at)
        ]
        if five {
            windows[WindowName.fiveHour] = WindowReading(
                usedPercent: 2, resetsAt: nil, readAt: at)
        }
        try ReadingStore(context: context).save(
            Reading(readAt: at, windows: windows), label: "main")
        try history(t, label: "main", key: "key-main", days: [9, 5, 1])
        let document = try #require(try StatusBuilder.rebuild(context: context, now: now))
        withExtendedLifetime(t) {}
        return document
    }

    /// A pool account has no advice: the tool decides it from the readings. A main account keeps
    /// it, as its guard is never lifted by a guess.
    @Test func aRebuildSuggestsAfterSevenDaysWithNoFiveHourWindow() throws {
        #expect(try rebuilt(role: Role.pool).accounts[0].fiveHourSuggestion == nil)
        let document = try rebuilt()
        let suggestion = try #require(document.accounts[0].fiveHourSuggestion)
        #expect(suggestion.since == now.addingTimeInterval(-9 * Self.day))
        #expect(suggestion.command == "agent-balancer config set main no-limit five_hour")
    }

    /// A rebuild at `at` that finds the stored reading dropped, then a reading with only the week
    /// one minute later, and further rebuilds at `later`, each with another use. Returns the
    /// suggestion of the last rebuild at `now`.
    func afterADrop(
        history days: [Double], five: Bool, dropped ago: Double, later: [Double]
    ) throws -> [FiveHourSuggestion?] {
        let t = try TestHome()
        let context = t.context
        try ConfigStore(context: context).save(Config(accounts: [account("main", role: Role.main)]))
        try history(t, label: "main", key: "key-main", days: days, five: five)
        var drop = StatusObservations()
        drop.readingDropped = ["main"]
        let droppedAt = now.addingTimeInterval(-ago * Self.day)
        try StatusBuilder.rebuild(context: context, observations: drop, now: droppedAt)
        var seen: [FiveHourSuggestion?] = []
        for (index, when)
            in ([droppedAt.addingTimeInterval(60)]
            + later.map { now.addingTimeInterval(-$0 * Self.day) } + [now]).enumerated()
        {
            let weekly = WindowReading(
                usedPercent: Double(40 + index), resetsAt: nil, readAt: when)
            try ReadingStore(context: context).save(
                Reading(readAt: when, windows: [WindowName.sevenDay: weekly]), label: "main")
            let document = try #require(try StatusBuilder.rebuild(context: context, now: when))
            seen.append(document.accounts[0].fiveHourSuggestion)
        }
        withExtendedLifetime(t) {}
        return seen
    }

    /// The window the old sign-in showed no longer counts after its reading is dropped, so the
    /// seven days start again from the first reading of the new sign-in.
    @Test func aDroppedReadingStartsTheSevenDaysAgain() throws {
        let seen = try afterADrop(history: [20, 12], five: true, dropped: 9, later: [5, 1])
        let found = try #require(seen.last ?? nil)
        #expect(found.since == now.addingTimeInterval(-9 * Self.day + 60))
        let early = try afterADrop(history: [20, 12], five: true, dropped: 6, later: [5, 1])
        #expect(early.last == .some(nil))
    }

    @Test func theAdviceDoesNotCountTheOldSignInsWeeksWithNoWindow() throws {
        let seen = try afterADrop(history: [30, 20, 10], five: false, dropped: 1.0 / 24, later: [])
        #expect(seen.allSatisfy { $0 == nil })
    }

    @Test func aRebuildSuggestsNothingWhenNoLimitHoldsOrAFiveHourWindowIsRead() throws {
        #expect(try rebuilt(noLimit: ["five_hour"]).accounts[0].fiveHourSuggestion == nil)
        #expect(try rebuilt(current: true).accounts[0].fiveHourSuggestion == nil)
    }

    @Test func aRebuildReportsTheFableSetting() throws {
        #expect(try rebuilt(showFable: true).settings.showFable)
        #expect(try !rebuilt(showFable: false).settings.showFable)
    }

    /// The rebuild `status --cached` runs reports the limit from config.json, as a refresh does.
    @Test func aRebuildReportsTheLimitSetting() throws {
        #expect(try rebuilt(limitedAt: 85).settings.limitedAtPercent == 85)
        #expect(try rebuilt().settings.limitedAtPercent == 95)
    }

    // MARK: the old fields

    static let oldRowKeys: Set<String> = [
        "label", "email", "role", "kind", "fullLogin", "configDir", "accountKey", "endingSoon",
        "linked", "state", "stateSince", "limited", "error", "warnings", "planTier", "weekly",
        "fable", "fiveHour", "readingsAge", "inUse", "endsAt", "loginExpiresAt",
        "loginExpiresSource", "reserve",
    ]

    @Test func everyOldFieldKeepsItsNameAndTypeInTheRecordedFiles() throws {
        let data = try StatusDocument.encoder().encode(
            build([account()], readings: ["main": wideReading()], showFable: true).document)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(
            Set(root.keys) == [
                "schemaVersion", "generatedAt", "banner", "accounts", "next", "settings",
            ])
        #expect(root["schemaVersion"] as? Int == 1)
        let row = try #require((root["accounts"] as? [[String: Any]])?.first)
        #expect(Self.oldRowKeys.isSubset(of: Set(row.keys)))
        #expect(
            Set(row.keys).subtracting(Self.oldRowKeys) == [
                "signIn", "windows", "fiveHourSuggestion", "sessionsShared",
            ])
        #expect(row["label"] is String && row["state"] is String && row["warnings"] is [Any])
        #expect(row["weekly"] is [String: Any] && row["fable"] is [String: Any])
        #expect(row["fiveHour"] is [String: Any] && row["readingsAge"] is Int)
        #expect(row["inUse"] is [String: Any] && row["fullLogin"] is Bool)
        #expect(row["loginExpiresAt"] is NSNull && row["signIn"] is NSNull)
        #expect(row["windows"] is [[String: Any]])
        let weekly = try #require(row["weekly"] as? [String: Any])
        #expect(Set(weekly.keys) == ["usedPercent", "resetsAt", "source", "readAt"])
        let settings = try #require(root["settings"] as? [String: Any])
        #expect(settings["showFable"] as? Bool == true)
        #expect(Set(settings.keys) == ["showFable", "limitedAtPercent", "maxReadingAgeMinutes"])
        #expect(settings["limitedAtPercent"] as? Int == 95)
        let first = try #require((row["windows"] as? [[String: Any]])?.first)
        #expect(Set(first.keys) == ["name", "usedPercent", "resetsAt", "readAt", "source"])
    }
}
