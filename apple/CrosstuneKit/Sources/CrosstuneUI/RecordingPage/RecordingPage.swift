import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneAuth
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneExport
import CrosstuneStore
import CrosstuneSync
import Observation
import SwiftUI

/// Where a recording page sits, and how it goes away.
struct RecordingPageParent {
    /// Whether the page shows its own Close, where no Back leads away from it, as in a detail
    /// column.
    let showsClose: Bool
    /// Takes the page away, back to what it was opened over: the Close, and a recording that is
    /// deleted while the page is open.
    let leave: @MainActor () -> Void
}

/// A recording's own page, which belongs to the recording it was opened for, not to the player:
/// opening it leaves playback as it is unless a queue already plays the recording, in which case the
/// queue ends and playback stops. Play on it loads the recording. Playback its Play starts belongs to
/// the page, which stops it as it leaves; see ``PlayerModel/pagePlays(in:)``.
/// A compact page shows Listen and Details as tabs under its header, and opens on Listen every
/// time; a wide one scrolls as one, the player under the header and Details below it. On iPhone
/// and a compact iPad it is pushed on the tab's stack; on a regular iPad and on the Mac it fills
/// the detail column.
struct RecordingPage: View {
    let recordingID: String
    let parent: RecordingPageParent

    var body: some View {
        // A page for another recording is another page, with its own state.
        RecordingPageContent(recordingID: recordingID, parent: parent)
            .id(recordingID)
    }
}

private struct RecordingPageContent: View {
    let recordingID: String
    let parent: RecordingPageParent

    @Environment(\.store) private var store
    @Environment(\.analytics) private var analytics
    @Environment(SyncEngine.self) private var engine: SyncEngine?
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(PlayerModel.self) private var player: PlayerModel?
    @Environment(\.openRecordingPage) private var openRecordingPage
    /// Made once the store is at hand, so a pass that rebuilds this view makes no model.
    @State private var model: RecordingPageModel?

    var body: some View {
        Group {
            if let model, let rows = model.rows, let player {
                RecordingPageBody(model: model, rows: rows, player: player)
            } else {
                // Loading is silence.
                Color.clear
            }
        }
        .screenView(.recording)
        .onAppear(perform: takeCarriedPage)
        .task(id: store.map(ObjectIdentifier.init)) {
            guard let store else { return }
            let model = model ?? RecordingPageModel(recordingID: recordingID, parent: parent, analytics: analytics)
            self.model = model
            model.follow(store, syncSinceOpen: SyncSinceOpen(engine: engine, session: session))
        }
    }

    /// Takes over the page a change of width carried from the shell before, with its practice,
    /// tab, and open editor. A page opened any other way starts afresh.
    private func takeCarriedPage() {
        guard model == nil, let carried = openRecordingPage?.takeCarriedPage(of: recordingID) else { return }
        carried.parent = parent
        model = carried
    }
}

/// The page once its recording's rows have been read.
struct RecordingPageBody: View {
    @Bindable var model: RecordingPageModel
    let rows: ScreenRows
    let player: PlayerModel

    @Environment(\.store) private var store
    @Environment(\.commands) private var commands
    @Environment(\.plan) private var plan
    @Environment(\.inPadSplit) private var inPadSplit
    @Environment(\.openTune) private var openTune
    @Environment(\.openRecordingPage) private var openRecordingPage
    @Environment(\.playerWindow) private var window
    @Environment(SyncEngine.self) private var engine: SyncEngine?
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(RecordingTransferActions.self) private var transfers: RecordingTransferActions?
    @State private var width: CGFloat?
    /// The pane's height, which sizes the wide page's waveform under the header.
    @State private var pageHeight: CGFloat?
    @State private var headerHeight: CGFloat = 0
    /// False once the header's title scrolls out of view, when the bar shows it instead.
    @State private var titleShows = true
    /// This copy of the page's views, which a shell built for a new width replaces with another
    /// that takes over the same page.
    @State private var views = UUID()
    /// The share or export the menu or the plan's overlay started, while its sheet shows.
    @State private var exporting: ExportSheetItem?
    /// What exporting the recording needs, read again only when its inputs change, since it
    /// looks for the file on disk.
    @State private var exportReadiness: ExportReadiness?

