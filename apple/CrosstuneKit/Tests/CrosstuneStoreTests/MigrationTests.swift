import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneStore

/// A store left at `v4` with everything only this device holds: queued changes, a recording in
/// every state the server has not received, one it has, a capture still being written, and
/// their audio. Seeded with SQL against `v4`'s columns, never the record types, which follow
/// the current schema. A later migration that reshapes a seeded column changes the assertions'
/// SQL, never this seed.
private struct V4Fixture {
    let fileIDs: [String]
    let fileNames: [String]
    let outboxRowIDs: [String]
    let outboxSeqs: [Int64]

    init(root: TemporaryRoot, userID: String = "user_a") throws {
        let folder = try CrosstuneStore.folder(for: userID, in: root.url)
        let audio = folder.appending(path: "audio", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
        let pool = try DatabasePool(path: folder.appending(path: "crosstune.sqlite").path(percentEncoded: false))
        try Schema.migrator.migrate(pool, upTo: "v4")

        let states = LocalFileState.notUploaded.map(\.rawValue).sorted() + [LocalFileState.downloaded.rawValue]
        var fileIDs: [String] = []
        var fileNames: [String] = []
        let time = "2026-09-25T12:00:00.000Z"
        try pool.write { db in
            for (index, state) in states.enumerated() {
                let id = newID()
                fileIDs.append(id)
                try db.execute(
                    sql: """
                        INSERT INTO recordings
                            (id, created_at, updated_at, server_seq, source, recorded_at, position, state, extra)
                        VALUES (?, ?, ?, 0, 'capture', ?, ?, 'pending_upload', '{}')
                        """,
                    arguments: [id, time, time, time, index])
                let capturing = state == LocalFileState.capturing.rawValue
                let fileName = capturing ? "\(id).\(CrosstuneStore.captureExtension)" : "\(id).m4a"
                let peaks: String? = capturing ? nil : "\(id).peaks"
                fileNames.append(fileName)
                if let peaks { fileNames.append(peaks) }
                try db.execute(
                    sql: """
                        INSERT INTO recording_files (id, local_state, file_name, peaks_file_name, updated_at)
                        VALUES (?, ?, ?, ?, ?)
                        """,
                    arguments: [id, state, fileName, peaks, time])
            }
            for (table, rowID) in [("tunes", newID()), ("recordings", fileIDs[0])] {
                try db.execute(
                    sql: """
                        INSERT INTO outbox (table_name, row_id, op, updated_at, data)
                        VALUES (?, ?, 'upsert', ?, '{}')
                        """,
                    arguments: [table, rowID, time])
            }
            try db.execute(sql: "INSERT INTO meta (key, value) VALUES ('pull_cursor', '5'), ('keep_offline', 'true')")
        }
        (outboxRowIDs, outboxSeqs) = try pool.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT row_id, seq FROM outbox ORDER BY seq")
            return (rows.map { $0["row_id"] }, rows.map { $0["seq"] })
        }
        try pool.close()
        for name in fileNames {
            try Data([1]).write(to: audio.appending(path: name))
        }
        self.fileIDs = fileIDs
        self.fileNames = fileNames
    }
}

@Test(.timeLimit(.minutes(1))) func migratingFromV4KeepsDeviceOnlyData() async throws {
    let root = TemporaryRoot()
    let fixture = try V4Fixture(root: root)

    let store = try root.open()
    await store.recoverUnnamedFiles()

    let (files, recordings, outboxRowIDs, outboxSeqs) = try await store.read { db in
        (
            try String.fetchSet(db, sql: "SELECT id FROM recording_files"),
            try String.fetchSet(db, sql: "SELECT id FROM recordings"),
            try String.fetchAll(db, sql: "SELECT row_id FROM outbox ORDER BY seq"),
            try Int64.fetchAll(db, sql: "SELECT seq FROM outbox ORDER BY seq")
        )
    }
    #expect(files == Set(fixture.fileIDs))
    #expect(recordings == Set(fixture.fileIDs))
    #expect(try await store.read { db in try db.tableExists("recording_loops") })
    #expect(outboxRowIDs == fixture.outboxRowIDs)
    #expect(outboxSeqs == fixture.outboxSeqs)
    let left = try FileManager.default.contentsOfDirectory(atPath: store.audioFolder.path(percentEncoded: false))
    #expect(Set(left) == Set(fixture.fileNames))
    #expect(try await store.meta(.pullCursor, as: Int.self) == nil, "v10 pulls every row again")
    #expect(try await store.meta(.keepOffline, as: Bool.self) == true)
}

/// A merged migration never changes: a store that already applied it never runs it again, so
/// an edit reaches only new installs and leaves every other store in the old shape.
@Test func theV4SchemaNeverChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v4")
    let schema = try queue.read { db in
        try Row.fetchAll(
            db,
            sql: """
                SELECT type, name, sql FROM sqlite_master
                WHERE name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations' AND sql IS NOT NULL
                ORDER BY name
                """
        )
        .map { row -> String in
            let type: String = row["type"]
            let name: String = row["name"]
            let sql: String = row["sql"]
            // One clause per line keeps the pinned text under the line limit.
            return "\(type) \(name): \(sql.replacingOccurrences(of: ", ", with: ",\n  "))"
        }
        .joined(separator: "\n")
    }
    #expect(schema == v4Schema)
}

/// Same promise as `v4`'s, for the migration that adds loops.
@Test func theV5MigrationNeverChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v4")
    try Schema.migrator.migrate(queue, upTo: "v5")
    let schema = try queue.read { db in
        try Row.fetchAll(
            db,
            sql: """
                SELECT type, name, sql FROM sqlite_master
                WHERE tbl_name = 'recording_loops' AND sql IS NOT NULL
                ORDER BY name
                """
        )
        .map { row -> String in
            let type: String = row["type"]
            let name: String = row["name"]
            let sql: String = row["sql"]
            return "\(type) \(name): \(sql.replacingOccurrences(of: ", ", with: ",\n  "))"
        }
        .joined(separator: "\n")
    }
    #expect(schema == v5LoopsSchema)
}

@Test func theV6MigrationDropsTheLinkLabelAndKeepsRowsAndQueuedChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v5")
    let time = "2026-09-25T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO recording_links
                    (id, created_at, updated_at, server_seq, tune_id, url, provider, title, label, position, extra)
                VALUES ('link-1', ?, ?, 0, 'tune-1', 'https://youtu.be/x', 'youtube', 'Jam', 'slow version', 0, '{}')
                """,
            arguments: [time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('recording_links', 'link-1', 'upsert', ?, '{"url":"https://youtu.be/x","label":"slow version"}'),
                    ('recording_links', 'link-2', 'delete', ?, NULL),
                    ('recordings', 'rec-1', 'upsert', ?, '{"label":"A part"}')
                """,
            arguments: [time, time, time])
    }

    try Schema.migrator.migrate(queue, upTo: "v6")

    try queue.read { db in
        #expect(try db.columns(in: "recording_links").map(\.name).contains("label") == false)
        #expect(try String.fetchOne(db, sql: "SELECT title FROM recording_links WHERE id = 'link-1'") == "Jam")
        let data = try String?.fetchAll(db, sql: "SELECT data FROM outbox ORDER BY seq")
        #expect(data == [#"{"url":"https://youtu.be/x"}"#, nil, #"{"label":"A part"}"#])
    }
}

@Test func theV7MigrationAddsSearchProvidersAndKeepsRowsAndQueuedChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v6")
    let time = "2026-09-25T12:00:00.000Z"
    try queue.write { db in
        // `s-2` was pulled after the server added the field, so this build kept it in `extra`.
        try db.execute(
            sql: """
                INSERT INTO user_settings
                    (id, created_at, updated_at, server_seq, audio_quality, instruments, extra)
                VALUES
                    ('s-1', ?, ?, 0, 'high', '["violin"]', '{}'),
                    ('s-2', ?, ?, 3, 'standard', '[]', '{"search_providers":["tidal"],"theme":"dark"}')
                """,
            arguments: [time, time, time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('user_settings', 's-1', 'upsert', ?, '{"instruments":["violin"]}'),
                    ('user_settings', 's-2', 'upsert', ?, '{"search_providers":["tidal"],"theme":"dark"}'),
                    ('user_settings', 's-3', 'delete', ?, NULL),
                    ('user_settings', 's-4', 'upsert', ?, '{"instruments":[]}'),
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam"}')
                """,
            arguments: [time, time, time, time, time])
    }

    try Schema.migrator.migrate(queue, upTo: "v7")

    let everyService = #"["apple_music","tidal","internet_archive","youtube","spotify","bandcamp","soundcloud"]"#
    try queue.read { db in
        let rows = try Row.fetchAll(db, sql: "SELECT search_providers, extra FROM user_settings ORDER BY id")
        #expect(rows.map { $0["search_providers"] as String } == [everyService, #"["tidal"]"#])
        #expect(rows.map { $0["extra"] as String } == ["{}", #"{"theme":"dark"}"#])

        let data = try String?.fetchAll(db, sql: "SELECT data FROM outbox ORDER BY seq")
        #expect(
            data == [
                #"{"instruments":["violin"],"search_providers":"# + everyService + "}",
                #"{"search_providers":["tidal"],"theme":"dark"}"#,
                nil,
                // No row to read, so the queued change takes the default.
                #"{"instruments":[],"search_providers":"# + everyService + "}",
                #"{"title":"Jam"}"#,
            ])
    }
}

/// Same promise as `v4`'s, for the migration that adds search providers.
@Test func theV7MigrationNeverChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v6")
    try Schema.migrator.migrate(queue, upTo: "v7")
    let schema = try queue.read { db in
        try Row.fetchAll(
            db,
            sql: """
                SELECT name, sql FROM sqlite_master
                WHERE tbl_name = 'user_settings' AND type = 'table'
                """
        )
        .map { row -> String in
            let sql: String = row["sql"]
            return sql.replacingOccurrences(of: ", ", with: ",\n  ")
        }
        .joined(separator: "\n")
    }
    #expect(schema == v7UserSettingsSchema)
}

@Test func theV8MigrationAddsPlaySourcesAndKeepsRowsAndQueuedChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v7")
    let time = "2026-09-25T12:00:00.000Z"
    try queue.write { db in
        // Rows pulled after the server added the fields kept them in `extra`.
        try db.execute(
            sql: """
                INSERT INTO user_tunes
                    (id, created_at, updated_at, server_seq, tune_id, status, extra)
                VALUES
                    ('ut-1', ?, ?, 0, 't-1', 'learning', '{}'),
                    ('ut-2', ?, ?, 3, 't-1', 'learning', '{"play_link_id":"link-1","theme":"dark"}')
                """,
            arguments: [time, time, time, time])
        try db.execute(
            sql: """
                INSERT INTO user_settings
                    (id, created_at, updated_at, server_seq, audio_quality, instruments, extra)
                VALUES
                    ('s-1', ?, ?, 0, 'high', '[]', '{}'),
                    ('s-2', ?, ?, 3, 'standard', '[]', '{"play_first":"apple_music","theme":"dark"}')
                """,
            arguments: [time, time, time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('user_tunes', 'ut-1', 'upsert', ?, '{"status":"learning"}'),
                    ('user_tunes', 'ut-2', 'upsert', ?, '{"play_link_id":"link-1","status":"learning"}'),
                    ('user_tunes', 'ut-3', 'delete', ?, NULL),
                    ('user_settings', 's-1', 'upsert', ?, '{"instruments":[]}'),
                    ('user_settings', 's-2', 'upsert', ?, '{"play_first":"apple_music","theme":"dark"}'),
                    ('user_settings', 's-3', 'upsert', ?, '{"instruments":["violin"]}'),
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam"}')
                """,
            arguments: [time, time, time, time, time, time, time])
    }

    try Schema.migrator.migrate(queue, upTo: "v8")

    try queue.read { db in
        let tunes = try Row.fetchAll(
            db, sql: "SELECT play_recording_id, play_link_id, extra FROM user_tunes ORDER BY id")
        #expect(tunes.map { $0["play_recording_id"] as String? } == [nil, nil])
        #expect(tunes.map { $0["play_link_id"] as String? } == [nil, "link-1"])
        #expect(tunes.map { $0["extra"] as String } == ["{}", #"{"theme":"dark"}"#])
        // Read as rows, since the record follows the current schema and later migrations add
        // columns.
        let settings = try Row.fetchAll(
            db, sql: "SELECT play_first, audio_quality, extra FROM user_settings ORDER BY id")
        #expect(settings.map { $0["play_first"] as String } == ["recordings", "apple_music"])
        #expect(settings.map { $0["audio_quality"] as String } == ["high", "standard"])
        #expect(settings.map { $0["extra"] as String } == ["{}", #"{"theme":"dark"}"#])

        let data = try String?.fetchAll(db, sql: "SELECT data FROM outbox ORDER BY seq")
        #expect(
            data == [
                #"{"status":"learning","play_recording_id":null,"play_link_id":null}"#,
                #"{"play_link_id":"link-1","status":"learning","play_recording_id":null}"#,
                nil,
                #"{"instruments":[],"play_first":"recordings"}"#,
                #"{"play_first":"apple_music","theme":"dark"}"#,
                // No row to read, so the queued change takes the default.
                #"{"instruments":["violin"],"play_first":"recordings"}"#,
                #"{"title":"Jam"}"#,
            ])
    }
}

