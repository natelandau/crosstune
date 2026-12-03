import { renderHook } from '@testing-library/react'
import type { ReactNode } from 'react'
import { expect, it } from 'vitest'
import { deleteScan } from '../../commands/scans'
import { DbContext } from '../../db/DbProvider'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { scanRow } from '../../test/rows'
import { useTunesWithScans } from './useScans'

async function seed(db: CrosstuneDb) {
  await db.scans.bulkPut([
    scanRow('b1', 'tb', { created_at: '2026-02-01T00:00:00.000Z' }),
    scanRow('a2', 'ta', { created_at: '2026-01-01T00:00:00.000Z' }),
    scanRow('a1', 'ta', { created_at: '2026-01-01T00:00:00.000Z' }),
    scanRow('gone', 'tc', {
      created_at: '2025-01-01T00:00:00.000Z',
      deleted_at: '2026-03-01T00:00:00.000Z',
    }),
  ])
}

it('lists every tune with live scans, and drops a tune once its scans are gone', async () => {
  const db = openTestDb()
  await seed(db)
  const wrapper = ({ children }: { children: ReactNode }) => (
    <DbContext.Provider value={db}>{children}</DbContext.Provider>
  )
  const { result } = renderHook(() => useTunesWithScans(), { wrapper })
  await expect.poll(() => [...result.current].sort()).toEqual(['ta', 'tb'])
  await deleteScan(db, 'b1')
  await expect.poll(() => [...result.current]).toEqual(['ta'])
})
