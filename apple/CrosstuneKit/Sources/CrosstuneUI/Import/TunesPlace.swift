import SwiftUI

#if os(macOS)
    import AppKit

    /// Keeps the tunes of the review where they are on the screen while the questions over them come,
    /// go, or change their height.
    @MainActor
    @Observable
    final class TunesPlace {
        /// Where the tunes stand in the content, or nil until the questions have a height.
        private(set) var tunesTop: CGFloat?
        var scroll = ScrollPosition()
        @ObservationIgnored fileprivate weak var scrollView: NSScrollView?
        /// The space that the questions need over the tunes, and the width of the page.
        @ObservationIgnored private var needed = CGSize.zero
        @ObservationIgnored private var lastChange = ReviewSession.Change.other

        /// Call it before the page shows a change of the review.
        func reviewWillChange(_ change: ReviewSession.Change) { lastChange = change }

        /// Takes the space that the questions need over the tunes, and the width of the page.
        func questionsChanged(needed: CGSize) {
            let isResized = needed.width != self.needed.width
            self.needed = needed
            guard let top = tunesTop, let visible = scrollView?.contentView.bounds else {
                tunesTop = needed.height
                return
            }
            let showsQuestions = visible.minY < top
            let showsTunes = top < visible.maxY
            // The person works in the questions, or reads them, so the questions stay still.
            if showsQuestions, lastChange == .answer || isResized || !showsTunes {
                tunesTop = needed.height
            } else {
                move(to: needed.height)
            }
        }

        /// Gives up the free space over the tunes that held them in place.
        func removeFreeSpace() {
            if let tunesTop, tunesTop > needed.height {
                move(to: needed.height, canAddSpace: false)
            }
        }

        /// Moves the tunes in the content and scrolls as far. Where the content has too little over the
        /// tunes to scroll so far, free space takes its place.
        private func move(to top: CGFloat, canAddSpace: Bool = true) {
            guard let scrollView else { return }
            let clip = scrollView.contentView
            let now = clip.bounds.minY
            let distance = top - (tunesTop ?? top)
            let offset = max(now + distance, 0)
            tunesTop = top + (canAddSpace ? max(-now - distance, 0) : 0)
            guard offset != now else { return }
            keepTyping(in: scrollView.window)
            // The tunes and the scroll view move one after the other, before anything is drawn. The
            // lazy stack of the tunes hides a row that is out of view in between. So the tunes go first
            // on the way down, and the scroll view on the way up.
            if offset > now {
                scroll.scrollTo(y: offset)
            } else {
                clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: offset))
                scrollView.reflectScrolledClipView(clip)
            }
        }

        /// Puts the insertion point back after the move when its field was hidden in between, as a row
        /// at an edge of the view is. A field that is hidden gives up its focus.
        private func keepTyping(in window: NSWindow?) {
            guard let editor = window?.firstResponder as? NSTextView, let field = editor.delegate as? NSTextField
            else { return }
            let selection = editor.selectedRange()
            Task { [weak field] in
                guard let field, let window = field.window, field.currentEditor() == nil,
                    window.firstResponder === window, window.makeFirstResponder(field)
                else { return }
                field.currentEditor()?.selectedRange = selection
            }
        }
    }

    /// Gives a ``TunesPlace`` the scroll view that this view is in.
    struct TunesScrollViewReader: NSViewRepresentable {
        let place: TunesPlace

        func makeNSView(context: Context) -> ReaderView { ReaderView(place: place) }

        func updateNSView(_ view: ReaderView, context: Context) {}

        final class ReaderView: NSView {
            private let place: TunesPlace

            init(place: TunesPlace) {
                self.place = place
                super.init(frame: .zero)
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) {
                fatalError("init(coder:) is not supported")
            }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                place.scrollView = enclosingScrollView
            }

            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
    }
#else
    import UIKit

    /// Keeps the tunes of the review where they are on the screen while the questions over them come,
    /// go, or change their height. The form of the page does not say where its rows are, so each row of
    /// a tune has a ``TuneRowMarker`` that does.
    @MainActor
    @Observable
    final class TunesPlace {
        /// The free space over the page, where the page has too little over the tunes to scroll as far
        /// as they moved.
        private(set) var freeSpace: CGFloat = 0
        /// Changes when the page is about to show something else, so it can call ``putBack()`` after.
        private(set) var changeCount = 0

        @ObservationIgnored private let markers = NSHashTable<TuneRowMarker.MarkerView>.weakObjects()
        @ObservationIgnored private var held: Held?

        /// Where the rows on the screen were before a change.
        private struct Held {
            /// The row that the person works in, if one is known.
            let row: String?
            /// How far each row was from the top of the screen, by its key.
            let tops: [String: CGFloat]
        }

        fileprivate func add(_ marker: TuneRowMarker.MarkerView) { markers.add(marker) }

        /// Call it before the page shows a change of the review.
        func reviewWillChange(_ change: ReviewSession.Change) {
            held = nil
            var row: String?
            switch change {
            // The person works in the questions, which stay where they are.
            case .answer: return
            case .tune(let key): row = key
            case .other: break
            }
            let visible = markers.allObjects.filter(\.isOnScreen)
            // With no tune on the screen the person reads the questions.
            guard !visible.isEmpty else { return }
            held = Held(
                row: row, tops: Dictionary(visible.map { ($0.row, $0.top) }, uniquingKeysWith: { first, _ in first }))
            changeCount += 1
        }

        /// Scrolls the page as far as the change moved the tunes.
        func putBack() {
            putBackOnce()
            // The form can find the real height of a new row only after this layout.
            Task {
                putBackOnce()
                held = nil
            }
        }

        private func putBackOnce() {
            guard let held else { return }
            let known = markers.allObjects.filter { $0.scrollView != nil && held.tops[$0.row] != nil }
            // A row can grow with the change, which moves only the rows under it.
            guard let marker = known.first(where: { $0.row == held.row }) ?? known.min(by: { $0.top < $1.top }),
                let before = held.tops[marker.row], let scrollView = marker.scrollView,
                !scrollView.isTracking, !scrollView.isDecelerating
            else { return }
            scrollView.layoutIfNeeded()
            let distance = marker.top - before
            guard abs(distance) >= 0.5 else { return }
            let offset = scrollView.contentOffset.y + distance
            let least = -scrollView.adjustedContentInset.top
            if offset < least { freeSpace += least - offset }
            scrollView.contentOffset.y = offset
        }

        /// Gives up the free space over the page that held the tunes in place.
        func removeFreeSpace() {
            if freeSpace > 0 { freeSpace = 0 }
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

            /// The scroll view of the page, which is the outer one of a row that scrolls sideways.
            fileprivate var scrollView: UIScrollView? {
                sequence(first: self as UIView, next: \.superview).lazy.compactMap { $0 as? UICollectionView }.first
            }

            /// How far this view is from the top of the scroll view on the screen.
            fileprivate var top: CGFloat {
                guard let scrollView else { return 0 }
                return convert(bounds, to: scrollView).minY - scrollView.contentOffset.y
            }

            fileprivate var isOnScreen: Bool {
                guard window != nil, let scrollView else { return false }
                return convert(bounds, to: scrollView).intersects(scrollView.bounds)
            }
        }
    }
#endif
