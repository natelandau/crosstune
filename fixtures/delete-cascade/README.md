# Delete cascade cases

Each case starts from a local database, deletes one row with the client's delete command for its table, and checks the local database and the queue that result.

- `input.local` and `expected.local` describe the local database in the format of `fixtures/sync-pull`. The outbox entries follow `fixtures/outbox`, including how `cascaded` compares.
- `input.delete` names the row to delete as `{table, id}`. The table is `tunes`, `lists`, or `recordings`, each deleted with the client's own delete command for that table.
- `input.at` is the time the delete runs, the clock reading every tombstone it writes uses.

The cases pin these rules:

- The deleted row's queued delete names in `cascaded` every dependent the delete tombstoned locally, at any depth, such as a tune's list items through its user tunes.
- A dependent that also gets its own queued delete is named too.
- A tune delete names every recording filed under the tune that it tombstones, and those recordings' loops.
- A dependent that was already deleted before the delete is not named.
- When the deleted row has no queued change, because it was already deleted and pushed, the delete queues a delete of that row at its stored `updated_at`, naming the dependents it tombstoned.
