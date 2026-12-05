import type { KeyRow } from './types'

/** One Keys row: a key alone, or a key with one mode. */
export interface KeyRankRow {
  key: string
  /** Null for the row of the key alone. */
  mode: string | null
  /** `D` for a key alone, `D major` or `A dorian` for a key and mode. */
  name: string
  count: number
}

/** The mode that names no mode of its own, so its tunes count only in their key's row. */
const OTHER_MODE = 'other'

/**
 * The Keys rows, most tunes first. A row named by the key alone counts every tune in that key,
 * matching the catalog list it opens. A row per key and mode counts that mode's tunes, which
 * also count in the key's row, so the rows overlap and need not add up to the total.
 */
export function keyRanking(rows: readonly KeyRow[]): KeyRankRow[] {
  return rows
    .flatMap(({ key, count, modes }) => [
      { key, mode: null, name: key, count },
      ...modes
        .filter(({ value }) => value !== OTHER_MODE)
        .map(({ value, count: n }) => ({ key, mode: value, name: `${key} ${value}`, count: n })),
    ])
    .sort((a, b) => b.count - a.count)
}
