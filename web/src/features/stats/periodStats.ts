import { compareText } from '../../text/spelling'
import { addMonths, localDate } from './calendar'
import { rarities, type Entry } from './breakdowns'
import {
  catalogEntries,
  equivalence,
  onThisDay,
  quartileLevels,
  trimmedLength,
} from './computeStats'
import { busiestTime, hourGrid, playingEvents } from './hours'
import { learnedDates, usesLearning } from './learned'
import { groupPlaces } from './places'
import { playerCounts } from './players'
import {
  periodRange,
  previousSpan,
  seriesSpans,
  yearMonthSpans,
  type DateRange,
  type SeriesSpan,
} from './period'
import type {
  Activity,
  ActivityDay,
  Equivalence,
  Highlight,
  MeasureValues,
  Period,
  PeriodStats,
  PreviousValues,
  SeriesPoint,
  StatsInput,
  StatsRecording,
  StatsOverview,
  TunePlayingTime,
} from './types'

// Under this many active days, the Activity and When you play cards are absent.
const MIN_ACTIVE_DAYS = 7
const MOST_PLAYED_COUNT = 5
const MAX_HIGHLIGHTS = 6
const MAX_HIGHLIGHT_RARITIES = 2
const MAX_HIGHLIGHT_ANNIVERSARIES = 2
const MIN_MOST_RECORDED = 2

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
    timePlaying: playingEvents(input).map((event) => ({
      date: localDate(event.started_at, zone),
      ms: event.ms,
    })),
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

type DayCounts = Omit<ActivityDay, 'level'>

/** What happened on each local date with any activity, by date; a play counts on its start date. */
function dayCounts(input: StatsInput): Map<string, DayCounts> {
  const zone = input.time_zone
  const byDate = new Map<string, DayCounts>()
  const at = (instant: string): DayCounts => {
    const date = localDate(instant, zone)
    let day = byDate.get(date)
    if (!day) {
      day = {
        date,
        playing_ms: 0,
        recordings: 0,
        tunes_added: 0,
        status_changes: 0,
        scan_views: 0,
        weight_ms: 0,
      }
      byDate.set(date, day)
    }
    return day
  }
  for (const event of playingEvents(input)) {
    const day = at(event.started_at)
    day.playing_ms += event.ms
    day.weight_ms += event.ms
  }
  for (const recording of input.recordings) {
    if (recording.deleted_at) continue
    const day = at(recording.recorded_at)
    day.recordings++
    day.weight_ms += trimmedLength(recording)
  }
  for (const { userTune } of catalogEntries(input)) at(userTune.created_at).tunes_added++
  // A change with no `from_status` stamps the status a tune was created with: not a change.
  for (const change of input.status_changes) {
    if (change.from_status) at(change.changed_at).status_changes++
  }
  for (const view of input.scan_views) at(view.started_at).scan_views++
  return byDate
}

function isActive(day: DayCounts): boolean {
  return (
    day.playing_ms > 0 ||
    day.recordings > 0 ||
    day.tunes_added > 0 ||
    day.status_changes > 0 ||
    day.scan_views > 0
  )
}

function activeDaysWithin(days: Map<string, DayCounts>, range: DateRange): DayCounts[] {
  return [...days.values()]
    .filter((day) => isWithin(day.date, range) && isActive(day))
    .sort((a, b) => compareText(a.date, b.date))
}

/** A year covers itself; All time covers the last 12 months, from the first of the month. */
function activityRange(period: Period, range: DateRange, today: string): DateRange {
  if (period.kind === 'year') return range
  return { start: `${addMonths(today.slice(0, 7), -11)}-01`, end: today }
}

function activity(days: Map<string, DayCounts>, range: DateRange): Activity {
  const active = activeDaysWithin(days, range)
  const levelOf = quartileLevels(active.map((day) => day.weight_ms))
  return {
    visible: active.length >= MIN_ACTIVE_DAYS,
    start: range.start,
    end: range.end,
    active_days: active.length,
    days: active.map((day) => ({ ...day, level: day.weight_ms > 0 ? levelOf(day.weight_ms) : 1 })),
  }
}

/**
 * The tunes with the most time playing in the range, top first, ties by title and then ID.
 * Only a tune whose tune and user-tune are both live counts; an archived tune counts.
 */
function mostPlayed(input: StatsInput, range: DateRange): TunePlayingTime[] {
  const titles = new Map(catalogEntries(input).map(({ tune }) => [tune.id, tune.title]))
  const msByTune = new Map<string, number>()
  for (const event of playingEvents(input)) {
    const tuneId = event.tune_id
    if (!tuneId || !titles.has(tuneId)) continue
    if (!isWithin(localDate(event.started_at, input.time_zone), range)) continue
    msByTune.set(tuneId, (msByTune.get(tuneId) ?? 0) + event.ms)
  }
  return [...msByTune]
    .filter(([, ms]) => ms > 0)
    .sort(
      ([a, aMs], [b, bMs]) =>
        bMs - aMs || compareText(titles.get(a)!, titles.get(b)!) || compareText(a, b),
    )
    .slice(0, MOST_PLAYED_COUNT)
    .map(([tune_id, ms]) => ({ tune_id, ms }))
}

/** The day with the most weight in the range, ties to the earlier day. */
function busiestDay(days: Map<string, DayCounts>, range: DateRange): Highlight | null {
  let busiest: DayCounts | null = null
  for (const day of activeDaysWithin(days, range)) {
    if (day.weight_ms > (busiest?.weight_ms ?? 0)) busiest = day
  }
  return (
    busiest && {
      kind: 'busiest_day',
      date: busiest.date,
      playing_ms: busiest.playing_ms,
      recordings: busiest.recordings,
      tunes_added: busiest.tunes_added,
    }
  )
}

