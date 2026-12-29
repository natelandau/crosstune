import CrosstuneCommands

/// One photo of a list, and what AI found on it.
struct PhotoPage: Identifiable, Sendable {
    enum Reading: Sendable {
        case waiting, sending
        /// `hasNoResponse` says whether the API could not be reached, so the photo is not the cause.
        case failed(hasNoResponse: Bool)
        /// The tunes can be none.
        case read([FoundTune])
    }

    let id: Int
    /// Nil while the photo is prepared.
    var image: PageImage?
    var reading = Reading.waiting

    var isRead: Bool { tunes != nil }
    var isWaiting: Bool { if case .waiting = reading { true } else { false } }
    var isSending: Bool { if case .sending = reading { true } else { false } }
    var hasFailed: Bool { if case .failed = reading { true } else { false } }
    /// Whether the person can let it go: no answer is paid for or on its way.
    var canBeRemoved: Bool { isWaiting || hasFailed }
    /// Nil until the page is read.
    var tunes: [FoundTune]? { if case .read(let tunes) = reading { tunes } else { nil } }
}
