import { useLiveQuery } from 'dexie-react-hooks'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import { useDb } from '../../db/DbProvider'
import { useOnline } from '../../sync/SyncProvider'
import { playableMedia, readTuneMedia, sourceFor, type RowSource } from '../lists/useListRowSource'
import { playsOrLoaded } from './useRecordingHeldBack'

/**
 * What a tune's Play plays: null when it has nothing, undefined while it is being read. Only
 * what can play or open now counts, so a pin or the Play first order passes over a recording
 * with no audio here and none the player can fetch. The recording `loadedRecordingId` names
 * always counts, so its Stop stays while it plays.
 */
export function useTuneSource(
  tuneId: string,
  loadedRecordingId: string | null = null,
): RowSource | null | undefined {
  const db = useDb()
  const { plays } = usePlayingRecordings()
  const online = useOnline()
  const read = useLiveQuery(async () => {
    const [media, userTunes] = await Promise.all([
      readTuneMedia(db, [tuneId]),
      db.user_tunes.where('tune_id').equals(tuneId).toArray(),
    ])
    return {
      userTune: userTunes.find((row) => !row.deleted_at),
      media: media.get(tuneId) ?? { views: [], links: [] },
    }
  }, [db, tuneId])
  if (!read) return undefined
  const { userTune, media } = read
  return sourceFor({
    tuneId,
    pin: {
      recordingId: userTune?.play_recording_id ?? null,
      linkId: userTune?.play_link_id ?? null,
    },
    media: playableMedia(media, { online, loadedRecordingId }),
    plays: playsOrLoaded(plays, loadedRecordingId),
  })
}
