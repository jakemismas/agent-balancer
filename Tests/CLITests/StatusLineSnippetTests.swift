import Core
import Foundation
import Testing

/// The status line snippet of docs/GUIDE.md: the one call it makes, the line that call prints from
/// a fixture status file of made-up accounts, and what it never does: start a program, write a
/// file, read past the saved status or print an email. Every run is the built tool under a
/// temporary home.
@Suite struct StatusLineSnippetTests {
    static let section = "Show it in your status line"
    static let fixtureLine = "next: personal week 47.0% 5h 9.0% | next for fable: lab"
    static let wrongField =
        "The status file has a missing or wrong-typed field. Run agent-balancer status to save it again."

    /// The fixture status, saved just now, so the line carries no age mark.
    static func fixture() throws -> Data {
        let saved = try String(
            contentsOf: Support.root.appendingPathComponent(
                "Tests/Fixtures/state/status-line.json"),
            encoding: .utf8)
        let stamp = ISO8601DateFormatter().string(from: Date())
        return Data(saved.replacing("2026-12-14T12:01:00Z", with: stamp).utf8)
    }

    static func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    /// The settings block the guide asks a person to paste, parsed.
    static func pasted() throws -> [String: Any] {
        let text = try ReadmeTests.section(section, of: ReadmeTests.read(ReadmeTests.guide))
        let open = try #require(text.range(of: "```json\n"))
        let close = try #require(text.range(of: "\n```", range: open.upperBound..<text.endIndex))
        let json = Data(text[open.upperBound..<close.lowerBound].utf8)
        return try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
    }

    /// The words of the command the pasted block runs.
    static func snippet() throws -> [String] {
        let line = try #require(pasted()["statusLine"] as? [String: Any])
        let command = try #require(line["command"] as? String)
        return command.split(separator: " ").map(String.init)
    }

    /// A temporary home with the fake claude, codex and agy, a default settings file and a session
    /// record of Claude Code's own, no config, and `status` as the saved status when given.
    static func home(status: Data?) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.installVendorFakes()
        try cli.settings("{\"env\":{\"K\":\"v\"}}")
        let fm = FileManager.default
        let sessions = cli.home.appendingPathComponent(".claude/sessions")
        try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
        try "{\"pid\":1,\"sessionId\":\"5f2c9a01\",\"name\":\"draft\"}".write(
            to: sessions.appendingPathComponent("1.json"), atomically: true, encoding: .utf8)
        if let status {
            let state = cli.dataRoot.appendingPathComponent("state")
            try fm.createDirectory(
                at: state, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.dataRoot.path)
            let file = state.appendingPathComponent("status.json")
            try status.write(to: file)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        return cli
    }

    /// What Claude Code sends a status line command on standard input, cut to a few fields.
    static func claudeInput(_ value: String) -> String {
        "{\"session_id\":\"\(value)\",\"cwd\":\"\(value)\",\"model\":{\"display_name\":\"\(value)\"},"
            + "\"rate_limits\":{\"five_hour\":{\"used_percentage\":42,\"resets_at\":1}}}\n"
    }

    // MARK: The snippet

    @Test func theGuideAsksForTheOneCallAtTheToolsFirstFixedPath() throws {
        let block = try Self.pasted()
        #expect(Array(block.keys) == ["statusLine"])
        let line = try #require(block["statusLine"] as? [String: Any])
        #expect(Set(line.keys) == ["type", "command"])
        #expect(line["type"] as? String == "command")
        let words = try Self.snippet()
        #expect(words.first == CLIRunner.fixedPaths.first)
        #expect(Array(words.dropFirst()) == ["status", "--line"])
        // One program: nothing a shell would read as a second command, a pipe or a substitution.
        let command = try #require(line["command"] as? String)
        for mark in ["|", ";", "&", "$", "`", ">", "<", "(", "\\", "\"", "'", "\n"] {
            #expect(!command.contains(mark), "\(mark)")
        }
        // The release is built for Apple silicon only, so no document names Intel.
        let package = try String(
            contentsOf: Support.root.appendingPathComponent("packaging/agent-balancer.rb"),
            encoding: .utf8)
        #expect(package.contains("depends_on arch: :arm64"))
        for file in [
            "README.md", ReadmeTests.guide, "docs/ORCHESTRATORS.md", "docs/CONTRACT.md", "llms.txt",
        ] {
            let text = try ReadmeTests.read(file)
            #expect(!text.contains("Intel"), "\(file)")
        }
    }

