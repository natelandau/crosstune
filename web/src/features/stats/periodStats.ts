import { compareText } from '../../text/spelling'
import { rarities, type Entry } from './breakdowns'
import { addMonths, localDate, monthEnd, monthsBetween, yearLabel, yearOf } from './calendar'
import {
  catalogEntries,
  equivalence,
  MOST_PLAYED_COUNT,
  onThisDay,
  quartileLevels,
  rankByTune,
} from './computeStats'
import {
  busiestTime,
  hourGrid,
  localPlayingEvents,
  localRecordings,
  type LocalPlayingEvent,
  type LocalRecording,
} from './hours'
import { learnedDates } from './learned'
import { groupPlaces } from './places'
import { playerCounts } from './players'
import { computePlayStats, playHighlights, readPlayRows, type PlayRows } from './playStats'
import {
  periodRange,
  previousSpan,
  rangeContains,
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
  PlayStats,
  PreviousValues,
  SeriesPoint,
  StatsInput,
  StatsOverview,
  TunePlayingTime,
} from './types'

// Under this many active days, the Activity and When you play cards are absent.
const MIN_ACTIVE_DAYS = 7
const MAX_HIGHLIGHTS = 6
const MAX_HIGHLIGHT_RARITIES = 2
const MAX_HIGHLIGHT_ANNIVERSARIES = 2
const MIN_MOST_RECORDED = 2

interface TimedEntry {
  date: string
  ms: number
}

/** The local date of every item a measure counts. */
interface DatedItems {
  tunesAdded: string[]
  tunesLearned: string[]
  recordings: string[]
  timePlaying: TimedEntry[]
}

/** The four measures summed over a month or a year, time playing counted in full. */
interface MeasureSums {
  tunes_added: number
  tunes_learned: number
  recordings: number
  playing_ms: number
}

/** A month's items, for a span that cuts the month, and their sums, for one that holds it. */
interface MonthBucket {
  items: DatedItems
  sums: MeasureSums
}

/**
 * The rows read once in the musician's zone and counted by day, month, and year, so each period
 * only sums or filters by its range. Build it once per read of the rows with `prepareStatsInput`.
 */
export interface PreparedStatsInput {
  input: StatsInput
  overview: StatsOverview
  /** Every catalog entry, archived ones included. */
  entries: Entry[]
  /** Today's non-archived catalog. */
  current: Entry[]
  /** Each catalog entry's tune title, by tune ID. */
  titles: Map<string, string>
  events: LocalPlayingEvent[]
  /** The play events and sessions with their player fields, for the play stats. */
  plays: PlayRows
  /** Every live recording. */
  recordings: LocalRecording[]
  /** What happened on each local date with any activity, by date. */
  days: Map<string, ActivityDay>
  /** By `YYYY-MM`. */
  months: Map<string, MonthBucket>
  years: Map<number, MeasureSums>
  /** The first year of the catalog measures; a year with only time playing does not count. */
  firstCatalogYear: number | null
}

/** A day with nothing on it, to fill a calendar between the active days. */
export function emptyActivityDay(date: string): ActivityDay {
  return {
    date,
    playing_ms: 0,
    recordings: 0,
    tunes_added: 0,
    status_changes: 0,
    scan_views: 0,
    weight_ms: 0,
    level: 0,
  }
}

function emptySums(): MeasureSums {
  return { tunes_added: 0, tunes_learned: 0, recordings: 0, playing_ms: 0 }
}

function addSums(total: MeasureSums, part: MeasureSums): void {
  total.tunes_added += part.tunes_added
  total.tunes_learned += part.tunes_learned
  total.recordings += part.recordings
  total.playing_ms += part.playing_ms
}

