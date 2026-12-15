import type { IsolateEffect } from '../../api/vocabulary'
import { floorMod } from '../../math'
import { foldText } from '../../text/fold'
import { compareText, heldSpelling } from '../../text/spelling'
import { pitchClass } from '../../ui/keyColor'
import { isIsolateEffect } from '../player/isolate/isolateSetting'
import type { Entry } from './breakdowns'
import { localDate } from './calendar'
import { MOST_PLAYED_COUNT, rankByTune } from './computeStats'
import { periodRange, rangeContains, type DateRange } from './period'
import type { PreparedStatsInput } from './periodStats'
import type {
  Highlight,
  IsolateStats,
  KeyStats,
  LinkStats,
  LoopRow,
  LoopStats,
  Period,
  PlayStats,
  SkippedStats,
  SpeedRow,
  SpeedStats,
  StatsInput,
  StatsPlayEvent,
  StatsPracticeSession,
  TunePlayCount,
} from './types'

const MAX_TILE_ROWS = 6
const FULL_SPEED_PERCENT = 100
const CENTS_PER_SEMITONE = 100
const SEMITONES_PER_OCTAVE = 12
const LIST_CONTEXT = 'list'
// A tune needs this many plays from a list before its skips mean anything.
const MIN_LIST_PLAYS_FOR_SKIPPED_ROW = 3
const MIN_REPEAT_RUN = 3
const MIN_SPEED_GAIN_HIGHLIGHT = 10
const MIN_MOST_LOOPED_MS = 600_000
/** The spelling of a pitch class no counted tune is in, from C up. */
const FIXED_KEY_SPELLINGS = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B']

/** A play event's player fields with their defaults, for rows written before the player kept them. */
interface PlayEventFields {
  timed: boolean
  service: string | null
  opened_externally: boolean
  skipped: boolean
  repeated: boolean
  context: string
}

/** A practice session's player fields with their defaults. */
interface PracticeSessionFields {
  recording_id: string | null
  loop_ids: readonly string[]
  speed_percent: number
  pitch_cents: number
  isolate: IsolateEffect | null
}

/** Read every player field of a play event, so each default is written once. */
function playEventFields(event: StatsPlayEvent): PlayEventFields {
  return {
    timed: event.timed ?? true,
    service: event.service ?? null,
    opened_externally: event.opened_externally ?? false,
    skipped: event.skipped ?? false,
    repeated: event.repeated ?? false,
    context: event.context ?? 'row',
  }
}

/** Read every player field of a practice session, so each default is written once. */
function practiceSessionFields(session: StatsPracticeSession): PracticeSessionFields {
  return {
    recording_id: session.recording_id ?? null,
    loop_ids: session.loop_ids ?? [],
    speed_percent: session.speed_percent ?? FULL_SPEED_PERCENT,
    pitch_cents: session.pitch_cents ?? 0,
    // A pulled row may carry an effect from a newer server, which no Isolate stat can name.
    isolate: session.isolate && isIsolateEffect(session.isolate) ? session.isolate : null,
  }
}

interface DatedItem {
  id: string
  tune_id: string | null
  /** The local date of `started_at`. */
  date: string
  startMs: number
}

interface DatedPlayEvent extends DatedItem, PlayEventFields {
  recording_id: string | null
  link_id: string | null
  listened_ms: number
}

interface DatedPracticeSession extends DatedItem, PracticeSessionFields {
  duration_ms: number
}

/** A loop that counts in stats, with the tune its recording names when that tune counts. */
type CountedLoop = Omit<LoopRow, 'ms'>

/** A run of plays long enough for On repeat, of a counted tune. */
interface RepeatRun {
  tune_id: string
  /** The local date of the run's first play. */
  date: string
  plays: number
}

/**
 * The player's rows read once per read of the rows, so each period only filters by its range.
 * Build it with `readPlayRows`.
 */
export interface PlayRows {
  /** Oldest first, none dated after today. */
  events: DatedPlayEvent[]
  /** Oldest first, none dated after today. */
  sessions: DatedPracticeSession[]
  /** Each counted loop by ID. */
  loops: Map<string, CountedLoop>
  /** Every run long enough for On repeat, in the order they started. */
  repeatRuns: RepeatRun[]
  /** Each counted tune's key group, by tune ID; a tune with a blank key has none. */
  keyGroups: Map<string, KeyGroup>
  /** The spelling each key group shows, by group ID. */
  keySpellings: Map<string, string>
}

