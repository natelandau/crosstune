import Foundation
import GRDB

/// The store's own settings and sync bookkeeping, with the web client's keys.
public enum MetaKey: String, Sendable {
    /// The `server_seq` the next pull starts after.
    case pullCursor = "pull_cursor"
    /// The `server_seq` the next events pull starts after.
    case eventsCursor = "events_cursor"
    /// How many pushed changes the server refused.
    case invalidChanges = "invalid_changes"
    /// The account's storage usage from the API.
    case storage
    /// A point inside the account's country from the API, null while the country is unknown.
    case countryCenter = "country_center"
    /// Whether this device downloads every ready recording to play without a connection.
    case keepOffline = "keep_offline"
    /// The catalog screen's filters.
    case catalogFilters = "catalog_filters"
    /// Whether list screens show archived tunes.
    case listShowArchived = "list_show_archived"
    /// The Recordings screen's filters.
    case recordingsFilters = "recordings_filters"
    /// Whether the person turned reading with AI off in Settings on this device, and has not allowed it
    /// since. The synced answer cannot say so, as it is no for a person who was never asked too. It only
    /// decides what an import says about a list, never whether something is sent or asked.
    case aiReadingTurnedOff = "ai_reading_turned_off"
    /// The server's answers about AI that this device saw last, by wire name. The settings row cannot say
    /// so while an answer given here waits.
    case serverAIAnswers = "server_ai_answers"
    /// When the last sync run finished.
    case lastSyncedAt = "last_synced_at"
    /// The recordings and scans whose upsert the server refused with ``premiumRequiredReason``. Their
    /// changes stay queued: a scan's for the next push, a recording's until there is room or the
    /// account is Premium.
    case localOnlyRows = "premium_holds"
    /// The tunes this device keeps live through pulls while a queued edit that brings them back
    /// waits, each with the rows a pull kept for it. Stored, not kept in memory, because a tune's
    /// tombstone and its dependents' tombstones can arrive on different pages or across a restart.
    case revivalHolds = "revival_holds"
    /// The recordings and scans this device deleted while their file was not uploaded yet, each
    /// with the `server_seq` the row held at the delete, or null when the row queued its own
    /// delete. The file stays until the server confirms the delete: see
    /// ``StoreWriter/fileDeleteStates(_:in:)``.
    case filesAwaitingDelete = "files_awaiting_delete"
    /// The recordings whose location this device set and has not named yet, each with the
    /// location to name. Stored, so a name the device could not look up offline is looked up
    /// after a restart.
    case placesToName = "places_to_name"
    /// When the server said this account was deleted, a ``Timestamp``. While set, the folder waits
    /// on the account-deleted screen and only the person's Delete removes it.
    case accountDeletedAt = "account_deleted_at"
    /// The device catalog's format, ``DeviceCatalog/formatVersion`` of the build that last
    /// opened it.
    case deviceCatalogFormat = "device_catalog_format"
    /// The account a copy of the device catalog belongs to, nil until a copy starts.
    case deviceCatalogBoundUser = "device_catalog_bound_user"
    /// The account whose copy of the device catalog settled, so the catalog only waits to be
    /// deleted. Counts only while it matches ``deviceCatalogBoundUser``.
    case deviceCatalogSettledInto = "device_catalog_settled_into"
    /// The device's Premium purchase, ``DevicePremium``, in the device store only.
    case devicePremium = "device_premium"
    /// Whether this device bought or restored Premium with no account, in the device store only.
    case boughtWithoutAccount = "bought_without_account"
    /// Whether the person chose Not now on the catalog's account offer, which then never shows
    /// again, in the device store only.
    case catalogOfferAnswered = "catalog_offer_answered"
    /// Whether the account offer after a purchase has shown, in the device store only.
    case afterPurchaseOfferShown = "after_purchase_offer_shown"
    /// How many recordings the device held when the person chose Not now on the account offer
    /// after a purchase, which the Recordings reminder counts on from, in the device store only.
    case afterPurchaseOfferDeclinedAt = "after_purchase_offer_declined_at"
    /// Whether the person answered the Recordings reminder to create an account, which then never
    /// shows again, in the device store only.
    case recordingsReminderAnswered = "recordings_reminder_answered"
    /// The places, as `account_offer_place` values, whose account offer has already been reported
    /// as shown, so each place counts once per device, in the device store only.
    case accountOffersShown = "account_offers_shown"
    /// The value stored under this key, read inside a transaction or a `LiveQuery` fetch.
    public func value<Value: Decodable>(in db: Database, as _: Value.Type = Value.self) throws -> Value? {
        try Meta.value(db, self)
    }
}

