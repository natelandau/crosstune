import { floorMod } from '../math'

/** The drawn strings, thick to thin. */
export const STRING_COUNT = 4

/** One loop of the rhythm: long, short, short, twice. */
export const LOOP_MS = 1800

/** When each string is plucked in a loop. */
export const PLUCKS: readonly { atMs: number; string: number }[] = [
  { atMs: 0, string: 0 },
  { atMs: 400, string: 1 },
  { atMs: 600, string: 2 },
  { atMs: 800, string: 3 },
  { atMs: 1200, string: 2 },
  { atMs: 1400, string: 1 },
]

const PLUCK_TIMES_MS = Array.from({ length: STRING_COUNT }, (_, string) =>
  PLUCKS.filter((pluck) => pluck.string === string).map(({ atMs }) => atMs),
)

const DECAY_PER_SECOND = 3.2
/** How far a string's middle control point moves at its pluck, in the drawing's units. */
const PLUCK_BEND = 18

export interface StringVibration {
  /** How strongly the string still sounds, 1 at its pluck and near 0 at rest. */
  level: number
  /** Where the middle control point sits, from the string at rest. */
  bend: number
}

/**
 * How one string moves at `nowMs`, a time from the device clock. Taken from the clock and not
 * from when the page loaded, so the rhythm continues across the page loads of a sign-in.
 */
export function stringVibration(string: number, nowMs: number): StringVibration {
  const pluckTimes = PLUCK_TIMES_MS[string]
  if (pluckTimes === undefined) {
    throw new Error(`Expected a string from 0 to ${STRING_COUNT - 1}, got ${string}`)
  }
  const sinceMs = Math.min(...pluckTimes.map((atMs) => floorMod(nowMs - atMs, LOOP_MS)))
  const seconds = sinceMs / 1000
  const level = Math.exp(-DECAY_PER_SECOND * seconds)
  // A thinner string vibrates faster.
  return { level, bend: PLUCK_BEND * level * Math.cos(seconds * (44 + string * 5)) }
}
