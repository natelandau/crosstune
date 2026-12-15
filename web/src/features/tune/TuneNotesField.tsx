import { TUNE_LIMITS } from '../../api/vocabulary'
import { updateUserTune } from '../../commands/tunes'
import { useDb } from '../../db/DbProvider'
import { readUserTune } from '../../db/tunes'
import { NotesField } from '../../ui/form/NotesField'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { NOTES_SECTION } from './tuneScreenCopy'

/** A tune's notes on its page, saved to the musician's own copy of the tune. */
export function TuneNotesField({ tuneId, notes }: { tuneId: string; notes: string | null }) {
  const db = useDb()
  const analytics = useAnalytics()
  return (
    <NotesField
      label={NOTES_SECTION}
      notes={notes}
      limit={TUNE_LIMITS.notes}
      onSave={async (text) => {
        const userTune = await readUserTune(db, tuneId)
        if (userTune) {
          await updateUserTune(db, userTune.id, { notes: text })
        }
      }}
      onEditEnd={() =>
        analytics.send('tune_edited', { fields_changed: ['notes'], tune_id: tuneId })
      }
    />
  )
}
