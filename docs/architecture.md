# Crosstune architecture

- How one feature works: its code.
- Deploys and releases: `operations.md`.

## Stack

| Part              | Choice                                                                                          | Never                                                                                     |
| ----------------- | ----------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| iPhone, iPad, Mac | One native SwiftUI app                                                                          | Capacitor, which closes the iOS gaps only through native plugins                          |
| Android, browsers | The web client, an installable PWA. Android's store build is it in a Capacitor shell            | A native Android app: a third client and a third sync engine                              |
| API               | Python, FastAPI. Server audio work (transcode, trim, split, peaks, mono detection) in Python    | Speed, pitch, or isolate on the server: all play on the device                            |
| Web client        | React, Vite, React Router in data mode, React Aria Components, Motion, Tailwind `@theme` tokens | A component library (Ionic, daisyUI), or two component systems in one interface           |
| Apple local store | SQLite through GRDB                                                                             | SwiftData or SQLiteData: the sync rules need exact control of transactions and migrations |
| Web local store   | IndexedDB through Dexie                                                                         |                                                                                           |
| Sign-in           | Clerk. Its dashboard sets the sign-in methods                                                   | Magic links, self-hosted auth                                                             |
| Database          | Postgres on Neon, no extensions                                                                 | A vendor extension: the host changes with a connection string                             |
| Audio and images  | Cloudflare R2, Standard storage. RustFS in Docker locally                                       | A hosted bucket for local work                                                            |
| Hosts             | API on Railway. Web client and site on Cloudflare Workers                                       |                                                                                           |

- Two UI stacks and two sync engines, TypeScript and Swift, with the same
  behavior. A change to logic written in both follows "Logic written
  twice".
- Tailwind supplies tokens, spacing, and layout, never components.
- A change to what the Apple app collects, or a new SDK in it, updates
  the `PrivacyInfo.xcprivacy` of every target it touches
  (`apple/Crosstune/`, `apple/Share/`) in the same change, so it and the
  App Store privacy label agree.
- The API and its database sleep when idle, in every environment. Nothing
  holds a connection open or runs on a timer that keeps the host awake. A
  job runner never polls on a fixed interval.
- A null `owner_user_id` and `merged_into_id` on tunes are reserved for a
  shared catalog (`product.md`, Constraints for every release). Keep
  them.
- The apex domain is a static site that never calls the API or Clerk. The
  app is at `my.<domain>`. Never one URL split by session: the service
  worker serves the app shell at `/` offline.

## Boundaries

### Data flow

- Screens read only the local copy, through live queries. They never call
  the API.
- Nothing the tuner hears leaves the device.
- A user action runs a command. A command writes the row and an outbox
  entry in one transaction.
- Only the sync engine talks to the network. The one exception: files
  move over presigned R2 URLs in a transfer pass of their own, so a large
  upload never blocks a sync.
- A local row keeps every server field the client does not know, and a
  push sends it back unchanged, so an older client never erases a newer
  field.

### Contract

- The API knows nothing about its clients. The contract is its OpenAPI
  schema, `api/openapi.json`.
- Every validated list and field length is written once, in
  `api/src/crosstune/vocabulary.py`. Never a database table of
  vocabularies.
- Both clients' types, and their copies of every validated value and
  length, are generated from the contract by `just contract`. Run it after
  any API change. CI fails on a stale copy.
- A fixed value a client compares against, such as the URL a delete
  writes over an address, is published in the contract as its own schema
  and reaches each client through the generated vocabulary. Never a hand
  copy in a client.
- Display labels stay in each client, typed against the generated unions,
  so a new server value fails the build until it has a label.

### API requests

- Every `/v1` route except a webhook and the public search requires a
  Clerk bearer token. No user ID in a URL or a body. The server sets
  ownership from the token and scopes every query to the caller.
- One more exception: the recording upload confirm that takes the upload
  slot's token, for a client upload that cannot sign in: the web service
  worker, an Apple background wake. The slot's token
  is the only key, and it expires with its slot. It grants the confirm of
  that slot and nothing more: no read, no other slot, no other recording.
  Every token or recording refusal is the same 404.