    @Test func aStatusFileSavedLongAgoEndsTheLineWithItsAge() throws {
        let old = try Data(
            contentsOf: Support.root.appendingPathComponent(
                "Tests/Fixtures/state/status-line.json"))
        let cli = try Self.home(status: old)
        defer { cli.cleanup() }
        let out = try cli.run(["status", "--line"])
        #expect(out.status == 0)
        let line = Self.text(out.stdout)
        #expect(line.hasPrefix(Self.fixtureLine + " | "), "\(line)")
        #expect(line.hasSuffix(" h old\n"), "\(line)")
    }

    @Test func theSnippetsCallPrintsTheLineOfTheFixtureStatusFile() throws {
        let cli = try Self.home(status: try Self.fixture())
        defer { cli.cleanup() }
        let out = try cli.run(Array(try Self.snippet().dropFirst()), stdin: Self.claudeInput("x"))
        #expect(out.status == 0, "\(Self.text(out.stderr))")
        #expect(Self.text(out.stdout) == Self.fixtureLine + "\n")
        #expect(out.stderr.isEmpty)
        // Every row of the fixture has an email, a plan or a session name; the line shows none.
        let fixture = Self.text(try Self.fixture())
        for part in ["@example.com", "max_20x", "max_5x", "key-", "draft the release notes"] {
            #expect(fixture.contains(part), "\(part)")
            #expect(!Self.text(out.stdout).contains(part), "\(part)")
        }
    }

    // MARK: What it never does

