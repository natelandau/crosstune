import { rowsOf } from '../ui/reorder'

// Only the list's own scripted motion: a row's CSS hover transition runs whenever a row passes
// under the pointer an earlier test left behind.
const hasScriptedMotion = (element: Element): boolean =>
  element
    .getAnimations()
    .some((motion) => !(motion instanceof CSSTransition || motion instanceof CSSAnimation))

/** Whether a list's row is sliding or fading. A virtualized list slides the wrapper around it. */
export function isRowMoving(row: Element): boolean {
  const wrapper = row.parentElement
  return hasScriptedMotion(row) || (wrapper?.role === 'presentation' && hasScriptedMotion(wrapper))
}

/**
 * The space between each row on the page and the next, in px from the top down. Rows that overlap
 * give a negative number.
 */
export function rowGaps(): number[] {
  const boxes = rowsOf(document.body)
    .map((row) => row.getBoundingClientRect())
    .sort((a, b) => a.top - b.top)
  return boxes.slice(1).map((box, index) => box.top - boxes[index]!.bottom)
}
