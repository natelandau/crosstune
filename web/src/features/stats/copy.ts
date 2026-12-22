import type { Instrument } from '../../api/vocabulary'
import { STATUS_LABELS } from '../../constants'
import { instrumentName } from '../../domain/instruments'
import { isInstrument } from '../../db/types'
import { ISOLATE_LABEL, LOOPS_LABEL, MUTE, SOLO, SPEED_LABEL } from '../../ui/player/playerToolCopy'
import { providerLabel } from '../links/display'
import { yearOf } from './calendar'
import { formatRecorded } from './formatRecorded'
import type {
  ActivityDay,
  BusiestTime,
  Highlight,
  Measure,
  OnThisDay,
  PartOfDay,
  Period,
  PlayStats,
  Rarity,
} from './types'

// Every word the stats page and the Settings summary row show.

export const STATS_TITLE = 'Stats'

export const CATALOG_HEADER = 'Catalog'
export const RECORDED_HEADER = 'Recorded'
export const MONTHS_HEADER = 'Over time'
export const ACTIVITY_HEADER = 'Activity'
const ON_THIS_DAY_HEADER = 'On this day'

export const TUNES_LABEL = 'Tunes'
const LISTS_LABEL = 'Lists'
const RECORDINGS_LABEL = 'Recordings'
const LINKS_LABEL = 'Links'
export const LEARNING_LABEL = STATUS_LABELS.learning

const TUNES_ADDED_LABEL = 'Tunes Added'
/** The period that covers every year with data. */
export const ALL_TIME = 'All Time'

/** A count as every stats line writes it: `1,204`. */
export function formatCount(n: number): string {
  return n.toLocaleString('en-US')
}

function count(n: number, one: string, many: string): string {
  return `${formatCount(n)} ${n === 1 ? one : many}`
}

const countTunes = (n: number) => count(n, 'tune', 'tunes')
/** A count of recordings: `7 recordings`, as the Most recorded detail and a Played with row show it. */
export const countRecordings = (n: number) => count(n, 'recording', 'recordings')
/** A count of scans: `3 scans`. */
export const countScans = (n: number) => count(n, 'scan', 'scans')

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

/** The quiet line under the counts, shown only when some tunes are archived. */
function archivedLine(n: number): string {
  return `${count(n, 'archived tune', 'archived tunes')}, not counted above`
}

/** The counts block's scans line, shown only when there are any: `86 scans across 41 tunes`. */
export function scansLine(scans: number, tunes: number): string {
  return `${countScans(scans)} across ${countTunes(tunes)}`
}

/**
 * The Catalog card's line under its legend: lists, links, scans across tunes, and archived
 * tunes, each only when nonzero. Empty when every count is zero.
 */
export function catalogCountsLine({
  lists,
  links,
  scans,
  scan_tunes,
  archived,
}: {
  lists: number
  links: number
  scans: number
  scan_tunes: number
  archived: number
}): string {
  return [
    lists > 0 ? `${LISTS_LABEL} ${formatCount(lists)}` : null,
    links > 0 ? `${LINKS_LABEL} ${formatCount(links)}` : null,
    scans > 0 ? scansLine(scans, scan_tunes) : null,
    archived > 0 ? archivedLine(archived) : null,
  ]
    .filter((part) => part !== null)
    .join(SUMMARY_SEPARATOR)
}

/** A ranked row or a map pin as assistive technology names it: `Sally Ann, 2 h 40 m`. */
export function rankedRowLabel(name: string, value: string): string {
  return `${name}, ${value}`
}

