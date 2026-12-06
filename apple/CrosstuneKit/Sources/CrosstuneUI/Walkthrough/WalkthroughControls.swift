import CrosstuneAnalytics
import CrosstuneDesign
import SwiftUI

/// The page dots and the button under them, for iPhone and iPad: Continue, or Start on the last
/// page with the no-account line under it. The Mac pages from ``WalkthroughControlBar`` instead.
struct WalkthroughControls: View {
    let page: WalkthroughPage
    let start: () -> Void
    let showNextPage: () -> Void

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(spacing: spacing.stackGap) {
            PageDots(pages: WalkthroughPage.allCases, current: page, label: WalkthroughCopy.pagePosition)
                .padding(.bottom, spacing.stackGap)
            if page == .start {
                Button(WalkthroughCopy.start, action: start)
                    .buttonStyle(.filled)
                    .controlSize(.large)
                    .walkthroughDefaultAction()
                Text(WalkthroughCopy.noAccountNeeded)
                    .font(.platform(.subheadline))
                    .foregroundStyle(.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            } else {
                Button(WalkthroughCopy.continueLabel, action: showNextPage)
                    .buttonStyle(.filled)
                    .controlSize(.large)
                    .walkthroughDefaultAction()
            }
        }
    }
}
