import type { Mode } from '../../api/vocabulary'
import { INSTRUMENT_LABELS, STATUS_LABELS } from '../../constants'
import { isInstrument } from '../../db/types'
import { formatRecorded } from './formatRecorded'
import type {
  ActivityDay,
  BusiestTime,
  Day,
  Highlight,
  Measure,
  OnThisDay,
  PartOfDay,
  Period,
  Rarity,
} from './types'

// Every word the stats page and the Settings summary row show.

export const STATS_TITLE = 'Stats'

export const CATALOG_HEADER = 'Catalog'
export const RECORDED_HEADER = 'Recorded'
export const MONTHS_HEADER = 'Over time'
export const ACTIVITY_HEADER = 'Activity'
export const ON_THIS_DAY_HEADER = 'On this day'
export const RARITIES_HEADER = 'Rarities'

export const TUNES_LABEL = 'Tunes'
const LISTS_LABEL = 'Lists'
export const RECORDINGS_LABEL = 'Recordings'
const LINKS_LABEL = 'Links'
export const LEARNING_LABEL = STATUS_LABELS.learning

export const TUNES_ADDED_LABEL = 'Tunes added'
/** The period that covers every year with data. */
export const ALL_TIME = 'All time'
export const ACTIVITY_HINT = 'Tap a day to see what happened.'
/** Names the key grid's table for assistive technology. */
export const KEY_GRID_CAPTION = 'Tunes by key and mode'

function count(n: number, one: string, many: string): string {
  return `${n.toLocaleString('en-US')} ${n === 1 ? one : many}`
}

const countTunes = (n: number) => count(n, 'tune', 'tunes')
/** A count of recordings: `7 recordings`, as the Most recorded detail and a Played with row show it. */
export const countRecordings = (n: number) => count(n, 'recording', 'recordings')
const countScans = (n: number) => count(n, 'scan', 'scans')

/** What separates the parts of a stats line. */
export const SUMMARY_SEPARATOR = ' · '

/**
 * The Settings row that opens the stats page, part by part, so a wrapping line can keep each
 * part whole. Scans appear only when there are any.
 */
export function summaryParts({
  tunes,
  lists,
  recordings,
  scans,
  ms,
}: {
  tunes: number
  lists: number
  recordings: number
  scans: number
  ms: number
}): string[] {
  return [
    countTunes(tunes),
    count(lists, 'list', 'lists'),
    countRecordings(recordings),
    scans > 0 ? countScans(scans) : null,
    formatRecorded(ms),
  ].filter((part) => part !== null)
}

/** The Settings row that opens the stats page, in one line. */
export function summaryLine(counts: Parameters<typeof summaryParts>[0]): string {
  return summaryParts(counts).join(SUMMARY_SEPARATOR)
}

/** The recorded total: `37 recordings · 9 h 12 min`. */
export function recordedLine(recordings: number, ms: number): string {
  return `${countRecordings(recordings)} · ${formatRecorded(ms)}`
}

/** The quiet line under the counts, shown only when some tunes are archived. */
export function archivedLine(n: number): string {
  return `${count(n, 'archived tune', 'archived tunes')}, not counted above`
}

/** The counts block's scans line, shown only when there are any: `86 scans across 41 tunes`. */
export function scansLine(scans: number, tunes: number): string {
  return `${countScans(scans)} across ${countTunes(tunes)}`
}

/** The counts block's counts line of lists and links, then scans once there are any. */
export function countsLine({
  lists,
  links,
  scans,
  scan_tunes,
}: {
  lists: number
  links: number
  scans: number
  scan_tunes: number
}): string {
  return [
    `${LISTS_LABEL} ${lists.toLocaleString('en-US')}`,
    `${LINKS_LABEL} ${links.toLocaleString('en-US')}`,
    scans > 0 ? scansLine(scans, scan_tunes) : null,
  ]
    .filter((part) => part !== null)
    .join(' · ')
}

/** A counted value, as assistive technology reads its row: `Irish, 3 tunes`. */
export function valueLabel(value: string, n: number): string {
  return `${value}, ${countTunes(n)}`
}

/** The row that opens a breakdown past its first values: `Show all 12`. */
export function showAllLabel(n: number): string {
  return `Show all ${n.toLocaleString('en-US')}`
}

/** Column headings for the key grid, short enough to sit side by side at phone width. */
export const MODE_COLUMNS: Record<Mode, string> = {
  major: 'Maj',
  minor: 'Min',
  dorian: 'Dor',
  mixolydian: 'Mix',
  modal: 'Modal',
  other: 'Other',
}

