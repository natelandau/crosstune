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

// Read from storage on first use, then kept by `settleColumnWidth`.
let settledWidth: number | null = null
const listeners = new Set<() => void>()

function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  return () => void listeners.delete(listener)
}

function readSettledWidth(): number {
  settledWidth ??= readColumnWidth()
  return settledWidth
}

/**
 * Keeps the width the list column settles on, after a drag or a key, for the next visit and for
 * a layout that shares the window with the column. Blocked storage drops the write; the width
 * still holds for this page load.
 */
export function settleColumnWidth(width: number): void {
  writeStored(WIDTH_KEY, String(width))
  if (width === settledWidth) return
  settledWidth = width
  for (const listener of listeners) listener()
}

/**
 * The list column's settled width: as it last settled, or as stored. Read it to plan room beside
 * the column, also on a page without one, so that room holds still as pages change and through
 * a drag.
 */
export function useColumnWidth(): number {
  return useSyncExternalStore(subscribe, readSettledWidth)
}
