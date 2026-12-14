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

    @Test func errorTextPrefersAToolErrorsMessage() {
        struct Plain: LocalizedError { var errorDescription: String? { "plain text" } }
        #expect(ToolError.text(of: ToolError("tool text")) == "tool text")
        #expect(ToolError.text(of: Plain()) == "plain text")
    }

    @Test func aHeldPickLockGivesTheCallersOwnBusyText() throws {
        let t = try TestHome()
        let context = ToolContext(home: t.home, ambient: [:])
        let writer = NoFollowWriter(root: context.dataRoot)
        let held = try #require(
            try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.pickLockName, wait: 0))
        defer { held.release() }
        for busy in ["Another pick is running. Try again in a moment.", "pick busy"] {
            do {
                _ = try PickLock.take(context: context, wait: 0, busy: busy)
                Issue.record("the lock was taken while held")
            } catch {
                #expect(ToolError.text(of: error) == busy)
            }
        }
    }

    @Test func tokenAccountsGiveTheirOwnBusyTextWhileThePickLockIsHeld() throws {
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
            #expect(ToolError.text(of: error) == "Another pick is running. Try again in a moment.")
        }
    }

    @Test func theMenuNamesItsWindowsFromTheOneSetOfConstants() {
        #expect(WindowName.allModelsTitle == "All models")
        #expect(WindowName.fableTitle == "Fable")
        #expect(
            NextModel.picks(all: "a", fable: nil).rows.map(\.detail) == ["All models", "Fable"])
        #expect(
            NextModel.picks(all: "a", fable: "a").rows.map(\.detail) == ["All models and Fable"])
    }

    @Test func theFiveHourTitleIsOneConstantForTheMenuAndManage() {
        #expect(ManageBuilder.windowName(WindowName.fiveHour) == WindowName.fiveHourTitle)
        #expect(ManageBuilder.windowName(WindowName.sevenDay) == WindowName.sevenDayTitle)
        #expect(ManageBuilder.windowName(WindowName.fable) == WindowName.fableTitle)
        #expect(WindowName.fiveHourTitle == "5 hours")
    }
}
