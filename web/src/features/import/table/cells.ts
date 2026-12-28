import { type LineCharacter } from '../list/lineCharacters'
import { listLines, readListLine, trimCharacters, withoutAddresses } from '../list/listLine'
import { leadingMarkersLength } from '../list/markers'
import { removeMarks } from '../list/marks'
import { readLinks } from '../list/links'

/** What a cell holds once its Markdown marks are removed and its addresses are set aside. */
export interface Cell {
  /** The text of each line of the cell that has any. */
  lines: readonly string[]
  /** The lines joined with one space. */
  text: string
  /** Each address of the cell, once. */
  urls: readonly string[]
}

/** A title can start with a list marker, such as `1.`, that is not part of it. */
type CellKind = 'title' | 'other'

const EMPTY_CELL: Cell = { lines: [], text: '', urls: [] }

// A quote before anything else is part of the text, as in the title 'Round the Horn.
const EXPORT_QUOTE = /^'(?=[=+\-@\t\r\n]|\s*\d+([/-])\d+(?:\1\d+)?\s*$)/

const HOLDS_NO_TEXT = /^[\s|,;:/–—·•&+.?*_~=-]*$/
const MAY_HOLD_MARKS_OR_ADDRESSES = /[*_~`]|:\/\//

function readLine(line: string, kind: CellKind): { text: string; characters: LineCharacter[] } {
  if (kind === 'title') return readListLine(line)
  const characters = trimCharacters(removeMarks(readLinks(line)))
  return { characters, text: withoutAddresses(characters) }
}

/**
 * Drop the `'` that an export of Crosstune puts before a cell that a spreadsheet would read as a
 * formula or a date.
 */
export function withoutExportQuote(written: string): string {
  return written.replace(EXPORT_QUOTE, '')
}

export function readCell(cell: string, kind: CellKind = 'other'): Cell {
  if (cell === '') return EMPTY_CELL
  const written = withoutExportQuote(cell)
  if (HOLDS_NO_TEXT.test(written)) return EMPTY_CELL
  const lines: string[] = []
  const urls = new Set<string>()
  for (const line of listLines(written)) {
    let text: string
    // Most cells of a large sheet are plain, and cutting each into characters is slow.
    if (MAY_HOLD_MARKS_OR_ADDRESSES.test(line)) {
      const read = readLine(line, kind)
      text = read.text
      for (const { address, markdownLink } of read.characters) {
        if (markdownLink) urls.add(markdownLink.url)
        if (address) urls.add(address.url)
      }
    } else {
      text = kind === 'title' ? line.slice(leadingMarkersLength(line)) : line
    }
    if (!HOLDS_NO_TEXT.test(text)) lines.push(text)
  }
  return lines.length === 0 && urls.size === 0
    ? EMPTY_CELL
    : { lines, text: lines.join(' '), urls: [...urls] }
}

export function isEmptyCell({ text, urls }: Cell): boolean {
  return text === '' && urls.length === 0
}

/** A row that is not empty. */
export interface TableRow {
  /** Its place in the table, empty rows counted. */
  index: number
  cells: readonly Cell[]
}

export function cellAt(row: TableRow, column: number): Cell {
  return row.cells[column] ?? EMPTY_CELL
}

const readTables = new WeakMap<readonly (readonly string[])[], readonly TableRow[]>()

/**
 * Read the cells of a table and leave out its empty rows. The first read of a large table is
 * slow, so the result is kept for as long as the table: never change the table after it.
 */
export function readRows(rows: readonly (readonly string[])[]): readonly TableRow[] {
  const known = readTables.get(rows)
  if (known) return known
  const read: TableRow[] = []
  rows.forEach((row, index) => {
    if (row.length === 0) return
    const cells = row.map((cell) => readCell(cell))
    const lastFilled = cells.findLastIndex((cell) => !isEmptyCell(cell))
    if (lastFilled >= 0) read.push({ index, cells: cells.slice(0, lastFilled + 1) })
  })
  readTables.set(rows, read)
  return read
}

/** The number of columns: as many as the longest row has cells. */
export function columnCount(rows: readonly TableRow[]): number {
  return rows.reduce((count, { cells }) => Math.max(count, cells.length), 0)
}
