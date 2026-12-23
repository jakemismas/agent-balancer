import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// App Settings, the small window the gear at the end of Manage accounts' title bar opens: Show
/// Fable meter and Open at login as system checkboxes, each change made at once. The windows are
/// stand-ins or hosted off screen and never ordered in, Open at login runs through a stand-in for
/// the system's service and the Fable setting through a fake agent-balancer, so no test shows a
/// window, registers a login item or runs the real tool.
@MainActor
@Suite(.serialized) struct AppSettingsTests {
    /// An App Settings window stand-in that logs its calls.
    @MainActor final class SettingsWindow: AppSettingsWindowHandle {
        let log: (String) -> Void
        var shown = false
        /// Runs after each front, as the real window becoming key would.
        var fronted: () -> Void = {}

        init(log: @escaping (String) -> Void) { self.log = log }

        var isVisible: Bool { shown }

        func bringToFront() {
            log("settings front")
            shown = true
            fronted()
        }

        func close() {
            log("settings close")
            shown = false
        }
    }

    /// A Manage accounts window stand-in.
    @MainActor final class ManageWindow: ManageWindowHandle {
        var shown = false
        var isVisible: Bool { shown }
        var isMiniaturized: Bool { false }
        func restore() {}
        func bringToFront() { shown = true }
    }

    /// The opener with stand-ins for both windows and for the login item's service.
    @MainActor final class Rig {
        var log: [String] = []
        var manage: ManageWindow?
        var closed: (@MainActor @Sendable () -> Void)?
        var settings: [SettingsWindow] = []
        var contents: [AnyView] = []
        let service: LoginItemTests.Service
        let loginItem: LoginItem
        let model: ManageViewModel
        let opener: ManageOpener
        let home: URL

        init() throws {
            home = FileManager.default.temporaryDirectory
                .appendingPathComponent("ab-settings-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let service = LoginItemTests.Service()
            let item = LoginItem(service: service)
            self.service = service
            loginItem = item
            var rig: Rig?
            model = ManageViewModel(
                context: ToolContext(home: home, ambient: [:]),
                dock: { rig?.log.append("dock(\($0))") })
            opener = ManageOpener(
                model: model, copy: { _ in },
                host: ManageWindowHost(
                    makeWindow: { _, closed in
                        let window = ManageWindow()
                        rig?.manage = window
                        rig?.closed = closed
                        return window
                    },
                    activate: {},
                    makeSettingsWindow: { content in
                        let window = SettingsWindow { rig?.log.append($0) }
                        rig?.settings.append(window)
                        rig?.contents.append(content)
                        rig?.log.append("settings make")
                        return window
                    },
                    loginItem: item))
            rig = self
        }

        deinit { try? FileManager.default.removeItem(at: home) }

        /// The window content the opener made, as the window shows it now.
        func shown() throws -> AppSettingsView {
            let content = try #require(contents.last)
            let root = try #require(
                TipMarkTests.parts(of: content).compactMap { $0 as? AppSettingsWindowView }.first)
            return try #require(root.body as? AppSettingsView)
        }
    }

    // MARK: Opening and closing

