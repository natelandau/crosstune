import CoreGraphics
import CoreLocation
import CrosstuneStore
import CrosstuneTestSupport
import SwiftUI
import Testing

@testable import CrosstuneRecording
@testable import CrosstuneUI

@MainActor
struct PlacePanelTests {
    private let heights = PlacePanelHeights(clearHeight: 600, header: 110, leastSmall: 200)

    /// Where a drag that would come to rest at `height` leaves the panel.
    @Test(arguments: [
        (560.0, PlacePanelRest.tall), (480.0, .tall), (400.0, .small), (300.0, .small), (100.0, .closed),
        (-200.0, .closed),
    ])
    func aDragEndsAtTheNearestRest(height: Double, rest: PlacePanelRest) {
        #expect(heights.rest(near: height) == rest)
    }
}

/// The position button over the map of recordings: what a press shows, asks, and finds.
@MainActor
struct PositionFinderTests {
    private let position = Coordinate(lat: 40.6855, lon: -74.0046, accuracyM: 10)
    private let map = RecordingsMapModel()

    /// What a press leads to in each state of location access, before the person answers anything.
    @Test(
        arguments: [
            (.notDetermined, true, .ask, 0), (.denied, true, .off, 0), (.restricted, true, .off, 0),
            (.notDetermined, false, .off, 0), (.authorizedAlways, true, nil, 1),
        ] as [(CLAuthorizationStatus, Bool, PositionNote?, Int)])
    func aPressAsksSaysOrFinds(
        status: CLAuthorizationStatus, servicesOn: Bool, note: PositionNote?, requests: Int
    ) async {
        let manager = AccessManager(status)
        let device = FakeLocation(position)
        let finder = PositionFinder()

        await finder.press(
            PositionContext(
                access: LocationAccess(manager: manager, servicesEnabled: { servicesOn }), device: device, map: map))

        #expect(finder.note == note)
        #expect(device.requests == requests)
        #expect(manager.prompts == 0)
        #expect(map.showsPosition == (requests == 1))
        #expect(map.takePositionToShow() == (requests == 1 ? position : nil))
        // The map takes a position once, so nothing holds it after.
        #expect(map.positionToShow == nil)
    }

    @Test(arguments: [CLAuthorizationStatus.authorizedAlways, .denied])
    func continueAsksTheSystemThenFollowsTheAnswer(answer: CLAuthorizationStatus) async throws {
        let manager = AccessManager(.notDetermined)
        let access = LocationAccess(manager: manager)
        let device = FakeLocation(position)
        let finder = PositionFinder()
        await finder.press(PositionContext(access: access, device: device, map: map))

        let continued = Task {
            await finder.continueToQuestion(PositionContext(access: access, device: device, map: map))
        }
        try await eventually { manager.prompts == 1 }
        #expect(device.requests == 0)
        manager.authorizationStatus = answer
        access.authorizationChanged()
        await continued.value

        #expect(finder.note == (answer == .denied ? .off : nil))
        #expect(map.takePositionToShow() == (answer == .denied ? nil : position))
    }

    @Test func aPositionTheSystemCannotGiveIsSaidUntilTheNextPress() async {
        let access = LocationAccess(manager: AccessManager(.authorizedAlways))
        let device = FakeLocation(nil)
        let finder = PositionFinder()
        await finder.press(PositionContext(access: access, device: device, map: map))
        #expect(finder.note == .notFound)
        #expect(map.showsPosition == false)

        device.fix = position
        await finder.press(PositionContext(access: access, device: device, map: map))
        #expect(finder.note == nil)
        #expect(map.takePositionToShow() == position)
    }

    #if os(macOS)
        /// A popover closes itself as the pointer goes down, and the button acts as it comes up.
        @Test func theClickThatClosesTheNoteDoesNotOpenItAgain() {
            let finder = PositionFinder()
            finder.noteClosed(byClick: 7)
            #expect(finder.isEndOfClosing(click: 7))
            #expect(finder.isEndOfClosing(click: 7) == false)

            finder.noteClosed(byClick: 8)
            #expect(finder.isEndOfClosing(click: 9) == false)
            // Closed by Escape, then a press from the keyboard.
            finder.noteClosed(byClick: nil)
            #expect(finder.isEndOfClosing(click: nil) == false)
        }
    #endif

    @Test func aMapLeftWhileThePositionIsFoundDoesNotMove() async {
        let access = LocationAccess(manager: AccessManager(.authorizedAlways))
        let device = FakeLocation(position)
        device.holds = true
        let finder = PositionFinder()
        let press = Task {
            await finder.run { await $0.press(PositionContext(access: access, device: device, map: map)) }
        }
        await device.hasText()

        finder.stop()
        // A fix that lands after the stop.
        await device.answer()
        await press.value

        #expect(map.takePositionToShow() == nil)
        #expect(map.showsPosition == false)
        #expect(finder.note == nil)

        device.holds = false
        await finder.run { await $0.press(PositionContext(access: access, device: device, map: map)) }
        #expect(map.takePositionToShow() == position)
    }

    @Test func aSearchFromTheNoteShowsAsWorkAndTakesNoSecondPress() async throws {
        let manager = AccessManager(.notDetermined)
        let access = LocationAccess(manager: manager)
        let device = FakeLocation(position)
        device.holds = true
        let finder = PositionFinder()
        await finder.run { await $0.press(PositionContext(access: access, device: device, map: map)) }

        let continued = Task {
            await finder.run { await $0.continueToQuestion(PositionContext(access: access, device: device, map: map)) }
        }
        try await eventually { manager.prompts == 1 }
        manager.authorizationStatus = .authorizedAlways
        access.authorizationChanged()
        try await eventually { finder.search?.phase == .working }

        await finder.run { await $0.press(PositionContext(access: access, device: device, map: map)) }
        #expect(device.requests == 1)

        await device.answer()
        await continued.value
        #expect(finder.search?.phase == .idle)
        #expect(map.takePositionToShow() == position)
    }