- A request body is read only after its token verifies, and never past a
  size limit. The public search has no token and keeps the size limit.
- No CORS. Browsers reach the API on the same origin: through the Vite
  proxy locally, through the Worker when hosted.
- Errors are problem-details documents (RFC 9457). An unhandled exception
  is a 500 with no detail, and a Sentry report.
- A Sentry report redacts every API dataclass unless the class is marked
  `@reportable`. Mark a class only when every field is safe to report: no
  address, link, place, or user text.
- A Sentry report names an account only by its `users` row ID, never the
  Clerk ID, an email, or a name. A span names no account.
- Background work for one account, such as a job or one account's turn in
  a sweep, runs inside `account_scope`, its error logging included.
  Otherwise its Sentry reports name no account.
- The Apple app sends every API request and recording file through
  `URLSession.crosstune`, never `URLSession.shared`. A response in the
  shared URL cache stays on disk after sign-out.
- An Apple link lookup goes through `URLSession.linkLookup`, which keeps
  no cache, cookies, or credentials, so one site's lookup carries
  nothing to another.

### Client modules

- Apple color tokens live in `CrosstunePalette`. It depends on no other
  module, so the extensions can link it.
- Apple styles, other tokens, and controls with no feature knowledge live
  in `CrosstuneDesign`. `CrosstuneUI` depends on it, never the reverse, so
  the compiler rejects a style that reaches into a screen. A type that
  needs a feature's type, string, or sample data stays in `CrosstuneUI`.
- The widget extension imports only `CrosstunePalette`,
  `CrosstuneRecordingActivity`, `CrosstuneWidgetData`, and
  `CrosstuneWidgetIntents`. Never the store, sync, or audio modules.
- Widgets read only the per-user summary file the app writes to the App
  Group. Never the database or the API.
- A widget tap that starts something posts a request that the app's shell
  carries out. The extension never starts playback or recording.
- The share extension imports only `CrosstuneShare`, `CrosstunePalette`,
  and `CrosstuneVocabulary`. Never the store, sync, commands, audio,
  analytics, or design modules. It never writes the database. It writes
  only to the share inbox in `CrosstuneShare`.
- WidgetKit, ActivityKit, and widget and Live Activity intent code compile
  only under `#if os(iOS)`, since the same modules build for the Mac.
- An intent that starts a recording starts it on `RecorderHost`'s
  recorder, as the record sheet does. The Live Activity watches only that
  recorder.
- `CrosstuneAudio` holds the audio engine, playback, input, the tuner, and
  MusicKit. It depends on no store, command, or database module. Audio
  code that needs the store, a command, or a recording's row goes in
  `CrosstuneRecording`.
- `web/src/platform/` owns the frame, the pointer, reduced motion,
  haptics, the wake lock, the audio session, and the back button. A
  Capacitor shell adds one file, its `BackAdapter`.
- Web navigation is browser history, through React Router, never
  `window.location`. Never per-tab stacks apart from history: the
  browser's back and the app's back would disagree.

### Logic written twice

- Every rule written in more than one place (web, Apple, API) has a
  folder of shared cases under `fixtures/` and an entry in
  `fixtures/manifest.json`. Look there for every copy of a rule.
- A change to a listed source updates the shared cases and every other
  listed source in the same change.
- A new copy of a rule, or a new rule written twice, adds its folder and
  manifest entry in the same change.
- An intended difference between copies is a `platform_overrides` entry
  with a reason. Never an adapter that transforms one platform's input or
  result.

## Sources of truth

