import { renderHook } from '@testing-library/react'
import type { ReactNode } from 'react'
import { expect, it } from 'vitest'
import { deleteRecording } from '../commands/recordings'
import { DbContext } from '../db/DbProvider'
import { useAllRecordings } from '../features/recordings/useAllRecordings'
import { openTestDb } from '../test/db'
import { entitlementRow, oldestRecordings } from '../test/rows'
import { PlayingRecordingsProvider } from './PlayingRecordingsProvider'
import { usePlayingRecordings } from './usePlayingRecordings'

async function setup() {
  const db = openTestDb()
  await db.recordings.bulkPut(oldestRecordings(7))
  await db.entitlements.put(entitlementRow())
  const { result } = renderHook(
    () => ({ playing: usePlayingRecordings(), rows: useAllRecordings() }),
    {
      wrapper: ({ children }: { children: ReactNode }) => (
        <DbContext.Provider value={db}>
          <PlayingRecordingsProvider>{children}</PlayingRecordingsProvider>
        </DbContext.Provider>
      ),
    },
  )
  await expect.poll(() => result.current.playing).toMatchObject({ counted: 7, limit: 5 })
  return { db, result }
}

it('never holds back a recording for having been deleted', async () => {
  const { db, result } = await setup()
  await deleteRecording(db, 'oldest-1')
  await expect.poll(() => result.current.playing.counted).toBe(6)
  expect(result.current.playing.plays('oldest-1')).toBe(false)
  expect(result.current.playing.holdsBack('oldest-1')).toBe(false)
})

it('keeps its answer through a write that changes nothing the plan judges', async () => {
  const { db, result } = await setup()
  const { playing } = result.current
  await db.recordings.update('oldest-2', { label: 'Renamed' })
  await expect.poll(() => result.current.rows?.map((row) => row.label)).toContain('Renamed')
  expect(result.current.playing).toBe(playing)
})
