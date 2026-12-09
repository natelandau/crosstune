import { useListPlayback, type ListPlaybackActive } from './useListPlayback'
import { isPlaying, usePlayer } from './usePlayer'

/** Whether `active` is a list still playing, not one stopped with a message to show. */
export function isListRunning(active: ListPlaybackActive | null): active is ListPlaybackActive {
  return active !== null && active.message === null
}

/** Whether a running list plays `recordingId` now, so the list leads its playback. */
export function useListPlaysRecording(recordingId: string): boolean {
  const player = usePlayer()
  const { active } = useListPlayback()
  return isPlaying(player, { kind: 'recording', id: recordingId }) && isListRunning(active)
}
