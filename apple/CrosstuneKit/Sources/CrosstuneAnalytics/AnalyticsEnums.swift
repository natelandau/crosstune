/// A destination the musician opened, sent as PostHog's screen event.
public enum Screen: String, CaseIterable, Sendable {
    case welcome
    case catalog
    case tune
    case lists
    case list
    case recordings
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
    case recordingsList = "recordings_list"
    /// A recording's own screen.
    case recordingScreen = "recording_screen"
    case dock
    case searchOffer = "search_offer"
    case menu
    case share
    /// A Home screen, lock screen, or StandBy widget.
    case widget
}

/// Where the tune import was opened.
public enum ImportEntry: String, CaseIterable, Sendable {
    case settings
    case emptyCatalog = "empty_catalog"
}

/// Which reader turned the pasted text into tunes.
public enum ImportReader: String, CaseIterable, Sendable {
    case plain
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
    case slipperyHill = "slippery_hill"
}

/// How a recording's place was chosen: typed into search, picked from a suggestion, from the
/// places near the recording, from the saved locations, from the device's current location, or
/// from a pin placed on the map.
public enum PlaceMethod: String, CaseIterable, Sendable {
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
    case practice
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
    case slipperyHill = "slippery_hill"
    case link

    public init(_ origin: RecordingOrigin) {
        self =
            switch origin {
            case .recorded: .recorded
            case .imported: .imported
            case .slipperyHill: .slipperyHill
            }
    }
}

/// Whether a play was on its own or was one track of a list played through.
public enum PlaybackQueue: String, CaseIterable, Sendable {
    case single
    case playlist
}

/// What started a play.
public enum PlaybackTrigger: String, CaseIterable, Sendable {
    case tap
    case autoAdvance = "auto_advance"
    case skip
}

/// What ended a play.
public enum PlaybackEnd: String, CaseIterable, Sendable {
    case finished
    case skipped
    case paused
    case closed
}

/// A list's repeat setting as its play started.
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
    case picker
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
}

/// The control a free account tapped that opened the Plan sheet.
public enum PremiumEntry: String, CaseIterable, Sendable {
    case record
    case upload
    case addToRecordings = "add_to_recordings"
    case recordingRow = "recording_row"
    case recordingPage = "recording_page"
    case recordingsLine = "recordings_line"
    case scan
    case addScan = "add_scan"
    case planGroup = "plan_group"
    case linkRecordings = "link_recordings"
    case share
    case recordingSaved = "recording_saved"
}

/// How the Plan sheet showed: a sheet that closes, or an overlay on the page of a recording that the
/// plan holds back.
public enum PremiumPresentation: String, CaseIterable, Sendable {
    case sheet
    case overlay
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

/// How a person chose to sign up on the welcome screens.
public enum SignUpMethod: String, CaseIterable, Sendable {
    case apple
    case google
    case email
}

/// A slide of the welcome carousel.
public enum WelcomeSlideName: String, CaseIterable, Sendable {
    case intro
    case catalog
    case record
    case practice
    case listen
    case tuner
}

/// Where the offer to create an account appeared.
public enum AccountOfferPlace: String, CaseIterable, Sendable {
    case welcome
    case catalogRow = "catalog_row"
    case recordingsCount = "recordings_count"
    case afterPurchase = "after_purchase"
    case recordingsReminder = "recordings_reminder"
    case saveAudio = "save_audio"
    case settings
}

/// How a person answered the offer to create an account.
public enum AccountOfferAnswer: String, CaseIterable, Sendable {
    case create
    case notNow = "not_now"
    case dismissed
}
