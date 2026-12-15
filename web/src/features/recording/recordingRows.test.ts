import { expect, it } from 'vitest'
import { recordingRow } from '../../test/rows'
import type { RecordingView } from '../recordings/useRecordings'
import { recordingRows } from './recordingRows'

const viewOf = (tuneId: string | null): RecordingView => ({
  recording: recordingRow('r1', { tune_id: tuneId }),
  file: undefined,
  tuneId,
  tuneTitle: tuneId ? 'Old Joe Clark' : null,
  tuneKey: null,
  holdsSplitAudio: false,
})

it.each([
  { case: 'filed', tuneId: 't1', ids: ['tune', 'recorded', 'players'] },
  { case: 'unfiled', tuneId: null, ids: ['recorded', 'players'] },
])('a $case recording shows its rows in order', ({ tuneId, ids }) => {
  const rows = recordingRows(viewOf(tuneId), { openTune: () => {} })
  expect(rows.map((row) => row.id)).toEqual(ids)
})