| Question                 | Answer                                                                                                                                                                      |
| ------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Which write wins         | The client's `updated_at`, capped at server time plus a tolerance on push. Last write wins, per row. Never per-field merges.                                                |
| What to pull next        | `server_seq`, one Postgres sequence. Bumped only under `lock_user` (Server writes and locks). A pull holds it shared. A cursor never skips a row.                           |
| Who owns a row           | The token.                                                                                                                                                                  |
| Is a row deleted         | `deleted_at`. Deletes are soft and tombstones are kept forever, so a deletion reaches every device. A delete clears the row's content.                                      |
| History                  | Plays, practice sessions, scan views, and status changes: insert-only, on their own route and cursor (`GET /v1/sync/events`), out of the main pull.                         |
| Which local database     | One per user, so two accounts on one device never share data. Sign-out deletes it (Accounts and sign-in). On Apple without an account, the device catalog (Local database). |
| Partial date             | UTC midnight at the start of its period, always shown in UTC, so a year never moves a day west of UTC.                                                                      |
| What an account can add  | Its grants, on the server (Entitlements).                                                                                                                                   |
| Which version is running | Each side's package or bundle version, which is also its Sentry release. Clients send theirs in `X-Client-Version` and `X-Client-Platform`.                                 |
| Host settings            | The host dashboards, never the repository. Configuration says how each deployable reads them.                                                                               |

## Sync

### Push

- The client pushes the outbox in order. The API applies a batch in one
  transaction, parents before children, with one result per change:
  - `applied`: new, or a newer timestamp. An equal timestamp is a no-op
    that reports `applied`, so a replay is safe. The client stamps each
    write to a row strictly after the last.
  - `stale`: the stored row wins: it is newer, or a parent the change
    names is deleted. The response carries it, and the client overwrites
    its copy, whatever the timestamps.
  - `invalid`: only that change is refused. The client drops it and
    reports to Sentry.
- A row with an unknown field, or with a required field missing, is
  `invalid`. The exception: a recording push drops every field that only a
  pulled row carries (`state`, `split_completed_id`, ...) before
  validation, so a client that echoes pulled fields it does not know keeps
  syncing.
- A missing optional field takes its default, so an upsert from a client
  that predates the field resets it.
- A field the server protects from older clients keeps its stored value
  when a push omits it: `tuner_a4_hz`, `place_id`, `place_origin`.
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
  that played something another device deleted still lands its history.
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
- How to release a shape change: `operations.md`.

### Server writes and locks

- A server-side write to a synced row (a job, a sweep, a relink, a
  cascade) bumps `server_seq`, leaves `updated_at` alone, and holds
  `lock_user` through commit. A cascade leaves it alone so an edit that
  moved a dependent before the delete still applies. One exception: a row
  the server itself deletes, such as the inactivity sweep's, takes the
  later of the delete's time and its own `updated_at`.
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

### Local database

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
  client deletes it and pulls from zero. Never the device catalog: no
  server holds its rows, so the app asks for an update and opens nothing.
- The Apple device catalog, the store used without an account:
  - Never syncs.
  - Only two paths delete its folder: the copy into an account, once
    every row and file landed, and the person's choice to delete it from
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
- A pulled row that is in the outbox with a newer local timestamp keeps the
  local row. The next push settles it.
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
- The web is always current and has no lowest version.
- The API keeps each account's last-seen version per platform. Raise
  `CROSSTUNE_APPLE_MIN_VERSION` only after the last-seen versions show no
  active account below it.
- API changes are expand, then contract: add the new shape and keep the
  old one working. Remove the old shape only once
  `CROSSTUNE_APPLE_MIN_VERSION` is past every build that uses it.
- `just api::breaking` fails a PR that breaks the base branch's contract.
  A deliberate removal adds the check's `error at` line to
  `api/breaking-changes-allowed.txt`.

## Entitlements

- Grants are the source of truth and never leave the server.
- RevenueCat is the source for paid grants. Every path reads the account
  from RevenueCat again and never trusts a webhook payload.
- A paid grant is keyed by RevenueCat's subscription ID. Never the store
  identifier: it changes with each Apple transaction and each Stripe plan
  change, so a renewal would become a second grant.
- A sandbox `apple` grant counts on every API, since TestFlight and App
  Review buy with sandbox money. A sandbox `stripe` grant counts only
  where the API is configured to accept it.
- The Apple app uses RevenueCat's anonymous customer until sign-in, then
  identifies its customer by the Clerk user ID. A purchase made without an
  account merges into the account at sign-in. The app then restores
  purchases, only if this device bought or restored Premium without an
  account, and only after the person's sign-in choice, so a cancelled
  sign-in moves nothing.
