# Playing recordings cases

Each case lists an account's recordings and a limit, and checks which recordings play, how many count, and how much room is left.

- `input.limit` is the number of recordings that play, or `null` for a Premium or unknown plan.
- `input.recordings` are the recordings in any order, with these wire fields from `api/openapi.json`: `id`, `created_at`, `server_seq`, `deleted_at`, `state`, `playback_bytes`, and `split_from_id`. Ids are UUIDs.
- `expected.playing` is the ids of the recordings that play, in one list in the order below.
- `expected.counted` is how many recordings count.
- `expected.room` is how many more recordings fit, or `null` when `input.limit` is `null`.
- `expected.unread_plays` is whether a recording that `input.recordings` does not hold plays, such as one saved on this device since it read them. Only the clients judge one.

The cases pin these rules:

- A recording counts when `deleted_at` is `null`, it is not both `failed` and without `playback_bytes`, and it is not a split piece that the server has not accepted (`split_from_id` set and `server_seq` 0).
- Accepted recordings (`server_seq` above 0) come first, by `created_at`, then `id`. The others follow, in the same order.
- With a limit, the first recordings that count play, up to the limit. `room` is the limit minus `counted`, never below 0.
- A failed recording with no `playback_bytes` that is not deleted and is not a split piece the server has not accepted also plays, with a limit too. It takes no place, so `counted` and `room` do not change. It has nothing to lock, and it shows its failure instead.
- A recording not accepted yet plays only when the limit leaves room after the accepted ones, even if it is older than they are.
- A recording missing from the rows read plays while `room` is above 0 or `null`, and does not play when `room` is 0.
- With a `null` limit, every recording whose `deleted_at` is `null` plays, in the same order, including one that does not count. `counted` still counts only the recordings that count, and `room` is `null`.
