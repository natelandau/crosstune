import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneSync
import SwiftUI

/// One tune, opened from any tune row: pushed on iPhone, in the detail column on iPad and Mac.
/// Its key and title, its attributes, how it sounds, its lyrics and scans, and the musician's notes.
public struct TuneScreen: View {
    public static let fallbackTitle = "Tune"
    public static let gone = "This tune is gone"
    public static let recordingsHeader = "Recordings"
    /// The section that holds a tune's scans and images.
    public static let scansHeader = "Scans and images"
    public static let notesHeader = TuneFieldLabels.notes
    public static let addRecording = "Add Recording"
    public static let newRecording = "New Recording"
    public static let addLink = "Add Link…"
    public static let addToList = "Add to List"
    /// The toolbar menu's item, which opens the list picker.
    public static let addToListItem = "Add to List…"
    public static let openLyrics = "Open Lyrics"
    /// More's first item, which opens the whole tune form.
    public static let editAllDetails = "Edit All Details"

    /// The form's target for a tune, opened on `focus` when given.
    static func formTarget(_ detail: TuneDetail, focus: TuneFormFocus?) -> TuneFormTarget {
        .edit(tuneID: detail.tune.id, userTuneID: detail.userTune.id, focus: focus)
    }
    /// The add line, which offers the sections a tune lacks: its name, then each action's
    /// name and the words it shows after its plus.
    public static let addToTune = "Add to this tune"
    public static let addScan = "Add scan or image"
    public static let addScanText = "Scan or Image"
    public static let addLyrics = "Add lyrics"
    public static let addLyricsText = "Lyrics"
    public static let moreActions = "More Actions"
    public static let remove = RowActionText.remove
    public static let addToRecordings = "Add to Recordings"

    /// Wide layouts put More on the title's row, as the tune's own control; the phone keeps it
    /// in the bar.
    nonisolated static func moreOnTitleRow(mac: Bool, compactWidth: Bool) -> Bool {
        mac || !compactWidth
    }

    private let tuneID: String

    @Environment(\.store) private var store
    @Environment(\.analytics) private var analytics
    @Environment(SyncEngine.self) private var engine: SyncEngine?
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(\.inPadSplit) private var inPadSplit
    @Environment(\.heldDraftChanged) private var heldDraftChanged
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model: TuneModel?
    /// The next tune's model while it reads, so the page on screen stays until the next one
    /// can cross-fade over it.
    @State private var arriving: TuneModel?
    /// The tune the new-tune draft on this screen made, whose page replaces the draft.
    @State private var held: HeldDraft?

    public init(tuneID: String) {
        self.tuneID = tuneID
    }

    /// Whether the next tune can replace the page on screen: once it has read, or once its
    /// read has failed, so a failure never leaves the last tune showing.
    nonisolated static func arrivalSettled(phase: TuneModel.Phase, readFailed: Bool) -> Bool {
        phase != .loading || readFailed
    }

    /// The Mac and the iPad's split hold the page on screen until the next tune reads; a page
    /// pushed on the iPhone's stack keeps its push.
    private var holdsPage: Bool {
        #if os(macOS)
            true
        #else
            inPadSplit
        #endif
    }

    private var arrivalAnimation: Animation? {
        #if os(macOS)
            MacMotion.animation(MacMotion.spring, reduceMotion: reduceMotion)
        #else
            PhoneMotion.resolve(reduceMotion: reduceMotion).animation(Motion.state)
        #endif
    }

    public var body: some View {
        Group {
            if let source = NewTuneDraft.source(of: tuneID) {
                NewTuneScreen(source: source) { held = $0 }
                    // Each draft starts empty with its own source, as the menu's New tune over the
                    // catalog's draft does.
                    .id(tuneID)
            } else if holdsPage {
                heldPage
            } else {
                pushedPage
            }
        }
        .task(id: tuneID) { load() }
        .onChange(of: held, initial: true) { heldDraftChanged?(held) }
    }

    private var heldPage: some View {
        ZStack {
            if let model {
                content(model)
                    // The page on screen stays while the next tune reads, but its actions
                    // would act on the tune being left.
                    .environment(\.tunePageLeaving, arriving != nil)
                    // A new tune starts with fresh sheets and dialogs, so switching tunes
                    // never carries one over.
                    .id(model.tuneID)
                    .transition(PageFade())
            } else if let held = heldDraft {
                HeldDraftPage(held: held)
            }
        }
        .onChange(
            of: arriving.map { Self.arrivalSettled(phase: $0.phase, readFailed: $0.readFailed) }, initial: true
        ) {
            guard let arriving, Self.arrivalSettled(phase: arriving.phase, readFailed: arriving.readFailed)
            else { return }
            // The page a draft became shows in the draft's place, with nothing to fade.
            let animation = held?.tuneID == arriving.tuneID ? nil : arrivalAnimation
            withAnimation(animation) { model = arriving }
            self.arriving = nil
        }
    }

