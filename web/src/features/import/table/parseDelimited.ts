import { readHeading } from '../list/headings'
import { listLines, readListLine } from '../list/listLine'
import { isMarker } from '../list/markers'
import { isWhitespace } from '../list/characters'
import { CellCounter, refuseLongText } from '../readLimits'
import { findHeaderRow } from './columns'

/** `file` is a CSV or TSV file, which is always a table. `paste` is any other text. */
export type DelimitedSource = 'file' | 'paste'

// The first of these wins when two give the same number of rows with several cells.
const FILE_SEPARATORS = ['\t', ';', ',']
// Commas and semicolons are ordinary text in a pasted list.
const PASTE_SEPARATOR = '\t'

const BYTE_ORDER_MARK = '\ufeff'

interface QuotedCell {
  /** The text between the quotes. */
  start: number
  close: number
  /** After the closing quote and the spaces that follow it. */
  end: number
}

function lineBreakLength(text: string, index: number): number {
  if (text[index] === '\r') return text[index + 1] === '\n' ? 2 : 1
  return text[index] === '\n' ? 1 : 0
}

function skipSpaces(text: string, from: number): number {
  let index = from
  while (text[index] === ' ') index += 1
  return index
}

/** Read the quoted cell that starts at `from`, or return null when the cell is ordinary text. */
function readQuotedCell(text: string, from: number, separator: string | null): QuotedCell | null {
  const open = skipSpaces(text, from)
  if (text[open] !== '"') return null
  let close = text.indexOf('"', open + 1)
  while (close >= 0 && text[close + 1] === '"') close = text.indexOf('"', close + 2)
  if (close < 0) return null

  const end = skipSpaces(text, close + 1)
  const endsCell = end === text.length || text[end] === separator || lineBreakLength(text, end) > 0
  if (!endsCell) return null
  return { start: open + 1, close, end }
}

interface CellReader {
  /** Take the cell between two places of the text. */
  cell: (start: number, end: number, isQuoted: boolean) => void
  rowEnd: () => void
}

/** Go through the cells of a text. With no separator, each row has one cell. */
function readCells(text: string, separator: string | null, { cell, rowEnd }: CellReader): void {
  let index = 0
  let isInRow = false
  while (index < text.length || isInRow) {
    const quoted = readQuotedCell(text, index, separator)
    let end = quoted?.end ?? index
    if (quoted) {
      cell(quoted.start, quoted.close, true)
    } else {
      while (end < text.length && text[end] !== separator && lineBreakLength(text, end) === 0) {
        end += 1
      }
      cell(index, end, false)
    }

    isInRow = end < text.length && text[end] === separator
    if (isInRow) {
      index = end + 1
    } else {
      rowEnd()
      index = end + lineBreakLength(text, end)
    }
  }
}

function cellValue(text: string, start: number, end: number, isQuoted: boolean): string {
  const value = text.slice(start, end)
  return isQuoted ? value.replaceAll('""', '"').replace(/\r\n?/g, '\n') : value
}

// One row stands for all blank lines, so a long run of them takes little memory.
const EMPTY_ROW: string[] = []

/** Cut a text into rows, each up to its last cell that is not empty, and stop at the limits. */
function cutCells(text: string, separator: string | null): string[][] {
  const counter = new CellCounter('text')
  const rows: string[][] = []
  let row: string[] = []
  let emptyCells = 0
  let emptyRows = 0
  readCells(text, separator, {
    cell: (start, end, isQuoted) => {
      if (start === end) {
        emptyCells += 1
        return
      }
      const value = cellValue(text, start, end, isQuoted)
      refuseLongText(value, 'text')
      counter.add(emptyCells + 1, value.length)
      for (; emptyCells > 0; emptyCells -= 1) row.push('')
      row.push(value)
    },
    rowEnd: () => {
      emptyCells = 0
      if (row.length === 0) {
        emptyRows += 1
        return
      }
      for (; emptyRows > 0; emptyRows -= 1) rows.push(EMPTY_ROW)
      rows.push(row)
      row = []
    },
  })
  return rows
}

