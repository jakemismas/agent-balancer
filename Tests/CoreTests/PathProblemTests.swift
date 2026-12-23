import Foundation
import Testing

@testable import Core

@Suite struct PathProblemTests {
    @Test func onlyAPathThatGoesNowhereOrIsNotAFileIsAPathProblem() {
        #expect(HookRecord.SettingsProblem.goesNowhere.isPathProblem)
        #expect(HookRecord.SettingsProblem.notAFile.isPathProblem)
        #expect(!HookRecord.SettingsProblem.notOpened.isPathProblem)
        #expect(!HookRecord.SettingsProblem.unreadable.isPathProblem)
        #expect(HookRecord.isPathProblem(kind: "goesNowhere"))
        #expect(HookRecord.isPathProblem(text: Messages.settingsNotAFile))
        #expect(HookRecord.isPathProblem(text: Messages.settingsLinkGoesNowhere))
        #expect(!HookRecord.isPathProblem(kind: nil))
        #expect(!HookRecord.isPathProblem(kind: "changed"))
        #expect(!HookRecord.isPathProblem(text: Messages.settingsUnreadable(file: "x")))
    }

    @Test func theNextStepNamesTheProgramThatDidNotStart() {
        let codex = Messages.couldNotStart("codex", path: "/x/codex", reason: "no")
        #expect(codex.contains("`codex --version`"))
        #expect(!codex.contains("claude"))
        let claude = Messages.couldNotStart("claude", path: "/x/claude", reason: "no")
        #expect(claude.contains("`claude update`"))
    }
}
