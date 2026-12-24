import Foundation
import Testing

@testable import Core

/// `config set <label> no-limit`, and what `config show`, `status` and `pick` make of the
/// setting, end to end against the fake `claude`.
@Suite struct NoLimitCLITests {
    func setUp(_ accounts: [Account]) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: accounts)
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        return cli
    }

    func login(role: String = Role.pool, noLimit: [String]? = nil) -> Account {
        Account(
            label: "main", kind: Kind.login, role: role, email: "main@example.com",
            expectedPlanTier: "max_20x", noLimit: noLimit)
    }

    func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    func object(_ out: Support.Output) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
    }

    /// The account's object in `config.json` as saved.
    func saved(_ cli: CLIHome, _ label: String = "main") throws -> [String: Any] {
        let data = Data(cli.read("config.json").utf8)
        let config = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let accounts = try #require(config["accounts"] as? [[String: Any]])
        return try #require(accounts.first { $0["label"] as? String == label })
    }

    func backups(_ cli: CLIHome) -> Int {
        let folder = cli.dataRoot.appendingPathComponent("backups").path
        return (try? FileManager.default.contentsOfDirectory(atPath: folder))?.count ?? 0
    }

    /// Makes the fake `claude` reply with the weekly window and, when given, the 5-hour one.
    func reply(_ cli: CLIHome, fiveHour: Double? = nil) throws {
        let now = Int(Date().timeIntervalSince1970)
        var windows = "\"seven_day\":{\"utilization\":0.1,\"resetsAt\":\(now + 3 * 86_400)}"
        if let fiveHour {
            windows =
                "\"five_hour\":{\"utilization\":\(fiveHour),\"resetsAt\":\(now + 3_600)}," + windows
        }
        try cli.fake(
            "probe.jsonl",
            "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"status\":\"allowed\","
                + "\"unifiedWindows\":{\(windows)}}}\n")
    }

    /// The status document without the two fields that change by themselves between runs.
    func steady(_ out: Support.Output) throws -> [String: Any] {
        var document = try object(out)
        document["generatedAt"] = nil
        let rows = try #require(document["accounts"] as? [[String: Any]])
        document["accounts"] = rows.map { row -> [String: Any] in
            var row = row
            row["readingsAge"] = nil
            return row
        }
        return document
    }

    // MARK: config set

    @Test func configSetTurnsNoLimitOnAndOff() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        let before = try saved(cli)
        let backupsBefore = backups(cli)

        let on = try cli.run(["config", "set", "main", "no-limit", "five_hour"])
        #expect(on.status == 0, "\(text(on.stderr))")
        #expect(text(on.stdout) == "Updated no-limit for 'main'.\n")
        #expect(try saved(cli)["noLimit"] as? [String] == ["five_hour"])
        #expect(backups(cli) == backupsBefore + 1)
        let shown = text(try cli.run(["config", "show"]).stdout)
        #expect(shown.contains("account main\n"))
        #expect(shown.contains("\n  no-limit: five_hour (set by you)\n"))

        // none says the plan has the limit: a key of its own, because 1.5.0 refuses an empty list.
        let none = try cli.run(["config", "set", "main", "no-limit", "none"])
        #expect(none.status == 0, "\(text(none.stderr))")
        #expect(text(none.stdout) == "Updated no-limit for 'main'.\n")
        #expect(try saved(cli)["noLimit"] == nil)
        #expect(try saved(cli)["detectNoLimit"] as? Bool == false)
        #expect(
            text(try cli.run(["config", "show"]).stdout).contains(
                "\n  no-limit: none (this plan has a 5-hour limit, the tool does not guess)\n"))

        // auto hands the decision back to the tool: the key is gone, the default of every account.
        let off = try cli.run(["config", "set", "main", "no-limit", "auto"])
        #expect(off.status == 0, "\(text(off.stderr))")
        #expect(text(off.stdout) == "Updated no-limit for 'main'.\n")
        #expect(NSDictionary(dictionary: try saved(cli)) == NSDictionary(dictionary: before))
        #expect(
            text(try cli.run(["config", "show"]).stdout).contains(
                "\n  no-limit: auto (not detected)\n"))

        let bytes = cli.read("config.json")
        let kept = backups(cli)
        for value in ["seven_day", "fiveHour", "FIVE_HOUR", "5h", "true"] {
            let out = try cli.run(["config", "set", "main", "no-limit", value])
            #expect(out.status == 1, "\(value)")
            #expect(
                text(out.stderr).contains("no-limit must be five_hour, none or auto."),
                "\(value)")
        }
        let missing = try cli.run(["config", "set", "main", "no-limit"])
        #expect(missing.status == 1)
        #expect(
            text(missing.stderr).contains(
                "Usage: config set <label> email|ends|ending-soon|label|no-limit <value>"))
        let unknown = try cli.run(["config", "set", "main", "colour", "red"])
        #expect(unknown.status == 1)
        #expect(
            text(unknown.stderr).contains(
                "Unknown field 'colour'. Use email, ends, ending-soon, label, no-limit or fable-launches."
            ))
        let ghost = try cli.run(["config", "set", "ghost", "no-limit", "five_hour"])
        #expect(ghost.status == 1)
        #expect(text(ghost.stderr).contains("No account is labelled 'ghost'."))
        let chat = try cli.run(
            ["config", "set", "main", "no-limit", "five_hour"],
            env: ["CLAUDE_CODE_CHILD_SESSION": "1"])
        #expect(chat.status == 1)
        #expect(cli.read("config.json") == bytes)
        #expect(backups(cli) == kept)
    }

    @Test func anEmptyNoLimitListMeansNoKeyAndNoneHasItsOwn() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        let data = Data(cli.read("config.json").utf8)
        var config = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var accounts = try #require(config["accounts"] as? [[String: Any]])
        accounts[0]["noLimit"] = [String]()
        config["accounts"] = accounts
        try JSONSerialization.data(withJSONObject: config).write(
            to: cli.dataRoot.appendingPathComponent("config.json"))
        let shown = try cli.run(["config", "show"])
        #expect(shown.status == 0, "\(text(shown.stderr))")
        // The empty list says the same as no key, as the base tool reads it.
        #expect(text(shown.stdout).contains("  no-limit: auto ("))
        let none = try cli.run(["config", "set", "main", "no-limit", "none"])
        #expect(none.status == 0)
        #expect(try saved(cli)["noLimit"] == nil)
        #expect(try saved(cli)["detectNoLimit"] as? Bool == false)
        let list = try cli.run(["config", "set", "main", "no-limit", "five_hour"])
        #expect(list.status == 0)
        #expect(try saved(cli)["detectNoLimit"] == nil)
        #expect(try saved(cli)["noLimit"] as? [String] == ["five_hour"])
        #expect(try cli.run(["config", "set", "main", "no-limit", "none"]).status == 0)
        #expect(try saved(cli)["noLimit"] == nil)
        let auto = try cli.run(["config", "set", "main", "no-limit", "auto"])
        #expect(auto.status == 0, "\(text(auto.stderr))")
        #expect(try saved(cli)["noLimit"] == nil)
        #expect(try saved(cli)["detectNoLimit"] == nil)
    }

    // MARK: status

    @Test func statusShowsNoLimitOnlyWhileSet() throws {
        let spare = Account(label: "spare", kind: Kind.token, role: Role.pool)
        let cli = try setUp([login(), spare])
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh", "--label", "main"]).status == 0)
        let table = text(try cli.run(["status", "--cached"]).stdout)
        let document = try steady(try cli.run(["status", "--json", "--cached"]))
        let firstRows = try #require(document["accounts"] as? [[String: Any]])
        // The reading holds a 5-hour window, so the setting changes no pick.
        #expect(firstRows[0]["fiveHour"] is [String: Any])

        #expect(try cli.run(["config", "set", "main", "no-limit", "five_hour"]).status == 0)
        var lines = table.components(separatedBy: "\n")
        let row = try #require(lines.firstIndex { $0.hasPrefix("main [login, pool] ") })
        lines.insert("  no-limit: five_hour", at: row + 1)
        #expect(text(try cli.run(["status", "--cached"]).stdout) == lines.joined(separator: "\n"))
        var set = try steady(try cli.run(["status", "--json", "--cached"]))
        var rows = try #require(set["accounts"] as? [[String: Any]])
        #expect(rows[0]["noLimit"] as? [String] == ["five_hour"])
        #expect(rows[1]["noLimit"] == nil)
        rows[0]["noLimit"] = nil
        set["accounts"] = rows
        #expect(NSDictionary(dictionary: set) == NSDictionary(dictionary: document))

        // none adds no line and no key: `noLimit` is only the list a person set.
        #expect(try cli.run(["config", "set", "main", "no-limit", "none"]).status == 0)
        #expect(text(try cli.run(["status", "--cached"]).stdout) == table)
        let noneRows = try #require(
            try steady(try cli.run(["status", "--json", "--cached"]))["accounts"]
                as? [[String: Any]])
        #expect(noneRows[0]["noLimit"] == nil)
        #expect(try cli.run(["config", "set", "main", "no-limit", "auto"]).status == 0)
        #expect(text(try cli.run(["status", "--cached"]).stdout) == table)
        let after = try steady(try cli.run(["status", "--json", "--cached"]))
        #expect(NSDictionary(dictionary: after) == NSDictionary(dictionary: document))
    }

    // MARK: pick

    @Test func aMainAccountWithNoWindowIsPickedOnlyWhileSet() throws {
        // Fable launches allowed, so a pick that names no model may land on the main account.
        var main = login(role: Role.main)
        main.fable = AccountFable(allowLaunches: true)
        let cli = try setUp([main])
        defer { cli.cleanup() }
        try reply(cli)
        let refused = "No account has room. main: No 5-hour reading, which the main account needs."
        let unset = try cli.run(["pick", "--json", "--dry-run"])
        #expect(unset.status == 2)
        #expect(try object(unset)["reason"] as? String == refused)

        #expect(try cli.run(["config", "set", "main", "no-limit", "five_hour"]).status == 0)
        let set = try cli.run(["pick", "--json", "--dry-run"])
        #expect(set.status == 0)
        let answer = try object(set)
        #expect(answer["label"] as? String == "main")
        let reason = try #require(answer["reason"] as? String)
        #expect(reason.hasPrefix("Soonest weekly reset: resets "))
        #expect(!reason.contains("5-hour"))

        #expect(try cli.run(["config", "set", "main", "no-limit", "none"]).status == 0)
        let again = try cli.run(["pick", "--json", "--dry-run"])
        #expect(again.status == 2)
        #expect(try object(again)["reason"] as? String == refused)
    }

    @Test func aReplyWithTheWindowStillCountsForASetMainAccount() throws {
        let cli = try setUp([login(role: Role.main)])
        defer { cli.cleanup() }
        try reply(cli, fiveHour: 0.92)
        let full = "No account has room. main: 5-hour use 92.0% leaves no room for a run."
        #expect(try cli.run(["config", "set", "main", "no-limit", "five_hour"]).status == 0)
        let set = try cli.run(["pick", "--json", "--dry-run"])
        #expect(set.status == 2)
        #expect(try object(set)["reason"] as? String == full)
        #expect(try cli.run(["config", "set", "main", "no-limit", "none"]).status == 0)
        let unset = try cli.run(["pick", "--json", "--dry-run"])
        #expect(unset.status == 2)
        #expect(try object(unset)["reason"] as? String == full)
    }

    /// The plan keeps its name and loses its 5-hour limit. The account is out until a person says
    /// so, and the row names the command. After it the next reply is read and the window goes.
    @Test func aSetAccountTakesAReplyWithoutTheStoredWindow() throws {
        for role in Role.all {
            let cli = try setUp([login(role: role)])
            defer { cli.cleanup() }
            let store = ReadingStore(context: ToolContext(home: cli.home, ambient: [:]))
            let now = Date()
            // Stored 20 minutes ago with a 5-hour window, so the pick probes again.
            let old = now.addingTimeInterval(-1_200)
            try store.save(
                Reading(
                    readAt: old,
                    windows: [
                        WindowName.sevenDay: WindowReading(
                            usedPercent: 10, resetsAt: now.addingTimeInterval(3 * 86_400),
                            readAt: old),
                        WindowName.fiveHour: WindowReading(
                            usedPercent: 10, resetsAt: now.addingTimeInterval(3_600), readAt: old),
                    ]), label: "main")
            try reply(cli)
            // A main account takes no Fable launch by default, so the pick names a model.
            let pick = ["pick", "--json", "--dry-run", "--model", "claude-opus-5-5"]
            let unset = try cli.run(pick)
            #expect(unset.status == 2, "\(role)")
            #expect(
                try object(unset)["reason"] as? String
                    == "No account could be checked. main: stale reading, refresh failed: the reply had no 5-hour usage. If the plan has no 5-hour limit, run `agent-balancer status` for the step.",
                "\(role)")
            #expect(try store.load(label: "main")?.fiveHour?.usedPercent == 10, "\(role)")
            let error = try SignInState.row(cli, "main")["error"] as? [String: Any]
            #expect(error?["code"] as? String == "check_failed", "\(role)")
            #expect(error?["text"] as? String == ReadingStore.noFiveHourText, "\(role)")

            #expect(
                try cli.run(["config", "set", "main", "no-limit", "five_hour"]).status == 0,
                "\(role)")
            let set = try cli.run(pick)
            #expect(set.status == 0, "\(role) \(text(set.stdout))")
            #expect(try object(set)["label"] as? String == "main", "\(role)")
            let saved = try #require(try store.load(label: "main"))
            #expect(saved.fiveHour == nil, "\(role)")
            #expect(saved.readAt > old, "\(role)")
            #expect(try SignInState.code(cli, "main") == nil, "\(role)")
        }
    }

    /// The refusal stays stored until the next probe, so a rename must not leave a command for the
    /// old label, which another account can have by then.
    @Test func aRenamedAccountsRefusalNamesNoOldLabel() throws {
        let cli = try setUp([login()])
        defer { cli.cleanup() }
        let store = ReadingStore(context: ToolContext(home: cli.home, ambient: [:]))
        let now = Date()
        let old = now.addingTimeInterval(-1_200)
        func window(_ hours: Double) -> WindowReading {
            WindowReading(
                usedPercent: 10, resetsAt: now.addingTimeInterval(hours * 3_600), readAt: old)
        }
        try store.save(
            Reading(
                readAt: old,
                windows: [WindowName.sevenDay: window(72), WindowName.fiveHour: window(1)]),
            label: "main")
        try reply(cli)
        _ = try cli.run(["refresh"])
        #expect(try SignInState.code(cli, "main") == "check_failed")
        #expect(try cli.run(["config", "set", "main", "label", "work"]).status == 0)
        #expect(try cli.run(["status", "--cached"]).status == 0)
        let error = try SignInState.row(cli, "work")["error"] as? [String: Any]
        let shown = try #require(error?["text"] as? String)
        #expect(shown.contains("no-limit five_hour"))
        #expect(!shown.contains("config set main "), "\(shown)")
    }

    @Test func nothingSetsNoLimitByGuess() throws {
        for role in Role.all {
            let cli = try setUp([login(role: role)])
            defer { cli.cleanup() }
            try reply(cli)
            #expect(try cli.run(["refresh"]).status == 0, "\(role)")
            let pick = try cli.run(["pick", "--dry-run"])
            #expect(pick.status == (role == Role.main ? 2 : 0), "\(role)")
            #expect(try cli.run(["status"]).status == 0, "\(role)")
            let store = ReadingStore(context: ToolContext(home: cli.home, ambient: [:]))
            #expect(try store.load(label: "main")?.fiveHour == nil, "\(role)")
            #expect(try saved(cli)["noLimit"] == nil, "\(role)")
            #expect(!cli.read("config.json").contains("noLimit"), "\(role)")
        }
    }

    // MARK: A new sign-in

    @Test func anEmailChangeClearsNoLimitForANewSignIn() throws {
        let cleared =
            "Also cleared no-limit: it was set for the old sign-in. The tool decides it again from the readings of the new one."
        let set = ["five_hour"]
        let cli = try setUp([
            login(noLimit: set),
            Account(
                label: "spare", kind: Kind.folder, role: Role.pool, email: "acct@example.com",
                expectedPlanTier: "max_20x", noLimit: set),
            Account(
                label: "tok", kind: Kind.token, role: Role.pool, email: "note@example.com",
                noLimit: set),
        ])
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        try NoFollowWriter(root: context.dataRoot).prepare(
            folders: FolderPaths.folders(label: "spare"))

        // The same email in other letter case is the same sign-in.
        let same = try cli.run(["config", "set", "main", "email", "MAIN@example.com"])
        #expect(same.status == 0, "\(text(same.stderr))")
        #expect(!text(same.stdout).contains("Also cleared"))
        #expect(try saved(cli)["noLimit"] as? [String] == set)

        for label in ["main", "spare"] {
            let out = try cli.run(["config", "set", label, "email", "other-\(label)@example.com"])
            #expect(out.status == 0, "\(label) \(text(out.stderr))")
            #expect(
                text(out.stdout).hasPrefix("Updated email for '\(label)'.\n\(cleared)\n"),
                "\(label)")
            #expect(try saved(cli, label)["noLimit"] == nil, "\(label)")
            #expect(try saved(cli, label)["expectedPlanTier"] == nil, "\(label)")
        }

        // Now unset, a further change has nothing to clear.
        let again = try cli.run(["config", "set", "main", "email", "third@example.com"])
        #expect(again.status == 0)
        #expect(!text(again.stdout).contains("Also cleared"))

        // A token account's email is a note, so its setting stays.
        let token = try cli.run(["config", "set", "tok", "email", "new-note@example.com"])
        #expect(token.status == 0, "\(text(token.stderr))")
        #expect(text(token.stdout) == "Updated email for 'tok'.\n")
        #expect(try saved(cli, "tok")["noLimit"] as? [String] == set)
    }

    /// The tool never decides no-limit for a main account, so the sentence about a cleared setting
    /// says the guard stays and not that the tool decides again.
    @Test(arguments: ["five_hour", "none"]) func aMainAccountsClearedSettingKeepsItsGuard(
        word: String
    ) throws {
        let cli = try setUp([login(role: Role.main)])
        defer { cli.cleanup() }
        let first = try cli.run(["config", "set", "main", "no-limit", word])
        #expect(first.status == 0, "\(text(first.stderr))")
        let out = try cli.run(["config", "set", "main", "email", "other@example.com"])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(
            text(out.stdout).hasPrefix(
                "Updated email for 'main'.\nAlso cleared no-limit: it was set for the old sign-in. The main account keeps its 5-hour guard.\n"
            ))
        #expect(try saved(cli)["noLimit"] == nil && saved(cli)["detectNoLimit"] == nil)
    }

    /// Only a new sign-in ends the setting. A refused email change, a rename and a new token for
    /// a token account leave it as it was.
    @Test func theSettingStaysAcrossARefusedEmailChangeARenameAndANewToken() throws {
        let set = ["five_hour"]
        let cli = try setUp([
            login(noLimit: set),
            Account(
                label: "tok", kind: Kind.token, role: Role.pool, email: "note@example.com",
                tokenCreatedAt: "2026-01-01T00:00:00Z", noLimit: set),
        ])
        defer { cli.cleanup() }

        // Another account's email is refused, and nothing is saved.
        let before = cli.read("config.json")
        let refused = try cli.run(["config", "set", "main", "email", "note@example.com"])
        #expect(refused.status == 1)
        #expect(cli.read("config.json") == before)
        #expect(try saved(cli)["noLimit"] as? [String] == set)
        #expect(try saved(cli)["expectedPlanTier"] as? String == "max_20x")

        let renamed = try cli.run(["config", "set", "main", "label", "primary"])
        #expect(renamed.status == 0, "\(text(renamed.stderr))")
        #expect(try saved(cli, "primary")["noLimit"] as? [String] == set)

        for round in 1...2 {
            let token = Canary.realShapeToken()
            let out = try cli.run(["login", "tok", "--paste"], stdin: token + "\n")
            #expect(out.status == 0, "round \(round) \(text(out.stderr))")
            #expect(try saved(cli, "tok")["noLimit"] as? [String] == set, "round \(round)")
        }
    }

    /// Every line of the help of `config set` fits 80 columns.
    @Test func everyLineOfConfigSetHelpIsAtMost80Characters() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        let out = try cli.run(["config", "set", "--help"])
        #expect(out.status == 0)
        let lines = text(out.stdout).split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.count > 10)
        for line in lines { #expect(line.count <= 80, "\(line.count): \(line)") }
        #expect(text(out.stdout).contains("no-limit five_hour"))
    }

    /// The paragraphs of the help of `config set` wrap at the screen's width: no line of a word or
    /// two is followed by the rest of its sentence, as a source line broken early leaves behind.
    @Test func theParagraphsOfConfigSetHelpWrapWithoutRaggedLines() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        let shown = text(try cli.run(["config", "set", "--help"]).stdout)
        let lines = shown.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, line) in lines.enumerated().dropLast() {
            let next = lines[index + 1].drop { $0 == " " }
            if (1...2).contains(line.split(separator: " ").count),
                next.first?.isLowercase == true, !line.hasSuffix(":")
            {
                Issue.record("a ragged line: \(line)")
            }
        }
        // One form per line stays.
        #expect(shown.contains("config set <label> plan <plan>\n"))
        #expect(shown.contains("config set menu.showFable true|false\n"))
    }

    // MARK: Detection

    /// From the readings to the rank, with this build's own tool: a pool account with no 5-hour
    /// reading goes after one that has one, though its week resets first. Once its stored readings
    /// show a plan without the limit, it goes first by its weekly reset, with no command typed:
    /// the menu's row says there is no limit and Manage accounts says Detected.
    @Test @MainActor func aDetectedAccountRanksByItsWeeklyReset() async throws {
        try await detectionFlow(agedBeforeLastPick: nil)
    }

    /// A second reading of a detected account, one more than 15 minutes after the first, says the
    /// same: the row still reads "No 5-hour limit". A slow run reaches this by itself.
    @Test @MainActor func theRowOfADetectedAccountSurvivesASecondReading() async throws {
        try await detectionFlow(agedBeforeLastPick: 16 * 60)
    }

    /// The flow of the detection; with `agedBeforeLastPick`, the saved readings are that many
    /// seconds older when the last pick runs, so it reads them again.
    @MainActor func detectionFlow(agedBeforeLastPick: TimeInterval?) async throws {
        var account = login()
        account.accountKey = "key-main"
        let cli = try setUp([account, MCPWorld.token("a")])
        defer { cli.cleanup() }
        try reply(cli)
        let context = ToolContext(home: cli.home, ambient: [:])
        try MCPWorld.tokenFile(cli, "a")
        try MCPWorld.reading(cli, "a", weekly: 10, resetDays: 3)
        let now = Date()
        try ReadingStore(context: context).save(
            Reading(
                readAt: now,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 10, resetsAt: now.addingTimeInterval(86_400), readAt: now)
                ]), label: "main")
        func history(_ count: Int) throws {
            for index in 0..<count {
                let share = count == 1 ? 0 : Double(index) / Double(count - 1)
                try ReadingHistory(context: context).append(
                    HistoryLine(
                        accountKey: "key-main",
                        at: now.addingTimeInterval(-4 * 86_400 * (1 - share) - 60),
                        source: ReadingSource.probe, state: "ok",
                        weekly: HistoryWindow(usedPercent: 2 + 8 * share * 2, resetsAt: nil),
                        fiveHour: nil, fable: nil), label: "main")
            }
        }
        try history(1)
        func rebuild() throws {
            try StatusBuilder.rebuild(context: context, now: Date(), lockWait: 5)
        }
        func next() throws -> String? {
            try rebuild()
            let document = try object(try cli.run(["status", "--json", "--cached"]))
            let picks = try #require(document["next"] as? [String: Any])
            return (picks["all"] as? [String: Any])?["label"] as? String
        }
        func picked() throws -> String? {
            try object(try cli.run(["pick", "--json", "--dry-run"]))["label"] as? String
        }
        /// The words in the place of the account's 5-hour meter in the menu.
        func words() throws -> String? {
            let screen = MenuBuilder.screen(
                MenuInputs(
                    configExists: true, cliFound: true, cliTried: [],
                    status: StatusReader(context: context).load(), now: Date(),
                    backgroundMinutes: 60))
            guard case .accounts(let shown) = screen,
                case .meters(let meters)? = shown.rows.first(where: { $0.label == "main" })?.body
            else { return nil }
            return meters.noFiveHour
        }
        #expect(try next() == "a")
        #expect(try picked() == "a")
        #expect(try words() == "No 5-hour use reported")

        // 21 full readings over 4 days, no window, the week rising 16 points.
        try history(20)
        #expect(try next() == "main")
        #expect(try saved(cli)["noLimit"] == nil)
        let window = ManageViewModel(
            context: context,
            runner: CLIRunner(
                context: context, candidates: [cli.exe], versionWait: MainActorWait.ceiling))
        window.selection = "main"
        #expect(window.panel?.noLimit.value == "Detected" && window.panel?.fiveHour == nil)
        let row = try SignInState.row(cli, "main")
        #expect(row["noLimitDetected"] as? [String] == ["five_hour"])
        #expect(row["noLimitDetectedSince"] is String && row["noLimit"] == nil)
        if let age = agedBeforeLastPick {
            let store = ReadingStore(context: context)
            for label in ["main", "a"] {
                var reading = try #require(try store.load(label: label))
                reading.readAt = reading.readAt.addingTimeInterval(-age)
                reading.windows = reading.windows.mapValues {
                    var window = $0
                    window.readAt = window.readAt.addingTimeInterval(-age)
                    return window
                }
                try store.save(reading, label: label)
            }
        }
        #expect(try picked() == "main")
        try rebuild()
        #expect(try words() == "No 5-hour limit")

        // The person's word wins: none says the plan has the limit and the account goes last.
        guard agedBeforeLastPick == nil else { return }
        #expect(try cli.run(["config", "set", "main", "no-limit", "none"]).status == 0)
        #expect(try picked() == "a")
        #expect(try cli.run(["config", "set", "main", "no-limit", "auto"]).status == 0)
        #expect(try picked() == "main")
    }

    /// A login account whose history sits in the old label's file keeps its detection after the
    /// real `config set <label> label <new>`, in `status`, `pick` and `config show`, while the new
    /// label has no history file of its own.
    @Test func aRenameByConfigSetKeepsTheDetectionOfALoginAccount() throws {
        var account = login()
        account.label = "old"
        account.accountKey = "key-old"
        let cli = try setUp([account])
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        let now = Date()
        try ReadingStore(context: context).save(
            Reading(
                readAt: now,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: 40, resetsAt: now.addingTimeInterval(86_400), readAt: now)
                ]), label: "old")
        for index in 0..<20 {
            let share = Double(index) / 19
            try ReadingHistory(context: context).append(
                HistoryLine(
                    accountKey: "key-old",
                    at: now.addingTimeInterval(-4 * 86_400 * (1 - share) - 60),
                    source: ReadingSource.probe, state: "ok",
                    weekly: HistoryWindow(usedPercent: 10 + 30 * share, resetsAt: nil),
                    fiveHour: nil, fable: nil), label: "old")
        }
        func state(_ label: String) throws -> (row: [String: Any], shown: String, reason: String?) {
            try StatusBuilder.rebuild(context: context, now: Date(), lockWait: 5)
            let row = try SignInState.row(cli, label)
            let shown = text(try cli.run(["config", "show"]).stdout)
            let pick = try object(try cli.run(["pick", "--json", "--dry-run"]))
            let candidates = pick["candidates"] as? [[String: Any]]
            let reason = candidates?.first { $0["label"] as? String == label }?["reason"] as? String
            return (row, shown, reason)
        }
        let before = try state("old")
        #expect(before.row["noLimitDetected"] as? [String] == ["five_hour"])
        #expect(before.shown.contains("auto (detected: no 5-hour limit since"))

        let renamed = try cli.run(["config", "set", "old", "label", "new"])
        #expect(renamed.status == 0, "\(text(renamed.stderr))")
        let names = (try? ReadingHistory(context: context).labels()) ?? []
        #expect(names.contains("old"))
        let after = try state("new")
        #expect(after.row["noLimitDetected"] as? [String] == ["five_hour"])
        #expect(
            after.row["noLimitDetectedSince"] as? String
                == before.row["noLimitDetectedSince"] as? String)
        #expect(after.shown.contains("auto (detected: no 5-hour limit since"))
        #expect(after.reason?.hasSuffix("5-hour use unknown.") != true)
    }

    // MARK: Docs

    @Test func theDocsKeepTheWordsOfTheLastAudit() throws {
        let architecture = try ContractAndArchitectureTextTests.prose("docs/ARCHITECTURE.md")
        for phrase in [
            "until a window shows or the readings that prove it leave `history.retentionDays`.",
            "whose person did not run `no-limit none` (a row has no key for that, so a null field can mean it).",
            "The main account keeps its 5-hour guard.",
        ] {
            #expect(architecture.contains(phrase), "\(phrase)")
        }
        #expect(!architecture.contains("before it sets no 5-hour limit, the account's role"))
        let contract = try ContractAndArchitectureTextTests.prose("docs/CONTRACT.md")
        #expect(
            contract.contains(
                "whose person did not run `no-limit none` (a row has no key for that, so a null field can mean it)."
            ))
        let guide = try ContractAndArchitectureTextTests.prose("docs/GUIDE.md")
        #expect(guide.contains("leave `history.retentionDays`"))
        let window = try String(
            contentsOf: Support.root.appendingPathComponent(
                "Sources/Core/ViewModels/ManageCommand.swift"), encoding: .utf8)
        #expect(!window.contains("`no-limit` is here"))
    }

    @Test func theDocsDescribeNoLimit() throws {
        let config = try ContractAndArchitectureTextTests.section("### 7.1 Config", level: "###")
        for phrase in [
            "`\"detectNoLimit\": false` says it has one, so the tool does not guess.",
            "so the way back needs no step.",
            "The validator accepts only `[\"five_hour\"]` for `noLimit`",
            "`no-limit none` removes the list and stores the flag, `no-limit auto` removes both, and a new email clears both",
            "`config show` says which of the three holds and, for `auto`, what the tool detected.",
        ] {
            #expect(config.contains(phrase), "\(phrase)")
        }
        let rules = try ContractAndArchitectureTextTests.section(
            "### 7.2 Rules, in order", level: "###")
        for phrase in [
            "An account whose `noLimit` lists `five_hour` (7.1) and whose stored reading holds no 5-hour window is judged on its weekly use: a protected one by rules 2, 4 and 7 with no 5-hour check, a pool one by rules 3, 4 and 7.",
            "whose `noLimit` has no key, whose `detectNoLimit` is not false, whose stored reading holds no 5-hour window and whose stored history shows that its plan has no 5-hour limit (detected)",
            "the plan has no limit when the first of them is at least 3 days old, there are at least 12, and the weekly use rose by at least 10 points over them",
            "A main account is never lifted by a guess: rule 9's guard stays, with the advice of 10.1 after 7 days, unless its person said `no-limit none`",
            "A history that keeps fewer than 3 days (`history.retentionDays` below 3) can never hold the rule, so detection is off then, and with 0 a refused reply writes no note.",
            "`pick` and the status `next` call one function.",
            "from the end of the file backwards, and stops at a line with a window, a line before the account's last new sign-in or the 100,000th line; a line of another key is passed over without being decoded, and a missing or unreadable file is not detected.",
            "A wrong guess costs one chat, which meets the limit, and the next reading with a window ends the guess.",
            "An account that had a window and stops reporting it is detected only when another Claude account of the config still shows a window at its last check, in a full reading of the last 3 days",
            "While its stored reading holds a 5-hour window, that window counts as for any account, until a reply comes without it: that reply is stored and the window goes (6.2).",
            "so a main account can be picked on it, and, unless its `noLimit` lists `five_hour`, is skipped once the reading is stale or its window has reset.",
        ] {
            #expect(rules.contains(phrase), "\(phrase)")
        }
        let status = try ContractAndArchitectureTextTests.section(
            "### 10.1 `agent-balancer status --json`", level: "###")
        for phrase in [
            "`noLimit` is on a row only while its account's entry in `config.json` carries it (7.1), as the same list; other rows have no such key. The menu app reads it for the words it shows in place of the 5-hour meter and for the setting's row in Manage accounts (11).",
            "`noLimitDetected` and `noLimitDetectedSince` are on a row only while the tool has detected that a pool account's plan has no 5-hour limit (7.2 rule 10)",
        ] {
            #expect(status.contains(phrase), "\(phrase)")
        }
        let architecture = try ContractAndArchitectureTextTests.prose("docs/ARCHITECTURE.md")
        for phrase in [
            "first is an account whose `noLimit` lists `five_hour` (7.1): the reply is stored, and the stored 5-hour window goes.",
            "Every refused reply of such an account is first noted as a line of its history (13) with its weekly window and no 5-hour window, a full reading",
            "When Claude Code changes its output, every account loses the window together, no account has a witness, and each stays refused with its text.",
            "the window runs thirteen command shapes only:",
            "No button sets no-limit: the tool decides it for a pool account from its readings (7.2 rule 10), and the panel's row says Detected while it does.",
            "On a main account the setting lifts the guard that keeps workers out of a 5-hour limit the tool cannot read, so its panel shows the command with a Copy button",
            "it never sets `no-limit`: the tool decides a pool account's setting from its readings and only a person types it",
            "The 5-hour meter shows only while the account's reading holds a five-hour window, whatever its `noLimit` says, since the tool counts such a window (7.2 rule 10).",
            "or, for 5 hours with no window, \"No limit, by your setting\" while the account's `noLimit` lists the window, \"No limit, detected\" while the tool detected it, and otherwise, with a weekly reading, the menu's \"\(MenuBuilder.noFiveHourUse)\"; then \"Limited\",",
        ] {
            #expect(architecture.contains(phrase), "\(phrase)")
        }
        #expect(!architecture.contains("Set no 5-hour limit"))
        #expect(!architecture.contains("the window shows no command for it"))
        // The app starts the tool without the chat-shell variable, so the tool never refuses this
        // setting for it, and no sentence may say it does.
        #expect(!architecture.contains("`config set-main` and `config set` refuse too"))
        let guide = try ContractAndArchitectureTextTests.prose("docs/GUIDE.md")
        for phrase in [
            "For a pool account the tool detects this from its readings: at least 12 full readings over at least 3 days with no five-hour window, while the week's use rose by 10 points or more, and the account then ranks by its weekly reset with the others.",
            "A wrong guess costs one chat that meets the limit, and the next reading with a five-hour window ends the guess.",
            "`agent-balancer config set <label> no-limit none` when the plan has the limit and the tool must not guess, or `agent-balancer config set <label> no-limit auto` to hand the decision back; a new email on a login or folder account also hands it back.",
            "The main account is never guessed",
        ] {
            #expect(guide.contains(phrase), "\(phrase)")
        }
        #expect(!guide.contains("Set no 5-hour limit"))
        #expect(!guide.contains("never runs it for you"))
        let contract = try ContractAndArchitectureTextTests.prose("docs/CONTRACT.md")
        for phrase in [
            "A row also carries `noLimit`, a list of usage window names, as a person set it with `config set <label> no-limit`: `[\"five_hour\"]` says the account's plan has no 5-hour limit. The row has no key for `no-limit none`, which says the plan has the limit and the tool does not guess, and none for `no-limit auto`, the default that leaves the decision to the tool.",
            "also carries `noLimitDetected`, the list `[\"five_hour\"]`, and `noLimitDetectedSince`",
        ] {
            #expect(contract.contains(phrase), "\(phrase)")
        }
    }
}
