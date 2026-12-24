import Foundation
import Testing

@testable import Core

private func said(_ out: Support.Output) -> String {
    String(decoding: out.stdout + out.stderr, as: UTF8.self)
}

/// Hooks switched off in the default folder's settings: every text names the setting to remove,
/// where it is set and the `doctor` run that clears it, and `link --accept-source-change`, which
/// cannot switch hooks back on, refuses with the same text and changes nothing.
@Suite struct HooksOffTextCLITests {
    /// The flag, and a name that the words rule counts as hooks off, each with its text.
    static let causes: [(settings: String, text: String)] = [
        (
            #"{"disableAllHooks":true}"#,
            "Hooks are off: `disableAllHooks` is set in `~/.claude/settings.json`. Remove it from that file, then run `agent-balancer doctor` in Terminal."
        ),
        (
            #"{"env":{"CLAUDE_CODE_SKIP_HOOKS":"1"}}"#,
            "Hooks may be off: `CLAUDE_CODE_SKIP_HOOKS` is set in the `env` key of `~/.claude/settings.json`. Remove it from that key, then run `agent-balancer doctor` in Terminal."
        ),
    ]

    func status(_ cli: CLIHome) throws -> [String: Any] {
        let out = try cli.run(["status", "--cached", "--json"])
        return try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
    }

    func banner(_ cli: CLIHome) throws -> String? {
        (try status(cli)["banner"] as? [String: Any])?["text"] as? String
    }