- A purchase or Restore without an account never takes an active
  subscription from an account. One that finds only an account's
  subscription unlocks nothing and says to sign in.
- Without an account, the Apple app reads Premium only from RevenueCat on
  the device, and keeps the last answer for offline use. Never from the
  API, which has no account to answer for.
- A step that moves money commits before the next step runs, so a retry
  never pays or refunds twice. Money steps run under a per-user billing
  lock (a session-level advisory lock), held across those commits.
- The entitlements row is the grants' resolved copy: server-written,
  read-only to clients.
  - It changes only when a grant is written, never when one expires or a
    deadline passes.
  - A client judges expiry against its own clock, plus a grace period
    when `auto_renews`, so an offline device neither keeps a comp
    forever nor loses a renewal it has not pulled.
- A one-time notice is a timestamp that the server sets once, never a
  settings field, so an older device cannot reset it.
- One rule says which recordings an account plays
  (`fixtures/playing-recordings`). The API and both clients share its
  cases. A screen asks that rule about a recording, never whether the
  account is Premium.
- No plan check on a recording's download, export, or delete, on the
  server or a client. No plan check on scans. Clients check the plan
  before playback, a new recording, and recording edits.
- The server refuses only additions. Edits and deletes always go through. A
  refused new row (`premium required`) stays on the client, with its file
  and outbox entry, and pushes again once the plan has room or the account
  is Premium. A pull that makes a waiting row sendable starts a sync run.

## Accounts and sign-in

- Without an account, a feature that only the server can do, such as
  saving audio from a link, offers an account instead. Never a sign-up
  before a free feature or a purchase (`product.md`, Constraints).
- Without an account, no location, link, or catalog data leaves the
  device. The API gets only two requests, both without a token: the
  region lookup, on a launch with no stored analytics choice, and the
  public search (Links and playback). The search sends only its text,
  providers, country, the random install ID, and the app's version and
  platform.
- Without an account, the Apple app refuses a file the server would
  refuse, so every file can move to an account later.
- Sign-in never loses device data.
- Sign-out deletes the account's local database. It refuses while unsent
  changes (other than history) or unuploaded files remain, except
  recordings and scans the plan has no room for.
- The API verifies Clerk tokens offline against the issuer's cached JWKS.
  Only session tokens pass.
- A failed JWKS fetch for an uncached key, or for cached keys past their
  maximum age, is a 503, never a 401, so a Clerk outage never signs anyone
  out.
- Only an email Clerk has verified claims a pending comp, replaces a
  stored email, or names an account to a command. A token's email goes
  through `verified_email` in `auth/deps.py`, never straight from the
  claims.
- A browser token must carry an allowed `azp`. Native tokens carry none.
  The API reads only the `Authorization` header, never a cookie.
- Offline, or when Clerk does not load within the load grace
  (`CLERK_LOAD_GRACE_MS` on the web, `AccountSession.loadGrace` on Apple),
  the client opens the last user's local database. The Apple app's Clerk
  restores its user from cache, so a loaded Clerk does not mean online.
- Account deletion has two idempotent paths: `DELETE /v1/me` and Clerk's
  webhook. Foreign keys cascade. `deleted_accounts` denylists the Clerk
  ID, so a still-valid token never makes the row again, and its client
  deletes its local data.
- The Apple app's sign-up buttons call Clerk's Apple and Google sign-up
  directly. Neither method can be turned off in Clerk's dashboard without
  a release that removes its button.
- Clerk never revokes Sign in with Apple. The API does, from a fresh
  authorization code that the client sends with `DELETE /v1/me`.
- Deletion queues repeated PostHog deletes, since PostHog deletes only
  the events it already has.
- A third-party cleanup failure never blocks a deletion.
- `users.country` holds a country, never an IP address. No route returns
  it.
- A daily pass claims its due time in `scheduled_runs` with one upsert, so
  one process runs it. A pass that sends warnings before it deletes does
  nothing when it cannot send.

## Links and playback

