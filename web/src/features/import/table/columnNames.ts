import { INSTRUMENTS, type Instrument } from '../../../api/vocabulary'
import { foldText } from '../../../text/fold'
import { tuningOfInstrument } from '../list/tunings'
import { cellAt, isEmptyCell, type Cell, type TableRow } from './cells'
import type { PlainTarget } from './targets'

/** What a column's name says that the column holds. */
export type NameMeaning =
  | { kind: 'target'; target: PlainTarget }
  | { kind: 'tuning'; instruments: readonly Instrument[]; isInstrumentAlone: boolean }

export interface TableColumn {
  /** The column's name, folded for comparison, or empty when it has none. */
  name: string
  /** The cells below the name that are not empty. */
  values: readonly Cell[]
}

const NAMES: Readonly<Partial<Record<PlainTarget, readonly string[]>>> = {
  title: [
    'title',
    'titles',
    'tune',
    'tunes',
    'tune name',
    'tune title',
    'name',
    'name of tune',
    'name of the tune',
    'song',
    'songs',
    'song name',
    'song title',
    'track',
    'track name',
    'track title',
  ],
  alternate_titles: [
    'also known as',
    'aka',
    'a k a',
    'alternate title',
    'alternate titles',
    'alternate name',
    'alternate names',
    'alternative title',
    'alternative titles',
    'other name',
    'other names',
    'other title',
    'other titles',
  ],
  status: ['status', 'learning status', 'progress'],
  key: ['key', 'keys', 'tune key'],
  modes: ['mode', 'modes'],
  genre: ['genre', 'style'],
  tune_type: ['type', 'tune type', 'rhythm'],
  time_signature: ['time signature', 'time sig', 'meter'],
  part_structure: ['parts', 'part structure', 'structure', 'form'],
  composer_names: ['composer', 'composers', 'composed by', 'written by'],
  learned_from_names: ['learned from', 'got it from', 'got from', 'source', 'sources', 'from'],
  learned_on: ['learned on', 'date learned', 'learned date', 'when learned'],
  notes: ['note', 'notes', 'comment', 'comments', 'remarks'],
  links: ['link', 'links', 'url', 'urls'],
}

const TARGET_OF_NAME: ReadonlyMap<string, PlainTarget> = new Map(
  Object.entries(NAMES).flatMap(([target, names]) =>
    names.map((name) => [name, target as PlainTarget] as const),
  ),
)

const BANJOS: readonly Instrument[] = ['five_string_banjo', 'tenor_banjo']

const INSTRUMENTS_OF_WORD: ReadonlyMap<string, readonly Instrument[]> = new Map([
  ['violin', ['violin']],
  ['fiddle', ['violin']],
  ['5 string banjo', ['five_string_banjo']],
  ['five string banjo', ['five_string_banjo']],
  ['tenor banjo', ['tenor_banjo']],
  ['banjo', BANJOS],
  ['guitar', ['guitar']],
  ['mandolin', ['mandolin']],
  ['bouzouki', ['bouzouki']],
  ['mountain dulcimer', ['mountain_dulcimer']],
  ['lap dulcimer', ['mountain_dulcimer']],
  ['dulcimer', ['mountain_dulcimer']],
])

const TUNING_NAME = /^(?:(?<before>.+) tunings?|tunings?(?: for)? (?<after>.+)|(?<alone>.+))$/

const NOT_LETTERS_OR_NUMBERS = /[^\p{L}\p{N}]+/gu
const TWO_LETTERS = /\p{L}\p{L}/u

/** The cell's text as a column name to compare, or empty when it holds no letter or number. */
export function columnName({ text }: Cell): string {
  return foldText(text).replace(NOT_LETTERS_OR_NUMBERS, ' ').trim()
}

/** True when the test passes for more than half of the values, and so never for no values. */
export function isMoreThanHalf<T>(values: readonly T[], test: (value: T) => boolean): boolean {
  return values.filter(test).length * 2 > values.length
}

export function isOnlyLinks({ text, urls }: Cell): boolean {
  return text === '' && urls.length > 0
}

/** What a name says with no look at the values or the names beside it. */
function readColumnName(name: string): NameMeaning | null {
  const target = TARGET_OF_NAME.get(name)
  if (target) return { kind: 'target', target }
  if (name === 'tuning' || name === 'tunings') {
    return { kind: 'tuning', instruments: INSTRUMENTS, isInstrumentAlone: false }
  }
  const { before, after, alone } = TUNING_NAME.exec(name)?.groups ?? {}
  const instruments = INSTRUMENTS_OF_WORD.get(before ?? after ?? alone ?? '')
  return instruments
    ? { kind: 'tuning', instruments, isInstrumentAlone: alone !== undefined }
    : null
}

