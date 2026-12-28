import type { ColumnTarget } from '../table/targets'

/** One column of the table of tunes. */
export interface TuneColumn {
  /** What it holds. */
  target: ColumnTarget
  /** Read before each value by a screen reader. Null when the values are controls with names. */
  name: string | null
  /** Its width, which its header and every row share, so the columns line up. */
  width: string
}

/** The columns for tunes that no table gave. */
export const TUNE_COLUMNS: readonly TuneColumn[] = [
  { target: 'title', name: null, width: 'min-w-0 flex-1' },
  { target: 'key', name: null, width: 'w-26 shrink-0' },
  { target: 'status', name: null, width: 'w-32 shrink-0' },
]

const EDITED_IN_PLACE: ReadonlySet<ColumnTarget> = new Set(['title', 'key', 'status'])

const GROWTH: Partial<Record<ColumnTarget, string>> = {
  title: 'grow-2',
  // A status has a glyph and arrows beside its word, which large text would run into.
  status: 'grow in-data-[text-size=large]:basis-18',
}

/** Make a column of the tunes from a column of the table that they came from. */
export function tuneColumn(target: ColumnTarget, name: string): TuneColumn {
  return {
    target,
    name: EDITED_IN_PLACE.has(target) ? null : name,
    // With no width to start from, the insets of a header and a value would make them differ.
    width: `min-w-0 basis-16 ${GROWTH[target] ?? 'grow'}`,
  }
}

/** The narrowest width at which every column can be read. Below it the table scrolls sideways. */
export function narrowestTable(columnCount: number): string {
  return `${columnCount * 7 + 12}rem`
}
