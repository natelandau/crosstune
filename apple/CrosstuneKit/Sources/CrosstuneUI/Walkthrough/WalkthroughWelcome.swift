#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// The screen before the walkthrough's first page: the mark over the welcome headline,
    /// centered. It has no controls and ignores taps.
    struct WalkthroughWelcome: View {
        var body: some View {
            BrandMarkHeader(headline: WalkthroughCopy.welcomeHeadline, isInPlaceUnderReduceMotion: true)
                .padding(.horizontal, WalkthroughLayout.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    #Preview("Welcome") {
        WalkthroughWelcome()
            .pageBackground()
    }
#endif
