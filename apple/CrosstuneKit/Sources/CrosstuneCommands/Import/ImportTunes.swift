import CrosstuneStore
import Foundation
import GRDB

/// Where an import puts its tunes.
public enum ImportListChoice: Equatable, Sendable {
    case none
    case new(name: String)
    case existing(listID: String)
}

/// What an import does with one checked row of the review. `row` is the review row's key.
public enum PlannedTune: Sendable {
    case new(row: String, tune: TuneInput, userTune: UserTuneInput, links: [LinkInput])
    /// Fills what the catalog tune has empty from `found`. `links` are the row's links ready to
    /// store, and are read in place of the ones in `found`.
    case merge(row: String, userTuneID: String, found: FoundTune, links: [LinkInput])
}

/// Everything one import writes.
public struct ImportPlan: Sendable {
    /// In the order a list takes them.
    public let tunes: [PlannedTune]
    public let list: ImportListChoice
    /// Instruments to add to the ones the musician plays.
    public let turnOn: [String]
    /// The user whose settings row takes `turnOn`.
    public let clerkUserID: String

    public init(tunes: [PlannedTune], list: ImportListChoice, turnOn: [String] = [], clerkUserID: String) {
        self.tunes = tunes
        self.list = list
        self.turnOn = turnOn
        self.clerkUserID = clerkUserID
    }
}

/// What an import wrote.
public struct ImportResult: Equatable, Sendable {
    /// One for each planned tune, in order. Rows merged into the same tune repeat its ID.
    public let userTuneIDs: [String]
    public let added: Int
    /// How many rows were merged.
    public let merged: Int
    /// The list the tunes went on, if any.
    public let listID: String?
    public let listCreated: Bool
}

extension StoreWriter {
    /// Adds and merges the planned tunes, puts them on the chosen list in order, and turns on the
    /// instruments, in the caller's transaction so a refusal anywhere leaves nothing behind.
    ///
    /// A tune already on the list keeps its place there.
    ///
    /// - Throws: ``CommandError/importTargetsGone(rows:)``, naming every row whose tune was deleted,
    ///   before anything is written.
    public func importTunes(_ plan: ImportPlan, at time: Timestamp = .now) throws -> ImportResult {
        guard !plan.tunes.isEmpty else { throw CommandError.nothingToImport }

        var listID: String?
        var listCreated = false
        if case .existing(let id) = plan.list {
            guard let list = try TuneList.fetchOne(db, key: id), list.deletedAt == nil else {
                throw CommandError.listNotFound
            }
            listID = list.id
        }
        try requireMergeTargets(plan.tunes)

        var userTuneIDs: [String] = []
        var merged = 0
        for planned in plan.tunes {
            switch planned {
            case .new(_, let tune, let userTune, let links):
                let created = try createTune(tune, userTune: userTune, at: time)
                for link in links { try addLink(tuneID: created.tuneID, link: link, at: time) }
                userTuneIDs.append(created.userTuneID)
            case .merge(_, let userTuneID, let found, let links):
                try merge(found, links: links, into: userTuneID, at: time)
                userTuneIDs.append(userTuneID)
                merged += 1
            }
        }

        if case .new(let name) = plan.list {
            listID = try createList(name, at: time)
            listCreated = true
        }
        if let listID { try addTunesToList(listID: listID, userTuneIDs: userTuneIDs, at: time) }
        try addInstruments(clerkUserID: plan.clerkUserID, instruments: plan.turnOn, at: time)
        return ImportResult(
            userTuneIDs: userTuneIDs, added: userTuneIDs.count - merged, merged: merged, listID: listID,
            listCreated: listCreated)
    }

