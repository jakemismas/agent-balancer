import Foundation
import Testing

@testable import Core

/// What the menu and the Manage accounts window show for the tool they run: one notice with the
/// fix and both versions for an out-of-date tool, nothing for a current or later one, and the
/// Fable setting off only while the tool is too old for it.
extension ToolInterfaceTests {
    static let notice = BannerModel(
        text: "The command line tool is out of date. Update it to use every feature:",
        command: "brew upgrade agent-balancer",
        detail: "Tool 1.3.0 (interface 1), app \(Version.current) (interface 5).")
    static let now = ManageViewModelTests.now

    /// The window tests' accounts with a weekly reading on each readable one, so the menu's launch
    /// refresh has nothing to read and a test that counts the tool's calls sees only its own.
    static let readStatus = ManageViewModelTests.accountsJson
        .replacingOccurrences(of: ", \"weekly\": null", with: "")
        .replacingOccurrences(
            of: "\"state\": \"ok\"",
            with:
                "\"state\": \"ok\", \"weekly\": { \"usedPercent\": 10, \"resetsAt\": \"2030-01-01T00:00:00Z\", \"source\": \"probe\" }"
        )

    @MainActor static func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    /// A menu whose file loop never runs, so only the launch check can put the notice up.
    @MainActor static func menuWithoutFileReads(_ tool: FakeTool, runner: CLIRunner? = nil)
        -> MenuController
    {
        let controller = MenuController(
            context: tool.context, runner: runner ?? tool.runner, clock: { Self.now })
        controller.fileWait = { _ in try? await Task.sleep(for: .seconds(3600)) }
        return controller
    }

    /// A check made off the main actor, as the app makes it, so a test never holds the main
    /// actor while a tool starts.
    @discardableResult
    static func checkOffMain(_ runner: CLIRunner) async -> ToolVersion? {
        await Task.detached { runner.checkTool() }.value
    }

    /// Whether each check ran on the main thread, in order.
    final class Threads: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [Bool] = []

        func record() {
            lock.lock()
            defer { lock.unlock() }
            seen.append(Thread.isMainThread)
        }

