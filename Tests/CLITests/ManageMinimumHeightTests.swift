import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// The Manage accounts content hosted at the window's own minimum size: the settings strip, with
/// the error line a failed change adds, and the footer stay inside it.
@MainActor
@Suite struct ManageMinimumHeightTests {
    static let minimum = ManageWindowView.minimumSize
    static let short = "Could not save that."
    static let twoLines = String(
        repeating: "The setting could not be written to the configuration file. ", count: 3)

    static func hosted(
        fableError: String?, bar: ManageBar? = nil, level: String? = nil
    ) throws -> NSHostingView<AnyView> {
        let text = FiveHourMeterLookTests.status([
            SignInRowLookTests.account(level: level, warning: level != nil)
        ])
        guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(text.utf8)) else {
            throw PNGPixels.Unreadable(description: "status did not parse")
        }
        let panel = ManageBuilder.panel(
            snapshot.accounts[0], settings: ManageSettings(), now: RenderScenes.now, checked: nil)
        let content = ManageContent(
            rows: snapshot.accounts.map { ManageBuilder.listRow($0, now: RenderScenes.now) },
            selection: "lab", panel: panel, notice: nil, bar: bar, offReason: nil, canAdd: true,
            removeEnabled: false, endsDate: .constant("2026-11-16"), actions: ManageActions(),
            showFable: false, fableError: fableError
        )
        .frame(width: minimum.width, alignment: .top)
        return NSHostingView(rootView: AnyView(content))
    }

    /// The height the content asks for at the window's minimum width.
    static func height(fableError: String?, bar: ManageBar? = nil, level: String? = nil) throws
        -> CGFloat
    {
        let host = try hosted(fableError: fableError, bar: bar, level: level)
        host.frame = NSRect(origin: .zero, size: minimum)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    @Test func theErrorLineWrapsToTwoLinesAtTheMinimumWidth() throws {
        let none = try Self.height(fableError: nil)
        let one = try Self.height(fableError: Self.short)
        let two = try Self.height(fableError: Self.twoLines)
        #expect(one > none, "\(none) \(one) \(two)")
        #expect(two - one >= 10, "the long error should take a second line: \(none) \(one) \(two)")
    }

    @Test(arguments: [0, 1, 2])
    func theFooterStaysInsideTheMinimumWindow(lines: Int) throws {
        let error = [nil, Self.short, Self.twoLines][lines]
        let h = try Self.height(fableError: error)
        #expect(h <= Self.minimum.height, "\(h)")
    }

    @Test func aLongestFailureInBothTheStripAndTheFooterStaysInside() throws {
        let long = String(
            repeating: "The setting could not be written to the configuration file. ", count: 4
        )
        let text = String(long.prefix(240))
        let bar = ManageBar(
            command: "agent-balancer config set menu.showFable true", ok: false, text: text,
            at: RenderScenes.now)
        let h = try Self.height(fableError: text, bar: bar)
        #expect(h <= Self.minimum.height, "\(h)")
    }

    /// Short words wrap the footer to three lines where long ones need two.
    static let shortWords = String(String(repeating: "abcdefghi ", count: 24).prefix(240))

    @Test func shortWordsInBothTheStripAndTheFooterStayInside() throws {
        let bar = ManageBar(
            command: "agent-balancer config set menu.showFable true", ok: false,
            text: Self.shortWords, at: RenderScenes.now)
        let h = try Self.height(fableError: Self.shortWords, bar: bar)
        #expect(h + 4 <= Self.minimum.height, "\(h)")
        // The footer shows all three lines of the longest text, so none of it is cut off.
        let twoLineText = ManageBar(
            command: bar.command, ok: false, text: String(Self.shortWords.prefix(120)),
            at: RenderScenes.now)
        #expect(
            try Self.height(fableError: nil, bar: bar)
                - Self.height(fableError: nil, bar: twoLineText) >= 10)
    }

    @Test func theStripsErrorStaysBoundedWhateverItsLength() throws {
        let huge = String(repeating: "abcdefghi ", count: 200)
        let h = try Self.height(fableError: huge)
        #expect(h <= Self.minimum.height, "\(h)")
    }

    /// A remove stop names commands the person must run, so the footer draws it whole.
    @Test func aLongRemoveStopIsDrawnWholeInTheFooter() throws {
        let stop =
            "Nothing was removed: lab still has a live link and two running sessions. "
            + String(
                repeating: "Close every session that uses it and wait for them to end. ", count: 12)
            + "Then run `agent-balancer unlink lab` and, once that finishes, run "
            + "`agent-balancer remove lab --confirm-last-step`."
        #expect(stop.count > 800)
        func bar(_ text: String) -> ManageBar {
            ManageBar(
                command: "agent-balancer remove lab", ok: false, text: text, at: RenderScenes.now)
        }
        let three = try Self.height(fableError: nil, bar: bar(Self.shortWords))
        let whole = try Self.height(fableError: nil, bar: bar(stop))
        // Nine lines or so at this width: well past the three a line limit would allow.
        #expect(whole - three >= 60, "\(three) \(whole)")
        // The last command is part of the text the view is given, without a cut.
        #expect(stop.hasSuffix("`agent-balancer remove lab --confirm-last-step`."))
        let content = ColorSchemeTests.folded(
            try AppSurfaceTests.source("Manage/ManageContent.swift"))
        let footer = try #require(
            AppSurfaceTests.block(
                after: "private var footer: some View", in: content))
        #expect(!footer.contains("lineLimit(3)") && !footer.contains(".lineLimit(2)"))
    }

    @Test func aFailedLastChangeWithTheStripAndAnErrorStaysInsideToo() throws {
        let bar = ManageBar(
            command: "agent-balancer config set menu.showFable true", ok: false,
            text: "Could not save that.", at: RenderScenes.now)
        let h = try Self.height(fableError: Self.twoLines, bar: bar)
        #expect(h <= Self.minimum.height, "\(h)")
    }

    @Test func theWindowTakesItsMinimumFromThatSize() throws {
        let window = ColorSchemeTests.folded(
            try AppSurfaceTests.source("Manage/ManageWindow.swift"))
        #expect(
            window.contains(
                ".frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)"))
    }
}
