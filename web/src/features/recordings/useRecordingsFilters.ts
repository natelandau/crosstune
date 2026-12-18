import { useLiveQuery } from 'dexie-react-hooks'
import { useCallback } from 'react'
import { useDb } from '../../db/DbProvider'
import { getMeta, META_RECORDINGS_FILTERS, setMeta } from '../../db/meta'
import { usePendingWrite } from '../../ui/usePendingWrite'
import { normalizeRecordingsFilters, type RecordingsFilters } from './recordingsFilters'

/**
 * The Recordings tab's filters, kept per device and undefined until read, with any change still
 * being written already applied, and the function that changes them.
 */
export function useRecordingsFilters(): [
  RecordingsFilters | undefined,
  (patch: Partial<RecordingsFilters>) => void,
] {
  const db = useDb()
  const stored = useLiveQuery(
    // An unreadable row reads as no filters, so a failing store never leaves the tab blank.
    () =>
      getMeta(db, META_RECORDINGS_FILTERS, null).then(normalizeRecordingsFilters, (caught) => {
        console.warn('recordings: could not read the filters', caught)
        return normalizeRecordingsFilters(null)
      }),
    [db],
  )
  // Each patch merges onto the stored row inside its own transaction, so it builds on the
  // previous write rather than on a snapshot read before it.
  const write = useCallback(
    (patch: Partial<RecordingsFilters>) =>
      db.transaction('rw', db.meta, async () => {
        const row = normalizeRecordingsFilters(await getMeta(db, META_RECORDINGS_FILTERS, null))
        await setMeta(db, META_RECORDINGS_FILTERS, { ...row, ...patch })
      }),
    [db],
  )
  const [filters, writePending] = usePendingWrite(stored, write)
  const update = useCallback(
    (patch: Partial<RecordingsFilters>) => {
      writePending(patch).catch((caught: unknown) => {
        // usePendingWrite already shows the stored filters again.
        console.warn('recordings: could not save the filters', caught)
      })
    },
    [writePending],
  )
  return [filters ?? undefined, update]
}
