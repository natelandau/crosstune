import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneSync
import CrosstuneTestSupport
import SwiftUI
import Testing

@testable import CrosstuneUI

struct SyncBadgeTests {
    @Test func showsOnlyTheStatesThatNeedAttention() {
        let shown = SyncStatus.allCases.map {
            SyncBadge.attention(status: $0, isOffline: false, needsSignIn: false, updateRequired: false)
        }
        #expect(shown == [nil, nil, .offline, .unauthorized, .error, .updateRequired])
        #expect(SyncBadge.attention(status: nil, isOffline: false, needsSignIn: false, updateRequired: false) == nil)
        #expect(
            SyncBadge.attention(
                status: .error, isOffline: true, needsSignIn: true, updateRequired: true, hasSync: false) == nil)
    }

    @Test func offlineWinsOverTheLastRun() {
        #expect(
            SyncBadge.attention(status: .error, isOffline: true, needsSignIn: true, updateRequired: false) == .offline)
        #expect(
            SyncBadge.attention(status: nil, isOffline: true, needsSignIn: false, updateRequired: false) == .offline)
    }

    @Test func aRefusedSessionAsksForSignInWhateverTheLastRunSaid() {
        #expect(
            SyncBadge.attention(status: .idle, isOffline: false, needsSignIn: true, updateRequired: false)
                == .unauthorized)
    }

    @Test func updateRequiredOutranksEveryOtherAttention() {
        #expect(
            SyncBadge.attention(status: .error, isOffline: true, needsSignIn: true, updateRequired: true)
                == .updateRequired)
        #expect(SyncStatus.updateRequired.label == SyncStatus.updateRequiredLabel)
    }

    @Test(arguments: [ColorScheme.light, .dark], [SyncStatus.offline, .unauthorized, .error, .updateRequired])
    func everyBadgeReadsAtLeastFourAndAHalfToOne(scheme: ColorScheme, status: SyncStatus) {
        let text = Palette.hex(SyncBadge.tone(status), scheme)
        let fill = blend(text, over: Palette.hex(.pageBackground, scheme), opacity: Palette.subtleOpacity)
        #expect(contrastRatio(text, fill) >= 4.5)
    }

    @Test func labelsAreTheWebs() throws {
        try expectMatchesWeb("web/src/sync/labels.ts", [("OFFLINE", SyncStatus.offline.label)])
    }
}

struct UpdatePromptTests {
    @Test func appStoreURLForEachPlatform() {
        #expect(UpdatePromptText.appStoreURL(id: nil) == nil)
        #expect(UpdatePromptText.appStoreURL(id: "") == nil)
        #if os(macOS)
            #expect(
                UpdatePromptText.appStoreURL(id: "123")?.absoluteString == "macappstore://apps.apple.com/app/id123")
        #else
            #expect(UpdatePromptText.appStoreURL(id: "123")?.absoluteString == "https://apps.apple.com/app/id123")
        #endif
    }
}

@MainActor
struct UpdatePromptClaimTests {
    /// Held for the whole test, so no two windows ever share an identifier.
    private let windows = (0..<2).map { _ in Window() }
    private final class Window {}

    private func window(_ index: Int) -> ObjectIdentifier { ObjectIdentifier(windows[index]) }

    @Test func onlyOneWindowShowsADuePrompt() {
        let claim = UpdatePromptClaim()
        let first = window(0)
        let second = window(1)

        #expect(claim.shows(first, due: true, isActive: true))
        #expect(claim.shows(second, due: true, isActive: true) == false)
        #expect(claim.shows(first, due: true, isActive: true))
    }

    @Test func aBackgroundWindowYieldsThePromptToAnActiveOne() {
        let claim = UpdatePromptClaim()
        let background = window(0)
        let active = window(1)
        #expect(claim.shows(background, due: true, isActive: true))

        #expect(claim.shows(background, due: true, isActive: false) == false)
        #expect(claim.holder == nil)
        #expect(claim.shows(active, due: true, isActive: true))
        #expect(claim.shows(background, due: true, isActive: true) == false)
    }

    @Test func aClosingWindowHandsThePromptToAnother() {
        let claim = UpdatePromptClaim()
        let closing = window(0)
        let other = window(1)
        #expect(claim.shows(closing, due: true, isActive: true))

        claim.release(closing)

        #expect(claim.shows(other, due: true, isActive: true))
    }

    @Test func aDismissedPromptLetsTheClaimGo() {
        let claim = UpdatePromptClaim()
        let window = window(0)
        #expect(claim.shows(window, due: true, isActive: true))

        #expect(claim.shows(window, due: false, isActive: true) == false)
        #expect(claim.holder == nil)
    }

    @Test func aTapFromAnotherWindowTakesTheClaim() {
        let claim = UpdatePromptClaim()
        let holder = window(0)
        let tapped = window(1)
        #expect(claim.shows(holder, due: true, isActive: true))

        claim.request(tapped)

        #expect(claim.holder == tapped)
        #expect(claim.shows(holder, due: true, isActive: true) == false)
        #expect(claim.shows(tapped, due: true, isActive: true))
    }

    @Test func aTapFromTheHolderKeepsTheClaim() {
        let claim = UpdatePromptClaim()
        let holder = window(0)
        #expect(claim.shows(holder, due: true, isActive: true))

        claim.request(holder)

        #expect(claim.holder == holder)
        #expect(claim.shows(holder, due: true, isActive: true))
        #expect(claim.shows(window(1), due: true, isActive: true) == false)
    }

    @Test func onlyTheHolderLetsTheClaimGo() {
        let claim = UpdatePromptClaim()
        let holder = window(0)
        #expect(claim.shows(holder, due: true, isActive: true))

        claim.release(window(1))

        #expect(claim.holder == holder)
    }
}

struct AppearanceTests {
    @Test func systemFollowsTheDeviceAndTheOthersForceAScheme() {
        #expect(Appearance.system.colorScheme == nil)
        #expect(Appearance.light.colorScheme == .light)
        #expect(Appearance.dark.colorScheme == .dark)
    }

    @Test func storesTheWebsValuesUnderTheWebsKey() {
        #expect(Appearance.allCases.map(\.rawValue) == ["system", "light", "dark"])
        #expect(Appearance.storageKey == "crosstune.appearance")
        #expect(Appearance(rawValue: "sepia") == nil)
    }
}

struct TextSizeTests {
    @Test func bodySizesFollowApplesTable() {
        #expect(
            DynamicTypeSize.allCases.map(TextSize.bodyPointSize) == [14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53])
    }

    @Test func shiftsByWholeStepsAndClampsAtBothEnds() {
        #expect(TextSize.applied(system: .large, offset: 0) == .large)
        #expect(TextSize.applied(system: .large, offset: -2) == .small)
        #expect(TextSize.applied(system: .large, offset: 3) == .xxxLarge)
        #expect(TextSize.applied(system: .small, offset: -5) == .xSmall)
        #expect(TextSize.applied(system: .accessibility4, offset: 4) == .accessibility5)
    }

    @Test func theRangeIsWhatTheSystemSizeLeaves() {
        #expect(TextSize.offsetRange(system: .large) == -3...8)
        #expect(TextSize.offsetRange(system: .xSmall) == 0...11)
        #expect(TextSize.offsetRange(system: .accessibility5) == -11...0)
    }

    @Test func readsSystemAtZeroAndAPercentElsewhere() {
        #expect(TextSize.valueLabel(system: .large, offset: 0) == "System")
        #expect(TextSize.valueLabel(system: .large, offset: -2) == "88%")
        #expect(TextSize.valueLabel(system: .large, offset: 1) == "112%")
        // A stored shift the system size has since used up still names what applies.
        #expect(TextSize.valueLabel(system: .xSmall, offset: -2) == "System")
    }

    @Test func aStoredWordReadsAsNoShift() throws {
        let suite = TemporaryDefaults("TextSizeTests")
        let defaults = suite.defaults
        defaults.set("compact", forKey: TextSize.storageKey)
        // Read the way the root and Settings read it.
        let offset = AppStorage(wrappedValue: 0, TextSize.storageKey, store: defaults)
        #expect(offset.wrappedValue == 0)
        #expect(TextSize.storageKey == "crosstune.textSize")
    }
}

