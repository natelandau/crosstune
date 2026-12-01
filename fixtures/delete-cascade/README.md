# Delete cascade cases

Each case starts from a local database, deletes one row with the client's delete command for its table, and checks the local database and the queue that result.

- `input.local` and `expected.local` describe the local database in the format of `fixtures/sync-pull`, `recording_files` included. The outbox entries follow `fixtures/outbox`, including how `cascaded` compares.
- `input.delete` names the row to delete as `{table, id}`. The table is `tunes`, `lists`, or `recordings`, each deleted with the client's own delete command for that table. A tune delete may also carry `delete_recordings`, true when the musician chose to delete the tune's recordings too. Left out, it is false.
- `input.at` is the time the delete runs, the clock reading every tombstone it writes uses.

The cases pin these rules:

- The deleted row's queued delete names in `cascaded` every dependent the delete tombstoned locally, at any depth, such as a tune's list items through its user tunes.
- A dependent that also gets its own queued delete is named too.
- A tune delete drops the queued upsert of each user tune under the tune and queues no delete for it, since the tune's delete names it. A queued delete of a user tune is the musician's own and stays. A queued change of any other dependent becomes that dependent's own delete.
- A tune delete never deletes or names a recording. Each live recording filed under the tune stays live with `tune_id` null, its own `updated_at`, its loops, its audio file, and its queued change, and gets no new queued change. A recording already deleted stays as it was.
- A tune delete with `delete_recordings` queues each deletable recording's own delete, naming its loops, ahead of the tune's delete. A split parent that a processing piece holds is not deletable, so it stays live and unfiled.
- A dependent that was already deleted before the delete is not named.
- A tune delete's tombstone and queued delete are stamped just past the newest of the tune and every dependent it tombstones, even one stamped ahead of `input.at`. Each dependent keeps its own stamp. A recording the delete unfiles does not count.
- When the deleted row has no queued change, because it was already deleted and pushed, the delete queues a delete of that row at its stored `updated_at`, naming the dependents it tombstoned.