@Test func theV9MigrationAddsOriginAndKeepsRowsAndQueuedChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v8")
    let time = "2026-09-25T12:00:00.000Z"
    try queue.write { db in
        // Rows pulled after the server added the fields kept them in `extra`.
        try db.execute(
            sql: """
                INSERT INTO recordings
                    (id, created_at, updated_at, server_seq, source, recorded_at, position, state, extra)
                VALUES
                    ('r-1', ?, ?, 0, 'microphone', ?, 0, 'ready', '{}'),
                    ('r-2', ?, ?, 3, 'import', ?, 1, 'ready',
                        '{"origin":"slippery_hill","origin_url":"https://www.slippery-hill.com/recordings/1","theme":"dark"}')
                """,
            arguments: [time, time, time, time, time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('recordings', 'r-1', 'upsert', ?, '{"label":"Recording 1"}'),
                    ('recordings', 'r-2', 'upsert', ?, '{"label":"Recording 2"}'),
                    ('recordings', 'r-3', 'delete', ?, NULL),
                    ('recordings', 'r-4', 'upsert', ?, '{"label":"Recording 4"}'),
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam"}')
                """,
            arguments: [time, time, time, time, time])
    }

    try Schema.migrator.migrate(queue, upTo: "v9")

    try queue.read { db in
        let rows = try Row.fetchAll(db, sql: "SELECT origin, origin_url, extra FROM recordings ORDER BY id")
        #expect(rows.map { $0["origin"] as String } == ["own", "slippery_hill"])
        #expect(rows.map { $0["origin_url"] as String? } == [nil, "https://www.slippery-hill.com/recordings/1"])
        #expect(rows.map { $0["extra"] as String } == ["{}", #"{"theme":"dark"}"#])

        let data = try String?.fetchAll(db, sql: "SELECT data FROM outbox ORDER BY seq")
        #expect(
            data == [
                #"{"label":"Recording 1","origin":"own","origin_url":null}"#,
                #"{"label":"Recording 2","origin":"slippery_hill","origin_url":"https://www.slippery-hill.com/recordings/1"}"#,
                nil,
                // No row to read, so the queued change takes the default.
                #"{"label":"Recording 4","origin":"own","origin_url":null}"#,
                #"{"title":"Jam"}"#,
            ])
    }
}

@Test func theV20MigrationAddsPlaceColumnsAndKeepsRowsAndQueuedChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v19")
    let time = "2026-09-25T12:00:00.000Z"
    try queue.write { db in
        // `r-2` was pulled after the server added the fields, so they sit in `extra`.
        try db.execute(
            sql: """
                INSERT INTO recordings
                    (id, created_at, updated_at, server_seq, source, added_at, position, state, extra)
                VALUES
                    ('r-1', ?, ?, 0, 'microphone', ?, 0, 'ready', '{}'),
                    ('r-2', ?, ?, 3, 'microphone', ?, 1, 'ready',
                        '{"notes":"Cold hands","players":"Ann, Bo","place_name":"Denver, CO","place_lat":39.7392,"place_lon":-104.9903,"place_accuracy_m":12,"theme":"dark"}')
                """,
            arguments: [time, time, time, time, time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('recordings', 'r-1', 'upsert', ?, '{"label":"Recording 1","notes":"Kept"}'),
                    ('recordings', 'r-2', 'upsert', ?, '{"label":"Recording 2"}'),
                    ('recordings', 'r-3', 'delete', ?, NULL),
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam"}')
                """,
            arguments: [time, time, time, time])
    }

    try Schema.migrator.migrate(queue, upTo: "v20")

    try queue.read { db in
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT notes, players, place_name, place_lat, place_lon, place_accuracy_m, extra
                FROM recordings ORDER BY id
                """)
        #expect(rows.map { $0["notes"] as String? } == [nil, "Cold hands"])
        #expect(rows.map { $0["players"] as String? } == [nil, "Ann, Bo"])
        #expect(rows.map { $0["place_name"] as String? } == [nil, "Denver, CO"])
        #expect(rows.map { $0["place_lat"] as Double? } == [nil, 39.7392])
        #expect(rows.map { $0["place_lon"] as Double? } == [nil, -104.9903])
        #expect(rows.map { $0["place_accuracy_m"] as Int? } == [nil, 12])
        #expect(rows.map { $0["extra"] as String } == ["{}", #"{"theme":"dark"}"#])

        let data = try String?.fetchAll(db, sql: "SELECT data FROM outbox ORDER BY seq")
        #expect(
            data == [
                #"{"label":"Recording 1","notes":"Kept","players":null,"place_name":null,"place_lat":null,"place_lon":null,"place_accuracy_m":null}"#,
                #"{"label":"Recording 2","notes":"Cold hands","players":"Ann, Bo","place_name":"Denver, CO","place_lat":39.7392,"place_lon":-104.9903,"place_accuracy_m":12}"#,
                nil,
                #"{"title":"Jam"}"#,
            ])
    }
}

@Test func theV20MigrationDropsPulledPlaceFieldsOfTheWrongType() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v19")
    let time = "2026-09-25T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO recordings
                    (id, created_at, updated_at, server_seq, source, added_at, position, state, extra)
                VALUES ('r-1', ?, ?, 3, 'microphone', ?, 0, 'ready',
                    '{"notes":7,"place_name":"Denver, CO","place_lat":"39.7392","place_lon":"-104.9903","place_accuracy_m":12.5,"theme":"dark"}')
                """,
            arguments: [time, time, time])
    }

    try Schema.migrator.migrate(queue, upTo: "v20")

    try queue.read { db in
        let row = try #require(
            try Row.fetchOne(
                db,
                sql: """
                    SELECT notes, place_name, place_lat, place_lon, place_accuracy_m, extra
                    FROM recordings
                    """))
        #expect(row["notes"] as String? == nil)
        #expect(row["place_name"] as String? == "Denver, CO")
        #expect(row["place_lat"] as Double? == nil)
        #expect(row["place_lon"] as Double? == nil)
        #expect(row["place_accuracy_m"] as Int? == nil)
        #expect(row["extra"] as String == #"{"theme":"dark"}"#)
    }
}