    /// The line needs only the saved status: it prints with no config, no readings and a Claude
    /// Code folder of its own, starts none of the fakes and leaves every file of the home as it was.
    @Test func theLineReadsTheSavedStatusAloneAndChangesNothing() throws {
        let cli = try Self.home(status: try Self.fixture())
        defer { cli.cleanup() }
        let before = TreeSnapshot.take(cli.home)
        #expect(before.keys.contains(".claude/sessions/1.json"))
        #expect(!before.keys.contains(".agent-balancer/config.json"))
        let out = try cli.run(["status", "--line"], stdin: Self.claudeInput("x"))
        #expect(out.status == 0, "\(Self.text(out.stderr))")
        #expect(Self.text(out.stdout) == Self.fixtureLine + "\n")
        #expect(TreeSnapshot.differences(before, TreeSnapshot.take(cli.home)).isEmpty)
        // Each fake writes its own record under .ab-fake when it starts.
        #expect(
            !FileManager.default.fileExists(
                atPath: cli.home.appendingPathComponent(".ab-fake").path))
    }

    /// With a registry beside the saved status, where a rebuild could run, the line is still the
    /// saved one and every file stays as it was.
    @Test func theLineRebuildsNothingWhereARebuildCouldRun() throws {
        let cli = try Self.home(status: try Self.fixture())
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        try ConfigStore(context: context).save(Config())
        try HookRecord(context: context).record(.empty)
        let before = TreeSnapshot.take(cli.home)
        let out = try cli.run(["status", "--line"])
        #expect(out.status == 0, "\(Self.text(out.stderr))")
        #expect(Self.text(out.stdout) == Self.fixtureLine + "\n")
        #expect(TreeSnapshot.differences(before, TreeSnapshot.take(cli.home)).isEmpty)
    }

    /// Claude Code sends session data on standard input: the line is the same with it or without
    /// it and holds none of it.
    @Test func theLineIgnoresWhatClaudeCodeSendsIt() throws {
        let cli = try Self.home(status: try Self.fixture())
        defer { cli.cleanup() }
        let canaries = LeakMatrix.canaries()
        let planted = canaries.map(\.value).joined(separator: " ")
        let with = try cli.run(["status", "--line"], stdin: Self.claudeInput(planted))
        let without = try cli.run(["status", "--line"])
        // Inside a session the command also gets the session's own environment.
        let inside = try cli.run(
            ["status", "--line"],
            env: [
                ProtectedEnv.childSessionVariable: "1",
                "CLAUDE_CONFIG_DIR": cli.home.appendingPathComponent("elsewhere").path,
            ], stdin: Self.claudeInput(planted))
        #expect(with.status == 0 && without.status == 0 && inside.status == 0)
        #expect(with.stdout == without.stdout)
        #expect(inside.stdout == without.stdout)
        let seen = Gathered.found(canaries, in: with.stdout + with.stderr)
        #expect(seen.isEmpty, "\(seen)")
    }

    /// The line form stands alone: beside the JSON or the rebuilt form it exits 1, prints no line
    /// and changes nothing, in either order of the flags.
    @Test(arguments: [["--json"], ["--cached"], ["--json", "--cached"]])
    func theLineFormRefusesEveryOtherForm(extra: [String]) throws {
        let cli = try Self.home(status: try Self.fixture())
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        try ConfigStore(context: context).save(Config())
        let before = TreeSnapshot.take(cli.home)
        for args in [["status", "--line"] + extra, ["status"] + extra + ["--line"]] {
            let out = try cli.run(args)
            #expect(out.status == 1, "\(args)")
            #expect(out.stdout.isEmpty, "\(args)")
            #expect(
                Self.text(out.stderr).contains(
                    "Use --line on its own: it prints one line from the saved status."), "\(args)")
        }
        #expect(TreeSnapshot.differences(before, TreeSnapshot.take(cli.home)).isEmpty)
        #expect(try cli.run(["status", "--line"]).status == 0)
    }

    // MARK: A status it cannot show

    static func document(next: String, accounts: String = "[]") -> Data {
        Data(#"{ "schemaVersion": 1, "accounts": \#(accounts), "next": \#(next) }"#.utf8)
    }

    /// Each saved status the line cannot show exits 1 with no line, says what to run, and never
    /// shows the text of the file.
    @Test func eachStatusItCannotShowExitsOneWithNoLine() throws {
        let email = "pat@example.com"
        let emailRow = #"[{ "label": "\#(email)", "email": "\#(email)", "role": "pool" }]"#
        let emailNext =
            #"{ "all": { "label": "\#(email)", "reason": "r" }, "fable": { "label": null, "reason": "r" } }"#
        let cases: [(Data?, String)] = [
            (nil, "Setup has not run. Run `agent-balancer init`."),
            (
                Data("not a status \(email)".utf8),
                "The status file is not a status document. Run agent-balancer status to save it again."
            ),
            (
                Data(#"{ "schemaVersion": 2, "accounts": [] }"#.utf8),
                "The status file is newer than this tool reads. Update agent-balancer."
            ),
            (Data(#"{ "schemaVersion": 1, "accounts": [] }"#.utf8), Self.wrongField),
            (Self.document(next: emailNext, accounts: emailRow), Self.wrongField),
        ]
        for (status, said) in cases {
            let cli = try Self.home(status: status)
            defer { cli.cleanup() }
            let before = TreeSnapshot.take(cli.home)
            let out = try cli.run(["status", "--line"])
            #expect(out.status == 1, "\(said)")
            #expect(out.stdout.isEmpty, "\(said)")
            #expect(Self.text(out.stderr).contains(said), "\(Self.text(out.stderr))")
            #expect(!Self.text(out.stderr).contains(email), "\(said)")
            #expect(TreeSnapshot.differences(before, TreeSnapshot.take(cli.home)).isEmpty)
        }
    }

    /// With setup done and no status saved, the line says to save one. Without a config the same
    /// run says setup has not run, since `status` would say that too.
    @Test func aSetUpHomeWithNoSavedStatusSaysToSaveOne() throws {
        let cli = try Self.home(status: nil)
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        try ConfigStore(context: context).save(
            Config(accounts: [
                Account(
                    label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com")
            ]))
        let out = try cli.run(["status", "--line"])
        #expect(out.status == 1 && out.stdout.isEmpty)
        #expect(
            Self.text(out.stderr)
                == "Error: No status is saved yet. Run agent-balancer status to save one.\n")
    }

    /// The saved status is read through the no-follow reader: a link in its place is refused,
    /// never followed.
    @Test func aLinkInPlaceOfTheStatusFileIsNeverFollowed() throws {
        let cli = try Self.home(status: nil)
        defer { cli.cleanup() }
        let fm = FileManager.default
        let target = cli.home.appendingPathComponent("elsewhere.json")
        try Self.fixture().write(to: target)
        let state = cli.dataRoot.appendingPathComponent("state")
        try fm.createDirectory(at: state, withIntermediateDirectories: true)
        try fm.createSymbolicLink(
            at: state.appendingPathComponent("status.json"), withDestinationURL: target)
        let out = try cli.run(["status", "--line"])
        #expect(out.status == 1)
        #expect(out.stdout.isEmpty)
        #expect(Self.text(out.stderr).contains("Run agent-balancer status to save it again."))
    }

    /// One read of at most the reader's 1 MiB: a file at the bound is read, one byte past it is
    /// refused, and a 40,000-character label stops the line, each in well under the bound.
    @Test func aStatusFileAtTheReadersBoundIsReadAndOnePastItIsRefused() throws {
        let limit = NoFollowReader.defaultLimit
        var at = try Self.fixture()
        at.append(Data(repeating: 0x20, count: limit - at.count))
        #expect(at.count == limit)
        var past = at
        past.append(0x20)
        let long = String(repeating: "a", count: 40_000)
        let longNext =
            #"{ "all": { "label": "\#(long)", "reason": "r" }, "fable": { "label": null, "reason": "r" } }"#
        let started = Date()
        for (status, code) in [(at, Int32(0)), (past, 1), (Self.document(next: longNext), 1)] {
            let cli = try Self.home(status: status)
            defer { cli.cleanup() }
            let out = try cli.run(["status", "--line"])
            #expect(out.status == code)
            if code == 0 { #expect(Self.text(out.stdout) == Self.fixtureLine + "\n") }
            if status == past {
                #expect(
                    Self.text(out.stderr).contains(
                        "The status file could not be read. Run agent-balancer status to save it again."
                    ))
            }
            #expect(!Self.text(out.stdout + out.stderr).contains(long))
        }
        #expect(Date().timeIntervalSince(started) < 60)
    }

    // MARK: The status the tool saves

    /// The line reads what the tool itself saves: after the rebuilt status of made-up accounts,
    /// it names that status's next accounts with the first one's use.
    @Test func theLineReadsTheStatusTheToolSaves() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: [
            Account(
                label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                expectedPlanTier: "max_20x"),
            Account(label: "lab", kind: Kind.token, role: Role.pool, accountKey: "key-lab"),
        ])
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        // A token account needs its token file to be picked; the token is made up at run time.
        let file = try TokenPaths.fileURL(context: context, label: "lab")
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let secret = "sk-" + "ant-" + "oat01-" + String(repeating: "b2", count: 20)
        try "{\"env\":{\"\(ProtectedEnv.tokenVariable)\":\"\(secret)\"}}".write(
            to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try HookRecord(context: context).record(.empty)
        let now = Date()
        for (label, weekly, five, days) in [("main", 41.0, 18.0, 3.0), ("lab", 22.0, 4.0, 2.0)] {
            let resets = now.addingTimeInterval(days * 86_400)
            try ReadingStore(context: context).save(
                Reading(
                    readAt: now,
                    windows: [
                        WindowName.sevenDay: WindowReading(
                            usedPercent: weekly, resetsAt: resets, readAt: now),
                        WindowName.fiveHour: WindowReading(
                            usedPercent: five, resetsAt: now.addingTimeInterval(3_600),
                            readAt: now),
                    ]), label: label)
        }
        let saved = try cli.run(["status", "--cached", "--json"])
        #expect(saved.status == 0, "\(Self.text(saved.stderr))")
        let document = try #require(
            JSONSerialization.jsonObject(with: saved.stdout) as? [String: Any])
        let next = try #require(document["next"] as? [String: Any])
        let all = try #require((next["all"] as? [String: Any])?["label"] as? String)
        #expect(all == "lab")
        let fable = ((next["fable"] as? [String: Any])?["label"] as? String) ?? "none"
        let rows = try #require(document["accounts"] as? [[String: Any]])
        let row = try #require(rows.first { $0["label"] as? String == all })
        func use(_ key: String) -> String {
            guard let used = (row[key] as? [String: Any])?["usedPercent"] as? Double else {
                return "n/a"
            }
            return String(format: "%.1f%%", used)
        }
        let out = try cli.run(["status", "--line"])
        #expect(out.status == 0, "\(Self.text(out.stderr))")
        #expect(
            Self.text(out.stdout)
                == "next: \(all) week \(use("weekly")) 5h \(use("fiveHour")) | next for fable: \(fable)\n"
        )
        #expect(Self.text(out.stdout).hasPrefix("next: lab week 22.0% 5h 4.0% | "))
        #expect(!Self.text(out.stdout + out.stderr).contains(secret))
    }

    // MARK: The docs

    @Test func theGuideSaysThePersonPastesItAndListsItsLimits() throws {
        let text = ReadmeTests.flat(
            try ReadmeTests.section(Self.section, of: ReadmeTests.read(ReadmeTests.guide)))
        for phrase in [
            "This status line is optional and docs only: agent-balancer never writes it.",
            "paste this into your own Claude Code settings, such as `~/.claude/settings.json`, yourself:",
            "Settings hold one status line, so this replaces one you already have.",
            "To keep yours, have your own status line script run the same command as its last line",
            "It shows the tool's own data only: the status the tool saved last, which the menu bar app saves again each minute while it runs.",
            "It never refreshes a reading, starts no other program, writes nothing and reads nothing from `~/.claude`.",
            "It ignores the session data Claude Code sends it.",
            "Claude Code runs it when a session starts and again after events such as each new reply",
            "Claude Code's own usage data for a status line comes only after the session's first API response",
            "and only for claude.ai Pro, Max, and Ultra subscribers, or behind a Claude apps gateway that sets a spend limit for you.",
            "Its five-hour, seven-day and spend limit windows may each be absent, and it has no window for the largest model tier",
            "The line does not use that data.",
            // A failed line blanks the whole status line, so a script guards the call.
            "The command prints no line and exits 1 when it cannot show one: no status is saved yet, the tool refuses a folder of its own, or you ran `agent-balancer uninstall`.",
            "Claude Code then shows a blank status line, so a script that ends with the command loses its own rows too.",
            "guard the call so your script still exits 0: end it with `agent-balancer status --line || true`, with the tool's full path as in the setting above.",
        ] {
            #expect(text.contains(phrase), "\(phrase)")
        }
        // The app saves the status by its own rebuild once a minute, as the guide says.
        #expect(MenuTiming().statusPollSeconds == 60)
        // Uninstalling leaves the setting the person pasted, so the steps say to remove it.
        let uninstall = ReadmeTests.flat(
            try ReadmeTests.section("Uninstall", of: ReadmeTests.read(ReadmeTests.guide)))
        #expect(
            uninstall.contains(
                "1. If you pasted the status line setting into your own Claude Code settings, remove it yourself."
            ))
    }

    /// The line's path is the first branch of the status command and calls only the tool's
    /// context, the status reader and the line, so a read of anything else on it, a vendor's file
    /// included, fails here. The line itself takes the loaded status and calls no reader.
    @Test func theLinesPathCallsOnlyTheContextTheStatusReaderAndTheLine() throws {
        let source = try String(
            contentsOf: Support.root.appendingPathComponent(
                "Sources/agent-balancer/Commands/Status.swift"), encoding: .utf8)
        let run = try #require(AppSurfaceTests.block(after: "func run() throws", in: source))
        #expect(run.dropFirst().drop { $0.isWhitespace }.hasPrefix("if line {"))
        let branch = try #require(AppSurfaceTests.block(after: "if line", in: run))
        #expect(
            Self.calls(in: branch) == [
                "ToolError", "ToolContext.current", "StatusReader", "load", "ConfigStore", "print",
                "OneLineStatus.text", "Date",
            ])
        let line = try String(
            contentsOf: Support.root.appendingPathComponent(
                "Sources/Core/ViewModels/OneLineStatus.swift"), encoding: .utf8)
        #expect(
            Self.calls(in: line) == [
                "text", "ToolError", "unreadable", "loaded", "shown", "percent",
                "ConfigValidator.isValidLabel", "usedPercent.map", "Display.percent1",
                "MenuBuilder.trueAge",
            ])
    }

    /// The names a piece of Swift calls, its comments and string literals left out.
    static func calls(in code: String) -> Set<String> {
        let bare = code.replacing(/\/\/[^\n]*/, with: "").replacing(/"[^"\n]*"/, with: "\"\"")
        return Set(
            bare.matches(of: /([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*)\s*\(/).map {
                String($0.1)
            })
    }

    @Test func theContractStatesTheLineAndItsExampleIsTheFixturesLine() throws {
        let contract = try ReadmeTests.read("docs/CONTRACT.md")
        #expect(contract.contains("```\n$ agent-balancer status --line\n\(Self.fixtureLine)\n```"))
        let read = ReadmeTests.flat(try ReadmeTests.section("Read state", of: contract))
        for phrase in [
            "from the saved `state/status.json` alone, read as the menu reads it.",
            "It rebuilds nothing, takes no lock, writes nothing and starts no child process",
            "A program reads `agent-balancer status --json --cached` instead.",
            "A null label shows as none, with no use after it.",
            "It names an account by its label only, never by an email, token, account id or plan.",
            "or holds a label the tool could not have made, and when `--json` or `--cached` comes with it.",
        ] {
            #expect(read.contains(phrase), "\(phrase)")
        }
        let page = ReadmeTests.flat(try ReadmeTests.read("docs/ORCHESTRATORS.md"))
        #expect(
            page.contains(
                "`agent-balancer status --line` prints one line for a person's own status line; a program does not parse it."
            ))
    }
}