- Every outbound fetch the API makes passes the address policy:
  - Public addresses only.
  - http and https only.
  - Every redirect hop checked.
  - The connection made to the checked address.
- An import never downloads a media URL that a client sent. It reads the
  source page again and downloads only from that source's host.
- An import checks plan and room before it is queued and before it
  downloads. The download stops at the room left, so an account with no
  room cannot make the server fetch a file it will refuse.
- A failed link resolve gives an untitled link, never an error.
- The Apple app looks up a pasted link on the device, https only, never
  through the API, with or without an account. The web resolves through
  the API. Both follow `fixtures/link-detection` and
  `fixtures/link-metadata`.
- Every copy of URL cleanup stores an `http` link as `https`.
- In-app search only for a service whose API allows a multi-user app on
  the app's own credentials. Otherwise its search page only.
- The API builds every search-page URL and decides which services search
  in the app. A service that gains or loses an API changes one adapter
  and no client.
- All users share one credential per service. A 429 holds that service
  until its `Retry-After`. A refused credential holds it too.
- Every request to a search service spends that service's process-wide
  budget first, retries, second lookups, and token requests included. A
  search that the budget cannot cover reports the service unavailable
  and does not call it.
- The public search, for the Apple app with no account, takes no token.
  It is limited per install ID and across all installs together, since
  an IP address is never a limit key. It spends its own budget per
  service, a fraction of the accounts', so anonymous use cannot starve
  signed-in use. It answers only Apple platforms.
- The per-account search limit counts outbound requests, not searches,
  so one account cannot spend a service's shared budget alone. A
  request that the first charge does not cover, such as a region
  fallback, is charged before it is sent, and is not sent when the limit
  has no room.
- A result is linked only on a tap, through the paste path. Never an
  automatic match: traditional tunes sit inside sets.
- Full Apple Music tracks play only on Apple, through MusicKit's
  `ApplicationMusicPlayer`.
  - Never `SystemMusicPlayer`: it replaces the Music app's queue and plays
    after Crosstune closes.
  - Never MusicKit JS on the web: a second sign-in, and a new script
    origin in the CSP.
  - Nothing about MusicKit reaches the API.
- A list plays only sources that the app's own engine controls. Never an
  embed: it cannot report a track's end, and it stops when an iPhone
  locks.

## Files

### Uploads and storage

- Upload: an upload slot (quota reserved, PUT signed for its key and
  declared size), a PUT to R2, then a confirm. The server reads only
  confirmed copies, so a reused URL writes where nothing reads.
- A client's background uploader (the web service worker, the Apple
  background session) owns the PUT and the confirm of a file it was
  handed. A client's upload pass never takes a new slot for a file whose
  hand-off is live.
- A job that stores a recording file outside an upload slot (transcode,
  trim, re-encode, split) checks it against the quota under the user's
  lock, before its commit, and never commits a file past the quota. A
  rewrite that stores no more bytes than the recording counted is never
  refused.
- A new file version gets a new revisioned key. The old object is deleted
  only after the commit that stops pointing at it.
- A signed download URL carries the revision it covers. A client records
  that revision against the file and seeks by the file's own start
  offset, never the row's, so a file from before a later trim still plays.
- Recording originals are never served. Transcode, trim, and split read
  them.
- Each database owns one storage space and holds credentials for no other.
  The sweep and the purge delete whatever their database does not know.
  A `pr-<n>` API adds its own prefix.

### Media processing

- Every ffmpeg or ffprobe run goes through `run_media_tool` or
  `stream_media_tool`. Output that grows with the upload is streamed and
  never held whole: the API process serves every request from the same
  memory.
- A media tool's output holds the upload's tags, its location among them.
  A variable that holds it takes a name on the Sentry scrub list in
  `error_reports.py`.
- A recording longer than `MAX_RECORDING_MS` fails unless it is a split
  parent (Splits).
- Bound an encode by decoded length, never file size, within the ffmpeg
  time limit.
- Every position (trim, loops, playback range) is on the source timeline.
  An original covers `source_offset_ms` to `source_duration_ms` of it.
  Both are server-owned.

