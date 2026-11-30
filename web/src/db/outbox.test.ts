import * as Sentry from '@sentry/react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { openTestDb } from '../test/db'
import { MAX_CASCADED_ROWS } from '../api/vocabulary'
import { enqueue, pendingFor } from './outbox'
import type { CrosstuneDb } from './schema'
import type { RowRef } from './types'

vi.mock('@sentry/react', { spy: true })

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
  vi.mocked(Sentry.captureMessage).mockClear()
})

function loopRefs(from: number, count: number): RowRef[] {
  return Array.from({ length: count }, (_, i) => ({
    table: 'recording_loops',
    id: `loop-${from + i}`,
  }))
}

function tuneDelete(cascaded: RowRef[]) {
  return {
    table: 'tunes' as const,
    row_id: 't1',
    op: 'delete' as const,
    updated_at: '2026-09-25T12:00:00.000Z',
    data: null,
    cascaded,
  }
}

describe('enqueue cascaded refs', () => {
  it('keeps at most the refs one change may carry, and reports the cut once', async () => {
    await enqueue(db, tuneDelete(loopRefs(0, MAX_CASCADED_ROWS - 1)))
    await enqueue(db, tuneDelete(loopRefs(MAX_CASCADED_ROWS - 1, 3)))
    await enqueue(db, tuneDelete(loopRefs(MAX_CASCADED_ROWS + 2, 5)))

    const kept = (await pendingFor(db, 'tunes', 't1'))?.cascaded
    expect(kept).toHaveLength(MAX_CASCADED_ROWS)
    expect(kept).toEqual(loopRefs(0, MAX_CASCADED_ROWS))
    await expect.poll(() => vi.mocked(Sentry.captureMessage).mock.calls.length).toBe(1)
    expect(Sentry.captureMessage).toHaveBeenCalledWith('sync: cascaded rows cut', {
      level: 'warning',
      extra: { table: 'tunes', id: 't1', count: MAX_CASCADED_ROWS + 2 },
    })
  })

  it('reports no cut from a write that rolls back', async () => {
    await enqueue(db, tuneDelete(loopRefs(0, MAX_CASCADED_ROWS - 1)))

    await expect(
      db.transaction('rw', db.outbox, async () => {
        await enqueue(db, tuneDelete(loopRefs(MAX_CASCADED_ROWS - 1, 2)))
        throw new Error('rolled back')
      }),
    ).rejects.toThrow('rolled back')

    expect(Sentry.captureMessage).not.toHaveBeenCalled()
    expect((await pendingFor(db, 'tunes', 't1'))?.cascaded).toHaveLength(MAX_CASCADED_ROWS - 1)
  })
})
