import AppKit
import SwiftUI

/// The view over a control that takes the click which makes its window key, so a click on the
/// control while another app is in front acts at once. It answers hit tests only while its window
/// is not key; a key window's clicks go to the control below, as before.
final class FirstClickView: NSView {
    var action: () -> Void = {}
    var enabled = true

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard enabled, let window, !window.isKeyWindow else { return nil }
        return super.hitTest(point)
    }

    // The click acts on release inside the control, as a button does.
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        action()
    }

    override func isAccessibilityElement() -> Bool { false }
}

struct FirstClickArea: NSViewRepresentable {
    let help: String?
    let enabled: Bool
    let action: () -> Void

    func makeNSView(context: Context) -> FirstClickView { FirstClickView() }

    func updateNSView(_ view: FirstClickView, context: Context) {
        view.action = action
        view.enabled = enabled
        view.toolTip = help
    }
}

extension View {
    /// Makes this control act on the click that brings its window to the front.
    func takesFirstClick(help: String? = nil, enabled: Bool = true, action: @escaping () -> Void)
        -> some View
    {
        overlay(FirstClickArea(help: help, enabled: enabled, action: action))
    }
}