    @Test func theGearIsThereOnlyWhenTheHostCanMakeTheWindow() throws {
        let rig = try Rig()
        #expect(rig.opener.settings != nil)
        let bare = ManageOpener(
            model: rig.model, copy: { _ in },
            host: ManageWindowHost(makeWindow: { _, _ in ManageWindow() }, activate: {}))
        #expect(bare.settings == nil)
        #expect(WindowDock.accessories(openSettings: nil).map(\.layoutAttribute) == [.leading])
        #expect(
            WindowDock.accessories(openSettings: {}).map(\.layoutAttribute)
                == [.leading, .trailing])
    }

    @Test func noWindowIsMadeUntilTheGearIsUsedAndThenOneIsReused() throws {
        let rig = try Rig()
        rig.opener.present()
        #expect(rig.settings.isEmpty && rig.opener.settings?.hasWindow == false)
        rig.opener.settings?.present()
        rig.opener.settings?.present()
        #expect(rig.settings.count == 1 && rig.opener.settings?.hasWindow == true)
        #expect(rig.log == ["dock(true)", "settings make", "settings front", "settings front"])
    }

    /// System Settings can change Open at login while the app runs, so each open reads it again.
    @Test func eachOpenReadsOpenAtLoginAgain() throws {
        let rig = try Rig()
        rig.opener.present()
        for enabled in [true, false, true] {
            rig.service.isEnabled = enabled
            rig.opener.settings?.present()
            #expect(rig.loginItem.isOn == enabled)
            #expect(try rig.shown().loginOn == enabled)
        }
        #expect(rig.service.calls.isEmpty)
    }

    /// Opening App Settings shows the tool as it is now: a refusal from before is dropped, and an
    /// ordinary failure of the setting stays, since the tool did not refuse it.
    @Test func openingAppSettingsDropsAStandingRejectionAndOnlyThat() async throws {
        let tool = try ToolInterfaceCLITests.FakeCLI(
            version: "1.4.0\ninterface 5", body: ToolInterfaceCLITests.usageBody)
        defer { tool.cleanup() }
        let runner = tool.runner
        _ = await Task.detached { runner.checkTool() }.value
        let model = ManageViewModel(context: tool.context, runner: runner)
        model.reload()
        let opener = AppSettingsOpener(
            model: model, loginItem: LoginItem(service: LoginItemTests.Service()), copy: { _ in },
            make: { _ in SettingsWindow { _ in } })
        await model.setShowFable(true)
        #expect(model.fableRejection == ToolInterfaceCLITests.rejection)
        opener.present()
        #expect(model.fableRejection == nil && model.fableError == nil)
        // A new refusal after the open shows again.
        await model.setShowFable(true)
        #expect(model.fableRejection == ToolInterfaceCLITests.rejection)
        // An ordinary failure of the setting is no refusal and stays through an open.
        try tool.install(version: "1.4.0\ninterface 5", body: "echo 'disk full' >&2\nexit 1")
        await model.setShowFable(true)
        #expect(model.fableRejection == nil && model.fableError != nil)
        let line = model.fableError
        opener.present()
        #expect(model.fableError == line)
    }

    /// Closing Manage accounts closes App Settings before the app leaves the Dock; a close that
    /// arrives after a reopen closes neither, and App Settings closed alone leaves Manage open.
    @Test func closingManageAccountsClosesAppSettings() throws {
        let rig = try Rig()
        rig.opener.present()
        rig.opener.settings?.present()
        rig.log = []
        // The window is up again, so this close belongs to an earlier open.
        rig.closed?()
        #expect(rig.log.isEmpty && rig.settings[0].shown && rig.model.isOpen)
        rig.manage?.shown = false
        rig.closed?()
        #expect(rig.log == ["settings close", "dock(false)"])
        #expect(!rig.settings[0].shown && !rig.model.isOpen)
        rig.opener.present()
        rig.opener.settings?.present()
        #expect(rig.settings.count == 1 && rig.settings[0].shown)
        rig.log = []
        rig.settings[0].shown = false
        #expect(rig.model.isOpen)
        rig.manage?.shown = false
        rig.closed?()
        // Nothing to close twice.
        #expect(rig.log == ["dock(false)"])
    }

    // MARK: The two settings

    /// Where App Settings draws each failure line, read from its code with the comments and
    /// string text blanked, so it holds on every system: under its own checkbox, after the
    /// notice and a rejection's lines for the Fable one, as its words once, silent to VoiceOver
    /// and with the same words as its help tag.
    static func expectFailureLinesInTheCode() throws {
        let code = NoScreenTests.code(try AppSurfaceTests.source("Manage/AppSettings.swift"))
        let body = ColorSchemeTests.folded(
            try #require(AppSurfaceTests.block(after: "var body: some View", in: code)))
        for placed in [
            "fableToggle if let olderTool {", "} else if let fableError { failure(fableError) }",
            "loginToggle if let loginError { failure(loginError) }",
        ] {
            #expect(body.contains(placed), "\(placed)")
        }
        #expect(body.components(separatedBy: "failure(").count == 3)
        let failure = ColorSchemeTests.folded(
            try #require(
                AppSurfaceTests.block(after: "private func failure(_ text: String)", in: code)))
        #expect(failure.contains("Text(text).font(.ui(11))"))
        #expect(failure.contains(".help(text).accessibilityHidden(true)"))
        #expect(failure.components(separatedBy: "Text(").count == 2)
    }

    @Test func openAtLoginChangesAtOnceThroughTheService() throws {
        let rig = try Rig()
        rig.opener.present()
        rig.opener.settings?.present()
        var shown = try rig.shown()
        #expect(!shown.loginOn && shown.loginError == nil)
        // The checkbox's own binding, as a click sets it.
        shown.loginBox.wrappedValue = true
        #expect(rig.service.calls == ["register"] && rig.loginItem.isOn)
        shown = try rig.shown()
        #expect(shown.loginOn && shown.loginBox.wrappedValue && shown.loginError == nil)
        shown.loginBox.wrappedValue = false
        #expect(rig.service.calls == ["register", "unregister"] && !rig.loginItem.isOn)
        // A failure keeps the state, and the line under the checkbox and its hint say why.
        rig.service.fails = true
        shown.loginBox.wrappedValue = true
        shown = try rig.shown()
        #expect(!shown.loginOn && shown.loginError == "Could not change Open at login.")
        try Self.expectFailureLinesInTheCode()
        // Below macOS 27 the tree readers cannot follow the line's help tag.
        if #available(macOS 27, *) {
            #expect(ViewTree.texts(in: shown.body).contains("Could not change Open at login."))
        }
        #expect(AppSettingsView.loginHint(shown.loginError) == "Could not change Open at login.")
        #expect(AppSettingsView.loginHint(nil).isEmpty)
        // Open at login never runs the tool.
        #expect(rig.model.bar == nil)
    }

    /// A temporary home whose fake agent-balancer logs each call and, as the real tool does,
    /// writes the Fable setting it is given into the status file.
    final class FableHome {
        let root: URL
        let log: URL
        let tool: URL

        init(showFable: Bool, fails: Bool = false) throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("ab-settings-fable-\(UUID().uuidString)")
            log = root.appendingPathComponent("calls.log")
            tool = root.appendingPathComponent("bin/agent-balancer")
            let state = root.appendingPathComponent(".agent-balancer/state")
            // The status reader takes only folders that no one else can open.
            for folder in [
                root, root.appendingPathComponent(".agent-balancer"), state,
            ] {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            }
            try FileManager.default.createDirectory(
                at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
            let status = state.appendingPathComponent("status.json")
            try Self.status(showFable).write(to: status, atomically: true, encoding: .utf8)
            for value in [true, false] {
                try Self.status(value).write(
                    to: root.appendingPathComponent("status-\(value).json"), atomically: true,
                    encoding: .utf8)
            }
            let failure = fails ? "echo 'Could not save that.' >&2\n  exit 1" : ""
            let script = """
                #!/bin/sh
                if [ "$1" = "--version" ]; then
                  printf '%s\\ninterface %s\\n' '\(Version.current)' '\(ToolInterface.current)'
                  exit 0
                fi
                echo "$*" >> "\(log.path)"
                if [ "$1 $2 $3" = "config set menu.showFable" ]; then
                  \(failure)
                  /bin/cp "\(root.path)/status-$4.json" "\(status.path).new"
                  /bin/mv "\(status.path).new" "\(status.path)"
                fi
                echo "Set menu.showFable."
                exit 0
                """
            let source = root.appendingPathComponent("agent-balancer.sh")
            try script.write(to: source, atomically: true, encoding: .utf8)
            // Copied, not written in place, so no process started meanwhile holds it open to write.
            try FileManager.default.copyItem(at: source, to: tool)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: tool.path)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        static func status(_ showFable: Bool) -> String {
            """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
              "settings": { "showFable": \(showFable) },
              "accounts": [ { "label": "main", "email": "main@example.com", "role": "main",
                "kind": "login", "fullLogin": true, "state": "ok", "weekly": null } ] }
            """
        }

        var context: ToolContext { ToolContext(home: root, ambient: [:]) }

        func calls() -> [String] {
            ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
                .split(separator: "\n").map(String.init)
        }
    }

    @Test(arguments: [true, false])
    func showFableRunsTheToolAndTheCheckboxFollowsTheFile(target: Bool) async throws {
        let home = try FableHome(showFable: !target)
        let model = ManageViewModel(
            context: home.context, runner: CLIRunner(context: home.context, candidates: [home.tool])
        )
        let window = AppSettingsWindowView(
            model: model, loginItem: LoginItem(service: LoginItemTests.Service()), copy: { _ in })
        var shown = try #require(window.body as? AppSettingsView)
        #expect(shown.showFable == !target && shown.canChange && !shown.fableBlocked)
        shown.fableBox.wrappedValue = target
        let command = "config set menu.showFable \(target)"
        await ManageCloseSavesDateTests.Rig.wait(seconds: MainActorWait.ceiling) {
            home.calls() == [command] && !model.busy && model.bar != nil
        }
        #expect(home.calls() == [command])
        shown = try #require(window.body as? AppSettingsView)
        #expect(shown.showFable == target && shown.fableError == nil)
        #expect(model.bar?.command == "agent-balancer \(command)" && model.bar?.ok == true)
    }

    @Test func aFailedFableChangeShowsItsLineAndTheCheckboxStaysAtTheFilesValue() async throws {
        let home = try FableHome(showFable: false, fails: true)
        let model = ManageViewModel(
            context: home.context, runner: CLIRunner(context: home.context, candidates: [home.tool])
        )
        let window = AppSettingsWindowView(
            model: model, loginItem: LoginItem(service: LoginItemTests.Service()), copy: { _ in })
        let before = try #require(window.body as? AppSettingsView)
        before.fableBox.wrappedValue = true
        await ManageCloseSavesDateTests.Rig.wait(seconds: MainActorWait.ceiling) {
            !model.busy && model.fableError != nil
        }
        let shown = try #require(window.body as? AppSettingsView)
        #expect(!shown.showFable && shown.fableError == "Could not save that.")
        try Self.expectFailureLinesInTheCode()
        // Below macOS 27 the tree readers cannot follow the line's help tag.
        if #available(macOS 27, *) {
            #expect(ViewTree.texts(in: shown.body).contains("Could not save that."))
        }
        #expect(
            AppSettingsView.fableHint(fableError: shown.fableError, olderTool: nil)
                == "Could not change it. Could not save that.")
    }

    /// The checkboxes say what they set; the gear says what it opens, aloud and in its help tag.
    @Test func theCheckboxesAndTheGearAreNamed() throws {
        let view = AppSettingsView(actions: AppSettingsActions())
        // The checkboxes' titles are their names, in this order.
        let words = TipMarkTests.strings(in: view.body)
        let fable = try #require(words.firstIndex(of: "Show Fable meter"))
        let login = try #require(words.firstIndex(of: "Open at login"))
        #expect(fable < login)
        #expect(ViewTree.togglesEnabled(in: view.body) == [true, true])
        #expect(SettingsGearButton.label == "App settings")
        // The gear's name and help tag are its label, from its code on every system.
        let button = ColorSchemeTests.folded(
            try #require(
                AppSurfaceTests.block(
                    after: "struct SettingsGearButton: View",
                    in: NoScreenTests.code(try AppSurfaceTests.source("Manage/AppSettings.swift"))
                )))
        #expect(
            button.contains(
                ".buttonStyle(.plain) .accessibilityLabel(Self.label) .help(Self.label)"))
        for call in [".accessibilityLabel(", ".help("] {
            #expect(button.components(separatedBy: call).count == 2, "\(call)")
        }
        // Below macOS 27 SwiftUI keeps them where no reader can follow.
        if #available(macOS 27, *) {
            let label = try #require(TipMarkTests.entryKey(Color.clear.accessibilityLabel("b")))
            let gear = SettingsGearButton(action: {}).body
            let entries = TipMarkTests.accessibility(in: gear)
            #expect(entries.filter { $0.key == label }.map(\.texts) == [["App settings"]])
            #expect(TipMarkTests.helpTags(in: gear) == [["App settings"]])
        }
        let code = ColorSchemeTests.folded(try AppSurfaceTests.source("Manage/AppSettings.swift"))
        #expect(code.contains("Image(systemName: \"gearshape\")"))
        #expect(
            code.contains("Toggle(\"Show Fable meter\", isOn: fableBox).toggleStyle(.checkbox)"))
        #expect(code.contains("Toggle(\"Open at login\", isOn: loginBox).toggleStyle(.checkbox)"))
    }

    /// Each checkbox's failure line is silent, since the checkbox's hint carries its words, and
    /// the window hands each change to the view model or the login item.
    @Test func theCheckboxesTakeTheirFailuresAsTheirHints() throws {
        // Each checkbox's hint, from its code and its words on every system.
        #expect(
            AppSettingsView.fableHint(fableError: "Could not save that.", olderTool: nil)
                == "Could not change it. Could not save that.")
        #expect(
            AppSettingsView.loginHint("Could not change Open at login.")
                == "Could not change Open at login.")
        let code = ColorSchemeTests.folded(try AppSurfaceTests.source("Manage/AppSettings.swift"))
        #expect(
            code.contains(
                "let hint = Self.fableHint( fableError: fableError, olderTool: olderTool, rejection: fableRejection)"
            ))
        #expect(code.contains(".accessibilityHint(Self.loginHint(loginError))"))
        #expect(code.components(separatedBy: ".accessibilityHint(").count == 3)
        // Below macOS 27 SwiftUI keeps the hints where no reader can follow.
        if #available(macOS 27, *) {
            let hint = try #require(TipMarkTests.entryKey(Color.clear.accessibilityHint("b")))
            let failed = AppSettingsView(
                fableError: "Could not save that.", loginError: "Could not change Open at login.",
                actions: AppSettingsActions())
            let hints = TipMarkTests.accessibility(in: failed.body).filter { $0.key == hint }
            #expect(
                hints.map(\.texts)
                    == [
                        ["Could not change it. Could not save that."],
                        ["Could not change Open at login."],
                    ])
        }
        let failure = try #require(
            AppSurfaceTests.block(after: "private func failure(_ text: String)", in: code))
        #expect(failure.contains(".help(text).accessibilityHidden(true)"))
        #expect(code.contains(".disabled(!canChange || fableBlocked).accessibilityHint(hint)"))
        #expect(code.contains("setShowFable: { on in Task { await model.setShowFable(on) } }"))
        #expect(code.contains("toggleLogin: { loginItem.toggle() }"))
        #expect(code.contains("canChange: model.canAct"))
    }

    // MARK: The notice of an out-of-date tool, moved here from the Manage window

    static func view(
        olderTool: ToolMismatch?, canChange: Bool = true, fableBlocked: Bool? = nil,
        copy: @escaping (String) -> Void = { _ in }
    ) -> AppSettingsView {
        AppSettingsView(
            olderTool: olderTool, fableBlocked: fableBlocked ?? (olderTool != nil),
            canChange: canChange, actions: AppSettingsActions(copy: copy))
    }

    static func height(_ view: AppSettingsView) -> CGFloat {
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    /// The strongest ink of the Show Fable meter title, as the distance of its pixels from the
    /// window background, drawn in `mode`.
    static func titleInk(canChange: Bool, _ mode: String) throws -> Double {
        let view = Self.view(olderTool: nil, canChange: canChange, fableBlocked: false)
        let size = CGSize(width: AppSettingsView.width, height: Self.height(view))
        let drawn = try ManageLookTests.drawn(view, size: size, mode)
        let scale = Double(drawn.scale)
        let background = drawn.background
        func luma(_ c: RGBA) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }
        var top = 0.0
        // The first row, past its box: the title of the setting.
        let top0 = Int(AppSettingsView.padding * scale)
        for y in top0..<(top0 + Int(18 * scale)) {
            for x in Int(44 * scale)..<drawn.picture.width {
                top = max(top, abs(luma(drawn.picture.color(x, y)) - luma(background)))
            }
        }
        return top
    }

    /// A setting that cannot be changed shows its title dimmed, not only its box: the strongest
    /// ink of the title has at most 60 percent of the strength it has when the setting is on, and
    /// still enough to read.
    @Test func theFableTitleIsDimmedWhileTheSettingCannotBeChanged() throws {
        for mode in ["light", "dark"] {
            let on = try Self.titleInk(canChange: true, mode)
            let off = try Self.titleInk(canChange: false, mode)
            #expect(on > 0.3, "\(mode): the title is drawn when on (\(on))")
            #expect(off <= 0.6 * on, "\(mode): dimmed (\(off) of \(on))")
            #expect(off >= 0.1 * on, "\(mode): still readable (\(off) of \(on))")
        }
    }

    /// The notice is one view in both places: the menu draws it under the title and App Settings
    /// under the Fable checkbox, with the same words, mark and Copy button.
    @Test func theMenuAndAppSettingsDrawTheSameNotice() throws {
        var copied: [String] = []
        for mismatch in ToolInterfaceCLITests.mismatches {
            let place = "\(String(describing: mismatch.tool))"
            let menu = ViewTree.all(
                ManageContent.ToolNotice.self,
                in: ToolInterfaceCLITests.panel(mismatch, copy: { copied.append($0) }).body)
            #expect(menu.count == 1, "menu \(place)")
            if let notice = menu.first {
                ToolInterfaceCLITests.expectNotice(
                    notice, of: mismatch, copied: { copied }, "menu \(place)")
            }
            let view = Self.view(olderTool: mismatch, copy: { copied.append($0) })
            let settings = ViewTree.all(ManageContent.ToolNotice.self, in: view.body)
            #expect(settings.count == 1, "settings \(place)")
            if let notice = settings.first {
                ToolInterfaceCLITests.expectNotice(
                    notice, of: mismatch, copied: { copied }, "settings \(place)")
            }
            #expect(menu.first?.model == settings.first?.model, "\(place)")
            // App Settings says the command once, on its own line.
            let said =
                ViewTree.texts(in: view.body) + settings.flatMap { ViewTree.texts(in: $0.body) }
            #expect(said.filter { $0.contains("brew upgrade") } == ["brew upgrade agent-balancer"])
        }
        // A current tool: no notice in either place.
        #expect(
            ViewTree.all(ManageContent.ToolNotice.self, in: ToolInterfaceCLITests.panel(nil).body)
                .isEmpty)
        #expect(
            ViewTree.all(ManageContent.ToolNotice.self, in: Self.view(olderTool: nil).body).isEmpty)
    }

    /// The Fable checkbox is on only while the window can act and the tool is new enough for it;
    /// Open at login does not need the tool, so it stays on.
    @Test func theFableCheckboxIsOffWhileTheToolIsTooOldForIt() throws {
        for canChange in [true, false] {
            for blocked in [true, false] {
                for older in [nil, ToolInterfaceCLITests.older] as [ToolMismatch?] {
                    let view = Self.view(
                        olderTool: older, canChange: canChange, fableBlocked: blocked)
                    #expect(
                        ViewTree.togglesEnabled(in: view.body) == [canChange && !blocked, true],
                        "\(canChange) \(blocked) \(older != nil)")
                }
            }
        }
    }

    /// The window passes the view model's own verdict to the checkbox and the notice.
    @Test func theWindowTurnsTheCheckboxOffForAnOutOfDateToolOnly() async throws {
        // The Fable setting needs interface 2; the notice shows for any tool below the app's.
        let cases: [(String, Bool, Bool)] = [
            ("1.3.0", true, true), ("1.3.0\ninterface 1", true, true),
            ("1.3.0\ninterface 2", false, true), ("1.4.0\ninterface 5", false, false),
        ]
        for (version, outOfDate, noticed) in cases {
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
            let window = AppSettingsWindowView(
                model: model, loginItem: LoginItem(service: LoginItemTests.Service()),
                copy: { _ in })
            let shown = try #require(window.body as? AppSettingsView)
            #expect(shown.fableBlocked == outOfDate, "\(version)")
            #expect(shown.olderTool == model.olderTool, "\(version)")
            #expect((shown.olderTool != nil) == noticed, "\(version)")
            #expect(ViewTree.togglesEnabled(in: shown.body) == [!outOfDate, true], "\(version)")
            #expect(
                ViewTree.all(ManageContent.ToolNotice.self, in: shown.body).map(\.model)
                    == model.olderTool.map { [MenuBuilder.toolNotice($0)] } ?? [], "\(version)")
            // Manage accounts draws neither the checkbox nor the notice any more.
            let manage = ManageWindowView(model: model, copy: { _ in })
            let contents = ViewTree.all(ManageContent.self, in: manage.body)
            #expect(contents.count == 1, "\(version)")
            if let content = contents.first {
                #expect(ViewTree.togglesEnabled(in: content.body).isEmpty, "\(version)")
                #expect(
                    ViewTree.all(ManageContent.ToolNotice.self, in: content.body).isEmpty,
                    "\(version)")
            }
        }
    }

    /// VoiceOver reads the notice and a rejection's lines on their own, so the checkbox adds
    /// nothing then; an error of the last change, whose line is silent, is the hint.
    @Test func theCheckboxHintNeverRepeatsTheNotice() {
        for error in [nil, "Error: Could not save that."] as [String?] {
            for older in [nil, ToolInterfaceCLITests.older, ToolMismatch(tool: nil)]
                as [ToolMismatch?]
            {
                for rejection in [nil, ToolInterfaceCLITests.rejection] as [ToolRejection?] {
                    let hint = AppSettingsView.fableHint(
                        fableError: error, olderTool: older, rejection: rejection)
                    let expected =
                        older == nil && rejection == nil
                        ? error.map { "Could not change it. " + $0 } ?? "" : ""
                    #expect(
                        hint == expected,
                        "\(String(describing: error)) \(older != nil) \(rejection != nil)")
                    #expect(!hint.contains("out of date") && !hint.contains("brew"))
                    #expect(!hint.contains("did not accept") && !hint.contains("doctor"))
                }
            }
        }
    }

    /// The notice sits under the checkbox it turns off, in place of the error line, and the
    /// window, sized by its content, grows to hold it at the same width.
    @Test func theNoticeStacksUnderTheCheckboxAndTheWindowGrowsToHoldIt() throws {
        let none = Self.height(Self.view(olderTool: nil))
        let shown = Self.height(Self.view(olderTool: ToolInterfaceCLITests.older))
        // Two lines of words, the command with its Copy button and the versions.
        #expect(shown - none > 50, "\(none) \(shown)")
        let host = NSHostingView(rootView: Self.view(olderTool: ToolInterfaceCLITests.older))
        #expect(host.fittingSize.width == AppSettingsView.width)
        let code = ColorSchemeTests.folded(try AppSurfaceTests.source("Manage/AppSettings.swift"))
        let body = try #require(AppSurfaceTests.block(after: "var body: some View", in: code))
        let toggle = try #require(body.range(of: "fableToggle"))
        let notice = try #require(body.range(of: "ManageContent.ToolNotice("))
        let line = try #require(body.range(of: "} else if let fableError {"))
        #expect(toggle.lowerBound < notice.lowerBound && notice.lowerBound < line.lowerBound)
        #expect(!body.contains("HStack"))
        // With the notice up the error line waits: the notice already says why.
        let both = AppSettingsView(
            fableError: "Could not save that.", olderTool: ToolInterfaceCLITests.older,
            fableBlocked: true, actions: AppSettingsActions())
        #expect(!ViewTree.texts(in: both.body).contains("Could not save that."))
    }

    // MARK: A current tool that did not accept the change

    /// A sentence the mismatch left under the setting waits while the notice shows, so App
    /// Settings still names the command once.
    @Test func appSettingsSayTheCommandOnceWhileAMismatchSentenceWaits() {
        for mismatch in ToolInterfaceCLITests.mismatches {
            let view = AppSettingsView(
                fableError: mismatch.text, olderTool: mismatch, fableBlocked: true,
                actions: AppSettingsActions())
            let notices = ViewTree.all(ManageContent.ToolNotice.self, in: view.body)
            #expect(notices.count == 1)
            let said =
                ViewTree.texts(in: view.body) + notices.flatMap { ViewTree.texts(in: $0.body) }
            #expect(said.filter { $0.contains("brew upgrade") } == ["brew upgrade agent-balancer"])
            #expect(!said.contains(mismatch.text))
        }
    }

    /// The Fable setting draws a current tool's rejection as the menu and the Manage accounts bar
    /// do, three lines with their Copy button, under the checkbox in place of the one-line error,
    /// which is never drawn beside them; the checkbox then adds no hint. The notice of an
    /// out-of-date tool comes first, and any other failure keeps its one line and its hint.
    @Test func theSettingDrawsARejectionUnderItsCheckbox() throws {
        var copied: [String] = []
        for rejection in ToolInterfaceCLITests.rejections {
            let place = "setting \(String(describing: rejection.tool))"
            let view = AppSettingsView(
                fableError: rejection.text, fableRejection: rejection,
                actions: AppSettingsActions(copy: { copied.append($0) }))
            let drawn = ViewTree.all(ToolRejectionLines.self, in: view.body)
            #expect(drawn.count == 1, "\(place)")
            for lines in drawn {
                ToolInterfaceCLITests.expectRejection(
                    lines, of: rejection, copied: { copied }, place)
            }
            #expect(!ViewTree.texts(in: view.body).contains(rejection.text), "\(place)")
            #expect(
                AppSettingsView.fableHint(
                    fableError: rejection.text, olderTool: nil, rejection: rejection) == "",
                "\(place)")
            let first = AppSettingsView(
                fableError: rejection.text, fableRejection: rejection,
                olderTool: ToolInterfaceCLITests.older, fableBlocked: true,
                actions: AppSettingsActions())
            #expect(ViewTree.all(ToolRejectionLines.self, in: first.body).isEmpty, "\(place)")
            #expect(
                ViewTree.all(ManageContent.ToolNotice.self, in: first.body).count == 1, "\(place)")
        }
        let own = AppSettingsView(fableError: "Error: Could not save that.", actions: .init())
        #expect(ViewTree.all(ToolRejectionLines.self, in: own.body).isEmpty)
        try Self.expectFailureLinesInTheCode()
        // Below macOS 27 the tree readers cannot follow the line's help tag.
        if #available(macOS 27, *) {
            #expect(
                ToolInterfaceCLITests.drawnTexts(in: own.body).filter {
                    $0 == "Error: Could not save that."
                }.count == 1)
        }
        #expect(
            AppSettingsView.fableHint(fableError: own.fableError, olderTool: nil, rejection: nil)
                == "Could not change it. Error: Could not save that.")
    }

    /// The lines stack under the checkbox, past its box, and the window, sized by its content,
    /// grows to hold them at the same width.
    @Test func aRejectionStacksUnderTheCheckboxAndTheWindowGrowsToHoldIt() throws {
        let rejection = ToolInterfaceCLITests.rejection
        let none = Self.height(AppSettingsView(actions: .init()))
        let line = Self.height(AppSettingsView(fableError: rejection.text, actions: .init()))
        let shown = Self.height(
            AppSettingsView(
                fableError: rejection.text, fableRejection: rejection, actions: .init()))
        #expect(line > none && shown > line, "\(none) \(line) \(shown)")
        let host = NSHostingView(
            rootView: AppSettingsView(
                fableError: rejection.text, fableRejection: rejection, actions: .init()))
        #expect(host.fittingSize.width == AppSettingsView.width)
        let code = ColorSchemeTests.folded(try AppSurfaceTests.source("Manage/AppSettings.swift"))
        let body = try #require(AppSurfaceTests.block(after: "var body: some View", in: code))
        let notice = try #require(body.range(of: "ManageContent.ToolNotice("))
        let lines = try #require(body.range(of: "} else if let fableRejection {"))
        let error = try #require(body.range(of: "} else if let fableError {"))
        #expect(notice.lowerBound < lines.lowerBound && lines.lowerBound < error.lowerBound)
        #expect(
            body.contains(
                "ToolRejectionLines( rejection: fableRejection, palette: palette, copy: actions.copy ) .padding(.leading, Self.lineInset)"
            ))
    }

    /// The window passes the view model's rejection and its own copy: the rejection's Copy button
    /// and the out-of-date notice's both reach the app's copy, and Open at login stays on.
    @Test func theWindowShowsTheViewModelsRejectionAndItsCopyButtonsReachTheAppsCopy()
        async throws
    {
        let tool = try ToolInterfaceCLITests.FakeCLI(
            version: "1.3.0", body: ToolInterfaceCLITests.usageBody)
        defer { tool.cleanup() }
        let runner = tool.runner
        _ = await Task.detached { runner.checkTool() }.value
        let model = ManageViewModel(context: tool.context, runner: runner)
        var copied: [String] = []
        let window = AppSettingsWindowView(
            model: model, loginItem: LoginItem(service: LoginItemTests.Service()),
            copy: { copied.append($0) })
        let older = try #require(window.body as? AppSettingsView)
        let notice = try #require(
            ViewTree.all(ManageContent.ToolNotice.self, in: older.body).first)
        let chip = try #require(ViewTree.all(CopyChip.self, in: notice.body).first)
        chip.copy(chip.text)
        #expect(copied == ["brew upgrade agent-balancer"])
        // Now current, and the setting refused.
        try tool.install(version: "1.4.0\ninterface 5", body: ToolInterfaceCLITests.usageBody)
        _ = await Task.detached { runner.checkTool() }.value
        model.reload()
        await model.setShowFable(true)
        #expect(model.fableRejection == ToolInterfaceCLITests.rejection)
        let shown = try #require(window.body as? AppSettingsView)
        #expect(shown.fableRejection == model.fableRejection)
        #expect(shown.fableError == model.fableError && shown.olderTool == nil)
        #expect(ViewTree.togglesEnabled(in: shown.body) == [true, true])
        let lines = ViewTree.all(ToolRejectionLines.self, in: shown.body)
        #expect(lines.count == 1)
        for line in lines {
            for chip in ViewTree.all(CopyChip.self, in: line.body) { chip.copy(chip.text) }
        }
        #expect(copied == ["brew upgrade agent-balancer", "agent-balancer doctor"])
    }

    // MARK: The window's size and its error lines

    static let short = "Could not save that."
    static let twoLines = String(
        repeating: "The setting could not be written to the configuration file. ", count: 3)

    /// The window is about 320 by 120 with its title bar: content 320 wide and 84 tall at rest.
    @Test func theWindowIsAbout320By120() {
        let host = NSHostingView(rootView: AppSettingsView(actions: AppSettingsActions()))
        let size = host.fittingSize
        #expect(size.width == 320, "\(size)")
        // A title bar of 28 to 32 points over it makes about 120.
        #expect(size.height >= 76 && size.height <= 96, "\(size)")
    }

    /// A failed change's line wraps to two lines at the window's width and stops there; each
    /// line it shows makes the window taller, never wider.
    @Test func anErrorLineWrapsToTwoLinesAndStopsThere() {
        func height(_ fable: String?, _ login: String? = nil) -> CGFloat {
            Self.height(AppSettingsView(fableError: fable, loginError: login, actions: .init()))
        }
        let none = height(nil)
        let one = height(Self.short)
        let two = height(Self.twoLines)
        let huge = height(String(repeating: "abcdefghi ", count: 200))
        #expect(one > none, "\(none) \(one)")
        #expect(two - one >= 10, "the long error should take a second line: \(one) \(two)")
        #expect(huge == two, "\(two) \(huge)")
        #expect(height(nil, "Could not change Open at login.") == one)
        #expect(height(Self.short, "Could not change Open at login.") - one == one - none)
        let wide = NSHostingView(
            rootView: AppSettingsView(fableError: Self.twoLines, actions: .init()))
        #expect(wide.fittingSize.width == AppSettingsView.width)
    }

    // MARK: The live window, which no test builds

    @Test func theLiveWindowIsSmallTitledClosableAndKeptNowhere() throws {
        let code = NoScreenTests.code(try AppSurfaceTests.source("Manage/AppSettings.swift"))
        let text = try AppSurfaceTests.source("Manage/AppSettings.swift")
        let real = try #require(
            AppSurfaceTests.block(after: "final class LiveAppSettingsWindow", in: text))
        #expect(real.contains("static let title = \"App Settings\""))
        #expect(real.contains("window.styleMask = [.titled, .closable]"))
        #expect(real.contains("window.isReleasedWhenClosed = false"))
        #expect(real.contains("window.isRestorable = false"))
        #expect(real.contains("window.allowsToolTipsWhenApplicationIsInactive = true"))
        #expect(real.contains("controller.sizingOptions = [.preferredContentSize]"))
        #expect(real.contains("window.makeKeyAndOrderFront(nil)"))
        #expect(
            real.contains(
                "AppSettingsPlacement.origin(of: window.frame.size, over: manage.frame)"))
        for kept in ["utosave", "UserDefaults", "AppStorage", ".resizable", ".miniaturizable"] {
            #expect(!code.contains(kept), "\(kept)")
        }
        // The one place the live window and the system's login item are built.
        let window = try AppSurfaceTests.source("Manage/ManageWindow.swift")
        let live = try #require(
            AppSurfaceTests.block(after: "static func live() -> ManageWindowHost", in: window))
        #expect(
            live.contains(
                "makeSettingsWindow: { content in LiveAppSettingsWindow(content: content) }"))
        #expect(live.contains("loginItem: LoginItem(service: MainAppLoginItem())"))
        var builds = 0
        var services = 0
        for (_, text) in try AppSurfaceTests.appSources() {
            let code = NoScreenTests.code(text)
            builds += code.components(separatedBy: "LiveAppSettingsWindow(").count - 1
            services += code.components(separatedBy: "MainAppLoginItem(").count - 1
        }
        #expect(builds == 1 && services == 1)
        // No test builds either.
        let tests = Support.root.appendingPathComponent("Tests")
        let walker = try #require(FileManager.default.enumerator(atPath: tests.path))
        for case let path as String in walker where path.hasSuffix(".swift") {
            let code = NoScreenTests.code(
                try String(contentsOf: tests.appendingPathComponent(path), encoding: .utf8))
            #expect(!code.contains("LiveAppSettingsWindow("), "\(path)")
            #expect(!code.contains("MainAppLoginItem("), "\(path)")
        }
    }

    /// App Settings opens centered on Manage accounts, on whole points, wherever that window is.
    @Test func appSettingsOpensCenteredOnManageAccounts() {
        var checked = 0
        for x in [-1600.0, -0.5, 0, 37.25, 1200] {
            for y in [-300.0, 0, 411.75, 900] {
                for (width, height) in [(648.0, 485.0), (720, 505), (1440, 900), (649, 486)] {
                    for size in [
                        CGSize(width: 320, height: 112), CGSize(width: 320, height: 191),
                        CGSize(width: 321, height: 113),
                    ] {
                        let frame = CGRect(x: x, y: y, width: width, height: height)
                        let origin = AppSettingsPlacement.origin(of: size, over: frame)
                        let placed = CGRect(origin: origin, size: size)
                        let what = "\(frame) \(size)"
                        #expect(abs(placed.midX - frame.midX) <= 0.5, "\(what)")
                        #expect(abs(placed.midY - frame.midY) <= 0.5, "\(what)")
                        #expect(frame.contains(placed), "\(what)")
                        #expect(origin.x == origin.x.rounded() && origin.y == origin.y.rounded())
                        checked += 1
                    }
                }
            }
        }
        #expect(checked == 240)
    }

    // MARK: The gear in the title bar

    /// The gear sits at the trailing end of the title bar, inside it, and the title bar keeps
    /// its height, in an app window never ordered in.
    @Test func theGearSitsAtTheTrailingEndAndTheTitleBarKeepsItsHeight() throws {
        let window = ManageNSWindow(
            contentRect: NSRect(x: -6000, y: -6000, width: 720, height: 505),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Manage accounts"
        let frameView = try #require(window.contentView?.superview)
        frameView.layoutSubtreeIfNeeded()
        let before = window.frame.height - window.contentLayoutRect.height
        for accessory in WindowDock.accessories(openSettings: {}) {
            window.addTitlebarAccessoryViewController(accessory)
        }
        frameView.layoutSubtreeIfNeeded()
        let after = window.frame.height - window.contentLayoutRect.height
        #expect(after == before, "title bar \(before) then \(after)")
        let gear = try #require(window.titlebarAccessoryViewControllers.last?.view)
        #expect(gear is NSHostingView<SettingsGearButton>)
        let placed = gear.convert(gear.bounds, to: nil)
        let bar = NSRect(
            x: 0, y: window.contentLayoutRect.maxY, width: window.frame.width, height: after)
        #expect(bar.insetBy(dx: -0.5, dy: -0.5).contains(placed), "\(placed) in \(bar)")
        #expect(placed.minX > bar.midX, "\(placed)")
        #expect(bar.maxX - placed.maxX <= 24, "\(placed) in \(bar)")
        let icon = try #require(window.titlebarAccessoryViewControllers.first?.view)
        #expect(icon.convert(icon.bounds, to: nil).maxX < bar.midX)
        window.close()
    }

    /// With another app in front, one click on the gear opens App Settings and one on Open at
    /// login changes it: each takes the first mouse and acts on the release. The rest of both
    /// windows takes no first click.
    @Test func theGearAndOpenAtLoginTakeTheFirstClick() throws {
        var opened = 0
        let gear = TipMarkTests.idleWindow(
            around: SettingsGearButton(action: { opened += 1 }), size: SettingsGearButton.size)
        defer { gear.window.close() }
        let centre = NSPoint(x: 14, y: 9)
        let target = try #require(TipMarkTests.hit(gear.host, at: centre) as? FirstClickView)
        #expect(
            target.acceptsFirstMouse(
                for: TipMarkTests.click(.leftMouseDown, at: centre, in: gear.window)))
        target.mouseUp(with: TipMarkTests.click(.leftMouseUp, at: centre, in: gear.window))
        #expect(opened == 1)

        var toggled = 0
        var fable: [Bool] = []
        let size = CGSize(width: AppSettingsView.width, height: 120)
        let settings = TipMarkTests.idleWindow(
            around: AppSettingsView(
                actions: AppSettingsActions(
                    setShowFable: { fable.append($0) }, toggleLogin: { toggled += 1 })
            ).frame(width: size.width, height: size.height),
            size: size)
        defer { settings.window.close() }
        let taking = Self.firstClickViews(in: settings.host)
        #expect(taking.count == 1)
        let login = try #require(taking.first)
        let at = login.convert(NSPoint(x: 4, y: 4), to: nil)
        #expect(login.acceptsFirstMouse(for: nil))
        login.mouseUp(with: TipMarkTests.click(.leftMouseUp, at: at, in: settings.window))
        #expect(toggled == 1 && fable.isEmpty)
        // A click on the empty window takes no first click.
        let empty = NSPoint(x: size.width - 4, y: size.height - 4)
        #expect(TipMarkTests.hit(settings.host, at: empty) is FirstClickView == false)
    }

    static func firstClickViews(in view: NSView) -> [FirstClickView] {
        view.subviews.flatMap { sub in
            (sub as? FirstClickView).map { [$0] } ?? Self.firstClickViews(in: sub)
        }
    }

    @Test func theGearOpensAppSettingsThroughTheOpener() throws {
        let rig = try Rig()
        rig.opener.present()
        let open = try #require(rig.opener.settings.map { settings in { settings.present() } })
        let gear = try #require(
            WindowDock.accessories(openSettings: open).last?.view
                as? NSHostingView<SettingsGearButton>)
        gear.rootView.action()
        #expect(rig.settings.count == 1 && rig.settings[0].shown)
        let window = try AppSurfaceTests.source("Manage/ManageWindow.swift")
        let make = try #require(
            AppSurfaceTests.block(after: "private func makeWindow()", in: window))
        #expect(make.contains("settings.map { settings in { settings.present() } }"))
        #expect(make.contains("ManageWindowView(model: model, copy: copy, openSettings: gear)"))
    }
}

