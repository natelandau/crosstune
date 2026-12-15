import { compareText } from '../../text/spelling'
import { appendTo, breakdowns, type Entry } from './breakdowns'
import { daysSinceEpoch, isLeapYear, localDate, yearOf } from './calendar'
import { EQUIVALENCES } from './equivalences'
import type {
  Counts,
  Equivalence,
  Level,
  OnThisDay,
  Stats,
  StatsInput,
  StatsRecording,
} from './types'

/** How many tunes each Most played ranking lists. */
export const MOST_PLAYED_COUNT = 5
const MAX_ON_THIS_DAY = 3
// Under a minute recorded, no comparison reads as more than a joke.
const MIN_EQUIVALENCE_MS = 60_000

/** A recording's length between its trim points, or zero before its duration is known. */
export function trimmedLength(recording: StatsRecording): number {
  const end = recording.trim_end_ms ?? recording.duration_ms ?? 0
  return Math.max(0, end - recording.trim_start_ms)
}

/** Tune totals, top first: by total, then title, then tune ID. */
export function rankByTune(
  totals: ReadonlyMap<string, number>,
  titles: ReadonlyMap<string, string>,
): [string, number][] {
  return [...totals].sort(
    ([a, aTotal], [b, bTotal]) =>
      bTotal - aTotal || compareText(titles.get(a)!, titles.get(b)!) || compareText(a, b),
  )
}

/** Every user-tune not deleted, with its tune when that is not deleted either. */
export function catalogEntries(input: StatsInput): Entry[] {
  const tuneById = new Map(input.tunes.filter((t) => !t.deleted_at).map((t) => [t.id, t]))
  const entries: Entry[] = []
  for (const userTune of input.user_tunes) {
    const tune = tuneById.get(userTune.tune_id)
    if (tune && !userTune.deleted_at) entries.push({ tune, userTune })
  }
  return entries
}

function counts(
  input: StatsInput,
  entries: Entry[],
  current: Entry[],
  recordings: readonly StatsRecording[],
): Counts {
  const currentTunes = new Set(current.map((entry) => entry.tune.id))
  const scans = input.scans.filter((scan) => !scan.deleted_at && currentTunes.has(scan.tune_id))
  const withStatus = (status: string) =>
    current.filter((entry) => entry.userTune.status === status).length
  return {
    known: withStatus('known'),
    learning: withStatus('learning'),
    want_to_learn: withStatus('want_to_learn'),
    tunes: current.length,
    archived: entries.length - current.length,
    lists: input.lists.filter((row) => !row.deleted_at).length,
    recordings: recordings.length,
    links: input.recording_links.filter((row) => !row.deleted_at).length,
    scans: scans.length,
    scan_tunes: new Set(scans.map((scan) => scan.tune_id)).size,
    recorded_ms: recordings.reduce((sum, recording) => sum + trimmedLength(recording), 0),
  }
}

function median(sorted: readonly number[]): number {
  const middle = Math.floor(sorted.length / 2)
  return sorted.length % 2 === 1 ? sorted[middle]! : (sorted[middle - 1]! + sorted[middle]!) / 2
}

/** The tune with the most recordings that have a length, and its median length. */
function mostRecordedTune(
  current: readonly Entry[],
  recordings: readonly StatsRecording[],
): { tuneId: string; medianMs: number } | null {
  const lengths = new Map<string, number[]>()
  for (const recording of recordings) {
    const length = trimmedLength(recording)
    if (recording.tune_id && length > 0) {
      appendTo(lengths, recording.tune_id, length)
    }
  }
  const ranked = current
    .filter((entry) => lengths.has(entry.tune.id))
    .sort(
      (a, b) =>
        lengths.get(b.tune.id)!.length - lengths.get(a.tune.id)!.length ||
        compareText(a.tune.title, b.tune.title) ||
        compareText(a.tune.id, b.tune.id),
    )
  const top = ranked[0]
  if (!top) return null
  return {
    tuneId: top.tune.id,
    medianMs: median(lengths.get(top.tune.id)!.sort((a, b) => a - b)),
  }
}

/**
 * The comparison under a recorded total, one per day: the date picks among the entries the total
 * fits. `current` is today's non-archived catalog, which names the `tune` entry's tune.
 */
