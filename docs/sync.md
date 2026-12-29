# Crosstune sync

How a client's local copy and the server stay in step, and how the API
keeps serving older clients. The rest of the system: `architecture.md`.

## Push

- The client pushes the outbox in order. The API applies a batch in one
  transaction, parents before children, with one result per change:
  - `applied`: new, or a newer timestamp. An equal timestamp is a no-op
    that reports `applied`, so a replay is safe. The client stamps each
    write to a row strictly after the last.
  - `stale`: the stored row wins: it is newer, or a parent the change
    names is deleted. The response carries it. The client never judges it
    by timestamp.
  - `invalid`: only that change is refused. The client drops it and
    reports to Sentry.
- A row with an unknown field, or with a required field missing, is
  `invalid`. The exception: a recording push drops every field that only a
  pulled row carries (`state`, `split_completed_id`, ...) before
  validation, so a client that echoes pulled fields it does not know keeps
  syncing.
- A new field on a synced row keeps its stored value when a push omits
  it. Otherwise a released client that predates the field resets it on
  every edit.
- A column a server job fills after the client created the row can be
  replaced by any push. A push clears it only when its `base_server_seq`
  is at least the stored row's `server_seq`, or when it carries no
  `base_server_seq` (a client that predates the field). A client that
  edits before it pulls the filled row pushes that column empty.
- A link's `key`, `mode`, and `tunings` are read-only in every client, so
  an empty value in a push means the device has not received them, and the
  server keeps the stored ones. If a screen ever lets a person edit them,
  this rule must change, or clearing one will not work.
- Every client sends, with each change, the `server_seq` of the newest
  copy of the row it holds, from a pull or a push result, and 0 for a row
  it never received.
- Every client command that deletes dependents locally lists each one in
  the root row's change, `cascaded`. A change that replaces a queued one
  keeps its `cascaded` refs. The server sends every listed row it holds
  live again, so a device whose local cascade guessed wrong gets that row
  back.
- A delete of a row in a `CascadingTables` table (generated vocabulary)
  always sends `cascaded`, even empty. A missing list reads as a client
  that names no rows, which costs extra pull traffic.
- Every client delete goes through that platform's one cascading delete
  function, which walks `CascadeEdges` (generated vocabulary). No delete
  command walks dependents by hand. A new dependent table goes in its
  parent's `TableSpec.children`. A dependent that outlives its parent's
  delete also goes in its own `unfiled_parents`, which publishes the edge
  as `unfile`.
- Recordings hold audio, so a tune delete never deletes one. It unfiles
  each live recording under the tune, on the device and on the server:
  `tune_id` null, `updated_at` unchanged, no queued change. A recording is
  deleted only by its own delete, so a tune delete's `cascaded` never
  names a recording. The server still deletes the recordings an older
  client's tune delete names, or every one when `cascaded` is missing.
- A recording push that names a tune no account holds is stored unfiled,
  never `invalid`: a device can delete a tune before its first push, and
  an `invalid` recording leaves the outbox and never reaches the server.
  If the tune arrives later, the server files the recording under it. A
  push that names another account's tune is `invalid`.
- A tune that another device deleted comes back when a newer edit of the
  tune or of its user tune reaches the server. The device that made the
  edit restores the tune's user tunes, links, list entries, and filed
  recordings from its own copies:
  - While that edit is queued, a pull keeps those rows live and the
    recordings filed. The hold is stored, so it survives restarts and
    page boundaries. A recording that a pull or a push result returns
    unfiled with an `updated_at` newer than the local copy is another
    device's later write: stored as sent, never kept filed.
  - A tune result with `revived` makes the device queue its copies of
    the tune's rows again, stamped with the revival's time. A user tune
    result with `revivable_tune_id` makes it queue the tune again,
    stamped with that user tune edit's time. Never the current time: a
    newer tune delete from another device must still win in either push
    order. This applies even when the queued entry changed during the
    push.
  - A `stale` or `invalid` result, or a local delete of the tune, drops
    the kept copies.
- The server never keeps a deleted row's content to restore it later. The
  privacy policy promises that a delete keeps only a marker.
- History rows are accepted against a soft-deleted parent, so a device
  that played something another device deleted still saves its history.
- A column that can name a row only the device holds goes in
  `TableSpec.absent_parents`, never in `parents` alone. Server code that
  reads one checks that the row exists and is the caller's: another
  account can store that ID later.
- A new push rule that reads the stored row adds an action for it to
  the sync scenarios, `api/tests/sync_scenarios.py`. A rule that makes
  live rows depend on push order adds its table to
  `ORDER_DEPENDENT_TABLES` with a comment giving the reason, or a
  row-level skip beside the existing ones in that file. Never a skip of a
  whole merge.
- How to release a shape change: `releases.md`.

## Server writes and locks

- A server-side write to a synced row (a job, a sweep, a relink, a
  cascade) bumps `server_seq`, leaves `updated_at` alone, and holds
  `lock_user` through commit. A cascade leaves it alone so an edit that
  moved a dependent before the delete still applies.