        var onMain: [Bool] {
            lock.lock()
            defer { lock.unlock() }
            return seen
        }
    }

    // MARK: The menu

    @Test @MainActor func atLaunchTheMenuAsksTheToolAndShowsAnOutOfDateToolsNoticeAboveItsRows()
        async throws
    {
        let tool = try FakeTool(version: FakeTool.older)
        // Fresh, so no refresh runs at launch and the only call is the check.
        try tool.status(Self.readStatus)
        let controller = Self.menuWithoutFileReads(tool)
        #expect(controller.screen.notice == nil)
        controller.start()
        // The file loop is held off, so only the launch check's own update can show it.
        let shown = await Self.waitFor(MainActorWait.ceiling) { controller.screen.notice != nil }
        controller.stop()
        #expect(shown)
        #expect(controller.screen.notice == Self.notice)
        #expect(tool.calls().first == "--version")
        // The rows stay as the status file has them, with no error added for the tool.
        var rows = controller.screen
        rows.notice = nil
        let plain = MenuBuilder.screen(
            MenuInputs(
                configExists: false, cliFound: true, cliTried: [],
                status: StatusReader(context: tool.context).load(), now: Self.now,
                backgroundMinutes: 60))
        #expect(rows == plain)
        guard case .accounts(let accounts) = controller.screen else {
            Issue.record("expected the accounts")
            return
        }
        #expect(accounts.rows.count == 8 && accounts.banner == nil)
    }

    /// No check runs on the main thread: not the launch check, not the menu's commands and not
    /// the window's, and opening the window runs none.
    @Test @MainActor func noCheckRunsOnTheMainThread() async throws {
        let tool = try FakeTool(version: FakeTool.older)
        try tool.status(Self.readStatus)
        let threads = Threads()
        let runner = CLIRunner(
            context: tool.context, candidates: [tool.exe], checking: { threads.record() },
            versionWait: MainActorWait.ceiling)
        let controller = Self.menuWithoutFileReads(tool, runner: runner)
        controller.start()
        let shown = await Self.waitFor(MainActorWait.ceiling) { controller.screen.notice != nil }
        controller.stop()
        #expect(shown)
        #expect(threads.onMain == [false])
        await controller.refreshNow()
        await controller.checkSignInsIfDue()
        let vm = ManageViewModel(context: tool.context, runner: runner, clock: { Self.now })
        vm.windowOpened()
        #expect(await vm.run(.setEndingSoon(label: "tok-ok", on: true)))
        vm.windowClosed()
        #expect(threads.onMain == [false, false, false, false])
    }

    @Test @MainActor func aCurrentToolShowsNoNoticeAndItsSignInCheckRuns() async throws {
        let tool = try FakeTool(version: FakeTool.current)
        try tool.status()
        let controller = MenuController(
            context: tool.context, runner: tool.runner, clock: { Self.now })
        await controller.checkTool()
        #expect(controller.screen.notice == nil)
        await controller.checkSignInsIfDue()
        #expect(tool.calls() == ["--version", "signin-check"])
        #expect(controller.screen.notice == nil)
    }

    /// The out-of-date notice returns when the old tool is put back and clears when the current
    /// one is, at the next command, with no relaunch and the answer kept between them.
    @Test @MainActor func theNoticeClearsAndReturnsAsTheToolFileIsSwapped() async throws {
        let tool = try FakeTool(version: FakeTool.current)
        try tool.status(Self.readStatus)
        let runner = tool.runner
        let controller = Self.menuWithoutFileReads(tool, runner: runner)
        await controller.checkTool()
        #expect(controller.screen.notice == nil)
        for (version, shown) in [
            (FakeTool.older, true), (FakeTool.current, false), (FakeTool.older, true),
            (FakeTool.current, false),
        ] {
            try tool.install(version: version, body: FakeTool.fine)
            await controller.refreshNow()
            controller.reload()
            #expect((controller.screen.notice != nil) == shown, "\(version)")
        }
        // A command against the unchanged tool asks nothing more.
        let before = tool.calls().filter { $0 == "--version" }.count
        await controller.refreshNow()
        await controller.refreshNow()
        #expect(tool.calls().filter { $0 == "--version" }.count == before)
    }

    /// A tool at a later interface than the app's lacks nothing the app runs: no notice, every
    /// call runs, and an answer shaped like usage text is a rejection, never a mismatch.
    @Test @MainActor func aLaterToolIsNeverToldToUpdate() async throws {
        for later in ["1.4.0\ninterface 5", "1.3.0\ninterface 9999", "2.0.0\nInterface: 5"] {
            let tool = try FakeTool(
                version: later, body: "echo '\(FakeTool.rc1Usage)' >&2\nexit 1")
            try tool.status()
            let rejection = ToolRejection(tool: ToolVersion.parse(Self.output(later)))
            #expect(rejection.tool?.isCurrent == true, "\(later)")
            let controller = MenuController(
                context: tool.context, runner: tool.runner, clock: { Self.now })
            await controller.checkTool()
            #expect(controller.screen.notice == nil, "\(later)")
            await controller.refreshNow()
            #expect(controller.refreshState == .rejected(rejection), "\(later)")
            #expect(controller.screen.notice == nil, "\(later)")
            let vm = ManageViewModel(
                context: tool.context, runner: tool.runner, clock: { Self.now })
            #expect(vm.olderTool == nil && !vm.fableNeedsNewerTool, "\(later)")
            await vm.setShowFable(true)
            // The rejection's line, never the tool's text nor the fix for an out-of-date tool.
            #expect(vm.bar?.text == Self.rejectionText, "\(later)")
            #expect(vm.bar?.rejection == rejection, "\(later)")
            #expect(vm.bar?.text.contains("brew upgrade") == false, "\(later)")
            #expect(vm.olderTool == nil, "\(later)")
            #expect(tool.calls().contains("config set menu.showFable true"), "\(later)")
        }
    }

    /// A current or later tool's usage answer gives the rejection in each place that showed the
    /// tool's text: the menu's refresh error, the Manage accounts bar and the Fable setting's
    /// failure. Any other error of its own, a passed-through `Usage: claude` line included, still
    /// shows as the tool printed it, and an out-of-date tool still gets the notice's line.
    @Test @MainActor func aCurrentToolsUsageAnswerShowsTheRejectionAndItsOtherErrorsAsPrinted()
        async throws
    {
        let usage = [
            "echo '\(FakeTool.rc1Usage)' >&2\nexit 1",
            "printf '%s\\n' \"\(FakeTool.unknownVerb)\" >&2\nexit 64",
            "echo 'Usage: agent-balancer <subcommand>'\nexit 2",
        ]
        let own: [(body: String, line: String)] = [
            ("echo 'Error: Could not save that.' >&2\nexit 1", "Error: Could not save that."),
            (
                "printf '%s\\n' \"\(FakeTool.claudeUsage)\" >&2\nexit 1",
                "Usage: claude [options] [command] [prompt]"
            ),
        ]
        let versions = [FakeTool.older, FakeTool.current, FakeTool.later]
        for answer in versions {
            let version = try #require(ToolVersion.parse(Self.output(answer)))
            for body in usage + own.map(\.body) {
                let tool = try FakeTool(version: answer, body: body)
                try tool.status()
                let place = "\(answer) \(body)"
                let menu = MenuController(
                    context: tool.context, runner: tool.runner, clock: { Self.now })
                await menu.refreshNow()
                let vm = ManageViewModel(
                    context: tool.context, runner: tool.runner, clock: { Self.now })
                vm.windowOpened()
                // An out-of-date tool is not asked the setting, so a command it runs stands in.
                let fable = version.isCurrent
                if fable {
                    await vm.setShowFable(true)
                } else {
                    await vm.run(.setEndingSoon(label: "tok-ok", on: true))
                }
                if let line = own.first(where: { $0.body == body })?.line {
                    #expect(menu.refreshState == .failed(line), "\(place)")
                    #expect(vm.bar?.text == line && vm.bar?.rejection == nil, "\(place)")
                    if fable {
                        #expect(vm.fableError == line && vm.fableRejection == nil, "\(place)")
                    }
                } else if version.isCurrent {
                    let rejection = ToolRejection(tool: version)
                    #expect(menu.refreshState == .rejected(rejection), "\(place)")
                    #expect(vm.bar?.text == Self.rejectionText, "\(place)")
                    #expect(vm.bar?.rejection == rejection && vm.bar?.ok == false, "\(place)")
                    #expect(vm.fableError == Self.rejectionText, "\(place)")
                    #expect(vm.fableRejection == rejection, "\(place)")
                } else {
                    #expect(menu.refreshState == .failed(Self.mismatchText), "\(place)")
                    #expect(vm.bar?.text == Self.mismatchText && vm.bar?.rejection == nil)
                    #expect(menu.screen.notice == Self.notice, "\(place)")
                }
                // A current tool is never told to update, in either place.
                if version.isCurrent {
                    #expect(menu.screen.notice == nil && vm.olderTool == nil, "\(place)")
                    #expect(vm.bar?.text.contains("brew") == false, "\(place)")
                }
                vm.windowClosed()
            }
        }
    }

    /// The setting's rejection is the tool's own failure, not the mismatch's: a check that finds
    /// the tool current keeps it, and the next change or a reading at the asked value clears it.
    @Test @MainActor func aRejectionOfTheSettingStaysUntilTheNextChangeOrTheAskedValue()
        async throws
    {
        let usage = "echo '\(FakeTool.rc1Usage)' >&2\nexit 1"
        let tool = try FakeTool(version: FakeTool.current, body: usage)
        try tool.status()
        let runner = tool.runner
        let vm = ManageViewModel(context: tool.context, runner: runner, clock: { Self.now })
        vm.windowOpened()
        let rejection = ToolRejection(tool: ToolVersion(release: "1.3.0", interface: 5))
        await vm.setShowFable(true)
        #expect(vm.fableRejection == rejection && vm.fableError == Self.rejectionText)
        await Self.checkOffMain(runner)
        vm.statusMayHaveChanged()
        #expect(vm.fableRejection == rejection && vm.fableError == Self.rejectionText)
        // Another command's failure leaves it; only the setting's own change clears it.
        #expect(await vm.run(.setEndingSoon(label: "tok-ok", on: true)) == false)
        #expect(vm.fableRejection == rejection)
        try tool.install(version: FakeTool.current, body: FakeTool.fine)
        await vm.setShowFable(true)
        #expect(vm.fableRejection == nil && vm.fableError == nil)
        // Back again, then the file reads the asked value.
        try tool.install(version: FakeTool.current, body: usage)
        await vm.setShowFable(true)
        #expect(vm.fableRejection == rejection)
        try tool.status(
            ManageViewModelTests.accountsJson.replacingOccurrences(
                of: "\"banner\": null,",
                with: "\"banner\": null, \"settings\": { \"showFable\": true },"
            ))
        vm.statusMayHaveChanged()
        #expect(vm.showFable && vm.fableRejection == nil && vm.fableError == nil)
        vm.windowClosed()
    }

    /// Once the tool works again, any command that goes through ends the old refusal.
    @Test @MainActor func aCommandThatWorksEndsTheOldRejectionOfTheSetting() async throws {
        let usage = "echo '\(FakeTool.rc1Usage)' >&2\nexit 1"
        let tool = try FakeTool(version: FakeTool.current, body: usage)
        try tool.status()
        let vm = ManageViewModel(context: tool.context, runner: tool.runner, clock: { Self.now })
        vm.windowOpened()
        await vm.setShowFable(true)
        #expect(vm.fableRejection != nil && vm.fableError != nil)
        try tool.install(version: FakeTool.current, body: FakeTool.fine)
        #expect(await vm.run(.setEndingSoon(label: "tok-ok", on: true)) == true)
        #expect(vm.fableRejection == nil && vm.fableError == nil)
        vm.windowClosed()
    }

    /// Opening App Settings asks the model to drop a standing refusal. It touches nothing else:
    /// not the line of an ordinary failure, and not a model with no refusal.
    @Test @MainActor func clearingTheStandingRejectionDropsTheRefusalAndNothingElse() async throws {
        let usage = "echo '\(FakeTool.rc1Usage)' >&2\nexit 1"
        let tool = try FakeTool(version: FakeTool.current, body: usage)
        try tool.status()
        let vm = ManageViewModel(context: tool.context, runner: tool.runner, clock: { Self.now })
        vm.windowOpened()
        vm.clearStandingRejection()
        #expect(vm.fableRejection == nil && vm.fableError == nil)
        await vm.setShowFable(true)
        #expect(vm.fableRejection != nil && vm.fableError != nil)
        vm.clearStandingRejection()
        #expect(vm.fableRejection == nil && vm.fableError == nil)
        try tool.install(version: FakeTool.current, body: "echo 'disk full' >&2\nexit 1")
        await vm.setShowFable(true)
        let line = vm.fableError
        #expect(vm.fableRejection == nil && line != nil)
        vm.clearStandingRejection()
        #expect(vm.fableError == line)
        vm.windowClosed()
    }

    /// A change that fails with the tool's own error after an earlier command failed on the
    /// mismatch is not taken for the mismatch's, so its line stays once a check finds the tool
    /// current.
    @Test @MainActor func aToolsOwnErrorAfterAnEarlierMismatchStaysOnceTheToolIsCurrent()
        async throws
    {
        let tool = try FakeTool(version: nil, body: "echo '\(FakeTool.rc1Usage)' >&2\nexit 1")
        try tool.status()
        let runner = tool.runner
        let vm = ManageViewModel(context: tool.context, runner: runner, clock: { Self.now })
        vm.windowOpened()
        #expect(await vm.run(.setEndingSoon(label: "tok-ok", on: true)) == false)
        #expect(vm.bar?.text == Self.mismatchText)
        try tool.install(
            version: FakeTool.current, body: "echo 'Error: Could not save that.' >&2\nexit 1")
        await vm.setShowFable(true)
        #expect(vm.fableError == "Error: Could not save that.")
        await Self.checkOffMain(runner)
        vm.statusMayHaveChanged()
        #expect(vm.fableError == "Error: Could not save that.")
        vm.windowClosed()
    }

    @Test @MainActor func anOutOfDateToolsSignInCheckDoesNotRunButItsRefreshDoes() async throws {
        let tool = try FakeTool(version: FakeTool.older)
        try tool.status()
        let controller = MenuController(
            context: tool.context, runner: tool.runner, clock: { Self.now })
        await controller.checkSignInsIfDue()
        #expect(tool.calls() == ["--version"])
        await controller.refreshNow()
        #expect(tool.calls() == ["--version", "refresh"])
        #expect(controller.refreshState == .idle)
        // The check before those calls puts the notice on the screen.
        #expect(controller.screen.notice == Self.notice)
    }

    @Test @MainActor func aUsageAnswerToARefreshShowsThePlainMessage() async throws {
        let tool = try FakeTool(version: nil, body: "echo '\(FakeTool.rc1Usage)' >&2\nexit 2")
        try tool.status()
        let controller = MenuController(
            context: tool.context, runner: tool.runner, clock: { Self.now })
        await controller.refreshNow()
        #expect(controller.refreshState == .failed(Self.mismatchText))
        // Nothing named a release, so no notice claims a version.
        #expect(controller.screen.notice == nil)
    }

    @Test func theNoticeShowsOnlyForAToolThatIsFoundAndChangesNothingElse() throws {
        let older = ToolMismatch(tool: ToolVersion(release: "1.3.0", interface: nil))
        guard
            case .loaded(let snapshot) = StatusSnapshot.parse(
                Data(ManageViewModelTests.accountsJson.utf8))
        else {
            Issue.record("the status did not parse")
            return
        }
        var empty = snapshot
        empty.accounts = []
        let loads: [StatusLoad] = [
            .missing, .unreadable("x"), .newerSchema(9), .loaded(empty), .loaded(snapshot),
        ]
        for load in loads {
            for found in [true, false] {
                for config in [true, false] {
                    for refusal in [nil, "Refused x."] as [String?] {
                        for tool in [nil, older] as [ToolMismatch?] {
                            let inputs = MenuInputs(
                                configExists: config, cliFound: found, cliTried: ["/x"],
                                status: load, now: Self.now, backgroundMinutes: 60,
                                cliRefusal: refusal, olderTool: tool)
                            let place = "\(load) \(found) \(config) \(String(describing: refusal))"
                            var screen = MenuBuilder.screen(inputs)
                            let expected = found && tool != nil ? Self.notice : nil
                            #expect(screen.notice == expected, "\(place)")
                            var without = inputs
                            without.olderTool = nil
                            screen.notice = nil
                            #expect(screen == MenuBuilder.screen(without), "\(place)")
                        }
                    }
                }
            }
        }
    }

    // MARK: The Manage accounts window

    @Test @MainActor func anOutOfDateToolTurnsOffOnlyTheFableSetting() async throws {
        let tool = try FakeTool(version: FakeTool.older)
        try tool.status()
        let runner = tool.runner
        await Self.checkOffMain(runner)
        let vm = ManageViewModel(context: tool.context, runner: runner, clock: { Self.now })
        #expect(vm.olderTool == ToolMismatch(tool: ToolVersion(release: "1.3.0", interface: nil)))
        #expect(vm.olderTool.map { MenuBuilder.toolNotice($0) } == Self.notice)
        #expect(vm.fableNeedsNewerTool && vm.isOn && vm.canAct)
        // The setting does nothing while it is off: no command, no error of its own.
        let before = tool.calls()
        await vm.setShowFable(true)
        #expect(tool.calls() == before)
        #expect(vm.bar == nil && vm.fableError == nil)
        // Every change this tool knows runs; the setting, run anyway, and any other it is too old
        // for get the plain message.
        for command in Self.manageCommands(now: Self.now, label: "tok-ok") {
            let arguments = try #require(command.arguments(now: Self.now))
            let count = tool.calls().count
            let ok = await vm.run(command)
            let ran = Array(tool.calls().dropFirst(count))
            if Self.cameWith(arguments) > 1 {
                #expect(!ok && ran.isEmpty, "\(command)")
                #expect(vm.bar?.text == Self.mismatchText, "\(command)")
            } else {
                #expect(ok && ran == [arguments.joined(separator: " ")], "\(command)")
            }
            #expect(vm.olderTool.map { MenuBuilder.toolNotice($0) } == Self.notice, "\(command)")
        }
    }

    @Test @MainActor func aCurrentToolKeepsTheFableSettingOn() async throws {
        let tool = try FakeTool(version: FakeTool.current)
        try tool.status()
        let runner = tool.runner
        #expect(await Self.checkOffMain(runner) == ToolVersion(release: "1.3.0", interface: 5))
        let vm = ManageViewModel(context: tool.context, runner: runner, clock: { Self.now })
        #expect(vm.olderTool == nil && !vm.fableNeedsNewerTool)
        await vm.setShowFable(true)
        #expect(tool.calls() == ["--version", "config set menu.showFable true"])
        #expect(vm.bar?.ok == true)
    }

    /// The line under the setting goes, and the setting turns back on, once a check finds the
    /// tool current, whichever check that is: the window's own command or the menu's.
    @Test @MainActor func theWindowsNoticeGoesOnceTheToolIsCurrent() async throws {
        for byMenu in [false, true] {
            let tool = try FakeTool(version: FakeTool.older)
            try tool.status()
            let runner = tool.runner
            await Self.checkOffMain(runner)
            let vm = ManageViewModel(context: tool.context, runner: runner, clock: { Self.now })
            vm.windowOpened()
            #expect(vm.olderTool != nil && vm.fableNeedsNewerTool)
            try tool.install(version: FakeTool.current, body: FakeTool.fine)
            if byMenu {
                let menu = MenuController(
                    context: tool.context, runner: runner, clock: { Self.now })
                await menu.checkTool()
                vm.statusMayHaveChanged()
            } else {
                #expect(await vm.run(.setEndingSoon(label: "tok-ok", on: true)))
            }
            #expect(vm.olderTool == nil && !vm.fableNeedsNewerTool, "\(byMenu)")
            // And it comes back with a downgrade, on the same beat.
            try tool.install(version: FakeTool.older, body: FakeTool.fine)
            await Self.checkOffMain(runner)
            vm.statusMayHaveChanged()
            #expect(vm.olderTool != nil && vm.fableNeedsNewerTool, "\(byMenu)")
            vm.windowClosed()
        }
    }

    /// A change refused because the tool turned out of date after the window opened leaves its
    /// sentence under the setting only until a check finds the tool current. An error of the
    /// tool's own stays until the next change or a reading at the asked value.
    @Test @MainActor func aSentenceTheMismatchCausedGoesOnceTheToolIsCurrent() async throws {
        // Current when the window opened, out of date by the time of the click.
        let tool = try FakeTool(version: FakeTool.current)
        try tool.status()
        let runner = tool.runner
        await Self.checkOffMain(runner)
        let vm = ManageViewModel(context: tool.context, runner: runner, clock: { Self.now })
        vm.windowOpened()
        try tool.install(version: FakeTool.older, body: FakeTool.fine)
        await vm.setShowFable(true)
        #expect(vm.fableError == Self.mismatchText && vm.olderTool != nil)
        try tool.install(version: FakeTool.current, body: FakeTool.fine)
        await Self.checkOffMain(runner)
        vm.statusMayHaveChanged()
        #expect(vm.olderTool == nil && vm.fableError == nil)

        // A tool that names no release answers with its usage text: the sentence stays while the
        // tool is unjudged and goes once a check finds it current.
        let unjudged = try FakeTool(version: nil, body: "echo '\(FakeTool.rc1Usage)' >&2\nexit 1")
        try unjudged.status()
        let secondRunner = unjudged.runner
        let second = ManageViewModel(
            context: unjudged.context, runner: secondRunner, clock: { Self.now })
        second.windowOpened()
        await second.setShowFable(true)
        #expect(second.fableError == Self.mismatchText && second.olderTool == nil)
        second.statusMayHaveChanged()
        #expect(second.fableError == Self.mismatchText)
        try unjudged.install(version: FakeTool.current, body: FakeTool.fine)
        await Self.checkOffMain(secondRunner)
        second.statusMayHaveChanged()
        #expect(second.fableError == nil)

        // The tool's own error is not the mismatch's, so a current tool leaves it.
        let own = try FakeTool(
            version: FakeTool.current, body: "echo 'Error: Could not save that.' >&2\nexit 1")
        try own.status()
        let thirdRunner = own.runner
        let third = ManageViewModel(context: own.context, runner: thirdRunner, clock: { Self.now })
        third.windowOpened()
        await third.setShowFable(true)
        #expect(third.fableError == "Error: Could not save that.")
        await Self.checkOffMain(thirdRunner)
        third.statusMayHaveChanged()
        #expect(third.fableError == "Error: Could not save that.")
        for window in [vm, second, third] { window.windowClosed() }
    }

    @Test @MainActor func theWindowReadsTheMenusCheckThroughOneRunner() async throws {
        let tool = try FakeTool(version: FakeTool.older)
        try tool.status(Self.readStatus)
        let runner = tool.runner
        let menu = Self.menuWithoutFileReads(tool, runner: runner)
        let vm = ManageViewModel(context: tool.context, runner: runner, clock: { Self.now })
        #expect(vm.olderTool == nil)
        menu.start()
        let shown = await Self.waitFor(MainActorWait.ceiling) { menu.screen.notice != nil }
        menu.stop()
        #expect(shown)
        vm.windowOpened()
        #expect(vm.olderTool.map { MenuBuilder.toolNotice($0) } == Self.notice)
        #expect(vm.fableNeedsNewerTool)
        // The window ran nothing: the only calls are the menu's check.
        #expect(tool.calls().allSatisfy { $0 == "--version" })
        vm.windowClosed()
    }

    /// The reported case: the tool answered the Fable setting with its usage text. The window
    /// shows the plain message under the setting and in the bar, for that and every other change.
    @Test @MainActor func aUsageAnswerToAnyWindowCommandShowsThePlainMessage() async throws {
        let tool = try FakeTool(version: nil, body: "echo '\(FakeTool.rc1Usage)' >&2\nexit 1")
        try tool.status()
        let vm = ManageViewModel(context: tool.context, runner: tool.runner, clock: { Self.now })
        await vm.setShowFable(true)
        #expect(vm.fableError == Self.mismatchText)
        #expect(vm.bar?.text == Self.mismatchText && vm.bar?.ok == false)
        for command in Self.manageCommands(now: Self.now, label: "tok-ok") {
            #expect(await vm.run(command) == false, "\(command)")
            #expect(vm.bar?.text == Self.mismatchText, "\(command)")
            #expect(vm.bar?.text.contains("Usage") == false, "\(command)")
        }
        #expect(vm.olderTool == nil)
    }
}
