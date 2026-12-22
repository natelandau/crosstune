import CrosstuneStore
import Foundation
import GRDB

/// What a screen gathers to attach a recording link to a tune.
public struct LinkInput: Sendable {
    public var url: String
    public var provider: String
    public var providerRef: String?
    public var title: String?
    public var artworkURL: String?
    public var key: String?
    public var mode: String?
    public var tunings: JSONObject

    public init(
        url: String, provider: String, providerRef: String? = nil, title: String? = nil,
        artworkURL: String? = nil, key: String? = nil, mode: String? = nil, tunings: JSONObject = [:]
    ) {
        self.url = url
        self.provider = provider
        self.providerRef = providerRef
        self.title = title
        self.artworkURL = artworkURL
        self.key = key
        self.mode = mode
        self.tunings = tunings
    }
}

extension StoreWriter {
    /// Appends a link to a live tune's list, after its currently active links, at `id` when given.
    @discardableResult
    public func addLink(tuneID: String, link: LinkInput, at time: Timestamp = .now, id: String? = nil) throws
        -> String
    {
        guard let tune = try Tune.fetchOne(db, key: tuneID), tune.deletedAt == nil else {
            throw CommandError.tuneNotFound
        }
        let active = try RecordingLink.filter(Column("tune_id") == tuneID).fetchAll(db).filter { $0.deletedAt == nil }
        let id = id ?? newID(at: time)
        try put(
            RecordingLink(
                id: id, createdAt: time, updatedAt: time, tuneID: tuneID,
                url: link.url.trimmingCharacters(in: .whitespacesAndNewlines), provider: link.provider,
                providerRef: link.providerRef, title: link.title,
                artworkURL: link.artworkURL, key: link.key, mode: link.mode, tunings: link.tunings,
                position: nextPosition(active)), at: time)
        return id
    }

    public func removeLink(_ linkID: String, at time: Timestamp = .now) throws {
        try deleteCascading(.recordingLinks, id: linkID, at: time)
    }
}

extension Commands {
    /// Appends a link to a tune's list.
    @discardableResult
    public func addLink(tuneID: String, link: LinkInput, at time: Timestamp = .now, id: String? = nil) async throws
        -> String
    {
        try await store.write { writer in try writer.addLink(tuneID: tuneID, link: link, at: time, id: id) }
    }

    public func removeLink(_ linkID: String, at time: Timestamp = .now) async throws {
        try await store.write { writer in try writer.removeLink(linkID, at: time) }
    }
}
