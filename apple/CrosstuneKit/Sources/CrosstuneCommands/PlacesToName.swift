import CrosstuneStore
import Foundation
import GRDB

extension StoreWriter {
    /// Queues `recordingID`'s location to be named, replacing any location queued before.
    func queuePlaceToName(_ recordingID: String, place: Coordinate) throws {
        var queue = try Self.placesToName(in: db).filter { $0.recordingID != recordingID }
        queue.append(PlaceToName(recordingID: recordingID, place: place))
        try setMeta(.placesToName, to: queue)
    }

    /// Takes `recordingID` off the queue, as when its place was picked by hand or there is no
    /// place at its location.
    public func unqueuePlaceToName(_ recordingID: String) throws {
        let queue = try Self.placesToName(in: db)
        let kept = queue.filter { $0.recordingID != recordingID }
        if kept.count != queue.count { try setMeta(.placesToName, to: kept) }
    }

    /// Names a queued recording's place, and takes it off the queue either way. Only a live
    /// recording with no name, still at the queued location, takes the name, so a name typed or
    /// synced since, or a location moved since, is never overwritten. Returns whether it wrote.
    @discardableResult
    public func namePlace(_ entry: PlaceToName, name: String, at time: Timestamp = .now) throws -> Bool {
        try unqueuePlaceToName(entry.recordingID)
        guard var recording = try Recording.fetchOne(db, key: entry.recordingID), recording.deletedAt == nil,
            recording.placeName == nil, recording.placeLat == entry.place.lat, recording.placeLon == entry.place.lon
        else { return false }
        recording.placeName = name
        try put(recording, at: time)
        return true
    }
}

extension Commands {
    @discardableResult
    public func namePlace(_ entry: PlaceToName, name: String, at time: Timestamp = .now) async throws -> Bool {
        try await store.write { writer in try writer.namePlace(entry, name: name, at: time) }
    }

    public func unqueuePlaceToName(_ recordingID: String) async throws {
        try await store.write { writer in try writer.unqueuePlaceToName(recordingID) }
    }
}
