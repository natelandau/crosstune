import { beforeEach, describe, expect, it } from 'vitest'
import { pendingFor } from '../db/outbox'
import type { CrosstuneDb } from '../db/schema'
import { openTestDb } from '../test/db'
import { recordingRow, tuneRow, userTuneRow } from '../test/rows'
import { renameName } from './names'

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
})

describe('renameName', () => {
  it('renames the name on every live recording, tune, and user tune, and counts a tune once', async () => {
    await db.recordings.bulkPut([
      recordingRow('rec-1', {
        players: 'Bruce, Ed Haley, Rayna Gellert',
        player_names: ['Bruce', 'Ed Haley', 'Rayna Gellert'],
      }),
      recordingRow('rec-gone', {
        players: 'Bruce',
        player_names: ['Bruce'],
        deleted_at: '2026-02-01T00:00:00.000Z',
      }),
      recordingRow('rec-other', { players: 'Ed Haley', player_names: ['Ed Haley'] }),
    ])
    await db.tunes.put(
      tuneRow('tune-1', 'Bonaparte', { composer: 'bruce', composer_names: ['bruce'] }),
    )
    await db.user_tunes.put(
      userTuneRow('ut-1', 'tune-1', { learned_from: 'Bruce', learned_from_names: ['Bruce'] }),
    )

    const counts = await renameName(db, 'Bruce', 'Rayna Gellert')

    expect(counts).toEqual({ recordings: 1, tunes: 1 })
    expect(await db.recordings.get('rec-1')).toMatchObject({
      player_names: ['Rayna Gellert', 'Ed Haley'],
      players: 'Rayna Gellert, Ed Haley',
    })
    expect(await db.tunes.get('tune-1')).toMatchObject({
      composer_names: ['Rayna Gellert'],
      composer: 'Rayna Gellert',
    })
    expect(await db.user_tunes.get('ut-1')).toMatchObject({
      learned_from_names: ['Rayna Gellert'],
      learned_from: 'Rayna Gellert',
    })
    expect((await db.recordings.get('rec-gone'))?.player_names).toEqual(['Bruce'])
    expect(await pendingFor(db, 'recordings', 'rec-1')).toBeDefined()
    expect(await pendingFor(db, 'tunes', 'tune-1')).toBeDefined()
    expect(await pendingFor(db, 'user_tunes', 'ut-1')).toBeDefined()
    expect(await pendingFor(db, 'recordings', 'rec-gone')).toBeUndefined()
    expect(await pendingFor(db, 'recordings', 'rec-other')).toBeUndefined()
  })
})