/// The gear can end an end date edit: a click on it may take focus from the date picker, and the
/// App Settings window it opens takes the keyboard, so Manage accounts stops being key. Both are
/// routes the window already takes, and on either one an edit saves the date the field shows.
/// These tests type into the real picker of the app's own window type, never ordered in or made
/// key, click the real gear in its title bar, and let App Settings take the keyboard as its window
/// does when it becomes key.
extension AppSettingsTests {
    @MainActor final class GearRig {
        let home: ManageCloseSavesDateTests.Home
        let model: ManageViewModel
        let opener: ManageOpener
        var made: [ManageCloseSavesDateTests.OffScreenWindow] = []
        var presents = 0

        init(start: String) throws {
            home = try ManageCloseSavesDateTests.Home(start: start)
            let context = home.context
            model = ManageViewModel(
                context: context, runner: CLIRunner(context: context, candidates: [home.tool]))
            var rig: GearRig?
            opener = ManageOpener(
                model: model, copy: { _ in },
                host: ManageWindowHost(
                    makeWindow: { content, closed in
                        let window = ManageCloseSavesDateTests.OffScreenWindow(
                            content: content, closed: closed,
                            place: ManageCloseSavesDateTests.Place())
                        rig?.made.append(window)
                        return window
                    },
                    activate: {},
                    makeSettingsWindow: { _ in
                        let window = SettingsWindow { _ in }
                        window.fronted = {
                            rig?.presents += 1
                            // App Settings became key, so Manage accounts is no longer key.
                            if let manage = rig?.made.first?.window {
                                NotificationCenter.default.post(
                                    name: NSWindow.didResignKeyNotification, object: manage)
                            }
                        }
                        return window
                    },
                    loginItem: LoginItem(service: LoginItemTests.Service())))
            rig = self
        }

