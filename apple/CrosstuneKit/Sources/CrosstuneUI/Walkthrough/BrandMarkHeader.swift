import CrosstuneDesign
import SwiftUI

/// The mark over a centered headline, rising in one after the other. Opens the walkthrough's
/// welcome screen and the signed-out page, so both read as the same brand moment.
struct BrandMarkHeader: View {
    let headline: String
    var entrance = Entrance.rises

    enum Entrance {
        case rises
        /// Rises, but under Reduce Motion both are in place from the first frame instead of fading in.
        case risesUnlessReduceMotion
        /// In place from the first frame, for a page that must cover the app at once.
        case inPlace
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.spacing) private var spacing
    @State private var entered = false

    var body: some View {
        VStack(spacing: spacing(24)) {
            BrandMark()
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

    private var startsInPlace: Bool {
        switch entrance {
        case .rises: false
        case .risesUnlessReduceMotion: reduceMotion
        case .inPlace: true
        }
    }

    private func rise(_ order: Int) -> SampleRise {
        SampleRise(order: order, isShown: entered || startsInPlace, reduceMotion: reduceMotion)
    }
}
