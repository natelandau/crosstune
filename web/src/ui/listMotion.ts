import { useLayoutEffect } from 'react'
import { DURATION, EASE_CSS, springEasing } from '../theme/motion'
import { rowsOf } from './reorder'
import { useLatest } from './useLatest'

interface Placed {
  row: HTMLElement
  /**
   * The element the layout places: the row, or in a virtualized list the wrapper around it. The
   * virtualizer measures a row's height inside its wrapper and counts a transform there as
   * height, so only the wrapper may slide.
   */
  box: HTMLElement
  top: number
  left: number
  width: number
  height: number
  /** The row's index in a virtualized list, counting rows that are not drawn; null in others. */
  index: string | null
}

/** Each row's place in the list by key, in layout terms, with no slide counted in. */
type Snapshot = Map<string, Placed>

interface Slide {
  animation: Animation
  /** How far from its place the box started. */
  offset: number
}

const SPRING_MS = DURATION.long * 1000
const FADE_MS = DURATION.base * 1000

/** How far a slide still draws its box from its place. Holds for a box off the page too. */
function remaining(slide: Slide | undefined): number {
  if (!slide) return 0
  // A finished or canceled slide has no progress, and no longer draws its box off its place.
  const progress = slide.animation.effect?.getComputedTiming().progress ?? 1
  return slide.offset * (1 - progress)
}

/** The rows in visual order, which the DOM order of a virtualized list lags while it scrolls. */
function snapshot(list: HTMLElement, virtualized: boolean): Snapshot {
  const placed = rowsOf(list).map((row): [string, Placed] => {
    const box = virtualized ? row.parentElement! : row
    return [
      row.dataset.key!,
      {
        row,
        box,
        top: box.offsetTop,
        left: box.offsetLeft,
        width: row.offsetWidth,
        height: row.offsetHeight,
        index: row.getAttribute('aria-rowindex'),
      },
    ]
  })
  return new Map(virtualized ? placed.sort(([, a], [, b]) => a.top - b.top) : placed)
}

/** Whether every row in both snapshots of a virtualized list is the same one of its items. */
const sameIndexes = (a: Snapshot, b: Snapshot): boolean =>
  [...b].every(([key, place]) => (a.get(key) ?? place).index === place.index)

const sameOrder = (a: Snapshot, b: Snapshot): boolean => {
  if (a.size !== b.size) return false
  const later = [...b.keys()]
  return [...a.keys()].every((key, index) => later[index] === key)
}

/**
 * Animates the rows of `list` when the set or order of its rows changes after first paint: a
 * row that moves slides from its old place on the spring, a new row fades in, and a removed
 * row fades out where it was while the rows below slide up over it. A change to the rows'
 * size alone, such as a resize, moves nothing. Paused while a drag is under way or settling,
 * since the drag places the rows itself, and off under reduced motion.
 *
 * In a `virtualized` list, rows also mount and unmount as it scrolls or as its rows change size;
 * a change that keeps the row count and every row's index is that, and animates nothing. A removed row whose element the
 * list reuses for another row leaves no picture to fade; the rows below still slide up.
 */
