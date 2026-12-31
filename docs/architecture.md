# Crosstune architecture

- How one feature works: its code.
- Sync and supported client versions: `sync.md`.
- Deploys and releases: `releases.md`.

## Stack

| Part              | Choice                                                                                               | Never                                                                                                          |
| ----------------- | ---------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------- |
| iPhone, iPad, Mac | One native SwiftUI app                                                                               | Capacitor, which closes the iOS gaps only through native plugins                                               |
| Android           | A native Kotlin app: Jetpack Compose, Material 3, its own local store and sync engine. Not built yet | The web client in a shell (Capacitor, a WebView, a Trusted Web Activity): it cannot record with the screen off |
| Browsers          | The web client, an installable PWA                                                                   |                                                                                                                |
| API               | Python, FastAPI. Server audio work (transcode, trim, split, peaks, mono detection) in Python         | Speed, pitch, or isolate on the server: all play on the device                                                 |
| Web client        | React, Vite, React Router in data mode, React Aria Components, Motion, Tailwind `@theme` tokens      | A component library (Ionic, daisyUI), or two component systems in one interface                                |
| Apple local store | SQLite through GRDB                                                                                  | SwiftData or SQLiteData: the sync rules need exact control of transactions and migrations                      |
| Web local store   | IndexedDB through Dexie                                                                              |                                                                                                                |
| Sign-in           | Clerk. Its dashboard sets the sign-in methods                                                        | Magic links, self-hosted auth                                                                                  |
| Database          | Postgres on Neon, no extensions                                                                      | A vendor extension: the host changes with a connection string                                                  |
| Audio and images  | Cloudflare R2, Standard storage. RustFS in Docker locally                                            | A hosted bucket for local work                                                                                 |
| Hosts             | API on Railway. Web client and site on Cloudflare Workers                                            |                                                                                                                |

- A change to what the Apple app collects, or a new SDK in it, updates
  the `PrivacyInfo.xcprivacy` of every target it touches
  (`apple/Crosstune/`, `apple/Share/`) in the same change, so it and the
  App Store privacy label agree.
- The API and its database sleep when idle, in every environment.
  Background work wakes them only when there is work to do, then lets them
  sleep again.
- A null `owner_user_id` and `merged_into_id` on tunes are reserved for a
  shared catalog (`product.md`, Constraints for every release). Keep
  them.
- The apex domain is a static site that never calls the API or Clerk. The
  app is at `my.<domain>`. Never one URL that shows the site or the app
  depending on sign-in: the service worker serves the app at `/`
  offline.

## Boundaries

### Data flow

- Screens read the catalog only from the local copy, through live
  queries, never from the API.
- Microphone audio leaves the device only as a recording the person made.
- A user action runs a command. A command writes the row and an outbox
  entry in one transaction.
- Only the sync engine sends or pulls rows. Files move over presigned R2
  URLs in a transfer pass of their own, so a large upload never blocks a
  sync.
- A local row keeps every server field the client does not know, and a
  push sends it back unchanged, so an older client never erases a newer
  field.

### Contract

- The API knows nothing about its clients. The contract is its OpenAPI
  schema, `api/openapi.json`.
- A value the API and a client must agree on (a validated list, a length,
  a fixed value a client compares against) is written once, in
  `api/src/crosstune/vocabulary.py`, and reaches clients through the
  contract: run `just contract` after any API change. Never a hand copy
  in a client, never a database table.

### API requests

- Ownership comes from the verified session token, never from a user ID
  in a URL or a body, and every query is scoped to the caller. A route
  that accepts anything else, such as a webhook's signature or an upload
  slot's token, does only the one job that credential is for.
- No CORS. Browsers reach the API on the same origin: through the Vite
  proxy locally, through the Worker when hosted.
- A Sentry report names an account only by its `users` row ID, never the
  Clerk ID, an email, or a name. A span names no account.
- Background work for one account, such as a job or one account's turn in
  a sweep, runs inside `account_scope`, its error logging included.
  Otherwise its Sentry reports name no account.
- Never `URLSession.shared` on Apple: its cache stays on disk after
  sign-out. An API request uses a session with no URL cache, such as
  `URLSession.crosstune`. A request to any other service uses
  `URLSessionConfiguration.withoutStorage`, which also keeps no cookies
  or credentials.

### Client modules

- An app extension links only modules with no dependency on the store,
  sync, network, audio, analytics, or screens. It never opens the
  database or calls the API. It trades data and requests with the app
  through files in the App Group, and the app does the work.
- Apple styles, other tokens, and controls with no feature knowledge live
  in `CrosstuneDesign`.
- Web navigation is browser history, through React Router, never
  `window.location`. Never per-tab stacks apart from history: the
  browser's back and the app's back would disagree.

### Logic written twice

- A rule written in more than one place (web, Apple, API) has shared
  cases under `fixtures/` and an entry in `fixtures/manifest.json`, which
  lists every copy. Change the cases and every copy together. A new rule
  adds both in the same change.
- An intended difference between copies is a `platform_overrides` entry
  with a reason. Never an adapter that transforms one platform's input or
  result.

## Sources of truth

| Question             | Answer                                                                                                                                 |
| -------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| Which write wins     | The client's `updated_at`, capped at server time plus a tolerance on push. Last write wins, per row.                                   |
| Is a row deleted     | `deleted_at`. Deletes are soft and tombstones are kept forever, so a deletion reaches every device. A delete clears the row's content. |
| History              | Insert-only rows, out of the main pull, on a cursor of their own.                                                                      |
| Which local database | One per user, so two accounts on one device never share data.                                                                          |
| Partial date         | UTC midnight at the start of its period, always shown in UTC, so a year never moves a day west of UTC.                                 |