/** A key's total in the key grid, as assistive technology reads its control. */
export function keyCellLabel(key: string, n: number): string {
  return `${key}, ${countTunes(n)}`
}

/** One key and mode cell of the key grid. */
export function keyModeCellLabel(key: string, mode: string, n: number): string {
  return `${key} ${mode}, ${countTunes(n)}`
}

const MONTH = new Intl.DateTimeFormat('en-US', { month: 'short', year: 'numeric', timeZone: 'UTC' })
const DAY_THIS_YEAR = new Intl.DateTimeFormat('en-US', {
  month: 'short',
  day: 'numeric',
  timeZone: 'UTC',
})
const DAY_OTHER_YEAR = new Intl.DateTimeFormat('en-US', {
  month: 'short',
  day: 'numeric',
  year: 'numeric',
  timeZone: 'UTC',
})

const MONTH_SHORT = new Intl.DateTimeFormat('en-US', { month: 'short', timeZone: 'UTC' })

/**
 * The month label over each heatmap column: the short month at the week holding its 1st, or
 * null. Two 1sts are at least four weeks apart, so no two labels crowd each other.
 */
export function weekMonthLabels(days: readonly { date: string }[]): (string | null)[] {
  const labels: (string | null)[] = []
  for (let column = 0; column * 7 < days.length; column++) {
    const first = days.slice(column * 7, column * 7 + 7).find((day) => day.date.endsWith('-01'))
    labels.push(first ? MONTH_SHORT.format(new Date(`${first.date}T00:00:00Z`)) : null)
  }
  return labels
}

/** `YYYY-MM` as `Oct 2026`. */
export function monthLabel(month: string): string {
  return MONTH.format(new Date(`${month}-01T00:00:00Z`))
}

/**
 * A heatmap day's detail, with only the nonzero parts and the year only when it is not
 * `today`'s: "Mar 14 · 12 plays · 2 practice sessions · 3 scans viewed · 3 tunes added".
 */
export function dayDetail(day: Day, today: string): string {
  const date = new Date(`${day.date}T00:00:00Z`)
  const format = day.date.slice(0, 4) === today.slice(0, 4) ? DAY_THIS_YEAR : DAY_OTHER_YEAR
  const parts = [
    day.plays > 0 ? count(day.plays, 'play', 'plays') : null,
    day.practice_sessions > 0
      ? count(day.practice_sessions, 'practice session', 'practice sessions')
      : null,
    day.scan_views > 0 ? count(day.scan_views, 'scan viewed', 'scans viewed') : null,
    day.recordings > 0 ? countRecordings(day.recordings) : null,
    day.tunes_added > 0 ? count(day.tunes_added, 'tune added', 'tunes added') : null,
    day.status_changes > 0 ? count(day.status_changes, 'status change', 'status changes') : null,
  ].filter((part) => part !== null)
  return [format.format(date), ...parts].join(' · ')
}

function yearsAgo(years: number): string {
  return years === 1 ? 'one year ago' : `${years} years ago`
}

function capitalize(text: string): string {
  return text.charAt(0).toUpperCase() + text.slice(1)
}

/**
 * One on-this-day line. `title` names the tune, or for a recording line its tune or its own
 * label. Null, when nothing names it, reads as "a tune" or "a recording".
 */
export function onThisDayLine(line: OnThisDay, title: string | null): string {
  const ago = yearsAgo(line.years)
  const name = title ?? 'a tune'
  switch (line.kind) {
    case 'first_tune':
      return `Your first tune, ${name}, ${ago}`
    case 'first_recording':
      return `Your first recording, ${ago}`
    case 'tune_added':
      return `${capitalize(ago)} you added ${name}`
    case 'recording':
      // A recording counts on the day it was added, which may be long after it was played.
      return title === null
        ? `${capitalize(ago)} you added a recording`
        : `${capitalize(ago)} you added a recording of ${title}`
    case 'learned':
      return `You learned ${name} ${ago}`
  }
}

function instrumentWord(instrument: string | undefined): string {
  return instrument && isInstrument(instrument)
    ? INSTRUMENT_LABELS[instrument].toLowerCase()
    : (instrument ?? '')
}

/** One rarity line. The tune it names shows beside it. */
export function rarityLine(rarity: Rarity): string {
  switch (rarity.attribute) {
    case 'key_mode':
      return `Your only tune in ${rarity.value}`
    case 'time_signature':
      return `Your only ${rarity.value} tune`
    case 'tuning':
      return `Your only ${instrumentWord(rarity.instrument)} tune in ${rarity.value}`
    case 'tune_type':
      return `Your only ${rarity.value}`
    case 'genre':
      return `Your only ${rarity.value} tune`
  }
}

