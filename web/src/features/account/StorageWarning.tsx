import { useEffect, useState } from 'react'
import { createSharedLiveQuery } from '../../db/sharedLiveQuery'
import { listWorkServerLacks } from '../../db/unsentWork'
import { runsStandalone } from '../../platform/installOffer'
import { matches } from '../../platform/mediaQuery'
import { onStorageAsked, storageIsKept } from '../../platform/storage'
import { useOnline } from '../../sync/SyncProvider'
import { STORAGE_WARNING_DESKTOP, STORAGE_WARNING_HOME_SCREEN } from './keptDataCopy'

const useWorkWaits = createSharedLiveQuery(
  async (db) => (await listWorkServerLacks(db)).length > 0,
  (next, previous) => next === previous,
)

/** Whether the browser may clear this origin's storage: false until it says it does not keep it. */
function useBrowserMayClear(): boolean {
  const [kept, setKept] = useState<boolean | null>(null)
  useEffect(() => {
    let current = true
    const read = () =>
      void storageIsKept().then((answer) => {
        if (current) setKept(answer)
      })
    read()
    const stopListening = onStorageAsked(read)
    return () => {
      current = false
      stopListening()
    }
  }, [])
  return kept === false
}

/**
 * Warns that the browser may clear recordings and scans the server does not hold yet. Shows only
 * while such work waits, the device is offline, and the browser has not agreed to keep storage.
 * Online, the work uploads or its own row says why it cannot, so no warning is needed. On a touch
 * device that runs in the browser, it also points to the Home Screen, where clearing does not
 * apply.
 */
export function StorageWarning() {
  const workWaits = useWorkWaits() ?? false
  const online = useOnline()
  const mayClear = useBrowserMayClear()
  if (!workWaits || online || !mayClear) return null
  const offerHomeScreen = matches('(pointer: coarse)') && !runsStandalone()
  return (
    <p role="status" className="t-caption text-secondary m-0 px-4 py-2">
      {offerHomeScreen ? STORAGE_WARNING_HOME_SCREEN : STORAGE_WARNING_DESKTOP}
    </p>
  )
}