struct TabSlotTests {
    @Test @MainActor func theRecordSlotIsDisabledOnlyWhileTheShellIsCovered() {
        #expect(TabSlot.recordIsEnabled(cover: nil))
        let cover = ShellCover()
        #expect(TabSlot.recordIsEnabled(cover: cover))
        cover.claim()
        #expect(TabSlot.recordIsEnabled(cover: cover) == false)
        cover.release()
        #expect(TabSlot.recordIsEnabled(cover: cover))
    }

    @Test func choosingTheRecordSlotRecordsAndKeepsTheTab() {
        #expect(TabSlot.record.resolved(current: .lists) == (.lists, true))
        #expect(TabSlot.destination(.tuner).resolved(current: .lists) == (.tuner, false))
    }

    @Test func thePhoneTabsAreCatalogListsTunerRecordings() {
        #expect(TabSlot.phoneTabs == [.catalog, .recordings, .lists, .tuner])
    }
}

struct RootTitleTests {
    // The distance is how far the list has scrolled past its top inset, which stays near zero
    // while the system large title collapses and grows only after it is gone.
    @Test(arguments: [
        (-60.0, false),
        (0.0, false),
        (3.4, false),
        (RootTitle.collapseDistance - 1, false),
        (RootTitle.collapseDistance, true),
        (RootTitle.collapseDistance + 200, true),
    ])
    func theSmallTitleShowsOnlyOnceTheLargeTitleIsUnderTheBar(distance: Double, collapsed: Bool) {
        #expect(RootTitle.isCollapsed(scrolledPast: distance) == collapsed)
    }
}

@Suite struct SidebarTests {
    private let root = TemporaryRoot()

    #if os(macOS)
        @Test func listsLiveListsInTheirOrder() async throws {
            let store = try await SampleCatalog.copiedStore(root: root.url)
            let commands = Commands(store: store)
            let late = try await commands.createList("Late set")
            try await commands.deleteList(SampleCatalog.lists[0].id)

            let names = try await store.read { try SplitShell.sidebarLists($0).map(\.name) }
            #expect(names == ["Waltzes", "Late set"])
            #expect(try await store.read { try SplitShell.sidebarLists($0).last?.id } == late)
        }
    #endif

    #if os(macOS)
        @Test func onlyTheTunerFillsTheContentAndDetailColumns() {
            #expect(SplitShell.fillsDetail(.tuner))
            for item in [SidebarItem.catalog, .status("known"), .recordings, .list(id: "a")] {
                #expect(SplitShell.fillsDetail(item) == false)
            }
        }

        /// The Mac has no full player, so where the panel does not fit the dock's title opens
        /// nothing.
        @Test @MainActor func theDocksTitleOpensNothingWithoutThePanel() {
            let player = PlayerModel()
            player.play(PlayerItem(kind: .recording, id: "r1", title: "Kitchen Girl"))
            #expect(PlayerBar.canOpen(player, panel: nil) == false)
            #expect(PlayerBar.canOpen(player, panel: NowPlayingPanelToggle(isOpen: false, player: player) { _ in }))
            // Playback the recording page started still opens that page.
            player.play(PlayerItem(kind: .recording, id: "r1", title: "Kitchen Girl"), page: UUID())
            #expect(PlayerBar.canOpen(player, panel: nil))
        }

        @Test func theSidebarReadsHiddenByTheSplitsColumnCount() {
            #expect(SplitShell.sidebarHidden(.all, twoColumn: false) == false)
            #expect(SplitShell.sidebarHidden(.doubleColumn, twoColumn: false))
            #expect(SplitShell.sidebarHidden(.detailOnly, twoColumn: false))
            #expect(SplitShell.sidebarHidden(.doubleColumn, twoColumn: true) == false)
            #expect(SplitShell.sidebarHidden(.all, twoColumn: true) == false)
            #expect(SplitShell.sidebarHidden(.detailOnly, twoColumn: true))
        }

        @Test func eachLayoutShowsItsColumnsForTheSidebarsState() {
            #expect(SplitShell.visibility(sidebarHidden: false, twoColumn: false) == .all)
            #expect(SplitShell.visibility(sidebarHidden: true, twoColumn: false) == .doubleColumn)
            #expect(SplitShell.visibility(sidebarHidden: false, twoColumn: true) == .all)
            #expect(SplitShell.visibility(sidebarHidden: true, twoColumn: true) == .detailOnly)
            // A sidebar hidden on the Tuner stays hidden in the other layout, and the other way.
            for twoColumn in [false, true] {
                for hidden in [false, true] {
                    let shown = SplitShell.visibility(sidebarHidden: hidden, twoColumn: twoColumn)
                    #expect(SplitShell.sidebarHidden(shown, twoColumn: twoColumn) == hidden)
                }
            }
        }

        @MainActor @Test func theMacSidebarPutsTunerAfterRecordings() {
            let rows = MacSidebar.destinationRows(statuses: ["learning", "known"])
            #expect(rows == [.catalog, .status("learning"), .status("known"), .recordings, .tuner])
        }

        /// The rebuilt sidebar scrolls to its selection by the identity its rows go by: the
        /// destination rows' items, and the lists' ids.
        @Test func theMacSidebarScrollsToTheIdentityItsRowsGoBy() {
            #expect(MacSidebar.scrollTarget(.tuner) == AnyHashable(SidebarItem.tuner))
            #expect(MacSidebar.scrollTarget(.status("known")) == AnyHashable(SidebarItem.status("known")))
            #expect(MacSidebar.scrollTarget(.list(id: "l1")) == AnyHashable("l1"))
        }

        /// A row's tag stays its outermost modifier, which a List needs to select and draw it.
        @Test func theMacSidebarRowEndsWithItsTag() throws {
            let source = SourceScan.withoutComments(
                try SourceScan.text(at: SourceScan.url(of: "Mac/MacSidebar.swift")))
            let flat = source.filter { !$0.isWhitespace }
            let row = try #require(flat.range(of: "privatefuncrow("))
            let open = try #require(flat[row.upperBound...].firstIndex(of: "{"))
            // The function's own closing brace, past any closure inside it.
            var depth = 0
            var close = open
            for index in flat[open...].indices {
                if flat[index] == "{" { depth += 1 }
                if flat[index] == "}" { depth -= 1 }
                if depth == 0 {
                    close = index
                    break
                }
            }
            #expect(flat[open..<close].hasSuffix(".tag(item)"))
            #expect(flat.contains(".id(item)") == false)
        }
    #endif

    @Test func aDeletedListsSelectionFallsBackToTheCatalog() {
        let lists = SampleCatalog.lists
        #expect(SidebarItem.list(id: lists[1].id).kept(among: lists) == .list(id: lists[1].id))
        #expect(SidebarItem.list(id: "gone").kept(among: lists) == .catalog)
        #expect(SidebarItem.recordings.kept(among: []) == .recordings)
    }

    @Test func eachRowButAListOpensItsDestination() {
        #expect(SidebarItem.catalog.destination == .catalog)
        #expect(SidebarItem.recordings.destination == .recordings)
        #expect(SidebarItem.tuner.destination == .tuner)
        #expect(SidebarItem.list(id: "a").destination == nil)
    }