@Test func migratesPlacesTableAndRecordingLinkColumns() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v20")
    let time = "2026-09-25T12:00:00.000Z"
    try queue.write { db in
        // `r-4` was pulled after the server added the fields, so they sit in `extra`.
        try db.execute(
            sql: """
                INSERT INTO recordings
                    (id, created_at, updated_at, server_seq, source, added_at, position, state,
                     place_name, place_lat, place_lon, place_accuracy_m, extra)
                VALUES
                    ('r-1', ?, ?, 0, 'microphone', ?, 0, 'ready', NULL, NULL, NULL, NULL, '{}'),
                    ('r-2', ?, ?, 0, 'microphone', ?, 1, 'ready', NULL, 1.5, 2.5, 9, '{}'),
                    ('r-3', ?, ?, 0, 'upload', ?, 2, 'ready', NULL, 1.5, 2.5, NULL, '{}'),
                    ('r-4', ?, ?, 3, 'microphone', ?, 3, 'ready', 'Denver, CO', 1.5, 2.5, NULL,
                        '{"place_id":"p-1","place_origin":"picked","theme":"dark"}')
                """,
            arguments: StatementArguments(Array(repeating: time, count: 12)))
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('recordings', 'r-2', 'upsert', ?, '{"label":"Recording 2"}'),
                    ('recordings', 'r-3', 'delete', ?, NULL)
                """,
            arguments: [time, time])
        try db.execute(sql: "INSERT INTO meta (key, value) VALUES ('pull_cursor', '40')")
    }

    try Schema.migrator.migrate(queue, upTo: "v21")

    try queue.read { db in
        #expect(try db.tableExists("places"))
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'pull_cursor'") == nil)
        let columns = try db.columns(in: "places").map(\.name)
        #expect(
            Set(columns).isSuperset(of: [
                "id", "name", "lat", "lon", "address", "apple_place_id", "created_at", "updated_at",
                "deleted_at", "server_seq", "extra",
            ]))
        let rows = try Row.fetchAll(db, sql: "SELECT place_id, place_origin, extra FROM recordings ORDER BY id")
        #expect(rows.map { $0["place_id"] as String? } == [nil, nil, nil, "p-1"])
        #expect(rows.map { $0["place_origin"] as String? } == [nil, "device", "file", "picked"])
        #expect(rows.map { $0["extra"] as String } == ["{}", "{}", "{}", #"{"theme":"dark"}"#])
        let data = try String?.fetchAll(db, sql: "SELECT data FROM outbox ORDER BY seq")
        #expect(data == [#"{"label":"Recording 2","place_id":null,"place_origin":"device"}"#, nil])
    }
}

@Test func theV11MigrationSplitsTheRecordingDateAndKeepsRowsAndQueuedChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v10")
    let time = "2026-09-25T12:00:00.000Z"
    let played = "2026-09-20T18:04:11.000Z"
    try queue.write { db in
        // `r-4` was pulled after the server split the date, so this build kept the new fields
        // in `extra`.
        try db.execute(
            sql: """
                INSERT INTO recordings
                    (id, created_at, updated_at, server_seq, source, recorded_at, position, state, extra)
                VALUES
                    ('r-1', ?, ?, 0, 'microphone', ?, 0, 'ready', '{}'),
                    ('r-2', ?, ?, 0, 'upload', ?, 1, 'ready', '{}'),
                    ('r-3', ?, ?, 0, 'import', ?, 2, 'ready', '{}'),
                    ('r-4', ?, ?, 3, 'import', '1937-01-01T00:00:00.000Z', 3, 'ready',
                        '{"added_at":"2026-09-24T09:00:00.000Z","recorded_precision":"year","theme":"dark"}')
                """,
            arguments: [time, time, played, time, time, played, time, time, played, time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('recordings', 'r-1', 'upsert', ?, '{"label":"Recording 1","recorded_at":"\(played)","source":"microphone"}'),
                    ('recordings', 'r-2', 'upsert', ?, '{"label":"Recording 2","recorded_at":"\(played)","source":"upload"}'),
                    ('recordings', 'r-3', 'delete', ?, NULL),
                    ('recordings', 'r-4', 'upsert', ?,
                        '{"added_at":"2026-09-24T09:00:00.000Z","recorded_at":"1937-01-01T00:00:00.000Z","recorded_precision":"year","source":"import"}'),
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam","recorded_at":"x"}')
                """,
            arguments: [time, time, time, time, time])
    }

    try Schema.migrator.migrate(queue, upTo: "v11")

    try queue.read { db in
        let rows = try Row.fetchAll(
            db, sql: "SELECT added_at, recorded_at, recorded_precision, extra FROM recordings ORDER BY id")
        #expect(rows.map { $0["added_at"] as String } == [played, played, played, "2026-09-24T09:00:00.000Z"])
        #expect(rows.map { $0["recorded_at"] as String? } == [played, nil, nil, "1937-01-01T00:00:00.000Z"])
        #expect(rows.map { $0["recorded_precision"] as String? } == ["time", nil, nil, "year"])
        #expect(rows.map { $0["extra"] as String } == ["{}", "{}", "{}", #"{"theme":"dark"}"#])

        let data = try String?.fetchAll(db, sql: "SELECT data FROM outbox ORDER BY seq")
        #expect(
            data == [
                #"{"label":"Recording 1","recorded_at":"\#(played)","source":"microphone","added_at":"\#(played)","recorded_precision":"time"}"#,
                #"{"label":"Recording 2","recorded_at":null,"source":"upload","added_at":"\#(played)","recorded_precision":null}"#,
                nil,
                // Already in the new shape, so left as queued.
                #"{"added_at":"2026-09-24T09:00:00.000Z","recorded_at":"1937-01-01T00:00:00.000Z","recorded_precision":"year","source":"import"}"#,
                #"{"title":"Jam","recorded_at":"x"}"#,
            ])
    }

    // A later migration adds columns the model reads, so the rows decode once fully migrated.
    try Schema.migrator.migrate(queue)

    try queue.read { db in
        let recording = try #require(try Recording.fetchOne(db, key: "r-1"))
        #expect(recording.addedAt == Timestamp(iso: played))
        #expect(recording.recordedAt == Timestamp(iso: played))
        #expect(recording.recordedPrecision == "time")
        let upload = try #require(try Recording.fetchOne(db, key: "r-2"))
        #expect(upload.addedAt == Timestamp(iso: played))
        #expect(upload.recordedAt == nil)
        #expect(upload.recordedPrecision == nil)
        let pulled = try #require(try Recording.fetchOne(db, key: "r-4"))
        #expect(pulled.recordedPrecision == "year")
        #expect(pulled.extra == ["theme": .string("dark")])
    }
}

@Test func migratingToV12KeepsRowsAndQueuedChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v11")
    let time = "2026-09-25T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO tunes
                    (id, created_at, updated_at, server_seq, title, alternate_titles, modes, is_crooked, tunings, extra)
                VALUES ('t-1', ?, ?, 4, 'Jam', '[]', '[]', 0, '{}', '{}')
                """,
            arguments: [time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam"}'),
                    ('user_tunes', 'ut-1', 'delete', ?, NULL)
                """,
            arguments: [time, time])
        try db.execute(sql: "INSERT INTO meta (key, value) VALUES ('pull_cursor', '4')")
    }
    let before = try queue.read { db in
        try Row.fetchAll(db, sql: "SELECT * FROM outbox ORDER BY seq")
    }

    try Schema.migrator.migrate(queue, upTo: "v12")

    try queue.read { (db: Database) throws in
        #expect(try String.fetchAll(db, sql: "SELECT title FROM tunes") == ["Jam"])
        #expect(try Row.fetchAll(db, sql: "SELECT * FROM outbox ORDER BY seq") == before)
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'pull_cursor'") == "4")
        for table in ["play_events", "practice_sessions", "status_changes"] {
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)") == 0)
        }
    }
}

/// Same promise as `v4`'s, for the migration that adds the history tables, which is all it adds.
@Test func theV12MigrationNeverChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v11")
    let objects = """
        SELECT type, name, sql FROM sqlite_master
        WHERE name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations' AND sql IS NOT NULL
        ORDER BY name
        """
    let before = try queue.read { db in try Row.fetchAll(db, sql: objects) }
    try Schema.migrator.migrate(queue, upTo: "v12")
    let added = try queue.read { db in
        try Row.fetchAll(db, sql: objects)
            .filter { !before.contains($0) }
            .map { row -> String in
                let type: String = row["type"]
                let name: String = row["name"]
                let sql: String = row["sql"]
                return "\(type) \(name): \(sql.replacingOccurrences(of: ", ", with: ",\n  "))"
            }
            .joined(separator: "\n")
    }
    #expect(added == v12Schema)
}