### Splits

- A split never removes audio that a live piece or a later trim still
  needs.
- A client creates `split_id` as a UUIDv7 stamped at the moment of the
  split. The server orders splits by that time and refuses any other
  version.
- A push never clears a stored `split_id` or `split_size`. A pushed split
  replaces the stored one only when made later, whatever the row's
  `updated_at`. Any other push is rewritten in place, never refused,
  since a device that has not pulled the split pushes the parent without
  it.
- A push never widens a split parent's trim past its stored start or its
  split's first piece. Such a push is rewritten in place, never refused.
- A recording longer than `MAX_RECORDING_MS` is accepted only as the
  parent of a split whose trim range is at most `MAX_RECORDING_MS`, up to
  `MAX_SPLIT_SOURCE_MS`. Its source is never decoded whole.
- Clients hold an upload the server would refuse until it is split.
- A parent recording holds its full original while a live piece split
  from it is `processing`, unless the parent is `failed`, or deleted while
  `pending_upload`. The purge sweep and the parent's trim job wait for
  that hold. A held deleted parent counts against the quota until the
  purge. A failed parent fails its waiting pieces and completes its split.

### Local deletes

- A local delete of anything with files runs inside
  `CrosstuneStore.writeDroppingFiles` on Apple, which removes files only
  after the write commits.
- Every local delete path keeps a parent recording's audio file while a
  live piece split from it is `processing` and the parent is not
  `failed`, since the piece plays from it:
  - Delete is disabled.
  - A tune delete that also deletes the tune's recordings leaves the
    parent unfiled, unless the same delete removes every such piece.
  - A pulled tombstone keeps the file until a later pass.
- A local delete keeps every file the server lacks (an upload still
  pending) until the server confirms that row's delete, since a refused
  delete brings the row back. Only already-uploaded files drop at once.
  Sign-out counts a kept file as unsent.

### Local audio on the web

- A finished capture keeps its chunks as its audio (`chunked`) until one
  joined blob fits beside them. The join copies every byte, so a full
  device would otherwise lose the save.
- Code that reads a file's audio uses `withLocalAudio` or
  `readLocalAudio`. Code that asks whether the device holds it uses
  `hasLocalAudio`. Never `file.blob` alone.
- A file from `withLocalAudio` is a view. Never written back: it stores
  the copy that the chunks avoid.
- Under low storage, audio the server can send again is removed first. A
  local write refused for space first removes that audio, then retries,
  before a recording stops.
- A file an export fetches streams to disk through the export staging
  reader (`openExportStaging`), never into memory. Code that wipes a
  user's local data also calls `clearExportStaging`: staged files hold
  that user's audio.

### Isolate and mono

- The server sets `is_mono` for every playback file, including recordings
  that predate the field. The Apple app sets it while it is unknown. A
  split piece takes the parent's value. The web client never measures.
- A push never clears a stored `is_mono`.

## Location

- A recording gets the device's location only when the user allows it.
- Apple's daily Maps quota is shared by every user. Every route, job, or
  operator command that spends it (a service call, a MapKit JS token, a
  signed snapshot) charges the daily budgets in `places/budget.py` first,
  per account and for the team. The budgets live in Postgres: the
  per-minute limiters are in memory and reset when the API sleeps.
- Location lookups: at most `place_lookups_per_minute` per account,
  within the daily budgets. Over the limit: held until allowed, never
  dropped or counted as attempts.
- The Maps key never reaches the browser.
- The web names a dropped pin through the API. The Apple app names
  places on the device, in English, by the rule in `fixtures/place-names`,
  so a point gets the same name on both.
- The Apple app names only recordings whose location it set: a capture,
  a late fix, or Use current location. Imported files' own locations stay
  with the API. It never holds back a sync to wait for a name.

## Delivery

- The Worker's code runs only for `/v1/*`, and proxies it without the
  site's cookie or any client-sent country or IP header. Every other path
  is a static asset, with `index.html` for an unknown path.
- A service worker precaches the shell, so an offline reload needs
  nothing more. API responses are never cached. The service worker and
  the manifest are `no-cache`, so a new build reaches an installed app on
  its next load.