/** A key's pitch class, or for a key with no pitch class, its fold. */
interface KeyGroup {
  pitch: number | null
  fold: string
  /** The trimmed key. */
  spelling: string
}

function increment(counts: Map<string, number>, key: string, by = 1): void {
  counts.set(key, (counts.get(key) ?? 0) + by)
}

function byTime(a: DatedItem, b: DatedItem): number {
  return a.startMs - b.startMs || compareText(a.id, b.id)
}

function keyGroupOf(key: string | null | undefined): KeyGroup | null {
  const spelling = heldSpelling(key)
  if (spelling === null) return null
  return { pitch: pitchClass(spelling), fold: foldText(spelling), spelling }
}

function keyGroupId(pitch: number | null, fold: string): string {
  return pitch === null ? `fold:${fold}` : `pitch:${pitch}`
}

/** The most common spelling, ties to the first in UTF-16 code unit order. */
function mostCommon(counts: ReadonlyMap<string, number>): string {
  const [top] = [...counts].sort(([a, x], [b, y]) => y - x || compareText(a, b))
  return top![0]
}

/** Each key group's spelling: the most common among the key groups of every catalog tune. */
function keySpellings(groups: readonly KeyGroup[]): Map<string, string> {
  const countsByGroup = new Map<string, Map<string, number>>()
  for (const group of groups) {
    const id = keyGroupId(group.pitch, group.fold)
    const counts = countsByGroup.get(id) ?? new Map<string, number>()
    countsByGroup.set(id, counts)
    increment(counts, group.spelling)
  }
  const spellings = new Map<string, string>()
  FIXED_KEY_SPELLINGS.forEach((spelling, pitch) => spellings.set(keyGroupId(pitch, ''), spelling))
  for (const [id, counts] of countsByGroup) spellings.set(id, mostCommon(counts))
  return spellings
}

/**
 * The loops that count: not deleted, and not on a recording that is deleted. A recording missing
 * from the stats, such as an imported file, still lets its loops count.
 */
function countedLoops(
  input: StatsInput,
  titles: ReadonlyMap<string, string>,
): Map<string, CountedLoop> {
  const recordings = new Map(input.recordings.map((recording) => [recording.id, recording]))
  const loops = new Map<string, CountedLoop>()
  for (const loop of input.recording_loops ?? []) {
    const recording = recordings.get(loop.recording_id)
    if (loop.deleted_at || recording?.deleted_at) continue
    const tuneId = recording?.tune_id
    loops.set(loop.id, {
      loop_id: loop.id,
      tune_id: tuneId && titles.has(tuneId) ? tuneId : null,
      label: loop.label ?? null,
      start_ms: loop.start_ms,
      end_ms: loop.end_ms,
    })
  }
  return loops
}

/**
 * Reads the player's rows in the musician's zone once, for every period of one read of the rows.
 * `titles` holds the counted tunes.
 */
export function readPlayRows(
  input: StatsInput,
  entries: readonly Entry[],
  titles: ReadonlyMap<string, string>,
): PlayRows {
  const zone = input.time_zone
  const dated = (row: { id: string; started_at: string; tune_id?: string | null }) => ({
    id: row.id,
    tune_id: row.tune_id ?? null,
    date: localDate(row.started_at, zone),
    startMs: Date.parse(row.started_at),
  })
  // A device with a wrong clock can date an item after today, which then counts nowhere.
  const notAfterToday = (item: DatedItem) => compareText(item.date, input.today) <= 0
  const events = input.play_events
    .map((event) => ({
      ...dated(event),
      ...playEventFields(event),
      recording_id: event.recording_id ?? null,
      link_id: event.link_id ?? null,
      listened_ms: event.listened_ms,
    }))
    .filter(notAfterToday)
    .sort(byTime)
  const sessions = input.practice_sessions
    .map((session) => ({
      ...dated(session),
      ...practiceSessionFields(session),
      duration_ms: session.duration_ms,
    }))
    .filter(notAfterToday)
    .sort(byTime)
  const tuneKeyGroups = entries.flatMap(({ tune }) => {
    const group = keyGroupOf(tune.key)
    return group ? [[tune.id, group] as const] : []
  })
  return {
    events,
    sessions,
    loops: countedLoops(input, titles),
    repeatRuns: repeatRuns(events, titles),
    keyGroups: new Map(tuneKeyGroups),
    keySpellings: keySpellings(tuneKeyGroups.map(([, group]) => group)),
  }
}

