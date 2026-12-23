import Foundation
import Testing

@testable import Core

/// The check of the command line tool the app runs: what its `--version` answer says, which calls
/// an out-of-date tool is not asked, the one plain message, and the backstop for a usage answer.
@Suite struct ToolInterfaceTests {
    /// A fake agent-balancer at a fresh path. It logs every call, answers `--version` with
    /// `version` when that is set, and runs `body` for every other call.
    final class FakeTool {
        let home: URL
        let exe: URL
        let log: URL

        init(version: String?, body: String = FakeTool.fine, mode: Int = 0o755) throws {
            home = FileManager.default.temporaryDirectory
                .appendingPathComponent("ab-iface-\(UUID().uuidString)")
            exe = home.appendingPathComponent("bin/agent-balancer")
            log = home.appendingPathComponent("calls.log")
            try FileManager.default.createDirectory(
                at: exe.deletingLastPathComponent(), withIntermediateDirectories: true)
            try install(version: version, body: body, mode: mode)
        }

        deinit { try? FileManager.default.removeItem(at: home) }

        static let fine = "echo \"Done: $1\"\nexit 0"
        static let older = "1.3.0"
        static let current = "1.3.0\ninterface 5"
        static let later = "1.4.0\ninterface 5"
        /// What the 1.3.0 rc1 tool prints for `config set menu.showFable true`.
        static let rc1Usage =
            "Error: Usage: config set <label> email|ends|ending-soon|label|no-limit <value>, or config set refresh.backgroundMinutes <n>."
        /// How the tool's parser answers a verb it does not know.
        static let unknownVerb =
            "Error: Unexpected argument 'signin-check'\nUsage: agent-balancer <subcommand>\n  See 'agent-balancer --help' for more information."
        /// What `claude` prints when a sign-in the tool started fails: its own usage, then the
        /// tool's error line.
        static let claudeUsage =
            "Usage: claude [options] [command] [prompt]\nError login_rejected: Not signed in."

        /// Writes the script anew, so the path holds another file, as an upgrade leaves it.
        func install(version: String?, body: String, mode: Int = 0o755) throws {
            try script(version: version, body: body)
                .write(to: exe, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: exe.path)
        }

        /// Writes the script over the file at the path, which keeps its inode, as a copy over the
        /// old file leaves it.
        func overwrite(version: String?, body: String) throws {
            let handle = try FileHandle(forWritingTo: exe)
            defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: Data(script(version: version, body: body).utf8))
        }

        func script(version: String?, body: String) -> String {
            var script = "#!/bin/sh\necho \"$*\" >> '\(log.path)'\n"
            if let version {
                script += """
                    if [ "$1" = "--version" ]; then
                    cat <<'VERSION'
                    \(version)
                    VERSION
                    exit 0
                    fi

                    """
            }
            return script + body + "\n"
        }

        /// A file whose presence changes how `flagged` answers, with the file at the path kept.
        func flag(_ name: String) -> URL { home.appendingPathComponent("flag-\(name)") }

        func set(_ name: String, _ on: Bool) throws {
            if on {
                try Data().write(to: flag(name))
            } else {
                try? FileManager.default.removeItem(at: flag(name))
            }
        }

        /// A body that answers `--version` with `version`, unless a flag says to hang, to fail or
        /// to answer without a release, and runs every other call as `fine` does.
        func flagged(_ version: String) -> String {
            """
            if [ "$1" = "--version" ]; then
            [ -f '\(flag("hang").path)' ] && exec sleep 10
            [ -f '\(flag("fail").path)' ] && exit 1
            [ -f '\(flag("garbage").path)' ] && { echo 'Fine'; exit 0; }
            cat <<'VERSION'
            \(version)
            VERSION
            exit 0
            fi
            \(FakeTool.fine)
            """
        }

        var context: ToolContext { ToolContext(home: home, ambient: [:]) }

        /// A runner whose checks wait for the fake's version as long as a test waits for its
        /// result, since a busy machine can answer later than the app's own limit.
        var runner: CLIRunner {
            CLIRunner(context: context, candidates: [exe], versionWait: MainActorWait.ceiling)
        }

        /// A runner with the app's own limit, for the tests of that limit.
        var appRunner: CLIRunner { CLIRunner(context: context, candidates: [exe]) }

        /// Every call in order, the version checks included.
        func calls() -> [String] {
            ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
                .split(separator: "\n").map(String.init)
        }