export function equivalence(
  totalMs: number,
  today: string,
  current: readonly Entry[],
  recordings: readonly StatsRecording[],
): Equivalence | null {
  if (totalMs < MIN_EQUIVALENCE_MS) return null
  const tune = mostRecordedTune(current, recordings)
  const candidates = EQUIVALENCES.filter(
    (entry) =>
      totalMs >= entry.min_ms && totalMs <= entry.max_ms && (entry.id !== 'tune' || tune !== null),
  )
  if (candidates.length === 0) return null
  const pick = candidates[daysSinceEpoch(today) % candidates.length]!
  const unitMs = pick.id === 'tune' ? tune!.medianMs : pick.unit_ms!
  const n = Math.max(1, Math.round(totalMs / unitMs))
  return pick.id === 'tune' ? { id: pick.id, n, tune_id: tune!.tuneId } : { id: pick.id, n }
}

/**
 * Four steps by quartile of the musician's own weighted days: `q(p)` is the nearest-rank
 * value, `v[ceil(p * n) - 1]` of the ascending weights above 0. Returns the level of a weight;
 * a weight of 0 is level 0, and a caller lifts an active day with no weight to level 1.
 */
export function quartileLevels(weights: readonly number[]): (weight: number) => Level {
  const sorted = weights.filter((ms) => ms > 0).sort((a, b) => a - b)
  const q = (p: number) => sorted[Math.ceil(p * sorted.length) - 1]!
  return (weight) => {
    if (weight <= 0) return 0
    return weight <= q(0.25) ? 1 : weight <= q(0.5) ? 2 : weight <= q(0.75) ? 3 : 4
  }
}

function earliest<T extends { id: string }>(
  rows: readonly T[],
  instant: (row: T) => string,
): T | undefined {
  return rows.toSorted(
    (a, b) => Date.parse(instant(a)) - Date.parse(instant(b)) || compareText(a.id, b.id),
  )[0]
}

/** The anniversaries of today, from every catalog entry, archived ones included, and live recordings. */
export function onThisDay(
  input: StatsInput,
  entries: readonly Entry[],
  recordings: readonly StatsRecording[],
): OnThisDay[] {
  const { today, time_zone: zone } = input
  const year = yearOf(today)
  const monthDay = today.slice(5)
  const yearsAgo = (date: string): number | null => {
    const anchorYear = yearOf(date)
    const anchorMonthDay = date.slice(5, 10)
    const sameDay =
      anchorMonthDay === monthDay ||
      (anchorMonthDay === '02-29' && monthDay === '02-28' && !isLeapYear(year))
    return sameDay && anchorYear < year ? year - anchorYear : null
  }
  const firstTune = earliest(
    entries.map((entry) => entry.userTune),
    (userTune) => userTune.created_at,
  )
  const firstRecording = earliest(recordings, (recording) => recording.recorded_at)
  const lines: OnThisDay[] = []
  const add = (kind: OnThisDay['kind'], id: string, date: string) => {
    const years = yearsAgo(date)
    if (years !== null) lines.push({ kind, id, years })
  }
  for (const { tune, userTune } of entries) {
    add(
      userTune === firstTune ? 'first_tune' : 'tune_added',
      tune.id,
      localDate(userTune.created_at, zone),
    )
    if (userTune.learned_on) add('learned', tune.id, userTune.learned_on)
  }
  for (const recording of recordings) {
    add(
      recording === firstRecording ? 'first_recording' : 'recording',
      recording.id,
      localDate(recording.recorded_at, zone),
    )
  }
  const isFirst = (line: OnThisDay) =>
    line.kind === 'first_tune' || line.kind === 'first_recording' ? 0 : 1
  return lines
    .sort((a, b) => isFirst(a) - isFirst(b) || b.years - a.years || compareText(a.id, b.id))
    .slice(0, MAX_ON_THIS_DAY)
}

/**
 * The catalog stats every period shares, from the rows on the device. Pure: the Swift module
 * must return the same for every case in fixtures/stats.
 */
export function computeStats(input: StatsInput): Stats {
  const entries = catalogEntries(input)
  const current = entries.filter((entry) => !entry.userTune.archived_at)
  const recordings = input.recordings.filter((recording) => !recording.deleted_at)
  return {
    counts: counts(input, entries, current, recordings),
    breakdowns: breakdowns(current, input.instruments),
  }
}
