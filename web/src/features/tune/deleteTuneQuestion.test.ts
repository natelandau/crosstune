import { describe, expect, it } from 'vitest'
import { openTestDb } from '../../test/db'
import { recordingFile, recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import { deleteTunesCopy } from './deleteTuneMessage'
import { deleteTunesQuestion } from './deleteTuneQuestion'

const tune = tuneRow('t1', 'Old Joe Clark')
const userTune = userTuneRow('u-t1', 't1')
const heldParent = recordingRow('parent', {
  tune_id: 't1',
  state: 'ready',
  split_id: 's1',
  split_size: 2,
})
const waitingPiece = recordingRow('piece', {
  state: 'processing',
  split_from_id: 'parent',
  created_by_split_id: 's1',
})

describe('deleteTunesQuestion', () => {
  it('offers no option when every recording is held', async () => {
    const db = openTestDb()
    await db.recordings.bulkPut([heldParent, waitingPiece])

    const question = await deleteTunesQuestion(db, [{ tune, userTune }])

    expect(question.option).toBeUndefined()
  })

  it('counts only the recordings the delete can remove in its option', async () => {
    const db = openTestDb()
    await db.recordings.bulkPut([
      heldParent,
      waitingPiece,
      recordingRow('other', { tune_id: 't1', state: 'ready' }),
    ])
    await db.recording_files.bulkPut([
      recordingFile('parent', { local_state: 'captured' }),
      recordingFile('other', { local_state: 'uploaded' }),
    ])

    const question = await deleteTunesQuestion(db, [{ tune, userTune }])

    expect(question.option).toEqual(
      deleteTunesCopy(1, [{ file: { local_state: 'uploaded' } }]).option,
    )
  })
})
