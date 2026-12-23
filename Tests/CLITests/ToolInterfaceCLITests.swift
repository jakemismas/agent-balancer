import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// This build's tool against the app's check: its version answer, every call the app makes
/// answered without its usage text, and the out-of-date tool's notice in the menu.
@Suite struct ToolInterfaceCLITests {
    @Test func versionPrintsTheReleaseThenTheInterface() throws {
        let cli = try CLIHome(installFake: false)
        defer { cli.cleanup() }
        let out = try cli.run(["--version"])
        #expect(out.status == 0)
        #expect(String(decoding: out.stdout, as: UTF8.self) == "\(Version.current)\ninterface 5\n")
        #expect(out.stderr.isEmpty)
        let runner = CLIRunner(
            context: ToolContext(home: cli.home, ambient: [:]), candidates: [cli.exe],
            versionWait: MainActorWait.ceiling)
        #expect(
            runner.checkTool()
                == ToolVersion(release: Version.current, interface: ToolInterface.current))
        #expect(runner.olderTool(at: cli.exe) == nil)
    }

    /// A token typed where a label or a value belongs is never printed back by the parser's own
    /// messages, and the exit stays 64. The failure texts name the form by its number only.
    @Test func aTokenInTheWrongPlaceIsNeverEchoedByAParserMessage() throws {
        let cli = try CLIHome(installFake: false)
        defer { cli.cleanup() }
        let body = String(repeating: "q", count: 80)
        let token = "sk-" + "ant-" + "oat01-" + body
        let forms: [[String]] = [
            ["pick", "--json", token], ["status", "--json", token], ["status", "--" + token],
            ["trust", "ensure", "main", token], ["mcp", token],
            ["events", "--json", "--after", token],
        ]
        for (number, args) in forms.enumerated() {
            let out = try cli.run(args)
            let shown = String(decoding: out.stdout + out.stderr, as: UTF8.self)
            #expect(out.status == 64, "form \(number)")
            #expect(!shown.contains(body), "form \(number)")
            #expect(!shown.contains("oat01"), "form \(number)")
            #expect(shown.hasPrefix("Error: "), "form \(number)")
            #expect(shown.contains("Usage: agent-balancer"), "form \(number)")
            #expect(out.status == 64 && out.stdout.isEmpty, "form \(number)")
        }
        // The usage line is still the command's own.
        let stray = try cli.run(["pick", "zzz"])
        #expect(
            String(decoding: stray.stderr, as: UTF8.self).contains("Usage: agent-balancer pick"))
    }

    /// Every call shape the app runs, against this build in a home with one account: each gets an
    /// answer of its own (done or refused), never the usage text that marks a call it does not know.
    @Test func everyCallTheAppMakesIsAnsweredByThisToolWithoutItsUsageText() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        try Self.saveOneAccount(context)
        let day = ManageFormat.isoDay(Date().addingTimeInterval(30 * 86_400))
        // A `login` account, so both sign-ins refuse before they start `claude`.
        let commands: [ManageCommand] = [
            .add(label: "spare", email: nil, kind: Kind.token, end: .never),
            .removeAccount(label: "spare"),
            .add(label: "spare", email: "spare@example.com", kind: Kind.folder, end: .soon),
            .removeAccount(label: "spare"),
            .add(label: "spare", email: nil, kind: Kind.token, end: .on(day)),
            .setEnds(label: "lab", date: nil), .setEnds(label: "lab", date: day),
            .setEndingSoon(label: "lab", on: true), .setEndingSoon(label: "lab", on: false),
            .login(label: "lab"), .loginBrowser(label: "lab"),
            .setMain(label: "lab"), .setShowFable(true),
            .setShowFable(false), .shareSessions(label: "lab", on: true),
            .shareSessions(label: "lab", on: false), .checkSettings,
            .shareSettings(label: "lab", digest: nil),
            .shareSettings(label: "lab", digest: String(repeating: "ab", count: 32)),
            .acceptHooks(digest: nil),
            .acceptHooks(digest: String(repeating: "ab", count: 32)),
            .acceptPlan(label: "lab", plan: "max_5x"),
        ]
        // Every command of the window is asked here.
        let window = try String(
            contentsOf: Support.root.appendingPathComponent(
                "Sources/Core/ViewModels/ManageCommand.swift"), encoding: .utf8)
        let shapes = Set(
            try #require(AppSurfaceTests.block(after: "public enum ManageCommand", in: window))
                .matches(of: /case (\w+)[(\n]/).map { String($0.output.1) })
        #expect(shapes == Set(commands.map { String("\($0)".prefix { $0 != "(" }) }))
        let menu: [[String]] = [
            ["status", "--cached"], ["refresh"], ["signin-check"],
            ["signin-noted", "lab", "--ends-at", "2027-01-01T00:00:00Z"],
        ]
        let runner = CLIRunner(
            context: context, candidates: [cli.exe], versionWait: MainActorWait.ceiling)
        var failed: [String] = []
        for call in commands.compactMap({ $0.arguments() }) + menu {
            do {
                let out = try runner.run(call, timeout: 120)
                #expect(!out.timedOut, "\(call)")
                #expect(!CLIRunner.isUsageAnswer(out), "\(call)")
                if out.status != 0 { failed.append(call.joined(separator: " ")) }
            } catch let error as ToolMismatch {
                Issue.record("\(call): \(error.text)")
            } catch let error as ToolRejection {
                Issue.record("\(call): \(error.text)")
            }
        }
        // Only the two sign-ins refuse, since `lab` signs in with `claude` itself, sharing, which no
        // person and no app asks for here, the forms of `link` that only a person or the app with
        // a list can apply (`lab` is no folder account, and no list was shown), the plan, which `lab`
        // has no record of, and `refresh`,
        // whose probe the fake `claude` here is given no reading for.
        let digest = String(repeating: "ab", count: 32)
        #expect(
            failed == [
                "login lab", "login lab --browser", "share-sessions lab on",
                "share-sessions lab off", "link --accept-source-change",
                "link lab --repair --dry-run", "link lab --repair --plan-digest \(digest)",
                "link --accept-source-change --all --plan-digest \(digest)",
                "config set lab plan max_5x", "refresh",
            ])
        #expect(
            runner.version(at: cli.exe)
                == ToolVersion(release: Version.current, interface: ToolInterface.current))
        // The settings the calls changed are this build's own.
        let shown = try cli.run(["config", "show"])
        #expect(String(decoding: shown.stdout, as: UTF8.self).contains("menu.showFable: false"))
    }

    static func saveOneAccount(_ context: ToolContext) throws {
        var config = Config(
            accounts: [
                Account(label: "lab", kind: Kind.login, role: Role.pool, email: "lab@example.com")
            ])
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
    }

    /// The forms the usage rule reads are the ones this build prints: its parser's usage line for
    /// a verb or option it does not know, and its own `Error: Usage:` line, while its other
    /// refusals are its own errors.
    @Test func theUsageRuleReadsThisBuildsOwnUsageAnswersAndNothingElse() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        try Self.saveOneAccount(ToolContext(home: cli.home, ambient: [:]))
        let calls: [([String], Bool)] = [
            (["signin-nope"], true), (["signin-noted", "lab", "--nope", "x"], true),
            (["status", "--nope"], true), (["config", "set", "lab"], true),
            (["config", "set", "lab", "nope", "x"], false),
            (["config", "set", "nobody", "ends", "none"], false), (["login", "lab"], false),
            (["remove", "nobody"], false),
        ]
        for (call, usage) in calls {
            let out = try cli.run(call)
            let answer = RunOutput(
                status: out.status, stdout: String(decoding: out.stdout, as: UTF8.self),
                stderr: String(decoding: out.stderr, as: UTF8.self), timedOut: false,
                truncated: false)
            #expect(answer.status != 0, "\(call)")
            #expect(CLIRunner.isUsageAnswer(answer) == usage, "\(call): \(answer.stderr)")
        }
    }

    /// The docs say what the tool prints, which calls need interface 2, the limit of a check, and
    /// the notice word for word.
    @Test func theDocsStateTheVersionLinesTheLimitAndTheNotice() throws {
        let contract = try ContractAndArchitectureTextTests.prose("docs/CONTRACT.md")
        #expect(
            contract.contains(
                "prints two lines: the release, such as `1.6.0`, then `interface \(ToolInterface.current)`."
            ))
        #expect(
            contract.contains(
                "Interface 2 adds `signin-check`, `signin-noted` and `config set menu.showFable`."))
        #expect(contract.contains("before each command it runs"))
        let older = ToolMismatch(tool: ToolVersion(release: "1.4.0", interface: 3))
        // The examples name shipped releases, so only their wording is held to the code's.
        let detail = try #require(older.detail)
            .replacingOccurrences(
                of: "app \(Version.current) (interface \(ToolInterface.current))",
                with: "app 1.5.0 (interface 4)")
        #expect(contract.contains("\"\(older.lead)\", then `\(older.command)` with a Copy button"))
        #expect(contract.contains("such as \"\(detail)\""))
        #expect(contract.contains("the app shows \"\(older.text)\" instead of that text"))
        #expect(contract.contains("within \(Int(CLIRunner.versionTimeout)) seconds"))
        for doc in ["docs/CONTRACT.md", "docs/ARCHITECTURE.md", "docs/GUIDE.md"] {
            let text = try ContractAndArchitectureTextTests.prose(doc)
            for gone in [
                "is older than this app", "does not match this app", "Update it: brew",
                "the menu and Manage accounts say so",
            ] {
                #expect(!text.contains(gone), "\(doc): \(gone)")
            }
        }
        let architecture = try ContractAndArchitectureTextTests.prose("docs/ARCHITECTURE.md")
        // Each release that an example pairs with an interface printed that interface.
        let printed = ["1.4.0": "3", "1.5.0": "4", "1.6.0": "5"]
        for (doc, text) in [("docs/CONTRACT.md", contract), ("docs/ARCHITECTURE.md", architecture)]
        {
            let pairs =
                text.matches(of: /(\d+\.\d+\.\d+) \(interface (\d+)\)/).map {
                    (String($0.output.1), String($0.output.2))
                }
                + text.matches(of: /`(\d+\.\d+\.\d+)`, then `interface (\d+)`/).map {
                    (String($0.output.1), String($0.output.2))
                }
            #expect(pairs.count >= 2, "\(doc)")
            for (release, interface) in pairs {
                #expect(
                    printed[release] == interface, "\(doc): \(release) (interface \(interface))")
            }
        }
        #expect(architecture.contains("fails with one line, \"\(older.text)\""))
        #expect(
            architecture.contains("such as \"\(detail)\", left out when the tool named no release"))
        #expect(
            architecture.contains(
                "It waits \(Int(CLIRunner.versionTimeout)) seconds for the answer."))
        #expect(architecture.contains("so one check takes up to 6 seconds"))
        #expect(!architecture.contains("waiting 2 seconds at most"))
        // A current tool's usage answer: the rejection's words, where they show, and the forms.
        let rejected =
            "\"\(ToolRejection.leadText)\", then \"\(ToolRejection.stepText)\" with a Copy button for `\(ToolRejection.doctorCommand)`, then the same small line with both versions"
        let places =
            "in the menu's refresh error, in the Manage accounts bar, and under the Show Fable meter checkbox in App Settings in place of the line under it"
        let forms = "`claude`'s own `Usage: claude` line never counts"
        for (doc, text) in [("docs/CONTRACT.md", contract), ("docs/ARCHITECTURE.md", architecture)]
        {
            #expect(text.contains(rejected), "\(doc)")
            #expect(text.contains(places), "\(doc)")
            #expect(text.contains(forms), "\(doc)")
            #expect(text.contains("such as `interfaces 2`"), "\(doc)")
            for gone in [
                "passed through from `claude`", "its own error shows",
                "unless the last check found the tool at the app's interface or later;",
            ] {
                #expect(!text.contains(gone), "\(doc): \(gone)")
            }
        }
        let guide = try ContractAndArchitectureTextTests.prose("docs/GUIDE.md")
        #expect(
            guide.contains(
                "When the tool is out of date for the app, the menu and App Settings say so"))
        let releasing = try ContractAndArchitectureTextTests.prose("docs/RELEASING.md")
        #expect(
            releasing.contains(
                "`agent-balancer --version` prints `<version>` without the `-rcN`, then `interface` and its number on a second line"
            ))
        let template = try String(
            contentsOf: Support.root.appendingPathComponent(".github/ISSUE_TEMPLATE/bug.yml"),
            encoding: .utf8)
        let field = try #require(template.range(of: "    id: version\n"))
        #expect(template[..<field.lowerBound].hasSuffix("  - type: textarea\n"))
    }

    // MARK: The notice on screen, built and hosted off screen

    // App Settings draws the same notice under its Fable checkbox; AppSettingsTests checks it
    // there, against the menu's, with the helpers below.

    static let older = ToolMismatch(tool: ToolVersion(release: "1.3.0", interface: nil))
    static let mismatches = [
        older, ToolMismatch(tool: ToolVersion(release: "1.3.0-rc2", interface: 1)),
        ToolMismatch(tool: nil),
    ]

    @MainActor static func menuScreen(_ older: ToolMismatch?) -> MenuScreen {
        let text = FiveHourMeterLookTests.status([
            SignInRowLookTests.account(level: nil, warning: false)
        ])
        return MenuBuilder.screen(
            MenuInputs(
                configExists: true, cliFound: true, cliTried: [],
                status: StatusSnapshot.parse(Data(text.utf8)), now: RenderScenes.now,
                backgroundMinutes: 60, olderTool: older))
    }

    @MainActor static func panel(
        _ older: ToolMismatch?, refresh: RefreshState = .idle,
        copy: @escaping (String) -> Void = { _ in }
    )
        -> PanelView
    {
        PanelView(
            screen: menuScreen(older), refreshState: refresh, actions: PanelActions(copy: copy),
            visibleHeight: { _ in 2000 })
    }

    /// The type names in a view's stored tree, in the order the body declares them.
    static func typeNames(_ value: Any) -> [String] {
        var names: [String] = []
        func walk(_ value: Any, _ depth: Int) {
            guard depth < 200 else { return }
            names.append(String(describing: type(of: value)))
            for child in ViewTree.children(value) { walk(child.value, depth + 1) }
        }
        walk(value, 0)
        return names
    }

    /// The notice comes before everything else under the title: above the rows of the accounts
    /// screen, and above a card or the first-run checklist when one shows in their place.
    @MainActor @Test func theMenuShowsTheNoticeFirstAboveTheRowsOrACard() {
        let names = Self.typeNames(Self.panel(Self.older).body)
        let notice = names.firstIndex { $0.hasPrefix("ToolNotice") }
        // The rows are a ForEach whose views are built later, so its own node marks them.
        let rows = names.firstIndex { $0.hasPrefix("ForEach<") && $0.contains("RowView") }
        #expect(
            notice != nil && rows != nil,
            "\(String(describing: notice)) \(String(describing: rows))")
        if let notice, let rows { #expect(notice < rows, "\(notice) \(rows)") }
        for (config, status) in [(true, StatusLoad.missing), (true, .unreadable("x"))] {
            let screen = MenuBuilder.screen(
                MenuInputs(
                    configExists: config, cliFound: true, cliTried: [], status: status,
                    now: RenderScenes.now, backgroundMinutes: 60, olderTool: Self.older))
            guard case .card = screen else {
                Issue.record("expected a card: \(status)")
                continue
            }
            let panel = PanelView(
                screen: screen, refreshState: .idle,
                actions: PanelActions(), visibleHeight: { _ in 2000 })
            #expect(ViewTree.all(ManageContent.ToolNotice.self, in: panel.body).count == 1)
            let names = Self.typeNames(panel.body)
            let shown = names.firstIndex { $0.hasPrefix("ToolNotice") }
            let card = names.firstIndex { $0.hasPrefix("CardView") }
            #expect(shown != nil && card != nil, "\(status)")
            if let shown, let card { #expect(shown < card, "\(status)") }
        }
        // Before setup the checklist stands where the set-up card was, under the notice.
        let first = MenuBuilder.screen(
            MenuInputs(
                configExists: false, cliFound: true, cliTried: [], status: .missing,
                now: RenderScenes.now, backgroundMinutes: 60, olderTool: Self.older))
        guard case .setup = first else {
            Issue.record("expected the checklist: \(first)")
            return
        }
        let panel = PanelView(
            screen: first, refreshState: .idle, actions: PanelActions(),
            visibleHeight: { _ in 2000 })
        #expect(ViewTree.all(ManageContent.ToolNotice.self, in: panel.body).count == 1)
        let order = Self.typeNames(panel.body)
        let notice2 = order.firstIndex { $0.hasPrefix("ToolNotice") }
        let list = order.firstIndex { $0.hasPrefix("SetupChecklistView") }
        #expect(notice2 != nil && list != nil)
        if let notice2, let list { #expect(notice2 < list) }
    }

    @MainActor @Test func theMenuShowsTheNoticeOnceAboveTheAccounts() throws {
        func height(_ older: ToolMismatch?) -> CGFloat {
            let host = NSHostingView(
                rootView: AnyView(Self.panel(older).environment(\.flatMaterials, true)))
            host.frame = NSRect(x: 0, y: 0, width: MenuMetrics.width, height: 2000)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }
        let none = height(nil)
        let shown = height(Self.older)
        // A separator, two lines of words, the command with its Copy button and the versions.
        #expect(shown - none > 50, "\(none) \(shown)")
    }

    /// Checks one drawn notice: the triangle, the words, the command and the versions in that
    /// order, and one Copy button that says what it does and copies the command alone.
    @MainActor static func expectNotice(
        _ notice: ManageContent.ToolNotice, of mismatch: ToolMismatch, copied: () -> [String],
        _ place: String
    ) {
        #expect(notice.model == MenuBuilder.toolNotice(mismatch), "\(place)")
        let body = notice.body
        #expect(ViewTree.all(StatusMark.self, in: body).map(\.kind) == [.warning], "\(place)")
        let words = [
            "The command line tool is out of date. Update it to use every feature:",
            "brew upgrade agent-balancer",
        ]
        #expect(
            ViewTree.texts(in: body) == words + (mismatch.detail.map { [$0] } ?? []), "\(place)")
        if let tool = mismatch.tool {
            #expect(
                ViewTree.texts(in: body).last
                    == "Tool \(tool.release) (interface \(tool.speaks)), app \(Version.current) (interface 5).",
                "\(place)")
        }
        let chips = ViewTree.all(CopyChip.self, in: body)
        #expect(chips.count == 1, "\(place)")
        guard let chip = chips.first else { return }
        #expect(chip.text == "brew upgrade agent-balancer" && chip.what == "command", "\(place)")
        #expect(chip.spoken == "Copy the command that updates the command line tool", "\(place)")
        let before = copied()
        chip.copy(chip.text)
        #expect(copied() == before + ["brew upgrade agent-balancer"], "\(place)")
    }

    /// What the 1.3.0 rc1 tool prints for `config set menu.showFable true`.
    static let rc1Usage =
        "Error: Usage: config set <label> email|ends|ending-soon|label|no-limit <value>, or config set refresh.backgroundMinutes <n>."
    static let usageBody = "echo '\(rc1Usage)' >&2\nexit 1"

    /// A fake tool at a fresh path: `--version` answers `version`, every other call runs `body`.
    struct FakeCLI {
        let home: URL
        let exe: URL

        init(version: String, body: String) throws {
            home = try Support.makeTempDir()
            exe = home.appendingPathComponent("bin/agent-balancer")
            try FileManager.default.createDirectory(
                at: exe.deletingLastPathComponent(), withIntermediateDirectories: true)
            try install(version: version, body: body)
        }

        /// Writes the script anew, so the path holds another file, as an upgrade leaves it.
        func install(version: String, body: String) throws {
            let script =
                "#!/bin/sh\nif [ \"$1\" = \"--version\" ]; then printf '%s\\n' '\(version)'; exit 0; fi\n\(body)\n"
            try script.write(to: exe, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: exe.path)
        }

        var context: ToolContext { ToolContext(home: home, ambient: [:]) }
        /// Its checks wait for the version as long as a test waits, as a busy machine can answer
        /// later than the app's own limit.
        var runner: CLIRunner {
            CLIRunner(context: context, candidates: [exe], versionWait: MainActorWait.ceiling)
        }

        func cleanup() { try? FileManager.default.removeItem(at: home) }
    }

    // MARK: A current tool that did not accept a command

    static let rejection = ToolRejection(tool: ToolVersion(release: "1.4.0", interface: 5))
    static let rejections = [
        rejection, ToolRejection(tool: ToolVersion(release: "1.3.0", interface: 2)),
        ToolRejection(tool: nil),
    ]

    /// Checks one drawn rejection: the three lines in order, with the Copy button on the second,
    /// where it says what it does and copies `agent-balancer doctor` alone; never the tool's text
    /// nor the fix for an out-of-date tool.
    @MainActor static func expectRejection(
        _ lines: ToolRejectionLines, of rejection: ToolRejection, copied: () -> [String],
        _ place: String
    ) {
        #expect(lines.rejection == rejection, "\(place)")
        let body = lines.body
        let step = "Run agent-balancer doctor in Terminal for details."
        let words = ["The command line tool did not accept this command.", step]
        let texts = ViewTree.texts(in: body)
        #expect(texts == words + (rejection.detail.map { [$0] } ?? []), "\(place)")
        if let tool = rejection.tool {
            #expect(
                texts.last
                    == "Tool \(tool.release) (interface \(tool.speaks)), app \(Version.current) (interface 5).",
                "\(place)")
        }
        for text in texts {
            for banned in ["Usage", "brew", "out of date", "Update"] {
                #expect(!text.contains(banned), "\(place): \(text)")
            }
        }
        let chips = ViewTree.all(CopyChip.self, in: body)
        #expect(chips.count == 1, "\(place)")
        // The button shares a row with the step and the versions under it, not the first line.
        let rows = Self.values(prefixed: "HStack<", in: body).filter {
            !ViewTree.all(CopyChip.self, in: $0).isEmpty
        }
        #expect(rows.count == 1, "\(place)")
        #expect(
            rows.allSatisfy {
                ViewTree.texts(in: $0) == [step] + (rejection.detail.map { [$0] } ?? [])
            }, "\(place)")
        guard let chip = chips.first else { return }
        #expect(chip.text == "agent-balancer doctor" && chip.what == "command", "\(place)")
        #expect(chip.spoken == "Copy the command that checks the setup", "\(place)")
        let before = copied()
        chip.copy(chip.text)
        #expect(copied() == before + ["agent-balancer doctor"], "\(place)")
    }

    /// The string each `Text` in a view draws, in order, leaving out a `.help` tooltip's text.
    static func drawnTexts(in value: Any) -> [String] {
        var found: [String] = []
        func walk(_ value: Any, _ depth: Int) {
            guard depth < 200 else { return }
            if Mirror(reflecting: value).displayStyle != .optional, let text = value as? Text {
                found += ViewTree.texts(in: text)
                return
            }
            let tooltip = String(describing: type(of: value)).hasPrefix("HelpView<")
            for child in ViewTree.children(value) where !(tooltip && child.label == "text") {
                walk(child.value, depth + 1)
            }
        }
        walk(value, 0)
        return found
    }

    /// Every value in a view's stored tree whose type name starts with `prefix`.
    static func values(prefixed prefix: String, in value: Any) -> [Any] {
        var found: [Any] = []
        func walk(_ value: Any, _ depth: Int) {
            guard depth < 200 else { return }
            if String(describing: type(of: value)).hasPrefix(prefix) { found.append(value) }
            for child in ViewTree.children(value) { walk(child.value, depth + 1) }
        }
        walk(value, 0)
        return found
    }

    /// The menu draws the rejection under the title in place of the refresh error's text, with its
    /// silent error mark; any other refresh error is drawn as the tool printed it.
    @MainActor @Test func theMenuDrawsARejectionInPlaceOfTheRefreshError() {
        var copied: [String] = []
        for rejection in Self.rejections {
            let place = "menu \(String(describing: rejection.tool))"
            let panel = Self.panel(nil, refresh: .rejected(rejection), copy: { copied.append($0) })
            let drawn = ViewTree.all(ToolRejectionLines.self, in: panel.body)
            #expect(drawn.count == 1, "\(place)")
            if let lines = drawn.first {
                Self.expectRejection(lines, of: rejection, copied: { copied }, place)
            }
            #expect(!ViewTree.texts(in: panel.body).contains(rejection.text), "\(place)")
            #expect(
                ViewTree.all(StatusMark.self, in: panel.body).filter { $0.kind == .error }.count
                    == 1, "\(place)")
        }
        let own = Self.panel(nil, refresh: .failed("Error: Could not save that."))
        #expect(ViewTree.all(ToolRejectionLines.self, in: own.body).isEmpty)
        #expect(ViewTree.texts(in: own.body).contains("Error: Could not save that."))
        #expect(ViewTree.all(ToolRejectionLines.self, in: Self.panel(nil).body).isEmpty)
    }

    /// Where ManageContent draws a rejection and its one-line text, read from its code with the
    /// comments and string text blanked, so it holds on every system: the three lines take the one
    /// line's place in the bar, the window's only place for either, and only the bar's tooltip
    /// keeps the line.
    @MainActor static func expectRejectionPlacesInTheCode() throws {
        let code = NoScreenTests.code(try AppSurfaceTests.source("Manage/ManageContent.swift"))
        let footer = ColorSchemeTests.folded(
            try #require(AppSurfaceTests.block(after: "private var footer: some View", in: code)))
        for drawn in [
            "if let bar, !bar.ok || bar.showsAnswer, bar.rejection == nil, !bar.text.isEmpty { Text(bar.text)",
            "if let bar, !bar.ok, let rejection = bar.rejection { ToolRejectionLines(rejection: rejection, palette: palette, copy: actions.copy) }",
        ] {
            #expect(footer.contains(drawn), "\(drawn)")
        }
        // Nothing else in the bar draws either, and its one tooltip holds the bar's text.
        for call in ["Text(bar.text)", "ToolRejectionLines(", ".help(", ".help(bar?.text ?? )"] {
            #expect(footer.components(separatedBy: call).count == 2, "\(call)")
        }
        // The Fable setting and its lines live in App Settings, so the bar is the only place here.
        for call in ["Text(bar.text)", "ToolRejectionLines("] {
            #expect(code.components(separatedBy: call).count == 2, "\(call)")
        }
        for gone in ["fableRejection", "fableError", "Toggle("] {
            #expect(!code.contains(gone), "\(gone)")
        }
    }

    /// What the window hands its content, read from the code with the comments and string text
    /// blanked, so it holds on every system: the view model's notice, checklist and bar, and the
    /// app's copy, which each rejection's lines give their one Copy button, as the tool notice
    /// gives its own wherever it shows.
    @MainActor static func expectWindowWiringInTheCode() throws {
        let window = ColorSchemeTests.folded(
            NoScreenTests.code(try AppSurfaceTests.source("Manage/ManageWindow.swift")))
        for passed in [
            "notice: model.notice, setup: model.setup, bar: model.bar,", "actions: actions )",
            "var actions: ManageActions { ManageActions( copy: copy,",
        ] {
            #expect(window.contains(passed), "\(passed)")
        }
        let code = NoScreenTests.code(try AppSurfaceTests.source("Manage/ManageContent.swift"))
        let notice = try #require(AppSurfaceTests.block(after: "struct ToolNotice: View", in: code))
        let lines = NoScreenTests.code(try AppSurfaceTests.source("ToolRejectionLines.swift"))
        for (body, chip) in [
            (notice, "CopyChip(text: command, what: , copy: copy, outlined: true)"),
            (lines, "CopyChip(text: rejection.command, what: , copy: copy, outlined: true)"),
        ] {
            let folded = ColorSchemeTests.folded(body)
            #expect(folded.components(separatedBy: "CopyChip(").count == 2, "\(chip)")
            #expect(folded.contains(chip), "\(chip)")
        }
    }

    /// The Manage accounts content for one account, with this bar under it.
    @MainActor static func manageContent(
        bar: ManageBar? = nil, copy: @escaping (String) -> Void = { _ in }
    ) throws -> ManageContent {
        let text = FiveHourMeterLookTests.status([
            SignInRowLookTests.account(level: nil, warning: false)
        ])
        guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(text.utf8)) else {
            throw PNGPixels.Unreadable(description: "status did not parse")
        }
        return ManageContent(
            rows: snapshot.accounts.map { ManageBuilder.listRow($0, now: RenderScenes.now) },
            selection: "lab",
            panel: ManageBuilder.panel(
                snapshot.accounts[0], settings: ManageSettings(), now: RenderScenes.now,
                checked: nil),
            notice: nil, bar: bar, offReason: nil, canAdd: true, removeEnabled: false,
            endsDate: .constant("2026-11-16"), actions: ManageActions(copy: copy))
    }

    /// The Manage accounts bar draws the same three lines, with their Copy button, in place of the
    /// one-line text; VoiceOver hears them once. The Fable setting draws them in App Settings.
    /// ManageContent's code proves the place on every system. The built window is read too on
    /// macOS 27 and later; an earlier system's SwiftUI may keep a tooltip where the tree readers
    /// cannot follow.
    @MainActor @Test func theWindowDrawsARejectionInTheBar() throws {
        try Self.expectRejectionPlacesInTheCode()
        var copied: [String] = []
        let time = ManageFooter.time(RenderScenes.now)
        for rejection in Self.rejections {
            let place = "bar \(String(describing: rejection.tool))"
            let bar = ManageBar(
                command: "agent-balancer config set menu.showFable true", ok: false,
                text: rejection.text, at: RenderScenes.now, rejection: rejection)
            #expect(
                ManageContent.barSpoken(bar)
                    == "Last change at \(time). agent-balancer config set menu.showFable true. Failed."
            )
            guard #available(macOS 27, *) else { continue }
            let content = try Self.manageContent(bar: bar, copy: { copied.append($0) })
            let drawn = ViewTree.all(ToolRejectionLines.self, in: content.body)
            #expect(drawn.count == 1, "\(place)")
            for lines in drawn {
                Self.expectRejection(lines, of: rejection, copied: { copied }, place)
            }
            // The one-line form is never drawn beside them; only the bar's tooltip holds it.
            #expect(!Self.drawnTexts(in: content.body).contains(rejection.text), "\(place)")
            let tips = ViewTree.texts(in: content.body).filter { $0 == rejection.text }
            #expect(tips.count == 1, "\(place)")
        }
        // Any other failure keeps its one line, and its words in the sentence.
        let own = ManageBar(
            command: "agent-balancer config set menu.showFable true", ok: false,
            text: "Error: Could not save that.", at: RenderScenes.now)
        #expect(
            ManageContent.barSpoken(own)
                == "Last change at \(time). agent-balancer config set menu.showFable true. Failed: Error: Could not save that."
        )
        guard #available(macOS 27, *) else { return }
        let content = try Self.manageContent(bar: own)
        #expect(ViewTree.all(ToolRejectionLines.self, in: content.body).isEmpty)
        #expect(Self.drawnTexts(in: content.body).filter { $0 == own.text }.count == 1)
    }

    /// The answer of a change of sharing or a remove that worked is drawn too, whole, since it can
    /// say what stays. Any other command that worked draws its mark and its command alone.
    @MainActor @Test func theBarDrawsTheAnswerOfACommandThatWorkedOnlyWhereItSaysWhatStays()
        throws
    {
        try Self.expectRejectionPlacesInTheCode()
        guard #available(macOS 27, *) else { return }
        for shows in [true, false] {
            let bar = ManageBar(
                command: "agent-balancer remove spare", ok: true,
                text: "Removed 'spare'. The `sessions` link of 'spare' stays in its folder.",
                at: RenderScenes.now, showsAnswer: shows)
            let drawn = Self.drawnTexts(in: try Self.manageContent(bar: bar).body)
            #expect(drawn.contains(bar.text) == shows, "\(shows): \(drawn)")
        }
    }

    /// The real window passes the view model's rejection to the bar, whose Copy button reaches
    /// the app's copy, after a current tool refused the Fable setting; Manage accounts draws no
    /// setting of its own. The code proves the passing and the drawing on every system; the built
    /// window is read on macOS 27 and later.
    @MainActor @Test func theWindowShowsTheViewModelsRejection() async throws {
        try Self.expectWindowWiringInTheCode()
        try Self.expectRejectionPlacesInTheCode()
        let tool = try FakeCLI(version: "1.4.0\ninterface 5", body: Self.usageBody)
        defer { tool.cleanup() }
        let model = ManageViewModel(context: tool.context, runner: tool.runner)
        await model.setShowFable(true)
        #expect(model.fableRejection == Self.rejection && model.bar?.rejection == Self.rejection)
        #expect(!model.fableNeedsNewerTool && model.olderTool == nil)
        guard #available(macOS 27, *) else { return }
        var copied: [String] = []
        let window = ManageWindowView(model: model, copy: { copied.append($0) })
        let content = try #require(ViewTree.all(ManageContent.self, in: window.body).first)
        #expect(content.bar == model.bar)
        let lines = ViewTree.all(ToolRejectionLines.self, in: content.body)
        #expect(lines.count == 1)
        #expect(ViewTree.togglesEnabled(in: content.body).isEmpty)
        for line in lines {
            for chip in ViewTree.all(CopyChip.self, in: line.body) { chip.copy(chip.text) }
        }
        #expect(copied == ["agent-balancer doctor"])
    }

    /// A rejection in the bar stays inside the window's minimum size.
    @MainActor @Test func aRejectionInTheBarStaysInsideTheMinimumSize() throws {
        func height(_ bar: ManageBar?) throws -> CGFloat {
            let content = try Self.manageContent(bar: bar)
                .frame(width: ManageWindowView.minimumSize.width, alignment: .top)
            let host = NSHostingView(rootView: AnyView(content))
            host.frame = NSRect(origin: .zero, size: ManageWindowView.minimumSize)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }
        let none = try height(nil)
        let shown = try height(
            ManageBar(
                command: "agent-balancer config set menu.showFable true", ok: false,
                text: Self.rejection.text, at: RenderScenes.now, rejection: Self.rejection))
        #expect(shown > none, "\(none) \(shown)")
        #expect(shown <= ManageWindowView.minimumSize.height, "\(shown)")
    }

    /// The command the rejection names is one this build answers, not one it meets with usage.
    @Test func theRejectionsCommandIsOneThisToolAnswers() throws {
        let cli = try CLIHome(installFake: false)
        defer { cli.cleanup() }
        let words = ToolRejection.doctorCommand.split(separator: " ").map(String.init)
        #expect(words.first == "agent-balancer")
        let out = try cli.run(Array(words.dropFirst()))
        let answer = RunOutput(
            status: out.status, stdout: String(decoding: out.stdout, as: UTF8.self),
            stderr: String(decoding: out.stderr, as: UTF8.self), timedOut: false,
            truncated: false)
        #expect(out.status == 0, "\(answer.stderr)")
        #expect(!CLIRunner.isUsageAnswer(answer))
        #expect(answer.stdout.contains("Setup has not run."))
    }

    @Test func theCopyButtonSaysWhatTheUpdateCommandDoes() {
        #expect(
            CopyLabel.command(ToolInterface.updateCommand)
                == "Copy the command that updates the command line tool")
        #expect(CopyLabel.command("brew upgrade other") == "Copy the command brew upgrade other")
        #expect(
            CopyLabel.command(ToolRejection.doctorCommand)
                == "Copy the command that checks the setup")
        #expect(
            CopyLabel.command("agent-balancer doctor --x")
                == "Copy the command agent-balancer doctor --x")
    }
}

