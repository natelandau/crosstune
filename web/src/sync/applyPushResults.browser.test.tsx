import { expect, it } from 'vitest'
import { createTune } from '../commands/tunes'
import { pendingBatch, PUSH_BATCH_SIZE } from '../db/outbox'
import type { ChangeResult } from '../api/types'
import { openTestDb } from '../test/db'
import { serverTune } from '../test/fakeApi'
import { applyPushResults } from './apply'

const TUNE_COUNT = 250

// In a real browser, where IndexedDB commits a transaction that waits on anything but a request.
it('settles a large batch of pushed tunes in one try', async () => {
  const db = openTestDb()
  for (let index = 0; index < TUNE_COUNT; index++) {
    await createTune(
      db,
      { composer_names: [], title: `Tune ${index}` },
      { learned_from_names: [], status: 'known' },
    )
  }
  const batch = await pendingBatch(db, PUSH_BATCH_SIZE)
  const sent = batch.filter((entry) => entry.table === 'tunes')
  const results = sent.map((entry): ChangeResult => ({
    table: 'tunes',
    id: entry.row_id,
    status: 'applied',
    row: { ...serverTune({ id: entry.row_id, updated_at: entry.updated_at }) },
  }))
  const { settled } = await applyPushResults(db, sent, results)
  expect(settled).toBe(TUNE_COUNT)
})