    @Test func statusRowMapping() {
        #expect(SidebarItem.catalogRow(status: nil) == .catalog)
        #expect(SidebarItem.catalogRow(status: "learning") == .status("learning"))
        #expect(SidebarItem.status("known").destination == .catalog)
        #expect(SidebarItem.catalog.statusFilter == .some(nil))
        #expect(SidebarItem.status("known").statusFilter == .some("known"))
        #expect(SidebarItem.recordings.statusFilter == nil)
        #expect(SidebarItem.tuner.statusFilter == nil)
        #expect(SidebarItem.list(id: "a").statusFilter == nil)
        #expect(SidebarItem.status("known").kept(among: []) == .status("known"))
    }
}

#if os(macOS)
    @MainActor
    @Suite struct SidebarSyncTests {
        private let root = TemporaryRoot()

        private func storedFilters(_ store: CrosstuneStore) async throws -> CatalogFilters {
            CatalogFilters(stored: try await store.meta(.catalogFilters, as: JSONValue.self))
        }

        /// A catalog on the sample store, loaded, with `filters` stored first.
        private func loadedCatalog(_ filters: CatalogFilters? = nil, sourceLocation: SourceLocation = #_sourceLocation)
            async throws -> (CrosstuneStore, CatalogModel)
        {
            let store = try await SampleCatalog.copiedStore(root: root.url)
            if let filters { try await store.setMeta(.catalogFilters, to: filters.stored) }
            let catalog = CatalogModel(store: store)
            try await eventually(sourceLocation: sourceLocation) {
                catalog.results != nil && catalog.status == filters?.status
            }
            return (store, catalog)
        }

        @Test func pickingAStatusRowSetsTheStatusAndKeepsTheOtherFilters() async throws {
            let (store, catalog) = try await loadedCatalog(CatalogFilters(facets: [.key: "D"]))
            catalog.query = "reel"
            let place = ShellPlace()

            pickSidebarRow(.status("known"), place: place, catalog: catalog)
            #expect(place.sidebar == .status("known"))
            #expect(catalog.status == "known")
            try await eventually { !catalog.isSavingFilters }
            #expect(try await storedFilters(store) == CatalogFilters(status: "known", facets: [.key: "D"]))
            #expect(catalog.query == "reel")

            pickSidebarRow(.catalog, place: place, catalog: catalog)
            #expect(place.sidebar == .catalog)
            try await eventually { !catalog.isSavingFilters }
            #expect(try await storedFilters(store) == CatalogFilters(facets: [.key: "D"]))
        }

        @Test func pickingAnotherRowLeavesTheStatusAlone() async throws {
            let (store, catalog) = try await loadedCatalog(CatalogFilters(status: "learning"))
            let place = ShellPlace()
            syncSidebar(place: place, catalog: catalog)
            #expect(place.sidebar == .status("learning"))

            pickSidebarRow(.recordings, place: place, catalog: catalog)
            #expect(place.sidebar == .recordings)
            #expect(catalog.status == "learning")
            #expect(catalog.isSavingFilters == false)
            #expect(try await storedFilters(store).status == "learning")
        }

        @Test func returningToCatalogKeepsStoredStatus() async throws {
            let (store, catalog) = try await loadedCatalog(CatalogFilters(status: "learning"))
            let place = ShellPlace()
            place.sidebar = .recordings
            syncSidebar(place: place, catalog: catalog)
            #expect(place.sidebar == .recordings)

            place.showSidebarRoot(.catalog)
            syncSidebar(place: place, catalog: catalog)
            #expect(place.sidebar == .status("learning"))
            #expect(catalog.isSavingFilters == false)
            #expect(try await storedFilters(store).status == "learning")
        }

        @Test func statsLinkClearsStatusRow() async throws {
            let (_, catalog) = try await loadedCatalog()
            let place = ShellPlace()
            pickSidebarRow(.status("known"), place: place, catalog: catalog)
            #expect(place.sidebar == .status("known"))

            catalog.replaceFilters(with: CatalogFilters(facets: [.key: "D"]))
            syncSidebar(place: place, catalog: catalog)
            #expect(place.sidebar == .catalog)
        }

        @Test func aStatusSetElsewhereSelectsItsRow() async throws {
            let (store, catalog) = try await loadedCatalog()
            let place = ShellPlace()
            try await store.setMeta(.catalogFilters, to: CatalogFilters(status: "want_to_learn").stored)
            try await eventually { catalog.status == "want_to_learn" }
            syncSidebar(place: place, catalog: catalog)
            #expect(place.sidebar == .status("want_to_learn"))
        }

        @Test func failedWriteFollowsFiltersInForce() async throws {
            let (store, catalog) = try await loadedCatalog(CatalogFilters(status: "learning"))
            try await store.write { writer in
                for event in ["INSERT", "UPDATE"] {
                    try writer.db.execute(
                        sql: """
                            CREATE TRIGGER refuse_filters_\(event.lowercased()) BEFORE \(event) ON meta
                            WHEN NEW.key = 'catalog_filters' BEGIN SELECT RAISE(ABORT, 'refused'); END
                            """)
                }
            }
            let place = ShellPlace()

            pickSidebarRow(.status("known"), place: place, catalog: catalog)
            try await eventually { catalog.filterError != nil }
            #expect(catalog.status == "learning")
            syncSidebar(place: place, catalog: catalog)
            #expect(place.sidebar == .status("learning"))
        }

        @Test func aCatalogWhoseFiltersAreUnreadLeavesTheCatalogRowAndWritesNothing() async throws {
            let store = try await SampleCatalog.copiedStore(root: root.url)
            try await store.setMeta(.catalogFilters, to: CatalogFilters(status: "learning").stored)
            let catalog = CatalogModel(store: store)
            #expect(catalog.status == nil)
            let place = ShellPlace()

            syncSidebar(place: place, catalog: catalog)
            #expect(place.sidebar == .catalog)
            #expect(catalog.isSavingFilters == false)

            try await eventually { catalog.status == "learning" }
            #expect(try await storedFilters(store) == CatalogFilters(status: "learning"))
            syncSidebar(place: place, catalog: catalog)
            #expect(place.sidebar == .status("learning"))
        }

        @Test func aCatalogStillLoadingLeavesTheCatalogRow() {
            let place = ShellPlace()
            place.sidebar = .status("known")
            syncSidebar(place: place, catalog: nil)
            #expect(place.sidebar == .catalog)
        }
    }
#endif

@MainActor
struct ShellCoverTests {
    @Test func staysCoveredUntilEveryClaimIsReleased() {
        let cover = ShellCover()
        #expect(cover.isCovered == false)
        cover.claim()
        cover.claim()
        cover.release()
        #expect(cover.isCovered)
        cover.release()
        #expect(cover.isCovered == false)
    }

    @Test func anExtraReleaseNeverUncoversALaterClaim() {
        let cover = ShellCover()
        cover.release()
        cover.claim()
        #expect(cover.isCovered)
    }
}

struct CoverClaimTests {
    @Test func claimsOnlyWhileShownAndCovering() {
        var claim = CoverClaim(isCovering: true)
        #expect(claim.update(isShown: true) == .claim)
        #expect(claim.update(isShown: true) == nil)
        #expect(claim.update(isShown: false) == .release)
        #expect(claim.update(isShown: false) == nil)
    }

    @Test func followsTheWishToCoverWhileShown() {
        var claim = CoverClaim(isCovering: false)
        #expect(claim.update(isShown: true) == nil)
        #expect(claim.update(isCovering: true) == .claim)
        #expect(claim.update(isCovering: false) == .release)
    }

    @Test func disappearingWhileNotCoveringGivesNothingBack() {
        var claim = CoverClaim(isCovering: false)
        _ = claim.update(isShown: true)
        #expect(claim.update(isShown: false) == nil)
        #expect(claim.update(isCovering: true) == nil)
        #expect(claim.update(isShown: true) == .claim)
    }
}

struct MenuCommandAvailabilityTests {
    @Test func newTuneIsDisabledUnderASheetOrWhileSelecting() {
        #expect(MenuCommandAvailability.newTune(sheetsOpen: false, selecting: false))
        #expect(MenuCommandAvailability.newTune(sheetsOpen: true, selecting: false) == false)
        #expect(MenuCommandAvailability.newTune(sheetsOpen: false, selecting: true) == false)
    }

    /// A showing column names the item for its own rows, also while it cannot select; a hidden
    /// column publishes nothing.
    @MainActor @Test func selectItemKeepsTheShowingColumnsWordsWhileDisabled() {
        let action = MenuAction(id: "select") {}
        func item(isShown: Bool = true, sheetsOpen: Bool = false, selecting: Bool = false, hasRows: Bool = true)
            -> SelectMenuAction?
        {
            SelectMenuAction.column(
                MenuCommand.selectRecordings, isShown: isShown, sheetsOpen: sheetsOpen, selecting: selecting,
                hasRows: hasRows, action: action)
        }
        #expect(item() == SelectMenuAction(title: MenuCommand.selectRecordings, action: action))
        for disabled in [item(sheetsOpen: true), item(selecting: true), item(hasRows: false)] {
            #expect(disabled == SelectMenuAction(title: MenuCommand.selectRecordings, action: nil))
        }
        #expect(item(isShown: false) == nil)
    }

    @Test func newListIsDisabledUnderASheet() {
        #expect(MenuCommandAvailability.newList(sheetsOpen: false))
        #expect(MenuCommandAvailability.newList(sheetsOpen: true) == false)
    }

    @Test func findActsOnlyForAScreenOnShowWithNoSheetUp() {
        #expect(MenuCommandAvailability.find(isShown: true, sheetsOpen: false))
        #expect(MenuCommandAvailability.find(isShown: false, sheetsOpen: false) == false)
        #expect(MenuCommandAvailability.find(isShown: true, sheetsOpen: true) == false)
    }

    @Test func sortByActsOnlyWhileTheRecordingsShowWithNoSheetUp() {
        #expect(MenuCommandAvailability.sort(isShown: true, sheetsOpen: false))
        #expect(MenuCommandAvailability.sort(isShown: false, sheetsOpen: false) == false)
        #expect(MenuCommandAvailability.sort(isShown: true, sheetsOpen: true) == false)
    }

    /// Each row turns off one thing the command needs.
    @Test(arguments: [
        (true, true, false, false, true), (false, true, false, false, false), (true, false, false, false, false),
        (true, true, true, false, false), (true, true, false, true, false),
    ])
    func showRecordingsAsActsOnlyWhereTheRecordingsShowAndHaveAMap(
        hasMap: Bool, isShown: Bool, sheetsOpen: Bool, selecting: Bool, acts: Bool
    ) {
        #expect(
            MenuCommandAvailability.recordingsView(
                hasMap: hasMap, isShown: isShown, sheetsOpen: sheetsOpen, selecting: selecting) == acts)
    }

    @Test func sortByIsDisabledWhileTheScreenSelects() {
        #expect(MenuCommandAvailability.sort(isShown: true, sheetsOpen: false, selecting: true) == false)
        #expect(MenuCommandAvailability.sort(isShown: true, sheetsOpen: false, selecting: false))
    }

    @Test func recordIsDisabledUnderASheetWhileSelectingOrForAPendingRecordingOrACapture() {
        #expect(
            MenuCommandAvailability.record(
                sheetsOpen: false, selecting: false, recordingPending: false, capturing: false))
        #expect(
            MenuCommandAvailability.record(
                sheetsOpen: true, selecting: false, recordingPending: false, capturing: false) == false)
        #expect(
            MenuCommandAvailability.record(
                sheetsOpen: false, selecting: true, recordingPending: false, capturing: false) == false)
        #expect(
            MenuCommandAvailability.record(
                sheetsOpen: false, selecting: false, recordingPending: true, capturing: false) == false)
        #expect(
            MenuCommandAvailability.record(
                sheetsOpen: false, selecting: false, recordingPending: false, capturing: true) == false)
    }

    @Test func controlsAreDisabledUnderASheet() {
        #expect(MenuCommandAvailability.controls(sheetsOpen: false))
        #expect(MenuCommandAvailability.controls(sheetsOpen: true) == false)
    }
}