    @ViewBuilder private var pushedPage: some View {
        if let model, model.tuneID == tuneID,
            heldDraft == nil || Self.arrivalSettled(phase: model.phase, readFailed: model.readFailed)
        {
            content(model)
                // A new tune starts with fresh sheets and dialogs, so switching tunes in the
                // detail column never carries one over.
                .id(tuneID)
        } else if let held = heldDraft {
            HeldDraftPage(held: held)
        } else {
            // Loading is silence.
            Color.clear
        }
    }

    /// The draft this screen showed, while its tune is the one on show.
    private var heldDraft: HeldDraft? {
        held.flatMap { $0.tuneID == tuneID ? $0 : nil }
    }

    private func content(_ model: TuneModel) -> some View {
        let held = held.flatMap { $0.tuneID == model.tuneID ? $0 : nil }
        return TuneContent(model: model, draftLayout: held?.attributesLayout)
            .environment(\.focusesKeyTile, held?.created.byReturn == true)
    }

    /// The held draft while `tuneID` is still its tune, nil once the screen shows anything else,
    /// so a tune opened again later arrives as any page does.
    nonisolated static func keptHeld(_ held: HeldDraft?, showing tuneID: String) -> HeldDraft? {
        held?.tuneID == tuneID ? held : nil
    }

    private func load() {
        held = Self.keptHeld(held, showing: tuneID)
        guard let store else { return }
        guard NewTuneDraft.source(of: tuneID) == nil else {
            // The draft shows by itself, so no page from before it shows again as its tune reads.
            model = nil
            arriving = nil
            return
        }
        let next = TuneModel(
            store: store, tuneID: tuneID, analytics: analytics,
            syncSinceOpen: SyncSinceOpen(engine: engine, session: session))
        if holdsPage { arriving = next } else { model = next }
    }
}

extension EnvironmentValues {
    /// True while the next tune reads under the page on screen.
    @Entry var tunePageLeaving = false
    /// Told the new-tune draft a tune screen holds whenever it changes, nil once it holds none,
    /// so a test can watch how long a draft's title lasts.
    @Entry var heldDraftChanged: HeldDraftWatch?
}

/// Hears the new-tune draft a tune screen holds. Equal only to itself, so the environment
/// compares it rather than a closure, which it cannot.
struct HeldDraftWatch: Equatable {
    private let id = UUID()
    private let heard: @MainActor (HeldDraft?) -> Void

    init(_ heard: @escaping @MainActor (HeldDraft?) -> Void) {
        self.heard = heard
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }

    @MainActor func callAsFunction(_ held: HeldDraft?) {
        heard(held)
    }
}

/// A page's cross-fade. The page fading out takes no hits, so a tap during the fade lands on
/// the arriving page.
private struct PageFade: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .allowsHitTesting(phase.isIdentity)
    }
}

private struct TuneContent: View {
    let model: TuneModel
    /// The layout the new-tune draft this page replaces read, nil for any other page.
    var draftLayout: AttributesLayout?

