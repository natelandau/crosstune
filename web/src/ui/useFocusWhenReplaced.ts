import { useEffect, useRef, useState } from 'react'
import { isOverlayOpen } from './overlayClaim'
import { useLatest } from './useLatest'

// Outlasts the longest exit of an overlay or a leaving button, so a focus that never lands stops
// trying.
const GIVE_UP_AFTER_MS = 1000

/**
 * Move focus to what replaces a button that leaves once its work is saved, such as a dashed
 * Add button whose section then shows content. Without it, focus drops to the page.
 *
 * Call `arm` with the button as it is pressed. Change `retryKey` when the button may have been
 * replaced. Focus then moves to `target` once the button has left the page, after any exit it
 * plays, and once focus has fallen to the page, as a closing overlay leaves it when its trigger
 * is gone. Focus the person has put somewhere else stays there.
 * @param target Returns the element that replaces the button.
 * @param retryKey A value that changes when the button may have been replaced.
 */
export function useFocusWhenReplaced(
  target: () => HTMLElement | null | undefined,
  retryKey: unknown,
): { arm: (button: HTMLElement | null) => void } {
  const armed = useRef<HTMLElement | null>(null)
  const [watch, setWatch] = useState(0)
  const targetRef = useLatest(target)
  useEffect(() => {
    if (armed.current) setWatch((count) => count + 1)
  }, [retryKey])
  useEffect(() => {
    if (watch === 0) return
    const start = performance.now()
    let frame = requestAnimationFrame(function tryFocus(now) {
      const button = armed.current
      if (!button) return
      if (!button.isConnected) {
        const element = targetRef.current()
        const active = document.activeElement
        const fallen = !active || active === document.body
        if (fallen) element?.focus()
        const moved = !fallen && active !== element
        // Done once focus is on the target, or once no overlay is left to drop focus later:
        // focus the person put somewhere else stays there.
        if (
          (element && document.activeElement === element) ||
          (!isOverlayOpen() && (moved || element?.isConnected))
        ) {
          armed.current = null
          return
        }
      }
      if (now - start <= GIVE_UP_AFTER_MS) frame = requestAnimationFrame(tryFocus)
      // A button still on the page stays armed for its next change.
      else if (!button.isConnected) armed.current = null
    })
    return () => cancelAnimationFrame(frame)
  }, [watch, targetRef])
  return {
    arm: (button) => {
      armed.current = button
    },
  }
}
