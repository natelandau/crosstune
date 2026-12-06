#if os(macOS)
    import CrosstuneDesign
    import SwiftUI

    /// The sizes ``MacEmptyState`` and its buttons share.
    enum MacEmptyStateMetrics {
        /// The width every button and the placeholder rows share, so the stack reads as one block.
        static let columnWidth: CGFloat = 240
        static let hintMaxWidth: CGFloat = 270
        /// The placeholder rows from the top down, fading as they go.
        static let rowOpacities: [Double] = [1, 0.7, 0.4]
        static let rowSpacing: CGFloat = 10
        static let sectionSpacing: CGFloat = 22
        static let titleSpacing: CGFloat = 6
        static let actionSpacing: CGFloat = 10
        static let margin: CGFloat = 24
    }

    /// A Mac list column with nothing in it yet: still placeholder rows shaped like the items
    /// the column holds, what the column is for, and the ways to fill it. The empty Tunes and
    /// Recordings columns use it; give each of `actions` a
    /// ``SwiftUI/View/macEmptyStateButton(_:)``.
    struct MacEmptyState<Actions: View>: View {
        private typealias Metrics = MacEmptyStateMetrics

        private let row: PlaceholderRow
        private let title: String
        private let hint: String
        private let room: MacEmptyStateRoom
        private let actions: Actions

        /// The top of the state's own frame, in global coordinates.
        @State private var top: CGFloat = 0

        /// - Parameter room: The part of the column the state may use, from
        ///   ``SwiftUI/View/measuresMacEmptyStateRoom(_:isMeasuring:)`` on the column's list. The
        ///   state sits centered in its frame, but never outside the room.
        init(
            row: PlaceholderRow, title: String, hint: String, room: MacEmptyStateRoom,
            @ViewBuilder actions: () -> Actions
        ) {
            self.row = row
            self.title = title
            self.hint = hint
            self.room = room
            self.actions = actions()
        }

        var body: some View {
            // A short column drops the placeholder rows first, then scrolls, so the buttons
            // always stay in reach.
            ViewThatFits(in: .vertical) {
                VStack(spacing: Metrics.sectionSpacing) {
                    placeholderRows
                    wordsAndButtons
                }
                .padding(Metrics.margin)
                wordsAndButtons
                    .padding(Metrics.margin)
                // The scroll view spans the whole room, so its margin scrolls with the content.
                ScrollView {
                    wordsAndButtons
                        .padding(Metrics.margin)
                }
            }
            .centeredBetween(minTop: max(room.rowsBottom - top, 0), maxBottom: room.contentBottom - top)
            .onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .global).minY
            } action: {
                top = $0
            }
        }

        private var placeholderRows: some View {
            VStack(spacing: Metrics.rowSpacing) {
                ForEach(Metrics.rowOpacities.indices, id: \.self) { index in
                    PlaceholderRowView(row: row)
                        .elevation(.control)
                        .opacity(Metrics.rowOpacities[index])
                }
            }
            .frame(maxWidth: Metrics.columnWidth)
            .accessibilityHidden(true)
        }

        private var wordsAndButtons: some View {
            VStack(spacing: Metrics.sectionSpacing) {
                words
                buttons
            }
        }

        private var words: some View {
            VStack(spacing: Metrics.titleSpacing) {
                Text(title)
                    .font(MacStyle.formTitle)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(hint)
                    .font(MacStyle.body)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: Metrics.hintMaxWidth)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
        }

        private var buttons: some View {
            VStack(spacing: Metrics.actionSpacing) {
                actions
            }
        }
    }

    /// The part of a list column an empty state over it may use, in global coordinates. The
    /// default, before the list is measured, is the state's whole frame.
    struct MacEmptyStateRoom: Equatable {
        /// Where the list's own rows, such as its title and count, end.
        var rowsBottom: CGFloat = 0
        /// Where the list's room for rows ends, above any bar along its foot.
        var contentBottom: CGFloat = .infinity
    }

    extension View {
        /// Measures the room an empty state over this list may use while `isMeasuring`, so the
        /// state never covers the list's own rows or a bar along its foot. Apply it to the list
        /// itself, before any bar added with `safeAreaBar` or `safeAreaInset`, so the list's
        /// frame stops at the bar.
        func measuresMacEmptyStateRoom(_ room: Binding<MacEmptyStateRoom>, isMeasuring: Bool) -> some View {
            modifier(MacEmptyStateRoomReader(room: room, isMeasuring: isMeasuring))
        }
    }

    private struct MacEmptyStateRoomReader: ViewModifier {
        @Binding var room: MacEmptyStateRoom
        let isMeasuring: Bool
        /// How far down the list its rows reach, from the list's top. The list holds only its
        /// header rows while measured, so it never scrolls.
        @State private var rowsHeight: CGFloat?
        /// The list's frame, which already excludes the bars along its edges.
        @State private var edges: ClosedRange<CGFloat>?

        // Each transform is nil while not measuring, so it turns non-nil, and reports, as the
        // empty state appears.
        func body(content: Content) -> some View {
            content
                .onScrollGeometryChange(for: CGFloat?.self) {
                    isMeasuring ? $0.contentSize.height : nil
                } action: {
                    guard let height = $1 else { return }
                    rowsHeight = height
                    report()
                }
                .onGeometryChange(for: ClosedRange<CGFloat>?.self) {
                    guard isMeasuring else { return nil }
                    // The scroll view runs under the bars and insets its content by their
                    // heights, but the list's own frame stops at them, so no inset applies here.
                    let frame = $0.frame(in: .global)
                    return frame.minY...frame.maxY
                } action: {
                    guard let measured = $0 else { return }
                    edges = measured
                    report()
                }
        }

        /// Reports only once both measurements arrive, so the state never lays out from one alone.
        private func report() {
            guard let edges, let rowsHeight else { return }
            let measured = MacEmptyStateRoom(
                rowsBottom: edges.lowerBound + rowsHeight, contentBottom: edges.upperBound)
            if room != measured { room = measured }
        }
    }

    /// Centers its one view in the space it is offered, kept between `minTop` and `maxBottom`,
    /// both measured from the top of that space. The view is offered the height between them.
    private struct CenteredBetweenLayout: Layout {
        let minTop: CGFloat
        let maxBottom: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            proposal.replacingUnspecifiedDimensions()
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            guard let view = subviews.first else { return }
            let upper = bounds.minY + minTop
            let lower = min(bounds.maxY, bounds.minY + maxBottom)
            let room = max(lower - upper, 0)
            let size = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: room))
            let top = max(min(bounds.midY - size.height / 2, lower - size.height), upper)
            view.place(
                at: CGPoint(x: bounds.midX, y: top), anchor: .top,
                proposal: ProposedViewSize(width: bounds.width, height: size.height))
        }
    }

    extension View {
        fileprivate func centeredBetween(minTop: CGFloat, maxBottom: CGFloat) -> some View {
            CenteredBetweenLayout(minTop: minTop, maxBottom: maxBottom) { self }
        }
    }

    extension View {
        /// Draws an empty state's button in `role` at the large size, with a larger label, at
        /// the width every button in the stack shares, narrowing with a narrow column.
        func macEmptyStateButton(_ role: MacButtonStyle.Role) -> some View {
            buttonStyle(.mac(role, size: .large))
                .environment(\.macButtonFillsWidth, true)
                .environment(\.macButtonLabelFont, MacStyle.lead.weight(.semibold))
                .frame(maxWidth: MacEmptyStateMetrics.columnWidth)
        }
    }
#endif
