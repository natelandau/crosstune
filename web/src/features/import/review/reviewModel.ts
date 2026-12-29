import { TUNE_LIMITS } from '../../../api/vocabulary'
import type { CatalogEntry } from '../../../db/types'
import type { FoundTune } from '../foundTune'

/** The most tunes that one import adds. */
export const IMPORT_LIMIT = 500

/** One tune of the review. */
export interface ReviewRow {
  key: string
  tune: FoundTune
  /** True while its checkbox is on, so Add takes it. */
  included: boolean
  /** True when the title was cut to the longest title a tune can hold. */
  shortened: boolean
}

/** True for a checked row with no title, which Add cannot write. */
export const needsTitle = ({ included, tune }: ReviewRow) => included && tune.title.trim() === ''

/** A row that Add writes. */
export interface RowToWrite extends ReviewRow {
  /** The catalog tune that the person chose to merge it into, or null to add a new tune. */
  mergeInto: CatalogEntry | null
  /** The titles that its question is about, without those of the rows merged into it. */
  ownTitles: readonly string[]
}

/** True for a value that a merge can fill: none, a text of whitespace, or an empty list. */
export function isEmptyValue(value: string | readonly unknown[] | null | undefined): boolean {
  if (value === null || value === undefined) return true
  return (typeof value === 'string' ? value.trim() : value).length === 0
}

/** Cut a title to the longest one a tune can hold, in code points, as the API counts them. */
export function cutTitle(title: string): string {
  // A text never has more code points than UTF-16 units.
  if (title.length <= TUNE_LIMITS.title) return title
  return Array.from(title).slice(0, TUNE_LIMITS.title).join('')
}

/** Cut the title that a source gave a tune, and tell whether it was too long. */
export function withCutTitle(tune: FoundTune): Pick<ReviewRow, 'tune' | 'shortened'> {
  const title = cutTitle(tune.title)
  const shortened = title !== tune.title
  return { tune: shortened ? { ...tune, title } : tune, shortened }
}

/**
 * Turn found tunes into the rows of a review, all of them checked, and count the tunes past the
 * import limit in `dropped`. Tunes that share a title each keep their own row.
 *
 * @param fillNumber - Different each time a review gets new tunes. It is part of every key, so
 *   nothing that a row of the tunes before still shows or writes reaches a new row.
 */
export function buildRows(
  tunes: readonly FoundTune[],
  fillNumber: number,
): { rows: ReviewRow[]; dropped: number } {
  const rows = tunes.slice(0, IMPORT_LIMIT).map((tune, index): ReviewRow => ({
    key: `${fillNumber}-${index}`,
    included: true,
    ...withCutTitle(tune),
  }))
  return { rows, dropped: tunes.length - rows.length }
}
