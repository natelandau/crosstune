/// A destination the musician opened, sent as PostHog's screen event.
public enum Screen: String, CaseIterable, Sendable {
    case welcome
    case catalog
    case tune
    case lists
    case list
    case recordings
    case recordingsMap = "recordings_map"
    case recording
    case findRecordings = "find_recordings"
    case settings
    case stats
    case tuner
}

/// Where an action started, for a feature with more than one way in.
public enum ActionSource: String, CaseIterable, Sendable {
    case catalog
    case tune
    case list
    case recordings
    /// A recording's own screen.
    case recording
    /// The player: its bar, the Mac player, and its badges.
    case player
    /// A control that is present on every screen.
    case anyScreen = "any_screen"
    case search
    /// A menu command or keyboard shortcut.
    case command
    case share
    /// A Home screen, lock screen, or StandBy widget.
    case widget
    /// The stats page, such as a recording opened from a highlight.
    case stats
    case recordingsMap = "recordings_map"
}

/// Where the tune import was opened.
public enum ImportEntry: String, CaseIterable, Sendable {
    case settings
    case emptyCatalog = "empty_catalog"
}

/// Where the person chose to import tunes from.
public enum ImportSourceKind: String, CaseIterable, Sendable {
    case photo
    case googleSheets = "google_sheets"
    /// Pasted text, also when it holds a link to a playlist.
    case paste
    case playlist
    case file
}

/// What turned the source into tunes.
public enum ImportReader: String, CaseIterable, Sendable {
    /// The rules for a list, on this device.
    case plain
    /// The columns of a table.
    case table
    case ai
    case playlist
    /// The lookup of links, for a list that holds nothing else.
    case links
}

/// Why nothing could be read from a source.
public enum ImportReadFailure: String, CaseIterable, Sendable {
    case offline
    case refused
    case timedOut = "timed_out"
    case notConfigured = "not_configured"
    case freeLimit = "free_limit"
    case dailyLimit = "daily_limit"
    case monthlyLimit = "monthly_limit"
    case privatePlaylist = "private_playlist"
    case unreadableFile = "unreadable_file"
    case other
}

/// What the person was asked to let AI read.
public enum AIReadingKind: String, CaseIterable, Sendable {
    case photos
    case text
}

/// Where an import put its tunes.
public enum ImportList: String, CaseIterable, Sendable {
    case none
    case new
    case existing
}

/// Where a recording came from: the microphone, an imported file, or an archive save.
public enum RecordingOrigin: String, CaseIterable, Sendable {
    case recorded
    case imported
    case archive
}

/// How a recording's location was chosen: typed into search, picked from a suggestion, from the
/// places near the recording, from the saved locations, from the device's current location, or
/// from a pin placed on the map.
public enum LocationMethod: String, CaseIterable, Sendable {
    case search
    case suggestion
    case nearby
    case saved
    case currentLocation = "current_location"
    case pin
}

/// The arrangement the recording page opened in.
public enum RecordingPageLayout: String, CaseIterable, Sendable {
    case details
    /// The Listen tab, sent under its earlier name so reports keep one series.
    case listen = "practice"
    case wide
}

/// How a saved location came to be: from the places near a recording, a search result, or a name
/// typed for the recording's own point.
public enum SavedLocationMethod: String, CaseIterable, Sendable {
    case nearby
    case search
    case custom
}

/// What played: a recording, by its origin, or a link to someone else's.
public enum PlaybackKind: String, CaseIterable, Sendable {
    case recorded
    case imported
    case archive
    case link

    public init(_ origin: RecordingOrigin) {
        self =
            switch origin {
            case .recorded: .recorded
            case .imported: .imported
            case .archive: .archive
            }
    }
}

/// Whether a play was on its own, one track of a list played through, or one of a tune's recordings.
public enum PlaybackQueue: String, CaseIterable, Sendable {
    case single
    case playlist
    case tune
}

/// What started a play.
public enum PlaybackTrigger: String, CaseIterable, Sendable {
    case chosen
    case autoAdvance = "auto_advance"
    /// Next.
    case skip
    case previous
}

/// What ended a play.
public enum PlaybackEnd: String, CaseIterable, Sendable {
    case finished
    case skipped
    case paused
    case closed
}

/// A list's repeat setting.
public enum RepeatMode: String, CaseIterable, Sendable {
    case off
    case list
    case tune
}

/// Where a recording was filed from.
public enum FiledFrom: String, CaseIterable, Sendable {
    case unfiled
    case otherTune = "other_tune"
}

/// The order the catalog was put in.
public enum CatalogSort: String, CaseIterable, Sendable {
    case title
    case added
    case modified
    case played
}

/// What a bulk edit did to the selected tunes.
public enum BulkAction: String, CaseIterable, Sendable {
    case status
    case edit
    case archive
    case delete
}

/// Why an upload or a sync failed, never the error's own text.
public enum FailureReason: String, CaseIterable, Sendable {
    case network
    case storageFull = "storage_full"
    case authExpired = "auth_expired"
    case serverError = "server_error"
    case other
}

/// The archive a recording was saved from.
public enum ArchiveSource: String, CaseIterable, Sendable {
    case slipperyHill = "slippery_hill"
}

/// The service a link points at, one per provider the API knows.
public enum LinkService: String, CaseIterable, Sendable {
    case youtube
    case spotify
    case appleMusic = "apple_music"
    case bandcamp
    case soundcloud
    case tidal
    case internetArchive = "internet_archive"
    case slipperyHill = "slippery_hill"
    case other
}

/// How a link was added: pasted, or picked from Find recordings.
public enum LinkVia: String, CaseIterable, Sendable {
    case paste
    case find
    case share
}

