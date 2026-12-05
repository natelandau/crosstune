import CrosstuneRecordingActivity
import CrosstuneShare
import CrosstuneStore
import CrosstuneSync
import CrosstuneVocabulary
import CrosstuneWidgetData
import Foundation

/// How a recording reads in its row: title, metadata, and what its leading control does.
public enum RecordingText {
    public static let recording = RecordingActivityText.recording
    public static let waitingToUpload = "Waiting to upload"
    public static let uploading = "Uploading"
    public static let storageFull = "Storage full"
    public static let uploadFailed = "Upload failed"
    public static let downloading = "Downloading"
    public static let downloadFailed = "Couldn't download"
    public static let processing = "Processing"
    public static let processFailed = "Couldn't process"
    /// A recording too long to upload until it is split.
    public static let mustSplit = "Too long to upload. Split it into shorter recordings."
    /// A recording too long to upload on a free plan, which cannot be split.
    public static let mustSplitFree = "Too long to upload. It stays on this device, and you can export it."
    public static let splitFailed = "The piece could not be split."
    /// A recording the server refused for the free plan, which waits here until there is room or the account subscribes.
    public static let waitsForRoom = "On this device only. Syncs when there is room or you subscribe."
    /// A recording the free plan holds back, which does not play.
    public static let overFreeLimit = "Over the free limit"

    /// Whether a tune page's recordings line shows the rows below it, spoken as its value.
    nonisolated public static let recordingsLineExpanded = "Expanded"
    nonisolated public static let recordingsLineCollapsed = "Collapsed"

    /// What the row's leading control does.
    public enum Control: Equatable, Sendable {
        case play
        case close
        case download
        case downloading
        case none
    }

    /// Which retry a stuck recording needs.
    public enum Retry: Equatable, Sendable {
        case upload
        case transcode
    }

    /// `RecordingActivityText.duration(of:)`, or nil when the length is unknown.
    public static func duration(milliseconds: Int64?) -> String? {
        milliseconds.map(RecordingActivityText.duration(of:))
    }

    /// How many times in a row an upload has failed, as `2 failed tries`.
    public static func failedTries(_ count: Int) -> String {
        "\(count) failed \(count == 1 ? "try" : "tries")"
    }

    /// When the music was played, worded only as far as its precision knows. A recording reads as a
    /// medium date and short time in `timeZone`.
    public static func recordedDate(
        _ at: Timestamp, precision: RecordingPrecision, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        RecordingDayText.recordedDate(at.date, precision: precision, locale: locale, timeZone: timeZone)
    }

    /// The day a recording was added, in `timeZone` since `addedAt` is an exact instant.
    public static func addedDay(_ at: Timestamp, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        RecordingDayText.addedDay(at.date, locale: locale, timeZone: timeZone)
    }

    /// `Added <day>`.
    public static func added(_ at: Timestamp, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        "Added \(addedDay(at, locale: locale, timeZone: timeZone))"
    }

