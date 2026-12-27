import { expect, it, vi } from 'vitest'
import {
  holdMissingFileReload,
  MISSING_FILE_RELOAD_GUARD_MS,
  reloadOnMissingFile,
} from './missingFileReload'

const NOW = 1_000_000

/** A page whose on-demand file just failed to load, and what it did about it. */
function failLoad({ online, lastReload }: { online: boolean; lastReload: number | null }) {
  const target = new EventTarget()
  const stored = new Map<string, string>()
  const storage = {
    getItem: (key: string) => stored.get(key) ?? null,
    setItem: (key: string, value: string) => void stored.set(key, value),
  }
  // A reload of an earlier page in this tab left its time behind.
  if (lastReload !== null) stored.set('crosstune.missingFileReload', String(lastReload))
  const reload = vi.fn()
  reloadOnMissingFile(target, { online: () => online, now: () => NOW, storage, reload })
  target.dispatchEvent(new Event('vite:preloadError', { cancelable: true }))
  return { reload, stored }
}

it.each([
  { case: 'online, first failure', online: true, lastReload: null, reloads: true },
  { case: 'offline', online: false, lastReload: null, reloads: false },
  {
    case: 'online, just reloaded for the same reason',
    online: true,
    lastReload: NOW - 1_000,
    reloads: false,
  },
  {
    case: 'online, last reload long ago',
    online: true,
    lastReload: NOW - MISSING_FILE_RELOAD_GUARD_MS - 1,
    reloads: true,
  },
])('reloads for a file that would not load: $case', ({ online, lastReload, reloads }) => {
  const { reload } = failLoad({ online, lastReload })
  expect(reload).toHaveBeenCalledTimes(reloads ? 1 : 0)
})

it('remembers the reload, so the reloaded page does not reload again at once', () => {
  const { stored } = failLoad({ online: true, lastReload: null })
  expect(stored.get('crosstune.missingFileReload')).toBe(String(NOW))
})

it('waits until every screen that holds the reload has let go', () => {
  const releaseFirst = holdMissingFileReload()
  const releaseSecond = holdMissingFileReload()
  releaseFirst()
  releaseFirst()
  expect(failLoad({ online: true, lastReload: null }).reload).not.toHaveBeenCalled()
  releaseSecond()
  expect(failLoad({ online: true, lastReload: null }).reload).toHaveBeenCalledOnce()
})
