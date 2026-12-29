let holds = 0
let waitingReload: (() => void) | null = null

/**
 * Keep the app from reloading the page until the returned function is called, for a screen whose
 * work a reload would lose. A reload for a new version comes then. The screen says itself when a
 * file did not load.
 */
export function holdPageReload(): () => void {
  holds += 1
  let held = true
  return () => {
    if (!held) return
    held = false
    holds -= 1
    // After the current step, in which the screen also stops asking before the page is left, or
    // holds the page again.
    queueMicrotask(reloadIfFree)
  }
}

export const isPageReloadHeld = (): boolean => holds > 0

/** Reload the page now, or as soon as no screen holds it. */
export function reloadOnceFree(reload: () => void): void {
  waitingReload = reload
  reloadIfFree()
}

function reloadIfFree(): void {
  if (isPageReloadHeld() || !waitingReload) return
  const reload = waitingReload
  waitingReload = null
  reload()
}
