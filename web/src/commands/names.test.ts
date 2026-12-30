import { beforeEach, describe, expect, it } from 'vitest'
import { pendingFor } from '../db/outbox'
import type { CrosstuneDb } from '../db/schema'
import { openTestDb } from '../test/db'
import { recordingRow, tuneRow, userTuneRow } from '../test/rows'
import { updateTunes } from './bulk'
import { renameName } from './names'
import { updateRecording } from './recordings'
import { createTune } from './tunes'

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
})

describe('renameName', () => {
  it.each([
    {
      rename: 'into another name the list holds',
      players: ['Bruce', 'Ed Haley', 'Rayna Gellert'],
      from: 'Bruce',
      to: 'Rayna Gellert',
      renamed: ['Rayna Gellert', 'Ed Haley'],
    },
    {
      rename: 'to another case of a name the list holds in both spellings',
      players: ['Rayna Gellert', 'Ed Haley', 'rayna gellert'],
      from: 'Rayna Gellert',
      to: 'rayna gellert',
      renamed: ['rayna gellert', 'Ed Haley'],
    },
  ])(
    'renames $rename on every live recording, tune, and user tune, counting a tune once',
    async ({ players, from, to, renamed }) => {
      await db.recordings.bulkPut([
        recordingRow('rec-1', { players: players.join(', '), player_names: players }),
        recordingRow('rec-gone', {
          players: from,
          player_names: [from],
          deleted_at: '2026-02-01T00:00:00.000Z',
        }),
        recordingRow('rec-other', { players: 'Ed Haley', player_names: ['Ed Haley'] }),
      ])
      await db.tunes.put(tuneRow('tune-1', 'Bonaparte', { composer: from, composer_names: [from] }))
      await db.user_tunes.put(
        userTuneRow('ut-1', 'tune-1', { learned_from: from, learned_from_names: [from] }),
      )

      const counts = await renameName(db, from, to)

      expect(counts).toEqual({ recordings: 1, tunes: 1 })
      expect(await db.recordings.get('rec-1')).toMatchObject({
        player_names: renamed,
        players: renamed.join(', '),
      })
      expect(await db.tunes.get('tune-1')).toMatchObject({ composer_names: [to], composer: to })
      expect(await db.user_tunes.get('ut-1')).toMatchObject({
        learned_from_names: [to],
        learned_from: to,
      })
      expect((await db.recordings.get('rec-gone'))?.player_names).toEqual([from])
      expect(await pendingFor(db, 'recordings', 'rec-1')).toBeDefined()
      expect(await pendingFor(db, 'tunes', 'tune-1')).toBeDefined()
      expect(await pendingFor(db, 'user_tunes', 'ut-1')).toBeDefined()
      expect(await pendingFor(db, 'recordings', 'rec-gone')).toBeUndefined()
      expect(await pendingFor(db, 'recordings', 'rec-other')).toBeUndefined()
    },
  )

  it.each(['', '  ', 'Bruce Molsky, Rayna Gellert'])(
    'refuses to rename to %j and writes nothing',
    async (to) => {
      await db.recordings.put(recordingRow('rec-1', { players: 'Bruce', player_names: ['Bruce'] }))
      await expect(renameName(db, 'Bruce', to)).rejects.toThrow()
      expect((await db.recordings.get('rec-1'))?.player_names).toEqual(['Bruce'])
      expect(await pendingFor(db, 'recordings', 'rec-1')).toBeUndefined()
    },
  )

  it('leaves the typed names out of the error, which can be reported', async () => {
    const renamed = renameName(db, 'Bruce', 'Bruce Molsky, Rayna Gellert')
    await expect(renamed).rejects.toThrow(/^(?!.*(Bruce|Molsky|Rayna|Gellert))/s)
  })
})

describe('name limits', () => {
  const longName = 'a'.repeat(201)
  const manyNames = Array.from({ length: 51 }, (_, index) => `Player ${index}`)

  it.each([
    {
      write: 'players over 200 characters',
      run: () => updateRecording(db, 'rec-1', { player_names: [longName] }),
    },
    {
      write: 'more than 50 players',
      run: () => updateRecording(db, 'rec-1', { player_names: manyNames }),
    },
    { write: 'a rename to over 200 characters', run: () => renameName(db, 'Bruce', longName) },
    {
      write: 'a batch add past 50 composers',
      run: async () => {
        const { userTuneId } = await createTune(
          db,
          { title: 'Bonaparte', composer_names: manyNames.slice(0, 50) },
          { status: 'learning', learned_from_names: [] },
        )
        await updateTunes(db, [userTuneId], {
          tune: { composer_names: { add: ['Ed Haley'], remove: [] } },
        })
      },
    },
    {
      write: 'a new tune learned from more than 50 people',
      run: () =>
        createTune(
          db,
          { title: 'Bonaparte', composer_names: [] },
          { status: 'learning', learned_from_names: manyNames },
        ),
    },
  ])('refuses $write and writes nothing', async ({ run }) => {
    await db.recordings.put(recordingRow('rec-1', { players: 'Bruce', player_names: ['Bruce'] }))
    await expect(run()).rejects.toThrow(/at most (200|50) .*, got \d+$/)
    const lists = [
      ...(await db.recordings.toArray()).map((r) => r.player_names),
      ...(await db.tunes.toArray()).map((t) => t.composer_names),
      ...(await db.user_tunes.toArray()).map((u) => u.learned_from_names),
    ]
    expect(lists.filter((names) => names.length > 50 || names.some((n) => n.length > 200))).toEqual(
      [],
    )
    expect(await pendingFor(db, 'recordings', 'rec-1')).toBeUndefined()
  })
})
