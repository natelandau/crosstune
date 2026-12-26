import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import SwiftUI

/// The one row every list of recordings shows: a press on it opens the recording's page, and its
/// action slot plays what this device holds, fetches what it does not, and asks the musician to
/// retry whichever of an upload or a transcode has stuck it. While the plan holds the recording
/// back, the press and the play show the Plan sheet for it instead.
struct RecordingItem: View {
    let view: RecordingView
    /// The screen the row is on, which its plays and page opens are reported as started from.
    let source: ActionSource
    /// True in a list whose heading already names the recording's tune.
    var tuneNamedAbove = false
    /// The account's storage, for a recording the quota blocked.
    var storage: StorageUsage?
    /// The plain per-file upload cap, for a recording too large to upload until it is split.
    var uploadLimits: StorageUsage?
    /// The Recordings screen's sort, which picks the date the meta line shows. Nil elsewhere,
    /// which shows when it was played.
    var sort: RecordingSort?
    /// Opens the recording's tune from a tune line under the row's meta. Nil leaves the line out.
    var onOpenTune: (() -> Void)?
    /// Plays the recording within its tune page's sources. Nil plays it on its own, as the
    /// Recordings screen does.
    var onPlay: (() -> Void)?
    /// True while the list selects rows, when a press on the row selects it and does nothing
    /// else.
    var isSelecting = false
    /// Marks the recording its tune plays first in lists.
    var isPinned = false
    /// The recording the player is on, on its tune's page.
    var isCurrent = false
    /// The key and tunings in the row's meta line, on its tune's page.
    var keyTunings: MediaKeyTunings?
    /// Retries a stuck upload or transcode; the slot's press and its Retry both land here.
    let onRetry: (RecordingText.Retry) -> Void

    private var rowState = RecordingRowState()
    @Environment(\.openRecordingPage) private var openRecordingPage
    @Environment(\.premium) private var premium

    var body: some View {
        let player = rowState.player
        let transfers = rowState.transfers
        let offline = rowState.isOffline
        let row = rowState.content(
            for: view, uploadLimits: uploadLimits, tuneNamedAbove: tuneNamedAbove, storage: storage, sort: sort)
        MediaRow(
            recording: row, keyTunings: keyTunings,
            sourceLine: MediaRow.SourceLine(recording: view.recording),
            tuneLine: onOpenTune.flatMap { open in view.tuneTitle.map { MediaRow.TuneLine(title: $0, action: open) } },
            open: { openPage(openRecordingPage, player: player, premium: premium) },
            perform: { tap in
                press(
                    tap, player: player, offline: offline, download: { await transfers?.download($0) },
                    premium: premium)
            },
            onRetry: { retry($0, premium: premium) }, isPinned: isPinned, isCurrent: isCurrent
        )
        .allowsHitTesting(!isSelecting)
        .modifier(
            SelectingRowAccessibility(
                isSelecting: isSelecting, name: row.title,
                details: [row.meta, row.lockedLabel].compactMap(\.self)))
    }

    /// Opens the recording's page, whatever the player holds and whether or not this device can
    /// play it, and leaves playback as it is. While the plan holds the recording back, shows the Plan
    /// sheet instead.
    func openPage(_ open: RecordingPageOpener?, player: PlayerModel?, premium: PremiumPresenter?) {
        guard premium?.gatePlay(of: subject, for: .openRecording, player: player) != true else { return }
        open?(view.id, source: source)
    }

    /// Runs a press on the action slot, which never opens the page.
    func press(
        _ tap: RecordingRowContent.Tap, player: PlayerModel?, offline: Bool,
        download: @escaping @MainActor (String) async -> Void, premium: PremiumPresenter?
    ) {
        switch tap {
        case .play, .close, .download:
            RecordingRowState.playStopOrDownload(
                tap, view: view, player: player, offline: offline, source: source, onPlay: onPlay, download: download)
        case .retry(let kind): retry(kind, premium: premium)
        case .premium: offerPremium(premium, player: player)
        }
    }

    /// Retries the recording. A failed import takes a place once it succeeds, so with no room for it
    /// the Plan sheet shows instead.
    func retry(_ kind: RecordingText.Retry, premium: PremiumPresenter?) {
        if RecordingLimitRow(view.recording).playsWithoutPlace {
            guard premium?.gateAddition(for: .retryRecording) != true else { return }
        }
        onRetry(kind)
    }

    /// Shows the Plan sheet for a press the plan holds back.
    func offerPremium(_ premium: PremiumPresenter?, player: PlayerModel?) {
        _ = premium?.gatePlay(of: subject, for: .openRecording, player: player)
    }

    private var subject: PremiumSubject {
        PremiumSubject(recordingID: view.recording.id)
    }
}

/// What a recording row reads from the player, the transfers, the account, the recorder, and the
/// plan. Every recording row builds its content and runs its control through this, so the rows
/// on every screen show and act alike.
@MainActor
struct RecordingRowState: DynamicProperty {
    @Environment(PlayerModel.self) var player: PlayerModel?
    @Environment(RecordingTransferActions.self) var transfers: RecordingTransferActions?
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(RecorderHost.self) private var recorders: RecorderHost?
    @Environment(\.plan) private var plan

    var isOffline: Bool { session?.isOffline ?? false }