@MainActor
struct ShellPlaceTests {
    @Test func aTunePushedOverOneListLeavesWithIt() {
        let place = ShellPlace()
        place.tabList = "list-1"
        place.tabPaths = [.lists: PagePath(tune: "tune-1"), .catalog: PagePath(tune: "tune-2")]
        place.tabList = "list-2"
        #expect(place.tabPaths == [.catalog: PagePath(tune: "tune-2")])
    }

    @Test func aPlaceScrolledToInOneListLeavesWithIt() {
        let place = ShellPlace()
        place.tabList = "list-1"
        place.scrollAnchors = [.lists: "item-3", .catalog: "ut-2"]
        place.tabList = "list-1"
        #expect(place.scrollAnchors[.lists] == "item-3")
        place.tabList = "list-2"
        #expect(place.scrollAnchors == [.catalog: "ut-2"])
    }

    #if os(iOS)
        @Test func aTuneOpensInATabThatShowsTunesOrElseTheCatalog() {
            let place = ShellPlace()
            place.tab = .recordings
            place.openTune("t1")
            #expect(place.tab == .recordings)
            #expect(place.tabPaths[.recordings]?.tune == "t1")

            place.tab = .lists
            place.tabList = "l1"
            place.openTune("t2")
            #expect(place.tab == .lists)
            #expect(place.tabPaths[.lists]?.tune == "t2")

            place.tabList = nil
            place.openTune("t3")
            #expect(place.tab == .catalog)
            #expect(place.tabPaths[.catalog]?.tune == "t3")

            place.tab = .tuner
            place.openTune("t4")
            #expect(place.tab == .catalog)
            #expect(place.tabPaths[.catalog]?.tune == "t4")
        }
    #else
        @Test func aTuneOpensInTheDetailColumnBesideACatalogWhereTheTunerFillsIt() {
            let place = ShellPlace()
            place.sidebar = .recordings
            place.openTune("t1")
            #expect(place.sidebar == .recordings)
            #expect(place.detailPath.tune == "t1")

            place.sidebar = .tuner
            place.openTune("t2")
            #expect(place.sidebar == .catalog)
            #expect(place.detailPath.tune == "t2")
        }
    #endif

    /// Go to tune on a compact window's recording page pushes the tune over the page, so Back
    /// returns to the page. Another page, or a tab root, closes the tune with the page.
    @Test func aTuneOpenedOverACompactRecordingPageIsPushedOverIt() {
        let place = ShellPlace()
        place.isCompact = true
        place.tab = .recordings
        place.tabPaths[.recordings, default: PagePath()].recording = "r1"
        place.openTuneInTabs("t1")
        #expect(place.tabPaths[.recordings]?.recording == "r1")
        #expect(place.tabPaths[.recordings]?.pageTune == "t1")
        #expect(place.tabPaths[.recordings]?.tune == nil)

        place.tabPaths[.recordings, default: PagePath()].pageTune = nil
        #expect(place.tabPaths[.recordings]?.recording == "r1")

        place.openTuneInTabs("t1")
        place.tabPaths[.recordings, default: PagePath()].recording = "r2"
        #expect(place.tabPaths[.recordings]?.pageTune == nil)

        place.openTuneInTabs("t2")
        place.showTabRoot(.recordings)
        #expect(place.tabPaths.values.allSatisfy { $0.pageTune == nil })
        #expect(place.tabPaths.values.allSatisfy { $0.recording == nil })

        // The regular iPad shows the page in the detail column, where the tune takes its place.
        place.isCompact = false
        place.tabPaths[.recordings, default: PagePath()].recording = "r1"
        place.openTuneInTabs("t3")
        #expect(place.tabPaths[.recordings]?.recording == nil)
        #expect(place.tabPaths[.recordings]?.tune == "t3")
        #expect(place.tabPaths.values.allSatisfy { $0.pageTune == nil })
    }

