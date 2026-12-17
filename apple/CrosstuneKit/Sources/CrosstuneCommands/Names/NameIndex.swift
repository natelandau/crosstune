import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import GRDB

/// One person's name as the library holds it: its most common spelling, how many recordings and
/// tunes carry it, and when a row holding it last changed.
public struct NameUse: Sendable, Hashable {
    public let name: String
    /// The name's fold, kept so that filtering and matching never fold it again.
    public let foldedName: FoldedText
    public var recordings: Int
    public var tunes: Int
    public var lastUsedAt: Date

    public init(name: String, recordings: Int, tunes: Int, lastUsedAt: Date) {
        self.name = name
        foldedName = FoldedText(name)
        self.recordings = recordings
        self.tunes = tunes
        self.lastUsedAt = lastUsedAt
    }
}

/// The shared list of names behind the name editor's suggestions and the rename command.
public enum NameIndex {
    /// Every name on a live recording, tune composer, or learned-from, grouped by fold. A tune
    /// counts once for a name, whether it is the composer or learned from. `lastUsedAt` is the
    /// newest `updatedAt` of a row holding the name.
    public static func build(recordings: [Recording], tunes: [Tune], userTunes: [UserTune]) -> [NameUse] {
        build(
            recordings: recordings.filter { $0.deletedAt == nil }.map {
                NamedRow(id: $0.id, names: $0.playerNames, updatedAt: $0.updatedAt)
            },
            tunes: tunes.filter { $0.deletedAt == nil }.map {
                NamedRow(id: $0.id, names: $0.composerNames, updatedAt: $0.updatedAt)
            },
            userTunes: userTunes.filter { $0.deletedAt == nil }.map {
                NamedRow(id: $0.tuneID, names: $0.learnedFromNames, updatedAt: $0.updatedAt)
            })
    }

    /// Reads ``build(recordings:tunes:userTunes:)`` from the store, fetching only the live rows
    /// that hold names, and only the columns the index needs.
    public static func read(_ db: Database) throws -> [NameUse] {
        func rows(_ table: SyncTable, id: String, names: String) throws -> [NamedRow] {
            try NamedRow.fetchAll(
                db,
                sql: """
                    SELECT \(id) AS id, \(names) AS names, updated_at AS updatedAt FROM \(table.rawValue)
                    WHERE deleted_at IS NULL AND \(names) != '[]'
                    """)
        }
        return build(
            recordings: try rows(.recordings, id: "id", names: "player_names"),
            tunes: try rows(.tunes, id: "id", names: "composer_names"),
            userTunes: try rows(.userTunes, id: "tune_id", names: "learned_from_names"))
    }

    /// One live row's names: a recording's players, a tune's composers, or who a tune was
    /// learned from, with the id of the recording or tune it counts toward.
    private struct NamedRow: Decodable, FetchableRecord {
        var id: String
        var names: [String]
        var updatedAt: Timestamp
    }

    private static func build(recordings: [NamedRow], tunes: [NamedRow], userTunes: [NamedRow]) -> [NameUse] {
        struct Mention {
            var name: String
            var recordingID: String?
            var tuneID: String?
            var usedAt: Timestamp
        }
        let mentions =
            recordings.flatMap { row in
                row.names.map { Mention(name: $0, recordingID: row.id, usedAt: row.updatedAt) }
            }
            + (tunes + userTunes).flatMap { row in
                row.names.map { Mention(name: $0, tuneID: row.id, usedAt: row.updatedAt) }
            }
        return groupByFold(mentions, spelling: \.name).map { group in
            NameUse(
                name: group.shown,
                recordings: Set(group.members.compactMap(\.recordingID)).count,
                tunes: Set(group.members.compactMap(\.tuneID)).count,
                lastUsedAt: group.members.map(\.usedAt).max()!.date)
        }
    }

    /// The names used most recently, newest first, ties A to Z, without the excluded names. Call it
    /// for the suggestions shown before a person types.
    public static func recent(_ index: [NameUse], excluding excluded: [String], limit: Int = 5) -> [NameUse] {
        recent(index, excluding: foldedNames(excluded), limit: limit)
    }

    /// ``recent(_:excluding:limit:)`` with the excluded names already folded by ``foldedNames(_:)``.
    public static func recent(_ index: [NameUse], excluding excluded: Set<FoldedText>, limit: Int = 5) -> [NameUse] {
        let sorted = available(index, excluding: excluded).sorted { a, b in
            a.lastUsedAt != b.lastUsedAt ? a.lastUsedAt > b.lastUsedAt : alphabetical(a, b)
        }
        return Array(sorted.prefix(limit))
    }

    /// The names that read as the query from their start or from any word start on, so a query of
    /// several words such as "jarrell smith" finds "Tommy Jarrell Smith". Names whose own start
    /// matches come first, then the rest, each A to Z, without the excluded names.
    public static func matches(_ index: [NameUse], query: String, excluding excluded: [String]) -> [NameUse] {
        matches(index, query: query, excluding: foldedNames(excluded))
    }

    /// ``matches(_:query:excluding:)`` with the excluded names already folded by
    /// ``foldedNames(_:)``.
    public static func matches(_ index: [NameUse], query: String, excluding excluded: Set<FoldedText>) -> [NameUse] {
        // Stored names hold single spaces, so the query's runs of whitespace collapse to match.
        let key = foldText(query).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !key.isEmpty else { return [] }
        var starting: [NameUse] = []
        var inside: [NameUse] = []
        for use in available(index, excluding: excluded) {
            // The fold as text, so a word start is found as before, by Character.
            let folded = String(decoding: use.foldedName.units, as: UTF16.self)
            if folded.hasPrefix(key) {
                starting.append(use)
            } else if folded.indices.contains(where: { index in
                folded[index] == " " && folded[folded.index(after: index)...].hasPrefix(key)
            }) {
                inside.append(use)
            }
        }
        return starting.sorted(by: alphabetical) + inside.sorted(by: alphabetical)
    }

    /// Every name A to Z, without the excluded names.
    public static func all(_ index: [NameUse], excluding excluded: [String]) -> [NameUse] {
        all(index, excluding: foldedNames(excluded))
    }

    /// ``all(_:excluding:)`` with the excluded names already folded by ``foldedNames(_:)``.
    public static func all(_ index: [NameUse], excluding excluded: Set<FoldedText>) -> [NameUse] {
        available(index, excluding: excluded).sorted(by: alphabetical)
    }

    /// How many names ``all(_:excluding:)`` lists, without sorting them.
    public static func count(_ index: [NameUse], excluding excluded: Set<FoldedText>) -> Int {
        index.count { !excluded.contains($0.foldedName) }
    }

    /// The names folded once, for the `excluding` of several index calls over one list.
    public static func foldedNames(_ names: [String]) -> Set<FoldedText> {
        Set(names.map(FoldedText.init))
    }

    private static func available(_ index: [NameUse], excluding excluded: Set<FoldedText>) -> [NameUse] {
        index.filter { !excluded.contains($0.foldedName) }
    }

    private static func alphabetical(_ a: NameUse, _ b: NameUse) -> Bool {
        isAlphabeticallyBefore(a.name, b.name)
    }
}
