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
