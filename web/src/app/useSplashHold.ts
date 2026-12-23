import { useEffect, useLayoutEffect, useState } from 'react'
import { SPLASH_MINIMUM_MS } from '../theme/motion'

/** The longest break, in ms, between two splash screens that still look like one. */
const SAME_SPLASH_GAP_MS = 100

// Shared by the page, since the sign-in gate and the first download each draw the splash in turn
// and a person sees one.
let shownAtMs = -Infinity
let hiddenAtMs = -Infinity

/** Record that the splash is on screen while `shown`, for `useSplashHold` to measure. */
export function useSplashShown(shown: boolean): void {
  useLayoutEffect(() => {
    if (!shown) return
    const nowMs = performance.now()
    if (nowMs - hiddenAtMs > SAME_SPLASH_GAP_MS) shownAtMs = nowMs
    return () => {
      hiddenAtMs = performance.now()
    }
  }, [shown])
}

/**
 * Whether to keep the splash up: while `loading`, then until it has shown for `SPLASH_MINIMUM_MS`,
 * so a quick load does not flicker. A splash already up that long ends with the load.
 */
export function useSplashHold(loading: boolean): boolean {
  const [held, setHeld] = useState(loading)
  if (loading && !held) setHeld(true)
  useEffect(() => {
    if (loading || !held) return
    const remainingMs = shownAtMs + SPLASH_MINIMUM_MS - performance.now()
    const timer = setTimeout(() => setHeld(false), Math.max(0, remainingMs))
    return () => clearTimeout(timer)
  }, [loading, held])
  return loading || held
}
