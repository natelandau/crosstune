import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneBilling
import CrosstuneCommands
import CrosstuneDiagnostics
import CrosstuneRecording
import CrosstuneStore
import CrosstuneSync
import CrosstuneWidgetIntents
import SwiftUI

/// The frame every screen lives in: a tab bar on iPhone and in compact width on iPad, the iPad
/// shell in regular width, and a split view on the Mac. It hands its screens the store, the
/// commands, and the player, presents the record sheet, and publishes the menu commands it can
/// perform.
///
/// Reads the `AccountSession` and `SyncEngine` from the environment when they are there.
public struct AppShell: View {
    private let store: CrosstuneStore
    private let player: PlayerModel
    private let stage: EmbedStage
    private let recorders: RecorderHost
    private let tuner: TunerModel

    @Environment(SyncEngine.self) private var engine: SyncEngine?
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(\.analytics) private var analytics
    @Environment(\.diagnostics) private var diagnostics
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(PlaybackQueue.self) private var playbackQueue: PlaybackQueue?
    @Environment(\.plan) private var plan
    @Environment(\.purchases) private var purchases
    @Environment(\.locationAccess) private var locationAccess
    @State private var catalog: CatalogModel?
    @State private var recordings: RecordingsModel?
    @State private var places: RecordingPlaces?
    @State private var addedTune: AddedTuneUndo?
    @State private var counts: LiveQuery<CatalogCounts?>?
    @State private var recordSheetItem: RecordSheetItem?
    @State private var openSheets = ShellCover()
    /// Above the layout, so the shell's own sheets disable the iPhone record slot too.
    @State private var recordCover = ShellCover()
    @State private var selecting = ShellCover()
    @State private var undoBanners = ShellCover()
    /// Bumped to bring the Recordings screen forward.
    @State private var recordingsShown = 0
    @State private var place = ShellPlace()
    @State private var playerWindow = UUID()
    @State private var recentRecording = RecentRecording()
    /// Made again for each plan, which is made again for each store.
    @State private var premium: PremiumPresenter?
    /// Made again for each plan, as `premium` is, and only in a build that offers purchases.
    @State private var purchase: PurchaseModel?
    /// Why the recording or list a widget tap asked for could not be read.
    @State private var widgetFailure: String?
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
        /// Compact on an iPhone held sideways and nowhere else.
        @Environment(\.verticalSizeClass) private var heightClass
        @SceneStorage("shell.tab") private var savedTab: Destination = .catalog
        @State private var windowSize = CGSize.zero
    #endif

    /// - Parameters:
    ///   - stage: The web view every window shares for a loaded link, so the link plays once and
    ///     moves between layouts rather than reloading.
    ///   - recorders: The recorder every window shares.
    ///   - tuner: The tuner every window shares, so only one ever holds the microphone.
    public init(
        store: CrosstuneStore, player: PlayerModel, stage: EmbedStage, recorders: RecorderHost, tuner: TunerModel
    ) {
        self.store = store
        self.player = player
        self.stage = stage
        self.recorders = recorders
        self.tuner = tuner
    }

    #if DEBUG
        /// Opens on `place`, so a marketing capture starts on the tune or list it shows.
        init(
            store: CrosstuneStore, player: PlayerModel, stage: EmbedStage, recorders: RecorderHost,
            tuner: TunerModel, place: ShellPlace
        ) {
            self.init(store: store, player: player, stage: stage, recorders: recorders, tuner: tuner)
            _place = State(initialValue: place)
        }
    #endif

