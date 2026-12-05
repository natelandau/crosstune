import SwiftUI

/// How the iPhone and iPad move a change: fully, as a cross-fade under Reduce Motion, or not at
/// all on the Mac, which allows only a few signature moments.
package enum PhoneMotion: Equatable {
    case none
    case crossFade
    case full

    package static func resolve(reduceMotion: Bool, animatesPhoneMotion: Bool = PageStyle.animatesPhoneMotion) -> Self {
        if !animatesPhoneMotion { return .none }
        return reduceMotion ? .crossFade : .full
    }

    /// `full` under full motion, a short ease-in-out under Reduce Motion, or `reduced` when a
    /// cross-fade would still move something.
    package func animation(_ full: Animation, reduced: Animation? = Motion.reducedFade) -> Animation? {
        switch self {
        case .none: nil
        case .crossFade: reduced
        case .full: full
        }
    }

    /// `slide` under full motion, a fade under Reduce Motion, nothing on the Mac.
    package func transition(_ slide: AnyTransition) -> AnyTransition {
        switch self {
        case .none: .identity
        case .crossFade: .opacity
        case .full: slide
        }
    }

    /// A count rolls its digits under full motion, up as `value` grows and down as it falls,
    /// and fades otherwise.
    package func countTransition(value: Double) -> ContentTransition {
        self == .full ? .numericText(value: value) : .opacity
    }
}

extension View {
    /// Animates changes of `value` as the platform and Reduce Motion allow. Pass `reduced: nil`
    /// when the change is a movement that a cross-fade cannot replace.
    package func phoneAnimation<Value: Equatable>(
        _ animation: Animation = .default, reduced: Animation? = Motion.reducedFade, value: Value
    ) -> some View {
        modifier(PhoneAnimation(animation: animation, reduced: reduced, value: value))
    }

    /// Animates changes of `value` with `animation` on every platform, the Mac included, for one of
    /// the few moments the Mac animates, such as a chart drawing in. Under Reduce Motion the iPhone
    /// and iPad take `reduced`, and the Mac shows the change at once. Pass `reduced: nil` when the
    /// change is a movement that a cross-fade cannot replace.
    package func everyPlatformAnimation<Value: Equatable>(
        _ animation: Animation, reduced: Animation? = Motion.reducedFade, value: Value
    ) -> some View {
        modifier(EveryPlatformAnimation(animation: animation, reduced: reduced, value: value))
    }

    /// Gives a view that arrives or leaves a transition as the platform and Reduce Motion allow.
    package func phoneTransition(_ slide: AnyTransition) -> some View {
        modifier(PhoneTransition(slide: slide))
    }
}

private struct PhoneAnimation<Value: Equatable>: ViewModifier {
    let animation: Animation
    let reduced: Animation?
    let value: Value

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(
            PhoneMotion.resolve(reduceMotion: reduceMotion).animation(animation, reduced: reduced), value: value)
    }
}

private struct EveryPlatformAnimation<Value: Equatable>: ViewModifier {
    let animation: Animation
    let reduced: Animation?
    let value: Value

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let reducedMotion = PhoneMotion.resolve(reduceMotion: true).animation(animation, reduced: reduced)
        content.animation(reduceMotion ? reducedMotion : animation, value: value)
    }
}

private struct PhoneTransition: ViewModifier {
    let slide: AnyTransition

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(PhoneMotion.resolve(reduceMotion: reduceMotion).transition(slide))
    }
}
