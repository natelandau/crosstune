import CrosstuneCommands
import CrosstuneSync
import CrosstuneVocabulary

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
    /// Every position that a part gave. One that comes again would lead around for ever.
    private var positions: Set<String> = []

    init(link: String) {
        self.link = link
    }

    /// Whether the playlist goes on after the most tunes that one import holds.
    var goesOnPastLimit: Bool { nextPosition != nil && tunes.count >= importTuneLimit }

    /// Adds the part at ``nextPosition``. Reading on after an error asks for the position that is next
    /// then.
    ///
    /// - Throws: `ImportFailure.other` for a part that leads back to a position from before, which adds
    ///   nothing, and for one empty part too many with more to come.
    mutating func add(_ part: PlaylistPart) throws(ImportFailure) {
        if let next = part.nextPosition, !positions.insert(next).inserted { throw .other }
        name = name ?? part.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
        tunes += part.tunes
        nextPosition = part.nextPosition
        isComplete = nextPosition == nil || tunes.count >= importTuneLimit
        emptyPartsInARow = part.tunes.isEmpty ? emptyPartsInARow + 1 : 0
        guard isComplete || emptyPartsInARow < Self.mostEmptyPartsInARow else {
            emptyPartsInARow = 0
            throw .other
        }
    }
}

/// The playlist that a review was made from.
struct ReviewedPlaylist {
    let service: PlaylistLink
    let name: String?
}
