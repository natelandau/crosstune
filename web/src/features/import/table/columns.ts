import { INSTRUMENTS, type Instrument } from '../../../api/vocabulary'
import { foldText } from '../../../text/fold'
import type { FoundTune } from '../foundTune'
import { cellAt, columnCount, isEmptyCell, readRows, type Cell, type TableRow } from './cells'
import {
  canNameTitle,
  columnName,
  isInstrumentName,
  isKnownName,
  isMoreThanHalf,
  isOnlyLinks,
  readColumnNames,
  readColumns,
  rowsBelowNames,
  type TableColumn,
} from './columnNames'
import { findDateOrder } from './dates'
import { chooseInstrument, findFittingInstruments } from './instrumentChoice'
import { namesInstruments } from './namedTunings'
import { readRowTune, type ImportedColumn } from './rowTune'
import { isImported, isSharedTarget, tuningTarget, type ColumnTarget } from './targets'
import { isTuningInLetters, readKey, readModes, readStatus, readTimeSignature } from './values'

type Rows = readonly (readonly string[])[]

/** What one column of a table is imported as. */
export interface ColumnChoice {
  target: ColumnTarget
  /**
   * For a tuning column whose name does not settle its instrument: the instruments that have
   * every known tuning in it. Empty for any other column.
   */
  fittingInstruments: readonly Instrument[]
}

// A sheet can have a title or a note above its column names.
const ROWS_SEARCHED_FOR_NAMES = 10

const LETTER = /\p{L}/u

/**
 * Find the row that holds the column names, as its place in `rows`, or null when none does. The
 * first row of a Markdown table always holds them, unless it is empty.
 */
export function findHeaderRow(rows: Rows, fromMarkdown: boolean): number | null {
  const filled = readRows(rows)
  const first = filled[0]
  if (!first) return null
  if (fromMarkdown && first.index === 0) return 0

  const searched = filled.slice(0, ROWS_SEARCHED_FOR_NAMES).map(({ index, cells }) => ({
    index,
    names: cells.map(columnName),
  }))
  const withTwoNames = searched.find(
    ({ names }) => names.some(canNameTitle) && names.filter(isKnownName).length > 1,
  )
  if (withTwoNames) return withTwoNames.index

  const filledColumns = new Set(
    filled.flatMap(({ cells }) =>
      cells.flatMap((cell, column) => (isEmptyCell(cell) ? [] : column)),
    ),
  )
  if (filledColumns.size === 1) {
    const withTitle = searched.find(({ names }) => names.some(canNameTitle))
    if (withTitle) return withTitle.index
  }

  // Song is also a type of tune, so a column that repeats it holds values.
  const isRepeatedSong = (column: number) =>
    filled.slice(1).some((row) => columnName(cellAt(row, column)) === 'song')
  const holdsNames = searched[0]?.names.some(
    (name, column) => isKnownName(name) && !(name === 'song' && isRepeatedSong(column)),
  )
  return holdsNames ? first.index : null
}

/**
 * The row with the column names after the person turns First Row Is Column Names on or off. The
 * columns keep their targets.
 */
export function changeHeaderRow(
  rows: Rows,
  fromMarkdown: boolean,
  hasColumnNames: boolean,
): number | null {
  if (!hasColumnNames) return null
  return findHeaderRow(rows, fromMarkdown) ?? readRows(rows)[0]?.index ?? null
}

/**
 * Count the rows of a table under its column names, before the person changes which row holds them.
 * Keep the result: this goes through every row.
 */
export function countRowsBelowNames(rows: Rows, fromMarkdown: boolean): number {
  return rowsBelowNames(readRows(rows), findHeaderRow(rows, fromMarkdown)).length
}

/** Whether a value fits each target that values alone can show, the first match first. */
const VALUE_TESTS: readonly {
  target: 'links' | 'tuning' | 'status' | 'modes' | 'time_signature'
  fits: (cell: Cell) => boolean
}[] = [
  { target: 'links', fits: isOnlyLinks },
  { target: 'tuning', fits: ({ text }) => isTuningInLetters(text) },
  { target: 'status', fits: ({ text }) => readStatus(text) !== null },
  { target: 'modes', fits: ({ text }) => readModes(text) !== null },
  { target: 'time_signature', fits: ({ text }) => readTimeSignature(text) !== null },
]

const isKey = ({ text }: Cell) => readKey(text) !== null

function targetOfValues({ name, values }: TableColumn) {
  const test = VALUE_TESTS.find(
    ({ target, fits }) =>
      !(target === 'tuning' && isInstrumentName(name)) && isMoreThanHalf(values, fits),
  )
  // A named column such as "Section" can hold A and B too.
  return test?.target ?? (name === '' && isMoreThanHalf(values, isKey) ? 'key' : null)
}

