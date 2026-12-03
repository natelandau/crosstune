# Sync pull cases

Each case starts from a local database, applies one page of the main pull, and checks the local database that results.

`input.local` and `expected.local` describe the local database:

- `rows`: an object keyed by table name. Each value is the table's rows, in any order, as wire rows without ownership keys. A case compares only the tables it names and, for each row, only the fields the expected row carries. Each of those fields must be present on the stored row: a missing field and a null field differ. Timestamps compare by instant. A table named with an empty list must hold no rows.
- `outbox`: the queue of unsent changes, in queue order, as in `fixtures/outbox`. An entry a revival queued to send a row again carries `"resent": true`. Every other entry leaves the key out, never `false`. It compares like every other entry field: an expected entry without it must not be a re-send.
- `pull_cursor` and `events_cursor`: the stored cursors.
- `local_only`: optional. The recordings and scans kept local until there is room or the account is Premium. In `input.local` it is the stored list. In `expected.local` it is the list that counts: a row counts only while its upsert is queued. Left out of `expected.local`, it is not compared.
- `absent_fields`: optional, only in `expected.local`. An object keyed by table name whose value lists field names that no stored row of that table may carry, such as the ownership key `user_id`.
- `recording_files`: optional. The ids of the recordings whose audio file the device stores. Left out of `input.local`, no file is stored. Left out of `expected.local`, it is not compared.
- `revival_holds`: optional. The ids of the tunes the client keeps live through pulls while an edit that brings them back waits, as `fixtures/revival` states. Left out of `input.local`, none is held. Left out of `expected.local`, it is not compared.
- `revival_kept_rows`: optional. The rows a pull or a push result kept live or filed for a held tune instead of storing the server's row, as `fixtures/revival` states, in any order. Each is `{"table", "id", "updated_at", "deleted_at"}`: `table` is `tunes`, `user_tunes`, `recording_links`, `list_items`, or `recordings`. `updated_at` is the row's local `updated_at` when it was kept. `deleted_at` is the `deleted_at` of the tombstone the row drops to, or null for a recording kept filed. The tombstone is the stored local row with `updated_at` and `deleted_at` both set to that value and every other field unchanged. A recording kept filed drops to the stored local row with `tune_id` null and every other field unchanged. The row must be stored in `input.local.rows`. Its tune is the row's own id for a tune, its `tune_id` for a user tune, link, or recording, and its user tune's `tune_id` for a list entry. Left out of `input.local`, none is kept. Left out of `expected.local`, it is not compared.

`input.page` is the pull page: `rows` holds `{table, row}` objects in server order, and `next_since` is the cursor the page ends at.

The cases pin these rules:

- A pulled row with no queued local edit replaces the local row, without its ownership keys.
- A queued local edit with a newer `updated_at` than the pulled row keeps the local row and its outbox entry.
- A pulled row with an equal or newer `updated_at` replaces the local row and removes the queued upsert for that row only, unless the upsert names rows in `cascaded`.
- A queued delete stays queued when a pulled row replaces the local row, so the server judges it.
- A queued upsert that names rows in `cascaded` stays queued like a delete when a pulled row replaces the local row, so the server sends those rows back.
- A pulled recording or scan that removes a queued upsert also ends its hold, since the server already has the row.
- A tombstone (`deleted_at` set) is stored like any other row.
- A row from a table this client has no store for is skipped.
- The entitlements row is stored.
- A field the client does not model is kept on the stored row.
- The pull cursor moves to `next_since` and the events cursor stays.
