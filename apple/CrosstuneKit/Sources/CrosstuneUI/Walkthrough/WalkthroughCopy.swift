import CrosstuneWidgetData
import Foundation

/// The walkthrough's words.
public enum WalkthroughCopy {
    /// The welcome screen's headline under the mark, before the first page.
    static let welcomeHeadline = "Welcome to Crosstune"

    static let openingHeadline = "All your tunes in one place"
    #if os(macOS)
        static let openingBody = "Crosstune is the tune list in your case, rebuilt for your Mac."
    #else
        static let openingBody = "Crosstune is the tune list in your case, rebuilt for your phone."
    #endif

    static let keyAndTuningHeadline = "Find a tune by key, tuning, and more"
    static let keyAndTuningBody =
        "Each tune keeps its key, mode, type, and the tuning for every instrument you play."

    static let everythingHeadline = "Everything about a tune"
    static let everythingBody =
        "Listen to performances from online services within Crosstune, or add your own recordings. Keep scans, lyrics, and more with each tune."

    static let recordingHeadline = "Record right in Crosstune"
    static let recordingBody =
        "Recordings stay with your tune list, not in a separate app. Each one keeps where you played and who you played with."

    static let practiceHeadline = "Slow it down. Loop the hard part."
    static let practiceBody =
        "Change the speed or the key, loop sections of the tune, and bring one instrument forward."

    /// What VoiceOver reads for each page's illustration, which is one element.
    static let openingIllustration = "A list of tunes"
    static let keyAndTuningIllustration = "The tune list narrowing by key, tuning, and status"
    static let everythingIllustration = "A tune with its links, a recording, a scan, and lyrics"
    static let recordingIllustration = "A new recording saved with its place, its players, and its tune"
    static let practiceIllustration = "A recording slowed down, raised in pitch, and looping its B part"

    /// The tune card's recording row and tiles.
    static let yourRecording = "Your recording"
    static let scan = "Scan"
    static let scanDetail = "Written music"
    static let lyrics = "Lyrics"
    static let lyricsDetail = "Verses and chorus"

    /// The practice player's pitch change of `count`, signed as `+2 semitones` or `-2 semitones`,
    /// or `0 semitones` at rest.
    static func semitonesRaised(by count: Int) -> String {
        "\(PitchPanel.signed(count)) semitones"
    }

    /// The filter chips drawn over the sample list, at rest. Once on, a chip names its filter.
    static let keyChip = "Key"
    static let tuningChip = "Tuning"
    static let statusChip = "Status"
    static let typeChip = "Type"

    static let skip = "Skip"
    static let signIn = "Sign in"
    static let continueLabel = "Continue"
    static let back = "Back"
    static let alsoIn = "Also in Crosstune"
    static let start = "Start"
    static let noAccountNeeded =
        "No account needed. Add one anytime to sync your devices and use Crosstune on the web."

    /// One row of the start screen's feature list.
    struct Feature: Equatable, Sendable {
        let title: String
        let line: String
        /// The SF Symbol beside the title.
        let symbol: String
    }

    /// The tuner's line on the start page's feature list.
    static let tunerLine = "Tune up without leaving the app."

    /// Where the page dots stand, as VoiceOver reads them.
    static func pagePosition(_ page: WalkthroughPage) -> String {
        "Page \(page.rawValue + 1) of \(WalkthroughPage.allCases.count)"
    }

    static let features: [Feature] = [
        Feature(title: TunerLabels.title, line: tunerLine, symbol: "tuningfork"),
        Feature(
            title: Destination.lists.title, line: "Make lists of your tunes and play them like a playlist.",
            symbol: "music.note.list"),
        Feature(
            title: "Every device",
            line: "With an account, your tunes sync to iPhone, iPad, Mac, and the web.",
            symbol: "laptopcomputer.and.iphone"),
        Feature(
            title: "Works offline",
            line:
                "Take it to a festival with no signal. With an account, your changes sync when you are back online.",
            symbol: "wifi.slash"),
        Feature(
            title: "Share from any app",
            line: "Send a link from YouTube or Spotify straight to a tune.", symbol: "square.and.arrow.up"),
        Feature(
            title: "Import and export",
            line: "Bring in your tune list and your recordings. Export everything anytime.",
            symbol: "arrow.up.arrow.down"),
    ]
}