// The redesigned page: sections, measures, highlights, and the period.

export const HIGHLIGHTS_HEADER = 'Highlights'
export const WHEN_YOU_PLAY_HEADER = 'When you play'
export const MOST_PLAYED_HEADER = 'Most played'
export const PLAYED_WITH_HEADER = 'Played with'
export const PLACES_HEADER = 'Places'
export const KEYS_HEADER = 'Keys'

export const MEASURE_LABELS: Record<Measure, string> = {
  tunes_added: TUNES_ADDED_LABEL,
  tunes_learned: 'Tunes learned',
  recordings: RECORDINGS_LABEL,
  time_playing: 'Time playing recordings',
}

/** The label of every highlight card but a rarity's, which is its rarity line. */
export const HIGHLIGHT_LABELS: Record<Exclude<Highlight['kind'], 'rarity'>, string> = {
  busiest_day: 'Busiest day',
  longest_recording: 'Longest recording',
  most_recorded: 'Most recorded',
  recorded: RECORDED_HEADER,
  on_this_day: ON_THIS_DAY_HEADER,
}

export const SHOW_ALL = 'Show all'
export const SHOW_LESS = 'Show less'
export const LAST_12_MONTHS = 'Last 12 months'
/** The scope line of the cards that describe today's catalog in every period. */
export const TODAY = 'Today'
export const FIRST_YEAR = 'First year'
export const UNNAMED_PLACE = 'Unnamed place'
export const MOST_PLAYED_LINE = 'Time playing your recordings of each tune'
export const PLAYED_WITH_LINE = 'People on your recordings'
export const PLACES_LINE = 'Where your recordings were made'
/** The header label above the current year. */
export const CURRENT_YEAR_RANGE = 'January 1 to today'
/** The header label above a past year. */
export const PAST_YEAR_RANGE = 'January to December'
/** The time-playing tile's value for a period that ends before tracking started. */
export const NOT_RECORDED_VALUE = '–'

/** A stretch of time as `3 h 12 m`, or `42 min` under an hour. Minutes round down. */
export function formatTimePlaying(ms: number): string {
  const minutes = Math.floor(ms / 60_000)
  const hours = Math.floor(minutes / 60)
  return hours > 0 ? `${hours} h ${minutes % 60} m` : `${minutes} min`
}

/** A recording's length as `h:mm:ss`, or `m:ss` under an hour. */
export function formatRecordingLength(ms: number): string {
  const total = Math.round(ms / 1000)
  const hours = Math.floor(total / 3600)
  const minutes = Math.floor((total % 3600) / 60)
  const seconds = String(total % 60).padStart(2, '0')
  return hours > 0
    ? `${hours}:${String(minutes).padStart(2, '0')}:${seconds}`
    : `${minutes}:${seconds}`
}

const MONTH_LONG = new Intl.DateTimeFormat('en-US', {
  month: 'long',
  year: 'numeric',
  timeZone: 'UTC',
})

/** All time's header label and scope: `Since August 2024`, from the `YYYY-MM` of the oldest item. */
export function sinceLabel(month: string): string {
  return `Since ${MONTH_LONG.format(new Date(`${month}-01T00:00:00Z`))}`
}

/**
 * The header label above the year. All time starts at `firstMonth`, the oldest item's
 * `YYYY-MM`, or at `today`'s month with no data.
 */
export function periodHeaderLabel(
  period: Period,
  today: string,
  firstMonth: string | null,
): string {
  if (period.kind === 'all_time') return sinceLabel(firstMonth ?? today.slice(0, 7))
  return period.year === Number(today.slice(0, 4)) ? CURRENT_YEAR_RANGE : PAST_YEAR_RANGE
}

/** The scope a unit line ends with: `in 2026`, or `since August 2024` for All time. */
export function periodScope(period: Period, firstMonth: string | null, today: string): string {
  if (period.kind === 'year') return `in ${period.year}`
  const since = sinceLabel(firstMonth ?? today.slice(0, 7))
  return since.charAt(0).toLowerCase() + since.slice(1)
}

/** The period header's arrows, named for assistive technology and the pointer tooltip. */
export const PREVIOUS_YEAR = 'Previous year'
export const NEXT_YEAR = 'Next year'

/** The summary sentence's lead: `In 2026`, or `Since August 2024` for All time. */
export function summaryLead(period: Period, firstMonth: string | null, today: string): string {
  return capitalize(periodScope(period, firstMonth, today))
}

/** The scope of one Over time bar: `in Mar 2026` for a month, `in 2025` for a year. */
export function seriesScope(label: string): string {
  return `in ${label.length === 4 ? label : monthLabel(label)}`
}