@Test func migratingToV13KeepsAPendingScanItsImageAndItsQueuedChange() async throws {
    let root = TemporaryRoot()
    let folder = try CrosstuneStore.folder(for: "user_a", in: root.url)
    let scans = folder.appending(path: "scans", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: scans, withIntermediateDirectories: true)
    let pool = try DatabasePool(path: folder.appending(path: "crosstune.sqlite").path(percentEncoded: false))
    try Schema.migrator.migrate(pool, upTo: "v12")
    let time = "2026-09-25T12:00:00.000Z"
    try await pool.write { db in
        try db.execute(
            sql: """
                INSERT INTO tunes
                    (id, created_at, updated_at, server_seq, title, alternate_titles, modes, is_crooked, tunings, extra)
                VALUES ('t-1', ?, ?, 0, 'Jam', '[]', '[]', 0, '{}', '{}')
                """,
            arguments: [time, time])
        try db.execute(
            sql: """
                INSERT INTO notation_pages
                    (id, created_at, updated_at, server_seq, tune_id, position, width, height, state, extra)
                VALUES ('p-1', ?, ?, 0, 't-1', 0, 3, 4, 'pending_upload', '{}')
                """,
            arguments: [time, time])
        try db.execute(
            sql: "INSERT INTO notation_files (page_id, file_name, origin) VALUES ('p-1', 'p-1-a.jpg', 'captured')")
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam"}'),
                    ('notation_pages', 'p-1', 'upsert', ?, '{"tune_id":"t-1","position":0,"width":3,"height":4}'),
                    ('notation_pages', 'p-0', 'delete', ?, NULL),
                    ('lists', 'l-1', 'upsert', ?, '{"name":"Set"}')
                """,
            arguments: [time, time, time, time])
        try db.execute(sql: "INSERT INTO meta (key, value) VALUES ('pull_cursor', '4')")
    }
    let outbox = "SELECT seq, row_id, op, updated_at, data, table_name FROM outbox ORDER BY seq"
    let before = try await pool.read { db in try Row.fetchAll(db, sql: outbox).map { Array($0.databaseValues) } }
    try Schema.migrator.migrate(pool, upTo: "v13")
    // Read before the store opens, since a later migration pulls every row again.
    let cursor = try await pool.read { db in try MetaKey.pullCursor.value(in: db, as: Int.self) }
    #expect(cursor == 4, "the rows move, so nothing is pulled again")
    try pool.close()
    try Data([1]).write(to: scans.appending(path: "p-1-a.jpg"))

    let store = try root.open()
    await store.recoverUnnamedFiles()

    let scan = try #require(try await store.read { db in try ScanRecord.fetchOne(db, key: "p-1") })
    #expect(scan.state == ScanRecord.pendingUpload)
    #expect(scan.tuneID == "t-1")
    let file = try #require(try await store.read { db in try ScanFile.fetchOne(db, key: "p-1") })
    #expect(file == ScanFile(scanID: "p-1", fileName: "p-1-a.jpg", origin: .captured))
    let image = store.scansFolder.appending(path: "p-1-a.jpg")
    #expect(FileManager.default.fileExists(atPath: image.path(percentEncoded: false)))
    #expect(try await store.idsServerLacks().contains("p-1"))

    let after = try await store.read { db in try Row.fetchAll(db, sql: outbox).map { Array($0.databaseValues) } }
    // Every column but the table name stays as it was, `seq` included, so the queue keeps its order.
    #expect(after.map { $0.dropLast() } == before.map { $0.dropLast() })
    #expect(after.map { $0.last.flatMap(String.fromDatabaseValue) } == ["tunes", "scans", "scans", "lists"])
    let queued = try await store.pendingChanges(limit: 10)
    #expect(queued.map(\.tableName) == [.tunes, .scans, .scans, .lists])
}

/// Same promise as `v4`'s, for the migration that renames notation pages to scans.
@Test func theV13MigrationNeverChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v12")
    let objects = """
        SELECT type, name, sql FROM sqlite_master
        WHERE name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations' AND sql IS NOT NULL
        ORDER BY name
        """
    func described(_ rows: [Row]) -> String {
        rows.map { row -> String in
            let type: String = row["type"]
            let name: String = row["name"]
            let sql: String = row["sql"]
            return "\(type) \(name): \(sql.replacingOccurrences(of: ", ", with: ",\n  "))"
        }
        .joined(separator: "\n")
    }
    let before = try queue.read { db in try Row.fetchAll(db, sql: objects) }
    try Schema.migrator.migrate(queue, upTo: "v13")
    let after = try queue.read { db in try Row.fetchAll(db, sql: objects) }
    #expect(described(before.filter { !after.contains($0) }) == v13Removed)
    #expect(described(after.filter { !before.contains($0) }) == v13Added)
}

@Test func migratingToV14KeepsRowsQueuedChangesAndBothCursors() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v13")
    let time = "2026-09-25T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO tunes
                    (id, created_at, updated_at, server_seq, title, alternate_titles, modes, is_crooked, tunings, extra)
                VALUES ('t-1', ?, ?, 4, 'Jam', '[]', '[]', 0, '{}', '{}')
                """,
            arguments: [time, time])
        try db.execute(
            sql: """
                INSERT INTO play_events (id, server_seq, created_at, context, started_at, listened_ms, recording_id)
                VALUES ('p-1', NULL, ?, 'row', ?, 12000, 'r-1')
                """,
            arguments: [time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam"}'),
                    ('play_events', 'p-1', 'upsert', ?, '{"context":"row"}'),
                    ('user_tunes', 'ut-1', 'delete', ?, NULL)
                """,
            arguments: [time, time, time])
        try db.execute(sql: "INSERT INTO meta (key, value) VALUES ('pull_cursor', '4'), ('events_cursor', '9')")
    }
    let outbox = "SELECT * FROM outbox ORDER BY seq"
    let before = try queue.read { db in try Row.fetchAll(db, sql: outbox) }

    try Schema.migrator.migrate(queue, upTo: "v14")

    try queue.read { (db: Database) throws in
        #expect(try String.fetchAll(db, sql: "SELECT title FROM tunes") == ["Jam"])
        #expect(try String.fetchAll(db, sql: "SELECT id FROM play_events") == ["p-1"])
        #expect(try Row.fetchAll(db, sql: outbox) == before)
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM scan_views") == 0)
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'pull_cursor'") == "4")
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'events_cursor'") == "9")
    }
}

/// Same promise as `v4`'s, for the migration that adds the scan views table, which is all it adds.
@Test func theV14MigrationNeverChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v13")
    let objects = """
        SELECT type, name, sql FROM sqlite_master
        WHERE name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations' AND sql IS NOT NULL
        ORDER BY name
        """
    let before = try queue.read { db in try Row.fetchAll(db, sql: objects) }
    try Schema.migrator.migrate(queue, upTo: "v14")
    let after = try queue.read { db in try Row.fetchAll(db, sql: objects) }
    #expect(after.count(where: { before.contains($0) }) == before.count, "nothing is removed or changed")
    let added = after.filter { !before.contains($0) }
        .map { row -> String in
            let type: String = row["type"]
            let name: String = row["name"]
            let sql: String = row["sql"]
            return "\(type) \(name): \(sql.replacingOccurrences(of: ", ", with: ",\n  "))"
        }
        .joined(separator: "\n")
    #expect(added == v14Schema)
}

private let v14Schema = """
    table scan_views: CREATE TABLE "scan_views" ("id" TEXT PRIMARY KEY NOT NULL,
      "server_seq" INTEGER,
      "created_at" TEXT NOT NULL,
      "tune_id" TEXT NOT NULL,
      "context" TEXT NOT NULL,
      "list_id" TEXT,
      "started_at" TEXT NOT NULL,
      "viewed_ms" INTEGER NOT NULL)
    index scan_views_on_started_at: CREATE INDEX "scan_views_on_started_at" ON "scan_views"("started_at")
    """

/// The `notation_pages` and `notation_files` shapes here are what `v10` creates, so this also
/// pins `v10`'s output.
private let v13Removed = """
    table notation_files: CREATE TABLE "notation_files" ("page_id" TEXT PRIMARY KEY NOT NULL,
      "file_name" TEXT NOT NULL,
      "origin" TEXT NOT NULL,
      "error" TEXT,
      "upload_attempts" INTEGER NOT NULL DEFAULT 0,
      "next_attempt_at" TEXT)
    table notation_pages: CREATE TABLE "notation_pages" ("id" TEXT PRIMARY KEY NOT NULL,
      "created_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "deleted_at" TEXT,
      "server_seq" INTEGER NOT NULL,
      "tune_id" TEXT NOT NULL,
      "position" INTEGER NOT NULL,
      "width" INTEGER NOT NULL,
      "height" INTEGER NOT NULL,
      "state" TEXT NOT NULL,
      "file_bytes" INTEGER,
      "extra" TEXT NOT NULL)
    index notation_pages_on_tune_id: CREATE INDEX "notation_pages_on_tune_id" ON "notation_pages"("tune_id")
    """

private let v13Added = """
    table scan_files: CREATE TABLE "scan_files" ("scan_id" TEXT PRIMARY KEY NOT NULL,
      "file_name" TEXT NOT NULL,
      "origin" TEXT NOT NULL,
      "error" TEXT,
      "upload_attempts" INTEGER NOT NULL DEFAULT 0,
      "next_attempt_at" TEXT)
    table scans: CREATE TABLE "scans" ("id" TEXT PRIMARY KEY NOT NULL,
      "created_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "deleted_at" TEXT,
      "server_seq" INTEGER NOT NULL,
      "tune_id" TEXT NOT NULL,
      "position" INTEGER NOT NULL,
      "width" INTEGER NOT NULL,
      "height" INTEGER NOT NULL,
      "state" TEXT NOT NULL,
      "file_bytes" INTEGER,
      "extra" TEXT NOT NULL)
    index scans_on_tune_id: CREATE INDEX "scans_on_tune_id" ON "scans"("tune_id")
    """

private let v12Schema = """
    table play_events: CREATE TABLE "play_events" ("id" TEXT PRIMARY KEY NOT NULL,
      "server_seq" INTEGER,
      "created_at" TEXT NOT NULL,
      "context" TEXT NOT NULL,
      "started_at" TEXT NOT NULL,
      "listened_ms" INTEGER NOT NULL,
      "recording_id" TEXT,
      "link_id" TEXT,
      "list_id" TEXT,
      "tune_id" TEXT)
    index play_events_on_started_at: CREATE INDEX "play_events_on_started_at" ON "play_events"("started_at")
    table practice_sessions: CREATE TABLE "practice_sessions" ("id" TEXT PRIMARY KEY NOT NULL,
      "server_seq" INTEGER,
      "created_at" TEXT NOT NULL,
      "recording_id" TEXT NOT NULL,
      "tune_id" TEXT,
      "started_at" TEXT NOT NULL,
      "duration_ms" INTEGER NOT NULL,
      "speed_percent" INTEGER NOT NULL,
      "pitch_cents" INTEGER NOT NULL,
      "loop_ids" TEXT NOT NULL)
    index practice_sessions_on_started_at: CREATE INDEX "practice_sessions_on_started_at" ON "practice_sessions"("started_at")
    table status_changes: CREATE TABLE "status_changes" ("id" TEXT PRIMARY KEY NOT NULL,
      "server_seq" INTEGER NOT NULL,
      "user_tune_id" TEXT NOT NULL,
      "from_status" TEXT,
      "to_status" TEXT NOT NULL,
      "changed_at" TEXT NOT NULL)
    index status_changes_on_changed_at: CREATE INDEX "status_changes_on_changed_at" ON "status_changes"("changed_at")
    """

private let v5LoopsSchema = """
    table recording_loops: CREATE TABLE "recording_loops" ("id" TEXT PRIMARY KEY NOT NULL,
      "created_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "deleted_at" TEXT,
      "server_seq" INTEGER NOT NULL,
      "recording_id" TEXT NOT NULL,
      "label" TEXT,
      "start_ms" INTEGER NOT NULL,
      "end_ms" INTEGER NOT NULL,
      "color" INTEGER NOT NULL,
      "extra" TEXT NOT NULL)
    index recording_loops_on_recording_id: CREATE INDEX "recording_loops_on_recording_id" ON "recording_loops"("recording_id")
    """

private let v4Schema = """
    table list_items: CREATE TABLE "list_items" ("id" TEXT PRIMARY KEY NOT NULL,
      "created_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "deleted_at" TEXT,
      "server_seq" INTEGER NOT NULL,
      "list_id" TEXT NOT NULL,
      "user_tune_id" TEXT NOT NULL,
      "position" INTEGER NOT NULL,
      "extra" TEXT NOT NULL)
    index list_items_on_list_id: CREATE INDEX "list_items_on_list_id" ON "list_items"("list_id")
    index list_items_on_user_tune_id: CREATE INDEX "list_items_on_user_tune_id" ON "list_items"("user_tune_id")
    table lists: CREATE TABLE "lists" ("id" TEXT PRIMARY KEY NOT NULL,
      "created_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "deleted_at" TEXT,
      "server_seq" INTEGER NOT NULL,
      "name" TEXT NOT NULL,
      "position" INTEGER NOT NULL,
      "extra" TEXT NOT NULL)
    table meta: CREATE TABLE "meta" ("key" TEXT PRIMARY KEY NOT NULL,
      "value" TEXT NOT NULL)
    table outbox: CREATE TABLE "outbox" ("seq" INTEGER PRIMARY KEY AUTOINCREMENT,
      "table_name" TEXT NOT NULL,
      "row_id" TEXT NOT NULL,
      "op" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "data" TEXT,
      UNIQUE ("table_name",
      "row_id"))
    table recording_files: CREATE TABLE "recording_files" ("id" TEXT PRIMARY KEY NOT NULL,
      "local_state" TEXT NOT NULL,
      "file_name" TEXT,
      "content_type" TEXT,
      "bytes" INTEGER,
      "local_duration_ms" INTEGER,
      "blob_rev" TEXT,
      "blob_start_ms" INTEGER NOT NULL DEFAULT 0,
      "peaks_file_name" TEXT,
      "peaks_rev" TEXT,
      "error" TEXT,
      "tune_id" TEXT,
      "recorded_at" TEXT,
      "upload_attempts" INTEGER NOT NULL DEFAULT 0,
      "next_attempt_at" TEXT,
      "updated_at" TEXT NOT NULL)
    index recording_files_on_local_state: CREATE INDEX "recording_files_on_local_state" ON "recording_files"("local_state")
    table recording_links: CREATE TABLE "recording_links" ("id" TEXT PRIMARY KEY NOT NULL,
      "created_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "deleted_at" TEXT,
      "server_seq" INTEGER NOT NULL,
      "tune_id" TEXT NOT NULL,
      "url" TEXT NOT NULL,
      "provider" TEXT NOT NULL,
      "provider_ref" TEXT,
      "title" TEXT,
      "label" TEXT,
      "artwork_url" TEXT,
      "position" INTEGER NOT NULL,
      "extra" TEXT NOT NULL)
    index recording_links_on_tune_id: CREATE INDEX "recording_links_on_tune_id" ON "recording_links"("tune_id")
    table recordings: CREATE TABLE "recordings" ("id" TEXT PRIMARY KEY NOT NULL,
      "created_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "deleted_at" TEXT,
      "server_seq" INTEGER NOT NULL,
      "tune_id" TEXT,
      "source" TEXT NOT NULL,
      "recorded_at" TEXT NOT NULL,
      "label" TEXT,
      "position" INTEGER NOT NULL,
      "state" TEXT NOT NULL,
      "duration_ms" INTEGER,
      "playback_mime" TEXT,
      "playback_bytes" INTEGER,
      "error" TEXT,
      "source_duration_ms" INTEGER,
      "playback_start_ms" INTEGER,
      "playback_end_ms" INTEGER,
      "playback_rev" TEXT,
      "peaks_rev" TEXT,
      "trim_start_ms" INTEGER NOT NULL DEFAULT 0,
      "trim_end_ms" INTEGER,
      "speed_percent" INTEGER NOT NULL DEFAULT 100,
      "pitch_cents" INTEGER NOT NULL DEFAULT 0,
      "extra" TEXT NOT NULL)
    index recordings_on_tune_id: CREATE INDEX "recordings_on_tune_id" ON "recordings"("tune_id")
    table tunes: CREATE TABLE "tunes" ("id" TEXT PRIMARY KEY NOT NULL,
      "created_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "deleted_at" TEXT,
      "server_seq" INTEGER NOT NULL,
      "title" TEXT NOT NULL,
      "alternate_titles" TEXT NOT NULL,
      "composer" TEXT,
      "genre" TEXT,
      "tune_type" TEXT,
      "key" TEXT,
      "modes" TEXT NOT NULL,
      "time_signature" TEXT,
      "part_structure" TEXT,
      "is_crooked" BOOLEAN NOT NULL,
      "lyrics" TEXT,
      "tunings" TEXT NOT NULL,
      "extra" TEXT NOT NULL)
    index tunes_on_title: CREATE INDEX "tunes_on_title" ON "tunes"("title")
    table user_settings: CREATE TABLE "user_settings" ("id" TEXT PRIMARY KEY NOT NULL,
      "created_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "deleted_at" TEXT,
      "server_seq" INTEGER NOT NULL,
      "audio_quality" TEXT NOT NULL,
      "instruments" TEXT NOT NULL,
      "extra" TEXT NOT NULL)
    table user_tunes: CREATE TABLE "user_tunes" ("id" TEXT PRIMARY KEY NOT NULL,
      "created_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "deleted_at" TEXT,
      "server_seq" INTEGER NOT NULL,
      "tune_id" TEXT NOT NULL,
      "status" TEXT NOT NULL,
      "learned_from" TEXT,
      "learned_on" TEXT,
      "notes" TEXT,
      "archived_at" TEXT,
      "extra" TEXT NOT NULL)
    index user_tunes_on_tune_id: CREATE INDEX "user_tunes_on_tune_id" ON "user_tunes"("tune_id")
    """

private let v7UserSettingsSchema = """
    CREATE TABLE "user_settings" ("id" TEXT PRIMARY KEY NOT NULL,
      "created_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "deleted_at" TEXT,
      "server_seq" INTEGER NOT NULL,
      "audio_quality" TEXT NOT NULL,
      "instruments" TEXT NOT NULL,
      "extra" TEXT NOT NULL,
      "search_providers" TEXT NOT NULL DEFAULT '["apple_music","tidal","internet_archive","youtube","spotify","bandcamp","soundcloud"]')
    """

@Test func theV15MigrationAddsNewTuneDefaultsAndKeepsRowsAndQueuedChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v14")
    let time = "2026-09-25T12:00:00.000Z"
    try queue.write { db in
        // Rows pulled after the server added the fields kept them in `extra`.
        try db.execute(
            sql: """
                INSERT INTO user_settings
                    (id, created_at, updated_at, server_seq, audio_quality, instruments, extra)
                VALUES
                    ('s-1', ?, ?, 0, 'high', '[]', '{}'),
                    ('s-2', ?, ?, 3, 'standard', '[]',
                        '{"new_tune_genre":"Irish","new_tune_status":"known","theme":"dark"}')
                """,
            arguments: [time, time, time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('user_settings', 's-1', 'upsert', ?, '{"instruments":[]}'),
                    ('user_settings', 's-2', 'upsert', ?, '{"new_tune_genre":"Irish","new_tune_status":"known"}'),
                    ('user_settings', 's-3', 'upsert', ?, '{"instruments":["violin"]}'),
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam"}')
                """,
            arguments: [time, time, time, time])
    }

    try Schema.migrator.migrate(queue, upTo: "v15")

    try queue.read { db in
        // Read as rows, since the record follows the current schema and later migrations add
        // settings columns.
        let settings = try Row.fetchAll(
            db, sql: "SELECT new_tune_genre, new_tune_status, audio_quality, extra FROM user_settings ORDER BY id")
        #expect(settings.map { $0["new_tune_genre"] as String? } == [nil, "Irish"])
        #expect(settings.map { $0["new_tune_status"] as String } == ["want_to_learn", "known"])
        #expect(settings.map { $0["audio_quality"] as String } == ["high", "standard"])
        #expect(settings.map { $0["extra"] as String } == ["{}", #"{"theme":"dark"}"#])

        let data = try String?.fetchAll(db, sql: "SELECT data FROM outbox ORDER BY seq")
        #expect(
            data == [
                #"{"instruments":[],"new_tune_genre":null,"new_tune_status":"want_to_learn"}"#,
                #"{"new_tune_genre":"Irish","new_tune_status":"known"}"#,
                // No row to read, so the queued change takes the defaults.
                #"{"instruments":["violin"],"new_tune_genre":null,"new_tune_status":"want_to_learn"}"#,
                #"{"title":"Jam"}"#,
            ])
    }
}

