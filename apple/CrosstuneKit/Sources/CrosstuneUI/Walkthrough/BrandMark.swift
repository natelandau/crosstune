import CrosstuneDesign
import SwiftUI

/// The mark in its colors at the size a brand page shows it, growing with the text beside it.
struct BrandMark: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var markHeight = WalkthroughLayout.welcomeMarkHeight

    var body: some View {
        Mark()
            // The mark is decoration, so at the accessibility sizes it stops growing and
            // leaves the room to the words.
            .frame(height: dynamicTypeSize.isAccessibilitySize ? WalkthroughLayout.welcomeMarkHeight : markHeight)
            .foregroundStyle(Palette.brandSecondary)
            .accessibilityHidden(true)
    }
}
