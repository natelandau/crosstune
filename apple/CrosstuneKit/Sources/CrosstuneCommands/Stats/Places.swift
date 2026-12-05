import CrosstuneVocabulary
import Foundation

private struct Coordinates {
    let lat: Double
    let lon: Double
}

private struct PlaceMembers {
    let saved: StatsInput.Place?
    var recordings: [StatsInput.Recording]
}

private func coordinates(_ lat: Double?, _ lon: Double?) -> Coordinates? {
    guard let lat, let lon else { return nil }
    return Coordinates(lat: lat, lon: lon)
}

/// Thousandths of a degree, rounded half away from zero. As an integer, so it never writes `-0`.
private func milli(_ degrees: Double) -> Int {
    Int((degrees * 1000).rounded())
}

/// The saved place when it is live, else the place name, else the coordinates. A missing or
/// deleted saved place falls through to the next key. Nil for a recording with no place.
private func placeKey(_ recording: StatsInput.Recording, saved: StatsInput.Place?) -> String? {
    if let saved { return "id:\(saved.id)" }
    if let name = heldSpelling(recording.placeName) { return "name:\(foldText(name))" }
    guard let at = coordinates(recording.placeLat, recording.placeLon) else { return nil }
    return "at:\(milli(at.lat)),\(milli(at.lon))"
}

/// The spelling most recordings use, ties to the first in UTF-16 code unit order.
private func mostCommonName(_ recordings: [StatsInput.Recording]) -> String? {
    groupByFold(recordings, spelling: \.placeName)
        .min { a, b in
            a.members.count != b.members.count ? a.members.count > b.members.count : precedes(a.shown, b.shown)
        }?
        .shown
}

/// The mean of the recordings' coordinates, summed in input order, else the saved place's.
private func pin(of group: PlaceMembers) -> Coordinates? {
    let located = group.recordings.compactMap { coordinates($0.placeLat, $0.placeLon) }
    guard !located.isEmpty else { return group.saved.flatMap { coordinates($0.lat, $0.lon) } }
    var lat = 0.0
    var lon = 0.0
    for point in located {
        lat += point.lat
        lon += point.lon
    }
    return Coordinates(lat: lat / Double(located.count), lon: lon / Double(located.count))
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

/// The places of the given recordings, one per saved place, place name, or rounded coordinates,
/// for the Places map. A place with no coordinates at all is left off.
func groupPlaces(_ recordings: [StatsInput.Recording], places: [StatsInput.Place]) -> [PeriodStats.Place] {
    var savedByID: [TextKey: StatsInput.Place] = [:]
    for place in places where !isSet(place.deletedAt) { savedByID[TextKey(place.id)] = place }
    var groups: [TextKey: PlaceMembers] = [:]
    for recording in recordings {
        let saved = present(recording.placeID).flatMap { savedByID[TextKey($0)] }
        guard let key = placeKey(recording, saved: saved) else { continue }
        groups[TextKey(key), default: PlaceMembers(saved: saved, recordings: [])].recordings.append(recording)
    }
    return groups.compactMap { key, group -> PeriodStats.Place? in
        guard let pin = pin(of: group) else { return nil }
        return PeriodStats.Place(
            key: key.text,
            name: heldSpelling(group.saved?.name) ?? mostCommonName(group.recordings),
            lat: pin.lat, lon: pin.lon, count: group.recordings.count)
    }
    .sorted { a, b in
        if a.count != b.count { return a.count > b.count }
        let byName = compareNames(a.name, b.name)
        return byName != 0 ? byName < 0 : precedes(a.key, b.key)
    }
}
