import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// The fields of a recording that say where it was made.
public struct PlacedRecording: Hashable, Sendable {
    public let id: String
    public let placeID: String?
    public let placeName: String?
    /// Nil unless the recording has both coordinates.
    let point: Coordinate?

    /// `placeAccuracyM` is nil for a point set by hand or read from a file.
    public init(
        id: String, placeID: String?, placeName: String?, placeLat: Double?, placeLon: Double?, placeAccuracyM: Int?
    ) {
        self.id = id
        self.placeID = placeID
        self.placeName = placeName
        point = coordinate(placeLat, placeLon, accuracyM: placeAccuracyM)
    }
}

/// A saved location, deleted or not.
public struct SavedPlaceRow: Hashable, Sendable {
    public let id: String
    public let name: String
    public let address: String?
    public let isDeleted: Bool
    let point: Coordinate?

    public init(id: String, name: String, address: String?, lat: Double?, lon: Double?, isDeleted: Bool) {
        self.id = id
        self.name = name
        self.address = address
        self.isDeleted = isDeleted
        point = coordinate(lat, lon)
    }
}

/// The recordings made at one place, at the mean of their coordinates.
public struct PlaceOfRecordings: Hashable, Sendable {
    /// `id:<place_id>`, `name:<folded name>`, or `at:<lat>,<lon>` in thousandths of a degree. One
    /// name at points far apart adds `@<lat>,<lon>`.
    public let key: String
    /// Nil for a place known only by its coordinates.
    public let name: String?
    /// Nil for a place that is not a saved location.
    public let address: String?
    public let lat: Double
    public let lon: Double
    /// Whether nothing says exactly where the place is: no saved location and no precise point.
    public let isApproximate: Bool
    /// In the order the recordings were given.
    public let recordingIDs: [String]
}

/// The farthest a recording can be from the first one of its name and share its place.
private let sameNameRadiusM = 50_000.0

private struct PlaceMembers {
    let key: String
    let saved: SavedPlaceRow?
    var recordings: [PlacedRecording]
}

private func coordinate(_ lat: Double?, _ lon: Double?, accuracyM: Int? = nil) -> Coordinate? {
    guard let lat, let lon else { return nil }
    return Coordinate(lat: lat, lon: lon, accuracyM: accuracyM)
}

/// Both coordinates in thousandths of a degree, rounded half away from zero. As integers, so it
/// never writes `-0`.
private func milliKey(_ point: Coordinate) -> String {
    "\(Int((point.lat * 1000).rounded())),\(Int((point.lon * 1000).rounded()))"
}

/// The saved place when it is live, else the place name, else the coordinates. A missing or
/// deleted saved place falls through to the next key. Nil for a recording with no place.
private func placeKey(_ recording: PlacedRecording, saved: SavedPlaceRow?) -> String? {
    if let saved { return "id:\(saved.id)" }
    if let name = heldSpelling(recording.placeName) { return "name:\(foldText(name))" }
    return recording.point.map { "at:\(milliKey($0))" }
}

/// One group for each part of the world that holds the name, since two places far apart can share
/// one. Reading the recordings by ID gives every device the same parts and keys.
private func splitFarApart(_ group: PlaceMembers) -> [PlaceMembers] {
    var parts: [(first: Coordinate, ids: Set<String>)] = []
    for recording in group.recordings.sorted(by: { precedes($0.id, $1.id) }) {
        guard let point = recording.point else { continue }
        let near = parts.firstIndex {
            PlaceDistances.meters($0.first, point.lat, point.lon) <= sameNameRadiusM
        }
        if let near {
            parts[near].ids.insert(recording.id)
        } else {
            parts.append((first: point, ids: [recording.id]))
        }
    }
    guard parts.count > 1 else { return [group] }
    return parts.enumerated().map { index, part in
        PlaceMembers(
            key: "\(group.key)@\(milliKey(part.first))", saved: nil,
            recordings: group.recordings.filter {
                part.ids.contains($0.id) || (index == 0 && $0.point == nil)
            })
    }
}

/// The spelling most recordings use, ties to the first in UTF-16 code unit order.
private func mostCommonName(_ recordings: [PlacedRecording]) -> String? {
    mostCommonText(groupByFold(recordings, spelling: \.placeName).map { (text: $0.shown, count: $0.members.count) })
}

/// The mean of the recordings' coordinates, summed in input order, else the saved place's.
private func center(of group: PlaceMembers) -> Coordinate? {
    let located = group.recordings.compactMap(\.point)
    guard !located.isEmpty else { return group.saved?.point }
    var lat = 0.0
    var lon = 0.0
    for point in located {
        lat += point.lat
        lon += point.lon
    }
    return Coordinate(lat: lat / Double(located.count), lon: lon / Double(located.count))
}

/// Name in UTF-16 code unit order, a place with no name last.
private func compareNames(_ a: String?, _ b: String?) -> Int {
    switch (a, b) {
    case (nil, nil): 0
    case (nil, _): 1
    case (_, nil): -1
    case (let a?, let b?): compareText(a, b)
    }
}

/// Whether ``placesOfRecordings(_:saved:)`` finds any place, read only as far as the first
/// recording with one. Every point is kept in some group, so a recording has a place when it or its
/// saved place has a point.
public func hasPlacesOfRecordings(_ recordings: some Sequence<PlacedRecording>, saved: [SavedPlaceRow]) -> Bool {
    let savedWithPoint = Set(saved.filter { !$0.isDeleted && $0.point != nil }.map { TextKey($0.id) })
    return recordings.contains { recording in
        recording.point != nil || present(recording.placeID).map { savedWithPoint.contains(TextKey($0)) } ?? false
    }
}

/// The places the given live recordings were made at, one per saved place, place name, or rounded
/// coordinates, so every screen that shows places agrees on them. The place with the most
/// recordings is first. A place with no coordinates at all is left off.
public func placesOfRecordings(_ recordings: [PlacedRecording], saved: [SavedPlaceRow]) -> [PlaceOfRecordings] {
    var savedByID: [TextKey: SavedPlaceRow] = [:]
    for place in saved where !place.isDeleted { savedByID[TextKey(place.id)] = place }
    var groups: [TextKey: PlaceMembers] = [:]
    for recording in recordings {
        let place = present(recording.placeID).flatMap { savedByID[TextKey($0)] }
        guard let key = placeKey(recording, saved: place) else { continue }
        groups[TextKey(key), default: PlaceMembers(key: key, saved: place, recordings: [])]
            .recordings.append(recording)
    }
    return groups.values
        .flatMap { $0.key.hasPrefix("name:") ? splitFarApart($0) : [$0] }
        .compactMap { group -> PlaceOfRecordings? in
            guard let center = center(of: group) else { return nil }
            let hasPrecisePoint = group.recordings.contains {
                $0.point.map { PlaceDistances.isPrecise(accuracyM: $0.accuracyM) } ?? false
            }
            return PlaceOfRecordings(
                key: group.key,
                name: heldSpelling(group.saved?.name) ?? mostCommonName(group.recordings),
                address: group.saved?.address,
                lat: center.lat, lon: center.lon,
                isApproximate: group.saved == nil && !hasPrecisePoint,
                recordingIDs: group.recordings.map(\.id))
        }
        .sorted { a, b in
            if a.recordingIDs.count != b.recordingIDs.count { return a.recordingIDs.count > b.recordingIDs.count }
            let byName = compareNames(a.name, b.name)
            return byName != 0 ? byName < 0 : precedes(a.key, b.key)
        }
}