    @Test func reopeningThePageUnderAPushedTuneTakesItBack() {
        let place = ShellPlace()
        place.isCompact = true
        place.tab = .recordings
        place.openRecordingPageInTabs("r1")
        place.openTuneInTabs("t1")
        #expect(place.tabPaths[.recordings]?.pageTune == "t1")
        place.openRecordingPageInTabs("r1")
        #expect(place.tabPaths[.recordings]?.recording == "r1")
        #expect(place.tabPaths[.recordings]?.pageTune == nil)
    }

    /// A page opened over tune t1 goes back to t1 for Go to tune t1, rather than pushing t1 twice.
    @Test func goToTheTuneUnderThePageGoesBackToIt() {
        let place = ShellPlace()
        place.isCompact = true
        place.tab = .catalog
        place.tabPaths[.catalog, default: PagePath()].tune = "t1"
        place.tabPaths[.catalog, default: PagePath()].recording = "r1"
        place.openTuneInTabs("t1")
        #expect(place.tabPaths[.catalog]?.tune == "t1")
        #expect(place.tabPaths[.catalog]?.recording == nil)
        #expect(place.tabPaths.values.allSatisfy { $0.pageTune == nil })
    }

    /// A detail column's list reads the covered tune as none, so choosing it closes the page.
    @Test func choosingTheCoveredTuneClosesThePage() {
        var path = PagePath(tune: "t1")
        path.recording = "r1"
        #expect(path.listedTune == nil)

        path.setListedTune(nil)
        #expect(path == PagePath(tune: "t1", recording: "r1"))

        path.setListedTune("t1")
        #expect(path.recording == nil)
        #expect(path.listedTune == "t1")
    }

    /// A split view has no place for the tune. The map on the largest iPhones held sideways has, and
    /// a tune opened there is pushed over the page too.
    @Test(
        arguments: [
            (false, RecordingsViewChoice.list, nil), (false, .map, nil), (true, .list, nil), (true, .map, "t1"),
        ] as [(Bool, RecordingsViewChoice, String?)])
    func wideningKeepsATunePushedOverAPageOnlyWherePagesArePushed(
        sideways: Bool, view: RecordingsViewChoice, kept: String?
    ) {
        let place = ShellPlace()
        place.isCompact = true
        place.recordingsMap.view = view
        place.tab = .recordings
        place.tabPaths[.recordings, default: PagePath()].recording = "r1"
        place.tabPaths[.catalog] = PagePath(tune: nil, recording: "r2", pageTune: "t2")
        place.openTuneInTabs("t1")

        place.isSideways = sideways
        place.widened()
        #expect(place.tabPaths[.recordings] == PagePath(recording: "r1", pageTune: kept))
        #expect(place.tabPaths[.catalog]?.pageTune == nil)

        place.tabPaths[.recordings]?.pageTune = nil
        place.openTuneInTabs("t3")
        #expect(place.tabPaths[.recordings]?.recording == (kept == nil ? nil : "r1"))
        #expect(place.tabPaths[.recordings]?.pageTune == (kept == nil ? nil : "t3"))

        place.isSideways = false
        place.narrowed()
        #expect(place.tabPaths[.recordings]?.pageTune == (kept == nil ? nil : "t3"))
    }

    private func page(_ id: String) -> RecordingPageModel {
        RecordingPageModel(recordingID: id, parent: RecordingPageParent(showsClose: false) {}, analytics: .noop)
    }

    /// The shell built for the new width takes over the page on show, once and only for its
    /// recording, and the views left behind hand it over until the new views show it.
    @Test(arguments: [true, false])
    func aWidthChangeCarriesThePageOnShowToItsNewShell(widening: Bool) {
        let place = ShellPlace()
        place.isCompact = widening
        let shown = page("r1")
        place.pageShown(shown)
        if widening { place.widened() } else { place.narrowed() }

        #expect(place.carries(shown))
        #expect(place.takeCarriedPage(of: "r2") == nil)
        #expect(place.takeCarriedPage(of: "r1") === shown)
        #expect(place.takeCarriedPage(of: "r1") == nil)
        #expect(place.carries(shown))
        place.pageShown(shown)
        #expect(!place.carries(shown))
    }

    /// A page that has left carries nothing, the page that took its place stays the one on show,
    /// and a page the musician opens starts afresh.
    @Test func onlyThePageOnShowCarriesAndANewOpenDropsWhatWasCarried() {
        let place = ShellPlace()
        place.isCompact = true
        let gone = page("r1")
        place.pageShown(gone)
        place.pageLeft(gone)
        place.widened()
        #expect(place.takeCarriedPage(of: "r1") == nil)

        let next = page("r1")
        place.pageShown(next)
        place.pageLeft(gone)
        place.narrowed()
        #expect(place.takeCarriedPage(of: "r1") === next)

        place.widened()
        place.openRecordingPage("r1", source: .recordings)
        #expect(place.takeCarriedPage(of: "r1") == nil)
        #expect(!place.carries(next))
    }

    /// A carried page that leaves before the new shell takes it, as when the new layout has no
    /// place for it, is never handed to a later page for the same recording.
    @Test func aCarriedPageThatLeavesIsNoLongerCarried() {
        let place = ShellPlace()
        place.isCompact = true
        let shown = page("r1")
        place.pageShown(shown)
        place.widened()
        place.pageLeft(shown)
        #expect(place.takeCarriedPage(of: "r1") == nil)
    }

    @Test func theListsStackIsTheOpenList() {
        let place = ShellPlace()
        #expect(place.listPath.isEmpty)
        place.listPath = [ListRoute(id: "list-1")]
        #expect(place.tabList == "list-1")
        place.listPath = []
        #expect(place.tabList == nil)
    }

    @Test func openingAListPutsItOnTheListsStack() {
        let place = ShellPlace()
        IDOpener.listOpener(place)("a")
        #expect(place.tabList == "a")
        #expect(place.listPath == [ListRoute(id: "a")])
    }

    @Test func aTabRootClosesWhatTheTabHasOpen() {
        let place = ShellPlace()
        place.tab = .catalog
        place.tabList = "l1"
        place.tabPaths[.lists, default: PagePath()].tune = "t1"
        place.showTabRoot(.lists)
        #expect(place.tab == .lists)
        #expect(place.tabList == nil)
        #expect(place.tabPaths[.lists]?.tune == nil)
        place.settingsPage = .stats
        place.showTabRoot(.settings)
        #expect(place.settingsPage == nil)
    }

    @Test func poppingASettingsPageInTheSheetClosesItForTheIPadLayoutToo() {
        let place = ShellPlace()
        place.isCompact = true
        place.showSettingsPage(.account)

        place.settingsPath.removeLast()

        #expect(place.settingsPage == nil)
    }

    @Test func narrowingShowsTheIPadSettingsPageAloneInTheSheet() {
        let place = ShellPlace()
        place.showSettingsPage(.account)
        // Picked in the iPad detail column, which never touches the sheet's stack.
        place.settingsPage = .stats

        place.narrowed()

        #expect(place.settingsPath == NavigationPath([SettingsPage.stats]))
        #expect(place.settingsPage == .stats)

        place.settingsPage = nil
        place.narrowed()

        #expect(place.settingsPath.isEmpty)
    }