@Test func theV16MigrationAddsEntitlementsAndPullsEveryRowAgain() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v15")
    let time = "2026-09-25T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data)
                VALUES ('tunes', 't-1', 'upsert', ?, '{"title":"Jam"}')
                """,
            arguments: [time])
        try db.execute(sql: "INSERT INTO meta (key, value) VALUES ('pull_cursor', '40'), ('events_cursor', '9')")
    }
    let outbox = "SELECT * FROM outbox ORDER BY seq"
    let before = try queue.read { db in try Row.fetchAll(db, sql: outbox) }

    try Schema.migrator.migrate(queue, upTo: "v16")

    try queue.read { (db: Database) throws in
        #expect(try db.tableExists("entitlements"))
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM entitlements") == 0)
        // The row was pulled, and skipped, before this build knew the table.
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'pull_cursor'") == nil)
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'events_cursor'") == "9")
        #expect(try Row.fetchAll(db, sql: outbox) == before)
    }
}

/// Same promise as `v4`'s, for the migration that adds the entitlements table, which is all it adds.
@Test func theV16MigrationNeverChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v15")
    let objects = """
        SELECT type, name, sql FROM sqlite_master
        WHERE name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations' AND sql IS NOT NULL
        ORDER BY name
        """
    let before = try queue.read { db in try Row.fetchAll(db, sql: objects) }
    try Schema.migrator.migrate(queue, upTo: "v16")
    let after = try queue.read { db in try Row.fetchAll(db, sql: objects) }
    #expect(after.count(where: { before.contains($0) }) == before.count, "nothing is removed or changed")
    let added = after.filter { !before.contains($0) }
        .map { row -> String in
            let type: String = row["type"]
            let name: String = row["name"]
            let sql: String = row["sql"]
            return "\(type) \(name): \(sql.replacingOccurrences(of: ", ", with: ",\n  "))"
        }
        .joined(separator: "\n")
    #expect(added == v16Schema)
}

private let v16Schema = """
    table entitlements: CREATE TABLE "entitlements" ("id" TEXT PRIMARY KEY NOT NULL,
      "created_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "deleted_at" TEXT,
      "server_seq" INTEGER NOT NULL,
      "premium_source" TEXT,
      "premium_expires_at" TEXT,
      "auto_renews" BOOLEAN NOT NULL,
      "trial_ends_at" TEXT,
      "premium_quota_bytes" INTEGER NOT NULL,
      "free_quota_bytes" INTEGER NOT NULL,
      "recording_notice_seen_at" TEXT,
      "trial_reminder_seen_at" TEXT,
      "trial_end_seen_at" TEXT,
      "extra" TEXT NOT NULL)
    """

@Test func theV17MigrationAddsTheTrialStartAndKeepsThePullCursor() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v16")
    let time = "2026-09-25T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO entitlements (id, created_at, updated_at, server_seq, auto_renews,
                    premium_quota_bytes, free_quota_bytes, extra)
                VALUES ('e-1', ?, ?, 1, 0, 10, 1, '{"trial_starts_at":"2026-09-01T00:00:00.000Z","storage_addon":true}'),
                       ('e-2', ?, ?, 2, 0, 10, 1, '{}')
                """,
            arguments: [time, time, time, time])
        try db.execute(sql: "INSERT INTO meta (key, value) VALUES ('pull_cursor', '40')")
    }

    try Schema.migrator.migrate(queue, upTo: "v17")

    try queue.read { db in
        let rows = try Row.fetchAll(db, sql: "SELECT trial_starts_at, extra FROM entitlements ORDER BY id")
        #expect(rows.map { $0["trial_starts_at"] as String? } == ["2026-09-01T00:00:00.000Z", nil])
        #expect(rows.map { $0["extra"] as String } == [#"{"storage_addon":true}"#, "{}"])
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'pull_cursor'") == "40")
    }
}