- A job that calls a service does so outside any transaction, then writes
  only if the row is unchanged.
- A waiting request holds a pooled connection, so an unbounded wait lets
  one account hold them all:
  - A request bounds its waits on `lock_user`, the billing lock, and the
    Clerk ID lock that creating a new account takes, and answers 429 when
    the wait ends.
  - A request route that waits on `lock_user` or the billing lock counts
    against the account's in-flight budget, one budget shared by every
    such route. Before the wait, the route:
    - Checks that the caller owns the row named in the URL.
    - Refuses whatever it can refuse without the lock.
    - Runs any outside-service call inside the in-flight budget, so a
      busy account is refused before the call.
  - A request holds at most one pooled connection. A lock that needs a
    connection of its own runs the request's session on that connection,
    so requests from many accounts can never each hold one connection and
    wait for another.
  - Only jobs, ops commands, and the Clerk webhook, which no user can send
    at will, wait with no bound. One exception: a route that commits a
    money step takes the user lock again with no bound, inside the
    account's in-flight budget, so a timeout never leaves a refund
    without its cancel.
  - A webhook that gives up on a lock answers 503, never 429 or 200, so
    the sender delivers the event again.
- A write that moves a paid subscription between accounts takes the
  subscription's lock before any user lock, so two such writes never
  deadlock and each sees the subscription's current holder.
- The job runner claims round-robin across accounts, oldest last claim
  first, so one account's queue never delays the rest. Each account's last
  claim lives in its own table, never derived from queued rows.

## Local database

- A local shape change migrates in place and keeps every row, unsent edit,
  and unuploaded file.
  - Web: a new Dexie version with an upgrader. Apple: a migration
    appended to `Schema.migrator`. Each extends that client's migration
    test.
  - A web field that only this device fills, whose missing value reads
    the same as its empty one, takes a version with no upgrader: an
    upgrader rewrites every row, and a recording file row holds its
    audio.
  - A migration that adds a field or a table that only the server can
    fill resets the pull cursor. Unsent edits still win.
  - A merged Apple migration is never edited: a store that applied it
    never runs it again.
  - A merged Apple migration is never renamed: a store that holds an
    identifier the build does not know reads as one a newer build wrote.
- A client that finds an account's local database written by a newer
  client refuses to open it and asks for an update.
- A device removes a recording's or scan's audio only when the person
  deletes it, on any device, or confirms the account-deleted screen.
  Sign-out, an ended session, another account's sign-in, a newer database,
  and every server action keep it.
- Every path that clears a user's local data calls that platform's one
  guarded clear function, which keeps every recording and scan the server
  lacks. No path deletes a user's folder, database, or audio file by hand.
- The server never deletes a recording or scan on its own. A server cleanup
  of files marks that the server no longer holds a file, and never sends a
  delete, so a device that holds the audio keeps it.
- The Apple device catalog, the store used without an account:
  - Never syncs.
  - Only two paths delete its folder: the copy into an account, once
    every row and file arrived, and the person's choice to delete it from
    the device. Every other path that deletes folders keeps it.
  - The copy into an account carries every kind of row and file. A new
    table or file kind joins the copy in the same change.
  - The copy keeps each row's ID, so a second run changes nothing. A row
    whose ID another account owns gets a new ID, and so do its
    references.
  - A copy that started belongs to one account, and continues only on
    sign-in to that account.
- A file that only the device holds stays in device backups. A file the
  server holds stays out.
- A pulled row never overwrites a change in the outbox with a newer local
  timestamp. The next push settles it.
- Every sync loop, file transfers included, checks before each request
  that its engine has not been stopped, so an engine stopped during
  sign-out never sends one account's request with the next account's
  token.
- Every response a sync run or events pull receives (push results, pull
  and events pages, the account, notice results), and every upload slot
  grant and confirm answer, is dropped once the engine stops, never
  written, so a stopped engine never writes to a store that sign-out is
  removing.
- Every path that deletes a user's folder (sign-out, account deletion,
  removing another account's leftover folder) first cancels that user's
  background upload transfers, which outlive the engine and the app.
- An engine sends only its own account's token. Clerk's token source
  follows whoever is signed in now, not the engine's account.

## Supported client versions

- `CROSSTUNE_APPLE_MIN_VERSION` is the lowest Apple version the API serves.
  A request below it gets 426 `urn:crosstune:update-required`.
- The web has no lowest version. It loads a new version as soon as
  nothing open holds the reload, so the API keeps serving the version
  before it.
- The API keeps each account's last-seen version per platform. Raise
  `CROSSTUNE_APPLE_MIN_VERSION` only after the last-seen versions show no
  active account below it.
- API changes are expand, then contract: add the new shape and keep the
  old one working. Remove the old shape only once
  `CROSSTUNE_APPLE_MIN_VERSION` is past every build that uses it.
- `just api::breaking` fails a PR that breaks the base branch's contract.
  A deliberate removal adds the check's `error at` line to
  `api/breaking-changes-allowed.txt`.
