import { useMemo, useSyncExternalStore, type ReactNode } from 'react'
import { useDb } from '../db/DbProvider'
import { createSharedLiveQuery } from '../db/sharedLiveQuery'
import { areSameCountedRecordings, playingRecordings } from './playingRecordings'
import { useEntitlementOrNull, usePlanOrUnknown } from './usePlan'
import {
  PlayingRecordingsContext,
  UNREAD_PLAYING_RECORDINGS,
  type PlayingRecordingsRead,
} from './usePlayingRecordings'

// Every reader renders again on a new answer, so a write that no plan judges, such as a rename,
// keeps the rows it had.
const useRecordingRows = createSharedLiveQuery(
  (db) => db.recordings.toArray(),
  areSameCountedRecordings,
)

/**
 * Reads the account's recordings once for everything that asks which of them play. Mount it above
 * the player, whose `play` runs inside the tap and cannot wait for a read.
 */
export function PlayingRecordingsProvider({ children }: { children: ReactNode }) {
  const rows = useRecordingRows.sharedFor(useDb())
  // Read from the store, since the hook throws a failed read and this sits above every error
  // boundary.
  const { value, failure } = useSyncExternalStore(rows.subscribe, rows.get)
  const limit = usePlanOrUnknown().recordingLimit
  const planRead = useEntitlementOrNull() !== undefined
  const read = useMemo<PlayingRecordingsRead>(
    () => ({
      playing: value && !failure ? playingRecordings(value, limit) : UNREAD_PLAYING_RECORDINGS,
      settled: planRead && (value !== undefined || failure !== undefined),
    }),
    [value, failure, limit, planRead],
  )
  return <PlayingRecordingsContext value={read}>{children}</PlayingRecordingsContext>
}