    public var body: some View {
        layout
            #if os(iOS)
                .onChange(of: heightClass, initial: true) { place.isSideways = heightClass == .compact }
                .onChange(of: sizeClass) { _, next in
                    // Which pages the wider shell can keep depends on it.
                    place.isSideways = heightClass == .compact
                    if next == .compact { place.narrowed() } else if next == .regular { place.widened() }
                }
                .modifier(SettingsSheetPresentation(place: place))
                .modifier(ShellPresentedSheets(place: place, host: .window))
                .environment(\.openShellSheet, ShellSheetOpener(place: place))
            #endif
            .modifier(NewTuneCommand(open: openNewTune))
            .modifier(ListSheets())
            .modifier(LinkSheets())
            .modifier(LinkRecordingSheets())
            .modifier(
                RecordSheets(
                    item: $recordSheetItem, host: recorders, store: store,
                    record: { startRecording(tuneID: $0, source: .tune) },
                    showRecordings: { recordingsShown += 1 })
            )
            // The sheet claims the shell only once it shows; this holds the menus from the request.
            .coversShellMenus(premium?.presented != nil)
            .modifier(PlanSheets(presenter: premium, purchase: purchase, place: place))
            .modifier(ShareHostWiring(premium: premium, recordings: recordings, places: places))
            #if DEBUG
                .opensForSample(.record) { startRecording(tuneID: nil, source: .command) }
                .opensForSample(.plan, when: premium != nil) { premium?.present(.plan, for: .viewPlan) }
                .opensForSample(.planMember, when: premium != nil) { premium?.present(.plan, for: .viewPlan) }
                .opensSampleSettingsPage(place)
            #endif
            .coversShell(widgetFailure != nil)
            .alert(CatalogModel.actionFailed, item: $widgetFailure) { _ in
            } message: { failure in
                Text(failure)
            }
            .modifier(LyricsScreens())
            .modifier(ScanScreens())
            .modifier(RecordingTransfers(store: store, player: player))
            .modifier(PlayerLinkWatch(store: store, player: player))
            .modifier(PlayerRecordingWatch(store: store, player: player))
            .updatePrompt(session)
            .requestsReview(
                isClear: Self.reviewMayShow(
                    shellCovered: openSheets.isCovered || selecting.isCovered,
                    premiumRequested: premium?.presented != nil, phase: scenePhase)
                    && !recorders.isCapturing && session?.updateRequired != true
            )
            .environment(\.store, store)
            .environment(\.commands, Commands(store: store))
            .environment(player)
            .environment(recorders)
            .environment(recentRecordingForPlatform)
            .environment(catalog)
            .environment(recordings)
            .environment(addedTune)
            .environment(places)
            .environment(tuner)
            .environment(\.tunerSelected, tunerSelected)
            .environment(\.catalogCounts, counts)
            .environment(\.openSheets, openSheets)
            .environment(\.recordCover, recordCover)
            .environment(\.selecting, selecting)
            .environment(\.undoBanners, undoBanners)
            .environment(\.premium, premium)
            .environment(\.purchase, purchase)
            .environment(\.playerWindow, playerWindow)
            .environment(\.openCatalogRoot, MenuAction(id: ShellActionID.openCatalogRoot) { showCatalogRoot() })
            .environment(\.openTune, IDOpener(id: ObjectIdentifier(place)) { openTune($0) })
            .environment(\.openListFromAnywhere, IDOpener(id: ObjectIdentifier(place)) { openList(id: $0) })
            .environment(\.openRecordingPage, recordingPageOpener)
            .focusedSceneValue(
                \.recordAction,
                canRecord ? MenuAction(id: recordID(.command)) { startRecording(tuneID: nil, source: .command) } : nil
            )
            .focusedSceneValue(
                \.syncNowAction,
                engine.map { engine in
                    MenuAction(id: ShellActionID.syncNow(ObjectIdentifier(engine))) { Task { await engine.sync() } }
                }
            )
            .modifier(
                ShellControls(
                    player: player, playback: playbackQueue, window: playerWindow,
                    openRecordingPage: recordingPageOpener,
                    isActive: MenuCommandAvailability.controls(sheetsOpen: openSheets.isCovered), show: show(_:))
            )
            // Made here rather than by their screens, which a Mac or iPad sidebar tears down, so
            // each search lasts the app session and leaves with the signed-in shell.
            .task(id: ObjectIdentifier(store)) {
                catalog = CatalogModel(
                    store: store,
                    sort: UserDefaults.standard.string(forKey: CatalogSortChoice.storageKey)
                        .flatMap(CatalogSortChoice.init(rawValue:)) ?? .default,
                    analytics: analytics)
                let places = RecordingPlaces(store: store, analytics: analytics, diagnostics: diagnostics)
                places.premium = premium
                self.places = places
                recordings = RecordingsModel(store: store, analytics: analytics, places: places)
                addedTune = AddedTuneUndo(store: store, analytics: analytics)
                addedTune?.undoManager = undoManager
                addedTune?.voiceOverRunning = voiceOver
                counts = LiveQuery(store, initial: nil) { try CatalogCounts.fetch($0) }
            }
            .onChange(of: plan.map(ObjectIdentifier.init), initial: true) {
                (premium, purchase) = PremiumPresenter.forPlan(
                    plan, purchases: purchases, engine: engine, session: session, analytics: analytics,
                    diagnostics: diagnostics)
                places?.premium = premium
            }
            .modifier(OutdatedPlacesBannerWatch(places: places))
            .onChange(of: scenePhase) {
                if scenePhase == .background { catalog?.leftForeground() }
            }
            .modifier(
                WidgetRequestWatch(
                    planLoaded: plan?.isLoaded, sceneActive: scenePhase == .active, run: runWidgetRequest)
            )
            .onChange(of: undoManager.map(ObjectIdentifier.init)) { addedTune?.undoManager = undoManager }
            .onChange(of: voiceOver) { addedTune?.voiceOverRunning = voiceOver }
            #if os(macOS)
                .onAppQuit {
                    catalog?.leftForeground()
                    player.appQuitting()
                    analytics.flush()
                }
            #endif
            .onAppear {
                player.isCapturing = { [recorders] in
                    recorders.isCapturing || Recorder.hasActiveCapture
                }
                stage.onOpened = { [player] in player.embedOpened($0) }
            }
            #if os(iOS)
                // The shell's own layout rather than the size class, which turns a frame before it.
                .environment(\.windowIsRegular, !place.showsCompactShell(windowIsCompact: sizeClass == .compact))
                .environment(\.phoneIsSideways, heightClass == .compact)
                .environment(\.windowSize, windowSize)
                .onGeometryChange(for: CGSize.self) { geometry in
                    // With the safe area, so the keyboard does not change it.
                    let insets = geometry.safeAreaInsets
                    return CGSize(
                        width: geometry.size.width + insets.leading + insets.trailing,
                        height: geometry.size.height + insets.top + insets.bottom)
                } action: {
                    windowSize = $0
                }
                .onAppear { place.restore(tab: savedTab, compact: sizeClass == .compact) }
                .onChange(of: place.tabToSave(saved: savedTab)) { _, next in savedTab = next }
            #endif
    }

