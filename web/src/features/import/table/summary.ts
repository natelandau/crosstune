import type { Instrument } from '../../../api/vocabulary'
import { tuningOfInstrument } from '../list/tunings'
import { cellAt, isEmptyCell, readCell, readRows, type TableRow } from './cells'
import type { ColumnChoice } from './columns'
import { rowsBelowNames } from './columnNames'
import { namesInstruments } from './namedTunings'
import { isImported } from './targets'

const SAMPLES = 3
// A cell can hold a page of notes, and a sample only has to show what kind of value it is.
const SAMPLE_CHARACTERS = 80

/** What the person sees of one column. */
export interface ColumnSummary {
  /** Empty when the column has no name. */
  name: string
  /** Its first values, each cut to a short text. */
  samples: string[]
  /** True when the values look like tunings that each name their instrument. */
  hasNamedTunings: boolean
}

export interface TableSummary {
  columns: ColumnSummary[]
  /** The rows that can give a tune. */
  rows: readonly TableRow[]
}

/** Read what a page shows of a table. Keep the result: this goes through every row. */
export function summarizeTable(
  rows: readonly string[][],
  headerRow: number | null,
  count: number,
): TableSummary {
  const filled = readRows(rows)
  const names = filled.find(({ index }) => index === headerRow)
  const tuneRows = rowsBelowNames(filled, headerRow)
  const columns = Array.from({ length: count }, (_, column): ColumnSummary => {
    const samples: string[] = []
    let named = 0
    for (const row of tuneRows) {
      if (samples.length === SAMPLES) break
      const cell = cellAt(row, column)
      if (isEmptyCell(cell)) continue
      samples.push(sampleOf(cell.text || (cell.urls[0] ?? '')))
      if (namesInstruments(cell)) named += 1
    }
    return {
      name: names ? cellAt(names, column).text : '',
      samples,
      hasNamedTunings: named > 0 && named === samples.length,
    }
  })
  return { columns, rows: tuneRows }
}

function sampleOf(text: string): string {
  const characters = [...text.slice(0, SAMPLE_CHARACTERS * 2)]
  const isShort = text.length <= SAMPLE_CHARACTERS * 2 && characters.length <= SAMPLE_CHARACTERS
  return isShort ? text : `${characters.slice(0, SAMPLE_CHARACTERS).join('').trimEnd()}…`
}

/**
 * Count the rows that give a tune, or every row while no column holds the titles. A title that is
 * only a number, such as `1.`, gives none.
 */
export function countTuneRows(
  table: readonly (readonly string[])[],
  rows: readonly TableRow[],
  columns: readonly ColumnChoice[],
): number {
  const title = columns.findIndex(({ target }) => target === 'title')
  if (title < 0) return rows.length
  const others = columns.flatMap(({ target }, index) =>
    isImported(target) && index !== title ? index : [],
  )
  return rows.filter(
    (row) =>
      others.some((column) => !isEmptyCell(cellAt(row, column))) ||
      !isEmptyCell(readCell(table[row.index]?.[title] ?? '', 'title')),
  ).length
}

/** The text of every value of a column. */
export function columnTexts(rows: readonly TableRow[], column: number): string[] {
  return rows.flatMap((row) => {
    const cell = cellAt(row, column)
    return isEmptyCell(cell) ? [] : cell.text
  })
}

/** Whether there are several instruments and each has every one of the tunings. */
export function haveSameTunings(
  tunings: readonly string[],
  instruments: readonly Instrument[],
): boolean {
  return (
    instruments.length > 1 &&
    [...new Set(tunings)].every((tuning) =>
      instruments.every((instrument) => tuningOfInstrument(tuning, instrument) !== null),
    )
  )
}
