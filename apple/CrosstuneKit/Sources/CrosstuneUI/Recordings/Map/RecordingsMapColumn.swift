import CrosstuneDesign
import SwiftUI

/// The detail column beside the Recordings list, with the map in place of its placeholder while
/// Map is chosen. A page opened there covers the map, which stays under it, so closing the page
/// shows the map as it was left.
struct RecordingsMapColumn<Page: View>: View {
    /// Nil beside a list of anything but recordings, where the page or the placeholder shows alone.
    let map: RecordingsMapModel?
    /// Whether the column shows a page, rather than its placeholder.
    let hasPage: Bool
    /// The page or the placeholder, given whether the map lies under it.
    @ViewBuilder let page: (_ isOverMap: Bool) -> Page

    @Environment(RecordingsModel.self) private var model: RecordingsModel?

    var body: some View {
        // With no recordings there is no choice of Map, and the placeholder stays.
        let showsMap = map?.view == .map && model?.hasNoRecordings == false
        ZStack {
            if showsMap, let model, let map {
                RecordingsMapBesideList(model: model, map: map)
                    .modifier(ReportsMapOnShow(isCovered: hasPage))
                    .opacity(hasPage ? 0 : 1)
                    .disabled(hasPage)
                    .accessibilityHidden(hasPage)
            }
            if hasPage || !showsMap { page(showsMap) }
        }
        #if os(iOS)
            // The map has no title or toolbar, so an empty bar would only push its buttons down.
            .toolbarVisibility(showsMap && !hasPage ? .hidden : .automatic, for: .navigationBar)
        #endif
    }
}

/// The map over the whole of its column, under the column's bars, with its controls in the clear
/// part of its top.
private struct RecordingsMapBesideList: View {
    let model: RecordingsModel
    let map: RecordingsMapModel

    @State private var finder = PositionFinder()

    var body: some View {
        // Which places show is known only once the store is read.
        if !model.isRead {
            Palette.pageBackground
                .ignoresSafeArea()
        } else if model.hasPlaces {
            GeometryReader { geometry in
                RecordingsMapView(model: map, coveredEdges: geometry.safeAreaInsets) {
                    map.open(nil)
                    finder.clearNote()
                }
                .ignoresSafeArea()
                #if os(iOS)
                    .overlay {
                        MapControlRow {
                            if let note = model.withoutLocationNote(map) { WithoutLocationButton(note: note) }
                            Spacer(minLength: 0)
                            PositionButton(finder: finder, map: map)
                        }
                    }
                    .overlay { MapNote(finder: finder, map: map) }
                #endif
            }
            #if os(iOS)
                // The keyboard covers the map rather than moving it.
                .ignoresSafeArea(.keyboard)
            #else
                .modifier(MapPaneBar(note: model.withoutLocationNote(map), finder: finder, map: map))
            #endif
        } else {
            NoLocationsMessage()
                .pageBackground()
        }
    }
}

#if os(macOS)
    /// The narrowest the Mac's map gets: room for the pane bar's controls in full, with a count of
    /// three digits, and so for Apple's mark.
    let macMapMinimumWidth: CGFloat = 360

    /// The map's controls in its column's pane bar, and its zoom in the View menu.
    private struct MapPaneBar: ViewModifier {
        let note: ListHeaderNote?
        let finder: PositionFinder
        let map: RecordingsMapModel

        @Environment(\.mapIsOnShow) private var isOnShow

        func body(content: Content) -> some View {
            let zoom = MapZoomActions(map)
            content
                .paneBar(slot: PaneBarLayout.slotWidth(icons: 3)) {
                    HStack(spacing: 0) {
                        if let note { WithoutLocationButton(note: note) }
                        Spacer(minLength: 0)
                    }
                } _: {
                    PositionButton(finder: finder, map: map)
                    zoomButton(ZoomControl.zoomOut, systemImage: "minus", action: zoom.zoomOut)
                    zoomButton(ZoomControl.zoomIn, systemImage: "plus", action: zoom.zoomIn)
                        // The menu's Command-Plus, for a press without Shift.
                        .keyboardShortcut(isOnShow ? KeyboardShortcut("=") : nil)
                }
                .frame(minWidth: macMapMinimumWidth)
                .focusedSceneValue(\.mapZoom, isOnShow ? zoom : nil)
        }

        private func zoomButton(_ name: String, systemImage: String, action: MenuAction) -> some View {
            Button(name, systemImage: systemImage) { action() }
                .labelStyle(.iconOnly)
                .help(name)
        }
    }
#endif

/// The count of the listed recordings the map cannot show, which opens them in the list.
private struct WithoutLocationButton: View {
    let note: ListHeaderNote

    var body: some View {
        Button(action: note.action) {
            ListHeaderNoteLabel(note: note)
                .mapTextButtonLabel()
        }
        .mapTextButton()
    }
}
