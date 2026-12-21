import { animate } from 'motion/react'
import { createContext, createElement, useCallback, useState, type ReactNode } from 'react'
import { flushSync } from 'react-dom'
import type { Key } from 'react-aria-components'
import { clamp } from '../math'
import { SPRING } from '../theme/motion'
import { scrollerOf, startEdgeScroll, type FrameSource } from './edgeScroll'

/** The name of a reorderable row's keyboard drag button. */
export const moveRowLabel = (title: string) => `Move ${title}`

/** What a list's `moveLabel` is given for each row. */
export interface ReorderItem {
  id: Key
  title: string
}

/** A drag of one row, begun by a long press on touch or a press and move with a mouse or pen. */
export interface ReorderDrag {
  /** The pointer is now at `clientY`. */
  move: (clientY: number) => void
  /** The pointer lifted, dropping the row where it is, or the gesture was cancelled. */
  end: (drop: boolean) => void
}

/** What a reorderable list gives its rows. */
export interface Reorder {
  moveLabel: (item: ReorderItem) => string
  /** A touch hold that can become a drag has begun or ended, so the page must not scroll. */
  hold: (active: boolean) => void
  /** Starts a drag of the row pressed at `pressY`, or null when it has nowhere to go. */
  begin: (key: Key, pressY: number) => ReorderDrag | null
}

export const ReorderContext = createContext<Reorder | null>(null)

/** Marks a list item that sits between rows without being one, such as a tip. */
export const ROW_NOTE_ATTRIBUTE = 'data-row-note'

/**
 * Begins the key of a list's notes and headings, which holds them out of selection, actions, and
 * drags.
 */
export const NOTE_KEY_PREFIX = 'row-list-note:'

export const isNoteKey = (key: Key): boolean =>
  typeof key === 'string' && key.startsWith(NOTE_KEY_PREFIX)

/** A control in a row that keeps its own press, whatever the row or list does with one. */
export const ROW_CONTROL_SELECTOR = 'button, a, input, textarea, select'

/** Every item in a list, a note among the rows included. Drop indicators carry no key. */
export const LIST_ITEM_SELECTOR = '[role="row"][data-key]'

/** Every row in a list, without the notes between the rows. */
export const ROW_SELECTOR = `${LIST_ITEM_SELECTOR}:not([${ROW_NOTE_ATTRIBUTE}])`

/**
 * The list's rows in their order on the page; drop indicators carry no key, and notes between
 * the rows are not rows, so both are skipped.
 */
export function rowsOf(list: Element): HTMLElement[] {
  return [...list.querySelectorAll<HTMLElement>(ROW_SELECTOR)]
}

/** The index a row lands at when dropped beside the row at `target`, counted without it. */
export function dropIndex(from: number, target: number, side: 'before' | 'after'): number {
  if (side === 'before') return target > from ? target - 1 : target
  return target >= from ? target : target + 1
}

// The latest drop of each row, so an earlier settle that ends late leaves a later one raised.
const latestSettle = new WeakMap<HTMLElement, object>()

/** How far a row's transform draws it below its place in the layout. */
function drawnOffset(row: HTMLElement): number {
  const { transform } = getComputedStyle(row)
  return transform === 'none' ? 0 : new DOMMatrix(transform).m42
}

/**
 * Starts a drag in `list`: the row lifts and follows the pointer, the rows it passes slide
 * aside, and a drop calls `onReorder` with the index it lands at, then every row springs from
 * where it was drawn into its place. While the pointer rests near the
 * edge of the scroller's visible band, each of `frames` scrolls it, so rows off screen are
 * reachable. Positions come from the layout on every move and frame, never from a snapshot, so
 * rows a sync moves mid-drag are dropped among as they are now. Offsets are layout
 * positions, which transforms and scrolling leave alone.
 */
