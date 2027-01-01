import SwiftUI

#if os(iOS)
    extension View {
        /// Fades out each `fadesWhenPushed()` heading of this plain list as the next heading pushes
        /// it up. The system draws pinned headings over the toolbar, so without this one pushed past
        /// the list's top covers the title and the status bar.
        func fadesPushedHeadings() -> some View {
            modifier(PushedHeadingsList())
        }

        /// Marks a section's heading as one that `fadesPushedHeadings()` fades.
        func fadesWhenPushed() -> some View {
            modifier(PushedHeading())
        }
    }

    /// Where a list's headings stay pinned. An object, so the inset a collapsing large title
    /// changes on every frame redraws only the headings, not the list.
    @Observable private final class PinnedHeadingTop {
        /// The distance below the list's top edge.
        var inset: CGFloat = 0
    }

    private struct PushedHeadingsList: ViewModifier {
        @State private var pinnedTop = PinnedHeadingTop()

        func body(content: Content) -> some View {
            content
                .environment(pinnedTop)
                .onScrollGeometryChange(for: CGFloat.self) {
                    $0.contentInsets.top
                } action: { _, inset in
                    pinnedTop.inset = inset
                }
        }
    }

    private struct PushedHeading: ViewModifier {
        /// Nil in a list without `fadesPushedHeadings()`, which leaves its headings as they are.
        @Environment(PinnedHeadingTop.self) private var pinnedTop: PinnedHeadingTop?

        func body(content: Content) -> some View {
            content.visualEffect { [inset = pinnedTop?.inset] heading, geometry in
                guard let inset else { return heading.opacity(1) }
                let pushed = inset - geometry.frame(in: .scrollView).minY
                return heading.opacity(1 - min(max(pushed / max(geometry.size.height, 1), 0), 1))
            }
        }
    }
#endif
