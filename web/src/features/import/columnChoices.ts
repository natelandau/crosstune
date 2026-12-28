import type { Instrument } from '../../api/vocabulary'
import type { FoundTune } from './foundTune'
import type { ColumnChoices, ColumnsPageData, FoundTable, ReviewPageData } from './importPages'
import { IMPORT_LIMIT } from './review/reviewModel'
import { chooseColumns, findHeaderRow, rowTunesFromTable } from './table/columns'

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

/** Read the tunes of a table with the columns as they are now, and the page that reviews them. */
export function reviewOfColumns(
  columnsPage: ColumnsPageData,
  { columns, headerRow, played }: ColumnChoices,
): { tunes: FoundTune[]; page: ReviewPageData } {
  const { source, table } = columnsPage
  const { date1904, otherTunes } = table
  const read = rowTunesFromTable(table.rows, columns, headerRow, { played, date1904 })
  return {
    tunes: [...read.map(({ tune }) => tune), ...otherTunes],
    page: {
      name: 'review',
      source,
      columns: columnsPage,
      tableRows: read.slice(0, IMPORT_LIMIT).map(({ row }) => row),
    },
  }
}