/// A stored meta value that does not decode as the type its key holds.
public struct MetaValueUnreadable: Error, CustomStringConvertible {
    public let key: String
    public let storedText: String
    public let expectedType: String
    public let underlying: DecodingError

    public var description: String {
        "expected meta \(key) to decode as \(expectedType), got \(storedText): \(underlying)"
    }
}

enum Meta {
    static func value<Value: Decodable>(_ db: Database, _ key: MetaKey, as _: Value.Type = Value.self) throws
        -> Value?
    {
        guard let text = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [key.rawValue])
        else { return nil }
        do {
            return try JSONDecoder().decode(Value.self, from: Data(text.utf8))
        } catch let error as DecodingError {
            throw MetaValueUnreadable(
                key: key.rawValue, storedText: text, expectedType: "\(Value.self)", underlying: error)
        }
    }

    /// The stored JSON text, for copying a value between stores without decoding it.
    static func text(_ db: Database, _ key: MetaKey) throws -> String? {
        try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [key.rawValue])
    }

    /// Stores JSON text under `key` unless the key already holds a value.
    static func setTextIfAbsent(_ db: Database, _ key: MetaKey, to text: String) throws {
        try db.execute(
            sql: "INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO NOTHING",
            arguments: [key.rawValue, text])
    }

    static func set(_ db: Database, _ key: MetaKey, to value: some Encodable) throws {
        let text = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        // An unchanged value updates no row, so observers of the meta table see no change.
        try db.execute(
            sql: """
                INSERT INTO meta (key, value) VALUES (?, ?)
                ON CONFLICT(key) DO UPDATE SET value = excluded.value WHERE meta.value IS NOT excluded.value
                """,
            arguments: [key.rawValue, text])
    }
}

extension StoreWriter {
    /// The recordings and scans the server refused with ``premiumRequiredReason`` and has not taken
    /// since, read inside a transaction or a `LiveQuery` fetch. A row counts only while its upsert is
    /// still queued. A delete, or a parent's delete that drops the entry, leaves nothing waiting on the
    /// plan, and may bring no result to release it.
    public static func localOnlyRows(in db: Database) throws -> Set<String> {
        let stored = try storedLocalOnlyRows(in: db)
        guard !stored.isEmpty else { return [] }
        typealias Column = OutboxEntry.CodingKeys
        let queued = try String.fetchAll(
            db,
            OutboxEntry.select(Column.rowID).filter(
                SyncTable.fileTables.map(\.rawValue).contains(Column.tableName)
                    && Column.op == OutboxEntry.Operation.upsert.rawValue && stored.contains(Column.rowID)))
        return Set(queued)
    }

    public func addLocalOnlyRows(_ ids: some Sequence<String>) throws {
        let stored = try Self.storedLocalOnlyRows(in: db)
        let next = stored.union(ids)
        if next != stored { try setLocalOnlyRows(next) }
    }

    public func releaseLocalOnlyRows(_ ids: some Sequence<String>) throws {
        let stored = try Self.storedLocalOnlyRows(in: db)
        let next = stored.subtracting(ids)
        if next != stored { try setLocalOnlyRows(next) }
    }

    private static func storedLocalOnlyRows(in db: Database) throws -> Set<String> {
        Set(try Meta.value(db, .localOnlyRows, as: [String].self) ?? [])
    }

    private func setLocalOnlyRows(_ ids: Set<String>) throws {
        try Meta.set(db, .localOnlyRows, to: ids.sorted())
    }
}
