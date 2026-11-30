import Foundation

/// The light or dark appearance a color is made for.
public enum Appearance: Sendable, CaseIterable {
    case light, dark
}

/// A service that accounts sign in to, with the OKLCH hue in degrees that stands for it.
public struct AuroraService: Sendable, Hashable {
    public let id: String
    public let hue: Double

    public init(id: String, hue: Double) {
        self.id = id
        self.hue = hue
    }
}

/// A color in sRGB, each part from 0 to 1.
public struct SRGBColor: Sendable, Equatable {
    public let red, green, blue: Double
}

/// The colors and the motion of the aurora behind the menu panel and the Manage accounts window.
public enum Aurora {
    /// Every service an account can sign in to: Claude, in coral, is the only one today.
    public static let services = [AuroraService(id: "claude", hue: 40)]

    /// The service an account signs in to. Every account signs in to Claude today.
    public static func service(ofAccount label: String) -> AuroraService { services[0] }

    /// The services the accounts sign in to, each once, in table order. With no account it is
    /// every service, so an empty menu still shows an aurora.
    public static func services(ofAccounts labels: [String]) -> [AuroraService] {
        let used = Set(labels.map { service(ofAccount: $0).id })
        let found = services.filter { used.contains($0.id) }
        return found.isEmpty ? services : found
    }

    /// The OKLCH lightness and chroma every aurora color shares in `appearance`, before the
    /// chroma is lowered to stay inside sRGB.
    public static func target(_ appearance: Appearance) -> (lightness: Double, chroma: Double) {
        appearance == .light ? (0.71, 0.20) : (0.64, 0.20)
    }

    /// Degrees from a service's hue to each of its companions.
    public static let companionStep = 26.0

    /// The widest gap between neighboring hues that gets no midpoint step.
    public static let widestGap = 90.0

    /// The aurora's hues in order around the circle: each service's hue and one companion 26
    /// degrees along it, a second companion 26 degrees the other way for a service alone, and a
    /// midpoint step in each gap wider than 90 degrees. The run starts after the widest gap
    /// between neighbors, which gets no step; on a tie the gap past 360 wins, so the hues run
    /// from lowest to highest whenever they can.
    public static func hues(of services: [AuroraService]) -> [Double] {
        var hues: Set<Double> = []
        for service in services {
            hues.insert(onCircle(service.hue))
            hues.insert(onCircle(service.hue + companionStep))
            if services.count == 1 { hues.insert(onCircle(service.hue - companionStep)) }
        }
        let sorted = hues.sorted()
        guard let lowest = sorted.first, let highest = sorted.last else { return [] }
        var (start, widest) = (0, lowest + 360 - highest)
        for index in sorted.indices.dropFirst() where sorted[index] - sorted[index - 1] > widest {
            (start, widest) = (index, sorted[index] - sorted[index - 1])
        }
        var out: [Double] = []
        for hue in sorted[start...] + sorted[..<start] {
            if let last = out.last {
                let gap = onCircle(hue - last)
                if gap > widestGap { out.append(onCircle(last + gap / 2)) }
            }
            out.append(hue)
        }
        return out
    }

    /// The aurora colors of the accounts' services in `appearance`, in hue order. Every color
    /// has the same OKLCH lightness and chroma; the chroma is lowered from its target only as
    /// far as the color that needs it most must go to stay inside sRGB.
    public static func colors(for services: [AuroraService], in appearance: Appearance)
        -> [SRGBColor]
    {
        let (lightness, most) = target(appearance)
        let hues = hues(of: services)
        let chroma = hues.map { largestChroma(lightness, $0, upTo: most) }.min() ?? most
        return hues.map { hue in
            let (r, g, b) = linear(lightness, chroma, hue)
            return SRGBColor(red: encoded(r), green: encoded(g), blue: encoded(b))
        }
    }

    static func onCircle(_ degrees: Double) -> Double {
        let turned = degrees.truncatingRemainder(dividingBy: 360)
        return turned < 0 ? turned + 360 : turned
    }