        var window: ManageNSWindow { made[0].window }

        func openOnPicker() async throws -> NSDatePicker {
            opener.present()
            model.selection = ManageCloseSavesDateTests.label
            var found: NSDatePicker?
            await ManageCloseSavesDateTests.Rig.wait(seconds: MainActorWait.ceiling) {
                window.contentView?.layoutSubtreeIfNeeded()
                found = window.contentView.flatMap { ManageCloseSavesDateTests.Rig.picker(in: $0) }
                return found != nil
            }
            return try #require(found)
        }

        /// The gear in the window's title bar, once the window has put it there.
        func gear() async throws -> NSHostingView<SettingsGearButton> {
            var found: NSHostingView<SettingsGearButton>?
            await ManageCloseSavesDateTests.Rig.wait(seconds: MainActorWait.ceiling) {
                found =
                    window.titlebarAccessoryViewControllers.first {
                        $0.layoutAttribute == .trailing
                    }?
                    .view as? NSHostingView<SettingsGearButton>
                return found != nil
            }
            return try #require(found)
        }

        func press(_ keys: String, into picker: NSDatePicker) {
            let codes: [Character: UInt16] = [
                "0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28,
                "9": 25, "/": 44, "\t": 48, "\u{7f}": 51,
            ]
            for key in keys {
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: String(key),
                    charactersIgnoringModifiers: String(key), isARepeat: false,
                    keyCode: codes[key] ?? 0)
                if let event { picker.keyDown(with: event) }
            }
        }

