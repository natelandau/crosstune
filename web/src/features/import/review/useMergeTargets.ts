import { useLiveQuery } from 'dexie-react-hooks'
import { useDb } from '../../../db/DbProvider'
import type { LocalRecordingLink } from '../../../db/types'
import type { Question } from './sameName'

/** What the catalog has beside each tune that a question names, by the tune's id. */
export interface MergeTargets {
  links: ReadonlyMap<string, readonly LocalRecordingLink[]>
  recordingCounts: ReadonlyMap<string, number>
}

/** Read the links and recordings of the catalog tunes in the questions. Undefined until read. */
export function useMergeTargets(questions: readonly Question[]): MergeTargets | undefined {
  const db = useDb()
  const ids = new Set(
    questions.flatMap(({ candidates }) =>
      candidates.flatMap((candidate) =>
        candidate.from === 'catalog' ? candidate.tune.tune.id : [],
      ),
    ),
  )
  const idList = [...ids].sort().join()
  return useLiveQuery(async () => {
    const tuneIds = idList === '' ? [] : idList.split(',')
    const [links, recordings] = await Promise.all([
      db.recording_links.where('tune_id').anyOf(tuneIds).toArray(),
      db.recordings.where('tune_id').anyOf(tuneIds).toArray(),
    ])
    const linksByTune = new Map<string, LocalRecordingLink[]>()
    for (const link of links) {
      if (link.deleted_at) continue
      linksByTune.set(link.tune_id, [...(linksByTune.get(link.tune_id) ?? []), link])
    }
    const recordingCounts = new Map<string, number>()
    for (const { tune_id, deleted_at } of recordings) {
      if (deleted_at || !tune_id) continue
      recordingCounts.set(tune_id, (recordingCounts.get(tune_id) ?? 0) + 1)
    }
    return { links: linksByTune, recordingCounts }
  }, [db, idList])
}
