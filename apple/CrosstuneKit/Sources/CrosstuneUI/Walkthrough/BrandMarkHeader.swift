import CrosstuneDesign
import SwiftUI

/// The mark over a centered headline, rising in one after the other. Opens the walkthrough's
/// welcome screen and the signed-out page, so both read as the same brand moment.
struct BrandMarkHeader: View {
    let headline: String
    /// Under Reduce Motion, show both in place from the first frame rather than fading them in.
    var isInPlaceUnderReduceMotion = false
    /// Show both in place from the first frame, for a page that must cover the app at once.
    var entersInPlace = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.spacing) private var spacing
    @ScaledMetric(relativeTo: .title2) private var markHeight = WalkthroughLayout.welcomeMarkHeight
    @State private var entered = false

    var body: some View {
        VStack(spacing: spacing(24)) {
            Mark()
                // The mark is decoration, so at the accessibility sizes it stops growing and
                // leaves the room to the words.
                .frame(
                    height: dynamicTypeSize.isAccessibilitySize ? WalkthroughLayout.welcomeMarkHeight : markHeight
                )
                .foregroundStyle(Palette.brandSecondary)
                .accessibilityHidden(true)
                .modifier(rise(0))
            Text(headline)
                .walkthroughHeadlineStyle()
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .modifier(rise(1))
        }
        .onAppear { entered = true }
    }

    private func rise(_ order: Int) -> SampleRise {
        SampleRise(
            order: order, isShown: entered || entersInPlace || (isInPlaceUnderReduceMotion && reduceMotion),
            reduceMotion: reduceMotion)
    }
}