/** A measure's unit, singular at one: `tunes added`, `recordings made`. */
function measureUnit(measure: Measure, n: number): string {
  const one = n === 1
  switch (measure) {
    case 'tunes_added':
      return one ? 'tune added' : 'tunes added'
    case 'tunes_learned':
      return one ? 'tune learned' : 'tunes learned'
    case 'recordings':
      return one ? 'recording made' : 'recordings made'
    case 'time_playing':
      return 'playing your recordings'
  }
}

/**
 * The unit under a measure's value: `tunes added in 2026`, `recordings made in Mar 2026`, or
 * `playing your recordings since August 2024`. `n` picks the singular.
 */
export function measureUnitLine(measure: Measure, n: number, scope: string): string {
  return `${measureUnit(measure, n)} ${scope}`
}

/** A measure's value as a tile or headline shows it; time playing is in ms. */
export function measureValue(measure: Measure, value: number): string {
  return measure === 'time_playing' ? formatTimePlaying(value) : value.toLocaleString('en-US')
}

/**
 * A value with its unit and scope, as an Over time headline reads and a bar is named:
 * `7 tunes added in Mar 2026`, `2 h 10 m playing your recordings in 2026`.
 */
export function measureLine(measure: Measure, value: number, scope: string): string {
  return `${measureValue(measure, value)} ${measureUnitLine(measure, value, scope)}`
}

/**
 * An Over time bar before tracking started, as assistive technology names it: `Mar 2025 ·
 * Not recorded before Oct 2026`.
 */
export function untrackedBarLabel(label: string, trackingStart: string): string {
  const point = label.length === 4 ? label : monthLabel(label)
  return `${point}${SUMMARY_SEPARATOR}${notRecordedBefore(trackingStart)}`
}

/** The Over time chart's name for assistive technology: `Tunes added in 2026`. */
export function overTimeChartLabel(measure: Measure, scope: string): string {
  return `${MEASURE_LABELS[measure]} ${scope}`
}

/** The selected bar's line: `tunes added in Mar 2026 · 4 in Mar 2025`. */
export function selectedBarLine(
  measure: Measure,
  value: number,
  scope: string,
  previousValue: number,
  previousScope: string,
): string {
  return `${measureUnitLine(measure, value, scope)}${SUMMARY_SEPARATOR}${measureValue(measure, previousValue)} ${previousScope}`
}

/** The dashed line's label: `Average 4 tunes added`, to one decimal place. */
export function averageLine(measure: Measure, average: number): string {
  if (measure === 'time_playing') {
    return `Average ${formatTimePlaying(average)} ${measureUnit(measure, average)}`
  }
  const rounded = Math.round(average * 10) / 10
  const n = rounded.toLocaleString('en-US', { maximumFractionDigits: 1 })
  return `Average ${n} ${measureUnit(measure, rounded)}`
}

/**
 * A tile's change from the year before: `▲ 12 vs 2025`, `▼ 3 h 10 m vs 2025`. No change, or a
 * change that rounds to zero, reads `0 vs 2025`, with no arrow.
 */
export function changeLine(
  measure: Measure,
  value: number,
  previous: number,
  previousYear: number,
): string {
  const delta = value - previous
  const shown = measureValue(measure, Math.abs(delta))
  // A time change under a minute reads as no change, not as "▲ 0 min".
  if (delta === 0 || shown === measureValue(measure, 0)) return `0 vs ${previousYear}`
  return `${delta > 0 ? '▲' : '▼'} ${shown} vs ${previousYear}`
}

/** The time-playing tile's note for a period before tracking: `Not recorded before Oct 2026`. */
export function notRecordedBefore(trackingStart: string): string {
  return `Not recorded before ${monthLabel(trackingStart.slice(0, 7))}`
}

/**
 * The period header's sentence: `In 2026 you added 48 tunes, learned 19, and made 37
 * recordings.` `learned` is null for a musician who does not use learning.
 */
export function summarySentence({
  lead,
  added,
  learned,
  recordings,
}: {
  /** `In 2026`, or `sinceLabel` for All time. */
  lead: string
  added: number
  learned: number | null
  recordings: number
}): string {
  const addedPart = `added ${countTunes(added)}`
  const madePart = `made ${countRecordings(recordings)}`
  return learned === null
    ? `${lead} you ${addedPart} and ${madePart}.`
    : `${lead} you ${addedPart}, learned ${learned.toLocaleString('en-US')}, and ${madePart}.`
}

/** The Recorded highlight's value: `9 h 12 m recorded`. */
export function recordedTotal(ms: number): string {
  return `${formatTimePlaying(ms)} recorded`
}

