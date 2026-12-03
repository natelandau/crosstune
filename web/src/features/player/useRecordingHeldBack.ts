import { useMemo } from 'react'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import { usePlayer } from './usePlayer'

/**
 * `plays`, and the recording the player holds. The player keeps a recording that lost its place,
 * so its Pause and Stop must stay within reach.
 */
export function playsOrLoaded(
  plays: (recordingId: string) => boolean,
  loadedRecordingId: string | null,
): (recordingId: string) => boolean {
  return (id) => id === loadedRecordingId || plays(id)
}

/** Whether the plan is why a recording's own controls do not play it, which the player's loaded
 * recording never is. Every lock and Plan overlay asks it. */
export function useRecordingHeldBack(): (recordingId: string) => boolean {
  const { holdsBack } = usePlayingRecordings()
  const { item } = usePlayer()
  const loadedId = item?.kind === 'recording' ? item.id : null
  return useMemo(() => (id) => id !== loadedId && holdsBack(id), [holdsBack, loadedId])
}
