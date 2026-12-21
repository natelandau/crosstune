import { useEffect, useRef, type RefObject } from 'react'
import { isCommandHeld, isMacControlPress } from '../platform/keyPlatform'
import { useStampedDensity } from '../platform/density'
import type { FrameSource } from './edgeScroll'
import { isTextEntry } from './keyTarget'
import { beginMarkDrag, SELECTION_MARK_SELECTOR } from './markDrag'
import { isNoteKey, ROW_CONTROL_SELECTOR, ROW_SELECTOR } from './reorder'
import type { RowGesture } from './rowGestures'
import { useLatest } from './useLatest'

/** What a press with a modifier asks for, or null for a press the list leaves to React Aria. */
function pressGesture(press: PointerEvent, id: string): RowGesture | null {
  if (press.shiftKey) return { kind: 'range', toId: id }
  return isCommandHeld(press) ? { kind: 'toggle', id } : null
}

/**
 * Reports a list's modified clicks and its selection keys to `onRowGesture`, ahead of React
 * Aria, which adopts a changed selection mode a commit late and would miss the first one. Plain
 * clicks and Space stay with React Aria. On touch, a finger that moves along the marks selects
 * every row it passes while selecting. Returns whether React Aria is acting on a press or key
 * that must select and open nothing, for the list to ignore what it reports meanwhile.
 * @param itemKeys Every item in the list's order, notes included, whether drawn or not.
 * @param hasRow Whether a row is in the list, drawn or not.
 */
