import { useEffect, useState } from 'react'
import { useLatest } from '../ui/useLatest'
import { useOnline, useSyncEngine } from './SyncProvider'

export type ItemPresence = 'loading' | 'present' | 'gone'

/**
 * Decide whether a page's item is gone, so a list, tune, or recording page never leaves for an
 * item this device has not pulled yet, such as one opened by address before the first pull or
 * one made on another device since the last sync. An item the local read misses is gone only
 * once a sync run that started after the miss has ended, failed or not, and a fresh read still
 * misses it. Offline, the local read decides at once.
 *
 * `found` is the page's live local read: undefined while it reads. `readFound` reads the same
 * thing once more, since the page's live read can lag behind the rows a sync just wrote.
 */
export function useItemPresence(
  found: boolean | undefined,
  readFound: () => Promise<boolean>,
): ItemPresence {
  const engine = useSyncEngine()
  const online = useOnline()
  const readFoundRef = useLatest(readFound)
  const [syncedMissing, setSyncedMissing] = useState(false)
  const missing = found === false

  useEffect(() => {
    if (!missing || !online) return
    // Counted before asking, so a run already in flight, which may have pulled before the item
    // existed, does not count. A stopped engine runs nothing now; its next run counts.
    const awaited = engine.syncRunsStarted() + 1
    let current = true
    let reading = false
    const judge = () => {
      if (reading || engine.syncRunsEnded() < awaited) return
      reading = true
      void readFoundRef
        .current()
        // A failed read leaves the page's own read as the answer.
        .catch((error: unknown) => {
          console.warn('item presence: local read failed', error)
          return false
        })
        .then((stillFound) => {
          reading = false
          if (current && !stillFound) setSyncedMissing(true)
        })
    }
    const unsubscribe = engine.subscribe(judge)
    engine.sync().catch((error: unknown) => {
      console.warn('item presence: sync rejected', error)
    })
    return () => {
      current = false
      unsubscribe()
    }
  }, [engine, missing, online, readFoundRef])

  if (found === undefined) return 'loading'
  if (found) return 'present'
  return !online || syncedMissing ? 'gone' : 'loading'
}
