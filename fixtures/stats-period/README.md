# Stats period fixtures

Each file is one case for the period stats on every client
(`web/src/features/stats/periodStats.ts` and its Swift port). A file holds:

- `description`: what the case checks, in a sentence.
- `input`: a `StatsInput`, in the format `fixtures/stats/README.md`
  describes.
- `overview`: the `StatsOverview` that `computeStatsOverview(input)`
  returns.
- `periods`: a list of `{ "period", "expected" }` pairs. `expected` is the
  whole `PeriodStats` that `computePeriodStats(input, period)` returns.

A client passes a case only when every output equals its expected value
exactly. Work out each expected value by hand from the input, never
from an implementation's output.

Notes for ports:

- Text sorts and ties by Unicode code points, never a locale collator.
  Swift compares `unicodeScalars` lexicographically and never uses
  String `<`, which treats canonically equal strings as equal.
- Instants can carry fractional seconds. Swift parses them with
  `.withFractionalSeconds`.

Rules the cases pin where the spec leaves a choice:

- Every date is the local date in `time_zone`. An instant near midnight
  counts on the local day it falls on, not its UTC day.
- The years are those of live catalog entries' `created_at` and learned
  dates, live recordings' `recorded_at`, counted play events, and
  practice sessions, oldest first, plus the year of `today`. A year with
  no data is not a year. `first_month` is the month of the oldest of
  those items, or null with none.
- Time playing counts play events with a `recording_id`, plus practice
  sessions. A play event with a `link_id`, or with no recording, adds no
  time and makes no year and no `first_month`.
- `tracking_start` is the local date of the oldest play event of any
  kind, link plays included, or practice session, or null with none.
  Every kind of event started to record on the same day.
- A year runs from January 1 to December 31, and the year of `today` ends
  today. All time runs from the first day of `first_month` to today. With
  no data, All time is today alone.
- Tunes added counts live catalog entries, archived ones included, by
  `created_at`. Recordings counts live recordings by `recorded_at`.
- A tune is learned on its `learned_on`, when set, whatever its status
  today. Otherwise on the local date of its first status change into
  `known` that has a `from_status`. A change with a null `from_status`
  records the status a tune was created with, so it never counts. A
  deleted user-tune is never learned. Tunes learned counts live catalog
  entries by that date. `changed_at` values are parsed as instants that
  can carry fractional seconds, and the earliest change wins.
- `uses_learning` is true when any live user-tune has a learned date.
- Time playing for a span or a series point is null when the span ends
  before `tracking_start`. With no `tracking_start`, it is 0. A span that
  holds `tracking_start` counts from that day.
- `previous` is null in All time. In a year, it holds the measures of the
  same span of the year before: the whole year, or for the year of
  `today`, January 1 to the same month and day. February 29 maps to
  February 28.
- The first year of the catalog measures is the oldest year of a tune
  added, a learned date, or a recording. A year with only time playing
  does not count.
- A `previous` catalog value (tunes added, tunes learned, recordings) is
  null when the year before comes before the first year of the catalog
  measures, or when there is none. Its time playing is null when
  `tracking_start` is null or comes after the previous span ends. A
  previous span that holds `tracking_start` counts from that day.
- A year's `series` has one point per month, labeled `YYYY-MM`, from
  January through the period's last month. All time has one point per
  month when it covers 36 months or fewer, else one point per year,
  labeled `YYYY`. Each point covers only the part of its month or year
  inside the period.
- `previous_series` holds the 12 whole months of the year before. It is
  empty in All time and when the year before is older than every year in
  `years`.
- Time playing never counts a play event with a `link_id` or with no
  recording: not in `playing_ms`, a day's weight, `hours`, or
  `most_played`, and it makes no day active.
- `activity` covers the period range in a year. In All time it covers the
  first day of the month 11 months before `today`'s month through
  `today`.
- An activity day counts, on the local date each item starts: time
  playing (`playing_ms`), live recordings by `recorded_at`, tunes added
  as the Tunes added measure counts them, status changes with a
  `from_status`, and scan views. `weight_ms` is `playing_ms` plus the
  trimmed length of that day's recordings.
- A day is active when any of `playing_ms`, `recordings`, `tunes_added`,
  `status_changes`, or `scan_views` is above 0. `days` lists only the
  active days in the activity range, oldest first. `active_days` counts
  them, and `visible` is true at 7 or more.
- A day's `level` is 1 to 4 by the quartiles of `weight_ms` over the
  range's days with weight above 0: `q(p)` is `v[ceil(p * n) - 1]` of the
  ascending weights, and a day is the first step whose quartile it does
  not exceed. An active day with no weight is level 1.
- `hours` is 7 rows, Monday first, of 24 local hours, in ms, over the
  items that start in the period range: time playing and the trimmed
  length of live recordings at the hour of `recorded_at`. A play or
  session fills its hour up to the next local `:00`, then goes on from
  that instant, so the hour a clock change skips gets nothing and the
  hour it repeats gets both parts. Its whole length still counts on its
  start date for every other value.
- `hours` is null when the period range holds fewer than 7 active days,
  when the period ends before `tracking_start`, or when every cell is 0.
  With no `tracking_start`, it can hold only recorded lengths.
- `busiest_time` is the row with the largest sum, ties to the earlier
  row, and the part of the day with the largest sum in that row: morning
  5 to 11, afternoon 12 to 16, evening 17 to 21, night 22 to 4. Ties go
  to the earlier part in that order. It is null when `hours` is null.
- `most_played` sums time playing with a `tune_id` that started in the
  period range, by tune, for tunes with a live tune and a live
  user-tune, archived ones included. It holds the top 5 with time above
  0, by time, then title in code point order, then tune ID. It is empty
  when the period ends before `tracking_start`.
