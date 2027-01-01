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

/// Whether the current tab screen shows its title small. The tab stack owns one, and the
/// screen's list reports into it.
@Observable @MainActor final class RootTitleCollapse {
    /// What keeps the title small wherever the list is.
    enum Hold {
        /// A map covers the list.
        case map
        /// This tab's own list is selecting, and the count of selected rows is the title.
        case selection
    }

    /// Whether the large title has scrolled under the bar.
    var isCollapsed = false
    /// Whether the screen draws its title and its bar's buttons itself, over its list and the map
    /// beside it on a phone held sideways. The bar shows only for a selection's controls: over a map
    /// it blurs the map's top, and it takes the taps meant for what is under it.
    var isDrawnByScreen = false
    private(set) var holds: Set<Hold> = []

    var isSmall: Bool { isCollapsed || !holds.isEmpty }

    /// Adds or ends one reason for the small title. The others stay.
    func setHold(_ hold: Hold, _ isHeld: Bool) {
        if isHeld { holds.insert(hold) } else { holds.remove(hold) }
    }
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
    /// Where a root screen's title shows.
    enum RootTitlePlacement {
        /// Large under the toolbar buttons of a tab, and small in the bar once scrolled.
        case tab
        /// On the line of the toolbar buttons of an iPad's column.
        case column
        /// On its own line under the toolbar buttons of an iPad's column.
        case columnOwnLine
    }

    extension View {
        /// Shows `title` large under the toolbar buttons, and small at the leading edge of the bar
        /// once `collapse` reports the large title gone, instead of the system's centered title.
        /// Inline while selecting, so the selection count never shows as a large title.
        /// A column `placement` gives the title of an iPad's column instead, for a screen that
        /// changes between the two and must stay the same view.
        func rootTitle(
            _ title: String, collapse: RootTitleCollapse, placement: RootTitlePlacement = .tab
        ) -> some View {
            modifier(RootTitleModifier(title: title, collapse: collapse, placement: placement))
        }

        /// Marks this list as the scroll view under a phone tab's title: it reports to the tab
        /// stack's `RootTitleCollapse` whether the large title has scrolled under the bar and
        /// whether its rows are being selected, and holds back its `RootTitleListRows` for its
        /// first layout. Does nothing outside a phone tab stack.
        func rootTitleList(isSelecting: Bool = false) -> some View {
            modifier(RootTitleList(isSelecting: isSelecting))
        }
    }

    private struct RootTitleModifier: ViewModifier {
        let title: String
        let collapse: RootTitleCollapse
        let placement: RootTitlePlacement

        private var isInColumn: Bool { placement != .tab }

        private var displayMode: ToolbarTitleDisplayMode {
            switch placement {
            case .tab: collapse.holds.isEmpty ? .large : .inline
            case .column: .inlineLarge
            case .columnOwnLine: .large
            }
        }

        /// Whether the bar has no large title to open.
        private var isHeldSmall: Bool {
            switch placement {
            case .tab: !collapse.holds.isEmpty
            case .column: true
            case .columnOwnLine: false
            }
        }

        func body(content: Content) -> some View {
            // One view structure for every mode: a branch here would rebuild the screen, and
            // with it the selection that changed the mode.
            let isSelecting = collapse.holds.contains(.selection)
            let hidesBar = !isInColumn && collapse.isDrawnByScreen && !isSelecting
            content
                .toolbarTitleDisplayMode(displayMode)
                .toolbarVisibility(hidesBar ? .hidden : .automatic, for: .navigationBar)
                .background { LargeTitleOpener(collapse: collapse, isHeld: isHeldSmall) }
                .toolbar {
                    if !isInColumn, !isSelecting {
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

    /// Opens the large title once nothing holds it small. The bar alone opens it only as the list
    /// scrolls, so a list at its top would have no title, and a list too short to scroll never.
    private struct LargeTitleOpener: UIViewControllerRepresentable {
        let collapse: RootTitleCollapse
        let isHeld: Bool

        func makeUIViewController(context: Context) -> Controller { Controller() }

        func updateUIViewController(_ controller: Controller, context: Context) {
            let wasHeld = controller.isHeld
            controller.isHeld = isHeld
            guard wasHeld, !isHeld else { return }
            // A turn later, once the bar has the large display mode again.
            Task {
                guard !controller.isHeld, !collapse.isCollapsed else { return }
                controller.navigationController?.navigationBar.sizeToFit()
            }
        }

        final class Controller: UIViewController {
            var isHeld = false
        }
    }

    /// Its own view, so a collapse change redraws only the title.
    private struct CollapsedTitle: View {
        let title: String
        let collapse: RootTitleCollapse

        var body: some View {
            let isShown = collapse.isSmall
            Text(title)
                .contentMask()
                .font(.headline)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(isShown ? 1 : 0)
                .phoneAnimation(Motion.state, value: isShown)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHidden(!isShown)
        }
    }

    private struct RootTitleList: ViewModifier {
        let isSelecting: Bool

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
                .onChange(of: isSelecting, initial: true) { collapse?.setHold(.selection, isSelecting) }
        }
    }
#endif