/// Walks a view's stored tree as SwiftUI builds it, without drawing it, so a test can read the
/// controls a body holds. It does not step into the body of a view it finds.
enum ViewTree {
    static func children(_ value: Any) -> [Mirror.Child] {
        let mirror = Mirror(reflecting: value)
        // Boxes of state and bindings can point back at their owners.
        return mirror.displayStyle == .class ? [] : Array(mirror.children)
    }

    /// Every value of type `T` in `value`, in the order the body declares them.
    static func all<T>(_ type: T.Type, in value: Any) -> [T] {
        var found: [T] = []
        func walk(_ value: Any, _ depth: Int) {
            guard depth < 200 else { return }
            if Mirror(reflecting: value).displayStyle != .optional, let match = value as? T {
                found.append(match)
            }
            for child in children(value) { walk(child.value, depth + 1) }
        }
        walk(value, 0)
        return found
    }

    /// The string each `Text` in `value` shows, in order.
    static func texts(in value: Any) -> [String] {
        all(Text.self, in: value).compactMap { text in
            guard let storage = children(text).first(where: { $0.label == "storage" })?.value
            else { return nil }
            return all(String.self, in: storage).first
        }
    }

    /// Whether each toggle in `value` is enabled once the `.disabled` modifiers around it apply.
    static func togglesEnabled(in value: Any) -> [Bool] {
        var found: [Bool] = []
        func walk(_ value: Any, enabled: Bool, _ depth: Int) {
            guard depth < 200 else { return }
            let name = String(describing: type(of: value))
            if name.hasPrefix("Toggle<") {
                found.append(enabled)
                return
            }
            let parts = children(value)
            if name.hasPrefix("ModifiedContent<"),
                let content = parts.first(where: { $0.label == "content" })?.value,
                let modifier = parts.first(where: { $0.label == "modifier" })?.value
            {
                var next = enabled
                isEnabledTransform(modifier)?(&next)
                walk(content, enabled: next, depth + 1)
                walk(modifier, enabled: enabled, depth + 1)
                return
            }
            for part in parts { walk(part.value, enabled: enabled, depth + 1) }
        }
        walk(value, enabled: true, 0)
        return found
    }

    /// The change a `.disabled` modifier makes to `isEnabled`, or nil for any other modifier.
    static func isEnabledTransform(_ modifier: Any) -> ((inout Bool) -> Void)? {
        let parts = children(modifier)
        guard
            let path = parts.first(where: { $0.label == "keyPath" })?.value
                as? WritableKeyPath<EnvironmentValues, Bool>,
            path == \EnvironmentValues.isEnabled,
            let transform = parts.first(where: { $0.label == "transform" })?.value
                as? (inout Bool) -> Void
        else { return nil }
        return transform
    }
}
