import AppKit
import Core
import SwiftUI

/// What the menu panel and the Manage accounts window draw behind their content: the aurora at
/// full strength under a light tint. Each block of text draws on its own glass over it.
/// The render tool draws the aurora still at its first phase.
struct GlassSurface: View {
    /// The services of the accounts the surface lists.
    let services: [AuroraService]

    @Environment(\.colorScheme) private var scheme
    @Environment(\.flatMaterials) private var flat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var window = SurfaceState.closed

    var body: some View {
        let appearance: Appearance = scheme == .dark ? .dark : .light
        let stack = ZStack {
            AuroraView(
                colors: Aurora.colors(for: services, in: appearance).map(Palette.color),
                moving: !flat && Aurora.moves(on: window, reduceMotion: reduceMotion))
            Rectangle().fill(Palette.of(scheme).surfaceTint)
        }
        // The fields reach past the surface's edges, and a canvas does not clip what it draws.
        .clipped()
        .accessibilityHidden(true)
        // The render tool draws an AppKit view as a placeholder, and it has no window to watch.
        if flat {
            stack
        } else {
            stack.background(SurfaceWatch(state: $window))
        }
    }
}

/// The kinds of block that hold text on the aurora. Each draws on its own glass, whose tint
/// is the palette's for that kind.
enum Backing {
    case header, next, row, menu, alert, list, section, footer

    /// The points between blocks and around them, where the aurora shows.
    static let gap: CGFloat = 8
    static let radius: CGFloat = 10
}

extension View {
    /// Draws this block on its own glass: the system glass, then the kind's tint.
    func backing(_ kind: Backing) -> some View { modifier(BackingGlass(kind: kind)) }
}

private struct BackingGlass: ViewModifier {
    let kind: Backing
    @Environment(\.colorScheme) private var scheme
    @Environment(\.flatMaterials) private var flat

    func body(content: Content) -> some View {
        content.background {
            ZStack {
                // The render tool cannot draw a system material, so it draws the tint alone.
                if !flat { SystemGlass() }
                RoundedRectangle(cornerRadius: Backing.radius)
                    .fill(Palette.of(scheme).glass(kind))
            }
        }
    }
}

/// The system's glass over the aurora under one block.
private struct SystemGlass: View {
    var body: some View {
        if #available(macOS 26, *) {
            RoundedRectangle(cornerRadius: Backing.radius).fill(Color.clear)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Backing.radius))
        } else {
            RoundedRectangle(cornerRadius: Backing.radius).fill(.regularMaterial)
        }
    }
}

/// Soft color fields over a gradient of the same colors in hue order, so no gray shows between
/// them. The fields drift and turn on one shared clock that counts only time spent moving, so
/// a surface opened again goes on from where it stopped. While `moving` is off it draws once,
/// with no timeline, so nothing ticks while the surface is closed, hidden or minimized.
struct AuroraView: View {
    let colors: [Color]
    let moving: Bool

    /// Seconds of motion before the latest stop, and when motion last started.
    @State private var before: TimeInterval = 0
    @State private var since: Date?

    var body: some View {
        Group {
            if moving {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                    canvas(
                        at: before + max(0, timeline.date.timeIntervalSince(since ?? timeline.date))
                    )
                }
            } else {
                canvas(at: before)
            }
        }
        .onChange(of: moving, initial: true) { _, now in
            if now {
                since = Date()
            } else if let start = since {
                before += max(0, Date().timeIntervalSince(start))
                since = nil
            }
        }
    }

    private func canvas(at time: TimeInterval) -> some View {
        Canvas { ctx, size in Self.draw(colors, at: time, in: &ctx, size: size) }
    }

    static func draw(
        _ colors: [Color], at time: TimeInterval, in ctx: inout GraphicsContext, size: CGSize
    ) {
        guard let first = colors.first else { return }
        let base = Gradient(colors: colors.count > 1 ? colors : [first, first])
        ctx.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(
                base, startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
        let side = max(size.width, size.height)
        for (index, color) in colors.enumerated() {
            let field = Aurora.fields[index % Aurora.fields.count]
            let pose = field.pose(at: time)
            let place = (Double(index) + 0.5) / Double(colors.count)
            var layer = ctx
            layer.translateBy(
                x: (place + pose.x) * size.width, y: (field.rest + pose.y) * size.height)
            layer.rotate(by: .radians(pose.angle))
            layer.scaleBy(x: field.stretch, y: 1)
            let r = field.radius * side
            layer.fill(
                Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)),
                with: .radialGradient(
                    Gradient(colors: [color.opacity(0.95), color.opacity(0)]), center: .zero,
                    startRadius: 0, endRadius: r))
        }
    }
}

/// Tells the surface whether its window shows, as the window opens, closes, is covered,
/// hidden or minimized.
private struct SurfaceWatch: NSViewRepresentable {
    @Binding var state: SurfaceState

    func makeNSView(context: Context) -> WatchView { WatchView() }

    func updateNSView(_ view: WatchView, context: Context) {
        view.report = { found in
            if state != found { state = found }
        }
    }
}

private final class WatchView: NSView {
    var report: (SurfaceState) -> Void = { _ in }
    private var observers: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        if let window {
            let names = [
                NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification,
            ]
            observers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main)
                {
                    [weak self] note in
                    let closing = note.name == NSWindow.willCloseNotification
                    MainActor.assumeIsolated { self?.send(closing: closing) }
                }
            }
        }
        // A move into a window can come in the middle of a view update, so report after it.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.send(closing: false) }
        }
    }

    private func send(closing: Bool) {
        guard let window, !closing else {
            report(.closed)
            return
        }
        report(
            SurfaceState(
                onScreen: window.isVisible, minimized: window.isMiniaturized,
                visible: window.occlusionState.contains(.visible)))
    }
}