/** The rows of one period. */
interface PeriodRows {
  events: DatedPlayEvent[]
  sessions: DatedPracticeSession[]
}

function periodRows(plays: PlayRows, range: DateRange): PeriodRows {
  const within = (item: DatedItem) => rangeContains(range, item.date)
  return { events: plays.events.filter(within), sessions: plays.sessions.filter(within) }
}

function countedTune(titles: ReadonlyMap<string, string>, tuneId: string | null): tuneId is string {
  return tuneId !== null && titles.has(tuneId)
}

/** The unskipped plays of a recording whose listening time counts. */
function timedRecordingPlays(events: readonly DatedPlayEvent[]): DatedPlayEvent[] {
  return events.filter((event) => event.timed && !event.skipped && event.recording_id)
}

/** A play is an unskipped play event, of a recording or a link, or a practice session. */
function mostPlayedByPlays(
  { events, sessions }: PeriodRows,
  titles: ReadonlyMap<string, string>,
): TunePlayCount[] {
  const plays = new Map<string, number>()
  for (const event of events) {
    if (!event.skipped && countedTune(titles, event.tune_id)) increment(plays, event.tune_id)
  }
  for (const session of sessions) {
    if (countedTune(titles, session.tune_id)) increment(plays, session.tune_id)
  }
  return rankByTune(plays, titles)
    .slice(0, MOST_PLAYED_COUNT)
    .map(([tune_id, count]) => ({ tune_id, plays: count }))
}

/**
 * Each counted tune played below full speed: the speed of its first slow play, and of its latest
 * play that has a speed. A link play and a skipped play have none.
 */
function speed(
  { events, sessions }: PeriodRows,
  titles: ReadonlyMap<string, string>,
): SpeedStats | null {
  const plays: (DatedItem & { percent: number })[] = [
    ...timedRecordingPlays(events).map((event) => ({ ...event, percent: FULL_SPEED_PERCENT })),
    ...sessions.map((session) => ({ ...session, percent: session.speed_percent })),
  ].sort(byTime)
  const byTune = new Map<string, { first: number | null; latest: number }>()
  for (const play of plays) {
    if (!countedTune(titles, play.tune_id)) continue
    const tune = byTune.get(play.tune_id) ?? { first: null, latest: play.percent }
    byTune.set(play.tune_id, tune)
    if (tune.first === null && play.percent < FULL_SPEED_PERCENT) tune.first = play.percent
    tune.latest = play.percent
  }
  const rows: SpeedRow[] = []
  for (const [tune_id, { first, latest }] of byTune) {
    if (first === null) continue
    rows.push({
      tune_id,
      first_percent: first,
      latest_percent: Math.min(latest, FULL_SPEED_PERCENT),
    })
  }
  if (rows.length === 0) return null
  const rise = (row: SpeedRow) => row.latest_percent - row.first_percent
  rows.sort(
    (a, b) =>
      rise(b) - rise(a) ||
      compareText(titles.get(a.tune_id)!, titles.get(b.tune_id)!) ||
      compareText(a.tune_id, b.tune_id),
  )
  return {
    reached_full: rows.filter((row) => row.latest_percent === FULL_SPEED_PERCENT).length,
    below_full: rows.length,
    rows: rows.slice(0, MAX_TILE_ROWS),
  }
}

/** Each counted loop gets the whole time of every session that played it. */
function loops(
  { sessions }: PeriodRows,
  counted: ReadonlyMap<string, CountedLoop>,
): LoopStats | null {
  const msByLoop = new Map<string, number>()
  let totalMs = 0
  for (const session of sessions) {
    const played = new Set(session.loop_ids.filter((id) => counted.has(id)))
    if (played.size === 0) continue
    totalMs += session.duration_ms
    for (const id of played) increment(msByLoop, id, session.duration_ms)
  }
  if (msByLoop.size === 0) return null
  const rows = [...msByLoop]
    .sort(([a, aMs], [b, bMs]) => bMs - aMs || compareText(a, b))
    .slice(0, MAX_TILE_ROWS)
    .map(([id, ms]) => ({ ...counted.get(id)!, ms }))
  return { total_ms: totalMs, loop_count: msByLoop.size, rows }
}

