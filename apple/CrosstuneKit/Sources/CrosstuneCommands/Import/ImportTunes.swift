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
    /// How many tunes the list took, each counted once, without those that were on it already.
    public let addedToList: Int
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
        let addedToList = try listID.map { try addTunesToList(listID: $0, userTuneIDs: userTuneIDs, at: time).added }
        try addInstruments(clerkUserID: plan.clerkUserID, instruments: plan.turnOn, at: time)
        return ImportResult(
            userTuneIDs: userTuneIDs, added: userTuneIDs.count - merged, merged: merged, listID: listID,
            listCreated: listCreated, addedToList: addedToList ?? 0)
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
        for index in change.addedLinkIndexes { try addLink(tuneID: tune.id, link: links[index], at: time) }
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
    /// Decodes by the byte-order mark, which is dropped. With no mark, the file is UTF-8 when all of
    /// its bytes are, and otherwise Windows-1252, which Excel on Windows writes. Bytes that do not
    /// decode become replacement characters rather than failing, as the web client has them.
    public static func decode(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) {
            return String(decoding: littleEndianUnits(data.dropFirst(2)), as: UTF16.self)
        }
        if data.starts(with: [0xFE, 0xFF]) {
            return String(decoding: bigEndianUnits(data.dropFirst(2)), as: UTF16.self)
        }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
        return String(validating: data, as: UTF8.self) ?? windows1252Text(data)
    }

    /// Foundation's own Windows-1252 refuses a file that holds one of the five bytes the encoding
    /// leaves out.
    private static func windows1252Text(_ data: Data) -> String {
        String(
            scalars: data.lazy.map {
                (0x80...0x9F).contains($0) ? windows1252Scalars[Int($0) - 0x80] : Unicode.Scalar($0)
            })
    }

    /// The characters of the bytes 80 to 9F. Every other byte is the character with its number.
    private static let windows1252Scalars: [Unicode.Scalar] = [
        "\u{20AC}", "\u{81}", "\u{201A}", "\u{192}", "\u{201E}", "\u{2026}", "\u{2020}", "\u{2021}",
        "\u{2C6}", "\u{2030}", "\u{160}", "\u{2039}", "\u{152}", "\u{8D}", "\u{17D}", "\u{8F}",
        "\u{90}", "\u{2018}", "\u{2019}", "\u{201C}", "\u{201D}", "\u{2022}", "\u{2013}", "\u{2014}",
        "\u{2DC}", "\u{2122}", "\u{161}", "\u{203A}", "\u{153}", "\u{9D}", "\u{17E}", "\u{178}",
    ]

    private static func littleEndianUnits(_ data: Data) -> [UInt16] {
        units(data) { UInt16($0) | UInt16($1) << 8 }
    }

    private static func bigEndianUnits(_ data: Data) -> [UInt16] {
        units(data) { UInt16($0) << 8 | UInt16($1) }
    }

    private static func units(_ data: Data, _ unit: (UInt8, UInt8) -> UInt16) -> [UInt16] {
        let bytes = [UInt8](data)
        var units = stride(from: 0, to: bytes.count - 1, by: 2).map { unit(bytes[$0], bytes[$0 + 1]) }
        if bytes.count % 2 == 1 {
            // Half of a pair before the odd byte is part of the same mistake
            if let last = units.last, UTF16.isLeadSurrogate(last) { units.removeLast() }
            units.append(0xFFFD)
        }
        return units
    }
}
