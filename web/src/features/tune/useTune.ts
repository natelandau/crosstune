import { useLiveQuery } from 'dexie-react-hooks'
import { activeByPosition } from '../../commands/write'
import { useDb } from '../../db/DbProvider'
import type { CrosstuneDb } from '../../db/schema'
import { readUserTune } from '../../db/tunes'
import type { LocalRecordingLink, LocalTune, LocalUserTune } from '../../db/types'

export interface TuneView {
  tune: LocalTune
  userTune: LocalUserTune
  links: LocalRecordingLink[]
}

/** A tune with its user tune and links, or null when the tune is gone. */
export async function readTuneView(db: CrosstuneDb, tuneId: string): Promise<TuneView | null> {
  const tune = await db.tunes.get(tuneId)
  if (!tune || tune.deleted_at) return null
  const userTune = await readUserTune(db, tuneId)
  if (!userTune) return null
  const links = activeByPosition(await db.recording_links.where('tune_id').equals(tuneId).toArray())
  return { tune, userTune, links }
}

export function useTune(tuneId: string): TuneView | null | undefined {
  const db = useDb()
  return useLiveQuery(() => readTuneView(db, tuneId), [db, tuneId])
}
