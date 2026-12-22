import CrosstuneCommands
import CrosstuneDesign
import CrosstuneRecordingActivity
import CrosstuneVocabulary

/// One tune in the walkthrough's sample list. `status` is a `Vocabulary.statuses` value, the form
/// `StatusGlyph` and `StatusStyle` take, and `mode` a `Vocabulary.modeAbbreviations` key, so the
/// row draws them as the catalog's rows do.
struct SampleTune: Equatable, Sendable {
    let name: String
    let key: String
    var mode = "major"
    let status: String
    let violinTuning: String?
}

/// How far the filter chips have narrowed the sample list, one chip per step.
enum FilterStep: Int, CaseIterable, Sendable {
    case all, keyD, violinADAE, learning
}

/// Where the filter illustration stands at a step of its timeline: how far the list has
/// narrowed, and whether the one tune left has grown into the card. Pure, so the beats a step
/// shows need no view to check.
struct FilterProgress: Equatable, Sendable {
    let filter: FilterStep
    let showsCard: Bool

    /// One filter turns on per step, and the step after the last filter grows the card.
    init(timelineStep: Int) {
        let lastFilter = FilterStep.allCases.count - 1
        filter = FilterStep.allCases[min(max(timelineStep, 0), lastFilter)]
        showsCard = timelineStep > lastFilter
    }
}

/// One filter the sample chips turn on: which tunes it keeps, and how its chip reads once on.
/// The rule and the label come from one value, so they cannot disagree.
enum SampleFilter: Equatable, Sendable {
    case key(String)
    case violinTuning(String)
    case status(String)

    func keeps(_ tune: SampleTune) -> Bool {
        switch self {
        case .key(let key): tune.key == key
        case .violinTuning(let tuning): tune.violinTuning == tuning
        case .status(let status): tune.status == status
        }
    }

    var label: String {
        switch self {
        case .key(let key): "\(WalkthroughCopy.keyChip): \(key)"
        case .violinTuning(let tuning): withInstrumentName(tuning, instrument: "violin", played: ["violin"])
        case .status(let status): StatusStyle.label(status)
        }
    }
}

/// A filter chip drawn over the sample list: its label at rest, and its filter once on.
struct SampleFilterChip: Equatable, Sendable {
    let label: String
    /// The filter the chip turns on, or nil for a chip that stays at rest.
    let filter: SampleFilter?
    /// The step that turns the chip on, or nil for a chip that stays at rest.
    let turnsOnAt: FilterStep?

    func isOn(at step: FilterStep) -> Bool {
        turnsOnAt.map { step.rawValue >= $0.rawValue } ?? false
    }

    func label(at step: FilterStep) -> String {
        guard isOn(at: step), let filter else { return label }
        return filter.label
    }
}

/// A linked performance on the followed tune's card. `provider` is a `Vocabulary.providerLabels`
/// key, so the row names the service as a tune page's link row does.
struct SampleLink: Equatable, Sendable {
    let title: String
    let provider: String
    let milliseconds: Int64

    var service: String { LinkText.providerLabel(provider) }
    var length: String { RecordingActivityText.duration(of: milliseconds) }
}

/// The musician's own recording on the followed tune's card.
struct SampleRecording: Equatable, Sendable {
    let title: String
    let day: String
    let milliseconds: Int64

    /// The second line: whose recording it is and the day, joined as a recording row joins its parts.
    var meta: String { [WalkthroughCopy.yourRecording, day].joined(separator: " · ") }
    var length: String { RecordingActivityText.duration(of: milliseconds) }
}

/// The recording illustration's two phases: the recorder, ready and then recording, and then
/// the saved recording.
enum RecordingPhase: Equatable, Sendable {
    case ready, recording, saved
}

/// Where the recording illustration stands at a step of its timeline: the recorder's phase, and
/// whether the saved recording has its tune linked. Pure, so the beats a step shows need no view
/// to check.
struct RecordingProgress: Equatable, Sendable {
    let phase: RecordingPhase
    let isTuneLinked: Bool

    /// Step 1 starts recording, step 2 saves it, and step 3 links its tune.
    init(timelineStep: Int) {
        phase =
            switch timelineStep {
            case ...0: .ready
            case 1: .recording
            default: .saved
            }
        isTuneLinked = timelineStep >= 3
    }
}

/// One player on the sample recording: the name its chip shows and the initials in its disc.
struct SamplePlayer: Equatable, Sendable {
    let name: String
    let initials: String
}

/// The recording the walkthrough makes: where and when, who played, and its levels.
enum SampleNewRecording {
    static let title = "Recording 1"
    static let place = "Floyd, Virginia"
    static let time = "Today · 8:14 PM"
    static let players = [SamplePlayer(name: "Ruth", initials: "RM"), SamplePlayer(name: "Sam", initials: "SB")]