/** Find the column that most looks like titles among those with no target, or -1. */
function findTitleColumn(columns: readonly TableColumn[], isOpen: (column: number) => boolean) {
  let best = -1
  let mostTexts = 0
  columns.forEach(({ name, values }, column) => {
    if (!isOpen(column) || name === 'track') return
    const holdsWords = isMoreThanHalf(values, ({ text }) => LETTER.test(text))
    if (!holdsWords || isMoreThanHalf(values, isKey)) return
    const texts = new Set(values.map(({ text }) => foldText(text))).size
    if (texts > mostTexts) {
      best = column
      mostTexts = texts
    }
  })
  return best
}

/** Choose what each column holds, from its name first and then from its values. */
export function chooseColumns(
  rows: Rows,
  played: ReadonlySet<Instrument>,
  headerRow: number | null,
): ColumnChoice[] {
  const filled = readRows(rows)
  const columns = readColumns(filled, headerRow, columnCount(filled))
  const meanings = readColumnNames(columns)
  const targets: (ColumnTarget | null)[] = columns.map(() => null)
  /** The instruments a tuning column can be for, until one is chosen. */
  const possibleInstruments = new Map<number, readonly Instrument[]>()

  const give = (column: number, target: ColumnTarget) => {
    const isTaken = !isSharedTarget(target) && targets.includes(target)
    targets[column] = isTaken ? 'dont_import' : target
  }
  const isOpen = (column: number) => targets[column] === null && !possibleInstruments.has(column)

  meanings.forEach((meaning, column) => {
    if (meaning?.kind === 'target') give(column, meaning.target)
    if (meaning?.kind !== 'tuning') return
    const [only, ...others] = meaning.instruments
    if (only && others.length === 0) give(column, tuningTarget(only))
    else possibleInstruments.set(column, meaning.instruments)
  })

  columns.forEach((column, index) => {
    if (!isOpen(index)) return
    const target = targetOfValues(column)
    if (target === 'tuning') possibleInstruments.set(index, INSTRUMENTS)
    else if (target) give(index, target)
  })

  if (!targets.includes('title')) {
    const titleColumn = findTitleColumn(columns, isOpen)
    if (titleColumn >= 0) targets[titleColumn] = 'title'
  }

  const fittingInstruments = new Map<number, readonly Instrument[]>()
  columns.forEach(({ values }, index) => {
    const possible = possibleInstruments.get(index)
    if (!possible || values.length === 0) return
    if (values.every(namesInstruments)) {
      targets[index] = 'tunings'
      return
    }
    const texts = values.map(({ text }) => text)
    const fitting = findFittingInstruments(texts, possible)
    fittingInstruments.set(index, fitting)
    const instrument = chooseInstrument(fitting, played)
    const target = instrument && tuningTarget(instrument)
    targets[index] = target && !targets.includes(target) ? target : 'choose_instrument'
  })

  return targets.map((target, index) => ({
    target: target ?? 'dont_import',
    fittingInstruments: fittingInstruments.get(index) ?? [],
  }))
}

/**
 * Give one column the target that the person chose. Another column that has it is no longer
 * imported, unless several columns can share the target.
 */
export function changeColumnTarget(
  choices: readonly ColumnChoice[],
  column: number,
  target: ColumnTarget,
): ColumnChoice[] {
  return choices.map((choice, index) => {
    if (index === column) return { ...choice, target }
    const losesTarget = choice.target === target && !isSharedTarget(target)
    return losesTarget ? { ...choice, target: 'dont_import' } : choice
  })
}

/** A tune and the row that it was read from. */
export interface RowTune {
  row: TableRow
  tune: FoundTune
}

interface TableOptions {
  /** Settles which banjo a tuning such as `Banjo: capo 2` is for. */
  played: ReadonlySet<Instrument>
  date1904: boolean
}

/** Read each row into a tune, with what each column was chosen to hold. No title, no tunes. */
export function tunesFromTable(
  rows: Rows,
  choices: readonly ColumnChoice[],
  headerRow: number | null,
  options: TableOptions,
): FoundTune[] {
  return rowTunesFromTable(rows, choices, headerRow, options).map(({ tune }) => tune)
}

/**
 * Read the tunes of a table, each with its row, to show the row's other values beside it. With a
 * `limit`, the rows after that many tunes are not read, which is slow for a large table.
 */
export function rowTunesFromTable(
  rows: Rows,
  choices: readonly ColumnChoice[],
  headerRow: number | null,
  options: TableOptions,
  limit = Infinity,
): RowTune[] {
  if (!choices.some(({ target }) => target === 'title')) return []
  const tuneRows = rowsBelowNames(readRows(rows), headerRow)
  const columns = choices.flatMap(({ target }, index): ImportedColumn[] =>
    isImported(target)
      ? [
          {
            index,
            target,
            dateOrder: target === 'learned_on' ? dateOrderOf(tuneRows, index) : null,
          },
        ]
      : [],
  )
  const read: RowTune[] = []
  for (const row of tuneRows) {
    if (read.length === limit) break
    const tune = readRowTune(rows[row.index] ?? [], columns, options)
    if (tune) read.push({ row, tune })
  }
  return read
}

function dateOrderOf(rows: readonly TableRow[], column: number) {
  return findDateOrder(rows.map((row) => cellAt(row, column).text))
}