    @Test func narrowingFromTheSettingsTabPresentsTheSheetOverTheCatalog() {
        let place = ShellPlace()
        place.showSettingsPage(.account)

        place.narrowed()

        #expect(place.isCompact)
        #expect(place.tab == .catalog)
        #expect(place.settingsSheetShown)
        #expect(place.settingsPath.count == 1)
    }

    @Test func narrowingFromAnotherTabKeepsItAndLeavesTheSheetDown() {
        let place = ShellPlace()
        place.tab = .tuner

        place.narrowed()

        #expect(place.tab == .tuner)
        #expect(place.settingsSheetShown == false)
    }

    @Test func wideningWithTheSheetUpShowsTheSettingsTab() {
        let place = ShellPlace()
        place.isCompact = true
        place.tab = .lists
        place.showSettingsPage(.stats)

        place.widened()

        #expect(place.isCompact == false)
        #expect(place.settingsSheetShown == false)
        #expect(place.tab == .settings)
        #expect(place.settingsPage == .stats)
    }

    @Test func wideningWithTheSheetDownKeepsTheTab() {
        let place = ShellPlace()
        place.isCompact = true
        place.tab = .recordings

        place.widened()

        #expect(place.tab == .recordings)
    }

    @Test func aSettingsPageOnACompactWindowPresentsSettingsAndPushesIt() {
        let place = ShellPlace()
        place.isCompact = true
        place.tab = .recordings
        place.showSettingsPage(.stats)

        place.showSettingsPage(.account)

        #expect(place.settingsSheetShown)
        #expect(place.settingsPath.count == 1)
        #expect(place.settingsPage == .account)
        #expect(place.tab == .recordings)
    }

    /// A way of moving the tabs while the compact window's Settings sheet is up.
    enum TabNavigation: CaseIterable {
        case tabRoot, recordingPage, tune, newTune, tabChange, list, pathWrite

        @MainActor func run(on place: ShellPlace) {
            switch self {
            case .tabRoot: place.showTabRoot(.catalog)
            case .recordingPage: place.openRecordingPageInTabs("r1")
            case .tune: place.openTuneInTabs("t1")
            case .newTune: place.openNewTune(source: .command)
            case .tabChange: place.tab = .recordings
            case .list:
                place.tabList = "l1"
                place.tab = .lists
            case .pathWrite: place.tabPaths[.catalog, default: PagePath()].tune = "t1"
            }
        }

        /// The Mac opens a new tune in its detail column, not in the tabs.
        static var inTabs: [Self] {
            #if os(macOS)
                allCases.filter { $0 != .newTune }
            #else
                allCases
            #endif
        }
    }

    /// Anything opened in the tabs would sit under the sheet, which reopens where it was left.
    @Test(arguments: TabNavigation.inTabs)
    func everyTabNavigationClosesTheCompactSettingsSheet(_ navigation: TabNavigation) {
        let place = ShellPlace()
        place.isCompact = true
        place.tab = .tuner
        place.showSettingsPage(.stats)

        navigation.run(on: place)

        #expect(place.settingsSheetShown == false)
        #expect(place.settingsPath == NavigationPath([SettingsPage.stats]))
    }

    /// With no sheet up, a page open keeps the restored Settings tab for a later wider window.
    @Test func openingWithTheSheetDownKeepsARestoredSettingsTab() {
        let place = ShellPlace()
        place.restore(tab: .settings, compact: true)

        place.openRecordingPageInTabs("r1")

        #expect(place.tabToSave(saved: .settings) == .settings)
    }

    @Test func showSettingsPresentsTheRoot() {
        let place = ShellPlace()
        place.isCompact = true

        place.showSettings()

        #expect(place.settingsSheetShown)
        #expect(place.settingsPath.isEmpty)
    }

    @Test func theSettingsSheetReopensWhereItWasLeft() {
        let place = ShellPlace()
        place.isCompact = true
        place.showSettingsPage(.stats)
        place.settingsSheetShown = false

        place.showSettings()

        #expect(place.settingsSheetShown)
        #expect(place.settingsPath == NavigationPath([SettingsPage.stats]))
    }

    @Test func aRestoredSettingsTabOpensTheCatalogInACompactWindow() {
        let place = ShellPlace()
        place.restore(tab: .settings, compact: true)
        #expect(place.isCompact)
        #expect(place.tab == .catalog)
        #expect(place.settingsSheetShown == false)

        place.restore(tab: .settings, compact: false)
        #expect(place.isCompact == false)
        #expect(place.tab == .settings)

        place.restore(tab: .tuner, compact: true)
        #expect(place.tab == .tuner)
    }

    @Test func theCompactShellOutlastsWidening() {
        let place = ShellPlace()
        #expect(place.showsCompactShell(windowIsCompact: true))
        #expect(place.showsCompactShell(windowIsCompact: false) == false)

        place.restore(tab: .catalog, compact: true)
        #expect(place.showsCompactShell(windowIsCompact: false))

        // The size class has changed, but the compact shell and its sheet stay until this runs.
        place.widened()
        #expect(place.showsCompactShell(windowIsCompact: true) == false)
    }

    @Test func theSheetsTeardownAfterWideningStillOpensTheSettingsTab() {
        let place = ShellPlace()
        place.restore(tab: .lists, compact: true)
        place.showSettings()

        place.widened()
        place.settingsSheetChanged(shown: false)

        #expect(place.tab == .settings)
        #expect(place.settingsSheetShown == false)
    }

    @Test func aCloseBeforeWideningIsAClose() {
        let place = ShellPlace()
        place.restore(tab: .lists, compact: true)
        place.showSettings()

        place.settingsSheetChanged(shown: false)
        place.widened()

        #expect(place.tab == .lists)
        #expect(place.settingsSheetShown == false)
    }

    @Test func closingTheSheetInACompactWindowClosesIt() {
        let place = ShellPlace()
        place.isCompact = true
        place.showSettings()
        place.settingsSheetChanged(shown: false)
        #expect(place.settingsSheetShown == false)

        place.widened()
        #expect(place.tab == .catalog)
    }

    @Test func aSavedSettingsTabStaysSavedWhileACompactWindowShowsTheCatalog() {
        let place = ShellPlace()
        place.restore(tab: .settings, compact: true)
        #expect(place.tabToSave(saved: .settings) == .settings)
        #expect(place.tabToSave(saved: .lists) == .catalog)
        place.tab = .lists
        #expect(place.tabToSave(saved: .settings) == .lists)

        place.restore(tab: .settings, compact: false)
        place.tab = .catalog
        #expect(place.tabToSave(saved: .settings) == .catalog)
    }

    @Test func closingTheSheetEndsTheCatalogReplacement() {
        let place = ShellPlace()
        place.restore(tab: .settings, compact: true)
        place.showSettings()
        place.settingsSheetChanged(shown: false)
        #expect(place.tabToSave(saved: .settings) == .catalog)

        let narrowed = ShellPlace()
        narrowed.tab = .settings
        narrowed.narrowed()
        #expect(narrowed.tabToSave(saved: .settings) == .settings)
        narrowed.settingsSheetChanged(shown: false)
        #expect(narrowed.tabToSave(saved: .settings) == .catalog)
    }

    @Test func wideningShowsThePageTheSheetWasOn() {
        let place = ShellPlace()
        place.isCompact = true
        place.showSettingsPage(.account)
        // Back to the root, then on to another page, as the sheet's own stack does.
        place.settingsPath = NavigationPath()
        place.settingsPath.append(SettingsPage.stats)
        place.settingsPage = .stats

        place.widened()

        #expect(place.tab == .settings)
        #expect(place.settingsPage == .stats)
    }