    /// The system reads the position for as long as the map holds the dot.
    @Test(
        arguments: [
            (true, .allowed, true, .active, true), (false, .allowed, true, .active, false),
            (true, .off, true, .active, false), (true, nil, true, .active, false),
            (true, .allowed, false, .active, false), (true, .allowed, true, .inactive, false),
            (true, .allowed, true, .background, false),
        ] as [(Bool, LocationAccess.Status?, Bool, ScenePhase, Bool)])
    func theMapHoldsTheDotOnlyWhileItCanBeSeen(
        asked: Bool, access: LocationAccess.Status?, isOnShow: Bool, phase: ScenePhase, draws: Bool
    ) {
        #expect(
            RecordingsMapView.drawsPosition(asked: asked, access: access, isOnShow: isOnShow, phase: phase) == draws)
    }
}

#if os(macOS)
    import AppKit
    import CrosstuneAnalytics
    import CrosstuneCommands
    import CrosstuneDesign
    import MapKit

    /// The Recordings screen with its map, as an iPhone, a wide iPad window, or the Mac shows it,
    /// read and pressed as VoiceOver does.
    @MainActor
    @Suite(.serialized, .enabled(if: hasWindowServer, "Needs a window server to draw the screen"))
    struct RecordingsMapTests {
        private let root = TemporaryRoot()

        /// Where the window shows the map.
        private enum Layout {
            case inPlaceOfList, besideList
            /// The Mac's window, with the map in its detail column.
            case mac
        }

        /// What the menu bar gets from the window.
        @MainActor private final class MenuValues {
            var recordingsView: Binding<RecordingsViewChoice>?
            var mapZoom: MapZoomActions?
        }

        private struct ReadsMenuValues: View {
            let values: MenuValues
            @FocusedValue(\.recordingsView) private var recordingsView
            @FocusedValue(\.mapZoom) private var mapZoom

            var body: some View {
                Color.clear
                    .onChange(of: recordingsView?.wrappedValue, initial: true) {
                        values.recordingsView = recordingsView
                    }
                    .onChange(of: mapZoom, initial: true) { values.mapZoom = mapZoom }
            }
        }

        /// The screen as a phone shows it, upright or sideways as the place says. A turn keeps its views.
        private struct Phone: View {
            let place: ShellPlace
            let path: ShellValue<PagePath>

            var body: some View {
                NavigationStack {
                    RecordingsScreen()
                        .environment(\.stackPath, path)
                        .environment(\.recordingsMap, RecordingsScreenMap(place, drawnBy: .screen))
                }
                .environment(\.phoneIsSideways, place.isSideways)
            }
        }

        /// The list and the detail column beside each other, over the place the shell keeps.
        private struct Columns: View {
            let place: ShellPlace

            var body: some View {
                HStack(spacing: 0) {
                    NavigationStack {
                        RecordingsScreen()
                            .environment(\.recordingsMap, RecordingsScreenMap(place, drawnBy: .detailColumn))
                            .environment(\.detailTune, place.listedTuneValue(in: .recordings))
                            .environment(\.detailRecording, place.recordingValue(in: .recordings))
                    }
                    .frame(width: 360)
                    NavigationStack {
                        PadDetail(
                            detail: (place.tabPaths[.recordings] ?? PagePath()).detail,
                            recordingsMap: place.recordingsMap,
                            onCloseRecording: { place.tabPaths[.recordings]?.recording = nil },
                            onCloseTune: { place.tabPaths[.recordings]?.tune = nil })
                    }
                }
            }
        }

        @MainActor private final class Shown {
            let store: CrosstuneStore
            let model: RecordingsModel
            let catalog: CatalogModel
            let place = ShellPlace()
            let sink = RecordingAnalyticsSink()
            let device = FakeLocation()
            let openSheets = ShellCover()
            let menu = MenuValues()
            private let player = PlayerModel(audio: FakeAudio())
            private let access: LocationAccess
            private let layout: Layout
            let window: NSWindow
            private let stopAccessibility: () -> Void

            var map: RecordingsMapModel { place.recordingsMap }

            /// What the window has open over the Recordings screen.
            var path: PagePath {
                get { layout == .mac ? place.detailPath : place.tabPaths[.recordings] ?? PagePath() }
                set {
                    if layout == .mac { place.detailPath = newValue } else { place.tabPaths[.recordings] = newValue }
                }
            }

            init(store: CrosstuneStore, layout: Layout, access: CLAuthorizationStatus) {
                self.store = store
                self.access = LocationAccess(manager: AccessManager(access))
                self.layout = layout
                model = RecordingsModel(store: store)
                catalog = CatalogModel(store: store)
                place.tab = .recordings
                place.sidebar = .recordings
                stopAccessibility = buildAccessibilityElements()
                window = hiddenWindow(
                    size: CGSize(width: layout == .inPlaceOfList ? 393 : 1300, height: 800), styleMask: [.titled],
                    appearance: .aqua, reportsKey: true)
                show(layout)
                window.orderFrontRegardless()
            }

            /// Builds the screen again for `layout`, as a change of the window's width does.
            func show(_ layout: Layout) {
                // As a phone's tab keeps what is pushed.
                let path = ShellValue { [place] in
                    place.tabPaths[.recordings] ?? PagePath()
                } set: { [place] in
                    place.tabPaths[.recordings] = $0
                }
                let openPage = RecordingPageOpener(place: place) { [place] id, tab, source in
                    if layout == .mac {
                        place.openRecordingPage(id, tab: tab, source: source)
                    } else {
                        place.openRecordingPageInTabs(id, source: source)
                    }
                }
                window.contentView = NSHostingView(
                    rootView: Group {
                        switch layout {
                        case .inPlaceOfList:
                            Phone(place: place, path: path)
                        case .besideList:
                            Columns(place: place)
                        case .mac:
                            SplitShell(
                                store: store, player: player, stage: EmbedStage(), place: place, recordingsShown: 0,
                                onRecord: MenuAction {}, onRecordFromRecordings: MenuAction {}
                            )
                            .environment(player)
                            .environment(catalog)
                        }
                    }
                    .background { ReadsMenuValues(values: menu) }
                    .environment(model)
                    .environment(\.openRecordingPage, openPage)
                    .environment(\.store, store)
                    .environment(\.locationProvider, device)
                    .environment(\.locationAccess, access)
                    .environment(\.openSheets, openSheets)
                    .environment(\.analytics, sink.client))
            }

            /// Turns the phone. Its window takes the other shape with it.
            func turn(sideways: Bool) {
                window.setContentSize(sideways ? CGSize(width: 874, height: 402) : CGSize(width: 402, height: 874))
                place.isSideways = sideways
            }

            func close() throws {
                window.contentView = nil
                window.close()
                stopAccessibility()
                // The store's folder goes with the test, and SQLite reports a file removed while
                // it is open.
                try store.close()
            }

            func element(_ label: String) -> NSObject? {
                accessibilityElement(in: window) { $0 == label }
            }

            /// The last element of the window with `label`, as the detail column's comes after the
            /// list column's.
            func lastElement(_ label: String) -> NSObject? {
                var left = labels(naming: label).count { $0 == label }
                return accessibilityElement(in: window) {
                    if $0 == label { left -= 1 }
                    return $0 == label && left == 0
                }
            }

            /// The window of the popover open over this one.
            var popover: NSWindow? { window.childWindows?.first { $0.isVisible } }

            /// Opens the first place on the map.
            func openHall() async throws {
                map.view = .map
                try await eventually { [self] in !map.places.isEmpty }
                map.open(map.places.first?.key)
                try await eventually { [self] in !labels(naming: "Hall").isEmpty }
            }

            /// Presses a key while `holder` has the keyboard. The rows, the map, and nothing are given
            /// it here. A field and a popover must have it already.
            func press(
                keyCode: UInt16, _ character: UInt32, _ modifiers: NSEvent.ModifierFlags = [],
                isRepeat: Bool = false, in holder: KeyHolder = .rows
            ) throws {
                var window = window
                let characters = String(try #require(UnicodeScalar(character)))
                switch holder {
                case .rows:
                    let table = try #require(Self.table(in: window.contentView))
                    window.makeFirstResponder(table)
                    try #require(window.firstResponder === table)
                case .map:
                    let map = try #require(Self.mapView(in: window.contentView))
                    window.makeFirstResponder(map)
                    try #require(window.firstResponder === map)
                case .nothing:
                    window.makeFirstResponder(nil)
                    try #require(window.firstResponder === window)
                case .field(let text): try #require(editedText == text)
                case .popover:
                    window = try #require(popover)
                    try #require(window.isKeyWindow)
                }
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    let event = try #require(
                        NSEvent.keyEvent(
                            with: type, location: .zero, modifierFlags: modifiers,
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                            context: nil, characters: characters, charactersIgnoringModifiers: characters,
                            isARepeat: isRepeat && type == .keyDown, keyCode: keyCode))
                    // Through the app's queue, as a real key comes, which makes it the current event.
                    // AppKit sends that one on when no view uses it, and with none a blank one.
                    NSApplication.shared.postEvent(event, atStart: true)
                    try #require(
                        NSApplication.shared.nextEvent(
                            matching: [.keyDown, .keyUp], until: .now, inMode: .default, dequeue: true) != nil)
                    try #require(NSApplication.shared.currentEvent?.type == type)
                    // The app runs its event monitors, then passes a key to the key window only,
                    // which a hidden window never is.
                    NSApplication.shared.sendEvent(event)
                    window.sendEvent(event)
                }
            }

            var rows: NSTableView? { Self.table(in: window.contentView) }

            /// The recordings' rows. The sidebar's table is an outline.
            private static func table(in view: NSView?) -> NSTableView? {
                guard let view else { return nil }
                if let table = view as? NSTableView, table.numberOfRows > 0, table.style != .sourceList { return table }
                return view.subviews.lazy.compactMap { table(in: $0) }.first
            }

            /// The editable text field that holds `text`.
            func field(holding text: String) -> NSTextField? { Self.field(holding: text, in: window.contentView) }

            /// The text of the field that has the keyboard, nil where none has it.
            var editedText: String? {
                guard let editor = window.firstResponder as? NSTextView, editor.delegate is NSTextField else {
                    return nil
                }
                return editor.string
            }

            /// Gives `field` the keyboard, which can stay on the rows in a window that is never key.
            func focus(_ field: NSTextField?) {
                window.makeFirstResponder(field)
                // SwiftUI learns of the new focus as it next draws.
                for _ in 0..<5 {
                    window.contentView?.layoutSubtreeIfNeeded()
                    RunLoop.main.run(until: .now)
                }
            }

            private static func field(holding text: String, in view: NSView?) -> NSTextField? {
                guard let view else { return nil }
                if let field = view as? NSTextField, field.isEditable, field.stringValue == text { return field }
                return view.subviews.lazy.compactMap { field(holding: text, in: $0) }.first
            }

            private static func mapView(in view: NSView?) -> MKMapView? {
                guard let view else { return nil }
                return view as? MKMapView ?? view.subviews.lazy.compactMap { mapView(in: $0) }.first
            }

            /// Every label that names the recording `title`, in reading order.
            func labels(naming title: String) -> [String] {
                var labels: [String] = []
                _ = accessibilityElement(in: window) { label in
                    if label.contains(title) { labels.append(label) }
                    return false
                }
                return labels
            }
        }

        private func recording(_ id: String, _ label: String, place: String? = nil) -> Recording {
            var recording = Recording(
                id: id, tuneID: nil, source: "microphone", addedAt: noon, label: label, state: "ready")
            recording.placeName = place
            if place != nil {
                recording.placeLat = 40.6855
                recording.placeLon = -74.0046
            }
            return recording
        }

        private func show(
            _ recordings: [Recording], _ layout: Layout = .inPlaceOfList,
            access: CLAuthorizationStatus = .notDetermined
        ) async throws -> Shown {
            let store = try root.open()
            try await store.write { writer in
                for recording in recordings { try writer.put(recording, at: noon) }
            }
            let shown = Shown(store: store, layout: layout, access: access)
            try await eventually { shown.model.arrangement(.default)?.count == recordings.count }
            return shown
        }

        @Test func theViewChoiceShowsOnceThereIsARecording() async throws {
            let shown = try await show([])
            defer { #expect(throws: Never.self) { try shown.close() } }
            shown.map.view = .map
            try await eventually { shown.element(RecordingsScreen.emptyTitle) != nil }
            #expect(shown.element(RecordingsMapText.map) == nil)

            let first = recording("r1", "Porch")
            try await shown.store.write { writer in try writer.put(first, at: noon) }
            try await eventually { shown.element(RecordingsMapText.map) != nil }
        }

        /// Only a phone's toolbar enters a selection, so this draws the choice over a bare list.
        @Test func theViewChoiceIsHiddenWhileSelecting() async throws {
            let shown = try await show([recording("r1", "Porch")])
            defer { #expect(throws: Never.self) { try shown.close() } }
            func draw(isSelecting: Bool) {
                shown.window.contentView = NSHostingView(
                    rootView: Text(verbatim: "Rows").modifier(
                        RecordingsMapOverList(
                            model: shown.model, map: shown.map, isMapChosen: false, cover: nil,
                            arrangement: shown.model.arrangement(.default), sort: .constant(.default),
                            isSelecting: isSelecting, openRecording: nil, openTune: { _, _ in })
                    )
                    .environment(\.recordingsMap, RecordingsScreenMap(shown.place, drawnBy: .screen)))
            }
            draw(isSelecting: false)
            try await eventually { shown.element("Rows") != nil && shown.element(RecordingsMapText.map) != nil }
            draw(isSelecting: true)
            try await eventually { shown.element("Rows") != nil && shown.element(RecordingsMapText.map) == nil }
        }

        @Test func withoutALocationListsThemAndKeepsTheOtherFilters() async throws {
            let shown = try await show([recording("r1", "Porch", place: "Hall"), recording("r2", "Barn")])
            defer { #expect(throws: Never.self) { try shown.close() } }
            await shown.model.setFilter(.key, to: .notSet)
            // In the first recording's location and the second's title.
            shown.model.query = "a"
            shown.map.view = .map
            let button = RecordingsMapText.withoutLocation(1)
            try await eventually { shown.element(button) != nil }

            try pressAccessibilityElement(shown.element(button))

            try await eventually { shown.map.view == .list && shown.model.filters.location == .notSet }
            #expect(shown.model.filters.key == .notSet)
            #expect(shown.model.query == "a")
            // The table takes a turn to drop the rows the filter leaves out.
            try await eventually {
                !shown.labels(naming: "Barn").isEmpty && shown.labels(naming: "Porch").isEmpty
            }
        }

        @Test func aPlacesRowsReadAsTheListsRowsDo() async throws {
            let shown = try await show([
                recording("r1", "Porch", place: "Hall"), recording("r2", "Barn"),
            ])
            defer { #expect(throws: Never.self) { try shown.close() } }
            try await eventually { !shown.labels(naming: "Porch").isEmpty }
            let listed = shown.labels(naming: "Porch")

            shown.map.view = .map
            try await eventually { !shown.map.places.isEmpty && shown.labels(naming: "Porch").isEmpty }
            shown.map.open(shown.map.places.first?.key)

            try await eventually { !shown.labels(naming: "Porch").isEmpty }
            #expect(shown.labels(naming: "Porch") == listed)
            #expect(shown.labels(naming: "Barn").isEmpty)
            #expect(shown.labels(naming: "Hall").isEmpty == false)
        }

        /// MapKit draws no pins in a hidden window, and the stack's Back button is in the window's
        /// toolbar, so this opens the place and pops the page as those two do.
        @Test func aVisitToARecordingComesBackToTheOpenPlace() async throws {
            let shown = try await show([recording("r1", "Porch", place: "Hall"), recording("r2", "Barn")])
            defer { #expect(throws: Never.self) { try shown.close() } }
            try await eventually { shown.element(RecordingsMapText.map) != nil }
            try pressAccessibilityElement(shown.element(RecordingsMapText.map))
            await shown.model.setFilter(.key, to: .notSet)
            try await eventually { shown.map.places.count == 1 && shown.labels(naming: "Porch").isEmpty }

            shown.map.open(shown.map.places.first?.key)
            try await eventually { !shown.labels(naming: "Porch").isEmpty }
            let place = try #require(shown.map.openPlace)
            try pressAccessibilityElement(accessibilityElement(in: shown.window) { $0.contains("Porch") })
            try await eventually { shown.place.tabPaths[.recordings]?.recording == "r1" }
            try await eventually { shown.element(RecordingsMapText.map) == nil }

            shown.place.tabPaths[.recordings]?.recording = nil

            try await eventually { shown.element(RecordingsMapText.map) != nil }
            #expect(shown.map.openPlace == place)
            #expect(shown.map.view == .map)
            #expect(shown.model.filters.key == .notSet)
            try await eventually { !shown.labels(naming: "Porch").isEmpty }
        }

        @Test func aMapWithNothingToShowSaysWhy() async throws {
            let shown = try await show([recording("r1", "Porch"), recording("r2", "Barn")])
            defer { #expect(throws: Never.self) { try shown.close() } }
            shown.map.view = .map
            try await eventually { shown.element(RecordingsMapText.noLocations) != nil }
            #expect(shown.element(RecordingsMapText.withoutLocation(2)) == nil)

            shown.model.query = "no such recording"
            try await eventually { shown.element(RecordingsListText.nothingMatches) != nil }

            // Recordings that pass with no location keep the map, with a way to list them.
            shown.model.query = "Barn"
            let placed = recording("r3", "Creek", place: "Hall")
            try await shown.store.write { writer in try writer.put(placed, at: noon) }
            try await eventually { shown.element(RecordingsMapText.withoutLocation(1)) != nil }
            #expect(shown.element(RecordingsMapText.noLocations) == nil)
            #expect(shown.element(RecordingsListText.nothingMatches) == nil)
        }

        @Test func aTurnKeepsTheOpenPlaceAndCloseBringsBackWhatThePhoneShows() async throws {
            let shown = try await show([recording("r1", "Porch", place: "Hall"), recording("r2", "Barn")])
            defer { #expect(throws: Never.self) { try shown.close() } }
            try await shown.openHall()
            let place = try #require(shown.map.openPlace)

            for sideways in [true, false, true] {
                shown.turn(sideways: sideways)
                try await eventually { !shown.labels(naming: "Porch").isEmpty }
                #expect(shown.map.openPlace == place)
                #expect(shown.labels(naming: "Barn").isEmpty)
            }
            #expect(shown.sink.captures.map(\.name) == ["recordings_place_opened"])

            try pressAccessibilityElement(shown.element(SheetCloseButton.close))
            try await eventually { shown.map.openPlace == nil && !shown.labels(naming: "Barn").isEmpty }
            #expect(shown.element(PositionText.button) != nil)
        }

        /// The first change builds the screen again, as a turn does on the largest iPhones. Done stands
        /// for the selection.
        @Test func aTurnKeepsASelectionAndTheMapComesBackAfterIt() async throws {
            let shown = try await show([recording("r1", "Porch", place: "Hall"), recording("r2", "Barn")])
            defer { #expect(throws: Never.self) { try shown.close() } }
            shown.map.view = .map
            shown.turn(sideways: true)
            shown.map.selection.enter(with: "r2")
            shown.place.widened()
            shown.show(.inPlaceOfList)

            for sideways in [true, false, true, false] {
                shown.turn(sideways: sideways)
                try await eventually {
                    (shown.element(PositionText.button) != nil) == sideways && !shown.labels(naming: "Barn").isEmpty
                        && shown.element(TuneSelection.done) != nil
                }
                #expect(shown.map.selection.ids == ["r2"])
            }

            try pressAccessibilityElement(shown.element(TuneSelection.done))
            try await eventually {
                shown.element(PositionText.button) != nil && shown.labels(naming: "Barn").isEmpty
            }
            #expect(shown.map.selection.isActive == false)
        }

        @Test func openingAPlaceBesideTheListEndsTheSelection() async throws {
            let shown = try await show([recording("r1", "Porch", place: "Hall"), recording("r2", "Barn")])
            defer { #expect(throws: Never.self) { try shown.close() } }
            shown.turn(sideways: true)
            shown.map.selection.enter(with: "r2")
            shown.place.widened()
            shown.show(.inPlaceOfList)
            try await eventually { shown.element(TuneSelection.done) != nil }

            try await shown.openHall()
            try await eventually { shown.map.selection.isActive == false && shown.labels(naming: "Barn").isEmpty }
            #expect(shown.map.openPlace != nil)
        }

        /// The position button shows only over the map, so it stands for the map here.
        @Test(arguments: [Layout.besideList, .mac])
        private func aRecordingCoversTheMapBesideTheListAndClosesBackToIt(layout: Layout) async throws {
            let shown = try await show(
                [recording("r1", "Porch", place: "Hall"), recording("r2", "Barn")], layout)
            defer { #expect(throws: Never.self) { try shown.close() } }
            try await eventually { shown.element(RecordingsMapText.map) != nil }
            #expect(shown.element(PositionText.button) == nil)
            try pressAccessibilityElement(shown.element(RecordingsMapText.map))
            try await eventually { shown.element(PositionText.button) != nil }

            shown.map.open(shown.map.places.first?.key)
            try await eventually { !shown.labels(naming: "Hall").isEmpty && shown.labels(naming: "Barn").isEmpty }
            let place = try #require(shown.map.openPlace)
            try pressAccessibilityElement(accessibilityElement(in: shown.window) { $0.contains("Porch") })
            try await eventually { shown.path.recording == "r1" }
            try await eventually { shown.element(PositionText.button) == nil }

            if layout == .mac {
                try await eventually { shown.labels(naming: SheetCloseButton.close).count == 2 }
                try pressAccessibilityElement(shown.lastElement(SheetCloseButton.close))
            } else {
                // The iPad's Close is in the window's toolbar.
                shown.path.recording = nil
            }

            try await eventually { shown.element(PositionText.button) != nil }
            #expect(shown.map.openPlace == place)
            try pressAccessibilityElement(shown.element(SheetCloseButton.close))
            try await eventually { shown.map.openPlace == nil && !shown.labels(naming: "Barn").isEmpty }
        }

        private enum Cover {
            case page
            case sheet
        }

        /// The map stays mounted under both, so only the cover's arrival can end the search.
        @Test(arguments: [Layout.inPlaceOfList, .besideList, .mac], [Cover.page, .sheet])
        private func aCoverOverTheMapEndsTheSearchForThePosition(layout: Layout, cover: Cover) async throws {
            let shown = try await show(
                [recording("r1", "Porch", place: "Hall")], layout, access: .authorizedAlways)
            defer { #expect(throws: Never.self) { try shown.close() } }
            shown.device.holds = true
            shown.device.answersCancelledAtOnce = true
            shown.map.view = .map
            try await eventually { shown.element(PositionText.button) != nil }
            try pressAccessibilityElement(shown.element(PositionText.button))
            try await eventually { shown.device.heldCount == 1 }

            switch cover {
            case .page: shown.path = PagePath(recording: "r1")
            case .sheet: shown.openSheets.claim()
            }

            try await eventually { shown.device.heldCount == 0 }
            #expect(shown.map.showsPosition == false)
        }

        @Test(arguments: [Layout.besideList, .mac])
        private func aTuneHasACloseOnlyOverTheMap(layout: Layout) async throws {
            let shown = try await show([recording("r1", "Porch", place: "Hall")], layout)
            defer { #expect(throws: Never.self) { try shown.close() } }
            shown.path = PagePath(tune: "t1")
            try await eventually { shown.element(TuneScreen.gone) != nil }
            #expect(shown.element(SheetCloseButton.close) == nil)

            // Choosing Map closes the page the list opened, which would cover the map.
            try pressAccessibilityElement(shown.element(RecordingsMapText.map))
            try await eventually { shown.element(PositionText.button) != nil }
            #expect(shown.path.tune == nil)

            shown.path = PagePath(tune: "t1")
            try await eventually { shown.element(SheetCloseButton.close) != nil }
            #expect(shown.element(PositionText.button) == nil)
            try pressAccessibilityElement(shown.element(SheetCloseButton.close))
            try await eventually { shown.element(PositionText.button) != nil }
        }

        /// The menu bar's Show Recordings As, Zoom In, and Zoom Out. A page over the map leaves
        /// Command-Plus and Command-Minus to the recording's wave.
        @Test func theMenuActsOnTheMapOnlyWhileNothingCoversIt() async throws {
            let shown = try await show([recording("r1", "Porch", place: "Hall")], .mac)
            defer { #expect(throws: Never.self) { try shown.close() } }
            try await eventually { shown.menu.recordingsView?.wrappedValue == .list }
            #expect(shown.menu.mapZoom == nil)
            shown.path = PagePath(tune: "t1")

            shown.menu.recordingsView?.wrappedValue = .map
            try await eventually { shown.menu.recordingsView?.wrappedValue == .map && shown.menu.mapZoom != nil }
            #expect(shown.path == PagePath())

            try await eventually { shown.map.region != nil }
            let fitted = try #require(shown.map.region).span.longitudeDelta
            shown.menu.mapZoom?.zoomOut()
            try await eventually { shown.map.region.map { $0.span.longitudeDelta > fitted } == true }

            shown.path.recording = "r1"
            try await eventually { shown.menu.mapZoom == nil }
            #expect(shown.menu.recordingsView != nil)
            shown.path.recording = nil
            try await eventually { shown.menu.mapZoom != nil }

            shown.openSheets.claim()
            try await eventually { shown.menu.mapZoom == nil && shown.menu.recordingsView == nil }
            shown.openSheets.release()
            try await eventually { shown.menu.mapZoom != nil && shown.menu.recordingsView != nil }

            shown.place.sidebar = .catalog
            try await eventually { shown.menu.mapZoom == nil && shown.menu.recordingsView == nil }
        }

        /// What has the keyboard.
        private enum KeyHolder {
            /// As after an arrow key, a click on the map, and a click on a pin.
            case rows, map, nothing
            case field(holding: String)
            case popover
        }

        @Test(arguments: [KeyHolder.rows, .map, .nothing])
        private func escapeClosesTheOpenPlaceUnlessASheetIsOpen(holder: KeyHolder) async throws {
            let shown = try await show(
                [recording("r1", "Porch", place: "Hall"), recording("r2", "Barn")], .mac)
            defer { #expect(throws: Never.self) { try shown.close() } }
            try await shown.openHall()
            try await eventually { shown.labels(naming: "Barn").isEmpty }

            shown.openSheets.claim()
            try shown.press(keyCode: 53, 0x1B, in: holder)
            #expect(shown.map.openPlace != nil)
            shown.openSheets.release()

            for modifiers: NSEvent.ModifierFlags in [.shift, .control, .option, .command] {
                try shown.press(keyCode: 53, 0x1B, modifiers, in: holder)
                #expect(shown.map.openPlace != nil, "\(modifiers)")
            }
            // Held down since it closed something else, such as a sheet.
            try shown.press(keyCode: 53, 0x1B, isRepeat: true, in: holder)
            #expect(shown.map.openPlace != nil)

            try shown.press(keyCode: 53, 0x1B, in: holder)
            try await eventually { shown.map.openPlace == nil && !shown.labels(naming: "Barn").isEmpty }
        }

        @Test func closingAPlaceBringsTheListBackWhereItWas() async throws {
            let shown = try await show(
                (1...60).map { recording("r\($0)", $0 == 40 ? "Porch" : "Tune \($0)", place: $0 == 40 ? "Hall" : nil) },
                .mac)
            defer { #expect(throws: Never.self) { try shown.close() } }
            shown.map.view = .map
            try await eventually { !shown.map.places.isEmpty && (shown.rows?.numberOfRows ?? 0) > 60 }
            let rows = try #require(shown.rows)
            rows.scroll(CGPoint(x: 0, y: rows.rect(ofRow: 30).minY + 7))
            let position = rows.visibleRect.minY
            try #require(position > 500)

            shown.map.open(shown.map.places.first?.key)
            try await eventually { rows.numberOfRows < 60 && rows.visibleRect.minY < 10 }
            shown.map.open(nil)

            try await eventually { rows.numberOfRows > 60 && abs(rows.visibleRect.minY - position) < 1 }
        }

        /// Each change leaves out the place's one recording, which closes it.
        @Test(arguments: [true, false])
        func aListChangedWhileAPlaceIsOpenComesBackAtItsTop(bySearch: Bool) async throws {
            let shown = try await show(
                (1...60).map { recording("r\($0)", $0 == 40 ? "Porch" : "Tune \($0)", place: $0 == 40 ? "Hall" : nil) },
                .mac)
            defer { #expect(throws: Never.self) { try shown.close() } }
            shown.map.view = .map
            try await eventually { !shown.map.places.isEmpty && (shown.rows?.numberOfRows ?? 0) > 60 }
            let rows = try #require(shown.rows)
            rows.scroll(CGPoint(x: 0, y: rows.rect(ofRow: 30).minY + 7))
            shown.map.open(shown.map.places.first?.key)
            try await eventually { rows.numberOfRows < 60 && rows.visibleRect.minY < 10 }

            if bySearch {
                shown.model.query = "Tune"
            } else {
                await shown.model.setFilter(.location, to: .notSet)
            }
            try await eventually { shown.map.openPlace == nil && rows.numberOfRows > 50 }
            // The list goes back a turn after its rows do.
            for _ in 0..<10 { await Task.yield() }

            #expect(rows.visibleRect.minY < 10)
        }

        /// A person who cannot see the map must not lose the place open on it.
        @Test func escapeLeavesAPlaceThatAPageCovers() async throws {
            let shown = try await show([recording("r1", "Porch", place: "Hall")], .mac)
            defer { #expect(throws: Never.self) { try shown.close() } }
            try await shown.openHall()
            shown.path = PagePath(tune: "t1")
            try await eventually { shown.element(TuneScreen.gone) != nil }

            try shown.press(keyCode: 53, 0x1B)
            #expect(shown.map.openPlace != nil)
            #expect(shown.path.tune == "t1")
        }

        @Test func escapeInARecordingsTitleOverAnOpenPlaceOnlyEndsTheRename() async throws {
            let shown = try await show([recording("r1", "Porch", place: "Hall")], .mac)
            defer { #expect(throws: Never.self) { try shown.close() } }
            try await shown.openHall()
            shown.path.recording = "r1"
            let rename = "\(RenamableTitle.rename) Porch"
            try await eventually { shown.element(rename) != nil }
            try pressAccessibilityElement(shown.element(rename))
            try await eventually { shown.element(rename) == nil && shown.field(holding: "Porch") != nil }
            shown.focus(shown.field(holding: "Porch"))

            try shown.press(keyCode: 53, 0x1B, in: .field(holding: "Porch"))

            try await eventually { shown.element(rename) != nil }
            #expect(shown.path.recording == "r1")
            #expect(shown.map.openPlace != nil)
        }

        /// With no place to close, on the shell's two screens that hold a search.
        @Test(arguments: [SidebarItem.recordings, .catalog])
        func escapeEmptiesTheSearchOfAShellScreen(screen: SidebarItem) async throws {
            let shown = try await show([recording("r1", "Porch", place: "Hall")], .mac)
            defer { #expect(throws: Never.self) { try shown.close() } }
            shown.place.sidebar = screen
            shown.model.query = "Porch"
            shown.catalog.query = "Porch"
            let prompt = screen == .catalog ? CatalogScreen.searchPrompt : RecordingsListText.search
            try await eventually { shown.field(holding: "Porch")?.placeholderString == prompt }
            shown.focus(shown.field(holding: "Porch"))

            try shown.press(keyCode: 53, 0x1B, in: .field(holding: "Porch"))
            try await eventually { (screen == .catalog ? shown.catalog.query : shown.model.query).isEmpty }
        }

        @Test func escapeEmptiesTheSearchBeforeItClosesAPlace() async throws {
            let shown = try await show([recording("r1", "Porch", place: "Hall")], .mac)
            defer { #expect(throws: Never.self) { try shown.close() } }
            try await shown.openHall()
            shown.model.query = "Porch"
            try await eventually { shown.field(holding: "Porch") != nil }
            shown.focus(shown.field(holding: "Porch"))

            try shown.press(keyCode: 53, 0x1B, in: .field(holding: "Porch"))
            try await eventually { shown.model.query.isEmpty && shown.editedText == "" }
            #expect(shown.map.openPlace != nil)

            // The same press, held down.
            for _ in 0..<2 { try shown.press(keyCode: 53, 0x1B, isRepeat: true, in: .field(holding: "")) }
            #expect(shown.map.openPlace != nil)
            // In a text field, Option-Escape completes a word.
            for modifiers: NSEvent.ModifierFlags in [.shift, .control, .command] {
                try shown.press(keyCode: 53, 0x1B, modifiers, in: .field(holding: ""))
                #expect(shown.map.openPlace != nil, "\(modifiers)")
            }

            try shown.press(keyCode: 53, 0x1B, in: .field(holding: ""))
            try await eventually { shown.map.openPlace == nil }
        }

        @Test func escapeInThePositionNoteOverAnOpenPlaceOnlyClosesTheNote() async throws {
            let shown = try await show([recording("r1", "Porch", place: "Hall")], .mac)
            defer { #expect(throws: Never.self) { try shown.close() } }
            try await shown.openHall()
            try pressAccessibilityElement(shown.element(PositionText.button))
            try await eventually { shown.popover != nil }

            try shown.press(keyCode: 53, 0x1B, in: .popover)

            try await eventually { shown.popover == nil }
            #expect(shown.map.openPlace != nil)
        }

        @Test func anArrowKeyOpensAPlacesRecordingOverTheMap() async throws {
            let shown = try await show(
                [recording("r1", "Porch", place: "Hall"), recording("r2", "Barn")], .mac)
            defer { #expect(throws: Never.self) { try shown.close() } }
            shown.map.view = .map
            try await eventually { !shown.map.places.isEmpty }
            shown.map.open(shown.map.places.first?.key)
            try await eventually { !shown.labels(naming: "Hall").isEmpty && shown.labels(naming: "Barn").isEmpty }

            try shown.press(keyCode: 125, UInt32(NSDownArrowFunctionKey))

            try await eventually { shown.path.recording == "r1" }
            #expect(shown.map.openPlace != nil)
        }

        @Test func aWindowThatChangesWidthKeepsTheOpenPlaceAndReportsNoNewOpening() async throws {
            let shown = try await show(
                [recording("r1", "Porch", place: "Hall"), recording("r2", "Barn")], .besideList)
            defer { #expect(throws: Never.self) { try shown.close() } }
            shown.map.view = .map
            try await eventually { !shown.map.places.isEmpty }
            shown.map.open(shown.map.places.first?.key)
            try await eventually { !shown.sink.captures.isEmpty }
            let place = try #require(shown.map.openPlace)

            for layout in [Layout.inPlaceOfList, .besideList] {
                shown.show(layout)
                try await eventually {
                    !shown.labels(naming: "Porch").isEmpty && shown.labels(naming: "Barn").isEmpty
                        && shown.element(SheetCloseButton.close) != nil
                }
                #expect(shown.map.openPlace == place)
            }
            #expect(shown.sink.captures.map(\.name) == ["recordings_place_opened"])
        }

        @Test func aMapBesideTheListSaysWhatItCannotShow() async throws {
            let shown = try await show([recording("r1", "Porch"), recording("r2", "Barn")], .besideList)
            defer { #expect(throws: Never.self) { try shown.close() } }
            shown.map.view = .map
            try await eventually { shown.element(RecordingsMapText.noLocations) != nil }

            let placed = recording("r3", "Creek", place: "Hall")
            try await shown.store.write { writer in try writer.put(placed, at: noon) }
            let button = RecordingsMapText.withoutLocation(2)
            try await eventually { shown.element(button) != nil }
            #expect(shown.element(RecordingsMapText.noLocations) == nil)

            shown.model.query = "no such recording"
            try await eventually { shown.element(RecordingsListText.nothingMatches) != nil }
            #expect(shown.element(PositionText.button) != nil)

            shown.model.query = ""
            try await eventually { shown.element(button) != nil }
            try pressAccessibilityElement(shown.element(button))
            try await eventually { shown.map.view == .list && shown.model.filters.location == .notSet }
        }

        @Test func reportsTheMapAndEachPlaceAPersonOpens() async throws {
            let shown = try await show([recording("r1", "Porch", place: "Hall"), recording("r2", "Barn")])
            defer { #expect(throws: Never.self) { try shown.close() } }
            try await eventually { shown.sink.calls == [.screen(.recordings)] }
            shown.map.view = .map
            try await eventually { !shown.map.places.isEmpty && shown.sink.calls.last == .screen(.recordingsMap) }

            shown.map.open(shown.map.places.first?.key)
            try await eventually { !shown.sink.captures.isEmpty }
            // A new name changes the place's key, and the panel follows it.
            let renamed = recording("r1", "Porch", place: "Town Hall")
            try await shown.store.write { writer in try writer.put(renamed, at: noon) }
            try await eventually { shown.map.openPlace?.name == "Town Hall" }
            shown.map.view = .list
            try await eventually { shown.sink.calls.last == .screen(.recordings) }

            #expect(shown.sink.captures.map(\.name) == ["recordings_place_opened"])
            #expect(
                shown.sink.calls.filter { if case .screen = $0 { true } else { false } }
                    == [.screen(.recordings), .screen(.recordingsMap), .screen(.recordings)])
        }
    }
#endif