    /// The highlight is the iPhone and iPad list's; the Mac's rows stay as they are.
    private var recentRecordingForPlatform: RecentRecording? {
        #if os(iOS)
            recentRecording
        #else
            nil
        #endif
    }

    private var tunerSelected: Bool {
        #if os(iOS)
            place.tab == .tuner
        #else
            place.sidebar == .tuner
        #endif
    }

    /// Whether a review request may show over this window: not while a sheet, dialog, or selection
    /// covers the shell, while the Plan sheet is asked for, or while the window is not active. The
    /// Plan sheet's request is read from the presenter because a cover's claim lands only in the
    /// update after it.
    static func reviewMayShow(shellCovered: Bool, premiumRequested: Bool, phase: ScenePhase) -> Bool {
        !shellCovered && !premiumRequested && phase == .active
    }

    private var canRecord: Bool {
        MenuCommandAvailability.record(
            sheetsOpen: openSheets.isCovered, selecting: selecting.isCovered,
            recordingPending: !RecordSheetItem.mayReplace(recordSheetItem), capturing: recorders.isCapturing)
    }

    private func show(_ destination: Destination) {
        #if os(iOS)
            place.tab = destination
        #else
            place.sidebar = destination == .recordings ? .recordings : .catalog
        #endif
    }

    private func openTune(_ tuneID: String) {
        player.isExpanded = false
        place.openTune(tuneID)
    }

    private var recordingPageOpener: RecordingPageOpener {
        .shell(place, player: player)
    }

    private func openNewTune() {
        catalog?.newTune()
        player.isExpanded = false
        place.openNewTune(source: .command)
    }

    private func showCatalogRoot() {
        #if os(iOS)
            place.showTabRoot(.catalog)
        #else
            place.showSidebarRoot(.catalog)
        #endif
    }

    private func recordID(_ source: ActionSource) -> ShellActionID {
        .record(
            store: ObjectIdentifier(store), recorders: ObjectIdentifier(recorders), player: ObjectIdentifier(player),
            playback: playbackQueue.map(ObjectIdentifier.init), window: playerWindow, source: source)
    }

    private func record() {
        startRecording(tuneID: nil, source: .anyScreen)
    }

    /// Opens the record sheet, unless another window's sheet has the microphone or the plan
    /// has no room for a recording, which shows the Plan sheet instead. The sheet takes the
    /// recorder only once it shows, so a presentation refused while another sheet is up holds
    /// nothing.
    private func startRecording(tuneID: String?, source: ActionSource) {
        guard RecordSheetItem.mayReplace(recordSheetItem), recorders.isFree(for: store) else { return }
        guard premium?.gateAddition(for: .record) != true else { return }
        // Playback would be recorded along with the instrument.
        PlayerBar.closePlayer(player, playbackQueue)
        let model = RecordSheetModel(
            recorder: recorders.recorder(for: store), tuneID: tuneID, recentRecording: recentRecordingForPlatform,
            source: source,
            analytics: analytics, locationAccess: locationAccess, places: places)
        recordSheetItem = RecordSheetItem(model: model)
        #if os(iOS)
            Task { await model.loadTuneTitle(from: store) }
        #endif
    }

