import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { getLocalOnlyRows, addLocalOnlyRows } from '../db/meta'
import { pendingFor } from '../db/outbox'
import type { CrosstuneDb } from '../db/schema'
import { openTestDb } from '../test/db'
import { loopRow, recordingFile, recordingRow } from '../test/rows'
import { deleteCascading } from './cascade'
import { addToList, createList } from './lists'
import { createTune } from './tunes'
import { recordingTx } from './write'

const AT = '2026-11-30T12:00:00.000Z'

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date('2026-11-30T10:00:00.000Z'))
})

afterEach(() => {
  vi.useRealTimers()
})

function remove(table: Parameters<typeof deleteCascading>[1], id: string) {
  return recordingTx(db, async () => deleteCascading(db, table, id, AT))
}

describe('deleteCascading', () => {
  it('a tune delete unfiles its recordings and names none of them', async () => {
    const { tuneId, userTuneId } = await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    const listId = await createList(db, 'Reels')
    const itemId = await addToList(db, listId, userTuneId)
    await db.recordings.put(recordingRow('rec-1', { tune_id: tuneId, server_seq: 4 }))
    await db.recording_loops.put(loopRow({ id: 'loop-1', recording_id: 'rec-1' }))

    const refs = await remove('tunes', tuneId)

    expect(refs).toEqual([
      { table: 'list_items', id: itemId },
      { table: 'user_tunes', id: userTuneId },
    ])
    expect(await db.recordings.get('rec-1')).toEqual(recordingRow('rec-1', { server_seq: 4 }))
    expect(await pendingFor(db, 'recordings', 'rec-1')).toBeUndefined()
    expect((await db.recording_loops.get('loop-1'))?.deleted_at).toBeNull()
    expect((await pendingFor(db, 'tunes', tuneId))?.cascaded).toEqual(refs)
  })

  it('an unfiled recording keeps its file and queued upload', async () => {
    const { tuneId } = await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    const recording = recordingRow('rec-1', { tune_id: tuneId, state: 'pending_upload' })
    await recordingTx(db, async () => {
      await db.recordings.put(recording)
      await db.outbox.add({
        table: 'recordings',
        row_id: 'rec-1',
        op: 'upsert',
        updated_at: recording.updated_at,
        data: { tune_id: tuneId },
      })
      await db.recording_files.put(recordingFile('rec-1', { blob: new Blob(['ab']), bytes: 2 }))
      await addLocalOnlyRows(db, ['rec-1'])
    })
    const queued = await pendingFor(db, 'recordings', 'rec-1')

    await remove('tunes', tuneId)

    expect(await pendingFor(db, 'recordings', 'rec-1')).toEqual(queued)
    expect((await db.recording_files.get('rec-1'))?.bytes).toBe(2)
    expect(await recordingTx(db, async () => getLocalOnlyRows(db))).toEqual(new Set(['rec-1']))
  })
})
