import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// This build's tool against the app's check: its version answer, every call the app makes
/// answered without its usage text, and the out-of-date tool's notice in the menu and the window.
@Suite struct ToolInterfaceCLITests {
    @Test func versionPrintsTheReleaseThenTheInterface() throws {
        let cli = try CLIHome(installFake: false)
        defer { cli.cleanup() }
        let out = try cli.run(["--version"])
        #expect(out.status == 0)
        #expect(String(decoding: out.stdout, as: UTF8.self) == "\(Version.current)\ninterface 2\n")
        #expect(out.stderr.isEmpty)
        let runner = CLIRunner(
            context: ToolContext(home: cli.home, ambient: [:]), candidates: [cli.exe],
            versionWait: MainActorWait.ceiling)
        #expect(
            runner.checkTool()
                == ToolVersion(release: Version.current, interface: ToolInterface.current))
        #expect(runner.olderTool(at: cli.exe) == nil)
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
            .login(label: "lab"), .loginBrowser(label: "lab"), .setShowFable(true),
            .setShowFable(false),
        ]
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
        // Only the two sign-ins refuse, since `lab` signs in with `claude` itself, and `refresh`,
        // whose probe the fake `claude` here is given no reading for.
        #expect(failed == ["login lab", "login lab --browser", "refresh"])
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
                "prints two lines: the release, such as `1.3.0`, then `interface \(ToolInterface.current)`."
            ))
        #expect(
            contract.contains(
                "Interface 2 adds `signin-check`, `signin-noted` and `config set menu.showFable`."))
        #expect(contract.contains("before each command it runs"))
        let older = ToolMismatch(tool: ToolVersion(release: "1.3.0", interface: nil))
        // The examples name 1.3.0 for the app, so only their wording is held to the code's.
        let detail = try #require(older.detail)
            .replacingOccurrences(of: "app \(Version.current) (", with: "app 1.3.0 (")
        #expect(contract.contains("\"\(older.lead)\", then `\(older.command)` with a Copy button"))
        #expect(contract.contains("such as \"\(detail)\""))
        #expect(contract.contains("the app shows \"\(older.text)\" instead of that text"))
        #expect(contract.contains("within \(Int(CLIRunner.versionTimeout)) seconds"))
        for doc in ["docs/CONTRACT.md", "docs/ARCHITECTURE.md", "docs/GUIDE.md"] {
            let text = try ContractAndArchitectureTextTests.prose(doc)
            for gone in ["is older than this app", "does not match this app", "Update it: brew"] {
                #expect(!text.contains(gone), "\(doc): \(gone)")
            }
        }
        let architecture = try ContractAndArchitectureTextTests.prose("docs/ARCHITECTURE.md")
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
            "in the menu's refresh error, in the Manage accounts bar, and beside the Fable meter setting in place of the line under it"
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
                "When the tool is out of date for the app, the menu and Manage accounts say so"))
        let releasing = try ContractAndArchitectureTextTests.prose("docs/RELEASING.md")
        #expect(releasing.contains("The tool prints `1.3.0`, then `interface 2` on a second line"))
        let template = try String(
            contentsOf: Support.root.appendingPathComponent(".github/ISSUE_TEMPLATE/bug.yml"),
            encoding: .utf8)
        let field = try #require(template.range(of: "    id: version\n"))
        #expect(template[..<field.lowerBound].hasSuffix("  - type: textarea\n"))
    }

    // MARK: The notice on screen, built and hosted off screen

    static let older = ToolMismatch(tool: ToolVersion(release: "1.3.0", interface: nil))
    static let mismatches = [
        older, ToolMismatch(tool: ToolVersion(release: "1.3.0-rc2", interface: 1)),
        ToolMismatch(tool: nil),
    ]

    @MainActor static func manageContent(
        olderTool: ToolMismatch?, bar: ManageBar? = nil, canAdd: Bool = true,
        fableBlocked: Bool? = nil, fableError: String? = nil,
        fableRejection: ToolRejection? = nil, copy: @escaping (String) -> Void = { _ in }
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
            notice: nil, bar: bar, offReason: nil, canAdd: canAdd, removeEnabled: false,
            endsDate: .constant("2026-11-16"), actions: ManageActions(copy: copy),
            showFable: false, fableError: fableError, fableRejection: fableRejection,
            olderTool: olderTool, fableBlocked: fableBlocked ?? (olderTool != nil))
    }

    @MainActor static func manageHeight(olderTool: ToolMismatch?, bar: ManageBar?) throws
        -> CGFloat
    {
        let content = try manageContent(olderTool: olderTool, bar: bar)
            .frame(width: ManageWindowView.minimumSize.width, alignment: .top)
        let host = NSHostingView(rootView: AnyView(content))
        host.frame = NSRect(origin: .zero, size: ManageWindowView.minimumSize)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    @MainActor @Test func theWindowShowsTheNoticeAndKeepsItsFooterInsideTheMinimumSize() throws {
        let none = try Self.manageHeight(olderTool: nil, bar: nil)
        let shown = try Self.manageHeight(olderTool: Self.older, bar: nil)
        #expect(shown > none, "\(none) \(shown)")
        // With a failure of three short-word lines in the footer as well.
        let words = String(String(repeating: "abcdefghi ", count: 24).prefix(240))
        let bar = ManageBar(
            command: "agent-balancer config set lab ends none", ok: false, text: words,
            at: RenderScenes.now)
        let both = try Self.manageHeight(olderTool: Self.older, bar: bar)
        #expect(both <= ManageWindowView.minimumSize.height, "\(both)")
    }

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
            screen: menuScreen(older), refreshState: refresh, loginItemOn: false,
            loginItemError: nil, actions: PanelActions(copy: copy), visibleHeight: { _ in 2000 })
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
    /// screen, and above a card when one shows in their place.
    @MainActor @Test func theMenuShowsTheNoticeFirstAboveTheRowsOrACard() {
        let names = Self.typeNames(Self.panel(Self.older).body)
        let notice = names.firstIndex { $0.hasPrefix("ToolNotice") }
        // The rows are a ForEach whose views are built later, so its own node marks them.
        let rows = names.firstIndex { $0.hasPrefix("ForEach<") && $0.contains("RowView") }
        #expect(
            notice != nil && rows != nil,
            "\(String(describing: notice)) \(String(describing: rows))")
        if let notice, let rows { #expect(notice < rows, "\(notice) \(rows)") }
        for (config, status) in [(false, StatusLoad.missing), (true, .unreadable("x"))] {
            let screen = MenuBuilder.screen(
                MenuInputs(
                    configExists: config, cliFound: true, cliTried: [], status: status,
                    now: RenderScenes.now, backgroundMinutes: 60, olderTool: Self.older))
            guard case .card = screen else {
                Issue.record("expected a card: \(status)")
                continue
            }
            let panel = PanelView(
                screen: screen, refreshState: .idle, loginItemOn: false, loginItemError: nil,
                actions: PanelActions(), visibleHeight: { _ in 2000 })
            #expect(ViewTree.all(ManageContent.ToolNotice.self, in: panel.body).count == 1)
            let names = Self.typeNames(panel.body)
            let shown = names.firstIndex { $0.hasPrefix("ToolNotice") }
            let card = names.firstIndex { $0.hasPrefix("CardView") }
            #expect(shown != nil && card != nil, "\(status)")
            if let shown, let card { #expect(shown < card, "\(status)") }
        }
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
                    == "Tool \(tool.release) (interface \(tool.speaks)), app \(Version.current) (interface 2).",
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

    /// The notice is one view in both places: the menu draws it under the title and the window
    /// beside the Fable setting, with the same words, mark and Copy button.
    @MainActor @Test func theMenuAndTheWindowDrawTheSameNotice() throws {
        var copied: [String] = []
        for mismatch in Self.mismatches {
            let place = "\(String(describing: mismatch.tool))"
            let menu = ViewTree.all(
                ManageContent.ToolNotice.self,
                in: Self.panel(mismatch, copy: { copied.append($0) }).body)
            #expect(menu.count == 1, "menu \(place)")
            if let notice = menu.first {
                Self.expectNotice(notice, of: mismatch, copied: { copied }, "menu \(place)")
            }
            let content = try Self.manageContent(olderTool: mismatch, copy: { copied.append($0) })
            let window = ViewTree.all(ManageContent.ToolNotice.self, in: content.body)
            #expect(window.count == 1, "window \(place)")
            if let notice = window.first {
                Self.expectNotice(notice, of: mismatch, copied: { copied }, "window \(place)")
            }
            #expect(menu.first?.model == window.first?.model, "\(place)")
            // The window says the command once, on its own line.
            let said =
                ViewTree.texts(in: content.body) + window.flatMap { ViewTree.texts(in: $0.body) }
            #expect(said.filter { $0.contains("brew upgrade") } == ["brew upgrade agent-balancer"])
        }
        // A current tool: no notice in either place.
        #expect(ViewTree.all(ManageContent.ToolNotice.self, in: Self.panel(nil).body).isEmpty)
        let current = try Self.manageContent(olderTool: nil)
        #expect(ViewTree.all(ManageContent.ToolNotice.self, in: current.body).isEmpty)
    }

    /// A sentence the mismatch left under the setting waits while the notice shows, so the
    /// window still names the command once.
    @MainActor @Test func theWindowSaysTheCommandOnceWhileAMismatchSentenceWaits() throws {
        for mismatch in Self.mismatches {
            let content = try Self.manageContent(olderTool: mismatch, fableError: mismatch.text)
            let notices = ViewTree.all(ManageContent.ToolNotice.self, in: content.body)
            #expect(notices.count == 1)
            let said =
                ViewTree.texts(in: content.body) + notices.flatMap { ViewTree.texts(in: $0.body) }
            #expect(said.filter { $0.contains("brew upgrade") } == ["brew upgrade agent-balancer"])
            #expect(!said.contains(mismatch.text))
        }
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

    /// The window hands every Copy button its own copy, the one the app gave it: the notice's
    /// and a rejection's both reach it. The code proves the wiring on every system; the built
    /// window's buttons are pressed on macOS 27 and later, where the tree readers can reach the
    /// bar's lines inside its tooltip wrapper.
    @MainActor @Test func theWindowsCopyButtonsReachTheAppsCopy() async throws {
        try Self.expectWindowWiringInTheCode()
        try Self.expectRejectionPlacesInTheCode()
        let tool = try FakeCLI(version: "1.3.0", body: Self.usageBody)
        defer { tool.cleanup() }
        let runner = tool.runner
        _ = await Task.detached { runner.checkTool() }.value
        let model = ManageViewModel(context: tool.context, runner: runner)
        #expect(model.olderTool != nil)
        var copied: [String] = []
        if #available(macOS 27, *) {
            let window = ManageWindowView(model: model, copy: { copied.append($0) })
            let content = try #require(ViewTree.all(ManageContent.self, in: window.body).first)
            let notice = try #require(
                ViewTree.all(ManageContent.ToolNotice.self, in: content.body).first)
            let chip = try #require(ViewTree.all(CopyChip.self, in: notice.body).first)
            chip.copy(chip.text)
            #expect(copied == ["brew upgrade agent-balancer"])
        }
        // Now current, and the setting refused: the bar and the setting show the rejection.
        try tool.install(version: "1.3.0\ninterface 2", body: Self.usageBody)
        _ = await Task.detached { runner.checkTool() }.value
        model.reload()
        await model.setShowFable(true)
        #expect(model.olderTool == nil)
        #expect(model.bar?.rejection != nil && model.fableRejection != nil)
        guard #available(macOS 27, *) else { return }
        let after = ManageWindowView(model: model, copy: { copied.append($0) })
        let shown = try #require(ViewTree.all(ManageContent.self, in: after.body).first)
        let lines = ViewTree.all(ToolRejectionLines.self, in: shown.body)
        #expect(lines.count == 2)
        for line in lines {
            for chip in ViewTree.all(CopyChip.self, in: line.body) { chip.copy(chip.text) }
        }
        #expect(
            copied == [
                "brew upgrade agent-balancer", "agent-balancer doctor", "agent-balancer doctor",
            ])
    }

    // MARK: A current tool that did not accept a command

    static let rejection = ToolRejection(tool: ToolVersion(release: "1.4.0", interface: 3))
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
                    == "Tool \(tool.release) (interface \(tool.speaks)), app \(Version.current) (interface 2).",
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
    /// line's place in the bar and beside the setting, and only the bar's tooltip keeps the line.
    @MainActor static func expectRejectionPlacesInTheCode() throws {
        let code = NoScreenTests.code(try AppSurfaceTests.source("Manage/ManageContent.swift"))
        let footer = ColorSchemeTests.folded(
            try #require(AppSurfaceTests.block(after: "private var footer: some View", in: code)))
        for drawn in [
            "if let bar, !bar.ok, bar.rejection == nil, !bar.text.isEmpty { Text(bar.text)",
            "if let bar, !bar.ok, let rejection = bar.rejection { ToolRejectionLines(rejection: rejection, palette: palette, copy: actions.copy) }",
        ] {
            #expect(footer.contains(drawn), "\(drawn)")
        }
        // Nothing else in the bar draws either, and its one tooltip holds the bar's text.
        for call in ["Text(bar.text)", "ToolRejectionLines(", ".help(", ".help(bar?.text ?? )"] {
            #expect(footer.components(separatedBy: call).count == 2, "\(call)")
        }
        let strip = try #require(
            AppSurfaceTests.block(after: "private var settingsStrip: some View", in: code))
        let rejected = try #require(
            AppSurfaceTests.block(after: "else if let fableRejection", in: strip))
        let rest = String(strip[try #require(strip.range(of: rejected)).upperBound...])
        let plain = try #require(AppSurfaceTests.block(after: "else", in: rest))
        #expect(
            ColorSchemeTests.folded(rejected).contains(
                "ToolRejectionLines( rejection: fableRejection, palette: palette, copy: actions.copy)"
            ))
        #expect(ColorSchemeTests.folded(plain).contains("if let fableError { Text(fableError)"))
        for call in ["Text(fableError)", "ToolRejectionLines("] {
            #expect(strip.components(separatedBy: call).count == 2, "\(call)")
        }
    }

    /// What the window hands its content, read from the code with the comments and string text
    /// blanked, so it holds on every system: the view model's bar, rejection and notice, and the
    /// app's copy, which the notice and each rejection's lines give their one Copy button.
    @MainActor static func expectWindowWiringInTheCode() throws {
        let window = ColorSchemeTests.folded(
            NoScreenTests.code(try AppSurfaceTests.source("Manage/ManageWindow.swift")))
        for passed in [
            "notice: model.notice, bar: model.bar,", "actions: actions,",
            "fableError: model.fableError, fableRejection: model.fableRejection,",
            "olderTool: model.olderTool, fableBlocked: model.fableNeedsNewerTool",
            "private var actions: ManageActions { ManageActions( copy: copy,",
        ] {
            #expect(window.contains(passed), "\(passed)")
        }
        let code = NoScreenTests.code(try AppSurfaceTests.source("Manage/ManageContent.swift"))
        let content = ColorSchemeTests.folded(code)
        #expect(content.components(separatedBy: "ToolNotice(").count == 2)
        #expect(
            content.contains(
                "ToolNotice( model: MenuBuilder.toolNotice(olderTool), palette: palette, copy: actions.copy)"
            ))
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

    /// The Manage accounts bar and the Fable setting draw the same three lines, each with its Copy
    /// button, in place of the one-line text; VoiceOver hears them once. ManageContent's code
    /// proves the places on every system. The built window is read too on macOS 27 and later; an
    /// earlier system's SwiftUI may keep a tooltip where the tree readers cannot follow.
    @MainActor @Test func theWindowDrawsARejectionInTheBarAndBesideTheSetting() throws {
        try Self.expectRejectionPlacesInTheCode()
        var copied: [String] = []
        for rejection in Self.rejections {
            let bar = ManageBar(
                command: "agent-balancer config set menu.showFable true", ok: false,
                text: rejection.text, at: RenderScenes.now, rejection: rejection)
            let cases: [(String, ManageBar?, ToolRejection?)] = [
                ("bar", bar, nil), ("setting", nil, rejection), ("both", bar, rejection),
            ]
            for (name, shownBar, fable) in cases {
                let place = "\(name) \(String(describing: rejection.tool))"
                #expect(
                    ManageContent.fableHint(
                        fableError: fable?.text, olderTool: nil, rejection: fable) == "",
                    "\(place)")
                guard #available(macOS 27, *) else { continue }
                let content = try Self.manageContent(
                    olderTool: nil, bar: shownBar, fableError: fable.map { $0.text },
                    fableRejection: fable, copy: { copied.append($0) })
                let drawn = ViewTree.all(ToolRejectionLines.self, in: content.body)
                #expect(drawn.count == (name == "both" ? 2 : 1), "\(place)")
                for lines in drawn {
                    Self.expectRejection(lines, of: rejection, copied: { copied }, place)
                }
                // The one-line form is never drawn beside them; only the bar's tooltip holds it.
                let shown = Self.drawnTexts(in: content.body)
                #expect(!shown.contains(rejection.text), "\(place)")
                let tips = ViewTree.texts(in: content.body).filter { $0 == rejection.text }
                #expect(tips.count == (shownBar == nil ? 0 : 1), "\(place)")
            }
            let time = ManageFooter.time(RenderScenes.now)
            #expect(
                ManageContent.barSpoken(bar)
                    == "Last change at \(time). agent-balancer config set menu.showFable true. Failed."
            )
        }
        // Any other failure keeps its one line in both places, and its words in the sentence.
        let own = ManageBar(
            command: "agent-balancer config set menu.showFable true", ok: false,
            text: "Error: Could not save that.", at: RenderScenes.now)
        let time = ManageFooter.time(RenderScenes.now)
        #expect(
            ManageContent.barSpoken(own)
                == "Last change at \(time). agent-balancer config set menu.showFable true. Failed: Error: Could not save that."
        )
        #expect(
            ManageContent.fableHint(fableError: own.text, olderTool: nil, rejection: nil)
                == "Could not change it. Error: Could not save that.")
        guard #available(macOS 27, *) else { return }
        let content = try Self.manageContent(
            olderTool: nil, bar: own, fableError: own.text, fableRejection: nil)
        #expect(ViewTree.all(ToolRejectionLines.self, in: content.body).isEmpty)
        #expect(Self.drawnTexts(in: content.body).filter { $0 == own.text }.count == 2)
    }

    /// The real window passes the view model's rejection to the bar and to the setting after a
    /// current tool refused the Fable setting. The code proves the passing and the drawing on
    /// every system; the built window is read on macOS 27 and later.
    @MainActor @Test func theWindowShowsTheViewModelsRejection() async throws {
        try Self.expectWindowWiringInTheCode()
        try Self.expectRejectionPlacesInTheCode()
        let tool = try FakeCLI(version: "1.4.0\ninterface 3", body: Self.usageBody)
        defer { tool.cleanup() }
        let model = ManageViewModel(context: tool.context, runner: tool.runner)
        await model.setShowFable(true)
        #expect(model.fableRejection == Self.rejection && model.bar?.rejection == Self.rejection)
        #expect(!model.fableNeedsNewerTool && model.olderTool == nil)
        guard #available(macOS 27, *) else { return }
        let window = ManageWindowView(model: model, copy: { _ in })
        let content = try #require(ViewTree.all(ManageContent.self, in: window.body).first)
        #expect(content.fableRejection == Self.rejection && content.bar == model.bar)
        #expect(content.fableError == model.fableError && content.olderTool == nil)
        #expect(ViewTree.all(ToolRejectionLines.self, in: content.body).count == 2)
        #expect(ViewTree.togglesEnabled(in: content.body) == [true])
    }

    /// A rejection in the bar and beside the setting at once stays inside the window's minimum
    /// size.
    @MainActor @Test func aRejectionInTheBarAndBesideTheSettingStaysInsideTheMinimumSize() throws {
        let none = try Self.manageHeight(olderTool: nil, bar: nil)
        let bar = ManageBar(
            command: "agent-balancer config set menu.showFable true", ok: false,
            text: Self.rejection.text, at: RenderScenes.now, rejection: Self.rejection)
        let content = try Self.manageContent(
            olderTool: nil, bar: bar, fableError: Self.rejection.text,
            fableRejection: Self.rejection
        )
        .frame(width: ManageWindowView.minimumSize.width, alignment: .top)
        let host = NSHostingView(rootView: AnyView(content))
        host.frame = NSRect(origin: .zero, size: ManageWindowView.minimumSize)
        host.layoutSubtreeIfNeeded()
        let both = host.fittingSize.height
        #expect(both > none, "\(none) \(both)")
        #expect(both <= ManageWindowView.minimumSize.height, "\(both)")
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

    /// The checkbox is on only while the window can act and the tool is new enough for it.
    @MainActor @Test func theFableCheckboxIsOffWhileTheToolIsTooOldForIt() throws {
        for canAdd in [true, false] {
            for blocked in [true, false] {
                for older in [nil, Self.older] as [ToolMismatch?] {
                    let content = try Self.manageContent(
                        olderTool: older, canAdd: canAdd, fableBlocked: blocked)
                    #expect(
                        ViewTree.togglesEnabled(in: content.body) == [canAdd && !blocked],
                        "\(canAdd) \(blocked) \(older != nil)")
                }
            }
        }
    }

    /// The window passes the view model's own verdict to the checkbox and the notice.
    @MainActor @Test func theWindowTurnsTheCheckboxOffForAnOutOfDateToolOnly() async throws {
        let cases: [(String, Bool)] = [
            ("1.3.0", true), ("1.3.0\ninterface 1", true), ("1.3.0\ninterface 2", false),
            ("1.4.0\ninterface 3", false),
        ]
        for (version, outOfDate) in cases {
            let home = try Support.makeTempDir()
            defer { try? FileManager.default.removeItem(at: home) }
            let exe = home.appendingPathComponent("bin/agent-balancer")
            try FileManager.default.createDirectory(
                at: exe.deletingLastPathComponent(), withIntermediateDirectories: true)
            try
                "#!/bin/sh\nif [ \"$1\" = \"--version\" ]; then printf '%s\\n' '\(version)'; exit 0; fi\necho \"Done: $1\"\n"
                .write(to: exe, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: exe.path)
            let context = ToolContext(home: home, ambient: [:])
            let runner = CLIRunner(
                context: context, candidates: [exe], versionWait: MainActorWait.ceiling)
            // Off the main actor, as the app checks.
            _ = await Task.detached { runner.checkTool() }.value
            let model = ManageViewModel(context: context, runner: runner)
            #expect(model.fableNeedsNewerTool == outOfDate, "\(version)")
            let window = ManageWindowView(model: model, copy: { _ in })
            let contents = ViewTree.all(ManageContent.self, in: window.body)
            #expect(contents.count == 1, "\(version)")
            guard let content = contents.first else { continue }
            #expect(content.fableBlocked == outOfDate, "\(version)")
            #expect(content.olderTool == model.olderTool, "\(version)")
            #expect((content.olderTool != nil) == outOfDate, "\(version)")
            #expect(ViewTree.togglesEnabled(in: content.body) == [!outOfDate], "\(version)")
            #expect(
                ViewTree.all(ManageContent.ToolNotice.self, in: content.body).map(\.model)
                    == model.olderTool.map { [MenuBuilder.toolNotice($0)] } ?? [], "\(version)")
        }
    }

    /// VoiceOver reads the notice as its own line, so the checkbox adds nothing then; an error of
    /// the last change, whose line is silent, is the hint.
    @Test func theCheckboxHintNeverRepeatsTheNotice() {
        for error in [nil, "Error: Could not save that."] as [String?] {
            for older in [nil, Self.older, ToolMismatch(tool: nil)] as [ToolMismatch?] {
                let hint = ManageContent.fableHint(fableError: error, olderTool: older)
                let expected = older == nil ? error.map { "Could not change it. " + $0 } ?? "" : ""
                #expect(hint == expected, "\(String(describing: error)) \(older != nil)")
                #expect(!hint.contains("out of date") && !hint.contains("brew"))
            }
        }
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
