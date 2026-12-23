import Core
import SwiftUI

/// How a row shows that a refresh changed its values.
enum ChangeStyle: Equatable, CaseIterable {
    /// Nothing moves: no value changed, or the menu was off screen when one did.
    case still
    /// Each changed bar slides to its new length, each changed number rolls, and the row
    /// sharpens from a brief blur.
    case reveal
    /// With Reduce Motion: each changed value cross-fades in place, with no movement or blur.
    case crossFade
}

/// How blurred and how faint a changed row is at one moment of its reveal.
struct RevealLook: Equatable {
    var blur: Double
    var opacity: Double

    static let sharp = RevealLook(blur: 0, opacity: 1)
}

/// The lengths and strengths of the change animations, and the one rule that picks their style.
enum ChangeMotion {
    /// Seconds a bar takes to reach its new length.
    static let barSeconds = 0.6
    /// Seconds a number takes to roll to its new value.
    static let numberSeconds = 0.5
    /// Seconds a changed row takes to sharpen.
    static let revealSeconds = 0.55
    /// Seconds a cross-fade takes with Reduce Motion.
    static let crossFadeSeconds = 0.25
    /// The blur, in points, a changed row starts from.
    static let revealBlur = 6.0
    /// The opacity a changed row starts from.
    static let revealOpacity = 0.6

    static let bar = Animation.smooth(duration: barSeconds)
    static let number = Animation.smooth(duration: numberSeconds)
    static let crossFade = Animation.easeInOut(duration: crossFadeSeconds)

    /// A change moves only while the menu is on screen to show it, and Reduce Motion turns every
    /// movement into a cross-fade.
    static func style(changed: Bool, reduceMotion: Bool, shown: Bool) -> ChangeStyle {
        guard changed, shown else { return .still }
        return reduceMotion ? .crossFade : .reveal
    }

    /// How a value's words change: a roll that counts toward `value`, or a fade.
    static func valueTransition(_ style: ChangeStyle, value: Double?) -> ContentTransition {
        guard style == .reveal else { return .opacity }
        return value.map { .numericText(value: $0) } ?? .numericText()
    }

    /// The animation that carries a value's words to new ones; none while still.
    static func valueAnimation(_ style: ChangeStyle) -> Animation? {
        switch style {
        case .still: nil
        case .reveal: number
        case .crossFade: crossFade
        }
    }

    /// The number a meter's words show, so a roll counts up or down with it.
    static func rollValue(_ kind: MeterModel.Kind) -> Double {
        switch kind {
        case .solid(let used): used
        case .estimate(_, let possible): possible
        }
    }

    /// Where a reveal starts: blurred and faint, or already sharp with Reduce Motion.
    static func revealStart(reduceMotion: Bool) -> RevealLook {
        reduceMotion ? .sharp : RevealLook(blur: revealBlur, opacity: revealOpacity)
    }

    /// A reveal jumps to its start and eases back to sharp, where it rests.
    @KeyframesBuilder<RevealLook>
    static func revealKeyframes(reduceMotion: Bool) -> some Keyframes<RevealLook> {
        let start = revealStart(reduceMotion: reduceMotion)
        KeyframeTrack(\.blur) {
            MoveKeyframe(start.blur)
            LinearKeyframe(0, duration: revealSeconds, timingCurve: .easeOut)
        }
        KeyframeTrack(\.opacity) {
            MoveKeyframe(start.opacity)
            LinearKeyframe(1, duration: revealSeconds, timingCurve: .easeOut)
        }
    }
}

/// Sharpens the content from a brief blur each time `trigger` changes. At rest, and with Reduce
/// Motion, the content draws as it is, and its size never changes.
struct ChangeReveal: ViewModifier {
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: RevealLook.sharp, trigger: trigger) { view, look in
            view.blur(radius: look.blur).opacity(look.opacity)
        } keyframes: { _ in
            ChangeMotion.revealKeyframes(reduceMotion: reduceMotion)
        }
    }
}

/// Rolls the content's words to their new value when they change while the menu is on screen,
/// or with Reduce Motion fades them.
struct ValueRoll: ViewModifier {
    let text: String
    let value: Double?
    /// What the animation is keyed to; the words when nil.
    var key: AnyHashable?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.menuIsShown) private var menuIsShown

    func body(content: Content) -> some View {
        // The animation is keyed to the words, so it runs only when they change.
        let style = ChangeMotion.style(
            changed: true, reduceMotion: reduceMotion, shown: menuIsShown())
        content.contentTransition(ChangeMotion.valueTransition(style, value: value))
            .animation(ChangeMotion.valueAnimation(style), value: key ?? AnyHashable(text))
    }
}

extension View {
    /// Sharpens the view from a brief blur each time `trigger` changes.
    func changeReveal(trigger: Int) -> some View { modifier(ChangeReveal(trigger: trigger)) }

    /// Rolls the view's words when `text` changes; `value` is the number they show, if any.
    func valueRoll(_ text: String, value: Double? = nil, key: AnyHashable? = nil) -> some View {
        modifier(ValueRoll(text: text, value: value, key: key))
    }
}