export function useListMotion(
  list: HTMLElement | null,
  reduceMotion: boolean,
  virtualized = false,
): void {
  const reduceMotionRef = useLatest(reduceMotion)

  // Watches the rows themselves, not this list's renders: React Aria builds the rows in an
  // update of its own, after the list's render has committed.
  useLayoutEffect(() => {
    if (!list) return
    const sliding = new WeakMap<HTMLElement, Slide>()
    const measure = () => snapshot(list, virtualized)
    const rowCount = () => list.getAttribute('aria-rowcount')
    let last = measure()
    let lastCount = rowCount()

    const changed = () => {
      const before = last
      const after = measure()
      const beforeCount = lastCount
      last = after
      lastCount = rowCount()
      // Read before any slide is canceled, since a virtualized list can hand a row's box to another.
      const drawnTops = new Map(
        [...before].map(([key, was]) => [key, was.top + remaining(sliding.get(was.box))]),
      )
      // By the rows that left a box, since a note or a heading can take it as well as a row.
      for (const [key, was] of before) {
        if (after.get(key)?.box !== was.box) sliding.get(was.box)?.animation.cancel()
      }
      if (reduceMotionRef.current || sameOrder(before, after)) return
      // Rows that grow or shrink change which rows are drawn, and move the rest, with none added,
      // removed, or reordered. A slide would draw them over each other.
      if (virtualized && lastCount === beforeCount && sameIndexes(before, after)) return
      if (list.querySelector('[data-reordering]')) return
      // A list that kept none of its rows is a different list, such as another list opened in
      // its place; it swaps like a page.
      if (![...after.keys()].some((key) => before.has(key))) return

      const viewTop = -list.getBoundingClientRect().top
      const viewBottom = viewTop + window.innerHeight
      const shown = (top: number, height: number) => top + height > viewTop && top < viewBottom

      for (const [key, place] of after) {
        const was = before.get(key)
        if (!was) {
          if (shown(place.top, place.height)) fadeIn(place.row)
          continue
        }
        // A row that keeps its place and box finishes any slide it has.
        if (was.box === place.box && Math.abs(was.top - place.top) < 0.5) continue
        const drawnTop = drawnTops.get(key)!
        const offset = drawnTop - place.top
        sliding.get(place.box)?.animation.cancel()
        if (Math.abs(offset) < 0.5) continue
        if (!shown(drawnTop, was.height) && !shown(place.top, place.height)) continue
        const animation = place.box.animate(
          { transform: [`translateY(${offset}px)`, 'translateY(0)'] },
          { duration: SPRING_MS, easing: springEasing() },
        )
        sliding.set(place.box, { animation, offset })
      }
      for (const [key, was] of before) {
        const top = drawnTops.get(key)!
        if (after.has(key) || was.row.isConnected || !shown(top, was.height)) continue
        fadeOut(list, { ...was, top })
      }
    }

    // The mutation callback runs before the next paint, so no frame shows a row in its new
    // place before it starts from the old one.
    const rows = new MutationObserver(
      virtualized
        ? (records) => {
            // A virtualized list places a row by its wrapper's style and reuses elements, so
            // only those changes count, not a row's own content restyling itself.
            if (records.some((record) => isPlacement(list, record))) changed()
          }
        : changed,
    )
    rows.observe(
      list,
      virtualized
        ? {
            childList: true,
            subtree: true,
            attributes: true,
            attributeFilter: ['style', 'data-key'],
          }
        : { childList: true },
    )
    // Kept current when a row's height changes alone, which adds or removes no row, so the next
    // change never slides from a stale place.
    const sizes = new ResizeObserver(() => {
      last = measure()
    })
    sizes.observe(list)
    return () => {
      rows.disconnect()
      sizes.disconnect()
    }
  }, [list, reduceMotionRef, virtualized])
}

/** A mutation that adds, removes, places, or reassigns a virtualized list's row. */
function isPlacement(list: HTMLElement, record: MutationRecord): boolean {
  const target = record.target as Element
  if (record.type === 'childList') return target === list || target.parentElement === list
  if (record.attributeName === 'data-key') return target.getAttribute('role') === 'row'
  // A wrapper is a direct child of the virtualizer's content box inside the list.
  return target.parentElement?.parentElement === list
}

function fadeIn(row: HTMLElement): void {
  row.animate({ opacity: ['0', '1'] }, { duration: FADE_MS, easing: EASE_CSS })
}

/**
 * Shows the removed row's last frame where it was, under the rows that slide up over it,
 * until it has faded. It is a picture: hidden from assistive technology, inert, and outside
 * the rows the list counts.
 */
function fadeOut(list: HTMLElement, { row, top, left, width, height }: Placed): void {
  row.getAnimations().forEach((animation) => animation.cancel())
  row.removeAttribute('data-key')
  row.removeAttribute('role')
  row.setAttribute('aria-hidden', 'true')
  row.inert = true
  Object.assign(row.style, {
    position: 'absolute',
    top: `${top}px`,
    left: `${left}px`,
    width: `${width}px`,
    height: `${height}px`,
    margin: '0',
    transform: 'none',
    pointerEvents: 'none',
    zIndex: '-1',
  })
  list.append(row)
  const fade = row.animate(
    { opacity: [getComputedStyle(row).opacity, '0'], transform: ['scale(1)', 'scale(0.98)'] },
    { duration: FADE_MS, easing: EASE_CSS, fill: 'forwards' },
  )
  fade.onfinish = fade.oncancel = () => row.remove()
}