    /// Linear sRGB of an OKLCH color, not clamped, by the OKLab matrices.
    static func linear(_ lightness: Double, _ chroma: Double, _ hue: Double) -> (
        Double, Double, Double
    ) {
        let a = chroma * cos(hue * .pi / 180)
        let b = chroma * sin(hue * .pi / 180)
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        return (
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        )
    }

    static func inside(_ color: (Double, Double, Double)) -> Bool {
        [color.0, color.1, color.2].allSatisfy { $0 >= 0 && $0 <= 1 }
    }

    /// The largest chroma up to `most` that keeps the color inside sRGB.
    static func largestChroma(_ lightness: Double, _ hue: Double, upTo most: Double) -> Double {
        if inside(linear(lightness, most, hue)) { return most }
        var (low, high) = (0.0, most)
        for _ in 0..<40 {
            let middle = (low + high) / 2
            if inside(linear(lightness, middle, hue)) { low = middle } else { high = middle }
        }
        return low
    }

    /// The sRGB transfer curve, after clamping to the gamut.
    static func encoded(_ value: Double) -> Double {
        let v = min(max(value, 0), 1)
        return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }
}

/// One soft color field of the aurora: how it drifts about its place and turns, read from the
/// one clock all fields share.
public struct AuroraField: Sendable {
    /// Where the field rests, down the surface, as a share of its height.
    public let rest: Double
    /// How far the field drifts across and down, as shares of the width and the height.
    public let driftX, driftY: Double
    /// Seconds for one full drift across, one full drift down and one full turn.
    public let cycleX, cycleY, cycleTurn: Double
    /// Where in its cycles the field starts, in radians.
    public let phase: Double
    /// The radius as a share of the surface's longer side, and how much wider than tall it is.
    public let radius, stretch: Double

    /// Every cycle of the field's motion, in seconds.
    public var cycles: [Double] { [cycleX, cycleY, cycleTurn] }

    /// The field's offset from its place, as shares of the width and the height, and its angle
    /// in radians, at `time` seconds on the shared clock.
    public func pose(at time: Double) -> (x: Double, y: Double, angle: Double) {
        let turn = 2 * Double.pi * time
        return (
            driftX * sin(turn / cycleX + phase), driftY * sin(turn / cycleY + 1.7 * phase),
            turn / cycleTurn + phase
        )
    }
}

extension Aurora {
    /// The fields, one per aurora color in turn. Their cycles differ, so the pattern rarely
    /// repeats, and none is shorter than 15 seconds.
    public static let fields = [
        AuroraField(
            rest: 0.32, driftX: 0.16, driftY: 0.14, cycleX: 23, cycleY: 31, cycleTurn: 47,
            phase: 0, radius: 0.62, stretch: 1.5),
        AuroraField(
            rest: 0.68, driftX: 0.14, driftY: 0.16, cycleX: 29, cycleY: 19, cycleTurn: 53,
            phase: 2.1, radius: 0.58, stretch: 1.3),
        AuroraField(
            rest: 0.46, driftX: 0.18, driftY: 0.12, cycleX: 37, cycleY: 27, cycleTurn: 41,
            phase: 4.2, radius: 0.66, stretch: 1.6),
    ]

    /// Whether the aurora moves on a surface: only while it shows and Reduce Motion is off.
    public static func moves(on surface: SurfaceState, reduceMotion: Bool) -> Bool {
        surface == .shown && !reduceMotion
    }
}

/// Whether a surface's window shows, as the aurora's clock reads it.
public enum SurfaceState: Sendable, CaseIterable {
    case shown, closed, hidden, minimized

    /// The state of a window: minimized wins over every other flag, a window off screen (a
    /// closed menu, a closed window or a hidden app) is closed, and one that is fully covered or
    /// on another space is hidden.
    public init(onScreen: Bool, minimized: Bool, visible: Bool) {
        if minimized {
            self = .minimized
        } else if !onScreen {
            self = .closed
        } else if !visible {
            self = .hidden
        } else {
            self = .shown
        }
    }
}
