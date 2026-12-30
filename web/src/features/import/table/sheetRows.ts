import { ImportReadError } from '../importReadError'
import { childNamed, childrenNamed } from './workbookXml'
import { MOST_CELLS, MOST_COLUMNS, refuseLongText, type CellCounter } from '../readLimits'
import { replaceUnstorableCharacters } from '../replaceUnstorableCharacters'
import { readDate } from './dates'
import { numberText } from './numberText'
import { lowerAscii } from '../list/characters'

const LETTERS_IN_ALPHABET = 26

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
  // XML cannot hold a character that the server refuses, so only an escape gives one. Two escapes
  // can make one emoji, so all of them are read first.
  return replaceUnstorableCharacters(
    (element.textContent ?? '')
      .replace(ESCAPED_CHARACTER, (_, code: string) => String.fromCharCode(parseInt(code, 16)))
      .replace(/\r\n?/g, '\n'),
  )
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

const SHARED_STRING_TAG = /<(?:[^\s<>/:]+:)?si[\s/>]/g

/**
 * Refuse a list of shared strings that is too long, before it is parsed.
 *
 * @throws ImportReadError when there are more than the cells can use.
 */
export function refuseManySharedStrings(xml: string): void {
  let count = 0
  SHARED_STRING_TAG.lastIndex = 0
  while (SHARED_STRING_TAG.test(xml)) {
    count += 1
    if (count > MOST_CELLS) throw new ImportReadError('workbook', 'too_large')
  }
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

/** What the cells of a workbook need to be read as Excel shows them. */
export interface CellSettings {
  sharedStrings: readonly string[]
  /** The numbers of the styles that show a date. */
  dateStyles: ReadonlySet<string>
  /** True when the workbook counts the days of its dates from 1904. */
  date1904: boolean
}

function readNumber(written: string, style: string | null, settings: CellSettings): string {
  const value = NUMBER.test(written) ? Number(written) : NaN
  const text = Number.isFinite(value) ? numberText(value) : written
  if (style === null || !settings.dateStyles.has(style)) return text
  return readDate(text, null, settings.date1904) ?? text
}

function readSharedString(written: string, sharedStrings: readonly string[]): string {
  const text = STRING_NUMBER.test(written) ? sharedStrings[Number(written)] : undefined
  if (text === undefined) throw new ImportReadError('workbook', 'not_a_workbook')
  return text
}

function readCellText(cell: Element, settings: CellSettings): string {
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
      return readNumber(written, cell.getAttribute('s'), settings)
    case 's':
      return readSharedString(written, settings.sharedStrings)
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

/**
 * Read the rows of a tab that hold any text, each up to its last cell with text. Each cell is
 * counted when it is read, with the empty cells before it, so a file with too many never fills the
 * memory. Several cells can name one place: the last one stays, and each one counts.
 */
export function readSheetRows(
  root: Element,
  settings: CellSettings,
  counter: CellCounter,
): SheetRows {
  const sheet: SheetRows = { rows: [], cellCount: 0, characterCount: 0 }
  const count = (cells: number, characters: number) => {
    counter.add(cells, characters)
    sheet.cellCount += cells
    sheet.characterCount += characters
  }

  const readRow = (row: Element): string[] => {
    const texts: string[] = []
    let column = -1
    for (let cell = row.firstElementChild; cell; cell = cell.nextElementSibling) {
      if (cell.localName !== 'c') continue
      column = columnOf(cell.getAttribute('r')) ?? column + 1
      if (column >= MOST_COLUMNS) continue
      const text = readCellText(cell, settings)
      if (text.trim() === '') continue
      refuseLongText(text, 'workbook')
      const isReplaced = (texts[column] ?? '') !== ''
      count(isReplaced ? 1 : Math.max(0, column + 1 - texts.length), text.length)
      while (texts.length < column) texts.push('')
      texts[column] = text
    }
    return texts
  }

  const sheetData = childNamed(root, 'sheetData')
  for (let row = sheetData?.firstElementChild; row; row = row.nextElementSibling) {
    if (row.localName !== 'row') continue
    const texts = readRow(row)
    if (texts.length > 0) sheet.rows.push(texts)
  }
  return sheet
}