/** Whole semitones, half away from zero, so +150 cents is +2 and -50 is -1. */
function semitones(cents: number): number {
  return Math.sign(cents) * Math.round(Math.abs(cents) / CENTS_PER_SEMITONE)
}

/**
 * Time playing by the key heard: the tune's key moved by the session's pitch shift. A key with no
 * pitch class never moves.
 */
function keys(
  { events, sessions }: PeriodRows,
  titles: ReadonlyMap<string, string>,
  plays: PlayRows,
): KeyStats | null {
  const items = [
    ...timedRecordingPlays(events).map((event) => ({
      tune_id: event.tune_id,
      ms: event.listened_ms,
      shift: 0,
    })),
    ...sessions.map((session) => ({
      tune_id: session.tune_id,
      ms: session.duration_ms,
      shift: semitones(session.pitch_cents),
    })),
  ]
  const totals = new Map<string, { ms: number; shifted_ms: number }>()
  for (const item of items) {
    if (!countedTune(titles, item.tune_id)) continue
    const group = plays.keyGroups.get(item.tune_id)
    if (!group) continue
    const pitch =
      group.pitch === null ? null : floorMod(group.pitch + item.shift, SEMITONES_PER_OCTAVE)
    // A shift of whole octaves lands in the same key, so it is not shifted time.
    const moved = group.pitch !== null && pitch !== group.pitch
    const id = keyGroupId(pitch, group.fold)
    const total = totals.get(id) ?? { ms: 0, shifted_ms: 0 }
    totals.set(id, total)
    total.ms += item.ms
    if (moved) total.shifted_ms += item.ms
  }
  if (totals.size === 0) return null
  const rows = [...totals]
    .map(([id, total]) => ({ key: plays.keySpellings.get(id)!, ...total }))
    .sort((a, b) => b.ms - a.ms || compareText(a.key, b.key))
  return {
    key_count: rows.length,
    shifted_only: rows.filter((row) => row.shifted_ms > 0 && row.shifted_ms === row.ms).length,
    rows: rows.slice(0, MAX_TILE_ROWS),
  }
}

function isolate(
  { sessions }: PeriodRows,
  titles: ReadonlyMap<string, string>,
): IsolateStats | null {
  const isolated = sessions.filter((session) => session.isolate !== null)
  if (isolated.length === 0) return null
  const byTune = new Map<string, number>()
  for (const session of isolated) {
    if (countedTune(titles, session.tune_id)) increment(byTune, session.tune_id)
  }
  return {
    sessions: isolated.length,
    solo: isolated.filter((session) => session.isolate === 'solo').length,
    mute: isolated.filter((session) => session.isolate === 'mute').length,
    rows: rankByTune(byTune, titles)
      .slice(0, MAX_TILE_ROWS)
      .map(([tune_id, count]) => ({ tune_id, sessions: count })),
  }
}

function links({ events }: PeriodRows): LinkStats | null {
  const linkPlays = events.filter((event) => !event.skipped && event.link_id)
  if (linkPlays.length === 0) return null
  const byService = new Map<string, number>()
  for (const event of linkPlays) {
    if (event.service !== null) increment(byService, event.service)
  }
  return {
    plays: linkPlays.length,
    opened_externally: linkPlays.filter((event) => event.opened_externally).length,
    rows: [...byService]
      .sort(([a, aPlays], [b, bPlays]) => bPlays - aPlays || compareText(a, b))
      .slice(0, MAX_TILE_ROWS)
      .map(([service, plays]) => ({ service, plays })),
  }
}