- Railway's pre-deploy command runs the migrations. A failed migration
  cancels the deploy.

## Environments

| Environment  | API                         | Database                                    | Clerk instance | Web client                               | Recordings                                                                                        |
| ------------ | --------------------------- | ------------------------------------------- | -------------- | ---------------------------------------- | ------------------------------------------------------------------------------------------------- |
| Local        | uvicorn                     | Postgres in Docker, a database per worktree | Development    | Vite dev server, proxies `/v1`           | RustFS bucket `crosstune-local`, `crosstune-wt-<name>` in a worktree                              |
| Development  | Railway, generated hostname | Neon development                            | Development    | Worker Preview at `main-crosstune-web`   | R2 bucket `crosstune-recordings-dev`                                                              |
| Pull request | Railway `pr-<n>`, generated | Neon branch `pr-<n>`                        | Development    | Worker Preview at `<name>-crosstune-web` | R2 bucket `crosstune-recordings-preview`, prefix `pr-<n>/`, seeded from development on every push |
| Production   | Railway, `api.<domain>`     | Neon production                             | Production     | Worker on `my.<domain>`                  | R2 bucket `crosstune-recordings`                                                                  |

Development runs the head of `main`. Production runs the commit that the
last version tag promoted.

## Configuration

| Deployable     | Reads                                                      | From                                                                                             |
| -------------- | ---------------------------------------------------------- | ------------------------------------------------------------------------------------------------ |
| API            | `CROSSTUNE_*` environment variables, via pydantic-settings | Railway service variables. Locally `api/.env`. Names and defaults: `api/src/crosstune/config.py` |
| Web client     | `VITE_*` variables at build time                           | Workers Builds variables through `web/scripts/hosted-build.sh`. Locally `web/.env`               |
| Worker         | `vars` and the KV binding                                  | `web/wrangler.jsonc`, in the repository                                                          |
| Site           | `PUBLIC_POSTHOG_TOKEN` at build time                       | Workers Builds variables through `site/scripts/hosted-build.sh`. Locally `site/.env`             |
| GitHub Actions | `vars.*` and `secrets.*`                                   | Repository settings                                                                              |

- Every name the code reads is in `api/.env.example`, `web/.env.example`,
  or `site/.env.example`, with its explanation, names that only a host
  sets included.
- Prefixes:
  - `LOCAL_` (`CROSSTUNE_LOCAL_` in the API): a name that only local work
    and the end-to-end suite set.
  - `E2E_`: an end-to-end credential.
  - `STORAGE_`: a setting of any S3-compatible store.
  - `R2_`: a value that only R2 has.
- An environment qualifier comes last and is spelled out: `_PRODUCTION`,
  `_DEVELOPMENT`, `_PREVIEW`.
- A GitHub variable or secret that feeds one app variable takes that
  variable's name.

## When a system is unavailable

| Down                 | Effect                                                                                                                                         |
| -------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| Phone network        | The installed app loads from the service worker. Reads and writes work. Sync continues later.                                                  |
| Cloudflare           | An installed app loads, but sync fails, because `/v1` goes through the Worker. A first visit fails.                                            |
| Clerk                | A remembered user is admitted after the load grace. Sync waits. New sign-ins fail.                                                             |
| API                  | Reads and writes work. The outbox grows, and the engine retries with backoff.                                                                  |
| API asleep           | The first request starts it. Clients retry a 502 or 504 long enough for the API to wake (web: `web/src/api/client.ts`), then treat it as down. |
| R2                   | Audio already on the device works. Uploads wait and retry. A first download on another device fails.                                           |
| Neon                 | The API returns 500s. The client acts as if the API were down.                                                                                 |
| A streaming provider | New links save untitled. Embeds fail. Its search group offers only its own search page.                                                        |
| Apple Maps           | Location jobs wait and retry. Web location search says so. A web map says why it cannot show.                                                  |
| Sentry or GitHub     | Nothing visible. Errors are dropped, or deploys and checks wait.                                                                               |
