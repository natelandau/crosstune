import { describe, expect, it } from 'vitest'
import type { PullRow } from '../api/types'
import { applyPullPage } from '../sync/apply'
import { openTestDb } from '../test/db'
import { serverTune } from '../test/fakeApi'
import { recordingRow, tuneRow } from '../test/rows'
import { isFirstPullPending } from './firstPull'
import type { CrosstuneDb } from './schema'

const page: PullRow[] = [{ table: 'tunes', row: serverTune({ id: 'pulled', server_seq: 1 }) }]

describe('isFirstPullPending', () => {
  it.each<{ device: string; prepare: (db: CrosstuneDb) => Promise<unknown>; pending: boolean }>([
    { device: 'has pulled nothing', prepare: async () => {}, pending: true },
    {
      device: 'holds only the first of several pages',
      prepare: (db) => applyPullPage(db, page, 1, true),
      pending: true,
    },
    {
      device: 'holds every page',
      prepare: async (db) => {
        await applyPullPage(db, page, 1, true)
        await applyPullPage(db, [], 2, false)
      },
      pending: false,
    },
    {
      device: 'pulled an empty account',
      prepare: (db) => applyPullPage(db, [], 0, false),
      pending: false,
    },
    {
      device: 'holds tunes and refreshes every row',
      prepare: async (db) => {
        await db.tunes.put(tuneRow('kept', 'Kept'))
        await applyPullPage(db, page, 1, true)
      },
      pending: false,
    },
    {
      device: 'holds only recordings and waits to refresh every row',
      prepare: (db) => db.recordings.put(recordingRow('kept')),
      pending: false,
    },
  ])('is $pending on a device that $device', async ({ prepare, pending }) => {
    const db = openTestDb()
    await prepare(db)
    expect(await isFirstPullPending(db)).toBe(pending)
  })
})
