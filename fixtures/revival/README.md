# Revival cases

Each case covers a tune that another device deleted while this device holds a newer edit of the tune or of its user tune. The edit brings the tune back, and this device restores the rows the delete removed from its own copies.

`input.local` and `expected.local` describe the local database in the shape given in `fixtures/sync-pull/README.md`, `revival_holds` included. In `expected.local.outbox`, the `data` of an upsert compares only on the keys the expected entry lists. Every other entry field compares in full.

A case is one of two kinds, by name:

- `pull-*`: `input.pages` holds the main pull's pages, in the shape of `input.page` in `fixtures/sync-pull`. The client applies them in order, each in its own transaction.
- Every other case applies the push results for one batch, in the shape of `fixtures/sync-push-results`: `input.sent` and `input.results`. `input.at` is the clock reading for every local delete the results cause. A tune result may carry `revived`, and a user tune result `revivable_tune_id`, as in `api/openapi.json`.

The cases pin these rules:

- A tune is held when a pulled tombstone of the tune is older than a queued upsert of the tune or of one of its user tunes. A held tune stays held until its push result arrives, across pages and restarts.
- While a tune is held, a pull skips the tombstones of the tune, its user tunes, their list entries, and its links. A pulled recording that would unfile from the held tune keeps its `tune_id`, and the rest of the row is stored. A scan's tombstone applies.
- A tune result `applied` with `revived`, or `applied` while the tune is held, queues an upsert of each live user tune, list entry, link, and recording under the tune, and clears the hold. Each upsert is stamped `nextUpdatedAt(row.updated_at, T)`: T, or 1 ms past the row's stored `updated_at` when that is not earlier than T. T is the `updated_at` of the tune result's row, or, when the result carries no row, of the tune change that was sent, never a newer edit of the tune queued while the push was in flight, and never `input.at`. A newer tune delete from a third device then still wins in either push order, and edits made after the revival are not overwritten. This holds even when the tune's queued entry changed while the push was in flight. The upserts queue in the order the published cascade edges list their child tables, a row's own children right after it, rows of one table by id.
- A tune result `stale` or `invalid` while the tune is held, with no upsert of the tune or its user tunes still queued, deletes the kept user tunes, list entries, and links locally at `input.at` with no queued change, unfiles the kept recordings with their `updated_at` unchanged, and clears the hold.
- A user tune result `stale` with `revivable_tune_id` keeps the user tune's queued entry and local row, queues an upsert of the local tune stamped with that user tune edit's `updated_at` (never `input.at`), and holds the tune. A newer tune delete from another device then still wins over the bring-back, as in the other push order.
- A recording result whose row comes back unfiled while the local recording is filed under a tune that is held after the batch's results apply, including one a user tune result in the same batch names as `revivable_tune_id`, is stored with the local `tune_id`, as a pull keeps it. The set of tunes is decided after reading every result of the batch, since their order is not fixed.
- A tune result whose row is a tombstone keeps the hold and every kept row while an upsert of the tune or one of its user tunes newer than the tombstone is still queued.
- A queued upsert marked `resent` never holds a tune and never counts as an upsert that brings a tune back, so a pulled tune tombstone newer than every other queued upsert applies.
- A tune result `stale` or `invalid` while the tune is held, with no upsert of the tune or its user tunes still queued, leaves every row with its own queued change, not marked `resent`, as it is, with that change still queued. It deletes the other kept rows as stated above and clears `revival_kept_rows` for the tune.
- A hold released with no upsert of the tune or its user tunes left queued drops each kept row whose local `updated_at` still equals its kept `updated_at` to the server's row it was kept from, and keeps a row a later pull or local write replaced. It clears `revival_kept_rows` for the tune.
- A local delete of a held tune clears the hold.
