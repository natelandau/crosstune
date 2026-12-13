import { useEffect } from 'react'
import { useLatest } from './useLatest'

// Outlasts the longest overlay exit, so a focus that never holds stops trying.
const GIVE_UP_AFTER_MS = 1000

/**
 * Move focus to an element of the page once an overlay that is closing lets it go, such as a row
 * that appears after its editor saves. A closing overlay keeps the page inert and hands focus
 * back to its own trigger, so focus is tried each frame until it holds or a second has passed.
 * @param find Returns the element to focus; null while it is not on the page yet, which waits
 *   for the next change of `retryKey` without trying.
 * @param pending Whether focus should move.
 * @param onSettled Runs once focus holds or the tries run out, to clear `pending`.
 * @param retryKey A value that changes when the element may have arrived.
 */
export function useFocusAfterOverlay(
  find: () => HTMLElement | null | undefined,
  pending: boolean,
  onSettled: () => void,
  retryKey?: unknown,
): void {
  const findRef = useLatest(find)
  const onSettledRef = useLatest(onSettled)
  useEffect(() => {
    if (!pending || !findRef.current()) return
    const start = performance.now()
    let frame = requestAnimationFrame(function tryFocus(now) {
      const element = findRef.current()
      element?.focus()
      if ((element && document.activeElement === element) || now - start > GIVE_UP_AFTER_MS)
        onSettledRef.current()
      else frame = requestAnimationFrame(tryFocus)
    })
    return () => cancelAnimationFrame(frame)
  }, [pending, retryKey, findRef, onSettledRef])
}
