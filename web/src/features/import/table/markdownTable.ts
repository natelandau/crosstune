import type { FoundTune } from '../foundTune'
import { readList } from '../readList'
import { readRows } from './cells'
import {
  isKnownName,
  readKnownNames,
  readColumns,
  type NameMeaning,
  type TableColumn,
} from './columnNames'

export interface MarkdownTable {
  /** The rows of every table in the text, joined by their column names. */
  rows: string[][]
  /** The tunes of the lines outside the tables, which follow the tunes of the table. */
  otherTunes: FoundTune[]
}

const DIVIDER_CELL = /^:?-+:?$/

/** Cut a line at each `|`, and turn each `\|` into a `|` in its cell. */
function cutLine(line: string): string[] {
  const start = line.startsWith('|') ? 1 : 0
  const endsWithBar = line.length > start && line.endsWith('|') && !line.endsWith('\\|')
  const parts = line.slice(start, endsWithBar ? -1 : undefined).split('|')
  const cells: string[] = []
  let cell = ''
  parts.forEach((part, index) => {
    if (part.endsWith('\\') && index < parts.length - 1) {
      cell += `${part.slice(0, -1)}|`
      return
    }
    cells.push((cell + part).trim())
    cell = ''
  })
  return cells
}

function isDivider(line: string, cellCount: number): boolean {
  if (!line.includes('|')) return false
  const cells = cutLine(line)
  return cells.length === cellCount && cells.every((cell) => DIVIDER_CELL.test(cell))
}

/** The names and values of a table whose first row holds its names, empty columns included. */
function columnsOf(rows: readonly (readonly string[])[]): TableColumn[] {
  const width = rows.reduce((widest, row) => Math.max(widest, row.length), 0)
  return readColumns(readRows(rows), 0, width)
}

function isSameMeaning(a: NameMeaning, b: NameMeaning): boolean {
  if (a.kind === 'target') return b.kind === 'target' && a.target === b.target
  return b.kind === 'tuning' && a.instruments.join() === b.instruments.join()
}

/** Add the rows of a later table under the columns that hold the same, or under new ones. */
function joinTable(joined: string[][], later: readonly (readonly string[])[]): string[][] {
  const columns = columnsOf(joined)
  const laterColumns = columnsOf(later)
  /** The column of the joined table for each column of the later one. */
  const places = new Map<number, number>()
  const taken = new Set<number>()
  const place = (column: number, matches: (joinedColumn: number) => boolean) => {
    const found = columns.findIndex((_, index) => !taken.has(index) && matches(index))
    if (found < 0) return
    places.set(column, found)
    taken.add(found)
  }

  laterColumns.forEach(({ name }, column) => {
    if (name !== '') place(column, (index) => columns[index]?.name === name)
  })

  const isLeft = ({ name }: TableColumn, column: number) => !places.has(column) && isKnownName(name)
  if (laterColumns.some(isLeft)) {
    const meanings = readKnownNames(columns)
    readKnownNames(laterColumns).forEach((meaning, column) => {
      if (!meaning || places.has(column)) return
      place(column, (index) => {
        const other = meanings[index]
        return Boolean(other && isSameMeaning(meaning, other))
      })
    })
  }

  let width = columns.length
  const names = [...(joined[0] ?? [])]
  laterColumns.forEach((_, column) => {
    if (places.has(column)) return
    places.set(column, width)
    while (names.length < width) names.push('')
    names.push(later[0]?.[column] ?? '')
    width += 1
  })

  const added = later.slice(1).map((row) => {
    const cells = Array.from({ length: width }, () => '')
    row.forEach((cell, column) => {
      cells[places.get(column) ?? column] = cell
    })
    return cells
  })
  return [names, ...joined.slice(1), ...added]
}

/** Read the Markdown tables of a text as one table, or return null when it holds none. */
export function readMarkdownTable(text: string): MarkdownTable | null {
  const lines = text.split(/\r\n|\r|\n/).map((line) => line.trim())
  const otherTunes: FoundTune[] = []
  let rows: string[][] | null = null
  let outside: string[] = []
  const readOutside = () => {
    for (const tune of readList(outside.join('\n')).tunes) otherTunes.push(tune)
    outside = []
  }

  let index = 0
  while (index < lines.length) {
    const line = lines[index] ?? ''
    const names = line.includes('|') ? cutLine(line) : null
    if (!names || !isDivider(lines[index + 1] ?? '', names.length)) {
      outside.push(line)
      index += 1
      continue
    }

    readOutside()
    const table = [names]
    index += 2
    while (lines[index]?.includes('|')) {
      table.push(cutLine(lines[index] ?? ''))
      index += 1
    }
    rows = rows ? joinTable(rows, table) : table
  }
  if (!rows) return null
  readOutside()
  return { rows, otherTunes }
}
