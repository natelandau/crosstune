import type { Instrument } from '../../api/vocabulary'
import type { FoundTune } from './foundTune'
import type { ColumnChoices, ColumnsPageData, FoundTable, ReviewPageData } from './importPages'
import { IMPORT_LIMIT } from './review/reviewModel'
import { readRows } from './table/cells'
import { rowsBelowNames } from './table/columnNames'
import { chooseColumns, findHeaderRow, rowTunesFromTable } from './table/columns'
import { countTuneRows } from './table/summary'

/** Choose what each column of a found table is imported as, before the person changes any. */
export function firstChoices(
  { rows, fromMarkdown }: FoundTable,
  played: ReadonlySet<Instrument>,
): ColumnChoices {
  const headerRow = findHeaderRow(rows, fromMarkdown)
  const columns = chooseColumns(rows, played, headerRow)
  const namedTuningColumns = new Set(
    columns.flatMap(({ target }, index) => (target === 'tunings' ? index : [])),
  )
  return { columns, headerRow, played, namedTuningColumns }
}

/** Whether both choices import a table in the same way. */
export function areSameChoices(a: ColumnChoices, b: ColumnChoices): boolean {
  return (
    a.headerRow === b.headerRow &&
    a.columns.length === b.columns.length &&
    a.columns.every(({ target }, index) => target === b.columns[index]?.target)
  )
}

/** Count what the person must still choose: an instrument for a tuning column, and a title. */
export function leftInColumns({ columns }: ColumnChoices): number {
  const waiting = columns.filter(({ target }) => target === 'choose_instrument').length
  return waiting + (columns.some(({ target }) => target === 'title') ? 0 : 1)
}

/** The tunes of a table, for the review to start with. */
export interface TableReview {
  /** Empty while no column holds the titles, also when tunes were beside the table. */
  tunes: FoundTune[]
  /** How many more tunes the table holds past the import limit, which were not read. */
  unreadCount: number
  page: ReviewPageData
}

/** Read the tunes of a table with the columns as they are now, and the page that reviews them. */
export function reviewOfColumns(
  columnsPage: ColumnsPageData,
  { columns, headerRow, played }: ColumnChoices,
): TableReview {
  const { source, table } = columnsPage
  const { rows, date1904, otherTunes } = table
  const read = rowTunesFromTable(rows, columns, headerRow, { played, date1904 }, IMPORT_LIMIT)
  const hasTitle = columns.some(({ target }) => target === 'title')
  const isFull = read.length === IMPORT_LIMIT
  return {
    tunes: hasTitle ? [...read.map(({ tune }) => tune), ...otherTunes] : [],
    unreadCount: isFull
      ? countTuneRows(rows, rowsBelowNames(readRows(rows), headerRow), columns) - read.length
      : 0,
    page: {
      name: 'review',
      source,
      columns: columnsPage,
      tableRows: read.map(({ row }) => row),
    },
  }
}