/** The recording with the longest trimmed length, ties by recording ID. */
function longestRecording(recordings: readonly StatsRecording[]): Highlight | null {
  const longest = recordings
    .map((recording) => ({ id: recording.id, ms: trimmedLength(recording) }))
    .filter(({ ms }) => ms > 0)
    .sort((a, b) => b.ms - a.ms || compareText(a.id, b.id))[0]
  return longest
    ? { kind: 'longest_recording', recording_id: longest.id, length_ms: longest.ms }
    : null
}

/**
 * The tune with the most of the given recordings, at least two, ties by title and then ID. Only a tune
 * whose tune and user-tune are both live counts; an archived tune counts.
 */
function mostRecorded(
  entries: readonly Entry[],
  recordings: readonly StatsRecording[],
): Highlight | null {
  const titles = new Map(entries.map(({ tune }) => [tune.id, tune.title]))
  const countByTune = new Map<string, number>()
  for (const { tune_id: tuneId } of recordings) {
    if (tuneId && titles.has(tuneId)) countByTune.set(tuneId, (countByTune.get(tuneId) ?? 0) + 1)
  }
  const top = [...countByTune]
    .filter(([, count]) => count >= MIN_MOST_RECORDED)
    .sort(
      ([a, aCount], [b, bCount]) =>
        bCount - aCount || compareText(titles.get(a)!, titles.get(b)!) || compareText(a, b),
    )[0]
  return top ? { kind: 'most_recorded', tune_id: top[0], count: top[1] } : null
}

interface HighlightSources {
  days: Map<string, DayCounts>
  /** Every catalog entry, archived ones included. */
  entries: readonly Entry[]
  /** Today's non-archived catalog. */
  current: readonly Entry[]
  range: DateRange
  /** The period's live recordings. */
  recordings: readonly StatsRecording[]
  /** Every live recording, in any period. */
  liveRecordings: readonly StatsRecording[]
  totalMs: number
  equivalence: Equivalence | null
  /** The current year and All time show today's rarities and anniversaries. */
  includesToday: boolean
}

/** The Highlights row: each kind only when the period holds its value, in a fixed order. */
function highlights(input: StatsInput, sources: HighlightSources): Highlight[] {
  const list: Highlight[] = []
  const add = (highlight: Highlight | null) => {
    if (highlight) list.push(highlight)
  }
  add(busiestDay(sources.days, sources.range))
  add(longestRecording(sources.recordings))
  add(mostRecorded(sources.entries, sources.recordings))
  if (sources.totalMs > 0) {
    add({ kind: 'recorded', total_ms: sources.totalMs, equivalence: sources.equivalence })
  }
  if (sources.includesToday) {
    const rarest = rarities(sources.current, input.instruments).slice(0, MAX_HIGHLIGHT_RARITIES)
    const anniversaries = onThisDay(input, sources.entries, sources.liveRecordings).slice(
      0,
      MAX_HIGHLIGHT_ANNIVERSARIES,
    )
    for (const rarity of rarest) add({ kind: 'rarity', rarity })
    for (const line of anniversaries) add({ kind: 'on_this_day', line })
  }
  return list.slice(0, MAX_HIGHLIGHTS)
}

/**
 * The four measures of one period, their change against the year before, the series the
 * tiles and Over time chart draw, and the Highlights, Activity, When you play, Most played,
 * Played with, and Places cards.
 * Pure: the Swift module must return the same for every case in fixtures/stats-period.
 */
export function computePeriodStats(input: StatsInput, period: Period): PeriodStats {
  const items = datedItems(input)
  const overview = overviewFrom(input, items)
  const trackingStart = overview.tracking_start
  const range = periodRange(period, overview, input.today)
  const comparesWithYearBefore = period.kind === 'year' && period.year - 1 >= overview.years[0]!
  const days = dayCounts(input)
  const beforeTracking = trackingStart !== null && range.end < trackingStart
  const grid =
    beforeTracking || activeDaysWithin(days, range).length < MIN_ACTIVE_DAYS
      ? null
      : hourGrid(input, range.start, range.end)
  // A grid of zeros has nothing to show, so the card is absent.
  const hours = grid?.some((row) => row.some((ms) => ms > 0)) ? grid : null
  const liveRecordings = input.recordings.filter((recording) => !recording.deleted_at)
  const recordings = liveRecordings.filter((recording) =>
    isWithin(localDate(recording.recorded_at, input.time_zone), range),
  )
  const totalMs = recordings.reduce((sum, recording) => sum + trimmedLength(recording), 0)
  const entries = catalogEntries(input)
  const current = entries.filter((entry) => !entry.userTune.archived_at)
  const periodEquivalence = equivalence(totalMs, input.today, current, recordings)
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
    activity: activity(days, activityRange(period, range, input.today)),
    hours,
    busiest_time: busiestTime(hours),
    most_played: beforeTracking ? [] : mostPlayed(input, range),
    recorded: { count: recordings.length, total_ms: totalMs },
    equivalence: periodEquivalence,
    players: playerCounts(recordings),
    places: groupPlaces(recordings, input.places),
    highlights: highlights(input, {
      days,
      entries,
      current,
      range,
      recordings,
      liveRecordings,
      totalMs,
      equivalence: periodEquivalence,
      includesToday: period.kind === 'all_time' || period.year === Number(input.today.slice(0, 4)),
    }),
  }
}
