/// The places of the given recordings with how many each holds, for the Places map.
func groupPlaces(_ recordings: [StatsInput.Recording], places: [StatsInput.Place]) -> [PeriodStats.Place] {
    placesOfRecordings(
        recordings.map {
            // Stats never shows whether a place is approximate, so it reads no accuracy.
            PlacedRecording(
                id: $0.id, placeID: $0.placeID, placeName: $0.placeName, placeLat: $0.placeLat,
                placeLon: $0.placeLon, placeAccuracyM: nil)
        },
        saved: places.map {
            SavedPlaceRow(
                id: $0.id, name: $0.name, address: nil, lat: $0.lat, lon: $0.lon, isDeleted: isSet($0.deletedAt))
        }
    )
    .map {
        PeriodStats.Place(key: $0.key, name: $0.name, lat: $0.lat, lon: $0.lon, count: $0.recordingIDs.count)
    }
}
