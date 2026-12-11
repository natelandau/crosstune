import SwiftUI

/// A place in the iPhone tab bar. The record slot never stays selected: choosing it records.
enum TabSlot: Hashable {
    case destination(Destination)
    case record

    /// The iPhone tab bar's destinations, in order, ahead of the record slot. Settings opens
    /// from the account button instead.
    static let phoneTabs: [Destination] = [.catalog, .recordings, .lists, .tuner]

    /// The tab to show once `self` is chosen, and whether choosing it starts a recording. The
    /// record slot records and leaves `current` in place.
    func resolved(current: Destination) -> (destination: Destination, records: Bool) {
        switch self {
        case .destination(let destination): (destination, false)
        case .record: (current, true)
        }
    }

    /// Whether the record slot takes a press: not while a sheet, dialog, or selection covers
    /// the shell. Outside a shell nothing covers it.
    @MainActor static func recordIsEnabled(cover: ShellCover?) -> Bool {
        cover?.isCovered != true
    }
}

#if os(iOS)

    /// The iPhone frame: four tabs, Record in its own circle at the bar's trailing end, and the
    /// player in the bar's bottom accessory while something is loaded. Settings is a sheet from
    /// the account button at the trailing end of each tab's title row.
    struct PhoneShell: View {
        let player: PlayerModel
        let stage: EmbedStage
        @Bindable var place: ShellPlace
        /// Changes when the Recordings tab should come forward.
        let recordingsShown: Int
        let onRecord: @MainActor () -> Void

        @State private var selection: TabSlot = .destination(.catalog)
        @State private var recordPulse = RecordTabPulse()
        @Environment(\.recordCover) private var recordCover

        var body: some View {
            TabView(selection: $selection) {
                ForEach(TabSlot.phoneTabs) { destinationTab($0) }
                Tab(value: TabSlot.record, role: RecordControl.tabRole) {
                    Color.clear
                } label: {
                    RecordTabDot(pulse: recordPulse, enabled: recordIsEnabled)
                }
                .accessibilityLabel(RecordControl.label)
                .disabled(!recordIsEnabled)
            }
            // Choosing the record slot lands in state and is put back to the current tab here,
            // so the bar never shows the slot's empty page.
            .onChange(of: selection) {
                let (destination, records) = selection.resolved(current: place.tab)
                place.tab = destination
                if records {
                    selection = .destination(destination)
                    onRecord()
                }
            }
            .onChange(of: place.tab, initial: true) {
                selection = .destination(place.tab)
            }
            .onChange(of: recordingsShown) {
                place.tab = .recordings
            }
            .sheet(isPresented: settingsSheetShown) {
                SettingsSheet(place: place)
            }
            .offersRecordPulse(recordPulse, enabled: recordIsEnabled)
            .tabBarMinimizeBehavior(.never)
            .modifier(PlayerAccessory(player: player, stage: stage))
        }

        private var recordIsEnabled: Bool { TabSlot.recordIsEnabled(cover: recordCover) }

        private var settingsSheetShown: Binding<Bool> {
            Binding {
                place.settingsSheetShown
            } set: {
                place.settingsSheetChanged(shown: $0)
            }
        }

        private func destinationTab(_ destination: Destination) -> some TabContent<TabSlot> {
            Tab(destination.title, systemImage: destination.systemImage, value: TabSlot.destination(destination)) {
                TabStack(destination: destination, place: place)
            }
        }
    }

    /// A tab's navigation stack. The Lists tab's pushed list and each tab's pushed tune and
    /// recording page live in the shell's place, so they outlast a switch to the split view and
    /// back.
    private struct TabStack: View {
        let destination: Destination
        @Bindable var place: ShellPlace
        /// Made once, so the screens' environment stays the same from one shell pass to the next.
        @State private var stackPath: ShellValue<PagePath>
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        init(destination: Destination, place: ShellPlace) {
            self.destination = destination
            self.place = place
            _stackPath = State(
                initialValue: ShellValue {
                    place.tabPaths[destination] ?? PagePath()
                } set: {
                    place.tabPaths[destination] = $0
                })
        }

        var body: some View {
            Group {
                if destination == .lists {
                    NavigationStack(path: $place.listPath) { root }
                        .environment(\.openList, .listOpener(place))
                } else {
                    NavigationStack { root }
                }
            }
            // Over the stack, so it stays as a new tune's page is pushed.
            .windowBanner()
        }

        private var root: some View {
            DestinationScreen(destination: destination)
                .toolbarTitleDisplayMode(titleDisplayMode)
                .syncBadgeToolbar(leading: destination == .catalog)
                .environment(\.showAccount, MenuAction(id: ObjectIdentifier(place)) { place.showSettings() })
                .environment(\.stackPath, stackPath)
        }

        /// On one line with the toolbar buttons at the default text size and smaller, or on a line
        /// of its own at any larger size, where the buttons grow and leave the title too little
        /// room on a narrow phone.
        private var titleDisplayMode: ToolbarTitleDisplayMode {
            dynamicTypeSize > .large ? .large : .inlineLarge
        }
    }

    /// The player in the tab bar's bottom accessory, only while something is loaded.
    private struct PlayerAccessory: ViewModifier {
        let player: PlayerModel
        let stage: EmbedStage

        @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?
        @Environment(\.playerWindow) private var window
        @Namespace private var playerZoom

        func body(content: Content) -> some View {
            content
                .tabViewBottomAccessory(isEnabled: PlayerBar.isShown(player, playback, in: window)) {
                    PlayerBar(player: player)
                        .environment(\.playerZoom, playerZoom)
                }
                .modifier(PlayerPresentations(player: player, stage: stage, zoom: playerZoom))
        }
    }
#endif