    @Test func acceptingTheHooksTwiceRefusesBothTimesAndTheStatusStaysTheSame() throws {
        for (settings, text) in Self.causes {
            let cli = try StatusCLITests().setUp()
            defer { cli.cleanup() }
            try cli.settings(settings)
            // A reader records what the settings show.
            #expect(try cli.run(["pick", "--json"]).status == 2, "\(settings)")
            let links = cli.read("links.json")
            let first = try banner(cli)
            #expect(first == text, "\(settings)")
            // The row and the next pick's reason give the same text.
            let shown = try status(cli)
            let row = try #require((shown["accounts"] as? [[String: Any]])?.first)
            #expect((row["error"] as? [String: Any])?["text"] as? String == text, "\(settings)")
            let next = (shown["next"] as? [String: Any])?["all"] as? [String: Any]
            #expect((next?["reason"] as? String)?.contains(text) == true, "\(settings)")
            var seen: [String?] = []
            for _ in 0..<2 {
                let out = try cli.runOnTerminal(
                    ["link", "--accept-source-change"], typing: "accept\n")
                let said = String(decoding: out.stdout + out.stderr, as: UTF8.self)
                #expect(out.status == 1, "\(settings): \(said)")
                #expect(said.contains("Error: " + text), "\(settings): \(said)")
                #expect(!said.contains("Recorded"), "\(settings)")
                #expect(cli.read("links.json") == links, "\(settings)")
                seen.append(try banner(cli))
            }
            #expect(seen == [first, first], "\(settings)")

            // `doctor` and `run`, which reads the saved verdict, name the same setting.
            let doctor = try cli.run(["doctor"])
            #expect(doctor.status == 1, "\(settings)")
            let lines = String(decoding: doctor.stdout, as: UTF8.self)
            #expect(lines.contains("Error settings_changed: " + text), "\(settings)")
            let run = try cli.run(["run", "--print-command", "main"])
            #expect(run.status == 1, "\(settings)")
            #expect(String(decoding: run.stderr, as: UTF8.self).contains(text), "\(settings)")
            for out in [doctor, run] {
                #expect(
                    !String(decoding: out.stdout + out.stderr, as: UTF8.self)
                        .contains("accept-source-change"), "\(settings)")
            }

            // Once the setting is gone, the hooks match the record again.
            try cli.settings("{}")
            _ = try cli.run(["pick", "--json"])
            #expect(try banner(cli) == nil, "\(settings)")
        }
    }

    /// Once the setting is gone, the `doctor` the text names clears it, and so does `link
    /// --accept-source-change` with nothing to accept, with no `pick` or `verify` between.
    @Test func theCommandTheTextNamesClearsItOnceTheSettingIsGone() throws {
        for (settings, text) in Self.causes {
            for clear in [["doctor"], ["link", "--accept-source-change"]] {
                let cli = try StatusCLITests().setUp()
                defer { cli.cleanup() }
                try cli.settings(settings)
                #expect(try cli.run(["pick", "--json"]).status == 2, "\(settings)")
                #expect(try banner(cli) == text, "\(settings)")
                try cli.settings("{}")
                let out = try cli.run(clear)
                #expect(out.status == 0, "\(settings) \(clear): \(said(out))")
                #expect(
                    said(out).contains(
                        clear == ["doctor"]
                            ? "hooks: match the record"
                            : "Nothing to accept: the hooks match the record."),
                    "\(settings) \(clear)")
                #expect(try banner(cli) == nil, "\(settings) \(clear)")
            }
        }
    }

    static let unreadableText =
        "`~/.claude/settings.json` cannot be read: it is not valid JSON, or it repeats a key that Claude Code reads differently. Its hooks may not be in effect. Fix that file, then run `agent-balancer doctor` in Terminal."

    /// A file that Claude Code does not read, or reads differently, is no change that `link` can
    /// accept: every text names the file and `doctor`, and `link` changes nothing.
    /// A pick with hooks off never checked the sign-in, so the check that `doctor` makes is what
    /// the status records, and the account is not called recovered while it is signed out.
    @Test func doctorWithTheHooksBackButTheAccountSignedOutRecordsNoRecovery() throws {
        let cli = try StatusCLITests().setUp()
        defer { cli.cleanup() }
        try cli.settings(Self.causes[0].settings)
        #expect(try cli.run(["pick", "--json"]).status == 2)
        try cli.settings("{}")
        try cli.fakeFixture("logged_out", exit: 1)
        let out = try cli.run(["doctor"])
        let said = String(decoding: out.stdout, as: UTF8.self)
        #expect(out.status == 1, "\(said)")
        let events = try #require(
            JSONSerialization.jsonObject(
                with: try cli.run(["events", "--json", "--label", "main"]).stdout)
                as? [String: Any])
        let last = try #require((events["events"] as? [[String: Any]])?.last)
        #expect("\(last)".contains("login_rejected") && !"\(last)".contains("recovered"), "\(last)")
        let row = try #require(
            (try status(cli)["accounts"] as? [[String: Any]])?.first)
        #expect((row["error"] as? [String: Any])?["code"] as? String == "login_rejected")
    }

    /// The state of the issue: two accounts, hooks off at a pick, then the settings set to `{}`.
    private func hooksBackAfterAPick() throws -> CLIHome {
        let token = Account(label: "pool-a", kind: Kind.token, role: Role.pool)
        let cli = try StatusCLITests().setUp([StatusCLITests().login(), token])
        let context = ToolContext(home: cli.home, ambient: [:])
        let url = try TokenPaths.fileURL(context: context, label: "pool-a")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let secret = "sk-" + "ant-" + "oat01-" + String(repeating: "Zq7", count: 14)
        let body = "{\"env\":{\"\(ProtectedEnv.tokenVariable)\":\"\(secret)\"}}"
        try body.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try cli.settings(Self.causes[0].settings)
        _ = try cli.run(["pick", "--json"])
        try cli.settings("{}")
        return cli
    }

    /// What the events of `label` record, without their sequence numbers and times.
    private func recorded(_ cli: CLIHome, _ label: String) throws -> [String] {
        let out = try cli.run(["events", "--json", "--label", label])
        let doc = try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
        return (doc["events"] as? [[String: Any]] ?? []).map {
            "\($0["type"] ?? "") \($0["code"] ?? "") \($0["window"] ?? "")"
        }
    }

    /// `doctor` rebuilds the status once the settings are back, so what it records for an
    /// account whose only known error was `settings_changed` is what a `pick` in the same state
    /// records.
    @Test func doctorClearingAChangedSettingRecordsWhatAPickRecords() throws {
        let afterDoctor = try hooksBackAfterAPick()
        defer { afterDoctor.cleanup() }
        let afterPick = try hooksBackAfterAPick()
        defer { afterPick.cleanup() }
        _ = try afterDoctor.run(["doctor"])
        _ = try afterPick.run(["pick", "--json"])
        for label in ["main", "pool-a"] {
            let viaDoctor = try recorded(afterDoctor, label)
            let viaPick = try recorded(afterPick, label)
            #expect(viaDoctor == viaPick, "\(label): doctor \(viaDoctor), pick \(viaPick)")
        }
        _ = try afterDoctor.run(["pick", "--json"])
        _ = try afterPick.run(["pick", "--json"])
        for label in ["main", "pool-a"] {
            let viaDoctor = try recorded(afterDoctor, label)
            let viaPick = try recorded(afterPick, label)
            #expect(viaDoctor == viaPick, "\(label) after a second pick: \(viaDoctor), \(viaPick)")
            #expect(viaPick.contains { $0.hasPrefix("recovered") }, "\(label)")
        }
    }

    @Test func theStatusTablePrintsTheBannerWhole() throws {
        let cli = try StatusCLITests().setUp()
        defer { cli.cleanup() }
        let names = ["CLAUDE_CODE_SIMPLE", "CLAUDE_CODE_SKIP_HOOKS", "CLAUDE_CODE_SAFE_MODE"]
        try cli.settings(
            "{\"env\":{" + names.map { "\"\($0)\":\"1\"" }.joined(separator: ",") + "}}")
        _ = try cli.run(["pick", "--json"])
        let text = try #require(try banner(cli))
        #expect(text.count > 200, "\(text.count)")
        let table = String(decoding: try cli.run(["status", "--cached"]).stdout, as: UTF8.self)
        #expect(table.hasPrefix(text + "\n"), "\(table)")
    }

    @Test(arguments: [
        "{", #"{"model":"x",}"#, #"{"hooks":{"PreToolUse":[],},"model":"x"}"#,
        #"{"hooks":{},"model":"x","hooks":{}}"#,
    ])
    func aSettingsFileThatCannotBeReadNamesTheFileAndDoctor(settings: String) throws {
        let cli = try StatusCLITests().setUp()
        defer { cli.cleanup() }
        let text = Self.unreadableText
        try cli.settings(settings)
        #expect(try cli.run(["pick", "--json"]).status == 2, "\(settings)")
        let links = cli.read("links.json")
        let shown = try status(cli)
        #expect((shown["banner"] as? [String: Any])?["text"] as? String == text, "\(settings)")
        let row = try #require((shown["accounts"] as? [[String: Any]])?.first)
        #expect((row["error"] as? [String: Any])?["text"] as? String == text, "\(settings)")
        let next = (shown["next"] as? [String: Any])?["all"] as? [String: Any]
        #expect((next?["reason"] as? String)?.contains(text) == true, "\(settings)")

        let accept = try cli.runOnTerminal(["link", "--accept-source-change"], typing: "accept\n")
        #expect(accept.status == 1, "\(settings): \(said(accept))")
        #expect(said(accept).contains("Error: " + text), "\(settings): \(said(accept))")
        #expect(cli.read("links.json") == links, "\(settings)")

        let doctor = try cli.run(["doctor"])
        #expect(doctor.status == 1, "\(settings)")
        #expect(
            String(decoding: doctor.stdout, as: UTF8.self).contains(
                "Error settings_changed: " + text), "\(settings)")
        for out in [doctor, accept] {
            #expect(!said(out).contains("accept-source-change"), "\(settings)")
        }

        try cli.settings("{}")
        #expect(try cli.run(["doctor"]).status == 0, "\(settings)")
        #expect(try banner(cli) == nil, "\(settings)")
    }

    /// A file that cannot be opened is named for what it is, not as one that does not parse.
    @Test func aSettingsFileWithNoReadRightsSaysItCannotBeOpened() throws {
        let folders = FolderAccountsCLITests()
        let cli = try folders.setUp()
        defer { cli.cleanup() }
        try folders.linked(cli)
        let file = cli.home.appendingPathComponent(".claude/settings.json").path
        #expect(chmod(file, 0o000) == 0)
        defer { chmod(file, 0o600) }
        let verify = try cli.run(["verify", "spare", "--no-reading"])
        let shown = said(verify)
        #expect(verify.status == 1, "\(shown)")
        #expect(shown.contains("cannot be opened"), "\(shown)")
        #expect(shown.contains("chmod u+r ~/.claude/settings.json"), "\(shown)")
        // A parent folder that lost its search right, an access list and a lock need other words.
        #expect(shown.contains("`chmod -N ~/.claude/settings.json`"), "\(shown)")
        #expect(shown.contains("`chmod u+x ~/.claude`"), "\(shown)")
        #expect(shown.contains("`chflags nouchg ~/.claude/settings.json`"), "\(shown)")
        #expect(!shown.contains("not valid JSON"), "\(shown)")
    }

    /// A default folder that cannot be searched is named with its own fix, and the links that
    /// point into it are not called missing.
    @Test func aDefaultFolderThatCannotBeSearchedIsNamedWithItsFix() throws {
        let folders = FolderAccountsCLITests()
        let cli = try folders.setUp()
        defer { cli.cleanup() }
        try folders.linked(cli)
        let folder = cli.home.appendingPathComponent(".claude").path
        #expect(chmod(folder, 0o000) == 0)
        defer { chmod(folder, 0o700) }
        let verify = try cli.run(["verify", "spare", "--no-reading"])
        let shown = said(verify)
        #expect(verify.status == 1, "\(shown)")
        #expect(shown.contains("chmod u+rx ~/.claude"), "\(shown)")
        #expect(!shown.contains("target of settings.json is missing"), "\(shown)")
        #expect(!shown.contains("not valid JSON"), "\(shown)")
    }

    /// A file over the size the tool reads, and a `hooks` key of the wrong shape, name their own
    /// cause and not a parse failure.
    @Test(arguments: [
        (#"{"hooks":null}"#, "`hooks` must be an object of event lists"),
        (#"{"hooks":[]}"#, "`hooks` must be an object of event lists"),
        (#"{"hooks":"x"}"#, "`hooks` must be an object of event lists"),
        (#"{"note":"LONG"}"#, "larger than 1 MiB"),
    ])
    func aSettingsFileOfTheWrongShapeOrSizeNamesItsCause(settings: String, cause: String) throws {
        let folders = FolderAccountsCLITests()
        let cli = try folders.setUp()
        defer { cli.cleanup() }
        try folders.linked(cli)
        // Made here, because the log prints each argument and CI reads a line of 1 MB for minutes.
        let long = String(repeating: "a", count: 1_100_000)
        try cli.settings(settings.replacingOccurrences(of: "LONG", with: long))
        let shown = said(try cli.run(["verify", "spare", "--no-reading"]))
        #expect(shown.contains(cause), "\(cause): \(shown.prefix(600))")
        #expect(!shown.contains("not valid JSON"), "\(shown.prefix(600))")
    }

    /// `run` and `link` judge by the saved check, so a check that cannot be saved holds them up
    /// with a line that `doctor`, which reads the file itself, has to explain.
    @Test func doctorNamesTheCheckFileThatCannotBeSaved() throws {
        let cli = try StatusCLITests().setUp()
        defer { cli.cleanup() }
        #expect(try cli.run(["doctor"]).status == 0)
        let saved = cli.dataRoot.appendingPathComponent("state/settings-seen.json")
        #expect(FileManager.default.fileExists(atPath: saved.path))
        #expect(chflags(saved.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(saved.path, 0) }
        try cli.settings(#"{"model":"x"}"#)
        let doctor = try cli.run(["doctor"])
        let lines = said(doctor)
        #expect(doctor.status == 1, "\(lines)")
        #expect(lines.contains("settings-seen.json"), "\(lines)")
        #expect(lines.contains("`run` and `link`"), "\(lines)")
        // `pick` goes on without the saved check.
        #expect(try cli.run(["pick", "--json"]).status == 0)
    }

    /// The first backticked word of the text is the setting, so the banner offers the first
    /// word that is a command.
    @Test func theMenuBannerShowsTheTextAndOffersTheDoctorCommand() throws {
        let golden = Support.root.appendingPathComponent(
            "Tests/Fixtures/golden/status-settings-changed.json")
        for (_, text) in Self.causes {
            var document = try #require(
                JSONSerialization.jsonObject(with: Data(contentsOf: golden)) as? [String: Any])
            document["banner"] = ["code": "settings_changed", "text": text]
            let data = try JSONSerialization.data(withJSONObject: document)
            let screen = MenuBuilder.screen(
                MenuInputs(
                    configExists: true, cliFound: true, cliTried: [],
                    status: StatusSnapshot.parse(data), now: Date(), backgroundMinutes: 60))
            guard case .accounts(let accounts) = screen else {
                Issue.record("no accounts screen")
                continue
            }
            #expect(
                accounts.banner
                    == BannerModel(
                        text: MenuBuilder.plain(text), command: "agent-balancer doctor"))
        }
    }

    /// The same 100-character name, with enough variety that the scrubber would hide it as a
    /// token, in the file: the banner, the row, `link` and `doctor` each say it whole.
    @Test func aLongHooksOffNameIsToldWholeEverywhereItIsShown() throws {
        let name =
            "CLAUDE_CODE_HOOKS_ABCDEFGHIJKLMNOPQRSTUVWXYZ_0123456789_QWERTYUIOPASDFGHJKLZXCVBNM_9876543210"
        let cli = try StatusCLITests().setUp()
        defer { cli.cleanup() }
        try cli.settings(#"{"env":{"\#(name)":"1"}}"#)
        let text = Messages.hooksOff(
            HooksOff(flag: false, envNames: [name]), file: "~/.claude/settings.json")
        #expect(text.contains("`\(name)`"), "\(text)")
        #expect(try cli.run(["pick", "--json"]).status == 2)
        let shown = try status(cli)
        #expect(try banner(cli) == text)
        let row = try #require((shown["accounts"] as? [[String: Any]])?.first)
        #expect((row["error"] as? [String: Any])?["text"] as? String == text)
        let link = try cli.runOnTerminal(["link", "--accept-source-change"], typing: "accept\n")
        #expect(
            said(link).contains("env names that may switch hooks off: \(name)"), "\(said(link))")
        #expect(said(link).contains("Error: " + text), "\(said(link))")
        let doctor = try cli.run(["doctor"])
        #expect(said(doctor).contains("Error settings_changed: " + text), "\(said(doctor))")
    }

    @Test func theTextNamesEachShapeOfTheCauseAndStaysShort() {
        let file = "~/.claude/settings.json"
        let long = (1...9).map {
            "CLAUDE_CODE_HOOKS_" + String(repeating: "X", count: 70) + "\($0)"
        }
        let both = Messages.hooksOff(
            HooksOff(flag: true, envNames: ["CLAUDE_CODE_SIMPLE"]), file: file)
        #expect(
            both
                == "Hooks are off: `disableAllHooks` is set in `~/.claude/settings.json`, and `CLAUDE_CODE_SIMPLE` in its `env` key. Remove them from that file, then run `agent-balancer doctor` in Terminal."
        )
        let two = Messages.hooksOff(
            HooksOff(flag: false, envNames: ["CLAUDE_CODE_SIMPLE", "CLAUDE_CODE_SKIP_HOOKS"]),
            file: file)
        #expect(
            two
                == "Hooks may be off: `CLAUDE_CODE_SIMPLE` and `CLAUDE_CODE_SKIP_HOOKS` are set in the `env` key of `~/.claude/settings.json`. Remove them from that key, then run `agent-balancer doctor` in Terminal."
        )
        let three = Messages.hooksOff(
            HooksOff(flag: true, envNames: ["CLAUDE_CODE_SIMPLE", "HOOKS_OFF", "NO_HOOKS"]),
            file: file)
        #expect(
            three
                == "Hooks are off: `disableAllHooks` is set in `~/.claude/settings.json`, and `CLAUDE_CODE_SIMPLE`, `HOOKS_OFF`, and `NO_HOOKS` in its `env` key. Remove them from that file, then run `agent-balancer doctor` in Terminal."
        )
        let many = Messages.hooksOff(HooksOff(flag: false, envNames: long), file: file)
        #expect(many.hasPrefix("Hooks may be off: `CLAUDE_CODE_HOOKS_"))
        #expect(
            many.hasSuffix(
                ", and 6 more are set in the `env` key of `\(file)`. Remove them from that key, then run `agent-balancer doctor` in Terminal."
            ))
        #expect(many.count < 600)
        for text in [both, two, three, many] { #expect(!text.contains("accept-source-change")) }
    }

    /// Such a cause is dropped and the rest of the file kept, so the settings text shows.
    @Test func aStoredCauseWithANameTheReadNeverTakesIsDroppedAndTheIssueKept() {
        var file = CurrentFile()
        let sound = HooksOff(flag: false, envNames: ["CLAUDE_CODE_SIMPLE"])
        file.settings = SettingsMemory(issue: "changed", hooksOff: sound)
        file.dropUnsoundCause()
        #expect(file.settings == SettingsMemory(issue: "changed", hooksOff: sound))
        for bad in [
            HooksOff(flag: false, envNames: []), HooksOff(flag: false, envNames: ["HOME"]),
            HooksOff(flag: true, envNames: ["CLAUDE_CODE_HOOKS\u{1B}[0m"]),
        ] {
            file.settings?.hooksOff = bad
            #expect(file.isSound, "\(bad)")
            file.dropUnsoundCause()
            #expect(file.settings == SettingsMemory(issue: "changed"), "\(bad)")
        }
    }

    /// The input of a damaged `state/current.json`: the account's limit and the rest of the
    /// state stay, so no second `limited` is recorded, and the banner gives the settings text.
    @Test func aStoredCauseThatIsNotSoundKeepsTheStateAndShowsTheSettingsText() throws {
        let cli = try PersonCommandsCLITests().limitedPoolA(secret: Canary.realShapeToken())
        defer { cli.cleanup() }
        let limited = {
            cli.read("state/events.jsonl").split(separator: "\n").filter {
                $0.contains("\"limited\"") && $0.contains("\"pool-a\"")
            }.count
        }
        #expect(limited() == 1)
        try cli.settings(Self.causes[0].settings)
        _ = try cli.run(["pick", "--json"])
        #expect(try banner(cli) == Self.causes[0].text)
        let current = cli.read("state/current.json")
        let cause = #""hooksOff":{"envNames":[],"flag":true}"#
        #expect(current.contains(cause))
        let damaged = current.replacingOccurrences(
            of: cause, with: #""hooksOff":{"envNames":[],"flag":false}"#)
        try NoFollowWriter(root: cli.dataRoot).put(
            Data(damaged.utf8), folders: Layout.stateFolders, name: "current.json")

        _ = try cli.run(["status"])
        #expect(try banner(cli) == Messages.settingsChanged)
        #expect(limited() == 1)
        let kept = cli.read("state/current.json")
        #expect(kept.contains("\"pool-a\"") && kept.contains("\"issue\":\"changed\""))
        #expect(!kept.contains("hooksOff"))
    }

    /// A verdict that says hooks are off with no sound cause, as 1.2.0 saved it or tampered,
    /// counts as stale: `run` asks for a reader and writes no lease and no launch file.
    @Test func aVerdictWhoseCauseIsMissingOrNotSoundIsStale() throws {
        let people = PersonCommandsCLITests()
        let cli = try people.setUp()
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        let hooks = HookRecord(context: context)
        try cli.settings(Self.causes[0].settings)
        _ = try hooks.readSettings()
        let saved = cli.read("state/settings-seen.json")
        let cause = #""hooksOff":{"envNames":[],"flag":true}"#
        #expect(saved.contains(cause) && saved.contains(#""disableAllHooks":true"#))
        let leases = cli.read("state/leases.json")
        for (shape, verdict) in [
            ("unchanged", saved),
            ("as 1.2.0 saved it", saved.replacingOccurrences(of: cause + ",", with: "")),
            (
                "a cause with the flag false",
                saved.replacingOccurrences(
                    of: #""disableAllHooks":true"#, with: #""disableAllHooks":false"#)
            ),
            (
                "a name the read never takes",
                saved.replacingOccurrences(
                    of: cause, with: #""hooksOff":{"envNames":["HOME"],"flag":false}"#)
            ),
        ] {
            try NoFollowWriter(root: context.dataRoot).put(
                Data(verdict.utf8), folders: Layout.stateFolders, name: Layout.settingsSeenName)
            let seen = hooks.seenVerdict()
            let run = try cli.run(["run", "--print-command", "main"])
            #expect(run.status == 1, "\(shape)")
            if shape == "unchanged" {
                #expect(seen.hooksOff == HooksOff(flag: true, envNames: []))
                #expect(said(run).contains(Self.causes[0].text))
                continue
            }
            #expect(seen.issue == Messages.settingsNotChecked, "\(shape)")
            #expect(seen.hooksOff == nil, "\(shape)")
            #expect(
                String(decoding: run.stderr, as: UTF8.self)
                    == "Error: " + Messages.settingsNotChecked + "\n", "\(shape)")
            #expect(people.launchFiles(cli).isEmpty, "\(shape)")
            #expect(cli.read("state/leases.json") == leases, "\(shape)")
        }
    }
}

extension FolderAccountsCLITests {
    /// The states of the default folder's settings file, each with the text that every command
    /// gives for it (nil for a file that is fine or plainly missing).
    static let settingsStates: [(name: String, text: String?)] = [
        ("missing", nil),
        ("goes nowhere", Messages.settingsLinkGoesNowhere),
        ("a circle", Messages.settingsLinkGoesNowhere),
        ("a folder", Messages.settingsNotAFile),
        ("no read rights", Messages.settingsNotOpened(file: "~/.claude/settings.json")),
        ("not json", Messages.settingsUnreadable(file: "~/.claude/settings.json")),
        ("fine", nil),
    ]

    func putSettingsState(_ name: String, _ cli: CLIHome) throws {
        let fm = FileManager.default
        let file = cli.home.appendingPathComponent(".claude/settings.json")
        if name != "fine" { try fm.removeItem(at: file) }
        switch name {
        case "goes nowhere":
            try fm.createSymbolicLink(
                atPath: file.path, withDestinationPath: cli.home.path + "/repo/settings.json")
        case "a circle":
            try fm.createSymbolicLink(atPath: file.path, withDestinationPath: file.path)
        case "a folder": try fm.createDirectory(at: file, withIntermediateDirectories: false)
        case "no read rights":
            try Self.hookSettings.write(to: file, atomically: true, encoding: .utf8)
            #expect(chmod(file.path, 0o000) == 0)
        case "not json": try "{".write(to: file, atomically: true, encoding: .utf8)
        default: break
        }
    }

    /// Every command that names the state of the file gives the same cause for it, and none
    /// sends the person to accept a hook change that did not happen or touches the record.
    @Test func everyCommandNamesTheSameCauseForTheSettingsFile() throws {
        for (name, expected) in Self.settingsStates {
            if name == "no read rights", geteuid() == 0 { continue }
            let cli = try setUp()
            defer { cli.cleanup() }
            try linked(cli)
            try putSettingsState(name, cli)
            let file = cli.home.appendingPathComponent(".claude/settings.json").path
            defer { chmod(file, 0o600) }
            let record = cli.read("links.json")
            let pick = try cli.run(["pick", "--json"])
            let outputs: [(String, Support.Output)] = [
                ("pick", pick),
                ("verify", try cli.run(["verify", "spare", "--no-reading"])),
                ("doctor", try cli.run(["doctor"])),
                ("status", try cli.run(["status", "--cached"])),
                (
                    "accept",
                    try cli.runOnTerminal(["link", "--accept-source-change"], typing: "accept\n")
                ),
            ]
            for (command, out) in outputs {
                let shown = said(out).replacingOccurrences(of: "\\/", with: "/")
                if let expected {
                    #expect(shown.contains(expected), "\(name) \(command): \(shown)")
                    #expect(!shown.contains("Settings changed"), "\(name) \(command): \(shown)")
                    #expect(!shown.contains("link --repair"), "\(name) \(command): \(shown)")
                    #expect(
                        !shown.contains("accept-source-change") || command == "accept",
                        "\(name) \(command): \(shown)")
                } else {
                    #expect(!shown.contains("goes nowhere"), "\(name) \(command)")
                    #expect(!shown.contains("not a file"), "\(name) \(command)")
                }
            }
            if expected != nil {
                #expect(outputs[4].1.status == 1, "\(name)")
                #expect(!said(outputs[4].1).contains("Recorded"), "\(name)")
                #expect(!said(outputs[4].1).contains("removed"), "\(name)")
                #expect(cli.read("links.json") == record, "\(name): the record changed")
                #expect(outputs[2].1.status == 1, "\(name): \(said(outputs[2].1))")
            }
            if expected != nil {
                let run = try cli.run(["run", "--print-command", "main"])
                #expect(said(run).contains(expected ?? ""), "\(name) run: \(said(run))")
                #expect(!said(pick).contains("main: eligible"), "\(name)")
            }
        }
    }

    /// `link <label>` names the same cause as every other command for a settings file that cannot
    /// be used, and not the generic "Settings changed" line that sends the person to `doctor`.
    @Test func linkNamesTheSameCauseForTheSettingsFile() throws {
        for (name, expected) in Self.settingsStates {
            // A link that goes nowhere and a folder are refused earlier, as a conflict of the plan.
            guard let expected, ["no read rights", "not json"].contains(name) else { continue }
            if name == "no read rights", geteuid() == 0 { continue }
            let cli = try setUp()
            defer { cli.cleanup() }
            try putSettingsState(name, cli)
            let file = cli.home.appendingPathComponent(".claude/settings.json").path
            defer { chmod(file, 0o600) }
            // A reader saves the verdict, so `link` finds the cause and not a verdict to renew.
            _ = try cli.run(["doctor"])
            for args in [["link", "spare"], ["link", "--dry-run", "spare"]] {
                let out = try cli.run(args)
                let shown = said(out).replacingOccurrences(of: "\\/", with: "/")
                #expect(out.status == 1, "\(name) \(args): \(shown)")
                #expect(shown.contains(expected), "\(name) \(args): \(shown)")
                #expect(!shown.contains("Settings changed"), "\(name) \(args): \(shown)")
            }
        }
    }

    /// `init` over a settings file that cannot be seen refuses with that cause and records nothing.
    @Test func initRefusesASettingsLinkThatGoesNowhere() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        try cli.fakeFixture("logged_in")
        let dir = cli.home.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: dir.appendingPathComponent("settings.json").path,
            withDestinationPath: cli.home.path + "/repo/settings.json")
        let out = try cli.run(["init", "--label", "main"])
        #expect(out.status == 1, "\(said(out))")
        #expect(said(out).contains(Messages.settingsLinkGoesNowhere), "\(said(out))")
        #expect(!said(out).contains("Recorded"), "\(said(out))")
    }

    /// The shared settings with hooks switched off by the flag.
    static let hooksOffSettings =
        #"{"disableAllHooks":true,"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo one"}]}]}}"#

    /// `verify` with hooks off names the setting and passes the cause on, so the banner and the
    /// row of a linked folder account that shares the settings give the same text.
    @Test func verifyWithHooksOffNamesTheSettingForTheBannerAndTheFolderRow() throws {
        let text = HooksOffTextCLITests.causes[0].text
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try cli.settings(Self.hooksOffSettings)
        let out = try cli.run(["verify", "spare", "--no-reading"])
        #expect(out.status == 1)
        #expect(said(out).contains(text), "\(said(out))")
        #expect(!said(out).contains("accept-source-change"))
        let status = try json(try cli.run(["status", "--cached", "--json"]))
        #expect((status["banner"] as? [String: Any])?["text"] as? String == text)
        let error = try row(cli, "spare")["error"] as? [String: Any]
        #expect(error?["text"] as? String == text)
    }

    /// Once a reader saved hooks off, `link <label>` and `link --accept-source-change --all`,
    /// dry run or not, exit 1 with the text and change nothing.
    @Test func linkWithHooksOffRefusesWithTheTextThatNamesTheSetting() throws {
        let text = HooksOffTextCLITests.causes[0].text
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.settings(Self.hooksOffSettings)
        _ = try cli.run(["doctor"])
        let record = cli.read("links.json")
        for arguments in [
            ["link", "spare", "--dry-run"], ["link", "spare"],
            ["link", "--accept-source-change", "--all", "--dry-run"],
        ] {
            let out = try cli.run(arguments)
            #expect(out.status == 1, "\(arguments)")
            #expect(
                String(decoding: out.stderr, as: UTF8.self) == "Error: " + text + "\n",
                "\(arguments)")
            #expect(!said(out).contains("accept-source-change"), "\(arguments)")
            #expect(cli.read("links.json") == record, "\(arguments)")
        }
        #expect(try destination(cli, "settings.json") == nil)
    }
}