/** The Activity headline: `212 days with music`. */
export function daysWithMusic(n: number): string {
  return count(n, 'day with music', 'days with music')
}

/** The Places headline: `7 places`. */
export function placesHeadline(n: number): string {
  return count(n, 'place', 'places')
}

/** The Played with headline, from the first name as written: `Ruth Adams most of all`. */
export function playedWithHeadline(name: string): string {
  return `${name} most of all`
}

/** The Keys headline, from the top row: `Mostly D`. */
export function keysHeadline(value: string): string {
  return `Mostly ${value}`
}

/** A rarity highlight's detail, from the tune's local `YYYY-MM-DD` added date: `Added Mar 2025`. */
export function addedMonthLine(date: string): string {
  return `Added ${monthLabel(date.slice(0, 7))}`
}

const WEEKDAYS = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday']
const PARTS_OF_DAY: Record<PartOfDay, string> = {
  morning: 'mornings',
  afternoon: 'afternoons',
  evening: 'evenings',
  night: 'nights',
}

/** The When you play headline: `Sunday afternoons`. */
export function busiestTimeHeadline({ weekday, part }: BusiestTime): string {
  return `${WEEKDAYS[weekday]} ${PARTS_OF_DAY[part]}`
}

/** An hour of the day on a 12-hour clock: `12 am`, `3 pm`. */
export function hourLabel(hour: number): string {
  return `${hour % 12 === 0 ? 12 : hour % 12} ${hour < 12 ? 'am' : 'pm'}`
}

/** A When you play row's label, `weekday` 0 for Monday: `Mon`. */
export function weekdayShortName(weekday: number): string {
  return WEEKDAYS[weekday]!.slice(0, 3)
}

/** One When you play cell, `weekday` 0 for Monday: `Sundays, 3 pm · 2 h 40 m`. */
export function hourCellDetail(weekday: number, hour: number, ms: number): string {
  return `${WEEKDAYS[weekday]}s, ${hourLabel(hour)}${SUMMARY_SEPARATOR}${formatTimePlaying(ms)}`
}

/** A day as a highlight shows it: `Mar 14`, with the year only when it is not `today`'s. */
export function dayLabel(date: string, today: string): string {
  const format = date.slice(0, 4) === today.slice(0, 4) ? DAY_THIS_YEAR : DAY_OTHER_YEAR
  return format.format(new Date(`${date}T00:00:00Z`))
}

/** The time-playing part of a day: `42 min playing recordings`. */
export function playingRecordingsPart(ms: number): string {
  return `${formatTimePlaying(ms)} playing recordings`
}

/** The recordings part of a day: `1 recording made`. */
export function recordingsMadePart(n: number): string {
  return count(n, 'recording made', 'recordings made')
}

/** The tunes part of a day: `2 tunes added`. */
export function tunesAddedPart(n: number): string {
  return count(n, 'tune added', 'tunes added')
}

/**
 * An Activity day's nonzero parts: `42 min playing recordings`, `1 recording made`, and so on.
 */
export function activityDayParts(day: ActivityDay): string[] {
  return [
    day.playing_ms > 0 ? playingRecordingsPart(day.playing_ms) : null,
    day.scan_views > 0 ? count(day.scan_views, 'scan viewed', 'scans viewed') : null,
    day.recordings > 0 ? recordingsMadePart(day.recordings) : null,
    day.tunes_added > 0 ? tunesAddedPart(day.tunes_added) : null,
    day.status_changes > 0 ? count(day.status_changes, 'status change', 'status changes') : null,
  ].filter((part) => part !== null)
}

const WEEKDAY_DAY_THIS_YEAR = new Intl.DateTimeFormat('en-US', {
  weekday: 'short',
  month: 'short',
  day: 'numeric',
  timeZone: 'UTC',
})
const WEEKDAY_DAY_OTHER_YEAR = new Intl.DateTimeFormat('en-US', {
  weekday: 'short',
  month: 'short',
  day: 'numeric',
  year: 'numeric',
  timeZone: 'UTC',
})

/**
 * An Activity day's detail, with the year only when it is not `today`'s: `Sun, Mar 14 · 42 min
 * playing recordings · 1 recording made · 2 tunes added`.
 */
export function activityDayDetail(day: ActivityDay, today: string): string {
  const format =
    day.date.slice(0, 4) === today.slice(0, 4) ? WEEKDAY_DAY_THIS_YEAR : WEEKDAY_DAY_OTHER_YEAR
  return [format.format(new Date(`${day.date}T00:00:00Z`)), ...activityDayParts(day)].join(
    SUMMARY_SEPARATOR,
  )
}
