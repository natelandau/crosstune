import CrosstuneCommands
import CrosstuneTestSupport
import Testing

private struct Recording: Decodable, Sendable {
    let id: String
    let placeID: String?
    let placeName: String?
    let placeLat: Double?
    let placeLon: Double?
    let placeAccuracyM: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case placeID = "place_id"
        case placeName = "place_name"
        case placeLat = "place_lat"
        case placeLon = "place_lon"
        case placeAccuracyM = "place_accuracy_m"
    }
}

private struct Saved: Decodable, Sendable {
    let id: String
    let name: String
    let address: String?
    let lat: Double
    let lon: Double
    let deletedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, name, address, lat, lon
        case deletedAt = "deleted_at"
    }
}

private struct Input: Decodable, Sendable {
    let recordings: [Recording]
    let places: [Saved]
}

private struct Place: Decodable, Sendable {
    let key: String
    let name: String?
    let address: String?
    let lat: Double
    let lon: Double
    let isApproximate: Bool
    let recordingIds: [String]
}

private struct Expected: Decodable, Sendable {
    let places: [Place]
}

/// Reads fixtures/recording-places, which the web client also reads.
@Suite struct SharedPlaceGroupingCases {
    fileprivate static let cases: [SharedCase<Input, Expected>] = SharedCases.loadOrTrap(
        "recording-places", platform: .apple, minimum: 7)

    @Test(arguments: cases)
    fileprivate func groupsLikeTheSharedCase(sharedCase: SharedCase<Input, Expected>) {
        let recordings = sharedCase.input.recordings.map {
            PlacedRecording(
                id: $0.id, placeID: $0.placeID, placeName: $0.placeName, placeLat: $0.placeLat,
                placeLon: $0.placeLon, placeAccuracyM: $0.placeAccuracyM)
        }
        let saved = sharedCase.input.places.map {
            SavedPlaceRow(
                id: $0.id, name: $0.name, address: $0.address, lat: $0.lat, lon: $0.lon,
                isDeleted: $0.deletedAt != nil)
        }
        let expected = sharedCase.expected.places

        let places = placesOfRecordings(recordings, saved: saved)

        #expect(places.map(\.key) == expected.map(\.key))
        #expect(places.map(\.name) == expected.map(\.name))
        #expect(places.map(\.address) == expected.map(\.address))
        #expect(places.map(\.isApproximate) == expected.map(\.isApproximate))
        #expect(places.map(\.recordingIDs) == expected.map(\.recordingIds))
        for (place, expectedPlace) in zip(places, expected) {
            #expect(abs(place.lat - expectedPlace.lat) < 1e-6)
            #expect(abs(place.lon - expectedPlace.lon) < 1e-6)
        }
        // One recording at a time, since most cases hold a place somewhere.
        for recording in recordings {
            #expect(
                hasPlacesOfRecordings([recording], saved: saved)
                    == !placesOfRecordings([recording], saved: saved).isEmpty)
        }
    }
}
