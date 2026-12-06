#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// The record button: a red dot in a ring, whose dot becomes a rounded stop square.
    struct SampleRecordButton: View {
        let showsStop: Bool
        let isPressed: Bool

        var body: some View {
            let dot = showsStop ? WalkthroughLayout.stopSquareSize : WalkthroughLayout.recordDotDiameter
            Circle()
                .fill(Palette.pageBackground)
                .strokeBorder(Palette.borderStrong, lineWidth: WalkthroughLayout.recordRingWidth)
                .frame(width: ControlMetrics.recordDiameter, height: ControlMetrics.recordDiameter)
                .overlay {
                    RoundedRectangle(
                        cornerRadius: showsStop ? WalkthroughLayout.stopSquareCornerRadius : dot / 2
                    )
                    .fill(Palette.record)
                    .frame(width: dot, height: dot)
                }
                .scaleEffect(isPressed ? Motion.illustrationPressScale : 1)
        }
    }
#endif