@Test func theV18MigrationAddsThePaidGrantsAndKeepsThePullCursor() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v17")
    let time = "2026-10-13T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO entitlements (id, created_at, updated_at, server_seq, auto_renews,
                    premium_quota_bytes, free_quota_bytes, extra)
                VALUES ('e-1', ?, ?, 1, 0, 10, 1, '{"paid_grants":[{"source":"stripe","expires_at":null,"auto_renews":true}],"storage_addon":true}'),
                       ('e-2', ?, ?, 2, 0, 10, 1, '{}')
                """,
            arguments: [time, time, time, time])
        try db.execute(sql: "INSERT INTO meta (key, value) VALUES ('pull_cursor', '40')")
    }

    try Schema.migrator.migrate(queue, upTo: "v18")

    try queue.read { db in
        let rows = try Row.fetchAll(db, sql: "SELECT paid_grants, extra FROM entitlements ORDER BY id")
        #expect(
            rows.map { $0["paid_grants"] as String } == [
                #"[{"source":"stripe","expires_at":null,"auto_renews":true}]"#, "[]",
            ])
        #expect(rows.map { $0["extra"] as String } == [#"{"storage_addon":true}"#, "{}"])
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'pull_cursor'") == "40")
    }
}

@Test func theV19MigrationDropsTheFreeQuotaAndTheScanRequeuesAndKeepsRowsAndThePullCursor() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v18")
    let time = "2026-10-14T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO entitlements (id, created_at, updated_at, server_seq, premium_source, auto_renews,
                    premium_quota_bytes, free_quota_bytes, extra)
                VALUES ('e-1', ?, ?, 1, 'trial', 0, 10, 1, '{"storage_addon":true}')
                """,
            arguments: [time, time])
        try db.execute(
            sql: """
                INSERT INTO meta (key, value)
                VALUES ('pull_cursor', '40'), ('scan_requeues', '{"grant":"1 comp never","attempts":[]}')
                """)
    }

    try Schema.migrator.migrate(queue, upTo: "v19")

    try queue.read { db in
        let columns = try db.columns(in: "entitlements").map(\.name)
        #expect(columns.contains("free_quota_bytes") == false)
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'pull_cursor'") == "40")
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'scan_requeues'") == nil)
        let stored = try Row.fetchOne(db, sql: "SELECT * FROM entitlements")
        #expect(stored?["premium_source"] as String? == "trial")
        #expect(stored?["premium_quota_bytes"] as Int64? == 10)
        #expect(stored?["extra"] as String? == #"{"storage_addon":true}"#)
    }
}

@Test func theV22MigrationAddsTheReferencePitchAndKeepsRowsAndQueuedChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v21")
    let time = "2026-10-22T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO user_settings
                    (id, created_at, updated_at, server_seq, audio_quality, instruments, extra)
                VALUES
                    ('s-1', ?, ?, 0, 'high', '[]', '{}'),
                    ('s-2', ?, ?, 3, 'standard', '[]', '{"tuner_a4_hz":442,"theme":"dark"}'),
                    ('s-3', ?, ?, 4, 'standard', '[]', '{"tuner_a4_hz":"loud"}')
                """,
            arguments: [time, time, time, time, time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('user_settings', 's-1', 'upsert', ?, '{"instruments":[]}'),
                    ('user_settings', 's-2', 'upsert', ?, '{"tuner_a4_hz":442}'),
                    ('user_settings', 's-4', 'upsert', ?, '{"instruments":["violin"]}'),
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam"}')
                """,
            arguments: [time, time, time, time])
    }

    try Schema.migrator.migrate(queue, upTo: "v22")

    try queue.read { db in
        let settings = try Row.fetchAll(
            db, sql: "SELECT tuner_a4_hz, audio_quality, extra FROM user_settings ORDER BY id")
        #expect(settings.map { $0["tuner_a4_hz"] as Int } == [440, 442, 440])
        #expect(settings.map { $0["audio_quality"] as String } == ["high", "standard", "standard"])
        #expect(settings.map { $0["extra"] as String } == ["{}", #"{"theme":"dark"}"#, #"{"tuner_a4_hz":"loud"}"#])

        let data = try String?.fetchAll(db, sql: "SELECT data FROM outbox ORDER BY seq")
        #expect(
            data == [
                #"{"instruments":[],"tuner_a4_hz":440}"#,
                #"{"tuner_a4_hz":442}"#,
                // No row to read, so the queued change takes the default.
                #"{"instruments":["violin"],"tuner_a4_hz":440}"#,
                #"{"title":"Jam"}"#,
            ])
    }
}

@Test func anOlderRowWithoutTheFieldDecodesAs440() throws {
    let row = try UserSettings(
        wire: [
            "id": .string("s-1"), "created_at": .string("2026-10-22T12:00:00.000Z"),
            "updated_at": .string("2026-10-22T12:00:00.000Z"), "server_seq": .integer(1),
        ])
    #expect(row.tunerA4Hz == 440)
    #expect(row.tunerA4Hz == UserSettings.defaultTunerA4Hz)
    #expect(row.extra["tuner_a4_hz"] == nil)
}

@Test func v23MovesSplitColumnsOutOfExtra() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v22")
    let time = "2026-10-22T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO recordings
                    (id, created_at, updated_at, server_seq, source, added_at, position, state, extra)
                VALUES
                    ('r-1', ?, ?, 0, 'microphone', ?, 0, 'ready', '{}'),
                    ('r-2', ?, ?, 3, 'microphone', ?, 1, 'ready',
                        '{"split_id":"s1","split_size":3,"split_completed_id":"s1","split_from_id":"r-1","created_by_split_id":"s0","theme":"dark"}'),
                    ('r-3', ?, ?, 4, 'microphone', ?, 2, 'ready', '{"split_size":"many","split_id":7}')
                """,
            arguments: [time, time, time, time, time, time, time, time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('recordings', 'r-2', 'upsert', ?, '{"label":"A"}'),
                    ('recordings', 'r-9', 'upsert', ?, '{"label":"B"}'),
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam"}')
                """,
            arguments: [time, time, time])
    }

    try Schema.migrator.migrate(queue, upTo: "v23")

    try queue.read { db in
        let row = try #require(try Row.fetchOne(db, sql: "SELECT * FROM recordings WHERE id = 'r-2'"))
        #expect(row["split_id"] as String? == "s1")
        #expect(row["split_size"] as Int? == 3)
        #expect(row["split_completed_id"] as String? == "s1")
        #expect(row["split_from_id"] as String? == "r-1")
        #expect(row["created_by_split_id"] as String? == "s0")
        #expect(row["extra"] as String == #"{"theme":"dark"}"#)
        let plain = try #require(try Row.fetchOne(db, sql: "SELECT * FROM recordings WHERE id = 'r-1'"))
        #expect(plain["split_id"] as String? == nil)
        // A wrong-typed value is dropped from extra without being moved, as in v21.
        let wrong = try #require(try Row.fetchOne(db, sql: "SELECT * FROM recordings WHERE id = 'r-3'"))
        #expect(wrong["split_size"] as Int? == nil)
        #expect(wrong["split_id"] as String? == nil)
        #expect(wrong["extra"] as String == "{}")

        let data = try String?.fetchAll(db, sql: "SELECT data FROM outbox ORDER BY seq")
        #expect(
            data == [
                #"{"label":"A","split_from_id":"r-1","split_id":"s1","split_size":3,"created_by_split_id":"s0"}"#,
                // No row to read, so the queued change is left as it was.
                #"{"label":"B"}"#,
                #"{"title":"Jam"}"#,
            ])
    }
}

@Test func v24MovesIsolateColumnsOutOfExtra() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v23")
    let time = "2026-10-22T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO recordings
                    (id, created_at, updated_at, server_seq, source, added_at, position, state, extra)
                VALUES
                    ('r-1', ?, ?, 0, 'microphone', ?, 0, 'ready', '{}'),
                    ('r-2', ?, ?, 3, 'microphone', ?, 1, 'ready',
                        '{"isolate_effect":"mute","isolate_pan_start":-20,"isolate_pan_end":60,"isolate_low_hz":200,"isolate_high_hz":4000,"is_mono":true,"theme":"dark"}'),
                    ('r-3', ?, ?, 4, 'microphone', ?, 2, 'ready', '{"isolate_effect":"loud","isolate_low_hz":"low"}')
                """,
            arguments: [time, time, time, time, time, time, time, time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('recordings', 'r-2', 'upsert', ?, '{"label":"A"}'),
                    ('recordings', 'r-9', 'upsert', ?, '{"label":"B"}'),
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam"}'),
                    ('recordings', 'r-1', 'upsert', ?, '{"label":"C"}')
                """,
            arguments: [time, time, time, time])
    }

    try Schema.migrator.migrate(queue, upTo: "v24")

    try queue.read { db in
        let row = try #require(try Row.fetchOne(db, sql: "SELECT * FROM recordings WHERE id = 'r-2'"))
        #expect(row["isolate_effect"] as String == "mute")
        #expect(row["isolate_pan_start"] as Int == -20)
        #expect(row["isolate_pan_end"] as Int == 60)
        #expect(row["isolate_low_hz"] as Int == 200)
        #expect(row["isolate_high_hz"] as Int == 4000)
        #expect(row["is_mono"] as Bool? == true)
        #expect(row["extra"] as String == #"{"theme":"dark"}"#)
        let plain = try #require(try Row.fetchOne(db, sql: "SELECT * FROM recordings WHERE id = 'r-1'"))
        #expect(plain["isolate_effect"] as String == "solo")
        #expect(plain["isolate_pan_start"] as Int == -100)
        #expect(plain["isolate_pan_end"] as Int == 100)
        #expect(plain["isolate_low_hz"] as Int == 40)
        #expect(plain["isolate_high_hz"] as Int == 16000)
        #expect(plain["is_mono"] as Bool? == nil)
        // A wrong-typed value is dropped from extra without being moved.
        let wrong = try #require(try Row.fetchOne(db, sql: "SELECT * FROM recordings WHERE id = 'r-3'"))
        #expect(wrong["isolate_effect"] as String == "solo")
        #expect(wrong["isolate_low_hz"] as Int == 40)
        #expect(wrong["extra"] as String == "{}")

        let data = try String?.fetchAll(db, sql: "SELECT data FROM outbox ORDER BY seq")
        #expect(
            data == [
                #"{"label":"A","isolate_effect":"mute","isolate_pan_start":-20,"isolate_pan_end":60,"isolate_low_hz":200,"isolate_high_hz":4000,"is_mono":true}"#,
                // No row to read, so the queued change is left as it was.
                #"{"label":"B"}"#,
                #"{"title":"Jam"}"#,
                #"{"label":"C","isolate_effect":"solo","isolate_pan_start":-100,"isolate_pan_end":100,"isolate_low_hz":40,"isolate_high_hz":16000,"is_mono":null}"#,
            ])
        // An unknown mono flag goes on the wire as JSON null, not as a missing key.
        let unknownMono = try String.fetchOne(
            db, sql: "SELECT json_type(data, '$.is_mono') FROM outbox WHERE row_id = 'r-1'")
        #expect(unknownMono == "null")
    }
}

