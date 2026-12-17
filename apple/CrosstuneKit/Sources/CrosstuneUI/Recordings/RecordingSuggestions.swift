import CrosstuneStore
import CrosstuneVocabulary

/// What a recording's editors suggest, drawn from the musician's live recordings.
public enum RecordingSuggestions {
    /// The sources on the recordings other than the one with `recordingID`, each once whatever
    /// its case or accents, most recently edited first: what that recording's Source suggests.
    public static func sources(_ recordings: [Recording], excluding recordingID: String) -> [String] {
        var sources: [String] = []
        let others = live(recordings).filter { $0.id != recordingID }
        for recording in others.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            guard let source = recording.sourceName?.nilIfBlank, !sources.contains(where: { Names.same($0, source) })
            else { continue }
            sources.append(source)
        }
        return sources
    }

    /// The named places on the recordings, each once, most recently added first, without
    /// accuracy, as a picked place has none. One name at two spots stays twice, since a town's
    /// name can repeat across states. A recording linked to one of the live `saved` locations is
    /// left out, since that location is offered on its own.
    public static func recentPlaces(_ recordings: [Recording], saved: [String: SavedPlace] = [:]) -> [RecordingPlace] {
        var places: [RecordingPlace] = []
        let newestFirst = live(recordings).sorted { $0.addedAt > $1.addedAt }
        for recording in newestFirst {
            if let id = recording.placeID, let place = saved[id], place.deletedAt == nil { continue }
            guard let place = recording.place.map(picked), !places.contains(place) else { continue }
            places.append(place)
        }
        return places
    }

    /// `place` as a hand pick would set it, so two places compare by name and point alone.
    static func picked(_ place: RecordingPlace) -> RecordingPlace {
        RecordingPlace(
            name: place.name, coordinate: Coordinate(lat: place.coordinate.lat, lon: place.coordinate.lon))
    }

    private static func live(_ recordings: [Recording]) -> [Recording] {
        recordings.filter { $0.deletedAt == nil }
    }
}
