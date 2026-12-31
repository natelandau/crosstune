# Crosstune sync

How a client's local copy and the server stay in step, and how the API
keeps serving older clients. The rest of the system: `architecture.md`.

## Push

- A new field on a synced row keeps its stored value when a push omits
  it. Otherwise a released client that predates the field resets it on
  every edit.
- A push with a `base_server_seq` older than the stored row never clears
  a column that a server job fills. A device that edits before it pulls
  sends that column empty.
- Every client delete goes through that platform's one cascading delete
  function. No delete command walks dependents by hand.
- On a client, deleting another row never deletes a recording, because a
  recording holds audio.
- The server never keeps a deleted row's content to restore it later. The
  privacy policy promises that a delete keeps only a marker.
- A new push rule that depends on the stored row adds an action for it to
  `api/tests/sync_scenarios.py`. When push order changes its result,
  exempt only the rows or the table it affects, never a whole merge.
- How to release a shape change: `releases.md`.

## Server writes and locks

- A server write to a synced row bumps `server_seq` and holds `lock_user`
  through commit. A newer `updated_at` makes it win over an edit that a
  device has not sent: change `updated_at` only for that.
- A job that fills a synced row calls its service outside any
  transaction, then reads the row again and writes only if the result
  still applies.
- A signed-in request takes its first user or billing lock with a time
  limit, inside `account_slot`. Otherwise one account can hold every
  database connection.
- After a money step commits, the wait for the next lock has no time
  limit. A timeout there leaves a refund without its cancel.
- A request holds at most one pooled connection. Requests that each hold
  one and wait for a second block each other.

## Local database

- A local database change migrates in place and keeps every row, unsent
  edit, and unuploaded file.
- Audio, scans, and unsent edits that the server lacks leave a device
  only when the person deletes them or confirms their removal. Sign-out
  keeps them.
- Every path that clears a user's local data calls that platform's one
  guarded clear function, and never deletes the folder or the database
  itself.
- The server never deletes a recording or scan on its own. A server
  cleanup marks that the server no longer holds the files. A device that
  pulls a delete removes its own copy.
- Apple: a new table or file kind joins the copy from the device catalog
  into an account (`CatalogCopy`) in the same change.
- A file that only the device holds stays in device backups. A file the
  server holds stays out.
- Sync and file-transfer code checks that its engine has not stopped
  before each request and before it writes each response. Otherwise work
  for one account runs during the next account's session.
- A path that deletes a user's folder first cancels that user's
  background uploads, which outlive the engine and the app.

## Supported client versions

- An API change keeps the old shape working until no client in use needs
  it: the web version before the current one, and every Apple build from
  `CROSSTUNE_APPLE_MIN_VERSION` up.
- Raise `CROSSTUNE_APPLE_MIN_VERSION` only after the last-seen versions
  that the API records show no active account below it.