    /// Where a window is as its import opens.
    enum ImportStart: CaseIterable {
        case settingsTab, settingsSheet, emptyCatalog

        var host: ShellSheetHost { self == .settingsSheet ? .settingsSheet : .window }

        @MainActor func open(in place: ShellPlace) {
            place.restore(tab: .catalog, compact: self == .settingsSheet)
            if self != .emptyCatalog { place.showSettingsPage(.category(.importExport)) }
            place.openSheet(.importTunes(self == .emptyCatalog ? .emptyCatalog : .settings))
        }
    }

    /// A sheet that changes its presenter, or whose presenter leaves, is a new sheet, and what was
    /// typed in the old one is gone.
    @Test(arguments: ImportStart.allCases)
    func aChangeOfTheWindowsSizeKeepsTheOpenImport(_ start: ImportStart) {
        let place = ShellPlace()
        start.open(in: place)
        let sheet = place.presentedSheet(from: start.host).wrappedValue
        #expect(sheet != nil)

        for change in [place.narrowed, place.widened, place.narrowed] {
            change()
            #expect(place.presentedSheet(from: start.host).wrappedValue == sheet)
            #expect(place.settingsSheetShown == (start == .settingsSheet))
        }
    }

    @Test func settingsMovesToItsTabOnceTheImportOverItCloses() {
        let place = ShellPlace()
        // Widening writes this path, which is no step of the person.
        place.tabPaths[.catalog] = PagePath(tune: "tune-1")
        ImportStart.settingsSheet.open(in: place)
        place.widened()

        place.presentedSheet(from: .settingsSheet).wrappedValue = nil
        place.presentedSheetClosed()

        #expect(place.settingsSheetShown == false)
        #expect(place.tab == .settings)
        #expect(place.settingsPage == .category(.importExport))
    }

    @Test func settingsMovesToItsSheetOnceTheImportOverItCloses() {
        let place = ShellPlace()
        ImportStart.settingsTab.open(in: place)
        place.narrowed()

        place.presentedSheet(from: .window).wrappedValue = nil
        place.presentedSheetClosed()

        #expect(place.settingsSheetShown)
        #expect(place.settingsPath == NavigationPath([SettingsPage.category(.importExport)]))
        #expect(place.tabToSave(saved: .settings) == .settings)
    }

    @Test func aWindowThatIsWideAgainKeepsTheSettingsTabUnderTheImport() {
        let place = ShellPlace()
        ImportStart.settingsTab.open(in: place)
        place.narrowed()
        place.widened()

        place.presentedSheet(from: .window).wrappedValue = nil
        place.presentedSheetClosed()

        #expect(place.tab == .settings)
        #expect(place.settingsSheetShown == false)
    }

    /// A widget can lead to the list that is open under Settings.
    @Test func openingTheListThatIsOpenClosesSettings() {
        let place = ShellPlace()
        place.restore(tab: .lists, compact: true)
        place.openList("list-1")
        place.showSettings()

        place.openList("list-1")
        #expect(place.settingsSheetShown == false)
        #expect(place.tabList == "list-1")
    }

    /// A widget or a notification can lead elsewhere while the import lies over Settings.
    @Test(arguments: [false, true], [false, true])
    func goingElsewhereClosesSettingsOnlyAfterTheImportOverIt(widensBefore: Bool, widensAfter: Bool) {
        let place = ShellPlace()
        // Widening writes this path, which is no step of the person.
        place.tabPaths[.catalog] = PagePath(tune: "tune-1")
        ImportStart.settingsSheet.open(in: place)

        if widensBefore { place.widened() }
        // The tab alone, since a tab's path that is written closes Settings too.
        place.tab = .tuner
        if widensAfter { place.widened() }
        #expect(place.presentedSheet(from: .settingsSheet).wrappedValue != nil)
        #expect(place.settingsSheetShown)

        place.presentedSheet(from: .settingsSheet).wrappedValue = nil
        place.presentedSheetClosed()
        #expect(place.settingsSheetShown == false)
        #expect(place.tab == .tuner)
    }

    /// Settings that closes takes the sheet over it down, which must not come back with it.
    @Test func closingSettingsClosesTheImportOverIt() {
        let place = ShellPlace()
        ImportStart.settingsSheet.open(in: place)

        place.settingsSheetChanged(shown: false)
        place.showSettings()

        #expect(place.presentedSheet(from: .settingsSheet).wrappedValue == nil)
    }

    /// A turn can make the row that opened the sheet again, so the shell keeps what the row waits for.
    @Test(arguments: [false, true])
    func theOpenerOfASheetHearsOnceThatItClosed(closesWithSettings: Bool) {
        let place = ShellPlace()
        place.restore(tab: .catalog, compact: true)
        if closesWithSettings { place.showSettings() }
        var closedCount = 0
        ShellSheetOpener(place: place)(.signIn(.signUp)) { closedCount += 1 }
        place.widened()
        place.narrowed()
        #expect(closedCount == 0)

        if closesWithSettings {
            place.settingsSheetChanged(shown: false)
        } else {
            place.presentedSheet(from: .window).wrappedValue = nil
        }
        place.presentedSheetClosed()
        place.openSheet(.exportData)
        place.presentedSheet(from: .window).wrappedValue = nil
        place.presentedSheetClosed()
        #expect(closedCount == 1)
    }

    @Test func anOpenSheetIsNotReplacedByAnother() {
        let place = ShellPlace()
        place.restore(tab: .catalog, compact: true)
        var closed: [String] = []
        place.openSheet(.signIn(.signUp)) { closed.append("sign-up") }
        place.openSheet(.exportData) { closed.append("export") }
        #expect(place.presentedSheet(from: .window).wrappedValue == .signIn(.signUp))

        place.presentedSheet(from: .window).wrappedValue = nil
        place.presentedSheetClosed()
        #expect(closed == ["sign-up"])
    }

    @Test func theMacSidebarShowsTheTunerRow() {
        let place = ShellPlace()
        place.showSidebarRoot(.tuner)
        #expect(place.sidebar == .tuner)
    }

    @Test func theMacSidebarFallsBackToTheCatalogWithNoRowOfItsOwn() {
        let place = ShellPlace()
        for destination in [Destination.settings, .lists] {
            place.sidebar = .recordings
            place.showSidebarRoot(destination)
            #expect(place.sidebar == .catalog)
        }
        place.showSidebarRoot(.recordings)
        #expect(place.sidebar == .recordings)
    }
}

@MainActor
struct PadShellTests {
    @Test func bothFormsShowTheSameListTuneAndScrollPlace() {
        // Both iOS shells read the same tab fields, so nothing converts on a size or form change.
        let place = ShellPlace()
        place.tab = .lists
        place.tabList = "l1"
        place.tabPaths[.lists, default: PagePath()].tune = "t1"
        place.scrollAnchors[.lists] = "item-3"
        #expect(PadTab.selected(place: place, status: nil, inSidebar: true) == .list(id: "l1"))
        #expect(PadTab.selected(place: place, status: nil, inSidebar: false) == .destination(.lists))
        // Choosing the top-level tab, as the top bar does, keeps the open list's tune and place.
        PadTab.choose(.destination(.lists), place: place, catalog: nil, inSidebar: false)
        #expect(place.tabPaths[.lists]?.tune == "t1")
        #expect(place.scrollAnchors[.lists] == "item-3")
    }

    @Test func onlyTheTunerFillsItsTabWithNoDetailColumn() {
        #expect(Destination.allCases.filter { !PadTab.hasDetailColumn($0) } == [.tuner])
    }
}

