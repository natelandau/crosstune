import CrosstuneStore
import Foundation
import GRDB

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

    /// Queues `recordingID`'s location to be named, replacing any location queued before.
    func queuePlaceToName(_ recordingID: String, place: Coordinate) throws {
        var queue = try Self.placesToName(in: db).filter { $0.recordingID != recordingID }
        queue.append(PlaceToName(recordingID: recordingID, place: place))
        try setMeta(.placesToName, to: queue)
    }

    /// Takes `recordingID` off the queue, as when its place was picked by hand.
    func unqueuePlaceToName(_ recordingID: String) throws {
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

    /// Takes a queued recording off the queue without naming it, as when there is no place at
    /// its location.
    public func dropPlaceToName(_ entry: PlaceToName) throws {
        try unqueuePlaceToName(entry.recordingID)
    }
}

extension Commands {
    @discardableResult
    public func namePlace(_ entry: PlaceToName, name: String, at time: Timestamp = .now) async throws -> Bool {
        try await store.write { writer in try writer.namePlace(entry, name: name, at: time) }
    }

    public func dropPlaceToName(_ entry: PlaceToName) async throws {
        try await store.write { writer in try writer.dropPlaceToName(entry) }
    }
}
