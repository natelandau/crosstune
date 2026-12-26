import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneExport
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
    public static let scansHeader = "Scans and Images"
    public static let notesHeader = TuneFieldLabels.notes
    public static let addRecording = "Add Recording"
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
    /// The dashed buttons for the lyrics and scans a tune lacks.
    public static let addScan = "Add Scan"
    public static let addLyrics = "Add Lyrics"
    public static let moreActions = "More Actions"
    public static let remove = RowActionText.remove
    nonisolated public static let addToRecordings = "Add to Recordings"

    /// Wide layouts put More on the title's row, as the tune's own control; the phone keeps it
    /// in the bar.
    nonisolated static func moreOnTitleRow(mac: Bool, compactWidth: Bool) -> Bool {
        mac || !compactWidth
    }

    private let tuneID: String
    /// Closes the tune, back to the map it lies over. Nil elsewhere, which shows no Close button.
    private let onClose: (@MainActor () -> Void)?

    @Environment(\.store) private var store
    @Environment(\.analytics) private var analytics
    @Environment(SyncEngine.self) private var engine: SyncEngine?
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(AddedTuneUndo.self) private var addedTune: AddedTuneUndo?
    @Environment(\.inPadSplit) private var inPadSplit
    @Environment(\.heldDraftChanged) private var heldDraftChanged
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model: TuneModel?
    /// The next tune's model while it reads, so the page on screen stays until the next one
    /// can cross-fade over it.
    @State private var arriving: TuneModel?
    /// The tune the new-tune draft on this screen made, whose page replaces the draft.
    @State private var held: HeldDraft?

    public init(tuneID: String, onClose: (@MainActor () -> Void)? = nil) {
        self.tuneID = tuneID
        self.onClose = onClose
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
        #if os(iOS)
            .toolbar {
                if let onClose {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton(action: onClose)
                        .help(SheetCloseButton.close)
                        // Escape belongs to the search and dialogs over the page.
                        .keyboardShortcut(nil)
                    }
                }
            }
        #endif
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
        return TuneContent(model: model, onClose: onClose, replacesDraft: held != nil)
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
        // A page that comes back, as from a recording pushed over it, was never left.
        let onScreen = [model, arriving].contains { $0?.tuneID == tuneID && $0?.isNew == true }
        let next = TuneModel(
            store: store, tuneID: tuneID, isNew: addedTune?.takeUnopened(tuneID) == true || onScreen,
            analytics: analytics,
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
    let onClose: (@MainActor () -> Void)?
    /// Whether the page replaces the new-tune draft its tune was made on.
    var replacesDraft = false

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
            #if os(macOS)
                .modifier(TunePaneBar(isShown: model.phase.isShown, onClose: onClose))
            #endif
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
                model: model, detail: detail, replacesDraft: replacesDraft,
                more: moreOnPage ? moreHandlers(detail) : nil, onAddLyrics: { addLyrics(detail) }
            )
            .screenView(.tune, visit: $visited, stillShown: { model.phase.isShown })
            .modifier(RefreshesBySync(engine: engine))
            .navigationTitle(detail.tune.title)
            #if os(iOS)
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
                    OpensTuneSurfaces(model: model, detail: detail, actions: actions, edit: { edit(detail) }) {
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

    private func moreHandlers(_ detail: TuneDetail) -> TuneMoreHandlers {
        TuneMoreHandlers(editAll: { edit(detail) }, confirmsDelete: $confirmsDelete, delete: delete)
    }

    #if os(iOS)
        @ToolbarContentBuilder private func toolbar(_ detail: TuneDetail) -> some ToolbarContent {
            ToolbarItem(placement: .primaryAction) {
                TuneMoreMenu(
                    model: model, detail: detail, onEditAll: { edit(detail) }, confirmsDelete: $confirmsDelete,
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

#if os(macOS)
    /// The bar over a tune's page, with Close where the page can close. It stays while empty, so
    /// the page's title keeps the baseline every column's title shares. A tune that does not show
    /// has no title to place, and a bar only to close it.
    private struct TunePaneBar: ViewModifier {
        let isShown: Bool
        let onClose: (@MainActor () -> Void)?

        func body(content: Content) -> some View {
            if isShown || onClose != nil {
                content.paneBar {
                    if let onClose {
                        Button(SheetCloseButton.close) { onClose() }
                            .buttonStyle(.macSecondary)
                            .help(SheetCloseButton.close)
                    }
                }
            } else {
                content
            }
        }
    }
#endif

#if DEBUG
    /// Opens the surface the sample launch names from the tune page, by the page's own actions.
    private struct OpensTuneSurfaces: ViewModifier {
        let model: TuneModel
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
                .opensForSample(.linkRecording) {
                    actions.linkRecording?(model.linkRecordingRequest(for: detail))
                }
                .opensForSample(.findRecordings) { actions.findRecordings?(tuneID, nil) }
                .opensForSample(
                    .musicServices, step: "find recordings", when: SampleScreen.musicServicesFromFindRecordings
                ) { actions.findRecordings?(tuneID, nil) }
                .opensForSample(.lyrics) { actions.readLyrics?(tuneID) }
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

/// The Recordings header's add control: record, paste a link, or search online.
struct TuneMediaAddMenu: View {
    let model: TuneModel
    let detail: TuneDetail

    @Environment(\.tuneScreenActions) private var actions
    @Environment(\.openURL) private var openURL
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(SyncEngine.self) private var engine: SyncEngine?

    var body: some View {
        Menu {
            Button(FirstRecordingCard.record, systemImage: RecordControl.systemImage) {
                actions.record?(detail.tune.id)
            }
            .disabled(actions.record == nil)
            Button(FirstRecordingCard.linkRecording, systemImage: "waveform") {
                actions.linkRecording?(model.linkRecordingRequest(for: detail))
            }
            .disabled(actions.linkRecording == nil)
            Button(FirstRecordingCard.pasteLink, systemImage: "link") {
                actions.addLink?(detail.tune.id)
            }
            .disabled(actions.addLink == nil)
            findRecordings
        } label: {
            Label(TuneScreen.addRecording, systemImage: "plus")
                // On the label itself, since on the menu the style would reach its items too.
                .labelStyle(.iconOnly)
        }
        .disabled(
            actions.record == nil && actions.linkRecording == nil && actions.addLink == nil
                && actions.findRecordings == nil
        )
        .takesFocusAfterLinkRecording(model, as: .addMenu)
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
                Text(FirstRecordingCard.searchOnline)
                if offline { Text(FindRecordingsModel.searchNeedsConnection) }
            } icon: {
                Image(systemName: "magnifyingglass")
            }
        }
        .disabled(entry.isDisabled(sheetAvailable: actions.findRecordings != nil))
    }
}

/// The tune's recordings, then its links, in one outlined box with a line between rows. Each row
/// shows its kind, plays from its play button, and opens on a tap. On iPhone and iPad a row swipes
/// right to Play First and left to Remove and More; on the Mac, Play First and More show as the
/// pointer is over the row. Press and hold or a right-click opens every action. Remove asks first.
struct TuneMediaRows: View {
    let model: TuneModel
    let detail: TuneDetail
    /// Whether the swipe tip shows under the rows.
    var showsTip = false
    /// Hears that Copy Link put a link's address on the pasteboard.
    var onLinkCopied: () -> Void = {}

    @Environment(PlayerModel.self) private var player: PlayerModel?
    @Environment(PlaybackQueue.self) private var playbackQueue: PlaybackQueue?
    @Environment(RecordingTransferActions.self) private var transfers: RecordingTransferActions?
    @Environment(RecorderHost.self) private var recorders: RecorderHost?
    @Environment(RecordingPlaces.self) private var places: RecordingPlaces?
    @Environment(SyncEngine.self) private var engine: SyncEngine?
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(\.store) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.premium) private var premium
    @Environment(\.plan) private var plan
    /// Whether the recordings line is open to the rows below it, for this visit only.
    @State private var showsRecordings = false
    /// The row whose Remove waits on the musician's answer.
    @State private var removing: TunePageRow?
    /// The row whose More menu is open, from its swipe.
    @State private var moreRow: TunePageRow?
    @State private var exporting: ExportSheetItem?
    /// A link's address while the share sheet has it.
    @State private var sharing: URL?
    /// Counts the pins, so each one taps once.
    @State private var pins = 0
    /// The row VoiceOver lands on once its Play First is gone: the row itself, or on the Mac
    /// its More.
    @AccessibilityFocusState private var focusedRow: String?
    #if os(macOS)
        /// The row whose More takes keyboard focus once its Play First is gone.
        @FocusState private var keyboardFocusedRow: String?
    #endif
    @Environment(\.spacing) private var spacing
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let playing = plan.playing.keeping(loadedIn: player)
        let collapses = Self.collapses(detail.recordings, playing: playing)
        let showsRecordingRows = !collapses || showsRecordings
        let rows = TunePageRow.rows(for: detail, heldBack: playing.holdsBack).filter { row in
            if case .recording = row { showsRecordingRows } else { true }
        }
        VStack(alignment: .leading, spacing: TunePageColumn.mediaRowGap) {
            #if os(macOS)
                if blocksPlay(showsRecordings: showsRecordingRows) {
                    Text(MediaText.stopRecordingToPlay)
                        .font(MacStyle.secondary)
                        .foregroundStyle(Palette.textSecondary)
                }
            #endif
            if collapses {
                RecordingsLine(count: detail.recordings.count, isExpanded: $showsRecordings)
            }
            if !rows.isEmpty {
                box(rows)
            }
            #if os(iOS)
                if showsTip {
                    AppTipView(tip: RecordingActionsTip())
                        .transition(.topEdgeCollapse)
                }
            #endif
        }
        .exportSheet($exporting)
        .sensoryFeedback(.impact(weight: .light), trigger: pins)
        #if os(iOS)
            .coversShell(sharing != nil)
            .shareSheet(sharing) { _ in sharing = nil }
        #endif
    }

    /// Whether the tune's recordings fold into one line, which they do only when the plan holds all
    /// of them back.
    static func collapses(_ recordings: [TuneRecording], playing: PlayingRecordings) -> Bool {
        !recordings.isEmpty && recordings.allSatisfy { playing.holdsBack($0.id) }
    }

    /// Where a line between rows starts: past the kind icon, under the row's text.
    private static let separatorInset = PageStyle.attributesCardInset + MediaKindIcon.leadingWidth

    @ViewBuilder private func box(_ rows: [TunePageRow]) -> some View {
        Group {
            #if os(macOS)
                AttributesGroup(outlined: true, separatorInset: Self.separatorInset) {
                    ForEach(rows) { row in
                        rowWithActions(row, isFirst: row.id == rows.first?.id)
                    }
                }
            #else
                // The rows are one piece to the group, so each row draws its own line, and the
                // group's clip stops the swipe blocks at its rounded corners.
                AttributesGroup(outlined: true) {
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            rowWithActions(row, isFirst: row.id == rows.first?.id)
                        }
                    }
                    .environment(\.mediaRowGlyphSize, Self.playGlyphSize)
                }
            #endif
        }
        // A removed row closes up, and the box shrinks with it.
        .animation(Motion.stateChange(phone: Motion.state, reduceMotion: reduceMotion), value: rows.map(\.id))
    }

    #if os(iOS)
        /// The row's play button, inside its 44 point target.
        private static let playGlyphSize: CGFloat = 30
    #endif

    private func rowWithActions(_ row: TunePageRow, isFirst: Bool) -> some View {
        let confirmation = RemoveConfirmation(for: row, tuneTitle: detail.tune.title)
        return rowContent(row)
            #if os(iOS)
                // Inside the swipe, so the line slides with the row and never crosses a block.
                .overlay(alignment: .top) {
                    if !isFirst {
                        Rectangle()
                        .fill(Palette.border)
                        .frame(height: 1)
                        .padding(.leading, Self.separatorInset)
                    }
                }
                .accessibilityFocused($focusedRow, equals: row.id)
                .swipeRow(
                    id: row.id,
                    leading: TuneRowMenu.leadingSwipe(for: row).map { [swipeAction($0, on: row)] } ?? [],
                    trailing: TuneRowMenu.trailingSwipes.map { swipeAction($0, on: row) }
                )
                .coversShell(moreRow?.id == row.id)
                .confirmationDialog(rowTitle(row), item: $moreRow.matching(row.id), titleVisibility: .hidden) { row in
                    ForEach(TuneRowMenu.items(for: row), id: \.self) { item in
                        Button(item.label) { perform(item, on: row) }
                    }
                }
            #endif
            .contextMenu {
                menuItems(TuneRowMenu.contextItems(for: row), on: row)
            }
            .coversShell(removing?.id == row.id)
            .confirmationDialog(confirmation.title, item: $removing.matching(row.id), titleVisibility: .visible) {
                row in
                Button(confirmation.button, role: .destructive) {
                    Task { await model.remove(row) }
                }
                .contentMask()
            } message: { _ in
                Text(confirmation.message)
                    .contentMask()
            }
    }

    #if os(iOS)
        private func swipeAction(_ swipe: TuneRowSwipe, on row: TunePageRow) -> SwipeAction {
            RowSwipeAction(swipe.action(on: row)) { perform(swipe.item, on: row) }.swipeAction
        }
    #endif

    private func rowContent(_ row: TunePageRow) -> some View {
        let current = playbackQueue?.plays(row.sourceKey.key, ofTune: detail.tune.id) == true
        return HStack(spacing: MediaKindIcon.gap) {
            MediaKindIcon(isRecording: row.isRecording, isCurrent: current, player: player)
            switch row {
            case .recording(let entry, let pinned, _):
                recordingRow(entry, pinned: pinned, current: current)
            case .link(let link, let pinned, _):
                linkRow(link, pinned: pinned, current: current)
            }
            #if os(macOS)
                hoverActions(row)
            #endif
        }
        .padding(.horizontal, PageStyle.attributesCardInset)
        #if os(iOS)
            .padding(.vertical, spacing.stackGap)
        #else
            .padding(.vertical, spacing(4))
            .macRevealRegion()
        #endif
    }

    #if os(macOS)
        /// Play First and More beside the play button, shown while the pointer is over the row.
        @ViewBuilder private func hoverActions(_ row: TunePageRow) -> some View {
            let title = rowTitle(row)
            HStack(spacing: spacing.rowLineGap) {
                if let pin = TuneRowMenu.leadingSwipe(for: row)?.item {
                    Button {
                        perform(pin, on: row)
                    } label: {
                        Label(pin.label, systemImage: pin.systemImage(on: row))
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.icon)
                    .help(pin.label)
                    .accessibilityLabel("\(pin.label) \(title)")
                    .macRevealedOnHoverOrFocus()
                }
                Menu {
                    menuItems(TuneRowMenu.contextItems(for: row), on: row)
                } label: {
                    Label(RowAction.more.title, systemImage: RowAction.more.systemImage)
                        .labelStyle(.iconOnly)
                }
                .iconButtonMenuAppearance()
                .help(RowAction.more.title)
                .accessibilityLabel("\(RowAction.more.title) \(title)")
                .accessibilityFocused($focusedRow, equals: row.id)
                .macFocusTarget($keyboardFocusedRow, equals: row.id)
                .macRevealedOnHoverOrFocus()
            }
        }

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
                        loaded: player?.sounds(.link, id: link.id) ?? false, playBlocked: true
                    ).notice != nil
                }
        }
    #endif

    /// `items` as menu buttons, Remove in red after a separator.
    @ViewBuilder private func menuItems(_ items: [TuneRowMenuItem], on row: TunePageRow) -> some View {
        ForEach(items, id: \.self) { item in
            switch item {
            case .remove:
                Divider()
                RowMenuButton(row.removeAction) { perform(item, on: row) }
            case .share:
                shareItem(row)
            default:
                Button(item.label, systemImage: item.systemImage(on: row)) { perform(item, on: row) }
            }
        }
    }

    @ViewBuilder private func shareItem(_ row: TunePageRow) -> some View {
        let item = TuneRowMenuItem.share
        #if os(macOS)
            // The Mac shares a link from its menu's own list of services.
            if case .link(let link, _, _) = row, let url = URL(string: link.url) {
                ShareLink(item: url) { Label(item.label, systemImage: item.systemImage(on: row)) }
            } else {
                Button(item.label, systemImage: item.systemImage(on: row)) { perform(item, on: row) }
            }
        #else
            Button(item.label, systemImage: item.systemImage(on: row)) { perform(item, on: row) }
        #endif
    }

    private func perform(_ item: TuneRowMenuItem, on row: TunePageRow) {
        switch item {
        case .playFirst, .playFirstInLists:
            Task {
                guard await model.setPlaySource(row.pin) else { return }
                pins += 1
                // The pinned row no longer offers the control that pinned it, so focus stays on
                // the row rather than jumping to the top of the page.
                focusedRow = row.id
                #if os(macOS)
                    keyboardFocusedRow = row.id
                #endif
            }
        case .addToRecordings:
            guard case .link(let link, _, _) = row,
                premium?.gateAddition(for: .saveArchiveRecording) != true
            else { return }
            Task { await model.addRecordingFromLink(link.id, places: places) }
        case .share:
            share(row)
        case .copyLink:
            guard case .link(let link, _, _) = row else { return }
            Task {
                if await model.runMediaAction({ try copyToPasteboard(link.url) }) { onLinkCopied() }
            }
        case .more:
            moreRow = row
        case .remove:
            removing = row
        }
    }

    /// Shares a recording's audio file, as its own page's Share does, or a link's address.
    private func share(_ row: TunePageRow) {
        switch row {
        case .recording(let entry, _, _):
            let view = recordingView(entry)
            let readiness = ExportReadiness(view, store: store, engine: engine, session: session)
            exporting = .recordings(
                RecordingExportRequest(
                    items: [RecordingExportItem(view, readiness: readiness)], delivery: .share,
                    title: RecordingText.title(view.recording, tuneTitle: view.tuneTitle)))
        case .link(let link, _, _):
            sharing = URL(string: link.url)
        }
    }

    /// The row's name, for the menus and dialogs that act on it.
    private func rowTitle(_ row: TunePageRow) -> String {
        switch row {
        case .recording(let entry, _, _):
            RecordingText.title(entry.recording, tuneTitle: detail.tune.title, tuneNamedAbove: true)
        case .link(let link, _, _):
            LinkRowContent(link: link, embeddable: Embed.for(link) != nil).title
        }
    }

    private func recordingView(_ entry: TuneRecording) -> RecordingView {
        RecordingView(
            recording: entry.recording, file: entry.file, tuneID: detail.tune.id, tuneTitle: detail.tune.title,
            holdsSplitAudio: entry.holdsSplitAudio)
    }

    private func recordingRow(_ entry: TuneRecording, pinned: Bool, current: Bool) -> some View {
        let view = recordingView(entry)
        // The screen's own title above already names the tune.
        return RecordingItem(
            view: view, source: .tune, tuneNamedAbove: true, uploadLimits: detail.uploadLimits,
            onPlay: playbackQueue == nil
                ? nil
                : {
                    playbackQueue?.playTunePage(detail, from: .recording(view.recording, tuneTitle: view.tuneTitle))
                },
            isPinned: pinned, isCurrent: current,
            keyTunings: MediaKeyTunings(
                key: view.recording.key, mode: view.recording.mode, tunings: view.recording.tunings,
                instruments: detail.instruments),
            onRetry: { kind in retry(view.id, kind) }
        )
        .newRecordingHighlight(view.id)
    }

    private func retry(_ recordingID: String, _ kind: RecordingText.Retry) {
        guard let transfers else { return }
        Task { await model.runMediaAction { try await transfers.retry(recordingID, kind) } }
    }

    private func linkRow(_ link: RecordingLink, pinned: Bool, current: Bool) -> some View {
        let row = LinkRowContent(
            link: link, embeddable: Embed.for(link) != nil, loaded: player?.sounds(.link, id: link.id) ?? false,
            playBlocked: recorders?.isCapturing ?? false)
        let origin = PlayOrigin.tune(id: detail.tune.id)
        let keyTunings = MediaKeyTunings(
            key: link.key, mode: link.mode, tunings: link.tunings, instruments: detail.instruments)
        return MediaRow(link: row, keyTunings: keyTunings, isPinned: pinned, isCurrent: current) { tap in
            switch tap {
            case .play where player?.holds(.link, id: link.id) == true, .close:
                // The loaded link shows Play only while stopped in its embed.
                player?.closeOrPlayStoppedEmbed()
            case .play:
                guard let item = PlayerItem.link(link) else { break }
                if let playbackQueue {
                    playbackQueue.playTunePage(detail, from: item)
                } else {
                    player?.play(item, origin: origin, source: .tune)
                }
            case .open(let url):
                model.reportOpened(link)
                player?.linkOpenedOutside(link, origin: origin)
                openURL(url)
            }
        }
        .environment(
            \.openURL,
            OpenURLAction { _ in
                model.reportOpened(link)
                player?.linkOpenedOutside(link, origin: origin)
                return .systemAction
            })
    }
}