    /// The row's content for `view`. `storage` is the account's storage, for a recording the
    /// quota blocked; `sort` picks the date the meta line shows.
    func content(
        for view: RecordingView, uploadLimits: StorageUsage?, tuneNamedAbove: Bool, storage: StorageUsage? = nil,
        sort: RecordingSort?
    ) -> RecordingRowContent {
        let id = view.id
        return RecordingRowContent(
            recording: view.recording, file: view.file, uploadLimits: uploadLimits, tuneTitle: view.tuneTitle,
            tuneNamedAbove: tuneNamedAbove, loaded: player?.holds(.recording, id: id) ?? false,
            downloading: transfers?.isDownloading(id) ?? false,
            downloadFailed: transfers?.failedDownloads.contains(id) ?? false, offline: isOffline,
            playBlocked: recorders?.isCapturing ?? false, storage: storage, sort: sort,
            isLocalOnly: plan?.localOnlyRows.contains(id) ?? false,
            playing: plan.playing.keeping(loadedIn: player), isDevice: session?.isDevice ?? false)
    }

    /// Runs a press on a recording row's play, stop, or download control, and does nothing for
    /// Retry and the plan, which each row handles its own way. Plays through `onPlay` when set,
    /// else on its own as started from `source`.
    static func playStopOrDownload(
        _ tap: RecordingRowContent.Tap, view: RecordingView, player: PlayerModel?, offline: Bool,
        source: ActionSource, onPlay: (() -> Void)? = nil, download: @escaping @MainActor (String) async -> Void
    ) {
        switch tap {
        case .play:
            if let onPlay {
                onPlay()
            } else {
                player?.play(.recording(view.recording, tuneTitle: view.tuneTitle), origin: .row, source: source)
            }
        case .close: player?.close()
        // Refused rather than disabled while offline, so the control keeps its press and its
        // name; Offline in the meta line says why.
        case .download:
            if !offline {
                let id = view.id
                Task { await download(id) }
            }
        case .retry, .premium: break
        }
    }
}

/// While the list selects rows, a row is one element that names the recording, with none of its
/// controls, so VoiceOver's press selects it as a tap does.
private struct SelectingRowAccessibility: ViewModifier {
    let isSelecting: Bool
    let name: String
    let details: [String]

    // The media row is already a containing element, so this modifies that element rather than
    // wrapping it, and the row keeps its identity as the mode turns on and off.
    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: isSelecting ? .ignore : .contain)
            .accessibilityLabel(
                Text(verbatim: MediaRow.accessibilityName(actionLabel: nil, title: name, details: details)),
                isEnabled: isSelecting)
    }
}

/// Words the recording row actions and the recording page's menu show.
public enum RecordingRowActions {
    public static let removeFromTune = "Remove from Tune"
    public static let delete = RowActionText.delete

    /// Opens an imported recording on the site it came from.
    public static func openOn(_ site: String) -> String { "Open on \(site)" }

    /// The page an imported recording opens, when it has a web address. A delete writes
    /// `Vocabulary.tombstoneURL` over the page, and a recording brought back keeps it, as do the
    /// pieces split from it, until an edit replaces it.
    static func originPage(_ recording: Recording) -> URL? {
        guard let text = recording.originURL, text != Vocabulary.tombstoneURL, let url = URL(string: text),
            ["http", "https"].contains(url.scheme?.lowercased())
        else { return nil }
        return url
    }
}

extension MediaRow.SourceLine {
    /// The source of an imported recording with a web page to open; nil for one made here.
    init?(recording: Recording) {
        guard let site = RecordingText.originLabel(recording.origin),
            let page = RecordingRowActions.originPage(recording)
        else { return nil }
        self.init(title: site, url: page)
    }
}

extension View {
    /// Swipe actions and a context menu for a Recordings screen row, which hold Delete and
    /// Select, and none while the row is selecting, when a selected row on the Mac offers the
    /// selection's actions instead. `id` is the recording's, which the selection holds. A tune's
    /// page offers Remove from Tune instead. Delete shows disabled with `deleteDisabledReason`
    /// while it cannot be used. A nil `onSelect` leaves out Select, for rows that cannot be
    /// selected.
    func recordingRowActions(
        id: String, onDelete: @escaping @MainActor () -> Void, deleteDisabledReason: String?, isSelecting: Bool,
        onSelect: (() -> Void)?
    ) -> some View {
        selectableRowActions(id: id, isSelecting: isSelecting, selectionID: id) {
            RowSwipeAction(.delete, disabledReason: deleteDisabledReason, perform: onDelete)
        } menu: {
            RowMenuButton(.delete, disabledReason: deleteDisabledReason, perform: onDelete)
            if let onSelect {
                Divider()
                SelectButton(action: onSelect)
            }
        }
    }

    /// Asks before deleting the recording `deleting` holds, then runs `delete`. Put it on the
    /// row with `deleting` narrowed to that row, so the question points at the row.
    func confirmsRecordingDelete(
        _ deleting: Binding<RecordingView?>, delete: @escaping (RecordingView) -> Void
    ) -> some View {
        self
            .coversShell(deleting.wrappedValue != nil)
            .confirmationDialog(
                RecordingsModel.deleteTitle, item: deleting, titleVisibility: .visible
            ) { view in
                Button(RecordingRowActions.delete, role: .destructive) { delete(view) }
            } message: { view in
                Text(RecordingsModel.deleteMessage(view))
            }
    }
}
