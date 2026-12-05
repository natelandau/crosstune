import { compareText } from '../../text/spelling'
import { localDate } from './calendar'
import { catalogEntries } from './computeStats'
import { learnedDates, usesLearning } from './learned'
import {
  periodRange,
  previousSpan,
  seriesSpans,
  yearMonthSpans,
  type DateRange,
  type SeriesSpan,
} from './period'
import type {
  MeasureValues,
  Period,
  PeriodStats,
  PreviousValues,
  SeriesPoint,
  StatsInput,
  StatsOverview,
} from './types'

interface TimedEntry {
  date: string
  ms: number
}

/** The local date of every item a measure counts, read once per computation. */
interface DatedItems {
  tunesAdded: string[]
  tunesLearned: string[]
  recordings: string[]
  timePlaying: TimedEntry[]
  /** Every play event and practice session, link plays included: when tracking started. */
  trackedEvents: string[]
}

function datedItems(input: StatsInput): DatedItems {
  const zone = input.time_zone
  const entries = catalogEntries(input)
  const learned = learnedDates(input)
  return {
    tunesAdded: entries.map(({ userTune }) => localDate(userTune.created_at, zone)),
    tunesLearned: entries.flatMap(({ userTune }) => learned.get(userTune.id) ?? []),
    recordings: input.recordings
      .filter((recording) => !recording.deleted_at)
      .map((recording) => localDate(recording.recorded_at, zone)),
    // A play of a link, or one with no recording, is not time playing recordings.
    timePlaying: [
      ...input.play_events
        .filter((play) => play.recording_id)
        .map((play) => ({ date: localDate(play.started_at, zone), ms: play.listened_ms })),
      ...input.practice_sessions.map((session) => ({
        date: localDate(session.started_at, zone),
        ms: session.duration_ms,
      })),
    ],
    trackedEvents: [...input.play_events, ...input.practice_sessions].map((event) =>
      localDate(event.started_at, zone),
    ),
  }
}

function isWithin(date: string, range: DateRange): boolean {
  return date >= range.start && date <= range.end
}

function countWithin(dates: readonly string[], range: DateRange): number {
  return dates.filter((date) => isWithin(date, range)).length
}

function measureValues(
  items: DatedItems,
  range: DateRange,
  trackingStart: string | null,
): MeasureValues {
  const playingMs = items.timePlaying
    .filter((entry) => isWithin(entry.date, range))
    .reduce((sum, entry) => sum + entry.ms, 0)
  return {
    tunes_added: countWithin(items.tunesAdded, range),
    tunes_learned: countWithin(items.tunesLearned, range),
    recordings: countWithin(items.recordings, range),
    // Play events exist only from the day tracking started, so a span before it has no value.
    time_playing_ms: trackingStart !== null && range.end < trackingStart ? null : playingMs,
  }
}

function earliestDate(dates: readonly string[]): string | null {
  return dates.toSorted(compareText)[0] ?? null
}

function catalogDates(items: DatedItems): string[] {
  return [...items.tunesAdded, ...items.tunesLearned, ...items.recordings]
}

/** The first year of the catalog measures; a year with only time playing does not count. */
function firstCatalogYear(items: DatedItems): number | null {
  const first = earliestDate(catalogDates(items))
  return first === null ? null : Number(first.slice(0, 4))
}

function overviewFrom(input: StatsInput, items: DatedItems): StatsOverview {
  const dates = [...catalogDates(items), ...items.timePlaying.map((entry) => entry.date)]
  const years = new Set(dates.map((date) => Number(date.slice(0, 4))))
  years.add(Number(input.today.slice(0, 4)))
  return {
    years: [...years].sort((a, b) => a - b),
    first_month: earliestDate(dates)?.slice(0, 7) ?? null,
    tracking_start: earliestDate(items.trackedEvents),
    uses_learning: usesLearning(input),
  }
}

/** The years and boundaries every period of the stats page shares. */
export function computeStatsOverview(input: StatsInput): StatsOverview {
  return overviewFrom(input, datedItems(input))
}

function previousValues(
  items: DatedItems,
  year: number,
  trackingStart: string | null,
  today: string,
): PreviousValues {
  const values = measureValues(items, previousSpan(year, today), trackingStart)
  const catalogYear = firstCatalogYear(items)
  const catalogKnown = catalogYear !== null && year - 1 >= catalogYear
  // With no events at all, the span's 0 is no comparison; before tracking it is already null.
  const playingKnown = trackingStart !== null
  return {
    tunes_added: catalogKnown ? values.tunes_added : null,
    tunes_learned: catalogKnown ? values.tunes_learned : null,
    recordings: catalogKnown ? values.recordings : null,
    time_playing_ms: playingKnown ? values.time_playing_ms : null,
  }
}

function seriesPoints(
  items: DatedItems,
  spans: readonly SeriesSpan[],
  trackingStart: string | null,
): SeriesPoint[] {
  return spans.map((span) => ({
    label: span.label,
    values: measureValues(items, span, trackingStart),
  }))
}

/**
 * The four measures of one period, their change against the year before, and the series the
 * tiles and Over time chart draw. Pure: the Swift module must return the same for every case
 * in fixtures/stats-period.
 */
export function computePeriodStats(input: StatsInput, period: Period): PeriodStats {
  const items = datedItems(input)
  const overview = overviewFrom(input, items)
  const trackingStart = overview.tracking_start
  const range = periodRange(period, overview, input.today)
  const comparesWithYearBefore = period.kind === 'year' && period.year - 1 >= overview.years[0]!
  return {
    period,
    start: range.start,
    end: range.end,
    totals: measureValues(items, range, trackingStart),
    previous:
      period.kind === 'year'
        ? previousValues(items, period.year, trackingStart, input.today)
        : null,
    series: seriesPoints(items, seriesSpans(period, range), trackingStart),
    previous_series: comparesWithYearBefore
      ? seriesPoints(items, yearMonthSpans(period.year - 1), trackingStart)
      : [],
  }
}
