import { useSyncExternalStore } from 'react'
import { clamp } from '../math'
import { readStored, writeStored } from '../platform/storage'

export const COLUMN_MIN = 280
export const COLUMN_MAX = 480
export const COLUMN_DEFAULT = 340
const WIDTH_KEY = 'crosstune.columnWidth'

export const clampColumnWidth = (width: number) => clamp(Math.round(width), COLUMN_MIN, COLUMN_MAX)

/** The list column's stored width, for the columns as they mount. */
export function readColumnWidth(): number {
  const stored = Number(readStored(WIDTH_KEY))
  return stored > 0 ? clampColumnWidth(stored) : COLUMN_DEFAULT
}

/** Keeps the list column's width for the next visit. Blocked storage drops the write; the
 * width still holds for this page load. */
export const writeColumnWidth = (width: number) => writeStored(WIDTH_KEY, String(width))

let shownWidth: number | null = null
const listeners = new Set<() => void>()

/**
 * Records the width the list column shows on wide, a drag's included, so a layout that shares
 * the window with it can follow it.
 */
export function showColumnWidth(width: number): void {
  if (width === shownWidth) return
  shownWidth = width
  for (const listener of listeners) listener()
}

/**
 * The list column's width on wide: as it last showed, or as stored before it has shown. Read it
 * to plan room beside the column, also on a page without one, so that room holds still as pages
 * change.
 */
export function useColumnWidth(): number {
  return useSyncExternalStore(
    (listener) => {
      listeners.add(listener)
      return () => void listeners.delete(listener)
    },
    () => shownWidth ?? readColumnWidth(),
  )
}