    @ViewBuilder private var layout: some View {
        #if os(iOS)
            // Both shells read the same tab fields, so a size change keeps the tab, list, and tune.
            if place.showsCompactShell(windowIsCompact: sizeClass == .compact) {
                PhoneShell(
                    player: player, stage: stage, place: place, recordingsShown: recordingsShown, onRecord: record)
            } else {
                PadShell(
                    player: player, stage: stage, place: place, recordingsShown: recordingsShown, onRecord: record)
            }
        #else
            SplitShell(
                store: store, player: player, stage: stage, place: place,
                recordingsShown: recordingsShown, onRecord: MenuAction(id: recordID(.anyScreen), record),
                onRecordFromRecordings: MenuAction(id: recordID(.recordings)) {
                    startRecording(tuneID: nil, source: .recordings)
                })
        #endif
    }
}

extension AppShell: WidgetShellActions {
    nonisolated public static let widgetRecordingFailed = "The recording could not be opened."
    nonisolated public static let widgetListFailed = "The list could not be opened."

    private func runWidgetRequest() {
        guard let plan,
            let request = WidgetRequestRouter.takeRequest(
                from: .shared, planLoaded: plan.isLoaded, sceneActive: scenePhase == .active)
        else { return }
        // A grant may have ended while the app was in the background.
        plan.judgeAgain()
        WidgetRequestRouter.route(request, playing: plan.playing.keeping(loadedIn: player), to: self)
    }

    func startRecording(source: ActionSource) {
        player.isExpanded = false
        startRecording(tuneID: nil, source: source)
    }

    /// Shows the Recordings screen instead when the recording is gone, since its page would leave
    /// at once.
    func openRecordingPage(id: String, source: ActionSource) {
        player.isExpanded = false
        Task {
            do {
                if try await store.read({ db in try PlayerItem.fetchRecording(db, id: id) }) != nil {
                    recordingPageOpener(id, source: source)
                } else {
                    showRoot(.recordings)
                }
            } catch {
                WidgetRequestRouter.logger.error(
                    "Recording \(id, privacy: .public) could not be read: \(error, privacy: .public)")
                widgetFailure = Self.widgetRecordingFailed
            }
        }
    }

    func playRecording(id: String, source: ActionSource) {
        Task {
            do {
                guard let item = try await store.read({ db in try PlayerItem.fetchRecording(db, id: id) }) else {
                    return
                }
                player.play(item, source: source)
            } catch {
                WidgetRequestRouter.logger.error(
                    "Recording \(id, privacy: .public) could not be read: \(error, privacy: .public)")
                widgetFailure = Self.widgetRecordingFailed
            }
        }
    }

    /// Opens the list instead when nothing in it can play now, so the list shows why.
    func playList(id: String, shuffled: Bool, fromTune tuneID: String?) {
        guard let playbackQueue, !recorders.isCapturing else {
            openList(id: id)
            return
        }
        Task {
            do {
                let outcome = try await playbackQueue.startList(
                    listID: id, from: store, online: session?.hasNetwork ?? true, playing: plan.playing,
                    shuffled: shuffled, at: tuneID)
                switch outcome {
                case .started: break
                case .listGone: showRoot(.lists)
                case .nothingPlays: openList(id: id)
                }
            } catch {
                WidgetRequestRouter.logger.error(
                    "List \(id, privacy: .public) could not be read: \(error, privacy: .public)")
                widgetFailure = Self.widgetListFailed
            }
        }
    }

    func openList(id: String) {
        player.isExpanded = false
        #if os(iOS)
            place.openList(id)
        #else
            place.sidebar = .list(id: id)
        #endif
    }

    func showTuner() {
        player.isExpanded = false
        showRoot(.tuner)
    }

    private func showRoot(_ destination: Destination) {
        #if os(iOS)
            place.showTabRoot(destination)
        #else
            place.showSidebarRoot(destination)
        #endif
    }

    func showPlan(forRecording id: String) {
        player.isExpanded = false
        premium?.present(.recordings, for: .openRecording, subject: PremiumSubject(recordingID: id))
    }
}

#if DEBUG
    #Preview("Shell") {
        SampleShell()
    }

    #Preview("Shell, playing") {
        SampleShell(playing: true)
    }
#endif
