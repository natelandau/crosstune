import type { KeyRow } from './types'

/** One Keys row: a key with one mode, or a key alone for its tunes with no mode. */
export interface KeyRankRow {
  key: string
  /** Null for the key's tunes with no mode. */
  mode: string | null
  /** `D` for a key alone, `D major` or `A dorian` for a key and mode. */
  name: string
  count: number
}

/**
 * The Keys rows, most tunes first: a row per key and mode, and a row named by the key alone for
 * the key's tunes with no mode, so every tune with a key shows. The key-alone count is the key's
 * total less its mode counts.
 */
export function keyRanking(rows: readonly KeyRow[]): KeyRankRow[] {
  return rows
    .flatMap(({ key, count, modes }) => {
      const withMode = modes.reduce((sum, mode) => sum + mode.count, 0)
      // A tune with a mode in two parts counts under both modes, so the difference can go below 0.
      const withoutMode = Math.max(0, count - withMode)
      return [
        ...(withoutMode > 0 ? [{ key, mode: null, name: key, count: withoutMode }] : []),
        ...modes.map(({ value, count: n }) => ({
          key,
          mode: value,
          name: `${key} ${value}`,
          count: n,
        })),
      ]
    })
    .sort((a, b) => b.count - a.count)
}
