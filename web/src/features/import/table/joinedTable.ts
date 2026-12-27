import type { CellCounter } from '../readLimits'
import { cellAt, isEmptyCell, readRows, type Cell, type TableRow } from './cells'
import {
  isKnownName,
  isWords,
  namedColumn,
  readColumns,
  readKnownNames,
  repeatsNamesTest,
  type NamedColumn,
  type NameMeaning,
} from './columnNames'

/** A column of the joined table. It counts its values, so no later table reads them again. */
class JoinedColumn implements NamedColumn {
  readonly name: string
  #valueCount = 0
  #wordsCount = 0

  constructor(name: string) {
    this.name = name
  }

  readonly holdsWords = () => this.#wordsCount * 2 > this.#valueCount

  count(value: Cell): void {
    this.#valueCount += 1
    if (isWords(value)) this.#wordsCount += 1
  }
}

function isSameMeaning(a: NameMeaning, b: NameMeaning): boolean {
  if (a.kind === 'target') return b.kind === 'target' && a.target === b.target
  return b.kind === 'tuning' && a.instruments.join() === b.instruments.join()
}

/** Several tables as one, each value under the first column that holds the same. */
export class JoinedTable {
  /** The names, then the rows of every table. */
  readonly rows: string[][] = []
  readonly #names: string[] = []
  readonly #nameCells: Cell[] = []
  readonly #columns: JoinedColumn[] = []
  readonly #columnsByName = new Map<string, number[]>()
  /** The rows that repeat the names so far, which count as values once a later name is added. */
  #repeats: TableRow[] = []
  readonly #counter: CellCounter
  /** The names that are counted: those up to the last with text. */
  #countedNames = 0

  constructor(counter: CellCounter) {
    this.#counter = counter
  }

  /**
   * Add a table whose first row holds its names. No row is made longer than its last text.
   *
   * @throws ImportReadError when the joined table is too large.
   */
  add(table: readonly (readonly string[])[]): void {
    if (this.rows.length === 0) this.rows.push(this.#names)
    const read = readRows(table)
    const places = this.#placeColumns(table, read)

    const repeatsNames = repeatsNamesTest(this.#nameCells)
    for (const { index, cells } of read) {
      if (index === 0) continue
      const placed: Cell[] = []
      cells.forEach((cell, column) => {
        placed[places[column] ?? column] = cell
      })
      const row = { index, cells: placed }
      if (repeatsNames(row)) this.#repeats.push(row)
      else this.#countValues(row)
    }

    for (const row of table.slice(1)) {
      let length = 0
      let characters = 0
      row.forEach((text, column) => {
        if (text === '') return
        length = Math.max(length, (places[column] ?? column) + 1)
        characters += text.length
      })
      this.#counter.add(length, characters)
      const texts = Array.from({ length }, () => '')
      row.forEach((text, column) => {
        if (text !== '') texts[places[column] ?? column] = text
      })
      this.rows.push(texts)
    }
  }

  /** Find the joined column of each column of a table, and add a new one for each with none. */
  #placeColumns(table: readonly (readonly string[])[], read: readonly TableRow[]): number[] {
    const width = table.reduce((widest, row) => Math.max(widest, row.length), 0)
    const columns = readColumns(read, 0, width)
    const places: (number | undefined)[] = Array.from({ length: width })
    const taken = new Set<number>()
    const place = (column: number, joinedColumn: number | undefined) => {
      if (joinedColumn === undefined) return
      places[column] = joinedColumn
      taken.add(joinedColumn)
    }

    const usesOfName = new Map<string, number>()
    columns.forEach(({ name }, column) => {
      if (name === '') return
      const uses = usesOfName.get(name) ?? 0
      usesOfName.set(name, uses + 1)
      place(column, this.#columnsByName.get(name)?.[uses])
    })

    if (columns.some(({ name }, column) => places[column] === undefined && isKnownName(name))) {
      const joinedMeanings = readKnownNames(this.#columns)
      readKnownNames(columns.map(namedColumn)).forEach((meaning, column) => {
        if (!meaning || places[column] !== undefined) return
        const found = joinedMeanings.findIndex(
          (other, index) => other && !taken.has(index) && isSameMeaning(meaning, other),
        )
        if (found >= 0) place(column, found)
      })
    }

    const names = read.find(({ index }) => index === 0) ?? { index: 0, cells: [] }
    return columns.map(
      ({ name }, column) =>
        places[column] ?? this.#addColumn(name, table[0]?.[column] ?? '', cellAt(names, column)),
    )
  }

  #addColumn(name: string, text: string, nameCell: Cell): number {
    const place = this.#columns.length
    if (text !== '') {
      this.#counter.add(place + 1 - this.#countedNames, text.length)
      this.#countedNames = place + 1
    }
    this.#columns.push(new JoinedColumn(name))
    this.#names.push(text)
    this.#nameCells.push(nameCell)
    if (name !== '') {
      const places = this.#columnsByName.get(name)
      if (places) places.push(place)
      else this.#columnsByName.set(name, [place])
    }
    if (!isEmptyCell(nameCell)) {
      for (const row of this.#repeats) this.#countValues(row)
      this.#repeats = []
    }
    return place
  }

  #countValues({ cells }: TableRow): void {
    cells.forEach((cell, column) => {
      if (!isEmptyCell(cell)) this.#columns[column]?.count(cell)
    })
  }
}
