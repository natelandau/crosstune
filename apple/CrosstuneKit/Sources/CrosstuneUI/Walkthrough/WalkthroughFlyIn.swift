#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// Holds a piece off its place, faded out, until `arrived`, then flies it in with the shared
    /// entrance, delayed by its `order` in the card's stagger.
    struct WalkthroughFlyIn: ViewModifier {
        let origin: WalkthroughFlyInOrigin
        let order: Int
        let arrived: Bool
        let reduceMotion: Bool

        @Environment(\.layoutDirection) private var layoutDirection

        func body(content: Content) -> some View {
            content
                .rotationEffect(arrived ? .zero : startTilt)
                .offset(arrived ? .zero : startOffset)
                .opacity(arrived ? 1 : 0)
                .animation(Motion.staggered(order, reduceMotion: reduceMotion), value: arrived)
        }

        /// `distance` toward the trailing edge, which is the right in a left-to-right layout and
        /// the left otherwise. A negative `distance` points toward the leading edge.
        private func towardTrailing(_ distance: CGFloat) -> CGFloat {
            layoutDirection == .rightToLeft ? -distance : distance
        }

        private var startOffset: CGSize {
            switch origin {
            case .leading: CGSize(width: towardTrailing(-Motion.flyInDistance), height: 0)
            case .trailing: CGSize(width: towardTrailing(Motion.flyInDistance), height: 0)
            case .bottomLeading: CGSize(width: towardTrailing(-Motion.flyInDrift), height: Motion.flyInRise)
            case .bottomTrailing: CGSize(width: towardTrailing(Motion.flyInDrift), height: Motion.flyInRise)
            }
        }

        /// A rising tile leans away from the card's middle, as a sheet slid in from a corner would.
        private var startTilt: Angle {
            switch origin {
            case .leading, .trailing: .zero
            case .bottomLeading: .degrees(towardTrailing(-Motion.flyInTilt))
            case .bottomTrailing: .degrees(towardTrailing(Motion.flyInTilt))
            }
        }
    }
#endif
