import AppKit
import SwiftUI
import Testing

@testable import AgentBalancerBar
@testable import Core

/// The Manage accounts content hosted at the window's own minimum size: the footer, with the
/// failure of the last change, and the off line stay inside it. The settings strip that used to
/// sit above the footer is gone to App Settings, whose own error lines AppSettingsTests checks.
@MainActor
@Suite struct ManageMinimumHeightTests {
    static let minimum = ManageWindowView.minimumSize

    static func hosted(bar: ManageBar? = nil, level: String? = nil, offReason: String? = nil)
        throws -> NSHostingView<AnyView>
    {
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
            selection: "lab", panel: panel, notice: nil, bar: bar, offReason: offReason,
            canAdd: true, removeEnabled: false, endsDate: .constant("2026-11-16"),
            actions: ManageActions()
        )
        .frame(width: minimum.width, alignment: .top)
        return NSHostingView(rootView: AnyView(content))
    }

    /// The height the content asks for at the window's minimum width.
    static func height(bar: ManageBar? = nil, level: String? = nil, offReason: String? = nil)
        throws -> CGFloat
    {
        let host = try hosted(bar: bar, level: level, offReason: offReason)
        host.frame = NSRect(origin: .zero, size: minimum)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    static func failed(_ text: String) -> ManageBar {
        ManageBar(
            command: "agent-balancer config set lab ends none", ok: false, text: text,
            at: RenderScenes.now)
    }

    /// Short words wrap the footer to three lines where long ones need two.
    static let shortWords = String(String(repeating: "abcdefghi ", count: 24).prefix(240))

    @Test(arguments: [0, 1, 2, 3])
    func theFooterStaysInsideTheMinimumWindow(lines: Int) throws {
        let bars: [ManageBar?] = [
            nil, Self.failed("Could not save that."),
            Self.failed(String(Self.shortWords.prefix(120))),
            Self.failed(Self.shortWords),
        ]
        let h = try Self.height(bar: bars[lines])
        #expect(h <= Self.minimum.height, "\(h)")
    }

    /// The longest failure the bar keeps, in short words, with the off line above the body, still
    /// leaves the minimum some room, and the footer shows its three lines whole.
    @Test func aThreeLineFailureAndTheOffLineStayInside() throws {
        let three = try Self.height(bar: Self.failed(Self.shortWords))
        let off = try Self.height(
            bar: Self.failed(Self.shortWords), offReason: ManageViewModel.chatShellOffReason)
        #expect(off > three, "\(three) \(off)")
        #expect(off + 4 <= Self.minimum.height, "\(off)")
        // The text the app shows for a chat shell is the one measured, with its way out.
        #expect(ManageViewModel.chatShellOffReason.hasSuffix("open it again from Applications."))
        let two = try Self.height(bar: Self.failed(String(Self.shortWords.prefix(120))))
        #expect(three - two >= 10, "\(two) \(three)")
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
        let three = try Self.height(bar: bar(Self.shortWords))
        let whole = try Self.height(bar: bar(stop))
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

    /// The text a remove that stopped after deleting the token file ends with, about 600
    /// characters, wraps to as many lines as it needs at the minimum width and stays inside it.
    @Test func aRemoveStopOfSixHundredCharactersIsDrawnWholeInsideTheMinimum() throws {
        let stop =
            TokenAccounts.stoppedText(
                label: "pool-a", tokenFile: true, account: true, once: "the lease file can be saved"
            )
            + " "
            + TokenAccounts.leasesNotDroppedText(
                label: "pool-a", tokenFile: true, account: true, leaseMinutes: 10)
            + " " + OwnList.each
        #expect((550...750).contains(stop.count), "\(stop.count)")
        func bar(_ text: String) -> ManageBar {
            ManageBar(
                command: "agent-balancer remove pool-a", ok: false, text: text, at: RenderScenes.now
            )
        }
        let three = try Self.height(bar: bar(Self.shortWords))
        let whole = try Self.height(bar: bar(stop))
        // Two lines or more past the three that a line limit would allow, and still inside.
        #expect(whole - three >= 20, "\(three) \(whole)")
        #expect(whole <= Self.minimum.height, "\(whole)")
    }

    /// The window keeps the size it had with the settings strip: the body has that room now.
    @Test func theWindowTakesItsMinimumFromThatSize() throws {
        let window = ColorSchemeTests.folded(
            try AppSurfaceTests.source("Manage/ManageWindow.swift"))
        #expect(
            window.contains(
                ".frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)"))
        #expect(Self.minimum == CGSize(width: 648, height: 485))
        let content = try AppSurfaceTests.source("Manage/ManageContent.swift")
        #expect(!content.contains("settingsStrip") && !content.contains("Toggle("))
    }

    /// A long refusal that names every live session takes nine lines; the list and the details
    /// give way, so the window's smallest size still holds the whole footer.
    @Test func theSmallestWindowHoldsALongStop() throws {
        let text = String(
            repeating: "Close the chat on spare-account and wait for it to end. ", count: 16)
        #expect(text.count >= 880)
        let bar = ManageBar(
            command: "agent-balancer remove lab", ok: false, text: text, at: RenderScenes.now)
        let host = try Self.hosted(bar: bar)
        let fit = NSHostingController(rootView: host.rootView).sizeThatFits(
            in: CGSize(width: Self.minimum.width, height: Self.minimum.height))
        #expect(fit.height <= Self.minimum.height, "\(fit.height)")
    }
}
