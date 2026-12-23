import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// Manage's Remove buttons draw their label in the system red on every macOS, not by relying on
/// the system's styling of the destructive role, which macOS 14 does not apply to a bordered button.
@Suite struct DangerButtonInkTests {
    /// The view hosted in a window that is never ordered in, drawn into a bitmap in `mode`'s appearance.
    @MainActor static func drawn<Content: View>(_ content: Content, _ mode: String) throws
        -> PNGPixels
    {
        let appearance = try #require(NSAppearance(named: mode == "dark" ? .darkAqua : .aqua))
        let host = NSHostingView(
            rootView: content.environment(\.colorScheme, mode == "dark" ? .dark : .light))
        host.appearance = appearance
        let size = host.fittingSize
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: size.width, height: size.height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return try PNGPixels(try #require(rep.cgImage))
    }

    /// How far the closest red-leaning pixel is from `red`, on the largest color channel; 1 when none leans red.
    static func nearestRed(_ picture: PNGPixels, _ red: RGBA) -> Double {
        var best = 1.0
        for y in 0..<picture.height {
            for x in 0..<picture.width {
                let c = picture.color(x, y)
                guard c.r - max(c.g, c.b) > 0.3 else { continue }
                best = min(best, max(abs(c.r - red.r), abs(c.g - red.g), abs(c.b - red.b)))
            }
        }
        return best
    }

    static let modes = ["light", "dark"]

    /// The Remove ink the app draws: the light red constant, and in dark the system red.
    static let lightRed = RGBA(hex: 0xE9152D)

    static func removeRed(_ mode: String) throws -> RGBA {
        mode == "dark" ? try ColorSchemeTests.system("systemRed", mode) : lightRed
    }

    @MainActor @Test func theDangerButtonLabelIsTheSystemRedInLightAndDark() throws {
        for mode in Self.modes {
            let red = try Self.removeRed(mode)
            let button = ChromeButton(title: "Remove account\u{2026}", style: .danger) {}.padding(8)
            let distance = Self.nearestRed(try Self.drawn(button, mode), red)
            #expect(distance < 0.06, "\(mode) Remove account label is \(distance) from the red")
        }
    }

    @MainActor @Test func theSheetsRemoveButtonLabelIsTheSystemRedInLightAndDark() throws {
        for mode in Self.modes {
            let red = try Self.removeRed(mode)
            let sheet = RemoveSheetContent(
                draft: .constant(RemoveDraft(label: "work", text: "Removes the account.")),
                canConfirm: true, actions: RemoveSheetActions())
            let distance = Self.nearestRed(try Self.drawn(sheet, mode), red)
            #expect(distance < 0.06, "\(mode) sheet Remove label is \(distance) from the red")
        }
    }

    @MainActor @Test func aNormalButtonAndTheSheetsCancelDrawNoRed() throws {
        for mode in Self.modes {
            for outlined in [false, true] {
                let normal = ChromeButton(title: "Cancel", style: .normal, outlined: outlined) {}
                    .padding(8)
                let picture = try Self.drawn(normal, mode)
                #expect(Self.nearestRed(picture, RGBA(hex: 0xFF3B30)) == 1, "\(mode) \(outlined)")
            }
        }
    }

    /// The destructive role stays on both buttons for VoiceOver and the sheet's key behavior.
    @Test func theDangerRoleStaysAndOnlyTwoButtonsAreDanger() throws {
        let controls = try AppSurfaceTests.source("Manage/ManageControls.swift")
        #expect(controls.contains("style == .danger ? .destructive : nil"))
        let uses = try Self.sourceFiles().flatMap { name, text in
            text.matches(of: /style: \.danger/).map { _ in name }
        }
        #expect(uses.sorted() == ["ManageContent.swift", "ManageSheets.swift"], "\(uses)")
        let content = try AppSurfaceTests.source("Manage/ManageContent.swift")
        let sheet = try AppSurfaceTests.source("Manage/ManageSheets.swift")
        #expect(content.contains(#"title: "Remove account\u{2026}", style: .danger"#))
        #expect(sheet.contains(#"title: "Remove", style: .danger"#))
    }

    /// A danger button takes the outlined branch, never the system's bordered bezel, and only a
    /// danger one is inked in the system red, which is named once for the buttons.
    @Test func onlyADangerButtonIsOutlinedInRedAndNeverBordered() throws {
        let controls = try AppSurfaceTests.source("Manage/ManageControls.swift")
        #expect(controls.contains("} else if outlined || flat || style == .danger {"))
        #expect(
            controls.contains(
                "private var ink: Color { style == .danger ? Self.dangerInk(scheme) : palette.text1 }"
            ))
        #expect(
            controls.contains(
                "static let dangerRedLight = Color(.sRGB, red: 233.0 / 255, green: 21.0 / 255, blue: 45.0 / 255)"
            ))
        #expect(
            controls.contains("scheme == .light ? dangerRedLight : Color(nsColor: .systemRed)"))
        #expect(
            controls.contains(
                "RoundedRectangle(cornerRadius: 6).stroke(palette.separator, lineWidth: 1)"))
        #expect(!controls.contains("? ink : palette.separator"))
        #expect(!controls.contains(".stroke(ink"))
        let named = try Self.sourceFiles().filter { $0.1.contains("Color(nsColor: .systemRed)") }
            .map(\.0)
        #expect(named == ["ManageControls.swift"], "\(named)")
        let lines = controls.components(separatedBy: "\n").filter {
            $0.contains("Color(nsColor: .systemRed)")
        }
        #expect(lines.count == 1, "the plain red is named once, for dark: \(lines)")
    }

    /// What each Remove sits on. Manage's Remove sits on the window background now that the
    /// grouped form is gone: the window samples LookContrastTests pins, EDEEEE light and 2B2D2C
    /// dark, under the light red and each system's dark red (255,69,58 on macOS 14, 255,66,69 on
    /// macOS 27.2), give 3.92 light and 4.07 or 4.04 dark. The macOS 14 window background is
    /// still to be measured on its VM, so the samples stand for it until then. The sheet's Remove
    /// sits on the sheet background, measured on the macOS 14 VM's pictures (white in light,
    /// 34,33,28 in dark, its label drawn at 255,69,58). The light red is the app's constant
    /// 233,21,45. The surfaces are pinned, not resolved, as samples of what the system draws.
    struct Seen {
        let red: RGBA
        let surface: RGBA
        let floor: Double
    }

    static let seen14: [String: Seen] = [
        "Manage light, window": Seen(
            red: RGBA(hex: 0xE9152D), surface: RGBA(hex: 0xEDEEEE), floor: 3.91),
        "Manage dark, window": Seen(
            red: RGBA(hex: 0xFF453A), surface: RGBA(hex: 0x2B2D2C), floor: 4.07),
        "sheet light, sheet background": Seen(
            red: RGBA(hex: 0xE9152D), surface: RGBA(hex: 0xFFFFFF), floor: 4.55),
        "sheet dark, sheet background": Seen(
            red: RGBA(hex: 0xFF453A), surface: RGBA(hex: 0x22211C), floor: 4.73),
    ]

    /// The sheet has no entry here: its surface is drawn by the system around the content, which
    /// is transparent, so a bitmap of the content or of a window that is never shown does not
    /// hold it. Off screen, a plain panel reads white and 1E1E1E, where macOS 14's real sheet
    /// measured white and 22211C. A picture of the real sheet on macOS 27 is needed.
    static let seen27: [String: Seen] = [
        "Manage light, window": Seen(
            red: RGBA(hex: 0xE9152D), surface: RGBA(hex: 0xEDEEEE), floor: 3.91),
        "Manage dark, window": Seen(
            red: RGBA(hex: 0xFF4245), surface: RGBA(hex: 0x2B2D2C), floor: 4.03),
    ]

    @Test func theExemptionCoversTheMeasuredRatiosOnTheSurfacesTheButtonsSitOn() throws {
        #expect(LookContrastTests.belowTextFloor == ["Remove button text"])
        #expect(LookContrastTests.removeMeasured == ["light": 3.91, "dark": 4.04])
        for (system, seen) in [("macOS 14", Self.seen14), ("macOS 27", Self.seen27)] {
            for (name, m) in seen {
                let ratio = RGBA.contrast(m.red, m.surface)
                #expect(ratio >= m.floor, "\(name) on \(system): \(ratio)")
                #expect(
                    ratio < m.floor + 0.05,
                    "\(name) on \(system) is not the measured surface: \(ratio)")
                #expect(ratio >= 3, "\(name) on \(system) is under 3:1: \(ratio)")
            }
            // The Manage button sits under 4.5 on the window, which is why it is exempt.
            for name in ["Manage light, window", "Manage dark, window"] {
                let m = try #require(seen[name], "\(system) has no \(name)")
                #expect(RGBA.contrast(m.red, m.surface) < 4.5, "\(name) now holds 4.5: drop it")
            }
        }
        // On macOS 27, where it was measured, the pinned red is the one the app draws.
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 {
            for mode in Self.modes {
                let m = try #require(Self.seen27["Manage \(mode), window"])
                let drawn = try Self.removeRed(mode)
                #expect(m.red.isNear(drawn), "\(mode) pins \(m.red), the app draws \(drawn)")
            }
        }
        // The sheet's Remove is on a plain surface, not exempt, so it holds 4.5 in both modes.
        for name in ["sheet light, sheet background", "sheet dark, sheet background"] {
            let m = try #require(Self.seen14[name])
            #expect(RGBA.contrast(m.red, m.surface) >= 4.5, "\(name) is under 4.5:1")
        }
        // The plain reds on the window read barely over 3:1, well under the light red that
        // replaces them in light mode.
        let window = RGBA(hex: 0xEDEEEE)
        for plain in [RGBA(hex: 0xFF3B30), RGBA(hex: 0xFF383C)] {
            let ratio = RGBA.contrast(plain, window)
            #expect(ratio < 3.1 && ratio < RGBA.contrast(Self.lightRed, window) - 0.8, "\(ratio)")
        }
    }

    /// Light draws the constant, dark keeps the system red, and the Copy buttons keep their ink.
    @MainActor @Test func theLightRedIsTheConstantAndDarkKeepsTheSystemRed() throws {
        let light = try #require(NSColor(ChromeButton.dangerInk(.light)).usingColorSpace(.sRGB))
        #expect(
            RGBA(r: light.redComponent, g: light.greenComponent, b: light.blueComponent).isNear(
                Self.lightRed))
        let ink = NSColor(ChromeButton.dangerInk(.dark))
        let darkAqua = try #require(NSAppearance(named: .darkAqua))
        var system: NSColor?
        var dark: NSColor?
        darkAqua.performAsCurrentDrawingAppearance {
            system = NSColor.systemRed.usingColorSpace(.sRGB)
            dark = ink.usingColorSpace(.sRGB)
        }
        let darkInk = try #require(dark)
        let want = try #require(system)
        #expect(abs(darkInk.redComponent - want.redComponent) < 0.01)
        #expect(abs(darkInk.greenComponent - want.greenComponent) < 0.01)
        #expect(abs(darkInk.blueComponent - want.blueComponent) < 0.01)
    }

    /// The outlined button as the style draws it, with a neutral outline, pressed or not.
    @MainActor static func outlinedDrawn(pressed: Bool, ink: Color, _ mode: String) throws
        -> PNGPixels
    {
        let content = Text("Remove").font(.ui(12)).foregroundStyle(ink).padding(.horizontal, 11)
            .frame(height: 22)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray, lineWidth: 1))
        return try drawn(OutlinedButtonStyle.look(content, pressed: pressed).padding(8), mode)
    }

    /// While pressed, the label and the outline dim; released, they draw at full strength.
    @MainActor @Test func aPressedOutlinedButtonDimsItsLabelAndOutline() throws {
        #expect(
            OutlinedButtonStyle.pressedOpacity > 0.3 && OutlinedButtonStyle.pressedOpacity < 0.9)
        for mode in Self.modes {
            let red = try Self.removeRed(mode)
            let released = try Self.outlinedDrawn(
                pressed: false, ink: ChromeButton.dangerInk(mode == "dark" ? .dark : .light), mode)
            let pressed = try Self.outlinedDrawn(
                pressed: true, ink: ChromeButton.dangerInk(mode == "dark" ? .dark : .light), mode)
            let full = released.strongest(red)
            let dim = pressed.strongest(red)
            #expect(full >= 0.99, "\(mode) released at \(full)")
            #expect(
                abs(dim - OutlinedButtonStyle.pressedOpacity) < 0.03, "\(mode) pressed at \(dim)")
        }
    }

    /// While pressed, the ink is measurably lighter than at rest on the same surface. The pressed
    /// ratios are transient press feedback, not a resting state, so they are recorded here and not
    /// held as floors. Computed with the pressed opacity 0.6 on the window samples and the macOS
    /// 14 sheet: light window 2.60, dark window 2.24 (macOS 14 red) and 2.23 (macOS 27 red), light
    /// sheet 2.79.
    static let pressedSurfaces: [String: (red: RGBA, surface: RGBA)] = [
        "14 light window": (RGBA(hex: 0xE9152D), RGBA(hex: 0xEDEEEE)),
        "14 dark window": (RGBA(hex: 0xFF453A), RGBA(hex: 0x2B2D2C)),
        "14 light sheet": (RGBA(hex: 0xE9152D), RGBA(hex: 0xFFFFFF)),
        "27 light window": (RGBA(hex: 0xE9152D), RGBA(hex: 0xEDEEEE)),
        "27 dark window": (RGBA(hex: 0xFF4245), RGBA(hex: 0x2B2D2C)),
    ]

    @MainActor @Test func thePressedInkIsLighterThanTheRestingInkOnTheSameSurface() {
        let alpha = OutlinedButtonStyle.pressedOpacity
        for (name, m) in Self.pressedSurfaces {
            let seen = RGBA(r: m.red.r, g: m.red.g, b: m.red.b, a: alpha).over(m.surface)
            let resting = RGBA.contrast(m.red, m.surface)
            let pressed = RGBA.contrast(seen, m.surface)
            #expect(pressed < resting - 0.5, "\(name): pressed \(pressed), resting \(resting)")
        }
    }

    /// Every outlined button, danger or not, uses the one style, which carries the press dim, and
    /// takes the system focus ring (shown when Keyboard navigation is on) in the button's shape.
    @Test func everyOutlinedButtonUsesTheStyleAndKeepsTheSystemFocusRing() throws {
        let controls = try AppSurfaceTests.source("Manage/ManageControls.swift")
        #expect(
            controls.contains(
                "Self.look(configuration.label, pressed: configuration.isPressed)"))
        #expect(controls.contains("content.opacity(pressed ? pressedOpacity : 1)"))
        let branch = try #require(
            controls.range(of: "outlined || flat || style == .danger {"), "no outlined branch")
        let rest = String(controls[branch.upperBound...])
        let end = try #require(rest.range(of: "} else {"), "no bordered branch")
        let outlinedBranch = String(rest[..<end.lowerBound])
        #expect(outlinedBranch.contains(".buttonStyle(OutlinedButtonStyle())"))
        #expect(!outlinedBranch.contains(".buttonStyle(.plain)"))
        #expect(outlinedBranch.contains(".focusEffectDisabled(false)"))
        #expect(
            outlinedBranch.contains(
                ".contentShape(.focusEffect, RoundedRectangle(cornerRadius: 6))"))
        #expect(!controls.contains("focusable(false)"))
        #expect(!controls.contains("focusEffectDisabled(true)"))
    }

    /// The app-owned Manage window opens at one size, set by this exact call.
    @MainActor @Test func theManageWindowOpensAt720By480OrTwentyOverItsMinimum() throws {
        let window = try AppSurfaceTests.source("Manage/ManageWindow.swift")
        #expect(window.contains("window.setContentSize(ManageWindowView.openingSize)"))
        let opening = ManageWindowView.openingSize
        let minimum = ManageWindowView.minimumSize
        #expect(opening.width == 720)
        #expect(opening.height == max(480, minimum.height + 20))
        #expect(opening.width >= minimum.width)
    }

    static func sourceFiles() throws -> [(String, String)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AgentBalancerBar")
        let walker = try #require(
            FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        return try walker.compactMap { item in
            guard let url = item as? URL, url.pathExtension == "swift" else { return nil }
            return (url.lastPathComponent, try String(contentsOf: url, encoding: .utf8))
        }
    }
}