export function beginReorderDrag(
  list: Element,
  key: Key,
  pressY: number,
  onReorder: (key: Key, toIndex: number) => void,
  { reduceMotion = false, frames }: { reduceMotion?: boolean; frames?: FrameSource } = {},
): ReorderDrag | null {
  const own = (row: HTMLElement) => row.dataset.key === String(key)
  const first = rowsOf(list)
  const dragged = first.find(own)
  if (!dragged || 'disabled' in dragged.dataset || first.length < 2) return null
  for (const row of first) {
    // A settle this drag interrupts never finishes, so a row it left raised is lowered here.
    if (!('lifted' in row.dataset)) delete row.dataset.reordering
    // A list change's slide would draw over the offsets the drag gives each row.
    for (const animation of row.getAnimations()) {
      if (!(animation instanceof CSSTransition || animation instanceof CSSAnimation)) {
        animation.cancel()
      }
    }
  }
  const scroller = scrollerOf(list)
  const startScroll = scroller.scrollTop
  // Where the row's center would sit if it followed the finger from its place at the press.
  const startCenter = dragged.offsetTop + dragged.offsetHeight / 2
  const shifted = new Map<HTMLElement, number>()
  let landing: { from: number; to: number } | null = null
  let fingerY = pressY
  dragged.dataset.reordering = ''
  dragged.dataset.lifted = ''

  const shift = (row: HTMLElement, y: number, follow: boolean) => {
    if (shifted.get(row) === y) return
    shifted.set(row, y)
    animate(row, { y }, follow || reduceMotion ? { duration: 0 } : SPRING)
  }

  const place = () => {
    const rows = rowsOf(list)
    const self = rows.find(own)
    if (!self) return
    const others = rows.filter((row) => row !== self)
    const center = startCenter + fingerY - pressY + scroller.scrollTop - startScroll
    const from = rows.indexOf(self)
    const to = others.filter((row) => row.offsetTop + row.offsetHeight / 2 < center).length
    landing = { from, to }
    const order = [...others]
    order.splice(to, 0, self)
    const listTop = Math.min(...rows.map((row) => row.offsetTop))
    const listBottom = Math.max(...rows.map((row) => row.offsetTop + row.offsetHeight))
    const half = self.offsetHeight / 2
    // Only the row's picture is held inside the list: drawn past its end it would grow what
    // the scroller can scroll, and the edge would keep scrolling after it.
    const shown = clamp(center, listTop + half, listBottom - half)
    let top = listTop
    for (const row of order) {
      if (row === self) shift(row, shown - half - row.offsetTop, true)
      else shift(row, top - row.offsetTop, false)
      top += row.offsetHeight
    }
  }

  const scrolling = startEdgeScroll(list, {
    pointerY: () => fingerY,
    onScroll: place,
    frames,
  })

  return {
    move: (clientY) => {
      fingerY = clientY
      place()
    },
    end: (drop) => {
      scrolling.stop()
      // In layout terms, with each row's offset read from where it is drawn, not where it is
      // headed, since rows still sliding aside are partway there.
      const drawnAt = new Map(
        rowsOf(list).map((row) => [row, row.offsetTop + drawnOffset(row)] as const),
      )
      // The new order is on the page before the offsets clear, so no frame shows the old one.
      if (drop && landing && landing.from !== landing.to) {
        const { to } = landing
        flushSync(() => onReorder(key, to))
      }
      delete dragged.dataset.lifted
      // Each row starts from where it was drawn and springs to its place in the new order, so
      // the dropped row glides into its slot rather than jumping there.
      const settles: Promise<unknown>[] = []
      for (const row of rowsOf(list)) {
        const was = drawnAt.get(row)
        if (was === undefined) continue
        const offset = was - row.offsetTop
        if (reduceMotion || Math.abs(offset) < 0.5) animate(row, { y: 0 }, { duration: 0 })
        else settles.push(animate(row, { y: [offset, 0] }, SPRING).finished)
      }
      shifted.clear()
      const settle = {}
      latestSettle.set(dragged, settle)
      // Raised until it lands, so the rows it passes on the way slide under it.
      void Promise.all(settles).then(() => {
        if (latestSettle.get(dragged) === settle && !('lifted' in dragged.dataset)) {
          delete dragged.dataset.reordering
        }
      })
    },
  }
}

/**
 * A polite live region the screen places once, and `announce` to say where a moved row landed.
 * React Aria says only "Drop complete." after a drop.
 */
export function useReorderAnnouncer(): { announce: (text: string) => void; region: ReactNode } {
  const [said, setSaid] = useState({ text: '', count: 0 })
  const announce = useCallback(
    (text: string) => setSaid((current) => ({ text, count: current.count + 1 })),
    [],
  )
  // A live region speaks only a change, so every other announcement ends in a no-break space
  // and a repeat of the same words still changes it. Atomic, so the whole text is read.
  const region = createElement(
    'p',
    { role: 'status', 'aria-live': 'polite', 'aria-atomic': true, className: 'sr-only' },
    said.count % 2 === 0 ? said.text : `${said.text}\u00a0`,
  )
  return { announce, region }
}