/** A counted value, as assistive technology reads its row: `Irish, 3 tunes`. */
export function valueLabel(value: string, n: number): string {
  return `${value}, ${countTunes(n)}`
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

function instrumentWord(instrument: string | undefined, played: ReadonlySet<Instrument>): string {
  return instrument && isInstrument(instrument)
    ? instrumentName(instrument, played).toLowerCase()
    : (instrument ?? '')
}

/**
 * One rarity line. The tune it names shows beside it.
 * @param played The instruments the musician plays, which decide what a banjo is called.
 */
export function rarityLine(rarity: Rarity, played: ReadonlySet<Instrument>): string {
  switch (rarity.attribute) {
    case 'key_mode':
      return `Your only tune in ${rarity.value}`
    case 'time_signature':
      return `Your only ${rarity.value} tune`
    case 'tuning':
      return `Your only ${instrumentWord(rarity.instrument, played)} tune in ${rarity.value}`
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
  tunes_learned: 'Tunes Learned',
  recordings: RECORDINGS_LABEL,
  time_playing: 'Time Playing Recordings',
}

/** The label of every highlight card but a rarity's, which is its rarity line. */
export const HIGHLIGHT_LABELS: Record<Exclude<Highlight['kind'], 'rarity'>, string> = {
  busiest_day: 'Busiest day',
  on_repeat: 'On repeat',
  speed_gain: 'Biggest speed gain',
  most_looped: 'Most looped',
  longest_recording: 'Longest recording',
  most_recorded: 'Most recorded',
  recorded: RECORDED_HEADER,
  on_this_day: ON_THIS_DAY_HEADER,
}

export const SHOW_ALL = 'Show All'
export const SHOW_LESS = 'Show Less'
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

const MONTH_LONG = new Intl.DateTimeFormat('en-US', {
  month: 'long',
  year: 'numeric',
  timeZone: 'UTC',
})

/** `YYYY-MM` as `August 2024`. */
function longMonthLabel(month: string): string {
  return MONTH_LONG.format(new Date(`${month}-01T00:00:00Z`))
}

/** All time's first `YYYY-MM`: the oldest item's `firstMonth`, or `today`'s with no data. */
function allTimeMonth(firstMonth: string | null, today: string): string {
  return firstMonth ?? today.slice(0, 7)
}

/** All time's header label and scope: `Since August 2024`, from the `YYYY-MM` of the oldest item. */
export function sinceLabel(month: string): string {
  return `Since ${longMonthLabel(month)}`
}

/** All time's label, its tiles' note, and its summary lead: `Since August 2024`. */
export function allTimeSince(firstMonth: string | null, today: string): string {
  return sinceLabel(allTimeMonth(firstMonth, today))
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
  if (period.kind === 'all_time') return allTimeSince(firstMonth, today)
  return period.year === yearOf(today) ? CURRENT_YEAR_RANGE : PAST_YEAR_RANGE
}

/** The scope a unit line ends with: `in 2026`, or `since August 2024` for All time. */
export function periodScope(period: Period, firstMonth: string | null, today: string): string {
  if (period.kind === 'year') return `in ${period.year}`
  return `since ${longMonthLabel(allTimeMonth(firstMonth, today))}`
}

/** The summary sentence's lead: `In 2026`, or `Since August 2024` for All time. */
export function summaryLead(period: Period, firstMonth: string | null, today: string): string {
  return period.kind === 'year' ? `In ${period.year}` : allTimeSince(firstMonth, today)
}

/**
 * An Over time point's label as the page shows it: `Mar 2026` for a month (`YYYY-MM`), `2025`
 * for a year.
 */
export function seriesPointLabel(label: string): string {
  return label.length === 4 ? label : monthLabel(label)
}

/** The scope of one Over time bar: `in Mar 2026` for a month, `in 2025` for a year. */
export function seriesScope(label: string): string {
  return `in ${seriesPointLabel(label)}`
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
  return measure === 'time_playing' ? formatTimePlaying(value) : formatCount(value)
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
  return `${seriesPointLabel(label)}${SUMMARY_SEPARATOR}${notRecordedBefore(trackingStart)}`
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
    : `${lead} you ${addedPart}, learned ${formatCount(learned)}, and ${madePart}.`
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

// Play statistics: Most played by plays, the new highlights, and the How you play card.

export const MOST_PLAYED_PLAYS = 'Plays'
export const MOST_PLAYED_TIME = 'Time'
export const MOST_PLAYED_PLAYS_LINE = 'Plays of each tune, recordings and links'
/** What a screen reader calls Most played's Plays and Time switch. */
export const MOST_PLAYED_RANKING_LABEL = 'Rank by'
export const HOW_YOU_PLAY_HEADER = 'How you play'
export const HOW_YOU_PLAY_LINE = 'Speed, loops, keys, and more from the player'

/** A count of plays: `1 play`, `48 plays`. */
export const countPlays = (n: number) => count(n, 'play', 'plays')

/** A count of times: `1 time`, `12 times`. */
export const countTimes = (n: number) => count(n, 'time', 'times')

/** The On repeat detail: `11 plays in a row`. */
export function playsInARow(n: number): string {
  return `${countPlays(n)} in a row`
}

/** The Biggest speed gain detail: `60% to 100%`. */
export function speedChange(from: number, to: number): string {
  return `${from}% to ${to}%`
}

/** A Speed list row's value, drawn as a range: `60% → 100%`. */
export function speedRange(from: number, to: number): string {
  return `${from}% → ${to}%`
}

/** A time inside a recording as `m:ss`: `0:32`. */
function clockTime(ms: number): string {
  const seconds = Math.floor(ms / 1000)
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`
}

/** A loop's name: its label, else its time range as `0:32–0:48`. */
export function loopName(label: string | null, startMs: number, endMs: number): string {
  return label !== null && label !== '' ? label : `${clockTime(startMs)}–${clockTime(endMs)}`
}

/** A Keys list row's note for time that a pitch shift moved into the key: `1 h 20 m by pitch shift`. */
export function byPitchShift(ms: number): string {
  const time = formatTimePlaying(ms)
  return `${time.endsWith(' 0 m') ? time.slice(0, -' 0 m'.length) : time} by pitch shift`
}

/** The Most looped detail: the loop's tune and its time, `Morrison's Jig, 2 h 10 m`. */
export function mostLoopedDetail(tuneTitle: string | null, ms: number): string {
  const time = formatTimePlaying(ms)
  return tuneTitle === null ? time : `${tuneTitle}, ${time}`
}

/** The Links list's last line: `14 opened in their own app or site`. */
export function openedOutside(n: number): string {
  return `${formatCount(n)} opened in their own app or site`
}

/** A Skipped row's value, skipped of all plays in lists: `9 of 14`. */
export function skippedOf(skipped: number, plays: number): string {
  return `${formatCount(skipped)} of ${formatCount(plays)}`
}

/** A count of keys, as the Keys tile and the How you play headline show it: `3 keys`. */
export function countKeys(n: number): string {
  return count(n, 'key', 'keys')
}

/** A count of loops, as the Loops tile and the How you play headline show it: `3 loops`. */
function countLoops(n: number): string {
  return count(n, 'loop', 'loops')
}

export type PlayTileKind = 'speed' | 'loops' | 'keys' | 'isolate' | 'links' | 'skipped'

/** The label of each How you play tile. */
export const PLAY_TILE_LABELS: Record<PlayTileKind, string> = {
  speed: SPEED_LABEL,
  loops: LOOPS_LABEL,
  keys: 'Keys you played in',
  isolate: ISOLATE_LABEL,
  links: LINKS_LABEL,
  skipped: 'Skipped',
}

/**
 * One How you play tile, labeled by `PLAY_TILE_LABELS[kind]`. `detail` is null when the tile has
 * no second line.
 */
export interface PlayTile {
  kind: PlayTileKind
  value: string
  detail: string | null
}

/**
 * Whether the How you play card has a tile to show: true when the musician used any tool in the
 * period. Check it before rendering the card.
 */
export function hasPlayTiles(play: PlayStats): boolean {
  return howYouPlayTiles(play, () => null).length > 0
}

/**
 * The tiles of the How you play card in their fixed order, leaving out each tool the musician
 * never used. `tuneTitle` names a tune by ID for the Skipped detail, which is omitted when it
 * returns null.
 */
export function howYouPlayTiles(
  play: PlayStats,
  tuneTitle: (tuneId: string) => string | null,
): PlayTile[] {
  const { speed, loops, keys, isolate, links, skipped } = play
  const tiles: (PlayTile | null)[] = [
    speed && {
      kind: 'speed',
      value: countTunes(speed.reached_full > 0 ? speed.reached_full : speed.below_full),
      detail: speed.reached_full > 0 ? 'reached 100%' : 'slowed down',
    },
    loops && {
      kind: 'loops',
      value: formatTimePlaying(loops.total_ms),
      detail: `on ${countLoops(loops.loop_count)}`,
    },
    keys && {
      kind: 'keys',
      value: countKeys(keys.key_count),
      detail:
        keys.shifted_only > 0 ? `${formatCount(keys.shifted_only)} only by pitch shift` : null,
    },
    isolate && {
      kind: 'isolate',
      value: countTimes(isolate.sessions),
      detail: `${SOLO} ${formatCount(isolate.solo)}${SUMMARY_SEPARATOR}${MUTE} ${formatCount(isolate.mute)}`,
    },
    links && {
      kind: 'links',
      value: countPlays(links.plays),
      detail: links.rows[0] ? `Mostly ${providerLabel({ provider: links.rows[0].service })}` : null,
    },
    skipped && {
      kind: 'skipped',
      value: countTimes(skipped.skipped),
      detail: mostOften(skipped.rows[0]?.tune_id, tuneTitle),
    },
  ]
  return tiles.filter((tile) => tile !== null)
}

function mostOften(
  tuneId: string | undefined,
  tuneTitle: (tuneId: string) => string | null,
): string | null {
  const title = tuneId === undefined ? null : tuneTitle(tuneId)
  return title === null ? null : `Most often ${title}`
}

/**
 * The How you play headline: tunes up to full speed, else loops played, else keys, else the
 * first of Speed, Isolate, Links, and Skipped that shows. Null when none shows.
 */
export function howYouPlayHeadline(play: PlayStats): string | null {
  if (play.speed && play.speed.reached_full > 0) {
    return `${countTunes(play.speed.reached_full)} up to full speed`
  }
  if (play.loops) return `${countLoops(play.loops.loop_count)} played`
  if (play.keys) return countKeys(play.keys.key_count)
  if (play.speed) return `${countTunes(play.speed.below_full)} slowed down`
  if (play.isolate) return `${countTimes(play.isolate.sessions)} with Isolate`
  if (play.links) return count(play.links.plays, 'link play', 'link plays')
  if (play.skipped) return `${count(play.skipped.skipped, 'skip', 'skips')} in lists`
  return null
}
