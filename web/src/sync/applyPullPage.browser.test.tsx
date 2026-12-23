import { expect, it } from 'vitest'
import { getPullCursor } from '../db/meta'
import type { PullRow } from '../api/types'
import { openTestDb } from '../test/db'
import { serverTune } from '../test/fakeApi'
import { applyPullPage } from './apply'
import { writeRevivalHolds } from './revivalHolds'

const PAGE_SIZE = 600

// In a real browser, where IndexedDB commits a transaction that waits on anything but a request.
it.each([
  { page: 'live tunes', heldTuneIds: [], deletedAt: null },
  { page: 'live tunes while a tune waits to come back', heldTuneIds: ['held'], deletedAt: null },
  {
    page: 'deleted tunes while a tune waits to come back',
    heldTuneIds: ['held'],
    deletedAt: '2026-09-11T09:00:00Z',
  },
])('stores a large page of $page in one try', async ({ heldTuneIds, deletedAt }) => {
  const db = openTestDb()
  await writeRevivalHolds(
    db,
    heldTuneIds.map((tune_id) => ({ tune_id, kept_rows: [] })),
  )
  const rows = Array.from({ length: PAGE_SIZE }, (_, index): PullRow => {
    const seq = index + 1
    return {
      table: 'tunes',
      row: serverTune({ id: `tune-${seq}`, server_seq: seq, deleted_at: deletedAt }),
    }
  })
  await applyPullPage(db, rows, PAGE_SIZE)
  expect(await db.tunes.count()).toBe(PAGE_SIZE)
  expect(await getPullCursor(db)).toBe(PAGE_SIZE)
})
