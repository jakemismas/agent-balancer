import Core
import SwiftUI

/// What the header's refresh symbol does.
enum RefreshSymbolMotion: Equatable {
    case rest, spin, pulse
}

/// What the header shows and says for each refresh state, apart from how a view draws it.
enum RefreshMotion {
    /// A running refresh spins the symbol, or with Reduce Motion pulses its opacity. Every other
    /// state leaves it at rest.
    static func symbol(for state: RefreshState, reduceMotion: Bool) -> RefreshSymbolMotion {
        switch state {
        case .running: return reduceMotion ? .pulse : .spin
        case .idle, .failed, .rejected: return .rest
        }
    }

    /// What VoiceOver hears when the state changes: a start, an end, or a failure. `kept` marks an
    /// end that went back to an older failure because one engine's click worked.
    static func announcement(from old: RefreshState, to new: RefreshState, kept: Bool = false)
        -> String?
    {
        switch (old, new) {
        case (.running, .running): return nil
        case (_, .running): return "Refreshing"
        case (.running, .idle): return "Updated"
        case (.running, .failed), (.running, .rejected): return kept ? "Updated" : "Refresh failed"
        default: return nil
        }
    }

    /// The pulse's lowest opacity under Reduce Motion.
    static let pulseDim = 0.35

    /// Seconds one full turn of the spin takes.
    static let spinPeriod = 1.0

    /// Where a spin that stops at `angle` degrees comes to rest: the next whole turn, so the arrow
    /// finishes its turn and ends upright. An arrow already at a whole turn stops where it is.
    static func restAngle(after angle: Double) -> Double {
        angle <= 0 ? 0 : (angle / 360).rounded(.up) * 360
    }

    /// The arrow's angle in degrees `elapsed` seconds after a spin starts: a steady turn, and once
    /// the spin stops `stoppedAfter` seconds in, the same turn up to its rest angle and no further.
    static func spinAngle(elapsed: Double, stoppedAfter: Double? = nil) -> Double {
        let angle = max(0, elapsed) / spinPeriod * 360
        guard let stop = stoppedAfter else { return angle }
        return min(angle, restAngle(after: max(0, stop) / spinPeriod * 360))
    }

    /// Seconds a spin stopped `stoppedAfter` seconds in still needs to reach its rest angle.
    static func settleTime(stoppedAfter stop: Double) -> Double {
        let angle = max(0, stop) / spinPeriod * 360
        return (restAngle(after: angle) - angle) / 360 * spinPeriod
    }
}

/// The refresh button's arrow: it spins while a refresh runs and rests otherwise, in the same
/// 22-point frame either way so nothing in the header moves.
struct RefreshSymbol: View {
    let state: RefreshState
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinStart: Date?
    @State private var spinStop: Date?
    @State private var dim = false

    private var motion: RefreshSymbolMotion {
        RefreshMotion.symbol(for: state, reduceMotion: reduceMotion)
    }

    var body: some View {
        spinning
            .opacity(dim ? RefreshMotion.pulseDim : 1)
            .frame(width: 22, height: 22)
            .onChange(of: motion, initial: true) { _, now in apply(now) }
    }

    private var symbol: some View {
        Image(systemName: "arrow.clockwise").font(.ui(12, .semibold)).foregroundStyle(color)
    }

    @ViewBuilder private var spinning: some View {
        if #available(macOS 15.0, *) {
            symbol.symbolEffect(.rotate.wholeSymbol, isActive: motion == .spin)
        } else {
            turning
        }
    }

    /// Before macOS 15 the arrow turns by the clock, so a stop can let it finish its turn.
    @ViewBuilder private var turning: some View {
        if let start = spinStart {
            TimelineView(.animation) { context in
                let stop = spinStop.map { $0.timeIntervalSince(start) }
                let elapsed = context.date.timeIntervalSince(start)
                symbol.rotationEffect(
                    .degrees(RefreshMotion.spinAngle(elapsed: elapsed, stoppedAfter: stop)))
            }
        } else {
            symbol
        }
    }

    private func stopTurning() {
        guard let start = spinStart, spinStop == nil else { return }
        let stop = Date()
        spinStop = stop
        let wait = RefreshMotion.settleTime(stoppedAfter: stop.timeIntervalSince(start))
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(wait))
            if spinStop == stop { spinStart = nil }
        }
    }

    private func apply(_ now: RefreshSymbolMotion) {
        if now == .spin {
            spinStart = Date()
            spinStop = nil
        } else {
            stopTurning()
        }
        switch now {
        case .spin:
            break
        case .pulse:
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                dim = true
            }
        case .rest:
            withAnimation(.easeOut(duration: 0.2)) { dim = false }
        }
    }
}

enum RefreshAnnouncer {
    /// Speaks the text through VoiceOver; silent when VoiceOver is off.
    static func post(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
