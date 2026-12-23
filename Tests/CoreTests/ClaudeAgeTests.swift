import Testing

@testable import Core

/// What `doctor` says about the version line of `claude --version`, by the oldest version that
/// works for the accounts in the config.
@Suite struct ClaudeAgeTests {
    func problem(_ line: String, safeMode: Bool, folder: Bool) -> String? {
        ClaudeAge.problem(versionLine: line, safeMode: safeMode, hasFolderAccount: folder)
    }

    @Test func aVersionBelowTheProbeFloorFailsInSafeModeWithoutAFolderAccount() {
        #expect(
            problem("2.1.168 (Claude Code)", safeMode: true, folder: false)
                == Messages.doctorClaudeTooOld(version: "2.1.168", oldest: "2.1.169"))
    }

    @Test func theProbeFloorItselfPasses() {
        #expect(problem("2.1.169 (Claude Code)", safeMode: true, folder: false) == nil)
    }

    @Test func aFolderAccountRaisesTheFloorEvenAboveTheProbeFloor() {
        #expect(
            problem("2.1.267 (Claude Code)", safeMode: true, folder: true)
                == Messages.doctorClaudeTooOld(version: "2.1.267", oldest: "2.1.268"))
        #expect(
            problem("2.1.267 (Claude Code)", safeMode: false, folder: true)
                == Messages.doctorClaudeTooOld(version: "2.1.267", oldest: "2.1.268"))
        #expect(problem("2.1.268 (Claude Code)", safeMode: true, folder: true) == nil)
    }

    @Test func anUnreadableLineIsNotAProblem() {
        #expect(problem("unknown", safeMode: true, folder: true) == nil)
        #expect(problem("", safeMode: true, folder: false) == nil)
    }

    @Test func withoutSafeModeAndWithoutAFolderAccountNoVersionIsTooOld() {
        #expect(problem("2.0.1 (Claude Code)", safeMode: false, folder: false) == nil)
    }
}
