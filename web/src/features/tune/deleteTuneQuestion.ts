import { tuneDeleteRecordings } from '../../commands/recordings'
import type { CrosstuneDb } from '../../db/schema'
import type { CatalogEntry } from '../../db/types'
import type { ConfirmQuestion } from '../../ui/confirmQuestion'
import { deleteTunesCopy, deleteTunesTitle, deleteTuneTitle } from './deleteTuneMessage'

/**
 * The question that confirms deleting `entries`, with the option to delete the recordings the
 * delete can remove. Read at press time rather than watched, because the count only has to be
 * right for the question being asked.
 */
export async function deleteTunesQuestion(
  db: CrosstuneDb,
  entries: readonly CatalogEntry[],
): Promise<Omit<ConfirmQuestion, 'signal'>> {
  const tuneIds = [...new Set(entries.map((entry) => entry.tune.id))]
  const removed = await tuneDeleteRecordings(db, tuneIds)
  const files = await db.recording_files.bulkGet(removed.map((row) => row.id))
  const only = entries.length === 1 ? entries[0] : undefined
  return {
    title: only ? deleteTuneTitle(only.tune.title) : deleteTunesTitle(entries.length),
    ...deleteTunesCopy(
      entries.length,
      files.map((file) => ({ file })),
    ),
  }
}
