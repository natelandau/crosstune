import { renderHook, waitFor } from '@testing-library/react'
import type { ReactNode } from 'react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { createTune } from '../../commands/tunes'
import { DbContext } from '../../db/DbProvider'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { linkRow, recordingRow } from '../../test/rows'
import { useCatalog } from './useCatalog'

let db: CrosstuneDb

beforeEach(async () => {
  db = openTestDb()
  await createTune(
    db,
    { composer_names: [], title: "Soldier's Joy" },
    { learned_from_names: [], status: 'known' },
  )
})

function wrapper({ children }: { children: ReactNode }) {
  return <DbContext.Provider value={db}>{children}</DbContext.Provider>
}

describe('useCatalog', () => {
  it('marks a tune as having audio only while a recording or link of it is live', async () => {
    const tuneId = (await db.tunes.toArray())[0]!.id
    const { result } = renderHook(() => useCatalog(true, { withAudio: true }), { wrapper })
    await waitFor(() => expect(result.current).toHaveLength(1))
    expect(result.current![0]!.hasAudio).toBe(false)
    await db.recordings.put(recordingRow('r1', { tune_id: tuneId, deleted_at: 't' }))
    await db.recording_links.put(linkRow('l1', tuneId))
    await waitFor(() => expect(result.current![0]!.hasAudio).toBe(true))
    await db.recording_links.update('l1', { deleted_at: 't' })
    await waitFor(() => expect(result.current![0]!.hasAudio).toBe(false))
  })

  it('leaves recordings and links unread unless audio is asked for', async () => {
    const tuneId = (await db.tunes.toArray())[0]!.id
    await db.recording_links.put(linkRow('l1', tuneId))
    const reads = vi.spyOn(db.recordings, 'where')
    const { result } = renderHook(() => useCatalog(), { wrapper })
    await waitFor(() => expect(result.current).toHaveLength(1))
    expect(result.current![0]).not.toHaveProperty('hasAudio')
    expect(reads).not.toHaveBeenCalled()
  })

  it('ignores a recording filed under no tune', async () => {
    await db.recordings.put(recordingRow('r1', { tune_id: null }))
    const { result } = renderHook(() => useCatalog(true, { withAudio: true }), { wrapper })
    await waitFor(() => expect(result.current).toHaveLength(1))
    expect(result.current![0]!.hasAudio).toBe(false)
  })

  it('reads every tune with its user row', async () => {
    const { result } = renderHook(() => useCatalog(), { wrapper })
    await waitFor(() => expect(result.current).toHaveLength(1))
    expect(result.current![0]!.tune.title).toBe("Soldier's Joy")
  })

  it('pauses the query while disabled, and runs it once enabled', async () => {
    const reads = vi.spyOn(db.tunes, 'toArray')
    // An enabled twin mounts in the same commit, so once its read lands the disabled query has
    // had the same chance to run, and the single read is the twin's alone.
    const { result, rerender } = renderHook(
      ({ on }: { on: boolean }) => ({ gated: useCatalog(on), twin: useCatalog(true) }),
      { wrapper, initialProps: { on: false } },
    )
    await waitFor(() => expect(result.current.twin).toHaveLength(1))
    expect(reads).toHaveBeenCalledTimes(1)
    expect(result.current.gated).toBeUndefined()
    rerender({ on: true })
    await waitFor(() => expect(result.current.gated).toHaveLength(1))
    expect(reads).toHaveBeenCalledTimes(2)
  })
})