@Test func v26KeepsQueuedChangesAndReadsThemAsNamingNoRows() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v25")
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('tunes', 't-1', 'delete', '2026-11-28T12:00:00.000Z', NULL)
                """)
    }

    try Schema.migrator.migrate(queue, upTo: "v26")

    let row = try queue.read { db in try Row.fetchOne(db, sql: "SELECT row_id, op, cascaded FROM outbox") }
    #expect(row?["row_id"] as String? == "t-1")
    #expect(row?["op"] as String? == "delete")
    #expect(row?["cascaded"] as String? == nil)
}

@Test func v27KeepsQueuedChangesAsTheMusiciansOwnEdits() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v26")
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('user_tunes', 'ut-1', 'upsert', '2026-11-28T12:00:00.000Z', '{"notes":"Mine"}')
                """)
    }

    try Schema.migrator.migrate(queue, upTo: "v27")

    let entry = try queue.read { db in try OutboxEntry.fetchOne(db) }
    #expect(entry?.rowID == "ut-1")
    #expect(entry?.isRevivalResend == false)
}

@Test func theV28MigrationAddsTheFreeLimitsAndKeepsRowsAndThePullCursor() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v27")
    let time = "2026-12-02T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO entitlements (id, created_at, updated_at, server_seq, auto_renews, premium_quota_bytes,
                    paid_grants, extra)
                VALUES ('e-1', ?, ?, 1, 0, 10,
                        '[{"source":"stripe","expires_at":null,"auto_renews":true}]',
                        '{"free_recording_limit":7,"free_quota_bytes":200,"storage_addon":true}'),
                       ('e-2', ?, ?, 2, 0, 10, '[]', '{}')
                """,
            arguments: [time, time, time, time])
        try db.execute(sql: "INSERT INTO meta (key, value) VALUES ('pull_cursor', '40')")
    }

    try Schema.migrator.migrate(queue, upTo: "v28")

    try queue.read { db in
        let rows = try Entitlement.order(Entitlement.CodingKeys.id).fetchAll(db)
        #expect(rows.map(\.freeRecordingLimit) == [7, 5])
        #expect(rows.map(\.freeQuotaBytes) == [200, 100_000_000])
        #expect(rows.map(\.paidGrants) == [[PaidGrant(source: "stripe", autoRenews: true)], []])
        #expect(rows.map(\.extra) == [["storage_addon": .bool(true)], [:]])
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'pull_cursor'") == "40")
    }
}

@Test func theV29MigrationAddsCopiedRowsAndKeepsRowsAndQueuedChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v28")
    let time = "2026-12-04T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO lists (id, created_at, updated_at, server_seq, name, position, extra)
                VALUES ('list-1', ?, ?, 0, 'Jam', 0, '{}')
                """,
            arguments: [time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data)
                VALUES ('lists', 'list-1', 'upsert', ?, '{"name":"Jam"}')
                """,
            arguments: [time])
    }

    try Schema.migrator.migrate(queue, upTo: "v29")

    let counts = try queue.read { db in
        [try TuneList.fetchCount(db), try OutboxEntry.fetchCount(db), try CopiedRow.fetchCount(db)]
    }
    #expect(counts == [1, 1, 0])
}

@Test func theV30MigrationGivesPlayHistoryRowsAndQueuedChangesTheDefaults() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v29")
    let time = "2026-12-09T12:00:00.000Z"
    try queue.write { db in
        try db.execute(
            sql: """
                INSERT INTO play_events (id, server_seq, created_at, context, started_at, listened_ms, recording_id)
                VALUES ('p-1', NULL, ?, 'row', ?, 12000, 'r-1')
                """,
            arguments: [time, time])
        try db.execute(
            sql: """
                INSERT INTO practice_sessions (id, server_seq, created_at, recording_id, started_at, duration_ms,
                    speed_percent, pitch_cents, loop_ids)
                VALUES ('s-1', NULL, ?, 'r-1', ?, 30000, 80, 0, '[]')
                """,
            arguments: [time, time])
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('play_events', 'p-1', 'upsert', ?, '{"context":"row","listened_ms":12000}'),
                    ('practice_sessions', 's-1', 'upsert', ?, '{"duration_ms":30000}'),
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam"}')
                """,
            arguments: [time, time, time])
    }

    try Schema.migrator.migrate(queue, upTo: "v30")

    try queue.read { db in
        let play = try #require(try PlayEvent.fetchOne(db, key: "p-1"))
        #expect(play.timed)
        #expect(!play.skipped)
        #expect(!play.repeated)
        #expect(!play.openedExternally)
        #expect(play.service == nil)
        #expect(try #require(try PracticeSession.fetchOne(db, key: "s-1")).isolate == nil)
        let data = try String?.fetchAll(db, sql: "SELECT data FROM outbox ORDER BY seq")
        #expect(
            data == [
                #"{"context":"row","listened_ms":12000,"timed":true,"skipped":false,"repeated":false,"opened_externally":false,"service":null}"#,
                #"{"duration_ms":30000,"isolate":null}"#,
                #"{"title":"Jam"}"#,
            ])
    }
}