extension TunePageRow {
    fileprivate var isRecording: Bool {
        if case .recording = self { true } else { false }
    }
}

/// A row's kind: a waveform for a recording, an arrow out of a box for a link, in an outlined
/// tile. On the row the player is on, level bars take the glyph's place.
private struct MediaKindIcon: View {
    let isRecording: Bool
    let isCurrent: Bool
    /// Read here rather than by the rows' parent, so a play or pause redraws only this icon.
    let player: PlayerModel?

    static let size = PageStyle.mediaKindIconSize
    static let gap = PageStyle.mediaKindIconGap
    /// The icon and the space after it, where a row's separator starts.
    static var leadingWidth: CGFloat { size + gap }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.size / 4)
        ZStack {
            shape.strokeBorder(Palette.border, lineWidth: 1)
            if isCurrent {
                PlayingLevelBars(isPlaying: player.map { PlayerPlayState($0).isPlaying } == true)
                    .frame(width: Self.size / 2, height: Self.size / 2)
            } else {
                Image(systemName: isRecording ? "waveform" : "arrow.up.right.square")
                    .font(.system(size: Self.size / 2, weight: .semibold))
            }
        }
        .foregroundStyle(isRecording || isCurrent ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.textSecondary))
        .frame(width: Self.size, height: Self.size)
        .accessibilityHidden(true)
    }
}