    /// Refuses the import when a row merges into a tune that is deleted or missing.
    private func requireMergeTargets(_ tunes: [PlannedTune]) throws {
        let targets = tunes.compactMap { planned -> (row: String, userTuneID: String)? in
            guard case .merge(let row, let userTuneID, _, _) = planned else { return nil }
            return (row, userTuneID)
        }
        guard !targets.isEmpty else { return }
        let userTunes = try UserTune.filter(ids: Set(targets.map(\.userTuneID)))
            .filter(UserTune.CodingKeys.deletedAt == nil).fetchAll(db)
        let liveTuneIDs = try Tune.filter(ids: Set(userTunes.map(\.tuneID)))
            .filter(Tune.CodingKeys.deletedAt == nil).select(Tune.CodingKeys.id, as: String.self).fetchSet(db)
        let live = Set(userTunes.filter { liveTuneIDs.contains($0.tuneID) }.map(\.id))
        let gone = targets.filter { !live.contains($0.userTuneID) }
        guard gone.isEmpty else { throw CommandError.importTargetsGone(rows: gone.map(\.row)) }
    }

    /// Merges one row into a catalog tune as it is stored now, an earlier row's merge included.
    private func merge(_ found: FoundTune, links: [LinkInput], into userTuneID: String, at time: Timestamp) throws {
        guard let userTune = try UserTune.fetchOne(db, key: userTuneID),
            let tune = try Tune.fetchOne(db, key: userTune.tuneID)
        else { throw CommandError.tuneNotFound }
        let storedLinks =
            links.isEmpty
            ? [] : try RecordingLink.filter(Column("tune_id") == tune.id && Column("deleted_at") == nil).fetchAll(db)
        var found = found
        found.links = links.map { FoundLink(url: $0.url, title: $0.title) }

        let change = mergeAdds(
            to: CatalogTune(tune: tune, userTune: userTune), linkURLs: storedLinks.map(\.url), from: found)
        try updateTuneEntry(
            tuneID: tune.id, userTuneID: userTuneID, tune: change.tunePatch(for: tune),
            userTune: change.userTunePatch, at: time)
        // The added links are some of `links`, in the same order
        var added = change.added.links[...]
        for link in links where link.url == added.first?.url {
            added.removeFirst()
            try addLink(tuneID: tune.id, link: link, at: time)
        }
        if change.unarchives { try setArchived(userTuneID, archived: false, at: time) }
    }
}

extension Commands {
    /// Writes an import in one transaction; see ``StoreWriter/importTunes(_:at:)``.
    public func importTunes(_ plan: ImportPlan) async throws -> ImportResult {
        try await store.write { writer in try writer.importTunes(plan) }
    }
}

/// Decodes the bytes of an opened text file.
public enum ImportText {
    /// UTF-16 by its byte-order mark, otherwise UTF-8; the mark itself is dropped. Bytes that do
    /// not decode, an odd byte at the end of UTF-16 included, become replacement characters
    /// rather than failing, as the web client's `TextDecoder` has them.
    public static func decode(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(3))
        if bytes.starts(with: [0xFF, 0xFE]) {
            return String(decoding: littleEndianUnits(data.dropFirst(2)), as: UTF16.self)
        }
        if bytes.starts(with: [0xFE, 0xFF]) {
            return String(decoding: bigEndianUnits(data.dropFirst(2)), as: UTF16.self)
        }
        let body = bytes == [0xEF, 0xBB, 0xBF] ? data.dropFirst(3) : data[...]
        return String(decoding: body, as: UTF8.self)
    }

    private static func littleEndianUnits(_ data: Data) -> [UInt16] {
        units(data) { UInt16($0) | UInt16($1) << 8 }
    }

    private static func bigEndianUnits(_ data: Data) -> [UInt16] {
        units(data) { UInt16($0) << 8 | UInt16($1) }
    }

    private static func units(_ data: Data, _ unit: (UInt8, UInt8) -> UInt16) -> [UInt16] {
        let bytes = [UInt8](data)
        var units = stride(from: 0, to: bytes.count - 1, by: 2).map { unit(bytes[$0], bytes[$0 + 1]) }
        if bytes.count % 2 == 1 { units.append(0xFFFD) }
        return units
    }
}
