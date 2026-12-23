import Foundation
import Testing

@testable import Core

/// The helpers that more than one reader or command shares, each checked once at its one home.
@Suite struct SharedHelperTests {
    @Test func oneParserReadsWholeAndFractionalSeconds() {
        let whole = SnapshotDates.parse("2027-01-07T02:29:01Z")
        let fraction = SnapshotDates.parse("2027-01-07T02:29:01.365Z")
        #expect(whole == Date(timeIntervalSince1970: 1_799_288_941))
        #expect(fraction.map { $0.timeIntervalSince1970.rounded(.down) } == 1_799_288_941)
        #expect(SnapshotDates.parse("2027-01-07") == nil)
        #expect(SnapshotDates.parse("later") == nil)
    }

    @Test func theNoticeReaderKeepsItsShapeCheck() {
        #expect(SignInNoticeRecord.parseEndsAt("2027-01-07T02:29:01Z") != nil)
        #expect(SignInNoticeRecord.parseEndsAt("2027-01-07T02:29:01Zjunk") == nil)
        #expect(SnapshotDates.parse("2027-01-07T02:29:01Zjunk") != nil)
    }

    @Test func percentHasOneDecimalAndASign() {
        #expect(Display.percent1(42.54) == "42.5%")
        #expect(Display.percent1(0) == "0.0%")
        #expect(Display.percent1(100) == "100.0%")
    }

    /// A value that rounds to zero shows as 0.0% from either side, a saved -0 included; one that
    /// rounds to a tenth below zero keeps its sign.
    @Test(arguments: [
        (-0.1, "-0.1%"), (-0.06, "-0.1%"), (-0.04, "0.0%"), (-0.0, "0.0%"), (0.0, "0.0%"),
        (0.04, "0.0%"), (0.06, "0.1%"),
    ])
    func percentNearZeroShowsNoNegativeZero(value: Double, shown: String) {
        #expect(Display.percent1(value) == shown)
    }

    @Test func errorTextPrefersAToolErrorsMessage() {
        struct Plain: LocalizedError { var errorDescription: String? { "plain text" } }
        #expect(ToolError.text(of: ToolError("tool text")) == "tool text")
        #expect(ToolError.text(of: Plain()) == "plain text")
    }

    @Test func aHeldPickLockGivesTheOneBusyText() throws {
        #expect(
            Messages.pickBusy
                == "pick busy: another command is picking or changing accounts. Try again in a moment."
        )
        let t = try TestHome()
        let context = ToolContext(home: t.home, ambient: [:])
        let writer = NoFollowWriter(root: context.dataRoot)
        let held = try #require(
            try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.pickLockName, wait: 0))
        defer { held.release() }
        do {
            _ = try PickLock.take(context: context, wait: 0)
            Issue.record("the lock was taken while held")
        } catch {
            #expect(ToolError.text(of: error) == Messages.pickBusy)
        }
    }

    @Test func tokenAccountsGiveTheOneBusyTextWhileThePickLockIsHeld() throws {
        let t = try TestHome()
        let context = ToolContext(home: t.home, ambient: [:])
        let writer = NoFollowWriter(root: context.dataRoot)
        let held = try #require(
            try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.pickLockName, wait: 0))
        defer { held.release() }
        do {
            _ = try TokenAccounts.takeLock(context, wait: 0)
            Issue.record("the lock was taken while held")
        } catch {
            #expect(ToolError.text(of: error) == Messages.pickBusy)
        }
    }

    @Test func theMenuNamesItsWindowsFromTheOneSetOfConstants() {
        #expect(WindowName.allModelsTitle == "All models")
        #expect(WindowName.fableTitle == "Fable")
        #expect(
            NextModel.picks(all: "a", fable: nil).rows.map(\.model) == ["All models", "Fable"])
        #expect(
            NextModel.picks(all: "a", fable: "a").rows.map(\.model) == ["All models and Fable"])
    }

    @Test func theNextLaunchRowSpeaksTheModelThenTheAccountPrefixThenTheName() {
        #expect(NextModel.accountPrefix == "Account:")
        let rows = NextModel.picks(all: "a", fable: nil).rows
        #expect(rows.map(\.spoken) == ["All models Account: a", "Fable No account has room"])
        #expect(
            NextModel.picks(all: "a", fable: "a").rows.map(\.spoken)
                == ["All models and Fable Account: a"])
        #expect(NextModel.picks(all: nil, fable: nil).rows.map(\.spoken) == ["No account has room"])
    }

    @Test func theFiveHourTitleIsOneConstantForTheMenuAndManage() {
        #expect(ManageBuilder.windowName(WindowName.fiveHour) == WindowName.fiveHourTitle)
        #expect(ManageBuilder.windowName(WindowName.sevenDay) == WindowName.sevenDayTitle)
        #expect(ManageBuilder.windowName(WindowName.fable) == WindowName.fableTitle)
        #expect(WindowName.fiveHourTitle == "5 hours")
    }

    @Test func theFirstLineIsTheFirstWithTextTrimmedWithTokensCut() {
        #expect(Display.firstLine("\n  Error: crashed  \nsecond line\n") == "Error: crashed")
        #expect(Display.firstLine("") == "")
        #expect(Display.firstLine(" \n\t\n") == "")
        for token in [Canaries.oauthRealShape(), Canaries.oauth(), Canaries.apiKey()] {
            let line = Display.firstLine("Could not save \(token).\nMore.")
            let cut = line == "Could not save \(Scrubber.redacted)."
            #expect(cut)
        }
    }

    /// The line is cut at 240 characters unless `whole`: one before the cut, at it and one past.
    @Test(arguments: [239, 240, 241])
    func theFirstLineIsCutAt240CharactersUnlessWhole(length: Int) {
        let line = String(repeating: "w", count: length)
        let shown = length > 240 ? String(repeating: "w", count: 240) + "..." : line
        #expect(Display.firstLine(line) == shown)
        #expect(Display.firstLine(line, whole: true) == line)
    }

    /// A first line as long as a run's whole output, 1 MiB, is cut in linear time: one long
    /// token-shaped run, a run of token prefixes, and nothing but line breaks.
    @Test func aOneMebibyteFirstLineIsCutInLinearTime() {
        let size = 1_048_576
        let run = String((0..<size).map { Character(Unicode.Scalar(UInt8(65 + $0 % 26))) })
        let prefixes = String(repeating: "sk-" + "ant-", count: size / 7)
        let breaks = String(repeating: "\n ", count: size / 2)
        let start = Date()
        let shown = [run, prefixes, breaks].map { Display.firstLine($0) }
        let seconds = Date().timeIntervalSince(start)
        #expect(seconds < 60, "\(seconds) s")
        let cut = shown == [Scrubber.redacted, Scrubber.redacted, ""]
        #expect(cut)
    }
}