/// How audio files came in.
public enum AudioImportVia: String, CaseIterable, Sendable {
    case files
    case share
}

/// How a scan came in.
public enum ScanVia: String, CaseIterable, Sendable {
    case camera
    case documentScanner = "document_scanner"
    case photoLibrary = "photo_library"
    case file
}

/// What the data export produced.
public enum ExportFormat: String, CaseIterable, Sendable {
    case zip
}

/// How recordings left the app: a share sheet, a save panel, or a browser download.
public enum RecordingExportMethod: String, CaseIterable, Sendable {
    case share
    case save
    case download
}

/// The container of an imported audio file.
public enum AudioFormat: String, CaseIterable, Sendable {
    case m4a
    case mp3
    case wav
    case aiff
    case flac
    case other

    public init(pathExtension: String) {
        self =
            switch pathExtension.lowercased() {
            case "m4a": .m4a
            case "mp3": .mp3
            case "wav": .wav
            case "aif", "aiff": .aiff
            case "flac": .flac
            default: .other
            }
    }
}

/// A tune field by name only, never its value. A tuning or a capo is one field whatever the
/// instrument.
public enum TuneField: String, CaseIterable, Sendable {
    case title
    case alternateTitles = "alternate_titles"
    case status
    case key
    case mode
    case tuning
    case capo
    case genre
    case tuneType = "tune_type"
    case timeSignature = "time_signature"
    case partStructure = "part_structure"
    case composer
    case isCrooked = "is_crooked"
    case lyrics
    case notes
    case learnedFrom = "learned_from"
    case learnedOn = "learned_on"
}

/// A recording detail field by name only, never its value.
public enum RecordingDetailField: String, CaseIterable, Sendable {
    case players
    case source
    case sourceLink = "source_link"
    case key
    case tunings
}

/// Whether a rename changed a name on one item or on every item that holds it.
public enum NameRenameScope: String, CaseIterable, Sendable {
    case here
    case everywhere
}

/// The list of names a renamed name belongs to.
public enum NameListField: String, CaseIterable, Sendable {
    case players
    case learnedFrom = "learned_from"
    case composer
}

/// The kind of filter the catalog applied, never the value it filters on. A tuning is one kind
/// whatever the instrument.
public enum CatalogFilterKind: String, CaseIterable, Sendable {
    case status
    case key
    case tuneType = "tune_type"
    case mode
    case tuning
    case genre
    case timeSignature = "time_signature"
    case composer
    case learnedFrom = "learned_from"
    case archived
    case missing
}

/// An assistive feature the device has on.
public enum AssistiveTechnology: String, CaseIterable, Sendable {
    case voiceover
    case switchControl = "switch_control"
    case largeText = "large_text"
    case reduceMotion = "reduce_motion"
    case boldText = "bold_text"
}

/// What the Plan sheet or overlay showed for.
public enum PremiumReason: String, CaseIterable, Sendable {
    case recordings
    case scans
    case plan
    case aiReads = "ai_reads"
}

/// The action the plan held back, or the press that opened the Plan sheet.
public enum PremiumAction: String, CaseIterable, Sendable {
    case record
    case importAudio = "import_audio"
    case saveArchiveRecording = "save_archive_recording"
    case openRecording = "open_recording"
    case retryRecording = "retry_recording"
    case viewPlan = "view_plan"
}

/// The billing period of a Premium purchase.
public enum PurchasePeriod: String, CaseIterable, Sendable {
    case annual
    case monthly
}

/// Why a Premium purchase did not complete.
public enum PurchaseFailure: String, CaseIterable, Sendable {
    case cancelled
    case error
    case pending
}

/// What a restore of App Store purchases found.
public enum RestoreOutcome: String, CaseIterable, Sendable {
    case restored
    case nothing
    case otherAccount = "other_account"
    case error
}

/// Where the offer to create an account appeared.
public enum AccountOfferPlace: String, CaseIterable, Sendable {
    case welcome
    case signedOut = "signed_out"
    case catalog
    case recordings
    case recordingsOnDevice = "recordings_on_device"
    case saveArchiveRecording = "save_archive_recording"
    case purchase
    case settings
}

/// A page of the first-run walkthrough, in the order it shows.
public enum WalkthroughPageName: String, CaseIterable, Sendable {
    case catalog
    case keyAndTuning = "key_and_tuning"
    case tune
    case recording
    case practice
    case start
}

/// A one-time tip on iPhone and iPad, named by what it teaches.
public enum AppTipName: String, CaseIterable, Sendable {
    /// Editing and archiving a tune from the list.
    case tuneActions = "tune_actions"
    /// Changing the order of a list's tunes.
    case listOrder = "list_order"
    /// Making a loop on a recording.
    case loops
    /// Finding archived tunes, which the catalog hides.
    case archivedTunes = "archived_tunes"
    /// Changing status, type, and tunings from the buttons under a tune's title.
    case tuneDetails = "tune_details"
    /// The actions on each recording and link on a tune page.
    case recordingActions = "recording_actions"
}

/// How a person answered the offer to create an account.
public enum AccountOfferAnswer: String, CaseIterable, Sendable {
    case create
    /// Signing in to an existing account instead of creating one.
    case signIn = "sign_in"
    case notNow = "not_now"
    case dismissed
}

/// How the full player opened.
public enum PlayerPresentation: String, CaseIterable, Sendable {
    case sheet
    case panel
}

/// Why a list's queue ended.
public enum QueueEnd: String, CaseIterable, Sendable {
    case finished
    case closed
    case replaced
}