    /// The recorded date, or nil when it is unknown or its precision is one this build predates.
    private static func knownRecordedDateText(
        _ recording: Recording, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String? {
        recording.knownRecordedDate.map {
            recordedDate($0.at, precision: $0.precision, locale: locale, timeZone: timeZone)
        }
    }

    /// The recorded date when known, else when the recording was added.
    public static func date(
        _ recording: Recording, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        knownRecordedDateText(recording, locale: locale, timeZone: timeZone)
            ?? added(recording.addedAt, locale: locale, timeZone: timeZone)
    }

    /// The most specific name available: the recording's label, then its tune's title, then when
    /// it was played, else the day it was added. Under a heading that already names the tune, the
    /// tune is skipped.
    public static func title(
        _ recording: Recording, tuneTitle: String?, tuneNamedAbove: Bool = false, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        if let label = recording.label { return label }
        if !tuneNamedAbove, let tuneTitle { return tuneTitle }
        let date =
            knownRecordedDateText(recording, locale: locale, timeZone: timeZone)
            ?? addedDay(recording.addedAt, locale: locale, timeZone: timeZone)
        return "\(Self.recording), \(date)"
    }

    /// True when `title` falls through to the date, which the second line then leaves out.
    public static func titleIsDate(_ recording: Recording, tuneTitle: String?, tuneNamedAbove: Bool = false) -> Bool {
        recording.label == nil && (tuneNamedAbove || tuneTitle == nil)
    }

    /// What to tell the musician about a recording that is not simply playable. Nil when it is.
    /// `uploadLimits` are the server's per-file upload caps, nil when unknown. `splits` is whether the
    /// plan can split a recording.
    public static func fileState(
        _ recording: Recording, file: RecordingFile?, splits: Bool, uploadLimits: StorageUsage? = nil
    ) -> String? {
        // An import has no file to upload: until the server answers, it is already being fetched.
        if recording.source == "import", recording.state == "pending_upload", file == nil { return processing }
        if RecordingLimits.mustSplitToUpload(recording, file: file, uploadLimits: uploadLimits) {
            return splits ? mustSplit : mustSplitFree
        }
        switch file?.localState {
        case .capturing: return Self.recording
        case .captured: return waitingToUpload
        case .uploading: return uploading
        case .blockedQuota: return storageFull
        case .failedUpload: return uploadFailed
        case .downloading: return downloading
        case .uploaded, .downloaded, nil: break
        }
        if recording.splitFromID != nil, recording.state == "failed" { return splitFailed }
        switch recording.state {
        case "uploaded", "processing": return processing
        case "failed": return processFailed
        default: return nil
        }
    }

    /// The parts of the row's second line, in order, for joining with middle dots. A recording
    /// that needs nothing shows a date in place of a status, unless `dateInTitle` says its title
    /// already shows the same one. Under Date added the date is when the recording was added;
    /// under every other sort, or none, it is when it was played. `offline` marks a download that
    /// cannot start, and replaces the status. An `isLocalOnly` recording, which waits for room or for
    /// Premium, says so in place of its status, unless it is too long to upload on any plan. The
    /// file's own length is shown until the server reports the recording's. An `isHeldBack`
    /// recording says so after its length. With no account (`isDevice`) a recording has nowhere to
    /// upload to, so one waiting to upload shows its length alone.
    public static func meta(
        _ recording: Recording, file: RecordingFile?, splits: Bool, storage: StorageUsage? = nil,
        uploadLimits: StorageUsage? = nil, offline: Bool = false,
        dateInTitle: Bool = false, sort: RecordingSort? = nil, isLocalOnly: Bool = false,
        isHeldBack: Bool = false, isDevice: Bool = false,
        locale: Locale = .current, timeZone: TimeZone = .current
    ) -> [String] {
        let length = duration(milliseconds: recording.durationMs ?? file?.localDurationMs)
        let held = isHeldBack ? overFreeLimit : nil
        if offline { return [length, held, SyncStatus.offlineLabel].compactMap { $0 } }
        let mustSplit = RecordingLimits.mustSplitToUpload(recording, file: file, uploadLimits: uploadLimits)
        if isLocalOnly, !mustSplit { return [length, held, Self.waitsForRoom].compactMap { $0 } }
        // The title's date is the recorded one when known, so under Date added it differs and stays.
        let titleShowsSameDate = dateInTitle && (sort != .added || recording.knownRecordedDate == nil)
        let date: String? =
            if titleShowsSameDate {
                nil
            } else if sort == .added {
                added(recording.addedAt, locale: locale, timeZone: timeZone)
            } else {
                Self.date(recording, locale: locale, timeZone: timeZone)
            }
        let status = fileState(recording, file: file, splits: splits, uploadLimits: uploadLimits) ?? date
        if isDevice, status == waitingToUpload { return [length, held].compactMap { $0 } }
        let waiting = file?.localState == .captured || file?.localState == .uploading
        let attempts = file?.uploadAttempts ?? 0
        let tries = waiting && attempts > 0 ? failedTries(attempts) : nil
        let used = file?.localState == .blockedQuota ? storage.map(storageUsed) : nil
        return [length, held, status, tries, used].compactMap { $0 }
    }

    /// The account's storage usage as `48.2 MB of 1 GB used`, or `48.2 MB used` with no quota.
    public static func storageUsed(_ usage: StorageUsage) -> String {
        let used = ByteText.bytes(Int64(usage.usedBytes))
        guard usage.quotaBytes > 0 else { return "\(used) used" }
        return "\(used) of \(ByteText.bytes(Int64(usage.quotaBytes))) used"
    }

    /// The origin of a recording made on a device of the account's own.
    public static let ownOrigin = "own"

    /// The site an imported recording came from, nil for one made here. A site this build
    /// predates reads as a plain link, as a link from it does.
    public static func originLabel(_ origin: String) -> String? {
        origin == ownOrigin ? nil : LinkText.providerLabel(origin)
    }

    /// Whether this device holds audio it can play. A capture still being written is not
    /// playable yet.
    public static func holdsAudio(_ file: RecordingFile?) -> Bool {
        guard let file, file.fileName != nil else { return false }
        return file.localState != .capturing && file.localState != .downloading
    }

    /// The recordings a list can play now: those with audio on this device, and while online
    /// those whose server copy is ready. A list never waits on a download it cannot start.
    public static func playlistCapable(
        _ recordings: [Recording], files: [String: RecordingFile], online: Bool
    ) -> [Recording] {
        recordings.filter { holdsAudio(files[$0.id]) || (online && $0.state == "ready") }
    }

    /// Which control the row shows. Close beats play for a loaded item even after its audio is
    /// gone; play needs audio on this device; download belongs to the server's ready copy.
    public static func control(_ recording: Recording, file: RecordingFile?, loaded: Bool, downloading: Bool)
        -> Control
    {
        if loaded { return .close }
        if holdsAudio(file) { return .play }
        // Without a ready copy on the server there is nothing to fetch, so a stale downloading
        // state stops short of the spinner and leaves the row free to offer Retry.
        guard recording.state == "ready" else { return .none }
        return downloading || file?.localState == .downloading ? .downloading : .download
    }

    /// Which retry a stuck row needs, or nil when it is not stuck. An upload is stuck once it is
    /// refused, or while the transfer loop keeps failing to send it.
    public static func retry(_ recording: Recording, file: RecordingFile?) -> Retry? {
        if file?.localState == .failedUpload { return .upload }
        if file?.localState == .captured, (file?.uploadAttempts ?? 0) > 0 { return .upload }
        if recording.state == "failed" { return .transcode }
        return nil
    }
}