    /// How long the recorder runs: from the timeline's start of recording to its stop.
    static var length: Duration {
        let steps = WalkthroughTimeline.recording.steps
        return steps[1] - steps[0]
    }

    /// The recording's length as its row shows it.
    static var lengthText: String {
        RecordingActivityText.duration(of: length.milliseconds)
    }

    /// The input levels the live waveform draws in turn, repeated, and the saved row draws once.
    static let levels: [Float] = [
        0.08, 0.14, 0.22, 0.18, 0.30, 0.26, 0.12, 0.20, 0.34, 0.28, 0.16, 0.24, 0.30, 0.20, 0.10, 0.18, 0.26,
        0.32, 0.22, 0.14, 0.28, 0.34, 0.24, 0.18, 0.30, 0.22, 0.12, 0.26, 0.32, 0.20, 0.16, 0.28, 0.22, 0.30,
        0.18, 0.12, 0.24, 0.20, 0.14, 0.10,
    ]

    /// The levels the live waveform has drawn `elapsed` into recording, oldest first: one per
    /// `interval`, the recording's length at most.
    static func liveLevels(after elapsed: Duration, interval: Duration) -> [Float] {
        let shown = min(max(elapsed, .zero), length)
        let count = Int(shown / interval)
        return (0..<count).map { levels[$0 % levels.count] }
    }
}

enum WalkthroughSample {
    /// The tune the walkthrough follows from the list into the card, as the list and the card
    /// draw it.
    static let featured = SampleTune(name: "Forked Deer", key: "D", status: "learning", violinTuning: "ADAE")
    static let featuredType = "Reel"

    /// The card's line under the tune's name: its type and its violin tuning.
    static var featuredDetails: String {
        let tuning = featured.violinTuning.map { "\(Vocabulary.instrumentName("violin", played: ["violin"])) \($0)" }
        return [featuredType, tuning].compactMap(\.self).joined(separator: " · ")
    }

    /// The followed tune's links, top to bottom.
    static let links: [SampleLink] = [
        SampleLink(title: "Forked Deer", provider: "apple_music", milliseconds: 161_000),
        SampleLink(title: "Forked Deer / Sally Ann", provider: "spotify", milliseconds: 192_000),
        SampleLink(title: "Forked Deer (live)", provider: "youtube", milliseconds: 245_000),
    ]

    static let recording = SampleRecording(title: "Floyd, Virginia", day: "Nov 22", milliseconds: 108_000)

    /// The chips over the list, in order. Each filter turns on its own chip in turn.
    static let filterChips: [SampleFilterChip] = [
        SampleFilterChip(label: WalkthroughCopy.keyChip, filter: .key("D"), turnsOnAt: .keyD),
        SampleFilterChip(label: WalkthroughCopy.tuningChip, filter: .violinTuning("ADAE"), turnsOnAt: .violinADAE),
        SampleFilterChip(label: WalkthroughCopy.statusChip, filter: .status("learning"), turnsOnAt: .learning),
        SampleFilterChip(label: WalkthroughCopy.typeChip, filter: nil, turnsOnAt: nil),
    ]

    static let tunes: [SampleTune] = [
        SampleTune(name: "June Apple", key: "A", status: "known", violinTuning: nil),
        SampleTune(name: "The Butterfly", key: "E", mode: "minor", status: "known", violinTuning: nil),
        featured,
        SampleTune(name: "Sail Away Ladies", key: "G", status: "known", violinTuning: nil),
        SampleTune(name: "Boatman", key: "G", status: "known", violinTuning: nil),
        SampleTune(name: "Five Miles from Town", key: "D", status: "learning", violinTuning: nil),
        SampleTune(name: "Blackberry Blossom", key: "G", status: "want_to_learn", violinTuning: nil),
        SampleTune(name: "The Silver Spear", key: "D", status: "known", violinTuning: nil),
        SampleTune(name: "Fun's All Over", key: "C", status: "learning", violinTuning: nil),
        SampleTune(name: "Half Past Four", key: "A", status: "known", violinTuning: nil),
        SampleTune(name: "Hollow Poplar", key: "G", status: "want_to_learn", violinTuning: nil),
        SampleTune(name: "Too Young to Marry", key: "D", status: "known", violinTuning: "ADAE"),
        SampleTune(name: "Waynesboro", key: "G", status: "learning", violinTuning: nil),
        SampleTune(name: "Yellow Barber", key: "D", status: "want_to_learn", violinTuning: nil),
    ]

    /// The tunes still listed once the filters up to `step` are on.
    static func tunes(at step: FilterStep) -> [SampleTune] {
        let filters = filterChips.filter { $0.isOn(at: step) }.compactMap(\.filter)
        return tunes.filter { tune in filters.allSatisfy { $0.keeps(tune) } }
    }
}
