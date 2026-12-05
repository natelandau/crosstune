import { localDateTime } from './calendar'
import { trimmedLength } from './computeStats'
import type { BusiestTime, PartOfDay, StatsInput } from './types'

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
export function playingEvents(input: StatsInput): PlayingEvent[] {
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

/**
 * Time playing and recorded length by local weekday (Monday first) and hour, for the items
 * that start from `start` through `end`. A play spreads over every local hour it spans, so
 * the hour a clock change skips gets nothing and the hour it repeats gets both stretches.
 */
export function hourGrid(input: StatsInput, start: string, end: string): number[][] {
  const zone = input.time_zone
  const grid = Array.from({ length: WEEKDAYS }, () => Array<number>(HOURS_PER_DAY).fill(0))
  const startsInRange = (date: string) => date >= start && date <= end

  for (const event of playingEvents(input)) {
    let local = localDateTime(event.started_at, zone)
    if (!startsInRange(local.date)) continue
    let at = Date.parse(event.started_at)
    let remaining = event.ms
    while (remaining > 0) {
      const intoHour = local.minute * 60_000 + local.second * 1000 + local.millisecond
      const stretch = Math.min(remaining, HOUR_MS - intoHour)
      grid[local.weekday]![local.hour]! += stretch
      remaining -= stretch
      at += stretch
      if (remaining > 0) local = localDateTime(new Date(at).toISOString(), zone)
    }
  }
  for (const recording of input.recordings) {
    if (recording.deleted_at) continue
    const local = localDateTime(recording.recorded_at, zone)
    if (startsInRange(local.date)) grid[local.weekday]![local.hour]! += trimmedLength(recording)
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
