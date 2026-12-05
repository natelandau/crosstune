import { useState, type KeyboardEvent, type PointerEvent, type SyntheticEvent } from 'react'
import { clamp } from '../../math'

/** How far each arrow key moves the cursor, in cells of the grid's reading order. */
export interface CursorSteps {
  ArrowLeft: number
  ArrowRight: number
  ArrowUp: number
  ArrowDown: number
}

/** Rows of `length` cells, read left to right: a month calendar's weeks, or a day's hours. */
export function rowSteps(length: number): CursorSteps {
  return { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -length, ArrowDown: length }
}

/** A week per column, a day per row: the year grid, where a column away is a week away. */
export const WEEK_COLUMN_STEPS: CursorSteps = {
  ArrowLeft: -7,
  ArrowRight: 7,
  ArrowUp: -1,
  ArrowDown: 1,
}

/** A week per row, as a month calendar lays out its days. */
export const WEEK_ROW_STEPS = rowSteps(7)

export interface HeatmapCursor {
  /** The chosen cell's index, or null before any is chosen. */
  chosen: number | null
  choose(index: number): void
  /** Moves for a key name; true when the key moved the cursor, so its default is spent. */
  move(key: string): boolean
}

export interface HeatmapCursorOptions {
  /** The grid's layout, as the distance each arrow moves. Weeks as columns by default. */
  steps?: CursorSteps
  /** The cell the first arrow lands on; the last by default, as today is in a year of days. */
  first?: number
  /** The chosen index, when the caller keeps it, such as a selected day the page shares. */
  chosen?: number | null
  /** Called with each index the cursor chooses. */
  onChoose?(index: number): void
}

function isArrow(key: string): key is keyof CursorSteps {
  return key === 'ArrowLeft' || key === 'ArrowRight' || key === 'ArrowUp' || key === 'ArrowDown'
}

/**
 * The chosen cell of a heatmap of `count` cells, moved by arrow keys, Home, and End, clamped to
 * the cells. Use it for a grid too dense for a tab stop per cell: the grid is one tab stop and
 * the cursor walks its cells in the layout `steps` describes.
 */
export function useHeatmapCursor(
  count: number,
  { steps = WEEK_COLUMN_STEPS, first, chosen: controlled, onChoose }: HeatmapCursorOptions = {},
): HeatmapCursor {
  const [own, setOwn] = useState<number | null>(null)
  const chosen = controlled === undefined ? own : controlled
  const last = count - 1
  const set = (index: number) => {
    setOwn(index)
    onChoose?.(index)
  }
  const move = (key: string) => {
    let next: number | null = null
    if (isArrow(key)) next = chosen === null ? (first ?? last) : chosen + steps[key]
    else if (key === 'Home') next = 0
    else if (key === 'End') next = last
    if (next === null || last < 0) return false
    set(clamp(next, 0, last))
    return true
  }
  const choose = (index: number) => {
    if (index >= 0 && index <= last) set(index)
  }
  return { chosen, choose, move }
}

/** The handlers a heatmap grid element takes. */
interface HeatmapGridHandlers {
  onClick(event: SyntheticEvent): void
  onPointerMove(event: PointerEvent): void
  onPointerLeave(): void
  onKeyDown(event: KeyboardEvent): void
}

interface HeatmapGrid<Cell> {
  /** The cell under the pointer, or null. */
  hovered: Cell | null
  /**
   * Chooses a cell and drops the hover, as a press on it does. Call it from a cell that handles
   * its own press, such as a button, whose click never reaches the grid.
   */
  choose(cell: Cell): void
  /** Spread on the grid element. */
  gridProps: HeatmapGridHandlers
}

/**
 * Wires a chart that is one tab stop to its cursor: a press chooses the cell under it, the pointer
 * shows the cell it is over, and the arrow keys move the cursor and drop the hover. Use it on the
 * element that holds the cells, each marked with `data-cell`: a heatmap grid, or a row of bars
 * whose tab stop follows the cursor. `cellOf` reads a cell from its `data-cell` value, null for
 * one that is shown but never chosen; `indexOf` is its cursor index.
 */
export function useHeatmapGrid<Cell>(
  cursor: HeatmapCursor,
  cellOf: (value: string) => Cell | null,
  indexOf: (cell: Cell) => number,
): HeatmapGrid<Cell> {
  const [hovered, setHovered] = useState<Cell | null>(null)
  const cellAt = (event: SyntheticEvent) => {
    const value = (event.target as HTMLElement).closest<HTMLElement>('[data-cell]')?.dataset.cell
    return value === undefined ? null : cellOf(value)
  }
  const choose = (cell: Cell) => {
    cursor.choose(indexOf(cell))
    setHovered(null)
  }
  return {
    hovered,
    choose,
    gridProps: {
      onClick: (event) => {
        const cell = cellAt(event)
        if (cell !== null) choose(cell)
      },
      onPointerMove: (event) => {
        // A scroll moves the cells under a still pointer and the browser reports a move with no
        // distance; that is not the musician pointing at a cell.
        if (event.movementX !== 0 || event.movementY !== 0) setHovered(cellAt(event))
      },
      onPointerLeave: () => setHovered(null),
      onKeyDown: (event) => {
        if (cursor.move(event.key)) {
          event.preventDefault()
          setHovered(null)
        }
      },
    },
  }
}