export function useRowGestures(
  list: HTMLElement | null,
  {
    onRowGesture,
    selecting,
    itemKeys,
    hasRow,
    frames,
  }: {
    onRowGesture: ((gesture: RowGesture) => void) | undefined
    selecting: boolean
    itemKeys: () => string[]
    hasRow: (id: string) => boolean
    /** The frames a drag along the marks scrolls the list on; Motion's by default. */
    frames: FrameSource | undefined
  },
): RefObject<boolean> {
  const ignoresChanges = useRef(false)
  const reports = onRowGesture !== undefined
  const onRowGestureRef = useLatest(onRowGesture)
  const selectingRef = useLatest(selecting)
  const itemKeysRef = useLatest(itemKeys)
  const hasRowRef = useLatest(hasRow)
  const framesRef = useLatest(frames)
  const dragsMarks = useStampedDensity() === 'touch' && reports && selecting

  useEffect(() => {
    if (!list || !reports) return
    // The gesture of the press under way, reported once it ends in a click.
    let pressed: { row: HTMLElement; gesture: RowGesture } | null = null
    const rowAt = (target: EventTarget | null) =>
      target instanceof Element ? target.closest<HTMLElement>(ROW_SELECTOR) : null

    const onPointerDown = (event: PointerEvent) => {
      pressed = null
      ignoresChanges.current = false
      if (event.button !== 0 || !event.isPrimary) return
      const row = rowAt(event.target)
      const control = (event.target as Element).closest(ROW_CONTROL_SELECTOR)
      // A row's buttons can lie over its title, so a press that selects counts on them too. A link
      // keeps its own modified click, such as one that opens a new tab.
      if (!row || (control && !control.matches('button'))) return
      // The browser opens the row's menu from this press, which React Aria would take as a click.
      if (isMacControlPress(event)) {
        ignoresChanges.current = true
        if (control) event.stopPropagation()
        return
      }
      const gesture = pressGesture(event, row.dataset.key!)
      if (!gesture) return
      event.stopPropagation()
      pressed = { row, gesture }
      row.focus({ preventScroll: true })
    }
    const onMouseDown = (event: MouseEvent) => {
      if (!pressed) return
      // A second button sends no pointer press of its own while the first is down.
      if (event.button !== 0) {
        pressed = null
        return
      }
      event.stopPropagation()
      // Keeps Shift from highlighting text, the glyph from taking focus, and the browser from
      // dragging the row.
      event.preventDefault()
    }
    const onClick = (event: MouseEvent) => {
      const press = pressed
      pressed = null
      // A click with no detail comes from a key or a screen reader, not from the press.
      if (!press || event.detail === 0 || rowAt(event.target) !== press.row) return
      event.stopPropagation()
      event.preventDefault()
      onRowGestureRef.current?.(press.gesture)
    }

    // An arrow key `moveFocus` sends on, for React Aria alone.
    let movingFocus = false
    /** Moves the focus by `count` items, notes included, and selects and opens nothing. */
    const moveFocus = (step: 1 | -1, count: number) => {
      // React Aria moves it, since it can draw and scroll to a row that is not on the page.
      movingFocus = true
      ignoresChanges.current = true
      for (let moved = 0; moved < count; moved++) {
        list.dispatchEvent(
          new KeyboardEvent('keydown', {
            key: step > 0 ? 'ArrowDown' : 'ArrowUp',
            bubbles: true,
            cancelable: true,
          }),
        )
      }
      ignoresChanges.current = false
      movingFocus = false
    }
    const extend = (from: string, step: 1 | -1) => {
      const keys = itemKeysRef.current()
      const start = keys.indexOf(from)
      let next = start + step
      while (next in keys && isNoteKey(keys[next]!)) next += step
      if (start < 0 || !(next in keys)) return
      moveFocus(step, Math.abs(next - start))
      onRowGestureRef.current?.({ kind: 'extend', fromId: from, toId: keys[next]! })
    }
    const onKeyDown = (event: KeyboardEvent) => {
      if (movingFocus) return
      ignoresChanges.current = false
      // React Aria sends an arrow key again from around the row, so the focus says where it was
      // pressed, not the event's target.
      const focused = document.activeElement
      if (!list.contains(focused) || isTextEntry(focused) || event.altKey) return
      const command = isCommandHeld(event)
      if (command && !event.shiftKey && event.key.toLowerCase() === 'a') {
        // While selecting, the screen selects all from anywhere on the page.
        if (selectingRef.current) return
        event.preventDefault()
        event.stopPropagation()
        onRowGestureRef.current?.({ kind: 'all' })
        return
      }
      const arrow = event.key === 'ArrowDown' || event.key === 'ArrowUp'
      if (!arrow || !event.shiftKey || event.metaKey || event.ctrlKey) return
      event.preventDefault()
      event.stopPropagation()
      const step = event.key === 'ArrowDown' ? 1 : -1
      const row = rowAt(focused)
      if (row) extend(row.dataset.key!, step)
      // A note or heading has no row to extend from.
      else moveFocus(step, 1)
    }

    // Captured on the list, so each is heard before React Aria, a swipe, or a reorder drag.
    list.addEventListener('pointerdown', onPointerDown, true)
    list.addEventListener('mousedown', onMouseDown, true)
    list.addEventListener('click', onClick, true)
    list.addEventListener('keydown', onKeyDown, true)
    return () => {
      list.removeEventListener('pointerdown', onPointerDown, true)
      list.removeEventListener('mousedown', onMouseDown, true)
      list.removeEventListener('click', onClick, true)
      list.removeEventListener('keydown', onKeyDown, true)
    }
  }, [list, reports, onRowGestureRef, selectingRef, itemKeysRef])

  useEffect(() => {
    if (!list || !dragsMarks) return
    let endDrag: (() => void) | null = null
    const onPointerDown = (press: PointerEvent) => {
      if (press.button !== 0 || !press.isPrimary || isMacControlPress(press)) return
      const mark = (press.target as Element).closest(SELECTION_MARK_SELECTOR)
      if (!mark) return
      endDrag = beginMarkDrag(mark, press, (gesture) => onRowGestureRef.current?.(gesture), {
        frames: framesRef.current,
        hasRow: (id) => hasRowRef.current(id),
      })
    }
    list.addEventListener('pointerdown', onPointerDown)
    return () => {
      list.removeEventListener('pointerdown', onPointerDown)
      endDrag?.()
    }
  }, [list, dragsMarks, hasRowRef, framesRef, onRowGestureRef])
  return ignoresChanges
}
