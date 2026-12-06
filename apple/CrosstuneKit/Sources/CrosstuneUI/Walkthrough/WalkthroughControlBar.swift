import CrosstuneDesign
import SwiftUI

#if os(macOS)
    /// The Mac walkthrough's window controls along the bottom of the window: Sign in, the page
    /// dots, then Skip, Back, and Continue or Start. Keep it outside the page's scroll view, so
    /// the page scrolls above it and it never scrolls.
    struct WalkthroughControlBar: View {
        let page: WalkthroughPage
        let showsSkip: Bool
        let showsBack: Bool
        /// Jumps to a dot's page.
        let showPage: (WalkthroughPage) -> Void
        let skip: () -> Void
        let signIn: () -> Void
        let showPreviousPage: () -> Void
        let showNextPage: () -> Void
        /// Opens the app with no account.
        let start: () -> Void

        var body: some View {
            // The two sides split the room the dots leave, so the dots stay centered in the
            // window while VoiceOver still reads Sign in, the dots, then the page buttons.
            HStack(spacing: WalkthroughLayout.macControlBarGap) {
                Button(WalkthroughCopy.signIn, action: signIn)
                    .buttonStyle(.mac(.neutral))
                    .frame(maxWidth: .infinity, alignment: .leading)
                PageDots(
                    pages: WalkthroughPage.allCases, current: page, label: WalkthroughCopy.pagePosition,
                    show: showPage
                )
                pageButtons
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, WalkthroughLayout.margin)
            .frame(maxWidth: .infinity)
            .frame(height: WalkthroughLayout.macControlBarHeight)
            .background(Palette.surface)
            .macSurfaceContainer()
            .overlay(alignment: .top) { Divider().overlay(Palette.border) }
        }

        private var pageButtons: some View {
            HStack(spacing: WalkthroughLayout.macControlBarGap) {
                if showsSkip {
                    Button(WalkthroughCopy.skip, action: skip)
                        .buttonStyle(.macPlain)
                        .transition(.opacity)
                }
                if showsBack {
                    Button(action: showPreviousPage) {
                        Text(WalkthroughCopy.back).walkthroughPrimaryButtonWidth()
                    }
                    .buttonStyle(.mac(.neutral, size: .large))
                    .transition(.opacity)
                }
                let isStart = page == .start
                Button(action: isStart ? start : showNextPage) {
                    Text(isStart ? WalkthroughCopy.start : WalkthroughCopy.continueLabel)
                        .walkthroughPrimaryButtonWidth()
                }
                .buttonStyle(.mac(.primary, size: .large))
                .walkthroughDefaultAction()
            }
        }
    }
#endif
