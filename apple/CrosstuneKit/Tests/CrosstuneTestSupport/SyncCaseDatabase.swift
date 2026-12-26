import Foundation
import GRDB
import Testing

@testable import CrosstuneStore

/// Seeds a case's starting database and reads it back as wire rows, for the readers of the
/// fixtures/sync-pull, fixtures/sync-events, fixtures/sync-push-results, fixtures/sync-engine,
/// fixtures/delete-cascade, and fixtures/revival cases.
public enum SyncCaseDatabase {
    /// How an expected outbox entry's `data` compares with the queued one.
    public enum OutboxDataComparison: Sendable {
        /// Every key, as most fixture folders pin it.
        case whole
        /// Only the keys the expected entry lists, as fixtures/revival pins a re-sent row.
        case listedKeys
    }

    public static func seed(_ local: SyncCaseLocalState, in writer: StoreWriter) throws {
        for (table, rows) in local.rows {
            for row in rows { try caseTable(table).insert(row, writer.db) }
        }
        try SharedCaseOutboxEntry.enqueue(local.outbox, in: writer.db)
        try writer.addLocalOnlyRows(local.localOnly ?? [])
        try writer.holdForRevival(local.revivalHolds ?? [])
        try seedKeptRows(local.revivalKeptRows ?? [], in: writer.db)
        try writer.setMeta(.pullCursor, to: local.pullCursor)
        try writer.setMeta(.eventsCursor, to: local.eventsCursor)
    }

