import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// The sign-in warning, the five-hour hint and the Fable setting as drawn: the mark follows the
/// level, each line is spoken once, the marks and text hold their floors, and the rows grow by
/// the lines they gain.
@Suite struct SignInRowLookTests {
    static func account(
        level: String?, stale: Bool = false, suggestion: Bool = false, warning: Bool = true,
        command: String = "claude auth login"
    ) -> String {
        let sign =
            level.map {
                """
                "signIn": { "endsAt": "2027-01-04T00:00:00Z", "latestEndsAt": null,
                  "endsSource": "auth-text", "level": "\($0)", "command": "\(command)" },
                """
            } ?? ""
        let warn =
            warning
            ? #""warnings": [ { "code": "login_expiring", "text": "Login expires Jan 3." } ],"# : ""
        let hint =
            suggestion
            ? """
            "fiveHourSuggestion": { "since": "2026-11-20T10:00:00Z",
              "command": "agent-balancer config set lab no-limit five_hour" },
            """ : ""
        return """
            { "label": "lab", "email": "lab@example.com", "role": "pool", "state": "ok",
              \(sign) \(warn) \(hint)
              "weekly": { "usedPercent": 41, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe" },
              "readingsAge": \(stale ? 20000 : 60), "inUse": { "count": 0, "sessions": [] } }
            """
    }

