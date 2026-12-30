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
        /// How far the ends of each row in view were from the top of the screen before the change, by the
        /// row's key.
        @ObservationIgnored private var edges: [String: (top: CGFloat, bottom: CGFloat)] = [:]
        /// The row that the person types in, by its key.
        @ObservationIgnored private var rowInUse: String?
        /// Whether the change is what the person types in ``rowInUse``.
        @ObservationIgnored private var isTyping = false
        @ObservationIgnored private var isKeyboardShown = false
        /// The row, by its key, whose title took the focus while there was no keyboard yet.
        @ObservationIgnored private var rowWaitingForKeyboard: String?
        /// The row, by its key, whose title has the focus, until the person scrolls it out of view.
        @ObservationIgnored private var rowToKeepInView: String?

        fileprivate func add(_ marker: TuneRowMarker.MarkerView) { markers.add(marker) }

        /// Brings the row of a title that takes the focus above the keyboard, once the keyboard is there.
        /// The system scrolls to a field that wraps only once its text changes.
        func titleTookFocus(row: String) {
            rowToKeepInView = row
            if isKeyboardShown { showRowInUse() } else { rowWaitingForKeyboard = row }
        }

        /// A keyboard that opens later is for something else, and must not move the page.
        func titleLostFocus(row: String) {
            // The next title can take the focus before this one says that it lost it.
            if rowWaitingForKeyboard == row { rowWaitingForKeyboard = nil }
            if rowToKeepInView == row { rowToKeepInView = nil }
        }

        func keyboardDidShow() {
            isKeyboardShown = true
            if rowWaitingForKeyboard != nil {
                rowWaitingForKeyboard = nil
                showRowInUse()
            } else {
                keepRowInView()
            }
        }

        /// Call it when the height of the form or what covers its end changes, as in a rotation. The form
        /// can take its new size before or after the keyboard shows again.
        func visibleAreaDidChange() {
            if isKeyboardShown { keepRowInView() }
        }

        /// Call it when the person ends a scroll, which can move the row in use out of view or back.
        func personDidScroll() {
            guard let scrollView, let marker = markers.allObjects.first(where: \.isRowInUse) else { return }
            let isInView =
                marker.edgesInView.map {
                    $0.bottom > scrollView.adjustedContentInset.top && $0.bottom <= visibleEnd(of: scrollView) + 1
                } ?? false
            rowToKeepInView = isInView ? marker.row : nil
        }

        private func keepRowInView() {
            // The page must not move while the person reads elsewhere.
            guard rowToKeepInView != nil else { return }
            showRowInUse(animated: false)
            // The form can find the real heights of the rows that this shows only after this layout.
            Task {
                if rowToKeepInView != nil { showRowInUse(animated: false) }
            }
        }

        func keyboardWillHide() { isKeyboardShown = false }

        private func showRowInUse(animated: Bool = !UIAccessibility.isReduceMotionEnabled) {
            guard let scrollView, !scrollView.isTracking else { return }
            if !animated { scrollView.layoutIfNeeded() }
            guard let row = markers.allObjects.first(where: \.isRowInUse)?.edgesInView else { return }
            let distance = distanceIntoView(from: row.top, to: row.bottom, in: scrollView)
            guard distance > 0 else { return }
            scrollView.setContentOffset(
                CGPoint(x: scrollView.contentOffset.x, y: scrollView.contentOffset.y + distance), animated: animated)
        }

        /// Call it before the page shows a change of the review. An answer leaves the page where it is.
        func reviewWillChange(_ change: ReviewSession.Change) {
            let rows = change == .answer ? [] : rowsInView()
            edges = Dictionary(rows.map { ($0.row, ($0.top, $0.bottom)) }) { first, _ in first }
            rowInUse = markers.allObjects.first(where: \.isRowInUse)?.row
            isTyping = rowInUse.map { change == .title(row: $0) } ?? false
            // The page scrolls back to what the person types.
            if isTyping { rowToKeepInView = rowInUse }
            if !edges.isEmpty { changeCount += 1 }
        }

        /// Scrolls the page as far as the change moved the tunes and as its content allows.
        func follow() {
            followOnce()
            // The form can find the real height of a new row only after this layout.
            Task {
                followOnce()
                edges = [:]
            }
        }

        private func followOnce() {
            guard let scrollView, !scrollView.isTracking, !scrollView.isDecelerating else { return }
            scrollView.layoutIfNeeded()
            // Else the first row, since a row that grows with the change moves the ones under it.
            let rows = rowsInView().filter { edges[$0.row] != nil }
            guard let row = rows.first(where: { $0.row == rowInUse }) ?? rows.min(by: { $0.top < $1.top }),
                let before = edges[row.row]
            else { return }
            let insets = scrollView.adjustedContentInset
            let end = scrollView.contentSize.height + insets.bottom - scrollView.bounds.height
            var change = row.top - before.top
            // The page must not jump to a row that the keyboard covers while the person reads elsewhere.
            // The extra point is for a row that ends right at the keyboard, after rounding.
            if row.row == rowInUse, isTyping || before.bottom <= visibleEnd(of: scrollView) + 1 {
                // A row that grew must not end under the keyboard.
                change = max(change, distanceIntoView(from: row.top, to: row.bottom, in: scrollView))
            }
            let offset = max(min(scrollView.contentOffset.y + change, end), -insets.top)
            // Also when the page is there already: typing makes the system scroll to the text, from
            // where the text was before the change, and only this call ends that scroll.
            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: offset), animated: false)
        }

        private var scrollView: UICollectionView? {
            markers.allObjects.lazy.compactMap(\.scrollView).first
        }

        /// How far the top of the keyboard, or the end of the page without one, is from the top of the form.
        private func visibleEnd(of scrollView: UIScrollView) -> CGFloat {
            scrollView.bounds.height - scrollView.adjustedContentInset.bottom
        }

        /// How far the page must scroll until the end of a row is in view, with its top still on the page.
        /// Negative when there is room under the row.
        private func distanceIntoView(from top: CGFloat, to bottom: CGFloat, in scrollView: UIScrollView) -> CGFloat {
            min(bottom - visibleEnd(of: scrollView), top - scrollView.adjustedContentInset.top)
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
