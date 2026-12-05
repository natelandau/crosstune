import GRDB

/// A point on Earth, at the precision the device or the search reported.
public struct Coordinate: Hashable, Sendable, Codable {
    public let lat: Double
    public let lon: Double
    /// The reported accuracy in whole meters, nil for a place picked by hand.
    public let accuracyM: Int?

    public init(lat: Double, lon: Double, accuracyM: Int? = nil) {
        self.lat = lat
        self.lon = lon
        self.accuracyM = accuracyM
    }
}

/// Where a recording was played: a name to show and the point it names.
public struct RecordingPlace: Hashable, Sendable {
    public let name: String
    public let coordinate: Coordinate

    public init(name: String, coordinate: Coordinate) {
        self.name = name
        self.coordinate = coordinate
    }
}

/// How a recording's coordinates were obtained, as the API stores it.
public enum PlaceOrigin: String, CaseIterable, Sendable {
    /// Read from the device while recording.
    case device
    /// Read from the audio file's own metadata.
    case file
    /// Chosen by the user.
    case picked
}

/// The name to show for a recording's place: its saved location's name while that location
/// is live, else the name the recording carries itself.
public func shownPlaceName(_ recording: Recording, places: [String: SavedPlace]) -> String? {
    if let id = recording.placeID, let place = places[id], place.deletedAt == nil { return place.name }
    return recording.placeName
}

/// A recording whose location this device set, waiting for the device to name it.
public struct PlaceToName: Codable, Equatable, Sendable {
    public let recordingID: String
    /// The location to name, with the fix's accuracy, which decides how precise the name is.
    public let place: Coordinate

    public init(recordingID: String, place: Coordinate) {
        self.recordingID = recordingID
        self.place = place
    }
}

extension StoreWriter {
    /// The recordings waiting for a name, oldest first.
    public static func placesToName(in db: Database) throws -> [PlaceToName] {
        try MetaKey.placesToName.value(in: db, as: [PlaceToName].self) ?? []
    }
}
