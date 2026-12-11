import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// The setup draws as a guide, not an error: no status mark and no error or warning color in
/// either appearance; its title as a header, the one step, and `agent-balancer init` with its Copy
/// button, each read by VoiceOver on its own.
@MainActor
@Suite struct SetupChecklistViewTests {
    static let modes: [(String, ColorScheme)] = [("light", .light), ("dark", .dark)]

    /// The view at the menu's width, drawn at 2x with no window.
    static func picture<Content: View>(_ content: Content, _ scheme: ColorScheme) throws
        -> PNGPixels
    {
        let view = content.frame(width: MenuMetrics.width - 2 * MenuMetrics.margin)
            .padding(MenuMetrics.margin).environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return try PNGPixels(try #require(renderer.cgImage))
    }

    static func picture(_ list: SetupChecklist, _ scheme: ColorScheme) throws -> PNGPixels {
        try picture(
            SetupChecklistView(model: list, palette: Palette.of(scheme), copy: { _ in }), scheme)
    }

    /// Pixels in an error or warning hue: red or amber with a visible tint.
    static func alarmPixels(_ picture: PNGPixels) -> Int {
        picture.colors(withChromaOf: 0.3).filter {
            $0.hue <= 10 || $0.hue >= 350 || (35...50).contains($0.hue)
        }.count
    }

    @Test func theCheckSeesTheErrorAndWarningMarks() throws {
        for (mode, scheme) in Self.modes {
            let tokens = try ColorSchemeTests.palette(mode)
            for (kind, token) in [(StatusMark.Kind.error, "crit"), (.warning, "warn")] {
                let mark = try Self.picture(
                    StatusMark(kind: kind, palette: Palette.of(scheme)), scheme)
                let color = try ColorSchemeTests.token(tokens, token, mode)
                #expect(Self.alarmPixels(mark) > 0, "\(mode) \(kind)")
                #expect(mark.strongest(color) > 0.9, "\(mode) \(kind)")
            }
        }
    }

    @Test func theSetupDrawsNoErrorOrWarningColor() throws {
        for (mode, scheme) in Self.modes {
            let tokens = try ColorSchemeTests.palette(mode)
            let picture = try Self.picture(SetupChecklist.first, scheme)
            #expect(Self.alarmPixels(picture) == 0, "\(mode)")
            for token in ["crit", "warn"] {
                let color = try ColorSchemeTests.token(tokens, token, mode)
                #expect(picture.strongest(color) < 0.2, "\(mode) \(token)")
            }
        }
    }

    /// The title, the step and the command, in that order, and one outlined Copy button that
    /// copies the command through the view's copy and says what it does.
    @Test func theSetupShowsItsStepAndItsCommandWithItsCopyButton() throws {
        var copied: [String] = []
        let view = SetupChecklistView(
            model: SetupChecklist.first, palette: .light, copy: { copied.append($0) })
        #expect(
            ViewTree.texts(in: view.body) == [
                "Register the signed-in account", "agent-balancer init",
            ])
        let header = try #require(ViewTree.all(SectionHeader.self, in: view.body).first)
        #expect(header.title == "Set up agent-balancer")
        let chips = ViewTree.all(CopyChip.self, in: view.body)
        #expect(chips.count == 1)
        let chip = try #require(chips.first)
        #expect(chip.text == "agent-balancer init" && chip.what == "command" && chip.outlined)
        #expect(chip.spoken == "Copy the command that registers the signed-in account")
        chip.copy(chip.text)
        #expect(copied == ["agent-balancer init"])
    }

    /// VoiceOver reads the header as a header, then the step, the command and the Copy button
    /// each on its own: the view merges nothing, so the button stays reachable.
    @Test func voiceOverReadsTheHeaderThenEachLineOnItsOwn() throws {
        let view = ColorSchemeTests.folded(try AppSurfaceTests.source("SetupChecklistView.swift"))
        #expect(view.contains("SectionHeader(title: SetupChecklist.title)"))
        #expect(!view.contains("accessibilityElement") && !view.contains("accessibilityHidden"))
        let panel = ColorSchemeTests.folded(try AppSurfaceTests.source("PanelView.swift"))
        let header = try #require(AppSurfaceTests.block(after: "struct SectionHeader", in: panel))
        #expect(header.contains(".accessibilityAddTraits(.isHeader)"))
        // No step numbers or ticks remain: there is one step, and it never shows done.
        for word in ["StepMarker(", "step.done", "Step "] {
            #expect(!view.contains(word), "\(word)")
        }
    }

    @Test func theSourceNamesNoStatusMarkAndNoErrorOrWarningColor() throws {
        let view = try AppSurfaceTests.source("SetupChecklistView.swift")
        let banned = [
            "StatusMark", ".crit", ".warn", "systemRed", "systemOrange", "systemYellow", ".red",
            ".orange", ".yellow", "exclamationmark", "xmark", "dangerInk", ".danger", "Color(",
            ".background(", ".fill(", ".tint(",
        ]
        for word in banned { #expect(!view.contains(word), "\(word)") }
    }
}
