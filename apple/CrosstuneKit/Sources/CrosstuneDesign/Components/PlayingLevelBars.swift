import SwiftUI

/// Bars that rise and fall while audio plays, marking the row that plays. They hold still while
/// paused and under Reduce Motion. Drawn in the foreground style.
package struct PlayingLevelBars: View {
    let isPlaying: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package init(isPlaying: Bool) {
        self.isPlaying = isPlaying
    }

    /// Each bar's resting height, as a share of the full height.
    private static let resting: [Double] = [0.45, 0.8, 0.6, 0.35]
    /// A moving bar's lowest and highest heights, as a share of the full height.
    private static let low = 0.15
    private static let high = 0.95

    package var body: some View {
        let moving = isPlaying && !reduceMotion
        GeometryReader { proxy in
            let gap = proxy.size.width / CGFloat(Self.resting.count * 3 - 1)
            let width = gap * 2
            HStack(alignment: .center, spacing: gap) {
                ForEach(Self.resting.indices, id: \.self) { index in
                    bar(index, width: width, fullHeight: proxy.size.height, moving: moving)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityHidden(true)
    }

    /// One bar: swinging between its low and high heights while moving, at its resting height
    /// otherwise. SwiftUI runs the swing, so this view's body runs only when the play state
    /// changes.
    @ViewBuilder
    private func bar(_ index: Int, width: CGFloat, fullHeight: CGFloat, moving: Bool) -> some View {
        if moving {
            // Alternate bars start high, so neighbors never move as one.
            let phases = index.isMultiple(of: 2) ? [Self.low, Self.high] : [Self.high, Self.low]
            Capsule().phaseAnimator(phases) { capsule, share in
                capsule.frame(width: width, height: max(width, fullHeight * share))
            } animation: { _ in
                Motion.levelBarSwing(index)
            }
        } else {
            Capsule().frame(width: width, height: max(width, fullHeight * Self.resting[index]))
        }
    }
}