/** The items of each month and the sums of each month and year, from one pass over the items. */
function bucketItems(items: DatedItems): {
  months: Map<string, MonthBucket>
  years: Map<number, MeasureSums>
} {
  const months = new Map<string, MonthBucket>()
  const years = new Map<number, MeasureSums>()
  const bucketsOf = (date: string): [MonthBucket, MeasureSums] => {
    const month = date.slice(0, 7)
    let bucket = months.get(month)
    if (!bucket) {
      bucket = {
        items: { tunesAdded: [], tunesLearned: [], recordings: [], timePlaying: [] },
        sums: emptySums(),
      }
      months.set(month, bucket)
    }
    const year = yearOf(date)
    let yearSums = years.get(year)
    if (!yearSums) {
      yearSums = emptySums()
      years.set(year, yearSums)
    }
    return [bucket, yearSums]
  }
  const countDates = (
    dates: readonly string[],
    list: (items: DatedItems) => string[],
    measure: 'tunes_added' | 'tunes_learned' | 'recordings',
  ) => {
    for (const date of dates) {
      const [bucket, yearSums] = bucketsOf(date)
      list(bucket.items).push(date)
      bucket.sums[measure]++
      yearSums[measure]++
    }
  }
  countDates(items.tunesAdded, (bucket) => bucket.tunesAdded, 'tunes_added')
  countDates(items.tunesLearned, (bucket) => bucket.tunesLearned, 'tunes_learned')
  countDates(items.recordings, (bucket) => bucket.recordings, 'recordings')
  for (const entry of items.timePlaying) {
    const [bucket, yearSums] = bucketsOf(entry.date)
    bucket.items.timePlaying.push(entry)
    bucket.sums.playing_ms += entry.ms
    yearSums.playing_ms += entry.ms
  }
  return { months, years }
}

/** The items of a month that fall in `range`, for a span that cuts the month. */
function sumsWithin(items: DatedItems, range: DateRange): MeasureSums {
  const countWithin = (dates: readonly string[]) =>
    dates.filter((date) => rangeContains(range, date)).length
  return {
    tunes_added: countWithin(items.tunesAdded),
    tunes_learned: countWithin(items.tunesLearned),
    recordings: countWithin(items.recordings),
    playing_ms: items.timePlaying
      .filter((entry) => rangeContains(range, entry.date))
      .reduce((sum, entry) => sum + entry.ms, 0),
  }
}

/** The measures summed over `range`: whole years and months from their sums, cut months by day. */
function sumsOver(prepared: PreparedStatsInput, range: DateRange): MeasureSums {
  const total = emptySums()
  for (let year = yearOf(range.start); year <= yearOf(range.end); year++) {
    const label = yearLabel(year)
    const yearStart = `${label}-01-01`
    const yearEnd = `${label}-12-31`
    if (range.start <= yearStart && range.end >= yearEnd) {
      const yearSums = prepared.years.get(year)
      if (yearSums) addSums(total, yearSums)
      continue
    }
    const first = (range.start > yearStart ? range.start : yearStart).slice(0, 7)
    const last = (range.end < yearEnd ? range.end : yearEnd).slice(0, 7)
    for (const month of monthsBetween(first, last)) {
      const bucket = prepared.months.get(month)
      if (!bucket) continue
      const wholeMonth = range.start <= `${month}-01` && range.end >= monthEnd(month)
      addSums(total, wholeMonth ? bucket.sums : sumsWithin(bucket.items, range))
    }
  }
  return total
}

function measureValues(prepared: PreparedStatsInput, range: DateRange): MeasureValues {
  const sums = sumsOver(prepared, range)
  const trackingStart = prepared.overview.tracking_start
  return {
    tunes_added: sums.tunes_added,
    tunes_learned: sums.tunes_learned,
    recordings: sums.recordings,
    // Play events exist only from the day tracking started, so a span before it has no value.
    time_playing_ms: trackingStart !== null && range.end < trackingStart ? null : sums.playing_ms,
  }
}

function earliestDate(dates: Iterable<string>): string | null {
  let earliest: string | null = null
  for (const date of dates) {
    if (earliest === null || compareText(date, earliest) < 0) earliest = date
  }
  return earliest
}

