import { readHeading } from '../list/headings'
import { listLines, readListLine } from '../list/listLine'
import { isMarker } from '../list/markers'
import { findHeaderRow } from './columns'

/** `file` is a CSV or TSV file, which is always a table. `paste` is any other text. */
export type DelimitedSource = 'file' | 'paste'

// The first of these wins when two give the same number of rows with several cells.
const FILE_SEPARATORS = ['\t', ';', ',']
// Commas and semicolons are ordinary text in a pasted list.
const PASTE_SEPARATOR = '\t'

const BYTE_ORDER_MARK = '\ufeff'

interface QuotedCell {
  value: string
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
  const value = text
    .slice(open + 1, close)
    .replaceAll('""', '"')
    .replace(/\r\n?/g, '\n')
  return { value, end }
}

/** Cut a text into rows of cells. With no separator, each row has one cell. */
function cutCells(text: string, separator: string | null): string[][] {
  const rows: string[][] = []
  let row: string[] = []
  let index = 0
  while (index < text.length || row.length > 0) {
    const quoted = readQuotedCell(text, index, separator)
    let end = quoted?.end ?? index
    if (!quoted) {
      while (end < text.length && text[end] !== separator && lineBreakLength(text, end) === 0) {
        end += 1
      }
    }
    row.push(quoted?.value ?? text.slice(index, end))

    if (end < text.length && text[end] === separator) {
      index = end + 1
      continue
    }
    rows.push(row)
    row = []
    index = end + lineBreakLength(text, end)
  }
  return rows
}

/** The number of rows with several cells, or 0 when the separator does not fit the text. */
function countRowsWithCells(rows: readonly string[][]): number {
  const filled = rows.filter((row) => row.some((cell) => cell.trim() !== ''))
  const withCells = filled.filter((row) => row.length > 1).length
  return withCells * 2 > filled.length ? withCells : 0
}

function parseFile(text: string): string[][] {
  let best: string[][] | null = null
  let mostRows = 0
  for (const separator of FILE_SEPARATORS) {
    if (!text.includes(separator)) continue
    const rows = cutCells(text, separator)
    const count = countRowsWithCells(rows)
    if (count > mostRows) {
      best = rows
      mostRows = count
    }
  }
  return best ?? cutCells(text, null)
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
  const rows = cutCells(text, PASTE_SEPARATOR)
  if (countRowsWithCells(rows) === 0 || !rows.some(hasSeveralFilledCells)) return null
  if (rows.some(isHeadingRow)) {
    const headerRow = findHeaderRow(rows, false)
    if (headerRow === null || !hasSeveralFilledCells(rows[headerRow] ?? [])) return null
  }
  return rows
}

/** Cut a text into rows of cells, or return null for a pasted text that is not a table. */
export function parseDelimited(text: string, from: 'file'): string[][]
export function parseDelimited(text: string, from: DelimitedSource): string[][] | null
export function parseDelimited(text: string, from: DelimitedSource): string[][] | null {
  const content = text.startsWith(BYTE_ORDER_MARK) ? text.slice(1) : text
  return from === 'file' ? parseFile(content) : parsePaste(content)
}
