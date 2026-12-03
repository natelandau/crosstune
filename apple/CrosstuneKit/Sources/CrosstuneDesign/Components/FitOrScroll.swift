import SwiftUI

/// Centers `content` in the room left over, and scrolls it once that room is too small, as at the
/// largest text sizes. Use it between a sheet's title and its pinned controls, so the text is never
/// cut and the controls never leave the sheet. Text in `content` that must be read whole takes
/// `fixedSize(horizontal: false, vertical: true)`.
package struct FitOrScroll<Content: View>: View {
    private let margin: CGFloat
    private let start: UnitPoint
    private let content: Content

    /// - Parameters:
    ///   - margin: The space above and below `content`, given up once shrinking
    ///     text is not enough and before `content` scrolls.
    ///   - start: The end of `content` a scroll opens at, for content whose text comes last.
    package init(margin: CGFloat, start: UnitPoint = .top, @ViewBuilder content: () -> Content) {
        self.margin = margin
        self.start = start
        self.content = content()
    }

    package var body: some View {
        ViewThatFits(in: .vertical) {
            SmallestHeightFirst { content }
                .padding(.vertical, margin)
            SmallestHeightFirst { content }
            ScrollView {
                content.frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(start)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The controls around it take their room first.
        .layoutPriority(-1)
    }
}

/// Gives its smallest height as its ideal one. `ViewThatFits` judges by the ideal height, which
/// would rule out content that fits once its scalable text shrinks.
private struct SmallestHeightFirst: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let height = proposal.height ?? 0
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: height)) }
        return CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(
                at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(bounds.size))
        }
    }
}