/** What happened on each local date with any activity, by date; a play counts on its start date. */
function dayCounts(
  input: StatsInput,
  events: readonly LocalPlayingEvent[],
  recordings: readonly LocalRecording[],
  tunesAdded: readonly string[],
): Map<string, ActivityDay> {
  const zone = input.time_zone
  const byDate = new Map<string, ActivityDay>()
  const on = (date: string): ActivityDay => {
    let day = byDate.get(date)
    if (!day) {
      day = emptyActivityDay(date)
      byDate.set(date, day)
    }
    return day
  }
  for (const event of events) {
    const day = on(event.local.date)
    day.playing_ms += event.ms
    day.weight_ms += event.ms
  }
  for (const { local, lengthMs } of recordings) {
    const day = on(local.date)
    day.recordings++
    day.weight_ms += lengthMs
  }
  for (const date of tunesAdded) on(date).tunes_added++
  // A change with no `from_status` stamps the status a tune was created with: not a change.
  for (const change of input.status_changes) {
    if (change.from_status) on(localDate(change.changed_at, zone)).status_changes++
  }
  for (const view of input.scan_views) on(localDate(view.started_at, zone)).scan_views++
  return byDate
}

/**
 * Reads every row in the musician's zone once and counts it by day, month, and year. Every
 * period of one read of the rows computes from the result.
 */
export function prepareStatsInput(input: StatsInput): PreparedStatsInput {
  const zone = input.time_zone
  // A device with a wrong clock can date an item after today, which then counts nowhere.
  const notAfterToday = (date: string) => compareText(date, input.today) <= 0
  const entries = catalogEntries(input)
  const learned = learnedDates(input)
  const events = localPlayingEvents(input).filter((event) => notAfterToday(event.local.date))
  const recordings = localRecordings(input).filter(({ local }) => notAfterToday(local.date))
  const items: DatedItems = {
    tunesAdded: entries
      .map(({ userTune }) => localDate(userTune.created_at, zone))
      .filter(notAfterToday),
    tunesLearned: entries
      .flatMap(({ userTune }) => learned.get(userTune.id) ?? [])
      .filter(notAfterToday),
    recordings: recordings.map(({ local }) => local.date),
    timePlaying: events.map((event) => ({ date: event.local.date, ms: event.ms })),
  }
  const catalogDates = [...items.tunesAdded, ...items.tunesLearned, ...items.recordings]
  const dates = [...catalogDates, ...items.timePlaying.map((entry) => entry.date)]
  const years = new Set(dates.map(yearOf))
  years.add(yearOf(input.today))
  // A link play counts no time but still marks when tracking started.
  const linkPlayDates = input.play_events
    .filter((play) => !play.recording_id)
    .map((play) => localDate(play.started_at, zone))
    .filter(notAfterToday)
  const firstCatalogDate = earliestDate(catalogDates)
  const titles = new Map(entries.map(({ tune }) => [tune.id, tune.title]))
  return {
    input,
    overview: {
      years: [...years].sort((a, b) => a - b),
      first_month: earliestDate(dates)?.slice(0, 7) ?? null,
      tracking_start: earliestDate([
        ...items.timePlaying.map((entry) => entry.date),
        ...linkPlayDates,
      ]),
      uses_learning: learned.size > 0,
    },
    entries,
    current: entries.filter((entry) => !entry.userTune.archived_at),
    titles,
    events,
    plays: readPlayRows(input, entries, titles),
    recordings,
    days: dayCounts(input, events, recordings, items.tunesAdded),
    ...bucketItems(items),
    firstCatalogYear: firstCatalogDate === null ? null : yearOf(firstCatalogDate),
  }
}

function previousValues(prepared: PreparedStatsInput, year: number): PreviousValues {
  const values = measureValues(prepared, previousSpan(year, prepared.input.today))
  const catalogYear = prepared.firstCatalogYear
  const catalogKnown = catalogYear !== null && year - 1 >= catalogYear
  // With no events at all, the span's 0 is no comparison; before tracking it is already null.
  const playingKnown = prepared.overview.tracking_start !== null
  return {
    tunes_added: catalogKnown ? values.tunes_added : null,
    tunes_learned: catalogKnown ? values.tunes_learned : null,
    recordings: catalogKnown ? values.recordings : null,
    time_playing_ms: playingKnown ? values.time_playing_ms : null,
  }
}

