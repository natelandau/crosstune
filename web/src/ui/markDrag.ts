import { clamp } from '../math'
import { capturePointer } from '../platform/pointer'
import {
  motionFrames,
  scrollBoxOf,
  scrollerOf,
  startEdgeScroll,
  type FrameSource,
} from './edgeScroll'
import { ROW_SELECTOR } from './reorder'
import type { RowGesture } from './rowGestures'
import { refuse, refuseClick, refuseNextClick } from './refuseClick'
import { LONG_PRESS_SLOP_PX } from './useLongPress'

/** On the area of a row that holds its selection mark. */
export const SELECTION_MARK_SELECTOR = '[data-selection-mark]'

/**
 * Follows a press on a row's selection mark, so a finger that moves along the marks selects every
 * row it passes. A press that stays in place reports nothing and is left to the row. Once it
 * moves, it belongs to the drag alone, which scrolls the list near its edges. Returns a function
 * that ends the drag, for a list that leaves the page or stops selecting under the finger.
 * @param hasRow Whether a row is in the list, drawn or not. The drag ends on the first frame its
 * first row is not, since the selection drops a drag whose first row is gone.
 */
export function beginMarkDrag(
  mark: Element,
  press: PointerEvent,
  report: (gesture: RowGesture) => void,
  { frames = motionFrames, hasRow }: { frames?: FrameSource; hasRow: (id: string) => boolean },
): () => void {
  const startId = mark.closest<HTMLElement>(ROW_SELECTOR)?.dataset.key
  if (startId === undefined) return () => {}
  const markBox = mark.getBoundingClientRect()
  const x = markBox.left + markBox.width / 2
  // The list can take the pressed row off the page as it scrolls, so nothing after the press
  // reads the mark or listens on it.
  const scroller = scrollerOf(mark)
  const scrollBox = scrollBoxOf(mark)
  let fingerY = press.clientY
  let drag: { reachedId: string; band: { top: number; bottom: number } } | null = null
  let stopScrolling: (() => void) | null = null
  let reactAriaCancel: PointerEvent | null = null
  const listening = new AbortController()

  const follow = () => {
    if (!drag) return
    // A pixel inside, since a bar starts right at the band's edge.
    const y = clamp(fingerY, drag.band.top + 1, drag.band.bottom - 1)
    const row = document.elementFromPoint(x, y)?.closest<HTMLElement>(ROW_SELECTOR)
    const id = row?.dataset.key
    if (!row || id === undefined || id === drag.reachedId) return
    // Another list on the same screen counts, but not one that selects nothing or a sheet's.
    if (!row.querySelector(SELECTION_MARK_SELECTOR) || scrollBoxOf(row) !== scrollBox) return
    drag.reachedId = id
    report({ kind: 'dragTo', id })
  }

  const begin = () => {
    // React Aria holds the press as the row's own, and would toggle the row on the lift.
    reactAriaCancel = new PointerEvent('pointercancel', {
      pointerId: press.pointerId,
      pointerType: press.pointerType,
      bubbles: true,
    })
    press.target?.dispatchEvent(reactAriaCancel)
    capturePointer(scroller, press.pointerId)
    const scrolling = startEdgeScroll(mark, {
      pointerY: () => fingerY,
      onScroll: follow,
      frames: (scroll) =>
        frames((deltaMs) => {
          if (hasRow(startId)) scroll(deltaMs)
          else endBeforeClick()
        }),
    })
    stopScrolling = scrolling.stop
    drag = { reachedId: startId, band: scrolling.band }
    report({ kind: 'dragStart', id: startId })
  }

  const end = () => {
    if (listening.signal.aborted) return
    listening.abort()
    stopScrolling?.()
    if (!drag) return
    drag = null
    report({ kind: 'dragEnd' })
  }
  const endBeforeClick = () => {
    if (drag) refuseNextClick()
    end()
  }

  const ours = (event: PointerEvent) => event.pointerId === press.pointerId
  const onMove = (move: PointerEvent) => {
    if (!ours(move)) return
    fingerY = move.clientY
    if (!drag) {
      const moved = Math.hypot(move.clientX - press.clientX, move.clientY - press.clientY)
      if (moved <= LONG_PRESS_SLOP_PX) return
      begin()
    }
    follow()
  }
  const onLift = (lift: PointerEvent) => {
    if (ours(lift)) endBeforeClick()
  }
  const onCancel = (cancel: PointerEvent) => {
    if (ours(cancel) && cancel !== reactAriaCancel) end()
  }
  const onLostCapture = (lost: PointerEvent) => {
    // The pressed element loses its own capture as the press starts and as the drag takes over.
    if (ours(lost) && lost.target === scroller) end()
  }
  const onOtherPress = (other: PointerEvent) => {
    // A new first finger means this one lifted unheard. A second one must not press a row.
    if (other.isPrimary) end()
    else refuse(other)
  }
  const onClick = (click: MouseEvent) => {
    if (drag) refuseClick(click)
  }

  const { signal } = listening
  const capture = { capture: true, signal }
  window.addEventListener('pointermove', onMove, { signal })
  window.addEventListener('pointerup', onLift, capture)
  window.addEventListener('pointercancel', onCancel, { signal })
  window.addEventListener('lostpointercapture', onLostCapture, { signal })
  window.addEventListener('pointerdown', onOtherPress, capture)
  window.addEventListener('click', onClick, capture)
  // A touch held still can open the browser's menu or start its own drag, which would take the
  // finger from this one.
  window.addEventListener('contextmenu', refuse, capture)
  window.addEventListener('dragstart', refuse, capture)
  return endBeforeClick
}
