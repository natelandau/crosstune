import CrosstuneVocabulary
import Foundation
import GRDB

/// The store's tables, built by migrations recorded in GRDB's `grdb_migrations` table.
///
/// A merged migration never changes: a store that applied it never runs it again, so an edit
/// reaches only new installs and leaves every other store in the old shape. Its identifier never
/// changes either: a store holding an identifier this build does not register reads as written
/// by a newer build, and ``CrosstuneStore`` deletes it.
///
/// A schema change appends a migration that keeps every row, every queued change, and every
/// recording the server does not have yet with its audio. It rewrites queued changes' `data`
/// into the new shape, and calls ``repull(_:)`` when a new column holds values only the server
/// knows.
enum Schema {
    static let migrator: DatabaseMigrator = {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v4") { db in
            try createMeta(db)
            try createSyncTables(db)
            try createOutbox(db)
            try createRecordingFiles(db)
        }
        migrator.registerMigration("v5") { db in
            try createSyncTable(db, .recordingLoops) { t in
                t.column("recording_id", .text).notNull().indexed()
                t.column("label", .text)
                t.column("start_ms", .integer).notNull()
                t.column("end_ms", .integer).notNull()
                t.column("color", .integer).notNull()
            }
        }
        migrator.registerMigration("v6") { db in
            try db.alter(table: SyncTable.recordingLinks.rawValue) { t in t.drop(column: "label") }
            // The API refuses a queued link that still names a label.
            try db.execute(
                sql: "UPDATE outbox SET data = json_remove(data, '$.label') WHERE table_name = ? AND data IS NOT NULL",
                arguments: [SyncTable.recordingLinks.rawValue])
        }
        migrator.registerMigration("v7") { db in
            // The server holds the same default, so no repull is needed.
            let everyService =
                #"["apple_music","tidal","internet_archive","youtube","spotify","bandcamp","soundcloud"]"#
            let table = SyncTable.userSettings.rawValue
            try db.alter(table: table) { t in
                t.add(column: "search_providers", .jsonText).notNull().defaults(sql: "'\(everyService)'")
            }
            // A row pulled from a server that already had the field kept it in `extra`.
            try db.execute(
                sql: """
                    UPDATE user_settings
                    SET search_providers = json_extract(extra, '$.search_providers')
                    WHERE json_type(extra, '$.search_providers') = 'array'
                    """)
            try db.execute(sql: "UPDATE user_settings SET extra = json_remove(extra, '$.search_providers')")
            try db.execute(
                sql: """
                    UPDATE outbox
                    SET data = json_set(data, '$.search_providers', json(coalesce(
                        (SELECT search_providers FROM user_settings WHERE id = outbox.row_id), ?)))
                    WHERE table_name = ? AND data IS NOT NULL AND json_type(data, '$.search_providers') IS NULL
                    """,
                arguments: [everyService, table])
        }
        migrator.registerMigration("v8") { db in
            // The server holds the same default, so no repull is needed.
            try db.alter(table: SyncTable.userTunes.rawValue) { t in
                t.add(column: "play_recording_id", .text)
                t.add(column: "play_link_id", .text)
            }
            try db.alter(table: SyncTable.userSettings.rawValue) { t in
                t.add(column: "play_first", .text).notNull().defaults(sql: "'recordings'")
            }
            // A row pulled from a server that already had the fields kept them in `extra`.
            for column in ["play_recording_id", "play_link_id"] {
                try db.execute(
                    sql: """
                        UPDATE user_tunes
                        SET \(column) = json_extract(extra, '$.\(column)')
                        WHERE json_type(extra, '$.\(column)') = 'text'
                        """)
                try db.execute(sql: "UPDATE user_tunes SET extra = json_remove(extra, '$.\(column)')")
            }
            try db.execute(
                sql: """
                    UPDATE user_settings
                    SET play_first = json_extract(extra, '$.play_first')
                    WHERE json_type(extra, '$.play_first') = 'text'
                    """)
            try db.execute(sql: "UPDATE user_settings SET extra = json_remove(extra, '$.play_first')")
            for column in ["play_recording_id", "play_link_id"] {
                try db.execute(
                    sql: """
                        UPDATE outbox
                        SET data = json_set(data, '$.\(column)', (
                            SELECT \(column) FROM user_tunes WHERE id = outbox.row_id))
                        WHERE table_name = ? AND data IS NOT NULL AND json_type(data, '$.\(column)') IS NULL
                        """,
                    arguments: [SyncTable.userTunes.rawValue])
            }
            try db.execute(
                sql: """
                    UPDATE outbox
                    SET data = json_set(data, '$.play_first', coalesce(
                        (SELECT play_first FROM user_settings WHERE id = outbox.row_id), 'recordings'))
                    WHERE table_name = ? AND data IS NOT NULL AND json_type(data, '$.play_first') IS NULL
                    """,
                arguments: [SyncTable.userSettings.rawValue])
        }
        migrator.registerMigration("v9") { db in
            // The server holds the same default, so no repull is needed.
            let table = SyncTable.recordings.rawValue
            try db.alter(table: table) { t in
                t.add(column: "origin", .text).notNull().defaults(sql: "'own'")
                t.add(column: "origin_url", .text)
            }
            // A row pulled from a server that already had the fields kept them in `extra`.
            for column in ["origin", "origin_url"] {
                try db.execute(
                    sql: """
                        UPDATE recordings
                        SET \(column) = json_extract(extra, '$.\(column)')
                        WHERE json_type(extra, '$.\(column)') = 'text'
                        """)
                try db.execute(sql: "UPDATE recordings SET extra = json_remove(extra, '$.\(column)')")
            }
            // The API refuses an origin without its page, so the pair is always queued together.
            try db.execute(
                sql: """
                    UPDATE outbox
                    SET data = json_set(data,
                        '$.origin', coalesce((SELECT origin FROM recordings WHERE id = outbox.row_id), 'own'),
                        '$.origin_url', (SELECT origin_url FROM recordings WHERE id = outbox.row_id))
                    WHERE table_name = ? AND data IS NOT NULL AND json_type(data, '$.origin_url') IS NULL
                    """,
                arguments: [table])
        }
        migrator.registerMigration("v10") { db in
            try createSyncTable(db, named: "notation_pages") { t in
                t.column("tune_id", .text).notNull().indexed()
                t.column("position", .integer).notNull()
                t.column("width", .integer).notNull()
                t.column("height", .integer).notNull()
                t.column("state", .text).notNull()
                t.column("file_bytes", .integer)
            }
            try db.create(table: "notation_files") { t in
                t.primaryKey("page_id", .text)
                t.column("file_name", .text).notNull()
                t.column("origin", .text).notNull()
                t.column("error", .text)
                t.column("upload_attempts", .integer).notNull().defaults(to: 0)
                t.column("next_attempt_at", .text)
            }
            // Pages another client added before this build sit behind the cursor.
            try repull(db)
        }
        migrator.registerMigration("v11") { db in
            // The server splits the date the same way, so no repull is needed. The one date
            // always said when the row was added; it says when the music was played only for a
            // recording, the one source captured as it was played.
            let table = SyncTable.recordings.rawValue
            try db.execute(sql: "ALTER TABLE recordings RENAME COLUMN recorded_at TO added_at")
            try db.alter(table: table) { t in
                t.add(column: "recorded_at", .text)
                t.add(column: "recorded_precision", .text)
            }
            try db.execute(
                sql: """
                    UPDATE recordings SET recorded_at = added_at, recorded_precision = 'time'
                    WHERE source = 'microphone' AND json_type(extra, '$.added_at') IS NULL
                    """)
            // A row pulled from a server that already split the date kept the new fields in
            // `extra`, and its one date column holds the server's recorded date.
            try db.execute(
                sql: """
                    UPDATE recordings
                    SET added_at = json_extract(extra, '$.added_at'),
                        recorded_at = CASE WHEN json_type(extra, '$.recorded_precision') = 'text'
                            THEN added_at END,
                        recorded_precision = json_extract(extra, '$.recorded_precision')
                    WHERE json_type(extra, '$.added_at') = 'text'
                    """)
            try db.execute(
                sql: "UPDATE recordings SET extra = json_remove(extra, '$.added_at', '$.recorded_precision')")
            try db.execute(
                sql: """
                    UPDATE outbox
                    SET data = json_set(data,
                        '$.added_at', json_extract(data, '$.recorded_at'),
                        '$.recorded_at', CASE WHEN json_extract(data, '$.source') = 'microphone'
                            THEN json_extract(data, '$.recorded_at') END,
                        '$.recorded_precision', CASE WHEN json_extract(data, '$.source') = 'microphone'
                            THEN 'time' END)
                    WHERE table_name = ? AND data IS NOT NULL
                        AND json_type(data, '$.recorded_at') = 'text' AND json_type(data, '$.added_at') IS NULL
                    """,
                arguments: [table])
        }
        migrator.registerMigration("v12") { db in
            try createEventTables(db)
        }
        migrator.registerMigration("v13") { db in
            // The rows move as they are, so no repull is needed. SQLite cannot rename an index,
            // so the tune index is made again under the new table's name.
            try db.execute(sql: "ALTER TABLE notation_pages RENAME TO scans")
            try db.execute(sql: "DROP INDEX notation_pages_on_tune_id")
            try db.create(index: "scans_on_tune_id", on: "scans", columns: ["tune_id"])
            try db.execute(sql: "ALTER TABLE notation_files RENAME TO scan_files")
            try db.execute(sql: "ALTER TABLE scan_files RENAME COLUMN page_id TO scan_id")
            // The API refuses the old table name, and a queued change keeps its place in line.
            try db.execute(sql: "UPDATE outbox SET table_name = 'scans' WHERE table_name = 'notation_pages'")
        }
        migrator.registerMigration("v14") { db in
            try db.create(table: "scan_views") { t in
                t.primaryKey("id", .text)
                t.column("server_seq", .integer)
                t.column("created_at", .text).notNull()
                t.column("tune_id", .text).notNull()
                t.column("context", .text).notNull()
                t.column("list_id", .text)
                t.column("started_at", .text).notNull().indexed()
                t.column("viewed_ms", .integer).notNull()
            }
        }
        migrator.registerMigration("v15") { db in
            // The server holds the same defaults, so no repull is needed.
            let table = SyncTable.userSettings.rawValue
            try db.alter(table: table) { t in
                t.add(column: "new_tune_genre", .text)
                t.add(column: "new_tune_status", .text).notNull().defaults(sql: "'want_to_learn'")
            }
            // A row pulled from a server that already had the fields kept them in `extra`.
            for column in ["new_tune_genre", "new_tune_status"] {
                try db.execute(
                    sql: """
                        UPDATE user_settings
                        SET \(column) = json_extract(extra, '$.\(column)')
                        WHERE json_type(extra, '$.\(column)') = 'text'
                        """)
                try db.execute(sql: "UPDATE user_settings SET extra = json_remove(extra, '$.\(column)')")
            }
            try db.execute(
                sql: """
                    UPDATE outbox
                    SET data = json_set(data,
                        '$.new_tune_genre', (SELECT new_tune_genre FROM user_settings WHERE id = outbox.row_id),
                        '$.new_tune_status', coalesce(
                            (SELECT new_tune_status FROM user_settings WHERE id = outbox.row_id), 'want_to_learn'))
                    WHERE table_name = ? AND data IS NOT NULL AND json_type(data, '$.new_tune_status') IS NULL
                    """,
                arguments: [table])
        }
        migrator.registerMigration("v16") { db in
            try createSyncTable(db, .entitlements) { t in
                t.column("premium_source", .text)
                t.column("premium_expires_at", .text)
                t.column("auto_renews", .boolean).notNull()
                t.column("trial_ends_at", .text)
                t.column("premium_quota_bytes", .integer).notNull()
                t.column("free_quota_bytes", .integer).notNull()
                t.column("recording_notice_seen_at", .text)
                t.column("trial_reminder_seen_at", .text)
                t.column("trial_end_seen_at", .text)
            }
            // The row was pulled, and skipped, before this build stored the table.
            try repull(db)
        }
        migrator.registerMigration("v17") { db in
            // The server gives the row a new server_seq along with the field, so no repull is
            // needed.
            try db.alter(table: "entitlements") { t in t.add(column: "trial_starts_at", .text) }
            // A row pulled from a server that already had the field kept it in `extra`.
            try db.execute(
                sql: """
                    UPDATE entitlements
                    SET trial_starts_at = json_extract(extra, '$.trial_starts_at')
                    WHERE json_type(extra, '$.trial_starts_at') = 'text'
                    """)
            try db.execute(sql: "UPDATE entitlements SET extra = json_remove(extra, '$.trial_starts_at')")
        }
        migrator.registerMigration("v18") { db in
            // The server gives the row a new server_seq along with the field, so no repull is
            // needed.
            try db.alter(table: "entitlements") { t in
                t.add(column: "paid_grants", .jsonText).notNull().defaults(sql: "'[]'")
            }
            // A row pulled from a server that already had the field kept it in `extra`.
            try db.execute(
                sql: """
                    UPDATE entitlements
                    SET paid_grants = json_extract(extra, '$.paid_grants')
                    WHERE json_type(extra, '$.paid_grants') = 'array'
                    """)
            try db.execute(sql: "UPDATE entitlements SET extra = json_remove(extra, '$.paid_grants')")
        }
        migrator.registerMigration("v19") { db in
            // The server no longer sends the field, so a pulled row could not fill the column.
            try db.alter(table: "entitlements") { t in t.drop(column: "free_quota_bytes") }
            // Scans refused as Premium only now wait as held changes, so no scan is queued again
            // from this list.
            try db.execute(sql: "DELETE FROM meta WHERE key = 'scan_requeues'")
        }
        migrator.registerMigration("v20") { db in
            // The server holds the same nulls, so no repull is needed.
            let table = SyncTable.recordings.rawValue
            try db.alter(table: table) { t in
                t.add(column: "notes", .text)
                t.add(column: "players", .text)
                t.add(column: "place_name", .text)
                t.add(column: "place_lat", .double)
                t.add(column: "place_lon", .double)
                t.add(column: "place_accuracy_m", .integer)
            }
            let columns: [(name: String, types: String)] = [
                ("notes", "'text'"), ("players", "'text'"), ("place_name", "'text'"),
                ("place_lat", "'real', 'integer'"), ("place_lon", "'real', 'integer'"),
                ("place_accuracy_m", "'integer'"),
            ]
            // A row pulled from a server that already had the fields kept them in `extra`.
            for (column, types) in columns {
                try db.execute(
                    sql: """
                        UPDATE recordings
                        SET \(column) = json_extract(extra, '$.\(column)')
                        WHERE json_type(extra, '$.\(column)') IN (\(types))
                        """)
            }
            try db.execute(
                sql: "UPDATE recordings SET extra = json_remove(extra, "
                    + columns.map { "'$.\($0.name)'" }.joined(separator: ", ") + ")")
            // A queued change that predates the fields carries them from the row, so a pushed
            // upsert never leaves them out.
            let assignments = columns.map(\.name).map { column in
                """
                '$.\(column)', CASE WHEN json_type(data, '$.\(column)') IS NULL
                    THEN (SELECT \(column) FROM recordings WHERE id = outbox.row_id)
                    ELSE json_extract(data, '$.\(column)') END
                """
            }.joined(separator: ", ")
            try db.execute(
                sql: """
                    UPDATE outbox SET data = json_set(data, \(assignments))
                    WHERE table_name = ? AND data IS NOT NULL
                    """,
                arguments: [table])
        }
        migrator.registerMigration("v21") { db in
            try createSyncTable(db, .places) { t in
                t.column("name", .text).notNull()
                t.column("lat", .double).notNull()
                t.column("lon", .double).notNull()
                t.column("address", .text)
                t.column("apple_place_id", .text)
            }
            // Places another device saved sit behind the cursor, skipped before this build stored the table.
            try repull(db)
            let table = SyncTable.recordings.rawValue
            try db.alter(table: table) { t in
                t.add(column: "place_id", .text)
                t.add(column: "place_origin", .text)
            }
            // A row pulled from a server that already had the fields kept them in `extra`.
            for column in ["place_id", "place_origin"] {
                try db.execute(
                    sql: """
                        UPDATE recordings
                        SET \(column) = json_extract(extra, '$.\(column)')
                        WHERE json_type(extra, '$.\(column)') = 'text'
                        """)
            }
            try db.execute(sql: "UPDATE recordings SET extra = json_remove(extra, '$.place_id', '$.place_origin')")
            // The server infers the same origin for the rows it holds and sends them again, so
            // this only keeps a row not yet pushed valid: origin is set exactly with coordinates.
            try db.execute(
                sql: """
                    UPDATE recordings
                    SET place_origin = CASE
                        WHEN place_accuracy_m IS NOT NULL THEN 'device'
                        WHEN place_name IS NOT NULL THEN 'picked'
                        WHEN source = 'upload' THEN 'file'
                        ELSE 'picked' END
                    WHERE place_lat IS NOT NULL AND place_origin IS NULL
                    """)
            // A queued change that predates the fields carries them from the row, so a pushed
            // upsert never leaves them out.
            try db.execute(
                sql: """
                    UPDATE outbox
                    SET data = json_set(data,
                        '$.place_id', (SELECT place_id FROM recordings WHERE id = outbox.row_id),
                        '$.place_origin', (SELECT place_origin FROM recordings WHERE id = outbox.row_id))
                    WHERE table_name = ? AND data IS NOT NULL AND json_type(data, '$.place_origin') IS NULL
                        AND EXISTS (SELECT 1 FROM recordings WHERE id = outbox.row_id)
                    """,
                arguments: [table])
        }
        migrator.registerMigration("v22") { db in
            let table = SyncTable.userSettings.rawValue
            try db.alter(table: table) { t in
                t.add(column: "tuner_a4_hz", .integer).notNull().defaults(sql: "440")
            }
            // A row pulled from a server that already had the field kept it in `extra`.
            try db.execute(
                sql: """
                    UPDATE user_settings
                    SET tuner_a4_hz = json_extract(extra, '$.tuner_a4_hz')
                    WHERE json_type(extra, '$.tuner_a4_hz') = 'integer'
                    """)
            try db.execute(
                sql: """
                    UPDATE user_settings SET extra = json_remove(extra, '$.tuner_a4_hz')
                    WHERE json_type(extra, '$.tuner_a4_hz') = 'integer'
                    """)
            try db.execute(
                sql: """
                    UPDATE outbox
                    SET data = json_set(data, '$.tuner_a4_hz', coalesce(
                        (SELECT tuner_a4_hz FROM user_settings WHERE id = outbox.row_id), 440))
                    WHERE table_name = ? AND data IS NOT NULL AND json_type(data, '$.tuner_a4_hz') IS NULL
                    """,
                arguments: [table])
        }
        migrator.registerMigration("v23") { db in
            let table = SyncTable.recordings.rawValue
            let text = ["split_from_id", "split_id", "created_by_split_id", "split_completed_id"]
            try db.alter(table: table) { t in
                for column in text { t.add(column: column, .text) }
                t.add(column: "split_size", .integer)
            }
            // A row pulled from a server that already had the fields kept them in `extra`.
            for column in text {
                try db.execute(
                    sql: """
                        UPDATE recordings
                        SET \(column) = json_extract(extra, '$.\(column)')
                        WHERE json_type(extra, '$.\(column)') = 'text'
                        """)
            }
            try db.execute(
                sql: """
                    UPDATE recordings SET split_size = json_extract(extra, '$.split_size')
                    WHERE json_type(extra, '$.split_size') = 'integer'
                    """)
            try db.execute(
                sql: """
                    UPDATE recordings SET extra = json_remove(extra, '$.split_from_id', '$.split_id',
                        '$.split_size', '$.created_by_split_id', '$.split_completed_id')
                    """)
            // split_completed_id is server-owned, so only the client-owned fields are carried.
            let owned = ["split_from_id", "split_id", "split_size", "created_by_split_id"]
            let assignments = owned.map { column in
                "'$.\(column)', (SELECT \(column) FROM recordings WHERE id = outbox.row_id)"
            }.joined(separator: ", ")
            try db.execute(
                sql: """
                    UPDATE outbox SET data = json_set(data, \(assignments))
                    WHERE table_name = ? AND data IS NOT NULL AND json_type(data, '$.split_id') IS NULL
                        AND EXISTS (SELECT 1 FROM recordings WHERE id = outbox.row_id)
                    """,
                arguments: [table])
        }
        migrator.registerMigration("v24") { db in
            let table = SyncTable.recordings.rawValue
            try db.alter(table: table) { t in
                t.add(column: "isolate_effect", .text).notNull().defaults(sql: "'solo'")
                t.add(column: "isolate_pan_start", .integer).notNull().defaults(sql: "-100")
                t.add(column: "isolate_pan_end", .integer).notNull().defaults(sql: "100")
                t.add(column: "isolate_low_hz", .integer).notNull().defaults(sql: "40")
                t.add(column: "isolate_high_hz", .integer).notNull().defaults(sql: "16000")
                t.add(column: "is_mono", .boolean)
            }
            // A row pulled from a server that already had the fields kept them in `extra`.
            try db.execute(
                sql: """
                    UPDATE recordings SET isolate_effect = json_extract(extra, '$.isolate_effect')
                    WHERE json_extract(extra, '$.isolate_effect') IN ('solo', 'mute')
                    """)
            let integers = ["isolate_pan_start", "isolate_pan_end", "isolate_low_hz", "isolate_high_hz"]
            for column in integers {
                try db.execute(
                    sql: """
                        UPDATE recordings SET \(column) = json_extract(extra, '$.\(column)')
                        WHERE json_type(extra, '$.\(column)') = 'integer'
                        """)
            }
            try db.execute(
                sql: """
                    UPDATE recordings SET is_mono = json_extract(extra, '$.is_mono')
                    WHERE json_type(extra, '$.is_mono') IN ('true', 'false')
                    """)
            try db.execute(
                sql: """
                    UPDATE recordings SET extra = json_remove(extra, '$.isolate_effect', '$.isolate_pan_start',
                        '$.isolate_pan_end', '$.isolate_low_hz', '$.isolate_high_hz', '$.is_mono')
                    """)
            // A queued change that predates the fields carries them from the row, so a pushed
            // upsert never leaves them out.
            let assignments = (["isolate_effect"] + integers).map { column in
                "'$.\(column)', (SELECT \(column) FROM recordings WHERE id = outbox.row_id)"
            }.joined(separator: ", ")
            // is_mono is stored as 0/1 but goes on the wire as a JSON boolean.
            let monoAssignment = """
                '$.is_mono', (SELECT CASE WHEN is_mono IS NULL THEN json('null') WHEN is_mono THEN json('true')
                    ELSE json('false') END FROM recordings WHERE id = outbox.row_id)
                """
            try db.execute(
                sql: """
                    UPDATE outbox SET data = json_set(data, \(assignments), \(monoAssignment))
                    WHERE table_name = ? AND data IS NOT NULL AND json_type(data, '$.isolate_effect') IS NULL
                        AND EXISTS (SELECT 1 FROM recordings WHERE id = outbox.row_id)
                    """,
                arguments: [table])
        }
        migrator.registerMigration("v25") { db in
            try db.alter(table: "recording_files") { t in t.add(column: "handoff", .jsonText) }
        }
        migrator.registerMigration("v26") { db in
            // A change queued before the column names no rows, which reads as nil.
            try db.alter(table: "outbox") { t in t.add(column: "cascaded", .jsonText) }
        }
        migrator.registerMigration("v27") { db in
            // A change queued before the column is the musician's own edit.
            try db.alter(table: "outbox") { t in
                t.add(column: "is_revival_resend", .boolean).notNull().defaults(to: false)
            }
        }
        migrator.registerMigration("v28") { db in
            // The defaults match the server's, so a row pulled before it had the fields needs no
            // repull.
            try db.alter(table: "entitlements") { t in
                t.add(column: "free_recording_limit", .integer).notNull().defaults(to: 5)
                t.add(column: "free_quota_bytes", .integer).notNull().defaults(to: 100_000_000)
            }
            // A row pulled from a server that already had the fields kept them in `extra`.
            for column in ["free_recording_limit", "free_quota_bytes"] {
                try db.execute(
                    sql: """
                        UPDATE entitlements
                        SET \(column) = json_extract(extra, '$.\(column)')
                        WHERE json_type(extra, '$.\(column)') = 'integer'
                        """)
                try db.execute(sql: "UPDATE entitlements SET extra = json_remove(extra, '$.\(column)')")
            }
        }
        migrator.registerMigration("v29") { db in
            // Local only: which device catalog row each copied row came from.
            try db.create(table: "copied_rows") { t in
                t.primaryKey("device_id", .text)
                t.column("table_name", .text).notNull()
                t.column("account_id", .text).notNull().unique()
                t.column("refused_reason", .text)
            }
        }
        migrator.registerMigration("v30") { db in
            // The defaults match the server's, so a row recorded or pulled before the fields
            // needs no repull.
            let plays = SyncTable.playEvents.rawValue
            let practice = SyncTable.practiceSessions.rawValue
            try db.alter(table: plays) { t in
                t.add(column: "timed", .boolean).notNull().defaults(sql: "1")
                t.add(column: "skipped", .boolean).notNull().defaults(sql: "0")
                t.add(column: "repeated", .boolean).notNull().defaults(sql: "0")
                t.add(column: "opened_externally", .boolean).notNull().defaults(sql: "0")
                t.add(column: "service", .text)
            }
            try db.alter(table: practice) { t in t.add(column: "isolate", .text) }
            // A queued insert that predates the fields carries their defaults, so the pushed row
            // names every field, as one recorded now does.
            try db.execute(
                sql: """
                    UPDATE outbox SET data = json_set(data, '$.timed', json('true'), '$.skipped', json('false'),
                        '$.repeated', json('false'), '$.opened_externally', json('false'), '$.service', json('null'))
                    WHERE table_name = ? AND data IS NOT NULL AND json_type(data, '$.timed') IS NULL
                    """,
                arguments: [plays])
            try db.execute(
                sql: """
                    UPDATE outbox SET data = json_set(data, '$.isolate', json('null'))
                    WHERE table_name = ? AND data IS NOT NULL AND json_type(data, '$.isolate') IS NULL
                    """,
                arguments: [practice])
        }
        migrator.registerMigration("v31") { db in
            try db.alter(table: SyncTable.recordings.rawValue) { t in
                t.add(column: "player_names", .jsonText).notNull().defaults(sql: "'[]'")
                t.add(column: "source_name", .text)
                t.add(column: "source_url", .text)
                t.add(column: "key", .text)
            }
            try db.alter(table: SyncTable.tunes.rawValue) { t in
                t.add(column: "composer_names", .jsonText).notNull().defaults(sql: "'[]'")
            }
            try db.alter(table: SyncTable.userTunes.rawValue) { t in
                t.add(column: "learned_from_names", .jsonText).notNull().defaults(sql: "'[]'")
            }
            // A row pulled from a server that already had the fields kept them in `extra`.
            for column in ["source_name", "source_url", "key"] {
                try db.execute(
                    sql: """
                        UPDATE recordings SET \(column) = json_extract(extra, '$.\(column)')
                        WHERE json_type(extra, '$.\(column)') = 'text'
                        """)
            }
            // The server gave every live Slippery-Hill import its Source and Link without a new
            // updated_at, so an edit pushed before the next pull would send them back empty. A row
            // pulled with the Source present, even cleared, already holds what the server holds.
            try db.execute(
                sql: """
                    UPDATE recordings SET source_name = ?, source_url = origin_url
                    WHERE origin = 'slippery_hill' AND deleted_at IS NULL
                        AND json_type(extra, '$.source_name') IS NULL
                    """,
                arguments: [V31MigrationRules.slipperyHillSourceName])
            try db.execute(
                sql: """
                    UPDATE recordings SET extra = json_remove(extra, '$.source_name', '$.source_url', '$.key')
                    WHERE json_type(extra, '$.source_name') IS NOT NULL OR json_type(extra, '$.source_url') IS NOT NULL
                        OR json_type(extra, '$.key') IS NOT NULL
                    """)
            try fillNameList(
                db, table: .recordings, list: "player_names", text: "players",
                limit: V31MigrationRules.playersLength)
            try fillNameList(
                db, table: .tunes, list: "composer_names", text: "composer", limit: V31MigrationRules.composerLength)
            try fillNameList(
                db, table: .userTunes, list: "learned_from_names", text: "learned_from",
                limit: V31MigrationRules.learnedFromLength)
            // Queued changes stay as they are: the server keeps the stored list when a push
            // omits it, and splits the pushed text only when the text changed.
            try db.execute(sql: "DELETE FROM meta WHERE key = 'recordings_origin'")
            // The source and key of rows pulled before this build, and the source the server
            // gives older imports, are known only to the server.
            try repull(db)
        }
        migrator.registerMigration("v32") { db in
            try db.alter(table: SyncTable.recordings.rawValue) { t in t.add(column: "mode", .text) }
            // A row pulled from a server that already had the mode kept it in `extra`. Every row
            // pulled since v31 holds it there, so nothing is pulled again.
            try db.execute(
                sql: """
                    UPDATE recordings SET mode = json_extract(extra, '$.mode')
                    WHERE json_type(extra, '$.mode') = 'text'
                    """)
            try db.execute(
                sql: """
                    UPDATE recordings SET extra = json_remove(extra, '$.mode')
                    WHERE json_type(extra, '$.mode') IS NOT NULL
                    """)
        }
        migrator.registerMigration("v33") { db in
            let recordings = SyncTable.recordings.rawValue
            let links = SyncTable.recordingLinks.rawValue
            try db.alter(table: recordings) { t in
                t.add(column: "tunings", .jsonText).notNull().defaults(sql: "'{}'")
            }
            try db.alter(table: links) { t in
                t.add(column: "key", .text)
                t.add(column: "mode", .text)
                t.add(column: "tunings", .jsonText).notNull().defaults(sql: "'{}'")
            }
            // A row pulled from a server that already had the fields kept them in `extra`.
            let moved = [
                (recordings, "tunings", "object"), (links, "tunings", "object"), (links, "key", "text"),
                (links, "mode", "text"),
            ]
            for (table, column, type) in moved {
                try db.execute(
                    sql: """
                        UPDATE \(table) SET \(column) = json_extract(extra, '$.\(column)')
                        WHERE json_type(extra, '$.\(column)') = '\(type)'
                        """)
                try db.execute(
                    sql: """
                        UPDATE \(table) SET extra = json_remove(extra, '$.\(column)')
                        WHERE json_type(extra, '$.\(column)') IS NOT NULL
                        """)
            }
            // The server fills these on rows it already holds, so only it knows them.
            try repull(db)
        }
        migrator.registerMigration("v34") { db in
            // Null until this device knows the answer. The pull cursor stays: an answer set on
            // another device is pulled as a changed row, or is already in `extra`.
            let columns = ["ai_photos_allowed", "ai_text_allowed"]
            try db.alter(table: SyncTable.userSettings.rawValue) { t in
                for column in columns { t.add(column: column, .boolean) }
            }
            // A row pulled from a server that already had the fields kept them in `extra`.
            for column in columns {
                try db.execute(
                    sql: """
                        UPDATE user_settings SET \(column) = json_extract(extra, '$.\(column)')
                        WHERE json_type(extra, '$.\(column)') IN ('true', 'false')
                        """)
                try db.execute(
                    sql: """
                        UPDATE user_settings SET extra = json_remove(extra, '$.\(column)')
                        WHERE json_type(extra, '$.\(column)') IS NOT NULL
                        """)
                // No build before this one could ask, so a queued answer is only an echo of a pulled
                // one, and could replace a newer no.
                try db.execute(
                    sql: """
                        UPDATE outbox SET data = json_remove(data, '$.\(column)')
                        WHERE table_name = 'user_settings' AND json_type(data, '$.\(column)') IS NOT NULL
                        """)
            }
        }
        return migrator
    }()

    /// Fills a new name list column. A list pulled into `extra` before this build knew the column
    /// moves there as it is while the row's text still matches it. Every other row, one whose text
    /// was edited on this device since the pull included, gets the names split from its text, as
    /// the server's migration split them, so a queued edit never pushes a list the server refuses.
    private static func fillNameList(
        _ db: Database, table: SyncTable, list: String, text: String, limit: Int
    ) throws {
        // A row with neither text nor a pulled list gets no names.
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT id, \(text) AS text, extra FROM \(table.rawValue)
                WHERE \(text) IS NOT NULL OR json_type(extra, '$.\(list)') IS NOT NULL
                """)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let decoder = JSONDecoder()
        let update = try db.makeStatement(sql: "UPDATE \(table.rawValue) SET \(list) = ? WHERE id = ?")
        for row in rows {
            let storedText = row["text"] as String?
            let extra = try decoder.decode(JSONObject.self, from: Data((row["extra"] as String).utf8))
            let names: [String]
            if let pulled = pulledNames(extra[list]), V31MigrationRules.text(pulled, limit: limit) == storedText {
                names = pulled
            } else {
                names = V31MigrationRules.names(storedText)
            }
            guard !names.isEmpty else { continue }
            let encoded = String(decoding: try encoder.encode(names), as: UTF8.self)
            try update.execute(arguments: [encoded, row["id"] as String])
        }
        try db.execute(
            sql: """
                UPDATE \(table.rawValue) SET extra = json_remove(extra, '$.\(list)')
                WHERE json_type(extra, '$.\(list)') IS NOT NULL
                """)
    }

    /// The names in a pulled list value, nil unless it is an array of strings.
    private static func pulledNames(_ value: JSONValue?) -> [String]? {
        guard case .array(let items) = value else { return nil }
        var names: [String] = []
        for item in items {
            guard case .string(let name) = item else { return nil }
            names.append(name)
        }
        return names
    }

    /// Makes the next pull fetch every row again. Queued changes stay and win over pulled rows
    /// that are older, as they always do.
    static func repull(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.pullCursor.rawValue])
    }

    private static func createMeta(_ db: Database) throws {
        try db.create(table: "meta") { t in
            t.primaryKey("key", .text)
            t.column("value", .jsonText).notNull()
        }
    }

    private static func createOutbox(_ db: Database) throws {
        try db.create(table: "outbox") { t in
            t.autoIncrementedPrimaryKey("seq")
            t.column("table_name", .text).notNull()
            t.column("row_id", .text).notNull()
            t.column("op", .text).notNull()
            t.column("updated_at", .text).notNull()
            t.column("data", .jsonText)
            t.uniqueKey(["table_name", "row_id"])
        }
    }

    /// Each synced table's own columns follow the bookkeeping every row shares. Indexes exist
    /// only where a query filters.
    private static func createSyncTables(_ db: Database) throws {
        try createSyncTable(db, .tunes) { t in
            t.column("title", .text).notNull().indexed()
            t.column("alternate_titles", .jsonText).notNull()
            t.column("composer", .text)
            t.column("genre", .text)
            t.column("tune_type", .text)
            t.column("key", .text)
            t.column("modes", .jsonText).notNull()
            t.column("time_signature", .text)
            t.column("part_structure", .text)
            t.column("is_crooked", .boolean).notNull()
            t.column("lyrics", .text)
            t.column("tunings", .jsonText).notNull()
        }
        try createSyncTable(db, .userTunes) { t in
            t.column("tune_id", .text).notNull().indexed()
            t.column("status", .text).notNull()
            t.column("learned_from", .text)
            t.column("learned_on", .text)
            t.column("notes", .text)
            t.column("archived_at", .text)
        }
        try createSyncTable(db, .lists) { t in
            t.column("name", .text).notNull()
            t.column("position", .integer).notNull()
        }
        try createSyncTable(db, .listItems) { t in
            t.column("list_id", .text).notNull().indexed()
            t.column("user_tune_id", .text).notNull().indexed()
            t.column("position", .integer).notNull()
        }
        try createSyncTable(db, .recordingLinks) { t in
            t.column("tune_id", .text).notNull().indexed()
            t.column("url", .text).notNull()
            t.column("provider", .text).notNull()
            t.column("provider_ref", .text)
            t.column("title", .text)
            t.column("label", .text)
            t.column("artwork_url", .text)
            t.column("position", .integer).notNull()
        }
        try createSyncTable(db, .recordings) { t in
            t.column("tune_id", .text).indexed()
            t.column("source", .text).notNull()
            t.column("recorded_at", .text).notNull()
            t.column("label", .text)
            t.column("position", .integer).notNull()
            t.column("state", .text).notNull()
            t.column("duration_ms", .integer)
            t.column("playback_mime", .text)
            t.column("playback_bytes", .integer)
            t.column("error", .text)
            t.column("source_duration_ms", .integer)
            t.column("playback_start_ms", .integer)
            t.column("playback_end_ms", .integer)
            t.column("playback_rev", .text)
            t.column("peaks_rev", .text)
            t.column("trim_start_ms", .integer).notNull().defaults(to: 0)
            t.column("trim_end_ms", .integer)
            t.column("speed_percent", .integer).notNull().defaults(to: 100)
            t.column("pitch_cents", .integer).notNull().defaults(to: 0)
        }
        try createSyncTable(db, .userSettings) { t in
            t.column("audio_quality", .text).notNull()
            t.column("instruments", .jsonText).notNull()
        }
    }

    /// The on-device state of each recording's audio file, keyed by the recording's own ID.
    /// Not synced: the server never sees where a device keeps or how it names a file.
    private static func createRecordingFiles(_ db: Database) throws {
        try db.create(table: "recording_files") { t in
            t.primaryKey("id", .text)
            t.column("local_state", .text).notNull().indexed()
            t.column("file_name", .text)
            t.column("content_type", .text)
            t.column("bytes", .integer)
            t.column("local_duration_ms", .integer)
            t.column("blob_rev", .text)
            t.column("blob_start_ms", .integer).notNull().defaults(to: 0)
            t.column("peaks_file_name", .text)
            t.column("peaks_rev", .text)
            t.column("error", .text)
            t.column("tune_id", .text)
            t.column("recorded_at", .text)
            t.column("upload_attempts", .integer).notNull().defaults(to: 0)
            t.column("next_attempt_at", .text)
            t.column("updated_at", .text).notNull()
        }
    }

    /// The history tables, in the API's row shape. Event rows are never edited or deleted, so
    /// they carry none of a synced row's bookkeeping; a play or practice session recorded here
    /// has no `server_seq` until its push result lands.
    private static func createEventTables(_ db: Database) throws {
        try db.create(table: SyncTable.playEvents.rawValue) { t in
            t.primaryKey("id", .text)
            t.column("server_seq", .integer)
            t.column("created_at", .text).notNull()
            t.column("context", .text).notNull()
            t.column("started_at", .text).notNull().indexed()
            t.column("listened_ms", .integer).notNull()
            t.column("recording_id", .text)
            t.column("link_id", .text)
            t.column("list_id", .text)
            t.column("tune_id", .text)
        }
        try db.create(table: SyncTable.practiceSessions.rawValue) { t in
            t.primaryKey("id", .text)
            t.column("server_seq", .integer)
            t.column("created_at", .text).notNull()
            t.column("recording_id", .text).notNull()
            t.column("tune_id", .text)
            t.column("started_at", .text).notNull().indexed()
            t.column("duration_ms", .integer).notNull()
            t.column("speed_percent", .integer).notNull()
            t.column("pitch_cents", .integer).notNull()
            t.column("loop_ids", .jsonText).notNull()
        }
        try db.create(table: "status_changes") { t in
            t.primaryKey("id", .text)
            t.column("server_seq", .integer).notNull()
            t.column("user_tune_id", .text).notNull()
            t.column("from_status", .text)
            t.column("to_status", .text).notNull()
            t.column("changed_at", .text).notNull().indexed()
        }
    }

    private static func createSyncTable(
        _ db: Database, _ table: SyncTable, columns: (TableDefinition) -> Void
    ) throws {
        try createSyncTable(db, named: table.rawValue, columns: columns)
    }

    /// For a migration whose table has since been renamed, so it keeps creating the name it
    /// always did.
    private static func createSyncTable(
        _ db: Database, named name: String, columns: (TableDefinition) -> Void
    ) throws {
        try db.create(table: name) { t in
            t.primaryKey("id", .text)
            t.column("created_at", .text).notNull()
            t.column("updated_at", .text).notNull()
            t.column("deleted_at", .text)
            t.column("server_seq", .integer).notNull()
            columns(t)
            t.column("extra", .jsonText).notNull()
        }
    }
}
