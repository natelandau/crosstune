import CrosstuneDesign
import SwiftUI

/// The rules for a phone tab screen's title: the large title on its own line under the toolbar
/// buttons, and a small title at the leading edge once the large title has scrolled away.
enum RootTitle {
    /// How far the list scrolls past its top inset before the small title shows. The system
    /// shrinks the inset while the large title collapses, so the distance grows only after the
    /// large title is gone, at every text size.
    static let collapseDistance = 8.0

    static func isCollapsed(scrolledPast distance: Double) -> Bool {
        distance >= collapseDistance
    }
}

/// Whether the current tab screen's large title has scrolled under the bar. The tab stack owns
/// one, and the screen's list reports into it.
@Observable @MainActor final class RootTitleCollapse {
    var isCollapsed = false
}

extension EnvironmentValues {
    /// False for a phone tab list's first layout. Supplied by `rootTitleList()`.
    @Entry var rootTitleListRowsShown = true
}

/// A phone tab list's rows, held back for the list's first layout. A tab opened for the first
/// time over a list that already has rows lays out its large title collapsed; an empty first
/// layout lets the bar expand first.
struct RootTitleListRows<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.rootTitleListRowsShown) private var shown

    var body: some View {
        if shown { content }
    }
}

#if os(iOS)
    extension View {
        /// Shows `title` large under the toolbar buttons, and small at the leading edge of the bar
        /// once `collapse` reports the large title gone, instead of the system's centered title.
        /// Inline while selecting, so the selection count never shows as a large title.
        func rootTitle(_ title: String, collapse: RootTitleCollapse) -> some View {
            modifier(RootTitleModifier(title: title, collapse: collapse))
        }

        /// Marks this list as the scroll view under a phone tab's title: it reports to the tab
        /// stack's `RootTitleCollapse` whether the large title has scrolled under the bar, and
        /// holds back its `RootTitleListRows` for its first layout. Does nothing outside a phone
        /// tab stack.
        func rootTitleList() -> some View {
            modifier(RootTitleList())
        }
    }

    private struct RootTitleModifier: ViewModifier {
        let title: String
        let collapse: RootTitleCollapse

        @Environment(\.selecting) private var selecting

        func body(content: Content) -> some View {
            // One view structure for both modes: a branch here would rebuild the screen, and
            // with it the selection that changed the mode.
            let isSelecting = selecting?.isCovered == true
            content
                .toolbarTitleDisplayMode(isSelecting ? .inline : .large)
                .toolbar {
                    if !isSelecting {
                        // In place of the system's centered collapsed title, so the large title
                        // still shows. The principal item gets the room between the leading and
                        // trailing items, so the title truncates there instead of pushing a
                        // button out of the bar.
                        ToolbarItem(placement: .principal) {
                            CollapsedTitle(title: title, collapse: collapse)
                        }
                    }
                }
        }
    }

    /// Its own view, so a collapse change redraws only the title.
    private struct CollapsedTitle: View {
        let title: String
        let collapse: RootTitleCollapse

        var body: some View {
            Text(title)
                .contentMask()
                .font(.headline)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(collapse.isCollapsed ? 1 : 0)
                .phoneAnimation(Motion.state, value: collapse.isCollapsed)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHidden(!collapse.isCollapsed)
        }
    }

    private struct RootTitleList: ViewModifier {
        @Environment(RootTitleCollapse.self) private var collapse: RootTitleCollapse?
        @State private var hasLaidOut = false

        func body(content: Content) -> some View {
            content
                .environment(\.rootTitleListRowsShown, collapse == nil || hasLaidOut)
                // A yield lets the empty first layout reach the screen before the rows arrive.
                .task {
                    guard !hasLaidOut else { return }
                    // A new list starts at its top, and a scroll geometry change reports only
                    // after its first value, so a collapse left by a replaced list would stay.
                    if collapse?.isCollapsed == true { collapse?.isCollapsed = false }
                    await Task.yield()
                    hasLaidOut = true
                }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    RootTitle.isCollapsed(scrolledPast: geometry.contentOffset.y + geometry.contentInsets.top)
                } action: { _, isCollapsed in
                    collapse?.isCollapsed = isCollapsed
                }
        }
    }
#endif
