import { expect, it } from 'vitest'
import type { ChangeResult } from '../api/types'
import { createTune, updateTune } from '../commands/tunes'
import { enqueue, pendingBatch, PUSH_BATCH_SIZE } from '../db/outbox'
import type { CrosstuneDb } from '../db/schema'
import { openTestDb } from '../test/db'
import { serverRecording, serverTune } from '../test/fakeApi'
import { recordingRow } from '../test/rows'
import { applyPushResults } from './apply'

const ROW_COUNT = 250
const EDITED_AT = '2026-12-01T10:00:00.000Z'

const newTune = (db: CrosstuneDb, title: string) =>
  createTune(db, { composer_names: [], title }, { learned_from_names: [], status: 'known' })

async function editManyTunes(db: CrosstuneDb): Promise<void> {
  for (let index = 0; index < ROW_COUNT; index++) await newTune(db, `Tune ${index}`)
}

/** Edits of recordings filed under a tune here, which another device's tune delete unfiled. */
async function editManyRecordingsUnfiledElsewhere(db: CrosstuneDb): Promise<void> {
  const { tuneId } = await newTune(db, 'Deleted elsewhere')
  await updateTune(db, tuneId, { title: 'Edited' })
  for (let index = 0; index < ROW_COUNT; index++) {
    const id = `recording-${index}`
    await db.recordings.put({ ...recordingRow(id), tune_id: tuneId, updated_at: EDITED_AT })
    await enqueue(db, {
      table: 'recordings',
      row_id: id,
      op: 'upsert',
      updated_at: EDITED_AT,
      data: { label: 'Edited' },
    })
  }
}

// In a real browser, where IndexedDB commits a transaction that waits on anything but a request.
it.each([
  { changes: 'tunes', edit: editManyTunes },
  { changes: 'recordings unfiled on the server', edit: editManyRecordingsUnfiledElsewhere },
])('settles a large batch of $changes in one try', async ({ edit }) => {
  const db = openTestDb()
  await edit(db)
  const sent = (await pendingBatch(db, PUSH_BATCH_SIZE)).filter(
    ({ table }) => table === 'tunes' || table === 'recordings',
  )
  const results = sent.map((entry): ChangeResult => {
    const row = { id: entry.row_id, updated_at: entry.updated_at }
    return entry.table === 'tunes'
      ? { table: 'tunes', id: entry.row_id, status: 'applied', row: serverTune(row) }
      : {
          table: 'recordings',
          id: entry.row_id,
          status: 'applied',
          row: serverRecording({ ...row, tune_id: null }),
        }
  })
  const { settled } = await applyPushResults(db, sent, results)
  expect(sent.length).toBeGreaterThanOrEqual(ROW_COUNT)
  expect(settled).toBe(sent.length)
})
