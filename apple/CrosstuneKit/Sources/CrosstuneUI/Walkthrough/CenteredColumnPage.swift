import CrosstuneDesign
import SwiftUI

/// A full-window page with one centered column, as the signed-out page lays out. Use it for a
/// page that stands in place of the app. It scrolls when the text size leaves the column taller
/// than the window, so the buttons stay reachable.
struct CenteredColumnPage<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.spacing) private var spacing

    var body: some View {
        GeometryReader { window in
            ScrollView {
                content
                    .frame(maxWidth: WalkthroughLayout.columnMaxWidth)
                    .padding(.horizontal, WalkthroughLayout.margin)
                    .padding(.vertical, spacing(16))
                    .frame(maxWidth: .infinity, minHeight: window.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .pageBackground()
    }
}
