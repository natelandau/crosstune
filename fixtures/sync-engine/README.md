# Sync engine cases

Each case starts from a local database, runs the client's sync engine against a scripted server, and checks the requests the engine sent and the local database that results.

`input.local` and `expected.local` describe the local database in the shape given in `fixtures/sync-pull/README.md`, `local_only` and `absent_fields` included.

- `input.batch_size`: optional. How many outbox entries one push sends. Left out, the engine's default applies.
- `input.responses`: what the server answers, in order, as `{route, status, body}`. The server returns the next response to each request. A request with no response left, a request whose route differs from the next response's `route`, and a response no request takes each fail the case.
- `input.actions`: what the case does to the engine, in order, without waiting for each other:
    - `sync`: starts a sync run.
    - `pull_events`: starts an events pull.
    - `stop`: stops the engine while the next request is in flight, before its response returns.
- `expected.requests`: every request the engine sent, in order, as `{route, body}`. `route` is the method and the path with its query, such as `POST /v1/sync/push` or `GET /v1/sync/pull?since=3`. `body` is the JSON body, or `null` for none. Requests compare by route and body only, never by headers or timing. Timestamps in a body compare by instant.

The case ends once every run it started has finished.

The cases pin these rules:

- A push sends the outbox in queue order, in batches of the batch size, until a batch comes back short.
- Each upsert carries `base_server_seq`: the local row's `server_seq` when the batch is built, 0 for a row the server never returned. A delete leaves it out, and leaves `data` out too.
- A sync run pushes, then pulls, then reads the account (`GET /v1/me`).
- A `stale` result stores the server's row, and the run goes on to pull.
- An `invalid` result drops its entry, keeps the local row, and the run goes on.
- A row the server refuses for Premium stays queued and kept local, and the same run never sends it again, even while the device judges the account Premium.
- On a free plan, a held recording or scan is one kept local, and the entries behind it still go. A held scan is sent.
- The room for held recordings is the free limit minus the counting recordings with a `server_seq` above 0, as `fixtures/playing-recordings` states. A recording sent earlier in the same run counts once the server answers.
- The held recordings that fit in the room are the oldest (`created_at`, then `id`). The push still sends the entries that go in queue order.
- A held recording left unsent holds back every upsert that names it.
- A held split piece, and a held recording with a `split_id`, wait for Premium and are never sent on a free plan.
- A held recording that had no room after the push, and that can be sent once the whole pull is stored, starts one more run after this one. One that the server refused though the device judged that it had room did not wait, so it starts no run, and neither does one first held during the pull.
- A stopped engine sends no further request, and a response that arrives after the stop is dropped, never written.
- The pull and the events pull each ask for the next page from the last page's `next_since` until a page has `has_more` false, and store every page.