    @MainActor static func row(_ account: String) throws -> RowModel {
        try #require(
            try FiveHourMeterLookTests.models(FiveHourMeterLookTests.status([account])).first)
    }

    @MainActor static func picture(
        _ model: RowModel, _ scheme: ColorScheme, stepsOpen: Bool = false
    ) throws -> PNGPixels {
        let view = RowView(
            model: model, palette: Palette.of(scheme), copy: { _ in }, stepsOpen: stepsOpen
        )
        .frame(width: MenuMetrics.width - 28).padding(14).environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return try PNGPixels(try #require(renderer.cgImage))
    }

    @MainActor static func height(_ model: RowModel, stepsOpen: Bool = false) -> Int {
        let view = RowView(
            model: model, palette: Palette.of(.light), copy: { _ in }, stepsOpen: stepsOpen
        )
        .frame(width: MenuMetrics.width - 28)
        return Int(NSHostingView(rootView: view).fittingSize.height)
    }

    @MainActor @Test func eachLevelHasItsOwnMarkAndASpokenMeaning() {
        #expect(SignInNoteView.mark(for: .notice) == nil)
        #expect(SignInNoteView.mark(for: .warning) == .warning)
        #expect(SignInNoteView.mark(for: .error) == .error)
        #expect(StatusMark.Kind.warning.symbol == "exclamationmark.triangle.fill")
        #expect(StatusMark.Kind.error.symbol == "exclamationmark.octagon.fill")
        #expect(SignInNoteView.mark(for: .warning)?.spoken == "warning")
        #expect(SignInNoteView.mark(for: .error)?.spoken == "error")
    }

    /// A notice draws no mark; a warning draws the triangle in the warning color; an error draws
    /// the octagon in the critical color; fresh or stale, light or dark, at full strength.
    @MainActor @Test func theMarkInTheRowFollowsTheLevelInBothAppearancesFreshAndStale() throws {
        for (mode, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let tokens = try ColorSchemeTests.palette(mode)
            let warn = try ColorSchemeTests.token(tokens, "warn", mode)
            let crit = try ColorSchemeTests.token(tokens, "crit", mode)
            for stale in [false, true] {
                for level in ["ok", "notice", "warning", "error"] {
                    let model = try Self.row(Self.account(level: level, stale: stale))
                    let picture = try Self.picture(model, scheme)
                    let what = "\(mode) \(level) \(stale ? "stale" : "fresh")"
                    let hasWarn = picture.box(of: warn, from: 0) != nil
                    let hasCrit = picture.box(of: crit, from: 0) != nil
                    // A stale row has its own "Last read" warning, which draws the triangle too.
                    if !stale { #expect(hasWarn == (level == "warning"), Comment(rawValue: what)) }
                    #expect(hasCrit == (level == "error"), Comment(rawValue: what))
                    if hasWarn { #expect(picture.strongest(warn) >= 0.99, Comment(rawValue: what)) }
                    if hasCrit { #expect(picture.strongest(crit) >= 0.99, Comment(rawValue: what)) }
                }
            }
        }
    }

    @MainActor @Test func theMarksHoldThe3To1FloorOnEveryMeasuredSurface() throws {
        for mode in ["light", "dark"] {
            let tokens = try ColorSchemeTests.palette(mode)
            for name in ["warn", "crit"] {
                let color = try ColorSchemeTests.token(tokens, name, mode)
                for surface in try LookContrastTests.allSurfaces(mode) {
                    let ratio = RGBA.contrast(color.over(surface.color), surface.color)
                    #expect(
                        ratio >= 3 * LookContrastTests.headroom,
                        "\(mode) \(name) over \(surface.name): \(ratio)")
                }
            }
        }
        // The note's words take the secondary label color, as every other note does.
        let row = try AppSurfaceTests.source("RowView.swift")
        let note = try #require(
            AppSurfaceTests.block(after: "struct SignInNoteView: View", in: row))
        #expect(
            ColorSchemeTests.folded(note).contains(
                "Text(model.text).font(.ui(10.5)).foregroundStyle(palette.text2)"))
    }

    @MainActor @Test func theSignInLineIsSpokenOnceAndItsStepsHideBehindOneButton() throws {
        let row = try AppSurfaceTests.source("RowView.swift")
        let note = try #require(
            AppSurfaceTests.block(after: "struct SignInNoteView: View", in: row))
        let folded = ColorSchemeTests.folded(note)
        #expect(folded.contains(".accessibilityElement(children: .combine)"))
        #expect(!folded.contains("accessibilityHidden"))
        #expect(folded.components(separatedBy: "StatusMark(").count - 1 == 1)
        #expect(folded.components(separatedBy: "Text(model.text)").count - 1 == 1)
        // The mark speaks its meaning, never silently (the words say "expires", not the level).
        #expect(!folded.contains("spoken: false"))
    }

    @MainActor @Test func aRowGrowsByTheNoteTheStepsAndTheHint() throws {
        let plain = Self.height(try Self.row(Self.account(level: nil, warning: false)))
        for level in ["notice", "warning", "error"] {
            let model = try Self.row(Self.account(level: level))
            let note = Self.height(model)
            let open = Self.height(model, stepsOpen: true)
            #expect(note > plain && note - plain <= 40, "\(level) note \(note - plain)")
            #expect(open - note >= 50 && open - note <= 110, "\(level) steps \(open - note)")
        }
        let hinted = Self.height(
            try Self.row(Self.account(level: nil, suggestion: true, warning: false)))
        #expect(hinted > plain && hinted - plain <= 40, "hint \(hinted - plain)")
    }

    @MainActor @Test func aSignInNoteWithNoCommandOffersNoStepsButton() throws {
        let model = try Self.row(Self.account(level: "warning", command: "rm -rf /"))
        #expect(model.signIn?.steps.command == nil)
        let note = Self.height(model)
        let open = Self.height(model, stepsOpen: true)
        #expect(open == note)
    }

    @MainActor @Test func theHintDrawsItsLineAndItsCopyButtonThroughTheCopySeam() throws {
        let row = try AppSurfaceTests.source("RowView.swift")
        let folded = ColorSchemeTests.folded(row)
        #expect(
            folded.contains(
                "CopyChip(text: hint.command, what: \"command\", copy: copy, outlined: true)"))
        #expect(folded.contains("Text(hint.rowText)"))
        let model = try Self.row(Self.account(level: nil, suggestion: true, warning: false))
        #expect(model.fiveHourHint?.rowText == "No 5-hour limit seen since Nov 20")
    }

    // MARK: Manage accounts

    @MainActor static func panel(_ account: String) throws -> ManagePanel {
        let text = FiveHourMeterLookTests.status([account])
        guard case .loaded(let s) = StatusSnapshot.parse(Data(text.utf8)) else {
            throw PNGPixels.Unreadable(description: "status did not parse")
        }
        return ManageBuilder.panel(
            s.accounts[0], settings: ManageSettings(), now: RenderScenes.now, checked: nil)
    }

    @MainActor static func manage(
        _ account: String, showFable: Bool = false, fableError: String? = nil,
        scheme: ColorScheme = .light
    ) throws -> PNGPixels {
        let snapshot = try #require(
            { () -> StatusSnapshot? in
                let text = FiveHourMeterLookTests.status([account])
                guard case .loaded(let s) = StatusSnapshot.parse(Data(text.utf8)) else {
                    return nil
                }
                return s
            }())
        let panel = ManageBuilder.panel(
            snapshot.accounts[0], settings: ManageSettings(), now: RenderScenes.now, checked: nil)
        let view = ManageContent(
            rows: snapshot.accounts.map { ManageBuilder.listRow($0, now: RenderScenes.now) },
            selection: "lab", panel: panel, notice: nil, bar: nil, offReason: nil, canAdd: true,
            removeEnabled: false, endsDate: .constant("2026-11-16"), actions: ManageActions(),
            showFable: showFable, fableError: fableError
        )
        .frame(width: 648).environment(\.flatMaterials, true).environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return try PNGPixels(try #require(renderer.cgImage))
    }

    @MainActor @Test func theManageWindowShowsTheWarningMarkByLevel() throws {
        let tokens = try ColorSchemeTests.palette("light")
        let warn = try ColorSchemeTests.token(tokens, "warn", "light")
        let none = try Self.manage(Self.account(level: nil, warning: false))
        #expect(none.box(of: warn, from: 0) == nil)
        let warning = try Self.manage(Self.account(level: "warning"))
        #expect(warning.box(of: warn, from: 0) != nil)
        let notice = try Self.manage(Self.account(level: "notice"))
        #expect(notice.box(of: warn, from: 0) == nil)
        let level = try #require(
            try Self.panel(Self.account(level: "error")).expiring?.level)
        #expect(level == .error)
        // The setting's line is in the window whatever the account.
        #expect(
            ColorSchemeTests.folded(try AppSurfaceTests.source("Manage/ManageContent.swift"))
                .contains("Toggle(\"Show Fable meter\", isOn: on)"))
    }

    @Test func theToggleReadsItsLabelAndStateAndTakesTheFailureAsItsHint() throws {
        let content = ColorSchemeTests.folded(
            try AppSurfaceTests.source("Manage/ManageContent.swift"))
        #expect(content.contains("Toggle(\"Show Fable meter\", isOn: on)"))
        #expect(content.contains(".accessibilityHint(hint)"))
        // The error line under it is the same words as the hint, so it stays silent.
        let strip = try #require(
            AppSurfaceTests.block(
                after: "private var settingsStrip: some View",
                in: try AppSurfaceTests.source(
                    "Manage/ManageContent.swift")))
        #expect(ColorSchemeTests.folded(strip).contains(".accessibilityHidden(true)"))
        let actions = ColorSchemeTests.folded(
            try AppSurfaceTests.source("Manage/ManageWindow.swift"))
        #expect(
            actions.contains("setShowFable: { on in Task { await model.setShowFable(on) } }"))
    }
}
