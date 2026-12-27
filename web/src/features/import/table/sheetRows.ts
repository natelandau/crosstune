import { WorkbookError } from './workbook'
import { childNamed, childrenNamed } from './workbookXml'
import { numberText } from './numberText'
import { lowerAscii } from '../list/characters'

// Column IV, the last one of an old Excel sheet. A sheet has no useful cells past it.
const MOST_COLUMNS = 256
const LETTERS_IN_ALPHABET = 26

// A small file can hold far more than the memory does, because its cells can share one long text
// and a cell far to the right needs empty cells before it.
const MOST_CELLS = 1_000_000
const MOST_CHARACTERS = 20_000_000

// The most that Google Sheets allows. One cell full of Markdown marks takes far more memory to
// read than the same text in many cells.
const MOST_CELL_CHARACTERS = 50_000

const TRUTH_TEXTS: ReadonlyMap<string, string> = new Map([
  ['1', 'TRUE'],
  ['true', 'TRUE'],
  ['0', 'FALSE'],
  ['false', 'FALSE'],
])

const COLUMN_LETTERS = /^[A-Z]+/i
const NUMBER = /^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?$/i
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
  // Many cells can use one long blank text, so it is found blank once, here.
  return childrenNamed(root, 'si').map((string) => {
    const text = readString(string)
    return text.trim() === '' ? '' : text
  })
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
  const value = NUMBER.test(written) ? Number(written) : NaN
  return Number.isFinite(value) ? numberText(value) : written
}

function readSharedString(written: string, sharedStrings: readonly string[]): string {
  const text = STRING_NUMBER.test(written) ? sharedStrings[Number(written)] : undefined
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
  if (!value) return ''
  if (kind === 'str') return readText(value)
  const written = (value.textContent ?? '').trim()
  if (written === '') return ''
  switch (kind) {
    case 'n':
      return readNumber(written)
    case 's':
      return readSharedString(written, sharedStrings)
    case 'b':
      return TRUTH_TEXTS.get(lowerAscii(written)) ?? ''
    case 'd':
      return written.split('T', 1)[0] ?? ''
    default:
      return ''
  }
}

/** The rows of one part, with what they count toward the limits of the workbook. */
export interface SheetRows {
  rows: string[][]
  cellCount: number
  characterCount: number
}

/** Counts the cells and the text of every tab, and refuses a workbook with too much of either. */
export class CellCounter {
  #cells = 0
  #characters = 0

  add(cells: number, characters: number): void {
    this.#cells += cells
    this.#characters += characters
    if (this.#cells > MOST_CELLS || this.#characters > MOST_CHARACTERS) {
      throw new WorkbookError('too_large')
    }
  }
}

/** The text of each cell of a row that has any, by its column. */
function readFilledCells(row: Element, sharedStrings: readonly string[]): Map<number, string> {
  const filled = new Map<number, string>()
  let column = -1
  for (let cell = row.firstElementChild; cell; cell = cell.nextElementSibling) {
    if (cell.localName !== 'c') continue
    column = columnOf(cell.getAttribute('r')) ?? column + 1
    if (column >= MOST_COLUMNS) continue
    const text = readCellText(cell, sharedStrings)
    if (text.trim() === '') continue
    if (text.length > MOST_CELL_CHARACTERS) throw new WorkbookError('too_large')
    filled.set(column, text)
  }
  return filled
}

/**
 * Read the rows of a tab that hold any text, each up to its last cell with text. Each row is
 * counted before it is built, so a file with too many cells never fills the memory.
 */
export function readSheetRows(
  root: Element,
  sharedStrings: readonly string[],
  counter: CellCounter,
): SheetRows {
  const sheet: SheetRows = { rows: [], cellCount: 0, characterCount: 0 }
  const sheetData = childNamed(root, 'sheetData')
  for (let row = sheetData?.firstElementChild; row; row = row.nextElementSibling) {
    if (row.localName !== 'row') continue
    const filled = readFilledCells(row, sharedStrings)
    if (filled.size === 0) continue
    const length = Math.max(...filled.keys()) + 1
    let characters = 0
    for (const text of filled.values()) characters += text.length
    counter.add(length, characters)
    sheet.cellCount += length
    sheet.characterCount += characters
    sheet.rows.push(Array.from({ length }, (_, column) => filled.get(column) ?? ''))
  }
  return sheet
}