@Test func theV31MigrationFillsNameListsAndRecordingSourceAndKeyAndPullsEveryRowAgain() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v30")
    let time = "2026-12-16T12:00:00.000Z"
    try queue.write { db in
        // The second row of each table was pulled from a server that already had the fields, so
        // they sit in `extra`, and its list differs from a split of its text. `u-3` was pulled
        // the same way, then its text was edited on this device, so its pulled list is stale.
        try db.execute(
            sql: """
                INSERT INTO recordings
                    (id, created_at, updated_at, server_seq, source, added_at, position, state, players, extra)
                VALUES
                    ('r-1', ?, ?, 0, 'microphone', ?, 0, 'ready', 'Ann and Bo', '{}'),
                    ('r-2', ?, ?, 3, 'import', ?, 1, 'ready', 'Ann and Bo',
                        '{"player_names":["Ann and Bo"],"source_name":"Slippery-Hill","source_url":"https://x.test","key":"D","theme":"dark"}'),
                    ('r-3', ?, ?, 0, 'microphone', ?, 2, 'ready', NULL, '{}')
                """,
            arguments: StatementArguments(Array(repeating: time, count: 9)))
        try db.execute(
            sql: """
                INSERT INTO recordings
                    (id, created_at, updated_at, deleted_at, server_seq, source, added_at, position, state,
                     origin, origin_url, extra)
                VALUES
                    ('r-4', ?, ?, NULL, 5, 'import', ?, 3, 'ready', 'slippery_hill', 'https://x.test/4', '{}'),
                    ('r-5', ?, ?, ?, 6, 'import', ?, 4, 'ready', 'slippery_hill', 'https://x.test/5', '{}'),
                    ('r-7', ?, ?, NULL, 7, 'import', ?, 6, 'ready', 'slippery_hill', 'https://x.test/7',
                        '{"source_name":null}')
                """,
            arguments: StatementArguments(Array(repeating: time, count: 10)))
        // More names than a list holds: the list keeps the first 50, as the server's migration does.
        try db.execute(
            sql: """
                INSERT INTO recordings
                    (id, created_at, updated_at, server_seq, source, added_at, position, state, players, extra)
                VALUES ('r-6', ?, ?, 0, 'microphone', ?, 5, 'ready', ?, '{}'),
                    ('r-8', ?, ?, 0, 'microphone', ?, 7, 'ready', ?, '{}')
                """,
            arguments: [
                time, time, time, (0..<60).map { "P\($0)" }.joined(separator: ","),
                // A name that folds to nothing, a lone combining mark, is blank.
                time, time, time, "\u{0301}, Ann",
            ])
        try db.execute(
            sql: """
                INSERT INTO tunes (id, created_at, updated_at, server_seq, title, alternate_titles, composer, modes,
                    is_crooked, tunings, extra)
                VALUES
                    ('t-1', ?, ?, 0, 'Jam', '[]', 'Ed Haley & Trad.', '[]', 0, '{}', '{}'),
                    ('t-2', ?, ?, 4, 'Reel', '[]', 'Ed Haley & Trad.', '[]', 0, '{}',
                        '{"composer_names":["Ed Haley & Trad."]}')
                """,
            arguments: StatementArguments(Array(repeating: time, count: 4)))
        try db.execute(
            sql: """
                INSERT INTO user_tunes (id, created_at, updated_at, server_seq, tune_id, status, learned_from, extra)
                VALUES
                    ('u-1', ?, ?, 0, 't-1', 'known', 'Kevin; Ann', '{}'),
                    ('u-2', ?, ?, 5, 't-2', 'known', 'Kevin', '{"learned_from_names":["Kevin"]}'),
                    ('u-3', ?, ?, 6, 't-2', 'known', 'Kevin; Ann', '{"learned_from_names":["Kevin"]}')
                """,
            arguments: StatementArguments(Array(repeating: time, count: 6)))
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('recordings', 'r-1', 'upsert', ?, '{"label":"Recording 1","players":"Ann and Bo"}'),
                    ('tunes', 't-1', 'upsert', ?, '{"title":"Jam","composer":"Ed Haley & Trad."}')
                """,
            arguments: [time, time])
        try db.execute(
            sql: """
                INSERT INTO meta (key, value) VALUES ('pull_cursor', '40'), ('recordings_origin', '"own"'),
                    ('keep_offline', 'true')
                """)
    }
    let outbox = "SELECT * FROM outbox ORDER BY seq"
    let before = try queue.read { db in try Row.fetchAll(db, sql: outbox) }

    try Schema.migrator.migrate(queue, upTo: "v31")

    try queue.read { db in
        let recordings = try Recording.order(Recording.CodingKeys.id).fetchAll(db)
        #expect(
            recordings.map(\.playerNames)
                == [["Ann", "Bo"], ["Ann and Bo"], [], [], [], (0..<50).map { "P\($0)" }, [], ["Ann"]])
        // A live Slippery-Hill import gets the Source and Link the server gave it; an own
        // recording, a deleted import, and an import pulled with its Source cleared stay empty.
        #expect(recordings.map(\.sourceName) == [nil, "Slippery-Hill", nil, "Slippery-Hill", nil, nil, nil, nil])
        #expect(recordings.map(\.sourceURL) == [nil, "https://x.test", nil, "https://x.test/4", nil, nil, nil, nil])
        #expect(recordings.map(\.key) == [nil, "D", nil, nil, nil, nil, nil, nil])
        #expect(recordings.map(\.players).prefix(5) == ["Ann and Bo", "Ann and Bo", nil, nil, nil])
        #expect(recordings.map(\.extra) == [[:], ["theme": .string("dark")], [:], [:], [:], [:], [:], [:]])
        let tunes = try Tune.order(Tune.CodingKeys.id).fetchAll(db)
        #expect(tunes.map(\.composerNames) == [["Ed Haley", "Trad."], ["Ed Haley & Trad."]])
        #expect(tunes.map(\.extra) == [[:], [:]])
        let userTunes = try UserTune.order(UserTune.CodingKeys.id).fetchAll(db)
        #expect(userTunes.map(\.learnedFromNames) == [["Kevin", "Ann"], ["Kevin"], ["Kevin", "Ann"]])
        #expect(userTunes.map(\.extra) == [[:], [:], [:]])
        // A queued change that predates the lists is pushed as it is: the server keeps the
        // stored lists, or splits the text when it changed.
        #expect(try Row.fetchAll(db, sql: outbox) == before)
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'recordings_origin'") == nil)
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'keep_offline'") == "true")
        // Source and key, and the imports' Source, are known only to the server.
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'pull_cursor'") == nil)
    }
}

@Test func theV32MigrationMovesAPulledRecordingModeOutOfExtraAndKeepsQueuedChanges() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v31")
    let time = "2026-12-16T12:00:00.000Z"
    try queue.write { db in
        // `r-2` was pulled from a server that already had the mode, so it sits in `extra`; `r-3`
        // holds a mode this build does not know, which stays as it is.
        try db.execute(
            sql: """
                INSERT INTO recordings
                    (id, created_at, updated_at, server_seq, source, added_at, position, state, key, extra)
                VALUES
                    ('r-1', ?, ?, 0, 'microphone', ?, 0, 'ready', 'D', '{}'),
                    ('r-2', ?, ?, 3, 'import', ?, 1, 'ready', 'D', '{"mode":"major","theme":"dark"}'),
                    ('r-3', ?, ?, 4, 'import', ?, 2, 'ready', 'A', '{"mode":"lydian"}')
                """,
            arguments: StatementArguments(Array(repeating: time, count: 9)))
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('recordings', 'r-1', 'upsert', ?, '{"label":"Recording 1","key":"D"}')
                """,
            arguments: [time])
        try db.execute(sql: "INSERT INTO meta (key, value) VALUES ('pull_cursor', '40')")
    }
    let outbox = "SELECT * FROM outbox ORDER BY seq"
    let before = try queue.read { db in try Row.fetchAll(db, sql: outbox) }

    try Schema.migrator.migrate(queue, upTo: "v32")

    try queue.read { db in
        let recordings = try Recording.order(Recording.CodingKeys.id).fetchAll(db)
        #expect(recordings.map(\.mode) == [nil, "major", "lydian"])
        #expect(recordings.map(\.extra) == [[:], ["theme": .string("dark")], [:]])
        #expect(try Row.fetchAll(db, sql: outbox) == before)
        // Every pulled row already holds its mode, so nothing needs pulling again.
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'pull_cursor'") == "40")
    }
}

@Test func theV33MigrationMovesPulledTuningsAndKeysOutOfExtraAndPullsEveryRowAgain() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v32")
    let time = "2026-12-22T12:00:00.000Z"
    try queue.write { db in
        // `r-2` and `l-2` were pulled from a server that already had the fields, so they sit in
        // `extra`; `l-3` holds values of a shape this build does not take.
        try db.execute(
            sql: """
                INSERT INTO recordings
                    (id, created_at, updated_at, server_seq, source, added_at, position, state, extra)
                VALUES
                    ('r-1', ?, ?, 0, 'microphone', ?, 0, 'ready', '{}'),
                    ('r-2', ?, ?, 3, 'import', ?, 1, 'ready',
                        '{"tunings":{"violin":{"tuning":"AEAE"},"hardanger":"x"},"theme":"dark"}')
                """,
            arguments: StatementArguments(Array(repeating: time, count: 6)))
        try db.execute(
            sql: """
                INSERT INTO recording_links
                    (id, created_at, updated_at, server_seq, tune_id, url, provider, position, extra)
                VALUES
                    ('l-1', ?, ?, 0, 't-1', 'https://x.test/1', 'other', 0, '{}'),
                    ('l-2', ?, ?, 3, 't-1', 'https://x.test/2', 'other', 1,
                        '{"key":"A","mode":"major","tunings":{"violin":{"tuning":"AEAE"}},"theme":"dark"}'),
                    ('l-3', ?, ?, 4, 't-1', 'https://x.test/3', 'other', 2, '{"key":1,"mode":null,"tunings":[]}')
                """,
            arguments: StatementArguments(Array(repeating: time, count: 6)))
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('recordings', 'r-1', 'upsert', ?, '{"label":"Recording 1"}'),
                    ('recording_links', 'l-1', 'upsert', ?, '{"url":"https://x.test/1"}')
                """,
            arguments: [time, time])
        try db.execute(sql: "INSERT INTO meta (key, value) VALUES ('pull_cursor', '40')")
    }
    let outbox = "SELECT * FROM outbox ORDER BY seq"
    let before = try queue.read { db in try Row.fetchAll(db, sql: outbox) }

    try Schema.migrator.migrate(queue, upTo: "v33")

    let violin: JSONObject = ["violin": .object(["tuning": .string("AEAE")])]
    let kept: JSONObject = ["theme": .string("dark")]
    try queue.read { db in
        let recordings = try Recording.order(Recording.CodingKeys.id).fetchAll(db)
        #expect(recordings.map(\.tunings) == [[:], violin.merging(["hardanger": .string("x")]) { $1 }])
        #expect(recordings.map(\.extra) == [[:], kept])
        let links = try RecordingLink.order(RecordingLink.CodingKeys.id).fetchAll(db)
        #expect(links.map(\.key) == [nil, "A", nil])
        #expect(links.map(\.mode) == [nil, "major", nil])
        #expect(links.map(\.tunings) == [[:], violin, [:]])
        #expect(links.map(\.extra) == [[:], kept, [:]])
        #expect(try Row.fetchAll(db, sql: outbox) == before)
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'pull_cursor'") == nil)
    }
}

@Test func theV34MigrationMovesPulledAIPermissionsOutOfExtraAndLeavesOthersUnset() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v33")
    let time = "2026-12-27T12:00:00.000Z"
    try queue.write { db in
        // `s-2` was pulled from a server that already had the fields, so they sit in `extra`;
        // `s-3` holds a value of a shape this build does not take.
        try db.execute(
            sql: """
                INSERT INTO user_settings
                    (id, created_at, updated_at, server_seq, audio_quality, instruments, extra)
                VALUES
                    ('s-1', ?, ?, 0, 'high', '["violin"]', '{}'),
                    ('s-2', ?, ?, 3, 'high', '[]',
                        '{"ai_photos_allowed":true,"ai_text_allowed":false,"theme":"dark"}'),
                    ('s-3', ?, ?, 4, 'high', '[]', '{"ai_photos_allowed":"yes"}')
                """,
            arguments: StatementArguments(Array(repeating: time, count: 6)))
        try db.execute(
            sql: """
                INSERT INTO outbox (table_name, row_id, op, updated_at, data) VALUES
                    ('user_settings', 's-1', 'upsert', ?, '{"instruments":["violin"]}'),
                    ('user_settings', 's-2', 'upsert', ?,
                        '{"ai_photos_allowed":true,"ai_text_allowed":false,"instruments":[],"theme":"dark"}'),
                    ('user_settings', 's-3', 'delete', ?, NULL)
                """,
            arguments: [time, time, time])
        try db.execute(sql: "INSERT INTO meta (key, value) VALUES ('pull_cursor', '40')")
    }
    let outbox = "SELECT data FROM outbox ORDER BY seq"

    try Schema.migrator.migrate(queue, upTo: "v34")

    try queue.read { db in
        let settings = try UserSettings.order(UserSettings.CodingKeys.id).fetchAll(db)
        #expect(settings.map(\.aiPhotosAllowed) == [nil, true, nil])
        #expect(settings.map(\.aiTextAllowed) == [nil, false, nil])
        #expect(settings.map(\.instruments) == [["violin"], [], []])
        #expect(settings.map(\.extra) == [[:], ["theme": .string("dark")], [:]])
        // No earlier build could ask, so a queued answer is one that this device only pulled.
        #expect(
            try Optional<String>.fetchAll(db, sql: outbox)
                == [#"{"instruments":["violin"]}"#, #"{"instruments":[],"theme":"dark"}"#, nil])
        #expect(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'pull_cursor'") == "40")
    }
}