/** True for a name that means the title when nothing else in the table is one. */
export function canNameTitle(name: string): boolean {
  return TARGET_OF_NAME.get(name) === 'title'
}

/** True for a name that is only an instrument, such as `Banjo`. */
export function isInstrumentName(name: string): boolean {
  const meaning = readColumnName(name)
  return meaning?.kind === 'tuning' && meaning.isInstrumentAlone
}

/** True for any known name. An instrument alone is one only by the values of its column. */
export function isKnownName(name: string): boolean {
  return readColumnName(name) !== null && !isInstrumentName(name)
}

/**
 * Read what each column's name means beside the other names. `name`, `track`, and `song` can also
 * hold people, numbers, or a type of tune. An instrument alone, such as `Banjo`, is no known name.
 */
export function readKnownNames(columns: readonly TableColumn[]): (NameMeaning | null)[] {
  const hasTitleNameOtherThan = (...names: string[]) =>
    columns.some(({ name }) => canNameTitle(name) && !names.includes(name))
  const songIsTitle = !hasTitleNameOtherThan('name', 'track', 'song')
  const trackCanBeTitle = !hasTitleNameOtherThan('name', 'track')
  const trackIsTitle = ({ values }: TableColumn) =>
    trackCanBeTitle && isMoreThanHalf(values, ({ text }) => TWO_LETTERS.test(text))
  const nameIsTitle =
    trackCanBeTitle && !columns.some((column) => column.name === 'track' && trackIsTitle(column))

  return columns.map((column) => {
    const { name } = column
    const isUnknown =
      !isKnownName(name) ||
      (name === 'song' && !songIsTitle) ||
      (name === 'track' && !trackIsTitle(column)) ||
      (name === 'name' && !nameIsTitle)
    return isUnknown ? null : readColumnName(name)
  })
}

/**
 * Read what each column's name means beside the other names and the values. `source` can hold
 * links, and an instrument alone means its tuning when the column holds tunings.
 */
export function readColumnNames(columns: readonly TableColumn[]): (NameMeaning | null)[] {
  return readKnownNames(columns).map((known, index) => {
    const { name = '', values = [] } = columns[index] ?? {}
    if ((name === 'source' || name === 'sources') && isMoreThanHalf(values, isOnlyLinks)) {
      return { kind: 'target', target: 'links' }
    }
    const meaning = readColumnName(name)
    if (meaning?.kind !== 'tuning' || !meaning.isInstrumentAlone) return known
    const isTuning = ({ text }: Cell) =>
      meaning.instruments.some((instrument) => tuningOfInstrument(text, instrument) !== null)
    return isMoreThanHalf(values, isTuning) ? meaning : null
  })
}

/** True when a row below the names repeats them, as a long sheet does on every page. */
function repeatsNames(row: TableRow, names: TableRow): boolean {
  const width = Math.max(row.cells.length, names.cells.length)
  for (let column = 0; column < width; column += 1) {
    const cell = cellAt(row, column)
    const name = cellAt(names, column)
    if (cell.urls.length !== name.urls.length) return false
    if (cell.urls.some((url) => !name.urls.includes(url))) return false
    if (foldText(cell.text) !== foldText(name.text)) return false
  }
  return true
}

/** The rows that can give a tune: those below the names that do not repeat them. */
export function rowsBelowNames(rows: readonly TableRow[], headerRow: number | null): TableRow[] {
  if (headerRow === null) return [...rows]
  const below = rows.filter(({ index }) => index > headerRow)
  const names = rows.find(({ index }) => index === headerRow)
  // With one name, a tune can have the same title as its column.
  if (!names || names.cells.filter((cell) => !isEmptyCell(cell)).length < 2) return below
  return below.filter((row) => !repeatsNames(row, names))
}

/** The name and the values of each of the first `count` columns. */
export function readColumns(
  rows: readonly TableRow[],
  headerRow: number | null,
  count: number,
): TableColumn[] {
  const names = rows.find(({ index }) => index === headerRow)
  const values = Array.from({ length: count }, (): Cell[] => [])
  for (const row of rowsBelowNames(rows, headerRow)) {
    row.cells.forEach((cell, column) => {
      if (!isEmptyCell(cell)) values[column]?.push(cell)
    })
  }
  return values.map((cells, column) => ({
    name: names ? columnName(cellAt(names, column)) : '',
    values: cells,
  }))
}
