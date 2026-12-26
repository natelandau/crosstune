import CrosstuneAnalytics
import CrosstuneStore
import CrosstuneTestSupport
import SwiftUI
import Testing

@testable import CrosstuneUI

@MainActor
@Suite struct PadTabTests {
    private let root = TemporaryRoot()

    private func loadedCatalog(status: String? = nil, sourceLocation: SourceLocation = #_sourceLocation) async throws
        -> CatalogModel
    {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let filters = CatalogFilters(status: status)
        if status != nil { try await store.setMeta(.catalogFilters, to: filters.stored) }
        let catalog = CatalogModel(store: store)
        try await eventually(sourceLocation: sourceLocation) { catalog.results != nil && catalog.status == status }
        return catalog
    }

    @Test func sidebarShowsTheStatusRowForASetStatus() {
        let place = ShellPlace()
        place.tab = .catalog
        #expect(PadTab.selected(place: place, status: "learning", inSidebar: true) == .status("learning"))
        #expect(PadTab.selected(place: place, status: nil, inSidebar: true) == .destination(.catalog))
    }

    @Test func tunerSelectsItsTab() {
        let place = ShellPlace()
        place.tab = .tuner
        #expect(PadTab.selected(place: place, status: "learning", inSidebar: true) == .destination(.tuner))
        #expect(PadTab.selected(place: place, status: nil, inSidebar: false) == .destination(.tuner))
        PadTab.choose(.destination(.tuner), place: place, catalog: nil, inSidebar: true)
        #expect(place.tab == .tuner)
    }

    @Test func topBarShowsCatalogWhateverTheStatus() {
        let place = ShellPlace()
        place.tab = .catalog
        #expect(PadTab.selected(place: place, status: "learning", inSidebar: false) == .destination(.catalog))
    }

    @Test func sidebarShowsAnOpenListAsItsRow() {
        let place = ShellPlace()
        place.tab = .lists
        place.tabList = "l1"
        #expect(PadTab.selected(place: place, status: nil, inSidebar: true) == .list(id: "l1"))
        #expect(PadTab.selected(place: place, status: nil, inSidebar: false) == .destination(.lists))
    }

    @Test func choosingAStatusRowSetsTheFilterAndTheCatalogTab() async throws {
        let catalog = try await loadedCatalog()
        let place = ShellPlace()
        place.tab = .recordings
        PadTab.choose(.status("known"), place: place, catalog: catalog, inSidebar: true)
        #expect(place.tab == .catalog)
        #expect(catalog.status == "known")
        try await eventually { !catalog.isSavingFilters }
    }

    @Test func choosingCatalogInTheSidebarClearsTheStatus() async throws {
        let catalog = try await loadedCatalog(status: "known")
        let place = ShellPlace()
        place.tab = .recordings
        PadTab.choose(.destination(.catalog), place: place, catalog: catalog, inSidebar: true)
        #expect(place.tab == .catalog)
        #expect(catalog.status == nil)
        try await eventually { !catalog.isSavingFilters }
    }

    @Test func catalogTabInTheTopBarKeepsTheStatus() async throws {
        let catalog = try await loadedCatalog(status: "known")
        let place = ShellPlace()
        place.tab = .recordings
        PadTab.choose(.destination(.catalog), place: place, catalog: catalog, inSidebar: false)
        #expect(place.tab == .catalog)
        #expect(catalog.status == "known")
    }

    @Test func choosingAListRowOpensItOnTheListsStack() {
        let place = ShellPlace()
        place.tab = .catalog
        PadTab.choose(.list(id: "l1"), place: place, catalog: nil, inSidebar: true)
        #expect(place.tab == .lists)
        #expect(place.tabList == "l1")
    }

    @Test func choosingListsKeepsTheOpenList() {
        let place = ShellPlace()
        place.tab = .catalog
        place.tabList = "l1"
        PadTab.choose(.destination(.lists), place: place, catalog: nil, inSidebar: true)
        #expect(place.tab == .lists)
        #expect(place.tabList == "l1")
    }

    @Test func sidebarShowsListsWithNoListOpen() {
        let place = ShellPlace()
        place.tab = .lists
        #expect(PadTab.selected(place: place, status: nil, inSidebar: true) == .destination(.lists))
    }

    @Test func aStatusChoiceKeepsEachTabsTune() async throws {
        let catalog = try await loadedCatalog()
        let place = ShellPlace()
        place.tabPaths = [.catalog: PagePath(tune: "t1"), .lists: PagePath(tune: "t2")]
        PadTab.choose(.status("known"), place: place, catalog: catalog, inSidebar: true)
        #expect(place.tabPaths == [.catalog: PagePath(tune: "t1"), .lists: PagePath(tune: "t2")])
        try await eventually { !catalog.isSavingFilters }
    }

    @Test func aNewStatusDropsTheCatalogsScrollPlace() async throws {
        let catalog = try await loadedCatalog(status: "known")
        let place = ShellPlace()
        place.scrollAnchors = [.catalog: "ut-3", .lists: "item-2"]
        PadTab.choose(.status("known"), place: place, catalog: catalog, inSidebar: true)
        #expect(place.scrollAnchors[.catalog] == "ut-3")
        PadTab.choose(.status("learning"), place: place, catalog: catalog, inSidebar: true)
        #expect(place.scrollAnchors == [.lists: "item-2"])
        place.scrollAnchors[.catalog] = "ut-4"
        PadTab.choose(.destination(.catalog), place: place, catalog: catalog, inSidebar: true)
        #expect(place.scrollAnchors[.catalog] == nil)
        try await eventually { !catalog.isSavingFilters }
    }

    @Test func aDeletedListClosesOnceTheListsHaveRead() {
        let place = ShellPlace()
        place.tabList = "l1"
        PadTab.closeDeletedList(place: place, lists: nil)
        #expect(place.tabList == "l1")
        PadTab.closeDeletedList(place: place, lists: ["l1", "l2"])
        #expect(place.tabList == "l1")
        PadTab.closeDeletedList(place: place, lists: ["l2"])
        #expect(place.tabList == nil)
    }

    @Test func aTunePagesListOpensOnTheListsTab() {
        let place = ShellPlace()
        place.tab = .catalog
        #expect(PadTab.openList(place: place) == .catalog)
        PadTab.openList(.recordings, place: place)
        #expect(place.tab == .catalog)
        PadTab.openList(.list(id: "l1"), place: place)
        #expect(place.tab == .lists)
        #expect(place.tabList == "l1")
        #expect(PadTab.openList(place: place) == .list(id: "l1"))
    }

    @Test func theOpenRecordingFollowsTheTabsPage() {
        let place = ShellPlace()
        let open = place.recordingValue(in: .recordings)
        #expect(open.value == nil)

        place.tab = .recordings
        place.openRecordingPageInTabs("r1")
        #expect(open.value == "r1")

        place.tab = .recordings
        place.openRecordingPageInTabs("r2")
        #expect(open.value == "r2")

        place.tabPaths[.recordings]?.recording = nil
        #expect(open.value == nil)
    }

    /// A page over the map closes back to the map. Elsewhere it closes back to the tune under it.
    @Test(
        arguments: [
            (.map, .recordings, nil), (.map, .recordingsMap, nil), (.map, .player, "t1"),
            (.list, .recordings, "t1"),
        ] as [(RecordingsViewChoice, ActionSource, String?)])
    func aRecordingFromTheRowsClearsAnEarlierTuneOnlyOverTheMap(
        view: RecordingsViewChoice, source: ActionSource, tune: String?
    ) {
        let place = ShellPlace()
        place.tab = .recordings
        place.recordingsMap.view = view
        place.tabPaths[.recordings] = PagePath(tune: "t1")

        place.openRecordingPageInTabs("r1", source: source)

        #expect(place.tabPaths[.recordings]?.recording == "r1")
        #expect(place.tabPaths[.recordings]?.tune == tune)
    }

    #if os(iOS)
        /// As when a phone held sideways goes between List and Map. A screen made again loses where
        /// its list is and what is searched.
        @Test func aScreenThatGetsADetailColumnKeepsItsState() async throws {
            let kept = KeptStates()
            let host = UIHostingController(rootView: ScreenWithState(kept: kept, isPushing: true))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            for isPushing in [true, false, true] {
                host.rootView = ScreenWithState(kept: kept, isPushing: isPushing)
                try await eventually { kept.shown.last?.isPushing == isPushing }
            }
            #expect(Set(kept.shown.map(\.state)).count == 1)
        }

        @MainActor private final class KeptStates {
            var shown: [(isPushing: Bool, state: UUID)] = []
        }

        private struct ScreenWithState: View {
            let kept: KeptStates
            let isPushing: Bool

            var body: some View {
                NavigationStack {
                    StateHolder(kept: kept, isPushing: isPushing)
                        .modifier(PushesTune(tuneID: .constant(nil), isPushing: isPushing, zoom: nil))
                }
            }
        }

        private struct StateHolder: View {
            let kept: KeptStates
            let isPushing: Bool

            @State private var state = UUID()

            var body: some View {
                Color.clear
                    .onChange(of: isPushing, initial: true) { kept.shown.append((isPushing, state)) }
            }
        }
    #endif

    @Test func choosingARowWritesTheTabsPage() {
        let place = ShellPlace()
        let open = place.recordingValue(in: .recordings)
        open.value = "r3"
        #expect(place.tabPaths[.recordings]?.recording == "r3")
        #expect(place.recordingValue(in: .catalog).value == nil)
    }
}
