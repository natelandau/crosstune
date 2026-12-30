import { holdPageReload } from './pageReload'
import { whenIdle } from './whenIdle'

/**
 * Load code before a person needs it, once the page is idle.
 *
 * A failure is dropped here: what needs the code loads it again, and says so when it still does
 * not load. Does nothing offline, as a browser can remember a failed load.
 */
export async function loadAhead(loads: readonly (() => Promise<unknown>)[]): Promise<void> {
  await whenIdle()
  if (!navigator.onLine) return
  // A page that nothing holds reloads for a file that did not load.
  const release = holdPageReload()
  await Promise.allSettled(loads.map((load) => load()))
  release()
}
