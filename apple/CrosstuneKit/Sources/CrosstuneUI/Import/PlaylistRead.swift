import CrosstuneCommands
import CrosstuneSync

/// What was read of one playlist so far. A read that stopped goes on from here.
struct PlaylistRead {
    /// A service can give a part with no tracks and still have more after it.
    private static let mostEmptyPartsInARow = 3

    let link: String
    /// The first name that a part gave.
    private(set) var name: String?
    private(set) var tunes: [FoundTune] = []
    /// Where the next part starts. Nil before the first part and after the last.
    private(set) var nextPosition: String?
    /// Whether no more parts are needed.
    private(set) var isComplete = false
    private var emptyPartsInARow = 0

    init(link: String) {
        self.link = link
    }

    /// Whether the playlist goes on after the most tunes that one import holds.
    var goesOnPastLimit: Bool { nextPosition != nil && tunes.count >= importTuneLimit }

    mutating func add(_ part: PlaylistPart) {
        name = name ?? part.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
        tunes += part.tunes
        nextPosition = part.nextPosition
        emptyPartsInARow = part.tunes.isEmpty ? emptyPartsInARow + 1 : 0
        isComplete =
            nextPosition == nil || tunes.count >= importTuneLimit || emptyPartsInARow == Self.mostEmptyPartsInARow
    }
}

/// The playlist that a review was made from.
struct ReviewedPlaylist {
    let service: PlaylistLink
    let name: String?
}
