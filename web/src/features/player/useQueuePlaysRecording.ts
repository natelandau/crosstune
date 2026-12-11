import { usePlaybackQueue } from './usePlaybackQueue'
import { isPlaying, usePlayer } from './usePlayer'

/** Whether a running queue plays `recordingId` now, so the queue leads its playback. */
export function useQueuePlaysRecording(recordingId: string): boolean {
  const player = usePlayer()
  const { active } = usePlaybackQueue()
  return isPlaying(player, { kind: 'recording', id: recordingId }) && active !== null
}