    /// Checks the tables `expected` names hold exactly its rows, each on the fields the expected
    /// row carries with timestamps compared by instant, that no row carries a field listed in
    /// `absent_fields`, and that the outbox, the holds that count, the revival holds, and the
    /// cursors match. `outboxData` picks how much of each queued entry's `data` must match.
    public static func expectMatches(
        _ expected: SyncCaseLocalState, in writer: StoreWriter, outboxData: OutboxDataComparison = .whole
    ) throws {
        for (table, expectedRows) in expected.rows {
            let actualRows = try caseTable(table).rows(writer.db)
            let actualByID = Dictionary(uniqueKeysWithValues: actualRows.map { (id(of: $0), $0) })
            #expect(actualByID.keys.sorted() == expectedRows.map(id(of:)).sorted(), "\(table) ids")
            for expectedRow in expectedRows {
                guard let actualRow = actualByID[id(of: expectedRow)] else { continue }
                for (field, value) in expectedRow {
                    guard let actual = actualRow[field] else {
                        Issue.record(
                            "\(table) \(id(of: expectedRow)): field \(field) must be present, expected \(value)")
                        continue
                    }
                    #expect(
                        sameValue(actual, value),
                        "\(table) \(id(of: expectedRow)) \(field): got \(actual), expected \(value)")
                }
            }
        }
        for (table, fields) in expected.absentFields ?? [:] {
            for row in try caseTable(table).rows(writer.db) {
                for field in fields {
                    #expect(
                        row[field] == nil, "\(table) \(id(of: row)): field \(field) must be absent, got \(row[field]!)")
                }
            }
        }
        let queued = try SharedCaseOutboxEntry.queued(in: writer.db)
        #expect(queued.count == expected.outbox.count, "outbox length")
        for (index, (actual, wanted)) in zip(queued, expected.outbox).enumerated() {
            #expect(
                actual.table == wanted.table && actual.rowID == wanted.rowID && actual.op == wanted.op,
                "outbox entry \(index) table, row_id, op: got \(actual), expected \(wanted)")
            #expect(
                Timestamp(iso: actual.updatedAt) == Timestamp(iso: wanted.updatedAt),
                "outbox entry \(index) updated_at: got \(actual.updatedAt), expected \(wanted.updatedAt)")
            let actualData =
                switch outboxData {
                case .whole: actual.data
                case .listedKeys: actual.data?.filter { key, _ in wanted.data?[key] != nil }
                }
            #expect(
                actualData == wanted.data,
                "outbox entry \(index) data: got \(String(describing: actual.data)), expected \(String(describing: wanted.data))"
            )
            #expect(
                actual.cascaded == wanted.cascaded,
                "outbox entry \(index) cascaded: got \(String(describing: actual.cascaded)), expected \(String(describing: wanted.cascaded))"
            )
            #expect(
                actual.resent == wanted.resent,
                "outbox entry \(index) resent: got \(String(describing: actual.resent)), expected \(String(describing: wanted.resent))"
            )
        }
        if let localOnly = expected.localOnly {
            let actual = try StoreWriter.localOnlyRows(in: writer.db).sorted()
            #expect(actual == localOnly.sorted(), "local_only: got \(actual), expected \(localOnly.sorted())")
        }
        if let revivalHolds = expected.revivalHolds {
            let actual = try StoreWriter.revivalHeldTuneIDs(in: writer.db).sorted()
            #expect(
                actual == revivalHolds.sorted(), "revival_holds: got \(actual), expected \(revivalHolds.sorted())")
        }
        if let keptRows = expected.revivalKeptRows {
            let actual = try storedKeptRows(in: writer.db)
            let wanted = try Set(keptRows.map(KeptRowInstant.init))
            #expect(actual == wanted, "revival_kept_rows: got \(actual), expected \(wanted)")
        }
        #expect((try writer.meta(.pullCursor, as: Int64.self) ?? 0) == expected.pullCursor, "pull cursor")
        #expect((try writer.meta(.eventsCursor, as: Int64.self) ?? 0) == expected.eventsCursor, "events cursor")
    }

    /// A kept row with its timestamps as instants, to compare a case's kept rows with the stored
    /// ones in any order.
    private struct KeptRowInstant: Hashable, CustomStringConvertible {
        let table: String
        let id: String
        let updatedAt: Timestamp
        let deletedAt: Timestamp?

        init(table: String, id: String, updatedAt: Timestamp, deletedAt: Timestamp?) {
            self.table = table
            self.id = id
            self.updatedAt = updatedAt
            self.deletedAt = deletedAt
        }

        init(_ kept: SyncCaseLocalState.KeptRow) throws {
            table = kept.table
            id = kept.id
            updatedAt = try #require(Timestamp(iso: kept.updatedAt), "kept row updated_at \(kept.updatedAt)")
            deletedAt = try kept.deletedAt.map { try #require(Timestamp(iso: $0), "kept row deleted_at \($0)") }
        }

        var description: String { "\(table) \(id) \(updatedAt.iso) \(deletedAt?.iso ?? "null")" }
    }

    /// Stores a case's kept rows in the holds. The client keeps the server's row each drops to,
    /// so that row is built from the stored local row: the tombstone with `updated_at` and
    /// `deleted_at` both at the kept row's `deleted_at`, or for a recording kept filed, the row
    /// with `tune_id` cleared. Each kept row's tune must be held.
    private static func seedKeptRows(_ keptRows: [SyncCaseLocalState.KeptRow], in db: Database) throws {
        guard !keptRows.isEmpty else { return }
        var holds = try Meta.value(db, .revivalHolds, as: [RevivalHold].self) ?? []
        for kept in keptRows {
            let table = try #require(SyncTable(rawValue: kept.table), "kept row table \(kept.table)")
            var pulled = try #require(
                try caseTable(kept.table).rows(db).first { id(of: $0) == kept.id },
                "kept row \(kept.table) \(kept.id) must be stored")
            if let deletedAt = kept.deletedAt {
                pulled["updated_at"] = .string(deletedAt)
                pulled["deleted_at"] = .string(deletedAt)
            } else {
                pulled["tune_id"] = .null
            }
            let tuneID = try keptRowTuneID(table: table, id: kept.id, db: db)
            let index = try #require(
                holds.firstIndex { $0.tuneID == tuneID },
                "kept row \(kept.table) \(kept.id): tune \(tuneID) must be held")
            let keptUpdatedAt = try #require(Timestamp(iso: kept.updatedAt), "kept row updated_at \(kept.updatedAt)")
            holds[index].keptRows.append(
                RevivalKeptRow(table: table, id: kept.id, keptUpdatedAt: keptUpdatedAt, pulled: pulled))
        }
        try Meta.set(db, .revivalHolds, to: holds)
    }

    /// The tune a kept row belongs to: the row itself for a tune, its user tune's tune for a
    /// list entry, and its own `tune_id` otherwise.
    private static func keptRowTuneID(table: SyncTable, id: String, db: Database) throws -> String {
        let tuneID: String? =
            switch table {
            case .tunes: id
            case .listItems:
                try String.fetchOne(
                    db,
                    sql: """
                        SELECT user_tunes.tune_id FROM list_items
                        JOIN user_tunes ON user_tunes.id = list_items.user_tune_id
                        WHERE list_items.id = ?
                        """,
                    arguments: [id])
            default:
                try String.fetchOne(db, sql: "SELECT tune_id FROM \(table.rawValue) WHERE id = ?", arguments: [id])
            }
        return try #require(tuneID, "kept row \(table.rawValue) \(id) must name a stored tune")
    }

    private static func storedKeptRows(in db: Database) throws -> Set<KeptRowInstant> {
        let holds = try Meta.value(db, .revivalHolds, as: [RevivalHold].self) ?? []
        return try Set(
            holds.flatMap(\.keptRows).map { kept in
                let deletedAt: Timestamp? =
                    if case .string(let text) = kept.pulled["deleted_at"] {
                        try #require(Timestamp(iso: text) as Timestamp?, "kept row deleted_at \(text)")
                    } else {
                        nil
                    }
                return KeptRowInstant(
                    table: kept.table.rawValue, id: kept.id, updatedAt: kept.keptUpdatedAt, deletedAt: deletedAt)
            })
    }

    private static func id(of row: JSONObject) -> String {
        if case .string(let id) = row["id"] { return id }
        return ""
    }

    private static func sameValue(_ actual: JSONValue, _ expected: JSONValue) -> Bool {
        if case .string(let actualText) = actual, case .string(let expectedText) = expected,
            let actualTime = Timestamp(iso: actualText), let expectedTime = Timestamp(iso: expectedText)
        {
            return actualTime == expectedTime
        }
        return actual == expected
    }

    /// How one table's case rows go into the database and come back out as wire rows.
    private struct CaseTable: Sendable {
        let insert: @Sendable (JSONObject, Database) throws -> Void
        let rows: @Sendable (Database) throws -> [JSONObject]

        static func synced<Record: SyncedRecord>(_: Record.Type) -> (String, CaseTable) {
            (
                Record.table.rawValue,
                CaseTable(
                    insert: { try Record(wire: $0).insert($1) }, rows: { try SyncCaseDatabase.synced(Record.self, $0) })
            )
        }

        static func event<Event: EventRecord>(_: Event.Type) -> (String, CaseTable) {
            (
                Event.table.rawValue,
                CaseTable(
                    insert: { try Event(wire: $0).insert($1) }, rows: { try SyncCaseDatabase.event(Event.self, $0) })
            )
        }
    }

    private static let caseTables: [String: CaseTable] = Dictionary(
        uniqueKeysWithValues: [
            CaseTable.synced(Tune.self),
            CaseTable.synced(UserTune.self),
            CaseTable.synced(TuneList.self),
            CaseTable.synced(ListItem.self),
            CaseTable.synced(RecordingLink.self),
            CaseTable.synced(SavedPlace.self),
            CaseTable.synced(Recording.self),
            CaseTable.synced(ScanRecord.self),
            CaseTable.synced(RecordingLoop.self),
            CaseTable.synced(UserSettings.self),
            CaseTable.synced(Entitlement.self),
            CaseTable.event(PlayEvent.self),
            CaseTable.event(PracticeSession.self),
            CaseTable.event(ScanView.self),
            (
                StatusChange.databaseTableName,
                CaseTable(
                    insert: { try StatusChange(wire: $0).insert($1) },
                    rows: { db in
                        try StatusChange.fetchAll(db).map { try encoded($0, columns: StatusChange.CodingKeys.allCases) }
                    })
            ),
        ])

    private static func caseTable(_ table: String) throws -> CaseTable {
        guard let caseTable = caseTables[table] else { throw UnknownCaseTable(table: table) }
        return caseTable
    }

    /// A synced record's wire form: its modeled fields with the unmodeled ones from `extra`.
    private static func synced<Record: SyncedRecord>(_: Record.Type, _ db: Database) throws -> [JSONObject] {
        try Record.fetchAll(db).map { record in
            var object = try encoded(record, columns: Record.CodingKeys.allCases)
            object["extra"] = nil
            return object.merging(record.extra) { modeled, _ in modeled }
        }
    }

    private static func event<Event: EventRecord>(_: Event.Type, _ db: Database) throws -> [JSONObject] {
        try Event.fetchAll(db).map { try encoded($0, columns: Event.CodingKeys.allCases) }
    }

    /// The record's fields keyed by wire name. Every column is present, a nil one as null, since
    /// synthesized encoding leaves nil optionals out and a stored null must not read as missing.
    private static func encoded(_ record: some Encodable, columns: some Sequence<some CodingKey>) throws
        -> JSONObject
    {
        var object = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(record))
        for column in columns where object[column.stringValue] == nil {
            object[column.stringValue] = .null
        }
        return object
    }
}
