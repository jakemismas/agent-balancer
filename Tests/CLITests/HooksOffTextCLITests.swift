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

    /// The first backticked word of the text is the setting, so the banner offers no command.
    @Test func theMenuBannerShowsTheTextAndOffersNoCommand() throws {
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
            #expect(accounts.banner == BannerModel(text: MenuBuilder.plain(text), command: nil))
        }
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
