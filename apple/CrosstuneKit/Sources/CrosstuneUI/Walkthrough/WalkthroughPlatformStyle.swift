import CrosstuneDesign
import SwiftUI

extension View {
    /// Give a walkthrough or signed-out page the Mac's whole window: no title, no toolbar
    /// background, a minimum size the page fits, and the page background under the title bar.
    /// Returns the view unchanged on iPhone and iPad.
    func walkthroughWindow() -> some View {
        #if os(macOS)
            frame(
                minWidth: WalkthroughLayout.macMinimumWindowSize.width,
                minHeight: WalkthroughLayout.macMinimumWindowSize.height
            )
            .background { Palette.pageBackground.ignoresSafeArea() }
            .toolbar(removing: .title)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        #else
            self
        #endif
    }

    /// Style a page headline: the Mac's column title with its tracking, or the iPhone and iPad
    /// bold title.
    func walkthroughHeadlineStyle() -> some View {
        #if os(macOS)
            font(.platform(.title2, mac: .columnTitle)).bold().tracking(MacStyle.columnTitleTracking)
        #else
            font(.platform(.title2)).bold()
        #endif
    }

    /// Widen a large button's label to the Mac's least page button width, so Back, Continue,
    /// Start, and the signed-out page's filled button match. Apply it to the label, inside the
    /// button, so the fill grows with it. Returns the label unchanged on iPhone and iPad.
    func walkthroughPrimaryButtonWidth() -> some View {
        #if os(macOS)
            frame(
                minWidth: WalkthroughLayout.macPrimaryButtonMinWidth - 2 * MacButtonStyle.horizontalPadding(.large))
        #else
            self
        #endif
    }

    /// Make Return press the page's filled button on the Mac. iPad's hardware keyboard keeps its
    /// own behavior.
    func walkthroughDefaultAction() -> some View {
        #if os(macOS)
            keyboardShortcut(.defaultAction)
        #else
            self
        #endif
    }
}