function seriesPoints(prepared: PreparedStatsInput, spans: readonly SeriesSpan[]): SeriesPoint[] {
  return spans.map((span) => ({ label: span.label, values: measureValues(prepared, span) }))
}

function isActive(day: ActivityDay): boolean {
  return (
    day.playing_ms > 0 ||
    day.recordings > 0 ||
    day.tunes_added > 0 ||
    day.status_changes > 0 ||
    day.scan_views > 0
  )
}

function activeDaysWithin(days: Map<string, ActivityDay>, range: DateRange): ActivityDay[] {
  return [...days.values()]
    .filter((day) => rangeContains(range, day.date) && isActive(day))
    .sort((a, b) => compareText(a.date, b.date))
}

/** A year covers itself; All time covers the last 12 months, from the first of the month. */
function activityRange(period: Period, range: DateRange, today: string): DateRange {
  if (period.kind === 'year') return range
  return { start: `${addMonths(today.slice(0, 7), -11)}-01`, end: today }
}

function activity(active: readonly ActivityDay[], range: DateRange): Activity {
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
 * The tunes with the most time playing in the range. Only a tune whose tune and user-tune are
 * both live counts; an archived tune counts.
 */
function mostPlayed(prepared: PreparedStatsInput, range: DateRange): TunePlayingTime[] {
  const msByTune = new Map<string, number>()
  for (const event of prepared.events) {
    const tuneId = event.tune_id
    if (!tuneId || !prepared.titles.has(tuneId) || !rangeContains(range, event.local.date)) continue
    msByTune.set(tuneId, (msByTune.get(tuneId) ?? 0) + event.ms)
  }
  return rankByTune(msByTune, prepared.titles)
    .filter(([, ms]) => ms > 0)
    .slice(0, MOST_PLAYED_COUNT)
    .map(([tune_id, ms]) => ({ tune_id, ms }))
}

/**
 * The day with the most weight among `active`, ties to the earlier day. It is selectable when
 * its year shows Activity, so selecting it lands on a day the page shows.
 */
function busiestDay(
  prepared: PreparedStatsInput,
  active: readonly ActivityDay[],
): Highlight | null {
  let busiest: ActivityDay | null = null
  for (const day of active) {
    if (day.weight_ms > (busiest?.weight_ms ?? 0)) busiest = day
  }
  if (!busiest) return null
  const { overview, input, days } = prepared
  const yearRange = periodRange({ kind: 'year', year: yearOf(busiest.date) }, overview, input.today)
  return {
    kind: 'busiest_day',
    date: busiest.date,
    playing_ms: busiest.playing_ms,
    recordings: busiest.recordings,
    tunes_added: busiest.tunes_added,
    selectable: activeDaysWithin(days, yearRange).length >= MIN_ACTIVE_DAYS,
  }
}

/** The recording with the longest trimmed length, ties by recording ID. */
function longestRecording(recordings: readonly LocalRecording[]): Highlight | null {
  const longest = recordings
    .map(({ recording, lengthMs }) => ({ id: recording.id, ms: lengthMs }))
    .filter(({ ms }) => ms > 0)
    .sort((a, b) => b.ms - a.ms || compareText(a.id, b.id))[0]
  return longest
    ? { kind: 'longest_recording', recording_id: longest.id, length_ms: longest.ms }
    : null
}

/**
 * The tune with the most of the given recordings, at least two. Only a tune whose tune and
 * user-tune are both live counts; an archived tune counts.
 */
function mostRecorded(
  titles: ReadonlyMap<string, string>,
  recordings: readonly LocalRecording[],
): Highlight | null {
  const countByTune = new Map<string, number>()
  for (const { recording } of recordings) {
    const tuneId = recording.tune_id
    if (tuneId && titles.has(tuneId)) countByTune.set(tuneId, (countByTune.get(tuneId) ?? 0) + 1)
  }
  const top = rankByTune(countByTune, titles)[0]
  return top && top[1] >= MIN_MOST_RECORDED
    ? { kind: 'most_recorded', tune_id: top[0], count: top[1] }
    : null
}

interface HighlightSources {
  range: DateRange
  /** The period's play statistics. */
  play: PlayStats
  /** The active days in the period range. */
  active: readonly ActivityDay[]
  /** The period's live recordings. */
  recordings: readonly LocalRecording[]
  totalMs: number
  equivalence: Equivalence | null
  /** The current year and All time show today's rarities and anniversaries. */
  includesToday: boolean
}

/** The Highlights row: each kind only when the period holds its value, in a fixed order. */
function highlights(prepared: PreparedStatsInput, sources: HighlightSources): Highlight[] {
  const { input } = prepared
  const list: Highlight[] = []
  const add = (highlight: Highlight | null) => {
    if (highlight) list.push(highlight)
  }
  add(busiestDay(prepared, sources.active))
  const plays = playHighlights(prepared.plays, sources.range, sources.play)
  add(plays.onRepeat)
  add(plays.speedGain)
  add(plays.mostLooped)
  add(longestRecording(sources.recordings))
  add(mostRecorded(prepared.titles, sources.recordings))
  if (sources.totalMs > 0) {
    add({ kind: 'recorded', total_ms: sources.totalMs, equivalence: sources.equivalence })
  }
  if (sources.includesToday) {
    const rarest = rarities(prepared.current, input.instruments).slice(0, MAX_HIGHLIGHT_RARITIES)
    const liveRecordings = prepared.recordings.map(({ recording }) => recording)
    const anniversaries = onThisDay(input, prepared.entries, liveRecordings).slice(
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
 * Played with, and Places cards. `play` is the same period's `computePlayStats`.
 * Pure: the Swift module must return the same for every case in fixtures/stats-period.
 */
export function computePeriodStats(
  prepared: PreparedStatsInput,
  period: Period,
  play: PlayStats,
): PeriodStats {
  const { input, overview } = prepared
  const range = periodRange(period, overview, input.today)
  const totals = measureValues(prepared, range)
  const beforeTracking = totals.time_playing_ms === null
  const active = activeDaysWithin(prepared.days, range)
  const grid =
    beforeTracking || active.length < MIN_ACTIVE_DAYS
      ? null
      : hourGrid(prepared.events, prepared.recordings, range, input.time_zone)
  // A grid of zeros has nothing to show, so the card is absent.
  const hours = grid?.some((row) => row.some((ms) => ms > 0)) ? grid : null
  const recordings = prepared.recordings.filter(({ local }) => rangeContains(range, local.date))
  const recordingRows = recordings.map(({ recording }) => recording)
  const totalMs = recordings.reduce((sum, { lengthMs }) => sum + lengthMs, 0)
  const activitySpan = activityRange(period, range, input.today)
  const activityDays =
    activitySpan === range ? active : activeDaysWithin(prepared.days, activitySpan)
  return {
    period,
    totals,
    previous: period.kind === 'year' ? previousValues(prepared, period.year) : null,
    series: seriesPoints(prepared, seriesSpans(period, range)),
    previous_series:
      period.kind === 'year' && period.year - 1 >= overview.years[0]!
        ? seriesPoints(prepared, yearMonthSpans(period.year - 1))
        : [],
    activity: activity(activityDays, activitySpan),
    hours,
    busiest_time: busiestTime(hours),
    most_played: beforeTracking ? [] : mostPlayed(prepared, range),
    players: playerCounts(recordingRows),
    places: groupPlaces(recordingRows, input.places),
    highlights: highlights(prepared, {
      range,
      play,
      active,
      recordings,
      totalMs,
      equivalence: equivalence(totalMs, input.today, prepared.current, recordingRows),
      includesToday: period.kind === 'all_time' || period.year === yearOf(input.today),
    }),
  }
}

/** Everything the stats page shows for one period. */
export interface ShownPeriodStats {
  periodStats: PeriodStats
  playStats: PlayStats
}

/** One period's stats and play statistics, each computed once. */
export function computeShownPeriodStats(
  prepared: PreparedStatsInput,
  period: Period,
): ShownPeriodStats {
  const playStats = computePlayStats(prepared, period)
  return { periodStats: computePeriodStats(prepared, period, playStats), playStats }
}
