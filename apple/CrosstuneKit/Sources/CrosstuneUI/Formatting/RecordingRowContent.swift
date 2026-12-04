import CrosstuneStore
import CrosstuneWidgetData
import Foundation

/// Everything a recording's row shows, worked out from the recording, its local file, and
/// whether the player holds it. A press on the row opens the recording's page; ``tap`` is what
/// its action slot does.
public struct RecordingRowContent: Hashable, Sendable {
    public static let download = "Download"
    public static let retryUploading = "Retry uploading"

    /// What a press on the row's action slot does.
    public enum Tap: Hashable, Sendable {
        case play
        case close
        case download
        /// A stuck row with nothing to play retries.
        case retry(RecordingText.Retry)
        /// The plan holds the recording back, so the slot's play shows the Plan sheet.
        case premium
    }

    public let glyph: MediaGlyph
    public let title: String
    /// Whether the title is the app's own date wording, not a name.
    public let titleIsDate: Bool
    /// The second line's parts joined with middle dots.
    public let meta: String
    /// Whether the second line wraps rather than holding to one line, for a status too long to cut.
    public let metaWraps: Bool
    /// What the action slot is doing or would do, spoken before the title: "Play", "Downloading".
    public let actionLabel: String?
    /// What a press on the action slot does, or nil when the slot is inert.
    public let tap: Tap?
    public let control: RecordingText.Control
    public let retry: RecordingText.Retry?
    /// Retry's spoken name, "Retry uploading Jam", or nil when the row is not stuck.
    public let retryName: String?
    /// The red third line: why a stuck upload was refused, or that the last download this row
    /// asked for fetched nothing.
    public let error: String?
    /// Reads dimmed: a download that cannot start offline, a play while a recording is recorded,
    /// or a play the plan holds back, each of which keeps its name and slot.
    public let isDimmed: Bool
    /// What VoiceOver says after the row's lines while the plan holds the recording back, downloaded
    /// or not. Nothing shows it.
    public let lockedLabel: String?
    /// Why a dimmed play does nothing, under the second line.
    public let notice: String?

    /// Whether a row offering `control` is disabled while a recording is under way: only a play does.
    nonisolated static func blocksPlay(_ control: RecordingText.Control) -> Bool {
        control == .play
    }

    /// Whether a recording's row would say Stop recording to play while a recording is under way.
    nonisolated static func blocksPlay(
        _ recording: Recording, file: RecordingFile?, loaded: Bool, downloading: Bool
    ) -> Bool {
        blocksPlay(RecordingText.control(recording, file: file, loaded: loaded, downloading: downloading))
    }

    public init(
        recording: Recording, file: RecordingFile?, uploadLimits: StorageUsage?, tuneTitle: String?,
        tuneNamedAbove: Bool = false, loaded: Bool = false, downloading: Bool = false, downloadFailed: Bool = false,
        offline: Bool = false, playBlocked: Bool = false, storage: StorageUsage? = nil, sort: RecordingSort? = nil,
        isLocalOnly: Bool = false, playing: PlayingRecordings = .unknown, isDevice: Bool = false,
        locale: Locale = .current, timeZone: TimeZone = .current
    ) {
        let title = RecordingText.title(
            recording, tuneTitle: tuneTitle, tuneNamedAbove: tuneNamedAbove, locale: locale, timeZone: timeZone)
        self.title = title
        titleIsDate = RecordingText.titleIsDate(recording, tuneTitle: tuneTitle, tuneNamedAbove: tuneNamedAbove)
        control = RecordingText.control(recording, file: file, loaded: loaded, downloading: downloading)
        let offlineDownload = control == .download && offline
        let isHeldBack = playing.holdsBack(recording.id)
        let metaParts = RecordingText.meta(
            recording, file: file, splits: playing.canSplit, storage: storage, uploadLimits: uploadLimits,
            offline: offlineDownload,
            dateInTitle: titleIsDate,
            // A row stays local-only until the next push, but a plan with no limit sends the recording on it.
            sort: sort, isLocalOnly: isLocalOnly && playing.limit != nil, isHeldBack: isHeldBack, isDevice: isDevice,
            locale: locale, timeZone: timeZone
        )
        meta = metaParts.joined(separator: " · ")
        metaWraps = metaParts.contains(RecordingText.waitsForRoom)
        let blockedPlay = playBlocked && Self.blocksPlay(control)
        notice = blockedPlay ? MediaText.stopRecordingToPlay : nil
        retry = RecordingText.retry(recording, file: file)
        let retryActionLabel: String? =
            switch retry {
            case .upload: Self.retryUploading
            case .transcode: MediaText.retry
            case nil: nil
            }
        retryName = retryActionLabel.map { "\($0) \(title)" }
        // A failed download matters only while the row still offers one: audio fetched since,
        // by the download pass or a play, has answered it.
        error =
            (retry == .upload ? file?.error : nil)
            ?? (downloadFailed && control == .download ? RecordingText.downloadFailed : nil)
        // A held-back recording cannot be loaded from this row, so its slot is a play that shows
        // the Plan sheet.
        lockedLabel = isHeldBack ? RecordingLabels.locked : nil
        let gated = isHeldBack && control == .play
        let shownActionLabel: String?
        let shown: Tap?
        switch control {
        case .play: (glyph, shownActionLabel, shown) = (.play, MediaText.play, .play)
        case .close: (glyph, shownActionLabel, shown) = (.stop, MediaText.closePlayer, .close)
        case .download: (glyph, shownActionLabel, shown) = (.download, Self.download, .download)
        case .downloading: (glyph, shownActionLabel, shown) = (.downloading, RecordingText.downloading, nil)
        case .none:
            if let retry {
                (glyph, shownActionLabel, shown) = (.attention, retryActionLabel, .retry(retry))
            } else {
                (glyph, shownActionLabel, shown) = (.waiting, nil, nil)
            }
        }
        isDimmed = offlineDownload || blockedPlay || gated
        tap = gated ? .premium : shown
        actionLabel = gated ? MediaText.play : shownActionLabel
    }
}