/** Skips of plays started from a list; a tune needs enough list plays for its skips to rank. */
function skipped({ events }: PeriodRows, titles: ReadonlyMap<string, string>): SkippedStats | null {
  const listPlays = events.filter((event) => event.context === LIST_CONTEXT)
  const total = listPlays.filter((event) => event.skipped).length
  if (total === 0) return null
  const playsByTune = new Map<string, number>()
  const skipsByTune = new Map<string, number>()
  for (const event of listPlays) {
    if (!countedTune(titles, event.tune_id)) continue
    increment(playsByTune, event.tune_id)
    if (event.skipped) increment(skipsByTune, event.tune_id)
  }
  const ranked = rankByTune(skipsByTune, titles).filter(
    ([tuneId]) => playsByTune.get(tuneId)! >= MIN_LIST_PLAYS_FOR_SKIPPED_ROW,
  )
  return {
    skipped: total,
    rows: ranked
      .slice(0, MAX_TILE_ROWS)
      .map(([tune_id, skips]) => ({ tune_id, skipped: skips, plays: playsByTune.get(tune_id)! })),
  }
}

/**
 * The runs of 3 or more plays of one recording or link of a counted tune, each repeating the one
 * before. A skipped play or a play of anything else ends a run. A run does not depend on the
 * period, so the runs are found once and each period filters them by its range.
 */
function repeatRuns(
  events: readonly DatedPlayEvent[],
  titles: ReadonlyMap<string, string>,
): RepeatRun[] {
  const itemOf = (event: DatedPlayEvent) =>
    event.recording_id !== null
      ? `recording:${event.recording_id}`
      : event.link_id !== null
        ? `link:${event.link_id}`
        : null
  const runs: { first: DatedPlayEvent; plays: number }[] = []
  let item: string | null = null
  for (const event of events) {
    const eventItem = itemOf(event)
    const run = runs.at(-1)
    if (run && item !== null && !event.skipped && event.repeated && eventItem === item) {
      run.plays++
      continue
    }
    item = event.skipped ? null : eventItem
    if (item !== null) runs.push({ first: event, plays: 1 })
  }
  return runs.flatMap(({ first, plays }) =>
    plays >= MIN_REPEAT_RUN && countedTune(titles, first.tune_id)
      ? [{ tune_id: first.tune_id, date: first.date, plays }]
      : [],
  )
}

/** The longest run that started in the range, ties to the run that started first. */
function onRepeat(runs: readonly RepeatRun[], range: DateRange): Highlight | null {
  let longest: RepeatRun | null = null
  for (const run of runs) {
    if (run.plays > (longest?.plays ?? 0) && rangeContains(range, run.date)) longest = run
  }
  return longest && { kind: 'on_repeat', tune_id: longest.tune_id, plays: longest.plays }
}

/**
 * The play Highlights of one range, each null when it does not qualify. `play` is the same
 * range's play statistics. `highlights()` in the period stats places them in their fixed order.
 */
export function playHighlights(
  plays: PlayRows,
  range: DateRange,
  play: PlayStats,
): { onRepeat: Highlight | null; speedGain: Highlight | null; mostLooped: Highlight | null } {
  const largestRise = play.speed?.rows[0]
  const mostLooped = play.loops?.rows[0]
  return {
    onRepeat: onRepeat(plays.repeatRuns, range),
    speedGain:
      largestRise &&
      largestRise.latest_percent - largestRise.first_percent >= MIN_SPEED_GAIN_HIGHLIGHT
        ? {
            kind: 'speed_gain',
            tune_id: largestRise.tune_id,
            from_percent: largestRise.first_percent,
            to_percent: largestRise.latest_percent,
          }
        : null,
    mostLooped:
      mostLooped && mostLooped.ms >= MIN_MOST_LOOPED_MS
        ? { kind: 'most_looped', ...mostLooped }
        : null,
  }
}

/**
 * How the musician used the player in one period: Most played by plays and the How you play
 * tiles. Pure: the Swift module must return the same for every case in fixtures/stats-play.
 */
export function computePlayStats(prepared: PreparedStatsInput, period: Period): PlayStats {
  const range = periodRange(period, prepared.overview, prepared.input.today)
  const rows = periodRows(prepared.plays, range)
  const { titles } = prepared
  return {
    most_played_by_plays: mostPlayedByPlays(rows, titles),
    speed: speed(rows, titles),
    loops: loops(rows, prepared.plays.loops),
    keys: keys(rows, titles, prepared.plays),
    isolate: isolate(rows, titles),
    links: links(rows),
    skipped: skipped(rows, titles),
  }
}