interface SeparatorFit {
  /** The number of rows with several cells, or 0 when the separator does not fit the text. */
  rowsWithCells: number
  /** The first row with text has several cells. */
  cutsFirstRow: boolean
  hasRowOfFilledCells: boolean
}

/** Count what a separator gives, with no row built. */
function fitOf(text: string, separator: string): SeparatorFit {
  let filledRows = 0
  let rowsWithCells = 0
  let cutsFirstRow = false
  let hasRowOfFilledCells = false
  let cells = 0
  let filledCells = 0
  let hasText = false
  readCells(text, separator, {
    cell: (start, end, isQuoted) => {
      cells += 1
      if (hasText && hasRowOfFilledCells) return
      let at = start
      while (at < end && isWhitespace(text[at])) at += 1
      if (at === end) return
      hasText = true
      if (!hasRowOfFilledCells && isFilled(cellValue(text, at, end, isQuoted))) filledCells += 1
    },
    rowEnd: () => {
      if (hasText && filledRows === 0) cutsFirstRow = cells > 1
      if (hasText) filledRows += 1
      if (hasText && cells > 1) rowsWithCells += 1
      if (filledCells > 1) hasRowOfFilledCells = true
      cells = 0
      filledCells = 0
      hasText = false
    },
  })
  return {
    rowsWithCells: rowsWithCells * 2 > filledRows ? rowsWithCells : 0,
    cutsFirstRow,
    hasRowOfFilledCells,
  }
}

function parseFile(text: string): string[][] {
  const fits = FILE_SEPARATORS.filter((separator) => text.includes(separator))
    .map((separator) => ({ separator, ...fitOf(text, separator) }))
    .filter(({ rowsWithCells }) => rowsWithCells > 0)
  // A quoted note can hold many semicolons and line breaks, but the names of the columns seldom do.
  const cutFirstRow = fits.filter(({ cutsFirstRow }) => cutsFirstRow)
  const [best] = (cutFirstRow.length > 0 ? cutFirstRow : fits).sort(
    (a, b) => b.rowsWithCells - a.rowsWithCells,
  )
  return cutCells(text, best?.separator ?? null)
}

function isFilled(cell: string): boolean {
  const text = cell.trim()
  return text !== '' && !isMarker(text)
}

function hasSeveralFilledCells(row: readonly string[]): boolean {
  return row.filter(isFilled).length > 1
}

/** True for a row that is one heading of a list, such as `Key of G:`. */
function isHeadingRow(row: readonly string[]): boolean {
  const [cell, ...others] = row.filter(isFilled)
  if (cell === undefined || others.length > 0) return false
  const [line, ...moreLines] = listLines(cell)
  return (
    line !== undefined && moreLines.length === 0 && readHeading(readListLine(line).text) !== null
  )
}

function parsePaste(text: string): string[][] | null {
  const { rowsWithCells, hasRowOfFilledCells } = fitOf(text, PASTE_SEPARATOR)
  // Any other text is a list, which has no limit on its cells.
  if (rowsWithCells === 0 || !hasRowOfFilledCells) return null
  const rows = cutCells(text, PASTE_SEPARATOR)
  if (rows.some(isHeadingRow)) {
    const headerRow = findHeaderRow(rows, false)
    if (headerRow === null || !hasSeveralFilledCells(rows[headerRow] ?? [])) return null
  }
  return rows
}

/**
 * Cut a text into rows of cells, or return null for a pasted text that is not a table. Empty
 * cells at the end of a row, and blank lines at the end of the text, are left out.
 *
 * @throws ImportReadError when the table is too large.
 */
export function parseDelimited(text: string, from: 'file'): string[][]
export function parseDelimited(text: string, from: DelimitedSource): string[][] | null
export function parseDelimited(text: string, from: DelimitedSource): string[][] | null {
  const content = text.startsWith(BYTE_ORDER_MARK) ? text.slice(1) : text
  return from === 'file' ? parseFile(content) : parsePaste(content)
}