        /// The status file the window and the menu read.
        func status(_ json: String = ManageViewModelTests.accountsJson) throws {
            let writer = NoFollowWriter(root: context.dataRoot)
            try writer.put(Data(json.utf8), folders: ["state"], name: "status.json")
        }
    }

    static func output(
        _ stdout: String, status: Int32 = 0, stderr: String = "", timedOut: Bool = false
    )
        -> RunOutput
    {
        RunOutput(
            status: status, stdout: stdout, stderr: stderr, timedOut: timedOut, truncated: false)
    }

    /// The notice's words, the same for every mismatch.
    static let lead = "The command line tool is out of date. Update it to use every feature:"
    /// The one line a failed command shows: the words, then the command.
    static let mismatchText =
        "The command line tool is out of date. Update it to use every feature: brew upgrade agent-balancer"
    /// The small line for a 1.3.0 tool that prints no interface: this build's release on the app's
    /// side, so a release bump keeps these.
    static let olderDetail = "Tool 1.3.0 (interface 1), app \(Version.current) (interface 5)."
    /// The one line a current tool's refusal shows where a screen shows text only.
    static let rejectionText =
        "The command line tool did not accept this command. Run agent-balancer doctor in Terminal for details."

    // MARK: What the answer says

    @Test func aVersionAnswerCountsOnlyWhenItNamesARelease() {
        let cases: [(RunOutput, ToolVersion?)] = [
            (Self.output("1.3.0\ninterface 2\n"), ToolVersion(release: "1.3.0", interface: 2)),
            (Self.output("1.3.0\n"), ToolVersion(release: "1.3.0", interface: nil)),
            (Self.output("1.3.0"), ToolVersion(release: "1.3.0", interface: nil)),
            (
                Self.output("  1.3.0 \n\n interface 3 \n"),
                ToolVersion(release: "1.3.0", interface: 3)
            ),
            (
                Self.output("1.3.0-rc2\ninterface 2\n"),
                ToolVersion(release: "1.3.0-rc2", interface: 2)
            ),
            (
                Self.output("1.3.0\nother\ninterface 2\n"),
                ToolVersion(release: "1.3.0", interface: 2)
            ),
            (Self.output(""), nil),
            (Self.output("Fine: --version\n"), nil),
            (Self.output("interface 2\n1.3.0\n"), nil),
            (Self.output("1.3.0\ninterface 2\n", status: 1), nil),
            (Self.output("1.3.0\ninterface 2\n", status: 2), nil),
            (Self.output("1.3.0\ninterface 2\n", status: -1, timedOut: true), nil),
            (Self.output("", status: 2, stderr: FakeTool.rc1Usage), nil),
            (Self.output("Usage: agent-balancer <subcommand>\n"), nil),
        ]
        for (output, expected) in cases {
            #expect(ToolVersion.parse(output) == expected, "\(output.stdout) \(output.status)")
        }
        #expect(ToolVersion(release: "1.3.0", interface: nil).speaks == 1)
        #expect(ToolVersion(release: "1.3.0", interface: 7).speaks == 7)
        #expect(ToolVersion.app == ToolVersion(release: Version.current, interface: 5))
    }

    /// Every way to write the interface line: a form the app can read gives its number, one it
    /// cannot read leaves the tool unjudged, and none at all means interface 1.
    @Test func anInterfaceLineIsReadAsItsNumberUnreadAsUnjudgedAndAbsentAsInterface1() {
        let readable: [(String) -> String] = [
            { "interface \($0)" }, { "Interface \($0)" }, { "INTERFACE \($0)" },
            { "interface: \($0)" }, { "Interface: \($0)" }, { "interface:\($0)" },
            { "interface\t\($0)" }, { "interface:\t\($0)" }, { "\tinterface \($0)\t" },
            { "interface  \($0)" }, { "interface : \($0)" }, { "interface\($0)" },
        ]
        // A word that only starts with `interface`, such as a plural, could be a later tool's.
        let unreadable = [
            "interface", "interface:", "interface two", "interface 0", "interface -1",
            "interface +2", "interface 2x", "interface 2 3", "interface 2.0", "interface \u{0662}",
            "interface 99999999999999999999", "Interface version: 3", "interface=3",
            "interfaces 2", "interfaced 2", "Interfaces: 3", "INTERFACES 2", "interfacex2",
        ]
        let absent = ["", "other", "the interface 2", "iface 2", "inter face 2", "2 interface"]
        for number in [1, 2, 3, 9999, 10000] {
            for form in readable {
                let line = form(String(number))
                let answer = Self.output("1.3.0\n\(line)\n")
                #expect(
                    ToolVersion.parse(answer) == ToolVersion(release: "1.3.0", interface: number),
                    "\(line)")
                #expect(ToolVersion.isInterfaceLine(line.trimmingCharacters(in: .whitespaces)))
            }
        }
        for line in unreadable {
            #expect(ToolVersion.parse(Self.output("1.3.0\n\(line)\n")) == nil, "\(line)")
            // Even after a line the app can read, the first interface line decides.
            #expect(
                ToolVersion.parse(Self.output("1.3.0\n\(line)\ninterface 2\n")) == nil, "\(line)")
            #expect(ToolVersion.isInterfaceLine(line), "\(line)")
            #expect(ToolVersion.interfaceNumber(line) == nil, "\(line)")
        }
        for line in absent {
            #expect(
                ToolVersion.parse(Self.output("1.3.0\n\(line)\n"))
                    == ToolVersion(release: "1.3.0", interface: nil), "\(line)")
            #expect(!ToolVersion.isInterfaceLine(line), "\(line)")
        }
    }

    @Test func releasesAtTheirBoundaries() {
        let releases: [(String, Bool)] = [
            ("1.3", true), ("1.3.0", true), ("1.3.0.4", true), ("1.3.0.4.5", false), ("1", false),
            ("1.", false), (".1", false), ("1..3", false), ("1.3.0-rc2", true),
            ("1.3.0-rc.2-x", true), ("1.3.0-", false), ("1.3.0-rc 2", false), ("1.3.0-rc2!", false),
            ("v1.3.0", false), ("1.3.0 (x)", false), ("\u{0661}.3.0", false),
            ("1." + String(repeating: "0", count: 30), true),
            ("1." + String(repeating: "0", count: 31), false), ("", false),
        ]
        for (text, ok) in releases { #expect(ToolVersion.isRelease(text) == ok, "\(text)") }
    }

    // MARK: Which call needs which interface

    static let endsAt = "2027-01-01T00:00:00Z"

    /// Every command the Manage accounts window can build, one per shape and end choice. The
    /// switch fails to build when a new shape is added and not listed here.
    static func manageCommands(now: Date, label: String = "lab") -> [ManageCommand] {
        let day = ManageFormat.isoDay(now.addingTimeInterval(30 * 86_400))
        let all: [ManageCommand] = [
            .add(label: "spare", email: nil, kind: Kind.token, end: .never),
            .add(label: "spare", email: "spare@example.com", kind: Kind.folder, end: .soon),
            .add(label: "spare", email: nil, kind: Kind.token, end: .on(day)),
            .removeAccount(label: label), .setEnds(label: label, date: nil),
            .setEnds(label: label, date: day), .setEndingSoon(label: label, on: true),
            .setEndingSoon(label: label, on: false), .login(label: label),
            .loginBrowser(label: label), .setShowFable(true), .setShowFable(false),
            .setMain(label: label),
            .shareSessions(label: label, on: true), .shareSessions(label: label, on: false),
            .checkSettings, .shareSettings(label: label, digest: nil),
            .shareSettings(label: label, digest: String(repeating: "ab", count: 32)),
            .acceptHooks(digest: nil),
            .acceptHooks(digest: String(repeating: "ab", count: 32)),
            .acceptPlan(label: label, plan: "max_5x"),
        ]
        for command in all {
            switch command {
            case .add, .removeAccount, .setEnds, .setEndingSoon, .login, .loginBrowser,
                .setShowFable, .setMain, .shareSessions, .checkSettings,
                .shareSettings, .acceptHooks, .acceptPlan:
                break
            }
        }
        return all
    }

    /// The menu's own calls, as MenuController runs them.
    static let menuCalls: [[String]] = [
        ["status", "--cached"], ["refresh"], ["signin-check"],
        ["signin-noted", "lab", "--ends-at", endsAt], ["refresh", "--engine", Engine.antigravity],
    ]

    /// Every call the app makes.
    static func appCalls(now: Date = Date()) -> [[String]] {
        manageCommands(now: now).compactMap { $0.arguments(now: now) } + menuCalls
    }

    /// The calls interface 2 added, worked out apart from the rule under test.
    static func cameWithInterface2(_ call: [String]) -> Bool {
        call.first == "signin-check" || call.first == "signin-noted"
            || call.starts(with: ["config", "set", "menu.showFable"])
    }

    /// The app's one call that interface 3 added: the refresh of an engine read only on a click.
    static func cameWithInterface3(_ call: [String]) -> Bool {
        call.starts(with: ["refresh", "--engine"])
    }

    /// The call interface 4 added: a folder account starts or stops sharing its sessions.
    static func cameWithInterface4(_ call: [String]) -> Bool { call.first == "share-sessions" }

    /// The calls interface 5 added: the digest of a `link` dry run, applying a plan by its digest,
    /// and accepting a changed plan with `config set <label> plan`.
    static func cameWithInterface5(_ call: [String]) -> Bool {
        (call.first == "link"
            && (call.contains("--dry-run") || call.contains { $0.hasPrefix("--plan-digest") }))
            || (call.count == 5 && call[0] == "config" && call[1] == "set" && call[3] == "plan")
    }

    /// The interface a call came with, worked out apart from the rule under test.
    static func cameWith(_ call: [String]) -> Int {
        if cameWithInterface5(call) { return 5 }
        if cameWithInterface4(call) { return 4 }
        return cameWithInterface3(call) ? 3 : cameWithInterface2(call) ? 2 : 1
    }

    @Test func everyCallTheAppMakesNeedsTheInterfaceItCameWith() {
        let calls = Self.appCalls()
        #expect(calls.count == Self.manageCommands(now: Date()).count + Self.menuCalls.count)
        for call in calls {
            #expect(ToolInterface.needed(call) == Self.cameWith(call), "\(call)")
            #expect(ToolInterface.needed(call) <= ToolInterface.current, "\(call)")
        }
        // Each of the three calls that came with interface 2 is among the app's calls.
        #expect(calls.filter { Self.cameWithInterface2($0) }.count == 4)
        #expect(calls.filter { Self.cameWithInterface3($0) }.count == 1)
        // A plain refresh, the timer's and Refresh now's, still needs only interface 1.
        #expect(ToolInterface.needed(["refresh"]) == 1)
        #expect(ToolInterface.needed(["refresh", "--force"]) == 1)
        #expect(ToolInterface.needed(["refresh", "--engine=antigravity"]) == 3)
        for call in [["share-sessions", "lab", "on"], ["share-sessions", "lab", "off"]] {
            #expect(ToolInterface.needed(call) == Self.cameWith(call), "\(call)")
        }
        #expect(ToolInterface.needed(["share-sessions"]) == 4)
        // An older tool prints no digest and does not know the option.
        let digest = String(repeating: "a", count: 64)
        for call in [
            ["link", "lab", "--dry-run"], ["link", "--repair", "lab", "--dry-run"],
            ["link", "--accept-source-change", "--dry-run"],
            ["link", "--accept-source-change", "--all", "--dry-run"],
            ["link", "lab", "--plan-digest", digest], ["link", "lab", "--plan-digest=\(digest)"],
            ["link", "--accept-source-change", "--plan-digest", digest],
            ["config", "set", "lab", "plan", "max_5x"],
        ] {
            #expect(ToolInterface.needed(call) == 5, "\(call)")
            #expect(ToolInterface.needed(call) == Self.cameWith(call), "\(call)")
        }
        for call in [["link", "lab"], ["link", "--accept-source-change"], ["unlink", "lab"]] {
            #expect(ToolInterface.needed(call) == 1, "\(call)")
        }
        // Shapes next to them still need only interface 1.
        for call in [
            ["config", "set", "lab", "ends", "none"],
            ["config", "set", "refresh.backgroundMinutes", "5"],
            ["config", "show"], ["config"], [], ["status", "--json"], ["--version"],
            ["config", "set", "menu.showFable"],
        ] {
            let expected = call == ["config", "set", "menu.showFable"] ? 2 : 1
            #expect(ToolInterface.needed(call) == expected, "\(call)")
        }
        #expect(ToolInterface.versionText == "\(Version.current)\ninterface 5")
    }

    /// The app runs the tool only through these calls: a call added to a view model without a
    /// place in this list fails here.
    @Test func theAppsCallsInTheSourcesAreTheOnesTheseTestsHold() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent("Sources/Core/ViewModels")
        var literal: [String] = []
        var dynamic = 0
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() {
            let text = try String(
                contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            for match in text.matches(of: /runner\.run\(\s*(\[[^\]]*\]|[a-z]+)/) {
                let first = String(match.output.1)
                if first.hasPrefix("[") { literal.append(first) } else { dynamic += 1 }
            }
        }
        #expect(
            literal.sorted() == [
                #"["refresh", "--engine", engine]"#, #"["refresh"]"#, #"["signin-check"]"#,
                #"["signin-noted", label, "--ends-at", instant]"#, #"["status", "--cached"]"#,
            ])
        // The one call that takes its arguments from a Manage command.
        #expect(dynamic == 1)
    }

    // MARK: The gate and the backstop, against fake tools

    @Test(arguments: [nil, 1, 2, 3, 9999] as [Int?])
    func aCallRunsOnlyWhenTheToolSpeaksTheInterfaceItNeeds(interface: Int?) throws {
        let version = interface.map { "1.3.0\ninterface \($0)" } ?? FakeTool.older
        let tool = try FakeTool(version: version)
        let runner = tool.runner
        let speaks = interface ?? 1
        for call in Self.appCalls() {
            let before = tool.calls().count
            // The first call asks the tool its version; the file is unchanged for the others.
            let asked = before == 0 ? ["--version"] : []
            let needed = Self.cameWith(call)
            if needed > speaks {
                do {
                    _ = try runner.run(call, timeout: 30)
                    Issue.record("ran \(call) on interface \(speaks)")
                } catch let error as ToolMismatch {
                    #expect(error.tool == ToolVersion(release: "1.3.0", interface: interface))
                    #expect(error.localizedDescription == Self.mismatchText, "\(call)")
                    // The line names the interface the tool speaks, as `olderDetail` does for 1.
                    let detail = Self.olderDetail.replacingOccurrences(
                        of: "(interface 1)", with: "(interface \(speaks))")
                    #expect(error.detail == detail, "\(call)")
                }
                // Asked its version once, and nothing else.
                #expect(Array(tool.calls().dropFirst(before)) == asked, "\(call)")
            } else {
                let out = try runner.run(call, timeout: 30)
                #expect(out.status == 0 && out.stdout == "Done: \(call[0])\n", "\(call)")
                #expect(
                    Array(tool.calls().dropFirst(before)) == asked + [call.joined(separator: " ")],
                    "\(call)")
            }
        }
        // Only a tool below this app's interface is ever shown the notice.
        #expect((runner.olderTool(at: tool.exe) != nil) == (speaks < ToolInterface.current))
    }

    @Test func anOutOfDateToolThatAnswersWithItsUsageTextGivesThePlainMessageForEveryCall() throws {
        let bodies = [
            "echo '\(FakeTool.rc1Usage)' >&2\nexit 2",
            "echo '\(FakeTool.rc1Usage)' >&2\nexit 1",
            "printf '%s\\n' \"\(FakeTool.unknownVerb)\" >&2\nexit 64",
            "echo 'Usage: agent-balancer <subcommand>'\nexit 2",
        ]
        for body in bodies {
            // It answers `--version` with the same usage text, so its version is not known.
            let tool = try FakeTool(version: nil, body: body)
            for call in Self.appCalls() {
                do {
                    _ = try tool.runner.run(call, timeout: 30)
                    Issue.record("no mismatch for \(call)")
                } catch let error as ToolMismatch {
                    #expect(error.tool == nil && error.detail == nil)
                    #expect(error.localizedDescription == Self.mismatchText, "\(call)")
                    #expect(!error.localizedDescription.contains("Usage"))
                }
            }
            // And an older tool that also does not know an interface 1 call names its version.
            let old = try FakeTool(version: FakeTool.older, body: body)
            #expect(throws: ToolMismatch(tool: ToolVersion(release: "1.3.0", interface: nil))) {
                _ = try old.runner.run(["config", "set", "lab", "ends", "none"], timeout: 30)
            }
        }
    }

    /// The backstop judges only the forms of this tool's own usage answers: an unjudged or
    /// out-of-date tool's is a mismatch, and a current or later tool's is a rejection, so neither
    /// reaches a screen. A `Usage: claude` line a sign-in passes through, or any other error of the
    /// tool's own, reaches the screen as the tool printed it.
    @Test func onlyAnUnjudgedOrOutOfDateToolsOwnUsageAnswerIsAMismatch() throws {
        let answers: [(body: String, own: Bool)] = [
            ("echo '\(FakeTool.rc1Usage)' >&2\nexit 1", true),
            ("printf '%s\\n' \"\(FakeTool.unknownVerb)\" >&2\nexit 64", true),
            ("printf '%s\\n' \"\(FakeTool.claudeUsage)\"\nexit 1", false),
            ("printf '%s\\n' \"\(FakeTool.claudeUsage)\" >&2\nexit 1", false),
            ("echo 'Usage: claude auth login'\nexit 64", false),
            ("echo 'Error: No account has room.' >&2\nexit 64", false),
        ]
        let versions: [(answer: String?, tool: ToolVersion?)] = [
            (nil, nil), ("Fine", nil),
            (FakeTool.older, ToolVersion(release: "1.3.0", interface: nil)),
            ("1.3.0\ninterface 1", ToolVersion(release: "1.3.0", interface: 1)),
            (FakeTool.current, ToolVersion(release: "1.3.0", interface: 5)),
            (FakeTool.later, ToolVersion(release: "1.4.0", interface: 5)),
        ]
        for (body, own) in answers {
            for (answer, version) in versions {
                let tool = try FakeTool(version: answer, body: body)
                let call = ["login", "lab", "--browser"]
                let current = version?.isCurrent == true
                let place = "\(body) \(String(describing: answer))"
                do {
                    let out = try tool.runner.run(call, timeout: 30)
                    #expect(!own, "ran: \(place)")
                    #expect(out.status != 0, "\(place)")
                } catch let error as ToolMismatch {
                    #expect(own && !current, "mismatch: \(place)")
                    #expect(error.tool == version, "\(place)")
                    #expect(!error.text.contains("Usage"), "\(place)")
                } catch let error as ToolRejection {
                    #expect(own && current, "rejection: \(place)")
                    #expect(error.tool == version, "\(place)")
                    #expect(error.text == Self.rejectionText, "\(place)")
                }
            }
        }
    }

    @Test func theUsageAnswerRuleReadsOnlyThisToolsOwnForms() {
        let lines: [(String, Bool)] = [
            (FakeTool.rc1Usage, true), (FakeTool.unknownVerb, true),
            ("Usage: agent-balancer", true), ("Usage: agent-balancer config set <label>", true),
            ("  Usage: agent-balancer <subcommand>", true), ("Error: Usage: x", true),
            ("Usage: agent-balancerx", false),
            ("Usage: claude [options] [command] [prompt]", false),
            (FakeTool.claudeUsage, false), ("Usage: x", false), ("usage: agent-balancer", false),
            ("Error: usage is high", false), ("Error: The 5-hour Usage: 40%", false),
            ("Error login_rejected: Not signed in.", false), ("Could not save that.", false),
            ("", false),
        ]
        let runs: [(status: Int32, timedOut: Bool)] = [
            (0, false), (1, false), (2, false), (64, false), (65, false), (-1, true),
        ]
        for (line, own) in lines {
            for run in runs {
                let failed = run.status != 0 && !run.timedOut
                for (stdout, stderr) in [(line, ""), ("", line), ("Saved.\n" + line, "")] {
                    let output = Self.output(
                        stdout, status: run.status, stderr: stderr, timedOut: run.timedOut)
                    #expect(
                        CLIRunner.isUsageAnswer(output) == (own && failed),
                        "\(line) \(run.status) \(run.timedOut)")
                }
            }
        }
    }

    // MARK: The message

    /// The words say what to do and never compare versions; the small line names both, and only
    /// when the tool named its own.
    @Test func theMessageSaysWhatToDoAndNamesBothVersionsApart() {
        let tools: [ToolVersion?] = [
            nil, ToolVersion(release: "1.3.0", interface: nil),
            ToolVersion(release: "1.2.0", interface: 1),
            ToolVersion(release: "1.3.0-rc2", interface: 1),
            ToolVersion(release: "1.3.0", interface: 2),
            ToolVersion(release: "1.4.0", interface: 5),
        ]
        for tool in tools {
            let mismatch = ToolMismatch(tool: tool)
            #expect(mismatch.lead == Self.lead)
            #expect(mismatch.command == "brew upgrade agent-balancer")
            #expect(mismatch.text == Self.mismatchText)
            #expect(mismatch.localizedDescription == Self.mismatchText)
            if let tool {
                #expect(
                    mismatch.detail
                        == "Tool \(tool.release) (interface \(tool.speaks)), app \(Version.current) (interface 5)."
                )
            } else {
                #expect(mismatch.detail == nil)
            }
            for words in [mismatch.text, mismatch.detail ?? ""] {
                for compared in ["older", "newer", " than ", "match", "Usage", "\n"] {
                    #expect(!words.contains(compared), "\(words)")
                }
            }
            #expect(
                MenuBuilder.toolNotice(mismatch)
                    == BannerModel(
                        text: Self.lead, command: "brew upgrade agent-balancer",
                        detail: mismatch.detail))
        }
        #expect(
            ToolMismatch(tool: ToolVersion(release: "1.3.0", interface: nil)).detail
                == Self.olderDetail)
    }

    /// A current tool's refusal says it did not accept the command and names the command that
    /// checks the setup, then the notice's small line with both versions; it never quotes the
    /// tool's text or tells the tool to update.
    @Test func theRejectionSaysTheToolDidNotAcceptTheCommandAndNeverToUpdate() {
        let tools: [ToolVersion?] = [
            nil, ToolVersion(release: "1.3.0", interface: 2),
            ToolVersion(release: "1.3.0-rc2", interface: 2),
            ToolVersion(release: "1.4.0", interface: 5),
            ToolVersion(release: "2.0.0", interface: 9999),
        ]
        for tool in tools {
            let rejection = ToolRejection(tool: tool)
            #expect(rejection.lead == "The command line tool did not accept this command.")
            #expect(rejection.step == "Run agent-balancer doctor in Terminal for details.")
            #expect(rejection.command == "agent-balancer doctor")
            #expect(rejection.text == Self.rejectionText)
            #expect(rejection.localizedDescription == Self.rejectionText)
            #expect(rejection.detail == ToolMismatch(tool: tool).detail)
            if let tool {
                #expect(
                    rejection.detail
                        == "Tool \(tool.release) (interface \(tool.speaks)), app \(Version.current) (interface 5)."
                )
            } else {
                #expect(rejection.detail == nil)
            }
            for words in [rejection.lead, rejection.step, rejection.detail ?? ""] {
                for banned in [
                    "Usage", "brew", "upgrade", "Update", "out of date", "older", "newer", " than ",
                    "\n",
                ] {
                    #expect(!words.contains(banned), "\(words)")
                }
            }
        }
        // The menu gives the same command a Copy button wherever a status text names it.
        #expect(MenuBuilder.allowedCommand(ToolRejection.doctorCommand) == "agent-balancer doctor")
    }

    // MARK: Missing, refused, slow and replaced tools

    @Test @MainActor func aMissingToolIsNeverAskedAndShowsNoNotice() throws {
        let tool = try FakeTool(version: FakeTool.older)
        let gone = tool.home.appendingPathComponent("nope/agent-balancer")
        let runner = CLIRunner(context: tool.context, candidates: [gone])
        #expect(throws: ToolError("agent-balancer was not found.", code: .checkFailed)) {
            _ = try runner.run(["signin-check"])
        }
        #expect(runner.checkTool() == nil)
        #expect(runner.olderTool(at: nil) == nil)
        #expect(runner.olderTool(at: gone) == nil)
        let menu = MenuController(context: tool.context, runner: runner)
        #expect(menu.screen.notice == nil)
        if case .card(let card) = menu.screen {
            #expect(card.title == "agent-balancer not found")
        } else {
            Issue.record("expected the not-found card")
        }
        let manage = ManageViewModel(context: tool.context, runner: runner)
        #expect(manage.olderTool == nil && !manage.fableNeedsNewerTool)
        #expect(manage.offReason == "Management is off: agent-balancer was not found.")
        #expect(tool.calls().isEmpty)
    }

    @Test func aRefusedToolIsNeverAskedItsVersion() throws {
        // Writable by its group, so the test of a binary refuses it.
        let tool = try FakeTool(version: FakeTool.older, mode: 0o775)
        let runner = tool.runner
        #expect(throws: ToolError.self) { _ = try runner.run(["refresh"]) }
        #expect(runner.checkTool() == nil)
        #expect(runner.olderTool(at: tool.exe) == nil)
        #expect(tool.calls().isEmpty)
    }

    /// The limit in seconds, held as a number apart from the constant under test.
    @Test func aToolThatDoesNotAnswerItsVersionInTimeIsNotJudged() throws {
        let tool = try FakeTool(
            version: nil,
            body: "[ \"$1\" = \"--version\" ] && exec sleep 10\n" + FakeTool.fine)
        let runner = tool.appRunner
        let started = Date()
        #expect(runner.checkTool() == nil)
        let took = Date().timeIntervalSince(started)
        #expect(took >= 1.5 && took < 5, "\(took)")
        // Its calls run as before, so the backstop is the only guard.
        #expect(try runner.run(["signin-check"], timeout: 30).stdout == "Done: signin-check\n")
        #expect(runner.olderTool(at: tool.exe) == nil)
    }

    /// A tool that ignores the stop signal and leaves a process holding its output: the runner
    /// waits 2 seconds for the answer, 2 for the tool to stop and 2 for its output, 6 in all. The
    /// process it leaves holds the output for 7 seconds, so any of those waits made 1 second
    /// longer fails this; the 0.9 seconds of room is for a loaded machine.
    @Test func theWorstCheckEndsWithinSixSeconds() throws {
        let tool = try FakeTool(
            version: nil,
            body: "if [ \"$1\" = \"--version\" ]; then trap '' TERM; sleep 7; exit 0; fi\n"
                + FakeTool.fine)
        let started = Date()
        #expect(tool.appRunner.checkTool() == nil)
        let took = Date().timeIntervalSince(started)
        #expect(took < 6.9, "\(took)")
    }

    /// A slow, failed or unreadable answer forgets nothing the last one said about the same file:
    /// an out-of-date tool stays out of date and a current one stays current. A new file at the
    /// path is judged by its own answer only.
    @Test func aCheckThatJudgesNothingKeepsTheLastAnswerForTheSameFile() throws {
        let verdicts: [(String, ToolVersion)] = [
            (FakeTool.older, ToolVersion(release: "1.3.0", interface: nil)),
            (FakeTool.current, ToolVersion(release: "1.3.0", interface: 5)),
        ]
        for (answer, verdict) in verdicts {
            let tool = try FakeTool(version: nil)
            try tool.install(version: nil, body: tool.flagged(answer))
            // The app's limit, which cuts off the hanging answer this test counts as slow.
            let runner = tool.appRunner
            #expect(runner.checkTool() == verdict)
            let flags = verdict.isCurrent ? ["fail", "garbage"] : ["hang", "fail", "garbage"]
            for flag in flags {
                try tool.set(flag, true)
                #expect(runner.checkTool() == verdict, "\(flag)")
                #expect(runner.version(at: tool.exe) == verdict, "\(flag)")
                #expect((runner.olderTool(at: tool.exe) == nil) == verdict.isCurrent, "\(flag)")
                if !verdict.isCurrent {
                    // The calls the tool lacks stay unasked.
                    #expect(throws: ToolMismatch(tool: verdict)) {
                        _ = try runner.run(["signin-check"], timeout: 30)
                    }
                }
                try tool.set(flag, false)
            }
            // Another file at the path that answers nothing is not judged.
            try tool.set("fail", true)
            try tool.install(version: nil, body: tool.flagged(answer))
            #expect(runner.checkTool() == nil)
            #expect(runner.version(at: tool.exe) == nil && runner.olderTool(at: tool.exe) == nil)
            #expect(try runner.run(["signin-check"], timeout: 30).stdout == "Done: signin-check\n")
        }
    }

    /// A tool copied over the old file keeps its inode, so the kept answer also follows the
    /// file's size and modification time: a new file whose answer judges nothing is not judged by
    /// the old one's, whichever of the two changed.
    @Test func aToolRewrittenInPlaceIsNotJudgedByTheOldFilesAnswer() throws {
        // Two bodies of the same length: one names an out-of-date release, one fails.
        let answers = "echo 1.3.0; exit 0"
        let fails = "echo x.y.z; exit 1"
        #expect(answers.count == fails.count)
        func body(_ version: String) -> String {
            "[ \"$1\" = \"--version\" ] && { \(version); }\n" + FakeTool.fine
        }
        for change in ["size", "time"] {
            let tool = try FakeTool(version: nil, body: body(answers))
            let runner = tool.runner
            let older = ToolVersion(release: "1.3.0", interface: nil)
            #expect(runner.checkTool() == older, "\(change)")
            let before = try Self.fileStat(tool.exe.path)
            if change == "size" {
                try tool.overwrite(version: nil, body: body("exit 1"))
                // Back to the old time to the nanosecond, so only the size tells.
                var times = [before.st_atimespec, before.st_mtimespec]
                #expect(utimensat(AT_FDCWD, tool.exe.path, &times, 0) == 0)
            } else {
                try tool.overwrite(version: nil, body: body(fails))
                var times = [before.st_atimespec, before.st_mtimespec]
                times[1].tv_sec += 5
                #expect(utimensat(AT_FDCWD, tool.exe.path, &times, 0) == 0)
            }
            let after = try Self.fileStat(tool.exe.path)
            #expect(after.st_ino == before.st_ino && after.st_dev == before.st_dev, "\(change)")
            #expect((after.st_size != before.st_size) == (change == "size"), "\(change)")
            let moved =
                after.st_mtimespec.tv_sec != before.st_mtimespec.tv_sec
                || after.st_mtimespec.tv_nsec != before.st_mtimespec.tv_nsec
            #expect(moved == (change == "time"), "\(change)")
            // The new file's answer judges nothing, and the old one's no longer stands.
            #expect(runner.checkTool() == nil, "\(change)")
            #expect(runner.version(at: tool.exe) == nil, "\(change)")
            #expect(runner.olderTool(at: tool.exe) == nil, "\(change)")
            #expect(
                try runner.run(["signin-check"], timeout: 30).stdout == "Done: signin-check\n",
                "\(change)")
        }
    }

    static func fileStat(_ path: String) throws -> stat {
        var info = stat()
        try #require(stat(path, &info) == 0)
        return info
    }

    @Test func theCheckFollowsTheFileAtThePath() throws {
        let tool = try FakeTool(version: FakeTool.older)
        let runner = tool.runner
        #expect(runner.checkTool() == ToolVersion(release: "1.3.0", interface: nil))
        #expect(runner.olderTool(at: tool.exe) == ToolMismatch(tool: runner.version(at: tool.exe)))
        // The answer belongs to the path it came from.
        let elsewhere = tool.home.appendingPathComponent("other/agent-balancer")
        #expect(runner.version(at: elsewhere) == nil && runner.olderTool(at: elsewhere) == nil)
        // An upgrade puts a new file at the path; the next call asks again and runs.
        try tool.install(version: FakeTool.current, body: FakeTool.fine)
        #expect(try runner.run(["signin-check"], timeout: 30).status == 0)
        #expect(runner.version(at: tool.exe) == ToolVersion(release: "1.3.0", interface: 5))
        #expect(runner.olderTool(at: tool.exe) == nil)
        // A copy of the runner reads the same answer.
        let copy = runner
        #expect(copy.version(at: tool.exe) == ToolVersion(release: "1.3.0", interface: 5))
        // And a downgrade is seen before the next command, which is then not run.
        try tool.install(version: FakeTool.older, body: FakeTool.fine)
        #expect(throws: ToolMismatch.self) { _ = try runner.run(["signin-noted", "lab"]) }
        #expect(tool.calls().last == "--version")
    }

    static func versionStarts(_ tool: FakeTool) -> Int {
        tool.calls().filter { $0 == "--version" }.count
    }

    /// Ten commands against one unchanged tool start `--version` once, and so do the checks
    /// between them.
    @Test func tenCommandsAgainstOneUnchangedToolStartItsVersionOnce() throws {
        let tool = try FakeTool(version: FakeTool.current)
        let runner = tool.runner
        for _ in 0..<10 { #expect(try runner.run(["signin-check"], timeout: 30).status == 0) }
        #expect(runner.checkTool() == ToolVersion(release: "1.3.0", interface: 5))
        #expect(Self.versionStarts(tool) == 1)
        #expect(tool.calls().filter { $0 == "signin-check" }.count == 10)
        // A copy of the runner shares the answer, and an out-of-date tool is kept as well.
        let copy = runner
        #expect(copy.checkTool() == runner.version(at: tool.exe))
        #expect(Self.versionStarts(tool) == 1)
        let old = try FakeTool(version: FakeTool.older)
        let oldRunner = old.runner
        for _ in 0..<3 {
            #expect(throws: ToolMismatch.self) { _ = try oldRunner.run(["signin-check"]) }
        }
        #expect(Self.versionStarts(old) == 1)
    }

    /// A tool file that is replaced is asked again at once, on the next command or the next
    /// check: a new file at the path, a copy over the old one and a link that now points
    /// elsewhere.
    @Test func aReplacedToolIsAskedAgainOnTheNextCommandOrCheck() throws {
        let tool = try FakeTool(version: FakeTool.current)
        let runner = tool.runner
        let current = ToolVersion(release: "1.3.0", interface: 5)
        let older = ToolVersion(release: "1.3.0", interface: nil)
        #expect(try runner.run(["signin-check"], timeout: 30).status == 0)
        #expect(Self.versionStarts(tool) == 1)
        try tool.install(version: FakeTool.older, body: FakeTool.fine)
        #expect(runner.checkTool() == older)
        #expect(Self.versionStarts(tool) == 2)
        try tool.install(version: FakeTool.current, body: FakeTool.fine)
        #expect(try runner.run(["signin-check"], timeout: 30).status == 0)
        #expect(runner.version(at: tool.exe) == current)
        #expect(Self.versionStarts(tool) == 3)
        // A copy over the file keeps its inode and changes its size and time.
        try tool.overwrite(version: FakeTool.older, body: FakeTool.fine + "\n# longer")
        #expect(runner.checkTool() == older)
        #expect(Self.versionStarts(tool) == 4)
        // A link that moves to another file, as an upgrade of a package does.
        let other = try FakeTool(version: FakeTool.current)
        let link = tool.home.appendingPathComponent("bin/link-to-tool")
        try FileManager.default.createDirectory(
            at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tool.exe)
        let linked = CLIRunner(
            context: tool.context, candidates: [link], versionWait: MainActorWait.ceiling)
        #expect(linked.checkTool() == older)
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other.exe)
        #expect(linked.checkTool() == current)
        #expect(Self.versionStarts(other) == 1)
    }

    /// An answer that judged nothing, failed or without a release, is not kept as the current
    /// answer: the next command asks again until one judges, and then it stops asking.
    @Test func anAnswerThatJudgedNothingIsAskedAgainUntilOneJudges() throws {
        let tool = try FakeTool(version: nil)
        try tool.install(version: nil, body: tool.flagged(FakeTool.current))
        let runner = tool.runner
        try tool.set("fail", true)
        for _ in 0..<3 { #expect(try runner.run(["signin-check"], timeout: 30).status == 0) }
        #expect(Self.versionStarts(tool) == 3)
        #expect(runner.version(at: tool.exe) == nil)
        try tool.set("fail", false)
        try tool.set("garbage", true)
        #expect(try runner.run(["signin-check"], timeout: 30).status == 0)
        #expect(Self.versionStarts(tool) == 4)
        try tool.set("garbage", false)
        for _ in 0..<3 { #expect(try runner.run(["signin-check"], timeout: 30).status == 0) }
        #expect(Self.versionStarts(tool) == 5)
        #expect(runner.version(at: tool.exe) == ToolVersion(release: "1.3.0", interface: 5))
    }
}
