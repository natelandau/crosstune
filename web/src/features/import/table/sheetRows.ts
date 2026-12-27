import { WorkbookError } from './workbook'
import { childNamed, childrenNamed } from './workbookXml'
import { numberText } from './numberText'

// Column IV, the last one of an old Excel sheet. A sheet has no useful cells past it.
const MOST_COLUMNS = 256
const LETTERS_IN_ALPHABET = 26

const COLUMN_LETTERS = /^[A-Z]+/i
const NUMBER = /^[+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?$/i
const STRING_NUMBER = /^\d+$/
const ESCAPED_CHARACTER = /_x([0-9a-f]{4})_/gi

function readText(element: Element): string {
  return (element.textContent ?? '')
    .replace(ESCAPED_CHARACTER, (_, code: string) => String.fromCharCode(parseInt(code, 16)))
    .replace(/\r\n?/g, '\n')
}

/** The text of a shared or an inline string, without its formats and its reading aids. */
function readString(element: Element): string {
  let text = ''
  for (let child = element.firstElementChild; child; child = child.nextElementSibling) {
    if (child.localName === 't') text += readText(child)
    if (child.localName === 'r') text += childrenNamed(child, 't').map(readText).join('')
  }
  return text
}

export function readSharedStrings(root: Element): string[] {
  return childrenNamed(root, 'si').map(readString)
}

/** The place of a cell such as `C5`, from 0, or null when it names no column. */
function columnOf(reference: string | null): number | null {
  const letters = COLUMN_LETTERS.exec(reference ?? '')?.[0].toUpperCase()
  if (letters === undefined) return null
  let column = 0
  for (const letter of letters) {
    column = column * LETTERS_IN_ALPHABET + letter.charCodeAt(0) - 'A'.charCodeAt(0) + 1
  }
  return column - 1
}

function readNumber(written: string): string {
  const text = written.trim()
  const value = NUMBER.test(text) ? Number(text) : NaN
  return Number.isFinite(value) ? numberText(value) : written
}

function readSharedString(written: string, sharedStrings: readonly string[]): string {
  const number = written.trim()
  const text = STRING_NUMBER.test(number) ? sharedStrings[Number(number)] : undefined
  if (text === undefined) throw new WorkbookError('not_a_workbook')
  return text
}

function readCellText(cell: Element, sharedStrings: readonly string[]): string {
  const kind = cell.getAttribute('t') ?? 'n'
  if (kind === 'inlineStr') {
    const string = childNamed(cell, 'is')
    return string ? readString(string) : ''
  }
  const value = childNamed(cell, 'v')
  const written = value?.textContent ?? ''
  if (!value || written === '') return ''
  switch (kind) {
    case 'n':
      return readNumber(written)
    case 's':
      return readSharedString(written, sharedStrings)
    case 'str':
      return readText(value)
    case 'b':
      return written === '1' ? 'TRUE' : written === '0' ? 'FALSE' : ''
    case 'd':
      return written.split('T', 1)[0] ?? ''
    default:
      return ''
  }
}

function readRow(row: Element, sharedStrings: readonly string[]): string[] {
  const texts: string[] = []
  let column = -1
  for (const cell of childrenNamed(row, 'c')) {
    column = columnOf(cell.getAttribute('r')) ?? column + 1
    if (column >= MOST_COLUMNS) continue
    const text = readCellText(cell, sharedStrings)
    if (text.trim() === '') continue
    while (texts.length < column) texts.push('')
    texts[column] = text
  }
  return texts
}

/** Read the rows of a tab that hold any text, each up to its last cell with text. */
export function readSheetRows(root: Element, sharedStrings: readonly string[]): string[][] {
  const sheetData = childNamed(root, 'sheetData')
  if (!sheetData) return []
  return childrenNamed(sheetData, 'row')
    .map((row) => readRow(row, sharedStrings))
    .filter((texts) => texts.length > 0)
}
