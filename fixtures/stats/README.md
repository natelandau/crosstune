# Stats fixtures

Each file is one case for the stats module on every client
(`web/src/features/stats/computeStats.ts` and its Swift port). `input` is a
`StatsInput`: `today` as a local `YYYY-MM-DD`, the device `time_zone`, the
musician's `instruments`, and the local rows of `tunes`, `user_tunes`,
`recordings`, `recording_links`, `lists`, `scans`, `scan_views`,
`play_events`, `practice_sessions`, `status_changes`, and saved `places`. Every list is
present in every case, as `[]` when empty, except `recording_loops`, as
"Player fields" says. Rows use the wire field names.
A row may carry a field stats never reads, and a null field may be
written as `null` or left out; a client reads both spellings the same.
`expected` is the whole `Stats` the module returns for that input, and a
client passes a case only when its output equals it exactly.
`on_this_day` and `rarities` are top-level keys beside `input` and
`expected`: every anniversary and rarity of today, which the period
stats' Highlights row draws from.

`Stats` holds the values that are the same in every period: counts and
breakdowns. The period stats have their own cases and rules in
`fixtures/stats-period/README.md`, and the play stats in
`fixtures/stats-play/README.md`.

## Player fields

The play stats read these fields as well. Each one can be absent, and an
absent field and `null` read the same: the default applies. Rows written
before the player recorded a field read as the default.

| Row | Field | Type | Default |
| --- | --- | --- | --- |
| `play_events` | `timed` | bool | true |
| | `service` | string or null | null |
| | `opened_externally` | bool | false |
| | `skipped` | bool | false |
| | `repeated` | bool | false |
| | `context` | string: `row`, `list`, `dock`, `recording_screen`, or `tune` | `"row"` |
| `practice_sessions` | `recording_id` | string or null | null |
| | `loop_ids` | string[] | [] |
| | `speed_percent` | int | 100 |
| | `pitch_cents` | int | 0 |
| | `isolate` | `"solo"`, `"mute"`, or null | null |
| top level | `recording_loops` | `{id, recording_id, label, start_ms, end_ms, deleted_at}`[] | [] |

A loop's `label` can be null.

## Rules

Rules the cases pin that every implementation must match:

- A tune is a live user-tune joined to a live tune. Counts, breakdowns,
  and rarities skip archived tunes. On this day is history and keeps them.
- `counts.scans` counts live scans whose tune is a current tune: neither
  deleted nor archived, with a live user-tune. `counts.scan_tunes` counts
  the distinct tunes holding them.
- `counts.recorded_ms` sums the trimmed length of every live recording,
  by the rule in `fixtures/stats-period/README.md`.
- A key row counts the tunes in that key. Its mode values count each tune
  under every mode it holds in any part, once per mode, skipping blank
  modes, so the modes can sum to more than the row. The
  key and mode rarity still reads only the first part's mode.
- Text sorts and ties by UTF-16 code units, as JavaScript's `<` compares
  strings, never by a locale collator. A Swift port compares `utf16`
  lexicographically and never uses String `<`, which treats canonically
  equal strings as equal.
- Breakdowns and rarities group values the way the catalog filter matches
  them, by the fold in `fixtures/text/README.md`, so case, accents, NFC
  against NFD, and outer whitespace never split a group, and tapping a
  value opens exactly the tunes it counted. A value whose fold key is
  empty, such as whitespace or combining marks alone, joins no group.
  A group shows its most common trimmed spelling, ties to the first in
  UTF-16 code unit order, and rows order by that spelling. Rarities count
  groups, so a value another tune holds in another case is not rare.
- The composer and learned-from breakdowns read a tune's `composer_names`
  and a user-tune's `learned_from_names`, never the `composer` and
  `learned_from` text. Each name counts on its own, so a tune with two
  names adds one to each group. An absent or `null` list reads as empty.
  The same fold groups the names.
- The key breakdown spells each mode one way in every key: the vocabulary's
  spelling when the mode folds to a known mode, otherwise the spelling
  most tunes use for it across the whole catalog.
- On this day names tunes by tune ID and recordings by recording ID. A
  February 29 anchor shows on February 28 only in a year with no February 29.
