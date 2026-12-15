# Stats play fixtures

Each file is one case for the play stats on every client
(`computePlayStats(prepared, period)` on the web and its Swift port). A
file holds:

- `description`: what the case checks, in a sentence.
- `input`: a `StatsInput`, in the format `fixtures/stats/README.md`
  describes, with the player fields listed there.
- `overview`: the `StatsOverview` that `computeStatsOverview(input)`
  returns.
- `periods`: a list of `{ "period", "expected" }` pairs. `expected` is the
  whole `PlayStats` that `computePlayStats(prepared, period)` returns.

A client passes a case only when every output equals its expected value
exactly. Work out each expected value by hand from the input, never
from an implementation's output.

## Output

A `PlayStats` has these keys. Each of `speed`, `loops`, `keys`,
`isolate`, `links`, and `skipped` is `null` when its tile does not show.
Rows hold at most 6 items, and `most_played_by_plays` holds at most 5.
Every count in a tile reads all its items, before the cap:
`reached_full`, `below_full`, `loop_count`, `total_ms`, `key_count`,
`shifted_only`, `sessions`, `solo`, `mute`, `plays`,
`opened_externally`, and `skipped`.

```json
{
  "most_played_by_plays": [{"tune_id": "t1", "plays": 48}],
  "speed": {"reached_full": 1, "below_full": 3,
            "rows": [{"tune_id": "t2", "first_percent": 60, "latest_percent": 100}]},
  "loops": {"total_ms": 7800000, "loop_count": 18,
            "rows": [{"loop_id": "l1", "tune_id": "t4", "label": "B part", "start_ms": 32000, "end_ms": 48000, "ms": 7800000}]},
  "keys": {"key_count": 7, "shifted_only": 2, "rows": [{"key": "D", "ms": 22200000, "shifted_ms": 0}]},
  "isolate": {"sessions": 41, "solo": 29, "mute": 12, "rows": [{"tune_id": "t1", "sessions": 12}]},
  "links": {"plays": 110, "opened_externally": 14, "rows": [{"service": "youtube", "plays": 62}]},
  "skipped": {"skipped": 38, "rows": [{"tune_id": "t5", "skipped": 9, "plays": 14}]}
}
```

## Rules

Rules the cases pin that every implementation must match:

- Text sorts and ties by UTF-16 code units, as `fixtures/stats/README.md`
  says. Swift compares `utf16`, never String `<`.
- A counted tune is a live tune with a live user-tune. An archived tune
  counts. A counted loop has a null `deleted_at`, and its recording is
  not in `recordings` with `deleted_at` set. A recording missing from
  `recordings` does not stop its loops from counting, since stats leave
  out some recordings, such as imported files.
- The tune of a play event or a session is its own `tune_id`, never the
  tune of its recording. Only a loop takes its tune from its recording.
- A deleted recording does not remove its sessions or play events. They
  count in Plays, Speed, Keys, and Isolate, as they count in Time.
- A play is a `play_events` row with `skipped` false, timed or not, or a
  practice session. Each item counts on the local date of its
  `started_at` in `time_zone`.
- An item dated after `today` counts nowhere. Drop it before reading
  runs, speeds, or any other play statistic.
- Items in time order sort by `started_at`, then by ID in UTF-16 code
  unit order, for play events and sessions together. This order decides
  runs of repeats and a tune's first and latest speed.
- A play's speed is the session's `speed_percent`. A timed, unskipped
  play event with a `recording_id` is at 100. A link play and a skipped
  play have no speed. Full speed is 100 or more.
- `most_played_by_plays`: plays in the period of each counted tune with
  plays above 0, by plays, then title, then tune ID.
- `speed`: a row for each counted tune with a session below 100 in the
  period. `first_percent` is the speed of its first play below 100.
  `latest_percent` is the speed of the tune's latest play in the period
  that has a speed, capped at 100. The rise is
  `latest_percent - first_percent` and can be less than 0. Rows order by
  rise, then title, then tune ID. `reached_full` counts the rows with
  `latest_percent` 100. `below_full` counts the rows. Null with no row.
- `loops`: the sessions in the period whose `loop_ids` hold a counted
  loop. A loop that is not counted adds nothing: no row, no
  `loop_count`, and no `total_ms`. Each counted loop in a session gets
  the session's whole `duration_ms`. `total_ms` sums each such session
  once. `loop_count` counts the distinct counted loops. Rows order by
  `ms`, then loop ID. A row's `tune_id` is the tune of the loop's
  recording when that recording is in `recordings` and its tune is
  counted, else null. `label` is the loop's label, null when it has
  none. Null with no row.
- `keys`: the timed, unskipped play events with a `recording_id`, and the
  sessions, of a counted tune whose `key` is not blank. The time of an
  item is its `listened_ms` or `duration_ms`.
- A session's shift in semitones is `pitch_cents / 100`, rounded to the
  nearest whole number, half away from zero: +150 is +2 and -50 is -1. A
  play event has no shift.
- A key's pitch class comes from the shared parser, `pitchClass` in
  `web/src/ui/keyColor.ts` and `keyPitchClass` in Swift. It trims
  the key, reads the note from the first character (A to G, any case),
  and allows only nothing, `#`, `♯`, `b`, or `♭` after it. Anything else,
  such as `Am` or `H`, has no pitch class.
- An item counts in the pitch class of its tune's key, moved by its
  shift, as `((pitch class + shift) % 12 + 12) % 12`. The result is
  always 0 to 11, so C moved by -1 is B. A key
  with no pitch class groups by its fold, never moves, and has no
  shifted time.
- A pitch class row's `key` is the most common trimmed spelling among
  the keys of all counted tunes in the catalog with that pitch class,
  played or not, ties to the first in
  UTF-16 code unit order. With no such tune, it is the fixed spelling `C
  C# D Eb E F F# G Ab A Bb B`. A row for a key with no pitch class shows
  the most common trimmed spelling in its fold group among the keys of
  all counted tunes in the catalog, as the Keys breakdown does, ties to
  the first in UTF-16 code unit order.
- `shifted_ms` sums the time of the items moved into the row by a
  shift that changes the pitch class. A shift that is a multiple of 12
  semitones, such as +1200 or -1200 cents, lands in the tune's own key
  and counts as unshifted time. Rows order by `ms`, then `key`. `key_count`
  counts the rows, before the cap of 6. `shifted_only`
  counts the rows whose `shifted_ms` is above 0 and equals `ms`. An item
  with 0 ms still makes a row, so a row can have `ms` 0. Null with no
  row.
- `isolate`: `sessions` counts the sessions in the period with `isolate`
  set, and `solo` and `mute` split them by value. Rows are counted tunes
  by those sessions, then title, then tune ID. Null when `sessions` is
  0.
- `links`: `plays` counts the unskipped play events with a `link_id`,
  whatever their tune: a deleted tune, or none, still counts.
  `opened_externally` counts the ones with `opened_externally` true. Rows
  group them by `service`, skip a null service, and order by plays, then
  service. Null when `plays` is 0.
- `skipped`: counts the play events with `skipped` true and `context`
  `"list"`. A row is a counted tune with 3 or more list plays, skipped or
  not, and at least one skip. Its `plays` counts all its list plays. Rows
  order by skips, then title, then tune ID. Null when `skipped` is 0.

The Highlights that read these values are in
`fixtures/stats-period/README.md`.
