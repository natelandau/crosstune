import { ImportReadError, type ReadSource } from './importReadError'

// A small source can hold far more than the memory does: cells can share one long text, and a
// cell far to the right needs empty cells before it.
export const MOST_CELLS = 1_000_000
export const MOST_CHARACTERS = 20_000_000

// Column IV, the last one of an old Excel sheet. A sheet has no useful cells past it.
export const MOST_COLUMNS = 256

// The most that Google Sheets allows. One text full of Markdown marks takes far more memory to
// read than the same marks in many texts.
export const MOST_CELL_CHARACTERS = 50_000

/** The most lines of a list, and the most tunes that it gives. One line can give many. */
export const MOST_LIST_ITEMS = 100_000

/**
 * Refuse the text of a cell, or a line of a list, that is too long to read.
 *
 * @throws ImportReadError when it is over the limit.
 */
export function refuseLongText(text: string, source: ReadSource): void {
  if (text.length > MOST_CELL_CHARACTERS) throw new ImportReadError(source, 'too_large')
}

/** Counts the lines and the tunes of a list while it is read. */
export class ListCounter {
  #lines = 0
  #tunes = 0

  /** @throws ImportReadError when the list now has too many lines. */
  addLines(count: number): void {
    this.#lines += count
    this.#refuseMore()
  }

  /** @throws ImportReadError when the list now gives too many tunes. */
  addTunes(count: number): void {
    this.#tunes += count
    this.#refuseMore()
  }

  #refuseMore(): void {
    if (Math.max(this.#lines, this.#tunes) > MOST_LIST_ITEMS) {
      throw new ImportReadError('text', 'too_large')
    }
  }
}

/**
 * Counts the cells of a source and their text. Count each row before it is built, up to its last
 * cell with text, so a source with too much never fills the memory.
 */
export class CellCounter {
  readonly #source: ReadSource
  #cells = 0
  #characters = 0

  constructor(source: ReadSource) {
    this.#source = source
  }

  get isEmpty(): boolean {
    return this.#cells === 0
  }

  /** @throws ImportReadError when the source now has too many cells or too much text. */
  add(cells: number, characters: number): void {
    this.#cells += cells
    this.#characters += characters
    this.refuseMore(0)
  }

  /**
   * Refuse a source that is known to have at least this many cells more, before they are read.
   *
   * @throws ImportReadError when it would have too many cells.
   */
  refuseMore(cells: number): void {
    if (this.#cells + cells > MOST_CELLS || this.#characters > MOST_CHARACTERS) {
      throw new ImportReadError(this.#source, 'too_large')
    }
  }
}
