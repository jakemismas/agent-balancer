import Foundation
import Testing

@testable import Core

/// Claude Code's variable names are spelled in `ProtectedEnv` alone, and the other files use its
/// constants.
@Suite struct ClaudeEnvNamesTests {
    @Test func aLauncherUnsetsTheseNamesInThisOrder() {
        #expect(
            ProtectedEnv.baselineUnset == [
                "CLAUDE_CONFIG_DIR", "CLAUDE_CODE_" + "OAUTH_TOKEN", "ANTHROPIC_API_KEY",
                "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_USE_BEDROCK",
                "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY", "CLAUDE_CODE_USE_MANTLE",
                "CLAUDE_SECURESTORAGE_CONFIG_DIR", "CLAUDE_CODE_CUSTOM_OAUTH_URL",
                "CLAUDE_CODE_SIMPLE", "CLAUDE_CODE_SAFE_MODE", "CLAUDE_CODE_PERSONAL_HOOKS_OFF",
                "CLAUDE_CODE_RESTRICTED", "CLAUDE_CODE_RESTRICT_PERSONAL_CONFIG",
                "CLAUDE_CODE_MANAGED_SETTINGS_PATH", "CLAUDE_CODE_REMOTE_SETTINGS_PATH",
                "CLAUDE_CODE_MOCK_REMOTE_SETTINGS", "CLAUDE_JOB_DIR", "CLAUDE_PID",
            ])
    }

    @Test func theSessionNamesAreTheOnesTheOtherFilesUse() {
        #expect(ProtectedEnv.childSessionVariable == "CLAUDE_CODE_CHILD_SESSION")
        #expect(ProtectedEnv.codePrefix == "CLAUDE_CODE_")
        #expect(ProtectedEnv.jobDirVariable == "CLAUDE_JOB_DIR")
        #expect(ProtectedEnv.pidVariable == "CLAUDE_PID")
        #expect(
            ChildEnvironment.launchDropNames == [
                ProtectedEnv.jobDirVariable, ProtectedEnv.pidVariable,
            ])
        #expect(ChildEnvironment.launchPassCodeNames == [ProtectedEnv.childSessionVariable])
    }

    @Test func theChatShellCheckIsTrueExactlyWhenTheChildSessionNameIsPresent() {
        let home = FileManager.default.temporaryDirectory
        func inChat(_ ambient: [String: String]) -> Bool {
            ToolContext(home: home, ambient: ambient).inChatShell
        }
        #expect(inChat(["CLAUDE_CODE_CHILD_SESSION": "1"]))
        #expect(inChat(["CLAUDE_CODE_CHILD_SESSION": ""]))
        #expect(!inChat([:]))
        #expect(!inChat(["CLAUDE_CODE_CHILD_SESSIONS": "1"]))
        #expect(!inChat(["claude_code_child_session": "1"]))
        #expect(!inChat(["CLAUDE_CODE_": "1", "CLAUDE_JOB_DIR": "/j", "CLAUDE_PID": "1"]))
    }

    @Test func aLaunchDropsTheSessionNamesAndKeepsTheChatShellMarker() {
        #expect(ChildEnvironment.dropsForLaunch("CLAUDE_JOB_DIR"))
        #expect(ChildEnvironment.dropsForLaunch("CLAUDE_PID"))
        #expect(ChildEnvironment.dropsForLaunch("CLAUDE_CODE_ANY_OTHER"))
        #expect(!ChildEnvironment.dropsForLaunch("CLAUDE_CODE_CHILD_SESSION"))
        #expect(!ChildEnvironment.dropsForLaunch("CLAUDE_ROLE"))
    }
}
