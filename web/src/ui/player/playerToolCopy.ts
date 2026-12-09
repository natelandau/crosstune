// Free of imports so the end-to-end specs can read the copy without loading the app.

/** The player's tool names and values, shared by every screen that shows a tool. */
export const SPEED_LABEL = 'Speed'
export const PITCH_LABEL = 'Pitch'
export const ISOLATE_LABEL = 'Isolate'
export const LOOPS_LABEL = 'Loops'
export const SOLO = 'Solo'
export const MUTE = 'Mute'

/** The speed every recording plays at until it is changed, which plays it as recorded. */
export const DEFAULT_SPEED_PERCENT = 100
/** The pitch shift every recording plays at until it is changed: none. */
export const DEFAULT_PITCH_CENTS = 0

/** `75%`, shown only away from the 100% default. */
export function SPEED_BADGE(percent: number): string {
  return `${percent}%`
}

/**
 * Semitones with a sign, one decimal only when the cents are not a whole semitone: `+2`,
 * `−1`, `+2.1`. The minus is the true minus, U+2212, which the type rules call for.
 * Rounds the magnitude, then prefixes the sign from `cents`, so a negative and a positive
 * value of the same size round identically (`Math.round` alone rounds halves toward
 * positive infinity, which is asymmetric for negatives). Rounds at the tenths-of-a-semitone
 * integer (`magnitude / 10`) rather than on the final float, so 205 cents (2.05 semitones)
 * rounds to 2.1 rather than whatever binary value `2.05` itself happens to be stored as, and
 * never rounds a non-zero pitch away to a bare "0.0": the smallest a shown fraction ever
 * reads is a tenth of a semitone.
 */
export function PITCH_BADGE(cents: number): string {
  const magnitude = Math.abs(cents)
  const sign = cents < 0 ? '\u2212' : '+'
  if (magnitude % 100 === 0) return `${sign}${(magnitude / 100).toFixed(0)}`
  const tenths = Math.max(1, Math.round(magnitude / 10))
  return `${sign}${(tenths / 10).toFixed(1)}`
}
