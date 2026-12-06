/// One screen of the first-run walkthrough, in the order it appears.
enum WalkthroughPage: Int, CaseIterable, Sendable {
    case opening, keyAndTuning, everything, recording, practice, start

    var headline: String {
        switch self {
        case .opening: WalkthroughCopy.openingHeadline
        case .keyAndTuning: WalkthroughCopy.keyAndTuningHeadline
        case .everything: WalkthroughCopy.everythingHeadline
        case .recording: WalkthroughCopy.recordingHeadline
        case .practice: WalkthroughCopy.practiceHeadline
        case .start: WalkthroughCopy.alsoIn
        }
    }

    /// The text under the headline. The start screen lists features instead, so its body is empty.
    var body: String {
        switch self {
        case .opening: WalkthroughCopy.openingBody
        case .keyAndTuning: WalkthroughCopy.keyAndTuningBody
        case .everything: WalkthroughCopy.everythingBody
        case .recording: WalkthroughCopy.recordingBody
        case .practice: WalkthroughCopy.practiceBody
        case .start: ""
        }
    }

    /// Skip opens the app, as Start does, so the start screen has nothing to skip.
    var showsSkip: Bool { self != .start }

    /// The first page has nothing before it to go back to.
    var showsBack: Bool { self != .opening }
}

/// Which walkthrough screen is showing, and how Continue, a swipe, and a page dot move it.
struct WalkthroughPager: Equatable, Sendable {
    var current: WalkthroughPage = .opening

    mutating func next() {
        if let page = WalkthroughPage(rawValue: current.rawValue + 1) { current = page }
    }

    mutating func previous() {
        if let page = WalkthroughPage(rawValue: current.rawValue - 1) { current = page }
    }
}