    @Environment(\.detailTune) private var detailTune
    @Environment(\.spacing) private var spacing
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncEngine.self) private var engine: SyncEngine?
    #if DEBUG
        @Environment(\.tuneScreenActions) private var actions
    #endif
    @State private var form: TuneFormTarget?
    @State private var confirmsDelete = false
    /// Whether this visit's screen view is sent, so a page back from a failed delete is not
    /// counted again.
    // periphery:ignore - read only as a $ binding
    @State private var visited = false
    @Environment(\.tunePageLeaving) private var leaving
    @Environment(AddedTuneUndo.self) private var addedTune: AddedTuneUndo?
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var body: some View {
        page
            // The Added banner's Undo deleted this tune, which leaves the musician where they were.
            .onChange(of: addedTune?.undone) { _, undone in
                if undone == model.tuneID { leave() }
            }
    }

    @ViewBuilder private var page: some View {
        switch model.phase {
        case .loading:
            if model.readFailed {
                ContentUnavailableView(TuneScreen.gone, systemImage: "music.note")
                    .navigationTitle(TuneScreen.fallbackTitle)
            } else {
                Color.clear
            }
        case .gone:
            ContentUnavailableView(TuneScreen.gone, systemImage: "music.note")
                .navigationTitle(TuneScreen.fallbackTitle)
        case .deleting(let title):
            VStack(alignment: .leading, spacing: spacing.stackGap) {
                Text(DeleteTuneMessage.deleting)
                    .font(.platform(.footnote))
                    .foregroundStyle(.textSecondary)
                if let failure = model.failure(at: .screen) {
                    FailureText(failure)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(20)
            .navigationTitle(title)
        case .shown(let detail):
            TunePage(
                model: model, detail: detail, draftLayout: draftLayout,
                more: moreOnPage ? moreHandlers(detail) : nil,
                onEdit: Self.editInActions ? { edit(detail) } : nil, onAddLyrics: { addLyrics(detail) }
            )
            .screenView(.tune, visit: $visited, stillShown: { model.phase.isShown })
            .modifier(RefreshesBySync(engine: engine))
            .navigationTitle(detail.tune.title)
            #if os(macOS)
                // Empty, so the page's title keeps the baseline every column's title shares.
                .paneBar {}
            #else
                .toolbar {
                    if !moreOnPage { toolbar(detail) }
                }
            #endif
            .sheet(item: $form) { target in
                TuneFormSheet(target: target) { _ in }
            }
            .modifier(
                AccountOfferSheets(offer: Bindable(model).accountOffer)
            )
            #if DEBUG
                .modifier(
                    OpensTuneSurfaces(detail: detail, actions: actions, edit: { edit(detail) }) {
                        confirmsDelete = true
                    })
            #endif
        }
    }

    private var moreOnPage: Bool {
        #if os(macOS)
            TuneScreen.moreOnTitleRow(mac: true, compactWidth: false)
        #else
            TuneScreen.moreOnTitleRow(mac: false, compactWidth: sizeClass == .compact)
        #endif
    }

    /// Whether Edit sits in the action buttons, which then is the page's one way to the tune's
    /// form: More drops Edit all details and the title drops its rename button. The Mac keeps both.
    #if os(macOS)
        private static let editInActions = false
    #else
        private static let editInActions = true
    #endif

    /// Edit all details for More, or nil where the action buttons carry Edit.
    private func editAll(_ detail: TuneDetail) -> (() -> Void)? {
        Self.editInActions ? nil : { edit(detail) }
    }

    private func moreHandlers(_ detail: TuneDetail) -> TuneMoreHandlers {
        TuneMoreHandlers(editAll: editAll(detail), confirmsDelete: $confirmsDelete, delete: delete)
    }

    #if os(iOS)
        @ToolbarContentBuilder private func toolbar(_ detail: TuneDetail) -> some ToolbarContent {
            ToolbarItem(placement: .primaryAction) {
                TuneMoreMenu(
                    model: model, detail: detail, onEditAll: editAll(detail), confirmsDelete: $confirmsDelete,
                    onDelete: delete
                )
                .disabled(leaving)
            }
        }
    #endif

    private func edit(_ detail: TuneDetail) {
        form = TuneScreen.formTarget(detail, focus: nil)
    }

    private func addLyrics(_ detail: TuneDetail) {
        form = TuneScreen.formTarget(detail, focus: .lyrics)
    }

    private func delete(deleteRecordings: Bool) {
        Task {
            if await model.delete(deleteRecordings: deleteRecordings) { leave() }
        }
    }

    /// Leaves a deleted tune: back to the screen that pushed it, or an empty detail column.
    private func leave() {
        if let detailTune {
            detailTune.value = nil
        } else {
            dismiss()
        }
    }
}

#if DEBUG
    /// Opens the surface the sample launch names from the tune page, by the page's own actions.
    private struct OpensTuneSurfaces: ViewModifier {
        let detail: TuneDetail
        let actions: TuneScreenActions
        let edit: @MainActor () -> Void
        let delete: @MainActor () -> Void

        func body(content: Content) -> some View {
            let tuneID = detail.tune.id
            content
                .opensForSample(.tuneEdit, edit)
                .opensForSample(.deleteTune, delete)
                .opensForSample(.listPicker) { actions.addToList?(detail.userTune.id) }
                .opensForSample(.link) { actions.addLink?(tuneID) }
                .opensForSample(.findRecordings) { actions.findRecordings?(tuneID, nil) }
                .opensForSample(
                    .musicServices, step: "find recordings", when: SampleScreen.musicServicesFromFindRecordings
                ) { actions.findRecordings?(tuneID, nil) }
                .opensForSample(.lyrics) { actions.readLyrics?(tuneID, .section) }
                .opensForSample(.scans) { actions.viewScans?(tuneID, 0, .tune) }
        }
    }
#endif

/// More actions, on the title's row on wide layouts and in the bar on the phone: Edit all
/// details, Add to list, Archive or Unarchive, and Delete after a separator.
struct TuneMoreMenu: View {
    let model: TuneModel
    let detail: TuneDetail
    /// Opens the tune's form; nil leaves Edit all details out.
    let onEditAll: (() -> Void)?
    /// Whether the menu asks before deleting the tune. The question points at the menu.
    @Binding var confirmsDelete: Bool
    /// Deletes the tune once the person confirms, with its recordings when they chose that.
    let onDelete: (_ deleteRecordings: Bool) -> Void

    @Environment(\.tuneScreenActions) private var actions

    enum Entry: Hashable {
        case editAll
        case addToList
        case archive(archived: Bool)
        case delete
    }

    /// The menu's items in order, leaving out Edit all details or Add to list where there is no
    /// form or list picker to open.
    nonisolated static func entries(archived: Bool, canEditAll: Bool, canAddToList: Bool) -> [Entry] {
        (canEditAll ? [.editAll] : []) + (canAddToList ? [.addToList] : [])
            + [.archive(archived: archived), .delete]
    }

    var body: some View {
        let archived = detail.isArchived
        Menu {
            ForEach(
                Self.entries(
                    archived: archived, canEditAll: onEditAll != nil, canAddToList: actions.addToList != nil),
                id: \.self
            ) { entry in
                switch entry {
                case .editAll:
                    if let onEditAll {
                        Button(TuneScreen.editAllDetails, systemImage: EditGlyph.systemImage, action: onEditAll)
                    }
                case .addToList:
                    Button(TuneScreen.addToListItem, systemImage: "text.badge.plus") {
                        actions.addToList?(detail.userTune.id)
                    }
                case .archive(let archived):
                    Button(
                        TuneRowActions.archiveLabel(archived: archived),
                        systemImage: TuneRowActions.archiveSystemImage(archived: archived)
                    ) {
                        Task { await model.setArchived(!archived) }
                    }
                case .delete:
                    Divider()
                    Button(DeleteTuneMessage.delete, systemImage: "trash", role: .destructive) {
                        confirmsDelete = true
                    }
                }
            }
        } label: {
            Label(TuneScreen.moreActions, systemImage: "ellipsis")
                // On the label, since on the menu the style would reach its items too.
                .labelStyle(.iconOnly)
        }
        #if os(macOS)
            .help(TuneScreen.moreActions)
        #endif
        .coversShell(confirmsDelete)
        .confirmationDialog(detail.deleteTitle, isPresented: $confirmsDelete, titleVisibility: .visible) {
            DeleteDialog.destructiveButtons(
                keepLabel: DeleteTuneMessage.keepButton(tuneCount: 1), optionLabel: detail.deleteRecordingsButton
            ) { onDelete($0) }
        } message: {
            Text(detail.deleteMessage)
        }
    }
}

/// More's items the screen carries out, for a More drawn on the page.
struct TuneMoreHandlers {
    /// Opens the tune's form from Edit all details; nil leaves it out of More.
    let editAll: (() -> Void)?
    /// Whether More asks before deleting the tune; the question points at More.
    let confirmsDelete: Binding<Bool>
    /// Deletes the tune once the person confirms, with its recordings when they chose that.
    let delete: (_ deleteRecordings: Bool) -> Void
}

/// The tune page's scan import, presented from the page's own state.
struct TunePresentations: ViewModifier {
    let model: TuneModel
    @Binding var addingScans: ScanAddChoice?

    func body(content: Content) -> some View {
        content
            .modifier(
                ScanImport(
                    choice: $addingScans,
                    onPick: { picks, via in Task { await model.scans.add(picks, via: via) } },
                    onFailure: { model.scans.report($0) })
            )
            .onChange(of: model.scans.announcement) { _, announcement in
                if let announcement { AccessibilityNotification.Announcement(announcement.text).post() }
            }
    }
}

/// The Recordings header's add control: record, paste a link, or find a recording.
struct TuneMediaAddMenu: View {
    let model: TuneModel
    let detail: TuneDetail

    @Environment(\.tuneScreenActions) private var actions
    @Environment(\.openURL) private var openURL
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(SyncEngine.self) private var engine: SyncEngine?

    var body: some View {
        Menu {
            Button(TuneScreen.newRecording, systemImage: RecordControl.systemImage) {
                actions.record?(detail.tune.id)
            }
            .disabled(actions.record == nil)
            Button(TuneScreen.addLink, systemImage: "link") {
                actions.addLink?(detail.tune.id)
            }
            .disabled(actions.addLink == nil)
            findRecordings
        } label: {
            Label(TuneScreen.addRecording, systemImage: "plus")
                // On the label itself, since on the menu the style would reach its items too.
                .labelStyle(.iconOnly)
        }
        .disabled(actions.record == nil && actions.addLink == nil && actions.findRecordings == nil)
        #if os(macOS)
            .help(TuneScreen.addRecording)
        #endif
    }

    /// Refused rather than disabled while offline, so the item keeps its name and its reason
    /// shows beneath it.
    private var findRecordings: some View {
        let offline = session?.isOffline ?? false
        let entry = FindRecordingsEntry(providers: detail.searchProviders)
        return Button {
            model.findRecordings(
                entry, for: detail, offline: offline,
                search: FindRecordingsModel.search(engine: engine, session: session),
                openSheet: actions.findRecordings,
                open: { openURL($0) })
        } label: {
            Label {
                Text(entry.label)
                if offline { Text(FindRecordingsModel.searchNeedsConnection) }
            } icon: {
                Image(systemName: "magnifyingglass")
            }
        }
        .disabled(entry.isDisabled(sheetAvailable: actions.findRecordings != nil))
    }
}

/// The tune's recordings, then its links, one row each with its context actions.
struct TuneMediaRows: View {
    let model: TuneModel
    let detail: TuneDetail
    /// Whether the press and hold tip shows, under the first link, or under the recordings on a
    /// page with no link.
    var showsTip = false

    @Environment(PlayerModel.self) private var player: PlayerModel?
    @Environment(PlaybackQueue.self) private var playbackQueue: PlaybackQueue?
    @Environment(RecordingTransferActions.self) private var transfers: RecordingTransferActions?
    @Environment(RecorderHost.self) private var recorders: RecorderHost?
    @Environment(RecordingPlaces.self) private var places: RecordingPlaces?
    @Environment(\.openURL) private var openURL
    @Environment(\.premium) private var premium
    @Environment(\.plan) private var plan
    /// Whether the recordings line is open to the rows below it, for this visit only.
    @State private var showsRecordings = false
    @State private var deleting: RecordingView?

    var body: some View {
        let collapses = Self.collapses(detail.recordings, playing: plan.playing.keeping(loadedIn: player))
        #if os(macOS)
            if blocksPlay(showsRecordings: !collapses || showsRecordings) {
                Text(MediaText.stopRecordingToPlay)
                    .font(MacStyle.secondary)
                    .foregroundStyle(Palette.textSecondary)
            }
        #endif
        if collapses {
            RecordingsLine(count: detail.recordings.count, isExpanded: $showsRecordings)
        }
        if !collapses || showsRecordings {
            #if os(macOS)
                ForEach(detail.recordings) { recording in
                    recordingRow(recording)
                }
            #else
                SwipeRows(data: detail.recordings, rowGap: TunePageColumn.mediaRowGap) { recording in
                    recordingRow(recording)
                }
            #endif
        }
        if detail.links.isEmpty { tip }
        ForEach(detail.links) { link in
            linkRow(link)
            if link.id == detail.links.first?.id { tip }
        }
    }

    @ViewBuilder private var tip: some View {
        #if os(iOS)
            if showsTip {
                AppTipView(tip: LinkOptionsTip())
                    .transition(.topEdgeCollapse)
            }
        #endif
    }

    #if os(macOS)
        /// Whether a recording under way disables a shown row's play, which the Mac says once
        /// above the rows rather than under each.
        private func blocksPlay(showsRecordings: Bool) -> Bool {
            guard recorders?.isCapturing == true else { return false }
            let recording =
                showsRecordings
                && detail.recordings.contains { entry in
                    RecordingRowContent.blocksPlay(
                        entry.recording, file: entry.file,
                        loaded: player?.holds(.recording, id: entry.recording.id) ?? false,
                        downloading: transfers?.isDownloading(entry.recording.id) ?? false)
                }
            return recording
                || detail.links.contains { link in
                    LinkRowContent(
                        link: link, embeddable: Embed.for(link) != nil,
                        loaded: player?.holds(.link, id: link.id) ?? false, playBlocked: true
                    ).notice != nil
                }
        }
    #endif

    private func recordingRow(_ entry: TuneRecording) -> some View {
        let view = RecordingView(
            recording: entry.recording, file: entry.file, tuneID: detail.tune.id, tuneTitle: detail.tune.title,
            holdsSplitAudio: entry.holdsSplitAudio)
        // The screen's own title above already names the tune.
        let pinned = detail.userTune.playRecordingID == view.id
        let key = TuneSourceKey.recording(id: view.id).key
        return HStack {
            RecordingItem(
                view: view, source: .tune, tuneNamedAbove: true, uploadLimits: detail.uploadLimits,
                onPlay: playbackQueue == nil
                    ? nil
                    : {
                        playbackQueue?.playTunePage(detail, from: .recording(view.recording, tuneTitle: view.tuneTitle))
                    },
                onRetry: { kind in retry(view.id, kind) })
            if pinned { PinnedMark() }
        }
        .playingSourceBackground(isPlaying: playbackQueue?.plays(key, ofTune: detail.tune.id) == true)
        .newRecordingHighlight(view.id)
        .recordingRowActions(
            onDelete: { deleting = view }, deleteDisabledReason: RecordingScreenText.deleteDisabledReason(view)
        )
        .confirmsRecordingDelete($deleting.matching(view.id), delete: delete)
    }

    private func delete(_ view: RecordingView) {
        // The player lets go of the audio before its file goes.
        if player?.holds(.recording, id: view.id) == true { player?.close() }
        Task { await model.deleteRecording(view.recording) }
    }

    /// Whether the tune's recordings fold into one line, which they do only when the plan holds all
    /// of them back.
    static func collapses(_ recordings: [TuneRecording], playing: PlayingRecordings) -> Bool {
        !recordings.isEmpty && recordings.allSatisfy { playing.holdsBack($0.id) }
    }

    private func retry(_ recordingID: String, _ kind: RecordingText.Retry) {
        guard let transfers else { return }
        Task { await model.runMediaAction { try await transfers.retry(recordingID, kind) } }
    }

    private func linkRow(_ link: RecordingLink) -> some View {
        let row = LinkRowContent(
            link: link, embeddable: Embed.for(link) != nil, loaded: player?.holds(.link, id: link.id) ?? false,
            playBlocked: recorders?.isCapturing ?? false)
        let pinned = detail.userTune.playLinkID == link.id
        let key = TuneSourceKey.link(id: link.id).key
        let origin = PlayOrigin.tune(id: detail.tune.id)
        let togglePin: () -> Void = { Task { await model.setPlaySource(.link(id: link.id), pinned: pinned) } }
        let remove = Button(TuneScreen.remove, systemImage: "trash", role: .destructive) {
            Task { await model.removeLink(link.id) }
        }
        let addToRecordings: (() -> Void)? =
            canAddToRecordings(link: link, recordings: detail.recordings.map(\.recording))
            ? {
                guard premium?.gateAddition(for: .saveArchiveRecording) != true else { return }
                Task { await model.addRecordingFromLink(link.id, places: places) }
            } : nil
        return HStack {
            MediaRow(link: row) { tap in
                switch tap {
                case .play:
                    guard let item = PlayerItem.link(link) else { break }
                    if let playbackQueue {
                        playbackQueue.playTunePage(detail, from: item)
                    } else {
                        player?.play(item, origin: origin, source: .tune)
                    }
                case .close: player?.close()
                case .open(let url):
                    model.reportOpened(link)
                    player?.linkOpenedOutside(link, origin: origin)
                    openURL(url)
                }
            }
            .environment(
                \.openURL,
                OpenURLAction { url in
                    model.reportOpened(link)
                    player?.linkOpenedOutside(link, origin: origin)
                    return .systemAction
                })
            if pinned { PinnedMark() }
        }
        .playingSourceBackground(isPlaying: playbackQueue?.plays(key, ofTune: detail.tune.id) == true)
        .contextMenu {
            PinAction(pinned: pinned, onTogglePin: togglePin)
            if let addToRecordings {
                Button(TuneScreen.addToRecordings, systemImage: "square.and.arrow.down", action: addToRecordings)
            }
            remove
        }
    }
}
