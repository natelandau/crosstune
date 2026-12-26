import CrosstuneDesign
import SwiftUI

extension View {
    /// Shows the window's own banners over this view while it is on screen: the Added banner, and the
    /// one for a save that filled the plan's last place. Each tab or column that can show one carries
    /// this, and only the one on screen draws it, so a banner is announced once. `isActive` false
    /// leaves the banners to another view beside this one.
    func windowBanner(isActive: Bool = true) -> some View {
        modifier(WindowBanner(isActive: isActive))
    }
}

struct WindowBanner: ViewModifier {
    let isActive: Bool

    @Environment(AddedTuneUndo.self) private var added: AddedTuneUndo?
    @Environment(RecordingPlaces.self) private var places: RecordingPlaces?
    @Environment(\.openSheets) private var openSheets
    @Environment(\.undoBanners) private var undoBanners
    @State private var isShown = false

    /// Which of the window's banners shows. They take turns, so none replaces another unseen.
    enum Turn: Equatable {
        case added
        case lastPlace
    }

    /// The Added banner goes first, since its Undo has a deadline. The last place's waits while that
    /// one, a screen's own undo banner, or a sheet is up, and then shows for its full time.
    nonisolated static func turn(
        hasAdded: Bool, hasLastPlace: Bool, undoBannerShows: Bool, sheetShows: Bool
    ) -> Turn? {
        if hasAdded { return .added }
        return hasLastPlace && !undoBannerShows && !sheetShows ? .lastPlace : nil
    }

    private var turn: Turn? {
        guard isActive, isShown else { return nil }
        return Self.turn(
            hasAdded: added?.undoBannerItem != nil, hasLastPlace: places?.banner != nil,
            undoBannerShows: undoBanners?.isCovered == true, sheetShows: openSheets?.isCovered == true)
    }

    func body(content: Content) -> some View {
        let turn = turn
        content
            .undoBanner(
                Binding {
                    switch turn {
                    case .added: added?.undoBannerItem
                    case .lastPlace: places?.banner
                    case nil: nil
                    }
                } set: { item in
                    switch turn {
                    case .added: added?.undoBannerItem = item
                    case .lastPlace: places?.banner = item
                    case nil: break
                    }
                },
                // The Added banner keeps its own deadline, so a tab coming back never restarts it.
                timesOut: turn == .lastPlace
            )
            .onAppear { isShown = true }
            .onDisappear { isShown = false }
    }
}