#if os(macOS)
    struct MacUpdatePromptTests {
        /// The prompt is a notice sheet: Update the primary, pressed by Return, Not Now beside it
        /// on Escape.
        @MainActor @Test func updateIsThePrimaryAndNotNowCancels() {
            let footer = UpdatePromptSheet.footer(canUpdate: true, update: {}, notNow: {})
            #expect(footer.primary?.title == UpdatePromptText.update)
            #expect(footer.cancel?.title == UpdatePromptText.notNow)
            let keys = MacSheetAction.keyboardRoles(
                cancel: footer.cancel, primary: footer.primary)
            #expect(keys.primary == .defaultAction)
            #expect(keys.cancel == .cancellation)
        }

        /// Without an App Store page there is nothing to update from, so Not now is the one
        /// primary.
        @MainActor @Test func withoutAStorePageNotNowIsThePrimary() {
            let footer = UpdatePromptSheet.footer(canUpdate: false, update: {}, notNow: {})
            #expect(footer.cancel == nil)
            #expect(footer.primary?.title == UpdatePromptText.notNow)
            #expect(footer.primary?.answersReturn == true)
            #expect(footer.escape != nil)
        }
    }
#endif

struct AccountItemTests {
    @Test func showsOnlyWithTheShellsActionAndNotWhileSelecting() {
        let action = MenuAction {}
        #expect(showsAccountItem(showAccount: action, isSelecting: false))
        #expect(showsAccountItem(showAccount: action, isSelecting: true) == false)
        #expect(showsAccountItem(showAccount: nil, isSelecting: false) == false)
        #expect(showsAccountItem(showAccount: nil, isSelecting: true) == false)
    }
}

/// The Now Playing panel on wide layouts: open or closed is the person's choice on this device,
/// kept until they change it.
@MainActor
@Suite final class NowPlayingPanelTests {
    private let suite = TemporaryDefaults("NowPlayingPanelTests")
    private var defaults: UserDefaults { suite.defaults }

    /// The panel as a shell builds it from what this device keeps.
    private func panel(_ player: PlayerModel = PlayerModel()) -> NowPlayingPanelToggle {
        NowPlayingPanelToggle(isOpen: defaults.bool(forKey: NowPlayingPanel.storageKey), player: player) {
            [defaults] in
            defaults.set($0, forKey: NowPlayingPanel.storageKey)
        }
    }

    private func playing() -> PlayerModel {
        let player = PlayerModel()
        player.play(PlayerItem(kind: .link, id: "l", title: "Soldier's Joy"))
        return player
    }

    @Test func thePanelButtonOpensAndClosesThePanel() {
        let player = playing()
        let window = UUID()
        #expect(NowPlayingPanel.isShown(isOpen: panel().isOpen, player, nil, in: window) == false)

        panel().toggle()
        #expect(NowPlayingPanel.isShown(isOpen: panel().isOpen, player, nil, in: window))

        // A tap on the bar's item opens and closes it too, and never shows the full player.
        PlayerBar.openItem(player, panel: panel(), window: window, recordingPage: nil)
        #expect(NowPlayingPanel.isShown(isOpen: panel().isOpen, player, nil, in: window) == false)
        PlayerBar.openItem(player, panel: panel(), window: window, recordingPage: nil)
        #expect(NowPlayingPanel.isShown(isOpen: panel().isOpen, player, nil, in: window))
        #expect(player.showsExpanded(in: window) == false)
    }

    /// The panel's state lives with the shell, beside every tab and screen, so moving between
    /// them never closes it: only a shell reads what the device keeps and draws the panel.
    @Test func thePanelStaysOpenAcrossScreens() throws {
        let shells: Set = ["Pad/PadShell.swift", "Shell/SplitShell.swift"]
        for file in SourceScan.files() {
            let path = SourceScan.relative(file)
            guard path != "Player/NowPlayingPanel.swift" else { continue }
            let code = SourceScan.withoutComments(try SourceScan.text(at: file))
            let holdsPanel = code.contains("NowPlayingPanel.storageKey") || code.contains("NowPlayingPanel(player:")
            #expect(!holdsPanel || shells.contains(path), "\(path) keeps or draws the Now Playing panel")
        }
    }

    @Test func closingThePlayerHidesThePanelAndTheNextPlayShowsIt() {
        let player = playing()
        let window = UUID()
        panel().toggle()

        player.close()
        #expect(NowPlayingPanel.isShown(isOpen: panel().isOpen, player, nil, in: window) == false)
        player.play(PlayerItem(kind: .link, id: "l2", title: "Kitchen Girl"))
        #expect(NowPlayingPanel.isShown(isOpen: panel().isOpen, player, nil, in: window))
    }

    /// Where the panel fits, a link that starts opens the panel to show its player, never the
    /// phone's full player; where none fits, the full player stays asked for.
    @Test func aLinkThatStartsWhereThePanelFitsOpensThePanel() throws {
        let window = UUID()
        let player = PlayerModel()
        player.play(try #require(PlayerItem.link(SampleCatalog.links[0])))
        #expect(player.showsExpanded(in: window))

        NowPlayingPanel.answerFullPlayerRequest(player, panel: nil, in: window)
        #expect(player.showsExpanded(in: window))

        NowPlayingPanel.answerFullPlayerRequest(player, panel: panel(), in: window)
        #expect(panel().isOpen)
        #expect(player.showsExpanded(in: window) == false)
    }

    /// Closing the Mac panel's column while the window has room is the person closing it; the
    /// system folding it for a narrow window keeps their choice, and the column reads as closed
    /// until there is room again.
    @Test func onlyThePersonClosesTheMacPanel() {
        var isOpen = true
        var collapsed = false
        let open = Binding {
            isOpen
        } set: {
            isOpen = $0
        }
        let folded = Binding {
            collapsed
        } set: {
            collapsed = $0
        }

        let narrow = NowPlayingPanel.presentation(shows: true, isOpen: open, collapsed: folded, hasRoom: false)
        narrow.wrappedValue = false
        #expect(isOpen)
        #expect(narrow.wrappedValue == false)

        let wide = NowPlayingPanel.presentation(shows: true, isOpen: open, collapsed: folded, hasRoom: true)
        wide.wrappedValue = true
        #expect(isOpen && !collapsed)
        wide.wrappedValue = false
        #expect(isOpen == false)

        // Without room the panel never shows, whatever the person left open.
        isOpen = true
        collapsed = false
        #expect(
            NowPlayingPanel.presentation(shows: true, isOpen: open, collapsed: folded, hasRoom: false).wrappedValue
                == false)
    }

    /// The page's own controls are the player there, so the bar gives way, but the panel stays,
    /// so the page never shifts.
    @Test func thePanelStaysOpenOnThePlayingRecordingsPage() {
        let player = PlayerModel()
        let window = UUID()
        let page = UUID()
        player.play(PlayerItem(kind: .recording, id: "r1", title: "Kitchen Girl"), page: page)
        player.pageShown(page, surface: .page, recordingID: "r1", window: window) {}
        panel().toggle()

        #expect(PlayerBar.isShown(player, nil, in: window) == false)
        #expect(NowPlayingPanel.isShown(isOpen: panel().isOpen, player, nil, in: window))
    }

    /// Playback the recording page started opens that page from the bar, as on the phone; the
    /// panel stays as it is.
    @Test func aTapOnPlaybackThePageStartedOpensThePage() {
        let player = PlayerModel()
        let place = ShellPlace()
        player.play(PlayerItem(kind: .recording, id: "r1", title: "Kitchen Girl"), page: UUID())

        PlayerBar.openItem(player, panel: panel(), window: UUID(), recordingPage: .shell(place, player: player))

        #expect(place.takeUnreportedOpen(of: "r1")?.tab == .listen)
        #expect(panel().isOpen == false)
    }
}
