import { localDateTime, utcOffsetMs, type LocalDateTime } from './calendar'
import { trimmedLength } from './computeStats'
import { rangeContains, type DateRange } from './period'
import type { BusiestTime, PartOfDay, StatsInput, StatsRecording } from './types'

const HOUR_MS = 3_600_000
const WEEKDAYS = 7
const HOURS_PER_DAY = 24

/** One stretch of time playing recordings: a play event of a recording, or a session. */
export interface PlayingEvent {
  started_at: string
  ms: number
  tune_id: string | null
}

/**
 * Every event that counts as time playing recordings. A play of a link, or one with no
 * recording, is not one and counts nowhere.
 */
function playingEvents(input: StatsInput): PlayingEvent[] {
  return [
    ...input.play_events
      .filter((play) => play.recording_id)
      .map((play) => ({
        started_at: play.started_at,
        ms: play.listened_ms,
        tune_id: play.tune_id ?? null,
      })),
    ...input.practice_sessions.map((session) => ({
      started_at: session.started_at,
      ms: session.duration_ms,
      tune_id: session.tune_id ?? null,
    })),
  ]
}

/** A playing event with its start read in the musician's zone, once per read of the rows. */
export interface LocalPlayingEvent extends PlayingEvent {
  local: LocalDateTime
  startMs: number
  /** How far the zone's wall clock runs ahead of UTC at the start. */
  offsetMs: number
}

/** A live recording with its `recorded_at` read in the musician's zone. */
export interface LocalRecording {
  recording: StatsRecording
  local: LocalDateTime
  lengthMs: number
}

/** Reads each playing event's start in the input's zone. */
export function localPlayingEvents(input: StatsInput): LocalPlayingEvent[] {
  return playingEvents(input).map((event) => {
    const local = localDateTime(event.started_at, input.time_zone)
    const startMs = Date.parse(event.started_at)
    return { ...event, local, startMs, offsetMs: utcOffsetMs(local, startMs) }
  })
}

/** Reads each live recording's `recorded_at` in the input's zone. */
export function localRecordings(input: StatsInput): LocalRecording[] {
  return input.recordings
    .filter((recording) => !recording.deleted_at)
    .map((recording) => ({
      recording,
      local: localDateTime(recording.recorded_at, input.time_zone),
      lengthMs: trimmedLength(recording),
    }))
}

/**
 * Adds an event's time to every local hour it spans. Past its first hour the reading steps by
 * whole hours, unless the zone's offset differs at the end: then each hour is read again, so
 * the hour a clock change skips gets nothing and the hour it repeats gets both stretches.
 */
function spreadOverHours(grid: number[][], event: LocalPlayingEvent, timeZone: string): void {
  let local = event.local
  let remaining = event.ms
  const intoHour = local.minute * 60_000 + local.second * 1000 + local.millisecond
  const first = Math.min(remaining, HOUR_MS - intoHour)
  grid[local.weekday]![local.hour]! += first
  remaining -= first
  if (remaining <= 0) return
  let at = event.startMs + first
  const endMs = event.startMs + event.ms
  const endOffset = utcOffsetMs(localDateTime(new Date(endMs).toISOString(), timeZone), endMs)
  if (endOffset === event.offsetMs) {
    let { weekday, hour } = local
    while (remaining > 0) {
      hour++
      if (hour === HOURS_PER_DAY) {
        hour = 0
        weekday = (weekday + 1) % WEEKDAYS
      }
      const stretch = Math.min(remaining, HOUR_MS)
      grid[weekday]![hour]! += stretch
      remaining -= stretch
    }
    return
  }
  while (remaining > 0) {
    local = localDateTime(new Date(at).toISOString(), timeZone)
    const intoNextHour = local.minute * 60_000 + local.second * 1000 + local.millisecond
    const stretch = Math.min(remaining, HOUR_MS - intoNextHour)
    grid[local.weekday]![local.hour]! += stretch
    remaining -= stretch
    at += stretch
  }
}

/**
 * Time playing and recorded length by local weekday (Monday first) and hour, for the items
 * that start in `range`. A play spreads over every local hour it spans.
 */
export function hourGrid(
  events: readonly LocalPlayingEvent[],
  recordings: readonly LocalRecording[],
  range: DateRange,
  timeZone: string,
): number[][] {
  const grid = Array.from({ length: WEEKDAYS }, () => Array<number>(HOURS_PER_DAY).fill(0))
  for (const event of events) {
    if (rangeContains(range, event.local.date)) spreadOverHours(grid, event, timeZone)
  }
  for (const { local, lengthMs } of recordings) {
    if (rangeContains(range, local.date)) grid[local.weekday]![local.hour]! += lengthMs
  }
  return grid
}

// In tie order: an earlier part wins a tie.
const PARTS_OF_DAY: { part: PartOfDay; hours: readonly number[] }[] = [
  { part: 'morning', hours: [5, 6, 7, 8, 9, 10, 11] },
  { part: 'afternoon', hours: [12, 13, 14, 15, 16] },
  { part: 'evening', hours: [17, 18, 19, 20, 21] },
  { part: 'night', hours: [22, 23, 0, 1, 2, 3, 4] },
]

function sum(values: readonly number[]): number {
  return values.reduce((total, value) => total + value, 0)
}

/**
 * The weekday with the most time in the grid, and its part of the day with the most, for the
 * When you play headline. Ties go to the earlier weekday and the earlier part.
 */
export function busiestTime(grid: number[][] | null): BusiestTime | null {
  if (!grid) return null
  let busiestRow = -1
  let busiestSum = 0
  grid.forEach((row, index) => {
    const rowSum = sum(row)
    if (rowSum > busiestSum) {
      busiestRow = index
      busiestSum = rowSum
    }
  })
  if (busiestRow < 0) return null
  const row = grid[busiestRow]!
  let best = PARTS_OF_DAY[0]!
  let bestSum = -1
  for (const candidate of PARTS_OF_DAY) {
    const partSum = sum(candidate.hours.map((hour) => row[hour]!))
    if (partSum > bestSum) {
      best = candidate
      bestSum = partSum
    }
  }
  return { weekday: busiestRow, part: best.part }
}
