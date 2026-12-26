#if os(macOS)
    import Observation
    import SwiftUI

    /// Keeps where the recordings list was scrolled to while a place's rows take the place of its
    /// own. Mark the list with `keepsPositionUnderPlace`, and its first row with
    /// ``ListPositionReader``.
    @MainActor
    final class PlaceListPosition {
        /// The id of the list's first row, which a place opens from the top of.
        static let firstRow = "title"

        private struct Position {
            let row: Int
            /// How far down the row the list's visible part starts.
            let offset: CGFloat
        }

        fileprivate weak var table: NSTableView?
        fileprivate var showsPlace = false
        private var kept: Position?

        /// Keeps the position before each change of the map that can put a place in the list. By
        /// the time a view's `onChange` runs, the table holds the place's rows.
        fileprivate func follow(_ map: RecordingsMapModel) {
            withObservationTracking {
                _ = map.view
                _ = map.openPlace
            } onChange: { [weak self, weak map] in
                MainActor.assumeIsolated { self?.keep() }
                Task { @MainActor in
                    if let map { self?.follow(map) }
                }
            }
        }

        private func keep() {
            guard !showsPlace, let table else { return }
            let top = table.visibleRect.minY
            let row = table.row(at: CGPoint(x: table.bounds.midX, y: max(top, 0)))
            kept = row < 0 ? nil : Position(row: row, offset: top - table.rect(ofRow: row).minY)
        }

        /// Drops the position, which counts rows and so means nothing in a list that holds others.
        fileprivate func forget() { kept = nil }

        /// Scrolls the list back by row, since the table only estimates the height of rows it has
        /// not drawn. Returns whether there was a position to go back to.
        fileprivate func restore() -> Bool {
            guard let table, let kept, kept.row < table.numberOfRows else { return false }
            table.scroll(CGPoint(x: table.visibleRect.minX, y: table.rect(ofRow: kept.row).minY + kept.offset))
            return true
        }
    }

    /// Finds the table behind a list from inside one of its rows, since a `List` takes no
    /// `ScrollPosition`.
    struct ListPositionReader: NSViewRepresentable {
        let position: PlaceListPosition

        func makeNSView(context: Context) -> ReaderView { ReaderView(position: position) }

        func updateNSView(_ view: ReaderView, context: Context) {}

        final class ReaderView: NSView {
            private let position: PlaceListPosition

            init(position: PlaceListPosition) {
                self.position = position
                super.init(frame: .zero)
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) {
                fatalError("init(coder:) is not supported")
            }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                if let table = enclosingScrollView?.documentView as? NSTableView { position.table = table }
            }
        }
    }

    extension View {
        /// Shows each place opened on `map` from the list's first row down, and goes back to where
        /// the list was once it shows its own rows again. A list whose `rows` changed meanwhile
        /// shows from its top.
        func keepsPositionUnderPlace(
            _ position: PlaceListPosition, showsPlace: Bool, map: RecordingsMapModel?, rows: ListRowsChoice
        ) -> some View {
            modifier(KeepsPositionUnderPlace(position: position, showsPlace: showsPlace, map: map, rows: rows))
        }
    }

    /// What a person chose that decides the recordings list's rows and their order.
    struct ListRowsChoice: Equatable {
        let query: String
        let filters: RecordingsFilters
        let sort: RecordingSortChoice
    }

    private struct KeepsPositionUnderPlace: ViewModifier {
        let position: PlaceListPosition
        let showsPlace: Bool
        let map: RecordingsMapModel?
        let rows: ListRowsChoice

        func body(content: Content) -> some View {
            ScrollViewReader { proxy in
                content
                    .onChange(of: map.map(ObjectIdentifier.init), initial: true) {
                        if let map { position.follow(map) }
                    }
                    .onChange(of: rows) { position.forget() }
                    .onChange(of: showsPlace, initial: true) { former, _ in
                        position.showsPlace = showsPlace
                        guard former != showsPlace else { return }
                        if showsPlace {
                            proxy.scrollTo(PlaceListPosition.firstRow, anchor: .top)
                        } else {
                            // A turn later, once the table holds the list's own rows.
                            Task {
                                guard !position.showsPlace, !position.restore() else { return }
                                proxy.scrollTo(PlaceListPosition.firstRow, anchor: .top)
                            }
                        }
                    }
                    // Another place opened over the first.
                    .onChange(of: map?.openings) { proxy.scrollTo(PlaceListPosition.firstRow, anchor: .top) }
            }
        }
    }
#endif