        func calls() -> [String] { home.calls() }
    }

    /// When the gear is clicked: at once after the keys, at once with the click taking focus to
    /// the gear, or after the picker's own second has passed.
    enum Click: CaseIterable { case atOnce, takingFocus, afterAPause }
}

/// The gear's routes, run in this serialized suite with the window's other end date tests: every
/// Manage accounts window hears each window's resign notice by its title, so an edit typed here
/// and one typed in a test running beside it would end each other.
extension ManageCloseSavesDateTests {
    /// Command-comma opens App Settings from Manage accounts too, as it opens Manage accounts from
    /// the menu, so the settings have a way in that needs no pointer.
    @Test func commandCommaInTheManageWindowOpensAppSettings() async throws {
        let rig = try AppSettingsTests.GearRig(start: Self.start)
        _ = try await rig.openOnPicker()
        _ = try await rig.gear()
        func comma(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: rig.window.windowNumber, context: nil, characters: ",",
                    charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43))
        }
        // Another key chord is not this one.
        let others: [NSEvent.ModifierFlags] = [
            [], .option, [.command, .shift], [.command, .option],
        ]
        for flags in others {
            #expect(!rig.window.performKeyEquivalent(with: try comma(flags)), "\(flags)")
        }
        #expect(rig.presents == 0)
        #expect(rig.window.performKeyEquivalent(with: try comma(.command)))
        #expect(rig.presents == 1)
    }

    @Test func theGearEndsAnEndDateEditWithTheDateTheFieldShows() async throws {
        let place = Place()
        await Self.clearOfMidnight(place)
        let names: Set = [
            "whole month", "whole year", "part year 20", "part month",
            "whole month then part day", "nothing typed",
        ]
        let entries = Self.entries(place).filter { names.contains($0.name) }
        #expect(entries.count == names.count)
        for click in AppSettingsTests.Click.allCases {
            for entry in entries {
                let note = "\(click) \(entry.name)"
                let rig = try AppSettingsTests.GearRig(start: entry.start)
                let picker = try await rig.openOnPicker()
                let gear = try await rig.gear()
                #expect(rig.window.makeFirstResponder(picker), "\(note)")
                rig.press(entry.keys, into: picker)
                #expect(rig.model.endDateEdit == Self.edit(entry.before), "\(note): as typed")
                if click == .afterAPause {
                    // The picker's own second passes, then whatever it hands on by itself arrives.
                    let handedOn = entry.paused ?? entry.before
                    let paused = Date().addingTimeInterval(1.5)
                    await Rig.wait(seconds: MainActorWait.ceiling) {
                        Date() >= paused && rig.model.endDateEdit == Self.edit(handedOn)
                    }
                    #expect(rig.model.endDateEdit == Self.edit(handedOn), "\(note): paused")
                }
                if click == .takingFocus {
                    // Whether or not the gear takes focus, the picker hands on what it shows.
                    _ = rig.window.makeFirstResponder(gear)
                }
                // The click, in the same turn as the keys unless the pause was asked for.
                gear.rootView.action()
                #expect(rig.presents == 1, "\(note)")
                if let saved = entry.saved {
                    let command = "config set \(Self.label) ends \(saved)"
                    await Rig.wait(seconds: MainActorWait.ceiling) {
                        rig.calls() == [command] && !rig.model.busy && rig.model.bar != nil
                    }
                    #expect(rig.calls() == [command], "\(note)")
                } else {
                    // Nothing runs, through the second after which the picker hands on by itself.
                    await Rig.wait(seconds: 1.5) {
                        rig.model.busy || rig.model.bar != nil || !rig.calls().isEmpty
                    }
                    #expect(rig.calls().isEmpty && rig.model.bar == nil, "\(note)")
                }
                await Rig.wait(seconds: MainActorWait.ceiling) { rig.model.endDateEdit == nil }
                #expect(rig.model.endDateEdit == nil, "\(note)")
            }
        }
    }
}