## Entitlements

- Grants are the source of truth and never leave the server.
- RevenueCat is the source for paid grants. Every path reads the account
  from RevenueCat again and never trusts a webhook payload.
- A step that moves money commits before the next step runs, under the
  account's `billing_lock`, so a retry never pays or refunds twice.
- The entitlements row is the server's resolved copy of the grants,
  read-only to clients. Time alone never changes it: a client judges
  expiry against its own clock, so it is right offline.
- A one-time notice is a timestamp that the server sets once, never a
  settings field, so an older device cannot reset it.
- A screen asks the shared rule (`fixtures/playing-recordings`) whether a
  recording plays, never whether the account is Premium.
- The plan never blocks a download, an export, a delete, or a scan. The
  server refuses only additions: an edit past the plan keeps the stored
  value and applies the rest. A client keeps an addition refused for the
  plan, with its file, and sends it again later.

## Accounts and sign-in

- Without an account, the API gets only what the person chose to search
  or import, and stores none of that content. Never their catalog,
  recordings, or location.
- Only an email Clerk has verified claims a pending comp, replaces a
  stored email, or names an account to a command. A token's email goes
  through `verified_email` in `auth/deps.py`, never straight from the
  claims.
- Account deletion reaches every table through a cascading foreign key,
  and is safe to run twice. A new table of account data cascades from
  `users`.
- The Apple app's sign-up buttons call Clerk's Apple and Google sign-up
  directly. Neither method can be turned off in Clerk's dashboard without
  a release that removes its button.
- A third-party cleanup failure never blocks a deletion.
- Only the request log holds an IP address. Never the database, Sentry,
  or PostHog.

## Links and playback

- The API fetches an address from a person or a page only through the
  client that `public_only_client` builds (`app.state.http_client`), so
  it never reaches a private address.
- In-app search only for a service whose API allows a multi-user app on
  the app's own credentials. Otherwise its search page only.
- The API builds every search-page URL and decides which services search
  in the app. A service that gains or loses an API changes one adapter
  and no client.
- All users share one credential per music service. Every search or
  playlist request, retries included, spends a process-wide budget before
  it is sent. Signed-in search, search without an account, and imports
  each have their own budget, so none can use up another's.
- MusicKit JS on the web costs a second sign-in and a new script origin
  in the CSP. Adding it is an owner decision.
- An embed cannot report a track's end, and it stops when an iPhone
  locks. A queue cannot move past one on its own.
- One playback queue per client. Every view that shows or controls
  playback reads it. Never a second queue.

## Files

### Uploads and storage

- A job that stores a file outside an upload slot checks the quota under
  the user's lock before it commits (`files/quota.py`).
- A new file version gets a new revisioned key. The old object is deleted
  only after the commit that stops pointing at it.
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
- Bound an encode by decoded length, never file size, within the ffmpeg
  time limit.
- Every position (trim, loops, playback range) is on the source timeline.
  An original covers `source_offset_ms` to `source_duration_ms` of it.
  Both are server-owned.

### Splits

- A split never removes audio that a live piece or a later trim still
  needs.

### Local deletes

- A local delete removes a file only after the delete commits, and only
  when nothing still needs it: the server holds the file or confirmed the
  delete, and no live piece plays from it. On Apple, every such delete
  runs inside `writeDroppingFiles`.

### Local audio on the web

- A stored file's `blob` can be null while the device holds the audio.
  Read it with `withLocalAudio` or `readLocalAudio`, test for it with
  `hasLocalAudio`, and never write the joined file back.
- To free space, a client removes only audio the server can send again,
  and does so before a recording stops for lack of space.
- An export fetches files through `withExportStaging`, which streams them
  to disk where the browser can.

## Location

- A recording gets the device's location only when the user allows it.
- Apple's daily Maps quota is shared by every user. Every route, job, or
  operator command that spends it (a service call, a MapKit JS token, a
  signed snapshot) charges the daily budgets in `places/budget.py` first,
  per account and for the team. The budgets live in Postgres: the
  per-minute limiters are in memory and reset when the API sleeps.

## Environments

| Environment  | API           | Database                             | Clerk instance | Web client                   | Recordings                         |
| ------------ | ------------- | ------------------------------------ | -------------- | ---------------------------- | ---------------------------------- |
| Local        | This computer | Postgres in Docker, one per worktree | Development    | Vite dev server              | RustFS, one bucket per worktree    |
| Development  | Railway       | Neon development                     | Development    | Worker Preview of `main`     | R2, a bucket of its own            |
| Pull request | Railway       | Neon branch                          | Development    | Worker Preview of the branch | R2, a prefix in the preview bucket |
| Production   | Railway       | Neon production                      | Production     | Worker                       | R2, a bucket of its own            |

## Configuration

- Every variable a module reads is in its `.env.example` with an
  explanation, including one that only a host sets.
- Name a new variable like its neighbors in `.env.example`, with an
  environment qualifier last and spelled out: `_PRODUCTION`,
  `_DEVELOPMENT`, `_PREVIEW`.

## When a system is unavailable

Once a device holds its catalog, no outage stops a person from reading or
changing the local copy, and none loses an unsent change or file. Work
that needs the missing system waits and retries, or says that it is
unavailable.