    private struct PeaksKey: Equatable {
        let fileName: String?
        let fileRev: String?
        let rowRev: String?
    }

    private var playing: PlayingRecordings { plan.playing.keeping(loadedIn: player) }

    private var heldBack: Bool { playing.holdsBack(rows.recording.id) }

    /// The plan's own set, which decides the page's edits. The loaded recording is no exception: the
    /// server drops a trim of one without a place.
    private var planPlaying: PlayingRecordings { plan.playing }

    private var allowsWide: Bool {
        #if os(macOS)
            true
        #else
            inPadSplit
        #endif
    }

    private func layout(width: CGFloat, tab: RecordingPageTab? = nil) -> RecordingPageLayout {
        RecordingPageArrangement.layout(
            width: width, allowsWide: allowsWide, tab: tab ?? model.tab, recordingPlays: !heldBack)
    }

    /// Takes a request for this page still to report: shows the tab it asks for, and reports the open in the layout that shows.
    private func takeOpen(width: CGFloat) {
        guard let open = openRecordingPage?.takeUnreported(of: model.recordingID) else { return }
        if let requested = open.tab { model.tab = requested }
        model.reportOpen(open, layout: layout(width: width, tab: open.tab))
    }

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                width = $0
            }
            .overlay {
                if let width {
                    let shown = layout(width: width)
                    arranged(shown)
                        .onChange(of: openRecordingPage?.unreported, initial: true) { takeOpen(width: width) }
                }
            }
            .navigationTitle(model.title)
            #if os(iOS)
                // The header in the page shows the title, and the bar shows it once the header scrolls away.
                .barTitle(model.title, shown: !titleShows)
                .toolbar {
                    if model.parent.showsClose {
                        ToolbarItem(placement: .cancellationAction) {
                            SheetCloseButton { model.parent.leave() }
                            .help(SheetCloseButton.close)
                            // Escape belongs to practice's chain, which closes the name field and
                            // deselects before it closes the page.
                            .keyboardShortcut(nil)
                        }
                    }
                    ToolbarItem(placement: .primaryAction) { menu }
                }
            #else
                // The heading in the content shows the title, so the toolbar does not show it twice.
                .toolbar(removing: .title)
                .paneBar {
                    if model.parent.showsClose {
                        Button(SheetCloseButton.close) { model.parent.leave() }
                        .buttonStyle(.macSecondary)
                        .help(SheetCloseButton.close)
                    }
                    menu
                }
            #endif
            .navigationDestination(item: $model.route) { route in
                Group {
                    switch route {
                    case .trim:
                        if let trim = model.trim {
                            TrimScreen(model: trim, player: player, peaks: shownPeaks, onDone: model.leaveEditor)
                        }
                    case .split:
                        if let split = model.split {
                            SplitScreen(model: split, player: player, peaks: shownPeaks, onDone: model.leaveEditor)
                        }
                    }
                }
                .onAppear { show(.editor) }
                .onDisappear { hide(.editor) }
                #if os(iOS)
                    // Trim and Split take the whole screen, which says the recording itself is
                    // being edited. The player's bars give way through the player model.
                    .toolbarVisibility(.hidden, for: .tabBar)
                #endif
            }
            .onAppear {
                makePractice()
                show(.page)
            }
            .onChange(of: heldBack) { _, _ in
                makePractice()
            }
            .onChange(of: planPlaying.holdsBack(rows.recording.id)) { _, _ in
                model.leaveEditor(unlessAllowedBy: planPlaying)
            }
            .onChange(of: planPlaying.canSplit) { _, _ in model.leaveEditor(unlessAllowedBy: planPlaying) }
            // The shell's commands can arrive after the page first shows.
            .onChange(of: commands == nil) { _, _ in makePractice() }
            .onChange(of: practice?.isCurrent == true) { _, _ in practice?.currentChanged() }
            // Play on the page, or practice taking over what a list plays, starts the visit.
            .onChange(of: practice?.isPracticing == true) { _, isPracticing in
                if isPracticing { model.openVisit(practice) }
            }
            .onChange(of: model.route == nil) { _, isEmpty in
                // However the trim or split screen went, back swipe included, it holds nothing after.
                guard isEmpty else { return }
                model.closeEditors()
            }
            // Making the practice follows the rows first read, so only a change follows here.
            .onChange(of: rows) { _, rows in follow(rows) }
            // True once a trim from elsewhere has landed, and a save under way has finished.
            .onChange(of: model.trim?.mustGiveWay == true || model.split?.mustGiveWay == true) { _, mustGiveWay in
                guard mustGiveWay else { return }
                model.editorGaveWay()
            }
            .task(
                id: PeaksKey(
                    fileName: rows.file?.peaksFileName, fileRev: rows.file?.peaksRev, rowRev: rows.recording.peaksRev)
            ) {
                guard let store else { return }
                await model.loadPeaks(rows, store: store, engine: engine)
            }
            .onDisappear {
                practice?.flushOwnSettings()
                player.flushSettings()
                hide(.page)
            }
            #if DEBUG
                .modifier(opensEditorsForSample)
            #endif
    }

    @ViewBuilder private func arranged(_ layout: RecordingPageLayout) -> some View {
        if RecordingPageArrangement.showsTabs(layout) {
            VStack(spacing: 0) {
                header(tabbed: true)
                coveredWhenHeldBack(tabbed(layout), showsPlanOverlay: true)
            }
            // The tabbed header never scrolls away, so a title the wide page scrolled off no
            // longer hands the bar its title.
            .onAppear { titleShows = true }
        } else {
            wide
        }
    }

    /// Nothing until the fields model exists, so a rename always has somewhere to save.
    @ViewBuilder private func header(tabbed: Bool) -> some View {
        if let fields = model.fields {
            RecordingPageHeader(
                rows: rows, title: model.title, subtitle: model.subtitle, onOpenTune: goToTune, isRenamable: !heldBack,
                // The tabbed header sits above the tabs without scrolling, so a long name must not fill the screen.
                titleLineLimit: tabbed ? 3 : nil,
                onTitleShows: { if !tabbed { titleShows = $0 } }, renameFailure: fields.failure(at: .title),
                onRename: { await fields.rename($0) })
        }
    }

    /// Dims `content` and takes it out of reach while the plan holds the recording back, with the
    /// plan's overlay over it where `showsPlanOverlay`.
    private func coveredWhenHeldBack(_ content: some View, showsPlanOverlay: Bool) -> some View {
        let heldBack = heldBack
        return
            content
            .dimmedWhenDisabled(heldBack)
            .allowsHitTesting(!heldBack)
            .accessibilityHidden(heldBack)
            .overlay {
                if heldBack && showsPlanOverlay {
                    RecordingPlanOverlay(
                        subject: PremiumSubject(recordingID: rows.recording.id), onAction: runPlanAction)
                }
            }
    }

    private func tabbed(_ layout: RecordingPageLayout) -> some View {
        VStack(spacing: 0) {
            RecordingPageTabPicker(tab: $model.tab, recordingPlays: !heldBack)
            if layout == .listen {
                practiceArea
            } else {
                RecordingDetailsTab(
                    practice: practice, player: player, notice: model.pageNotice, rows: rows,
                    detailRows: model.detailRows, fields: model.fields, onGoToTune: goToTune)
            }
        }
    }

    /// One scroll: the header, practice at the full width with its waveform sized to the height
    /// the pane has under the header, and Details right under practice's controls.
    private var wide: some View {
        ScrollView {
            VStack(spacing: 0) {
                header(tabbed: false)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        // Whole points only, so the waveform under the header never resizes for a
                        // fraction of a point.
                        let rounded = $0.rounded()
                        if rounded != headerHeight { headerHeight = rounded }
                    }
                if let pageHeight {
                    let viewport = max(0, pageHeight - headerHeight)
                    coveredWhenHeldBack(
                        practiceArea
                            .playerViewport(height: viewport)
                            // With no practice, as while the plan holds the recording back, the
                            // pane's room stays for the plan's overlay.
                            .frame(minHeight: practice == nil ? viewport : nil, alignment: .top),
                        showsPlanOverlay: true)
                }
                if let fields = model.fields {
                    coveredWhenHeldBack(
                        PageSection(RecordingPageCopy.details) {
                            RecordingDetails(
                                rows: rows, detailRows: model.detailRows, fields: fields, onGoToTune: goToTune)
                        }
                        .recordingDetailsColumn(),
                        showsPlanOverlay: false)
                }
            }
        }
        .background {
            // Measured past the keyboard, so practice keeps its height while Notes has focus.
            Color.clear
                .ignoresSafeArea(.keyboard)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    pageHeight = $0
                }
        }
    }

    private var practiceArea: some View {
        RecordingPracticeArea(
            practice: practice, rows: rows, peaks: shownPeaks, notice: model.pageNotice,
            unavailableReason: unavailableReason, onClose: { if model.parent.showsClose { model.parent.leave() } })
    }

    /// Opens the recording's tune, from the Tune row's editor and the menu.
    private var goToTune: (() -> Void)? {
        guard let tuneID = rows.tuneID, let openTune else { return nil }
        return { openTune(tuneID) }
    }

    /// Why the recording cannot load or play now: for one the player holds, its audio's state;
    /// for one it does not, what stops Play loading it.
    private var unavailableReason: String? {
        guard let practice else { return nil }
        let downloading = transfers?.isDownloading(rows.recording.id) == true
        let offline = session?.isOffline == true
        guard practice.isCurrent else {
            return RecordingScreenText.loadUnavailableReason(
                rows.recording, file: rows.file, splits: playing.canSplit, downloading: downloading,
                offline: offline)
        }
        return RecordingScreenText.screenUnavailableReason(file: rows.file, downloading: downloading)
            ?? RecordingPlayerText.status(player.recordingAudio, hasFailed: player.audio.hasFailed, offline: offline)
    }

    private var shownPeaks: ShownPeaks? { model.shownPeaks(rows.recording) }

    private var practice: PracticeModel? { model.practice }

    /// Makes the page's practice once the commands it writes through are at hand and the plan
    /// does not hold the recording back; a plan that does takes it away.
    private func makePractice() {
        guard !heldBack else {
            practice?.leave()
            model.practice = nil
            model.closeVisit()
            return
        }
        guard practice == nil, let commands else { return }
        let made = PracticeModel(
            player: player, recording: rows.recording, file: rows.file, writer: .commands(commands),
            page: model.screen)
        model.practice = made
        follow(rows)
        model.openVisit(made)
    }

    /// `surface` is on screen in these views, which the shell registers as the page on show.
    private func show(_ surface: RecordingPageSurface) {
        model.shownBy = views
        openRecordingPage?.pageShown(model)
        model.shown(surface, on: player, window: window, practice: practice) { [openRecordingPage, weak model] in
            guard let model else { return }
            openRecordingPage?.pageLeft(model)
        }
    }

    /// `surface` has left the screen in these views. Views that a shell built for a new width
    /// replaces hand the page over: it leaves only when no views in the new shell have shown it
    /// by the main actor's next turn, so the player never takes a page that moved off show.
    private func hide(_ surface: RecordingPageSurface) {
        guard model.shownBy == views else { return }
        guard openRecordingPage?.carries(model) == true else {
            model.hidden(surface)
            return
        }
        Task { @MainActor [weak model, views] in
            guard let model, model.shownBy == views else { return }
            model.hidden(surface)
        }
    }

    private func follow(_ rows: ScreenRows) {
        guard let practice else { return }
        practice.follow(rows.recording, file: rows.file)
        practice.partStructure = rows.partStructure
        practice.tuneTitle = rows.tuneTitle
        practice.followLoops(rows.loops)
        model.followInEditors(rows)
    }

    // MARK: The menu

    /// The page's audio state, which belongs to the player only while it holds this recording.
    private var audio: RecordingAudio? {
        if transfers?.isDownloading(rows.recording.id) == true { return .fetching }
        return player.holds(.recording, id: rows.recording.id) ? player.recordingAudio : nil
    }

    private var trimDisabledReason: String? {
        RecordingScreenText.trimDisabledReason(
            rows.recording, file: rows.file, audio: audio, offline: session?.isOffline == true)
    }

    private var splitDisabledReason: String? {
        RecordingScreenText.splitDisabledReason(
            rows.recording, file: rows.file, audio: audio, offline: session?.isOffline == true)
    }

    private struct ExportReadinessKey: Equatable {
        let view: RecordingView
        let store: ObjectIdentifier?
        let engine: ObjectIdentifier?
        let isOffline: Bool?
    }

    private var exportReadinessKey: ExportReadinessKey {
        ExportReadinessKey(
            view: rows.view, store: store.map(ObjectIdentifier.init), engine: engine.map(ObjectIdentifier.init),
            isOffline: session?.isOffline)
    }

    private var readiness: ExportReadiness {
        exportReadiness ?? ExportReadiness(rows.view, store: store, engine: engine, session: session)
    }

    /// The page's menu, which also asks before deleting the recording, so the question points at it.
    private var menu: some View {
        RecordingPageMenu(
            rows: rows, goesToTune: goToTune != nil, trimDisabledReason: trimDisabledReason,
            splitDisabledReason: splitDisabledReason,
            exportDisabledReason: RecordingExportText.disabledReason(readiness), playing: planPlaying
        ) { item in
            model.trimNotice = nil
            choose(item)
        }
        .coversShell(model.deleting != nil)
        .confirmationDialog(
            RecordingsModel.deleteTitle, item: $model.deleting, titleVisibility: .visible
        ) { view in
            Button(RecordingRowActions.delete, role: .destructive) {
                model.delete(view, commands: commands, player: player)
            }
        } message: { view in
            Text(RecordingsModel.deleteMessage(view))
        }
        .exportSheet($exporting)
        .onChange(of: exportReadinessKey, initial: true) {
            exportReadiness = ExportReadiness(rows.view, store: store, engine: engine, session: session)
        }
    }

    #if DEBUG
        private var opensEditorsForSample: OpensEditorsForSample {
            OpensEditorsForSample(
                canTrim: commands != nil && trimDisabledReason == nil,
                canSplit: commands != nil && splitDisabledReason == nil, choose: choose)
        }
    #endif

    private func choose(_ item: RecordingMenuItem) {
        switch item {
        case .trim:
            model.openTrim(
                rows, disabledReason: trimDisabledReason, playing: planPlaying, commands: commands,
                player: player)
        case .split:
            model.openSplit(
                rows, disabledReason: splitDisabledReason, playing: planPlaying, commands: commands,
                player: player)
        case .pin: model.pin(rows: rows, commands: commands)
        case .goToTune: goToTune?()
        // The menu opens the origin itself, as only it reads `openURL`.
        case .openOrigin: break
        case .share: startExport(.share)
        case .export: startExport(.saveFile)
        case .delete: model.deleting = rows.view
        }
    }

    private func startExport(_ delivery: RecordingExportRequest.Delivery) {
        guard !readiness.isBlocked else { return }
        export(delivery)
    }

    private func export(_ delivery: RecordingExportRequest.Delivery) {
        exporting = .recordings(RecordingExportRequest(rows, readiness: readiness, delivery: delivery))
    }

    /// The overlay's export opens even while the recording cannot be exported, since its sheet
    /// says why and the overlay's button cannot.
    private func runPlanAction(_ action: PlanContextAction) {
        switch action {
        case .exportRecording: export(.oneRecording)
        case .exportAll: exporting = .everything
        }
    }
}

#if DEBUG
    private struct OpensEditorsForSample: ViewModifier {
        let canTrim: Bool
        let canSplit: Bool
        let choose: (RecordingMenuItem) -> Void

        func body(content: Content) -> some View {
            content
                .opensForSample(.trim, when: canTrim) { choose(.trim(disabledReason: nil)) }
                .opensForSample(.split, when: canSplit) { choose(.split(disabledReason: nil)) }
        }
    }
#endif
