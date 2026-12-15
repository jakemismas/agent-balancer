import Foundation
import Testing

@testable import Core

/// The rules for giving a session the terminal, with every terminal and signal call stood in for, so no test
/// changes the test process's own terminal or signal handling.
@Suite struct TerminalForegroundTests {
    /// What the stand-in calls saw, in order.
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String] = []

        func add(_ entry: String) {
            lock.lock()
            entries.append(entry)
            lock.unlock()
        }

        var all: [String] {
            lock.lock()
            defer { lock.unlock() }
            return entries
        }
    }

    static let tool: pid_t = 500
    static let session: pid_t = 900
    static let shell: pid_t = 300

    /// Calls for a terminal whose foreground group is `foreground` before the session has it and
    /// `after` once the session ends.
    func calls(
        _ log: Log, terminal: Bool = true, foreground: pid_t = Self.tool,
        after: pid_t = Self.session,
        group: pid_t = Self.session, alive: Set<pid_t> = [Self.tool, Self.shell],
        setWorks: Bool = true
    ) -> TerminalForeground.Calls {
        let handed = Log()
        return TerminalForeground.Calls(
            isTerminal: { terminal },
            foreground: { handed.all.isEmpty ? foreground : after },
            ownGroup: { Self.tool },
            groupOf: { _ in group },
            alive: { alive.contains($0) },
            setForeground: {
                log.add("set \($0)")
                if setWorks { handed.add("set") }
                return setWorks
            },
            resume: { log.add("continue \($0)") },
            holdSignals: {
                log.add("hold")
                return [SIGINT, SIGTERM, SIGHUP]
            },
            releaseSignals: { log.add("release \($0.count)") })
    }

    @Test func theSessionGetsTheTerminalIsContinuedAndTheToolTakesItBack() throws {
        let log = Log()
        let foreground = try #require(
            TerminalForeground.begin(session: Self.session, calls: calls(log)))
        #expect(log.all == ["hold", "set 900", "continue 900"])
        foreground.end()
        #expect(log.all == ["hold", "set 900", "continue 900", "set 500", "release 3"])
    }

    @Test func nothingChangesWithoutATerminal() {
        let log = Log()
        #expect(
            TerminalForeground.begin(session: Self.session, calls: calls(log, terminal: false))
                == nil)
        #expect(log.all.isEmpty)
    }

    @Test func nothingChangesWhenTheToolIsNotTheForegroundJob() {
        // Another job holds the terminal, or the terminal is not the tool's own (-1).
        for foreground in [Self.shell, Self.session, -1] {
            let log = Log()
            let result = TerminalForeground.begin(
                session: Self.session, calls: calls(log, foreground: foreground))
            #expect(result == nil, "\(foreground)")
            #expect(log.all.isEmpty, "\(foreground)")
        }
    }

    @Test func nothingChangesWhenTheSessionIsNotTheLeaderOfItsOwnGroup() {
        // Its group is the tool's, another one, or it could not be read.
        for group in [Self.tool, Self.shell, -1] {
            let log = Log()
            #expect(
                TerminalForeground.begin(session: Self.session, calls: calls(log, group: group))
                    == nil, "\(group)")
            #expect(log.all.isEmpty, "\(group)")
        }
        let log = Log()
        #expect(
            TerminalForeground.begin(session: Self.tool, calls: calls(log, group: Self.tool)) == nil
        )
        #expect(log.all.isEmpty)
    }

    @Test func aTerminalThatRefusesTheSessionLeavesTheStartAsItWas() {
        let log = Log()
        #expect(
            TerminalForeground.begin(session: Self.session, calls: calls(log, setWorks: false))
                == nil)
        // The signals go back and the session is not continued.
        #expect(log.all == ["hold", "set 900", "release 3"])
    }

    @Test func theToolTakesBackATerminalTheEndedSessionLeftOrNoGroupHolds() throws {
        // The session's group, a group with nobody left in it, no foreground group, a failed read.
        for after in [Self.session, 100_000, -1] {
            let log = Log()
            let foreground = try #require(
                TerminalForeground.begin(session: Self.session, calls: calls(log, after: after)))
            foreground.end()
            #expect(log.all.suffix(2) == ["set 500", "release 3"], "\(after)")
        }
    }

    @Test func theToolNeverTakesTheTerminalFromAnotherLiveGroupOrTwice() throws {
        // The shell took it back, or the tool's group holds it already.
        for after in [Self.shell, Self.tool] {
            let log = Log()
            let foreground = try #require(
                TerminalForeground.begin(session: Self.session, calls: calls(log, after: after)))
            foreground.end()
            #expect(log.all == ["hold", "set 900", "continue 900", "release 3"], "\(after)")
        }
    }

    @Test func theToolsOwnEndingSignalsAreInterruptTerminateAndHangup() {
        #expect(TerminalForeground.endingSignals == [SIGINT, SIGTERM, SIGHUP])
    }
}
