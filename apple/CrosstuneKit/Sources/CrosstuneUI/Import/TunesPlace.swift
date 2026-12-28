#if os(iOS)
    import SwiftUI
    import UIKit

    /// Scrolls the review's form as far as questions that come, go, or change their height move the
    /// tunes under them. The form does not say where its rows are, so each row of a tune has a
    /// ``TuneRowMarker`` that does.
    @MainActor
    @Observable
    final class TunesPlace {
        /// Changes when the page is about to show something else, so it can call ``follow()`` after.
        private(set) var changeCount = 0

        @ObservationIgnored private let markers = NSHashTable<TuneRowMarker.MarkerView>.weakObjects()
        /// How far each row in view was from the top of the screen before the change, by its key.
        @ObservationIgnored private var tops: [String: CGFloat] = [:]
        /// The row that the person types in, by its key.
        @ObservationIgnored private var rowInUse: String?

        fileprivate func add(_ marker: TuneRowMarker.MarkerView) { markers.add(marker) }

        /// Call it before the page shows a change of the review. An answer leaves the page where it is.
        func reviewWillChange(isAnswer: Bool) {
            tops = isAnswer ? [:] : Dictionary(rowsInView().map { ($0.row, $0.top) }) { first, _ in first }
            rowInUse = markers.allObjects.first(where: \.isRowInUse)?.row
            if !tops.isEmpty { changeCount += 1 }
        }

        /// Scrolls the page as far as the change moved the tunes and as its content allows.
        func follow() {
            followOnce()
            // The form can find the real height of a new row only after this layout.
            Task {
                followOnce()
                tops = [:]
            }
        }

        private func followOnce() {
            guard let scrollView = markers.allObjects.lazy.compactMap(\.scrollView).first, !scrollView.isTracking,
                !scrollView.isDecelerating
            else { return }
            scrollView.layoutIfNeeded()
            // Else the first row, since a row that grows with the change moves the ones under it.
            let rows = rowsInView().filter { tops[$0.row] != nil }
            guard let row = rows.first(where: { $0.row == rowInUse }) ?? rows.min(by: { $0.top < $1.top }),
                let before = tops[row.row]
            else { return }
            let insets = scrollView.adjustedContentInset
            let end = scrollView.contentSize.height + insets.bottom - scrollView.bounds.height
            var change = row.top - before
            if row.row == rowInUse {
                // A row that grew must not end under the keyboard, nor start above the page.
                let hidden = row.bottom - (scrollView.bounds.height - insets.bottom)
                change = max(change, min(hidden, row.top - insets.top))
            }
            let offset = max(min(scrollView.contentOffset.y + change, end), -insets.top)
            // Also when the page is there already: typing makes the system scroll to the text, from
            // where the text was before the change, and only this call ends that scroll.
            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: offset), animated: false)
        }

        private func rowsInView() -> [(row: String, top: CGFloat, bottom: CGFloat)] {
            markers.allObjects.compactMap { marker in
                marker.edgesInView.map { (marker.row, $0.top, $0.bottom) }
            }
        }
    }

    /// Says where the row of one tune is, from behind it.
    struct TuneRowMarker: UIViewRepresentable {
        let row: String
        let place: TunesPlace

        func makeUIView(context: Context) -> MarkerView {
            let view = MarkerView()
            view.isUserInteractionEnabled = false
            place.add(view)
            return view
        }

        func updateUIView(_ view: MarkerView, context: Context) { view.row = row }

        final class MarkerView: UIView {
            fileprivate(set) var row = ""

            /// The form's own scroll view, not the one of a row that scrolls sideways.
            fileprivate var scrollView: UICollectionView? { container() }

            /// How far the top of this view and the end of its row are from the top of the form on the
            /// screen, or nil out of view.
            fileprivate var edgesInView: (top: CGFloat, bottom: CGFloat)? {
                guard let scrollView, let cell: UICollectionViewCell = container(),
                    scrollView.visibleCells.contains(cell)
                else { return nil }
                let offset = scrollView.contentOffset.y
                return (convert(bounds, to: scrollView).minY - offset, cell.frame.maxY - offset)
            }

            fileprivate var isRowInUse: Bool {
                guard let cell: UICollectionViewCell = container() else { return false }
                return Self.holdsFirstResponder(cell)
            }

            private static func holdsFirstResponder(_ view: UIView) -> Bool {
                view.isFirstResponder || view.subviews.contains(where: holdsFirstResponder)
            }

            private func container<Container: UIView>() -> Container? {
                sequence(first: self as UIView, next: \.superview).lazy.compactMap { $0 as? Container }.first
            }
        }
    }
#endif
