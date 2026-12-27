/** How long after one reload for a missing file the page will not reload for another. */
export const MISSING_FILE_RELOAD_GUARD_MS = 30_000

const LAST_RELOAD_KEY = 'crosstune.missingFileReload'

let holds = 0

/**
 * Keep the page from reloading for a missing file until the returned function is called, for a
 * screen whose work a reload would lose. The screen says itself that the file did not load.
 */
export function holdMissingFileReload(): () => void {
  holds += 1
  let held = true
  return () => {
    if (held) holds -= 1
    held = false
  }
}

export interface MissingFileReloadDeps {
  online: () => boolean
  now: () => number
  /** The tab's storage, which outlives the reload. */
  storage: Pick<Storage, 'getItem' | 'setItem'>
  reload: () => void
}

/**
 * Reload the page when a file the app loads on demand fails to load while online. A page open
 * across a deploy asks for files the new version removed, and a reload loads the new version.
 * Offline, the failure is the missing connection, so the screen's own error handling shows it.
 * A file still missing right after a reload is left to that handling too, so the page never
 * reloads in a loop, and so is one that fails during a `holdMissingFileReload`. Call once, at startup.
 */
export function reloadOnMissingFile(target: EventTarget, deps: MissingFileReloadDeps): void {
  target.addEventListener('vite:preloadError', () => {
    if (holds > 0 || !deps.online()) return
    const last = Number(deps.storage.getItem(LAST_RELOAD_KEY))
    const now = deps.now()
    if (now - last < MISSING_FILE_RELOAD_GUARD_MS) return
    deps.storage.setItem(LAST_RELOAD_KEY, String(now))
    deps.reload()
  })
}
