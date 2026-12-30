import { beforeEach, describe, expect, it } from 'vitest'
import type { Instrument } from '../../api/vocabulary'
import { activeLinksForTune, addLink, removeLink, type LinkInput } from '../../commands/links'
import { activeItems, addToList, createList, removeFromList } from '../../commands/lists'
import { LIST_NAME_REQUIRED, LIST_NOT_FOUND, NOTHING_TO_IMPORT } from '../../commands/messages'
import { setInstruments, settingsId } from '../../commands/settings'
import {
  createTune,
  deleteTune,
  setArchived,
  updateTune,
  type TuneInput,
  type UserTuneInput,
} from '../../commands/tunes'
import { pendingFor } from '../../db/outbox'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { foundTune, type FoundTune } from './foundTune'
import {
  importTunes,
  TuneGoneError,
  UnansweredNameError,
  type ImportPlan,
  type PlannedTune,
} from './importTunes'

const USER = 'user_1'
const YOUTUBE: LinkInput = {
  url: 'https://youtu.be/dQw4w9WgXcQ?si=abc',
  provider: 'youtube',
  provider_ref: 'dQw4w9WgXcQ',
}
const YOUTUBE_STORED = 'https://www.youtube.com/watch?v=dQw4w9WgXcQ'
const PAGE: LinkInput = { url: 'http://example.com/a?utm_source=x', provider: 'other' }
const PAGE_STORED = 'https://example.com/a'

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
})

const newTune = (
  title: string,
  tune: Partial<TuneInput> = {},
  userTune: Partial<UserTuneInput> = {},
  links: LinkInput[] = [],
): PlannedTune => ({
  row: title,
  kind: 'new',
  ownTitles: [title],
  tune: { composer_names: [], ...tune, title },
  userTune: { learned_from_names: [], status: 'want_to_learn', ...userTune },
  links,
})

const merge = (
  row: string,
  userTuneId: string,
  fields: Partial<FoundTune> = {},
  links: LinkInput[] = [],
): PlannedTune => ({ row, kind: 'merge', userTuneId, found: foundTune(row, fields), links })

const plan = (tunes: PlannedTune[], fields: Partial<ImportPlan> = {}): ImportPlan => ({
  tunes,
  list: { kind: 'none' },
  turnOn: [],
  settingsUserId: USER,
  reviewedUserTuneIds: new Set(),
  ...fields,
})

const catalogTune = (title: string, tune: Partial<TuneInput> = {}) =>
  createTune(
    db,
    { composer_names: [], ...tune, title },
    { learned_from_names: [], status: 'known' },
  )

/** Everything stored on the device, to show that a refused import changed nothing. */
const stored = () => Promise.all(db.tables.map((table) => table.toArray()))

const urlsOf = async (tuneId: string) =>
  (await activeLinksForTune(db, tuneId)).map((link) => link.url)

describe('importTunes', () => {
  it('adds, merges, and lists in one write, in order', async () => {
    const existing = await catalogTune('Lost Girl', { key: 'A' })
    await addLink(db, existing.tuneId, { ...YOUTUBE, url: YOUTUBE_STORED })
    await db.outbox.clear()

    const result = await importTunes(
      db,
      plan(
        [
          newTune(
            'Sally Ann',
            {
              alternate_titles: ['Sally'],
              key: 'D',
              modes: ['major'],
              tunings: { violin: { tuning: 'ADAE' } },
              composer_names: ['Ed Haley'],
            },
            { status: 'learning', learned_from_names: ['Tom'], notes: 'Two parts' },
            [YOUTUBE, PAGE],
          ),
          merge(
            'Lost Girl',
            existing.userTuneId,
            {
              genre: 'Old-time',
              tunings: { guitar: 'DADGAD' },
              capos: { guitar: 2, mandolin: 3 },
              learnedFromNames: ['Ann'],
              status: 'learning',
            },
            [YOUTUBE, PAGE],
          ),
          newTune('Angeline'),
        ],
        { list: { kind: 'new', name: 'Jam' } },
      ),
    )
    expect(result).toMatchObject({ added: 2, merged: 1, listCreated: true })

    const [sallyAnn, lostGirl, angeline] = await Promise.all(
      result.userTuneIds.map(async (id) => {
        const userTune = (await db.user_tunes.get(id))!
        return { userTune, tune: (await db.tunes.get(userTune.tune_id))! }
      }),
    )
    expect(sallyAnn).toMatchObject({
      tune: {
        title: 'Sally Ann',
        alternate_titles: ['Sally'],
        key: 'D',
        modes: ['major'],
        tunings: { violin: { tuning: 'ADAE' } },
        composer_names: ['Ed Haley'],
      },
      userTune: { status: 'learning', learned_from_names: ['Tom'], notes: 'Two parts' },
    })
    expect(await urlsOf(sallyAnn!.tune.id)).toEqual([YOUTUBE_STORED, PAGE_STORED])
    expect(lostGirl).toMatchObject({
      tune: {
        id: existing.tuneId,
        key: 'A',
        genre: 'Old-time',
        tunings: { guitar: { tuning: 'DADGAD', capo: 2 }, mandolin: { capo: 3 } },
      },
      userTune: { status: 'known', learned_from_names: ['Ann'] },
    })
    expect(await urlsOf(existing.tuneId)).toEqual([YOUTUBE_STORED, PAGE_STORED])
    expect(angeline?.tune.title).toBe('Angeline')

    const items = await activeItems(db, result.listId!)
    expect(items.map((item) => item.user_tune_id)).toEqual(result.userTuneIds)
    for (const { tune, userTune } of [sallyAnn!, lostGirl!, angeline!]) {
      expect(await pendingFor(db, 'tunes', tune.id)).toBeDefined()
      expect(await pendingFor(db, 'user_tunes', userTune.id)).toBeDefined()
    }
    const queued = await db.outbox.toArray()
    expect(queued.filter((entry) => entry.table === 'recording_links')).toHaveLength(3)
  })

  it('keeps the place of a merged tune on the list and lists each tune once', async () => {
    const listId = await createList(db, 'Jam')
    const listed = await catalogTune('Lost Girl')
    const other = await catalogTune('Angeline')
    const unlisted = await catalogTune('Sally Ann')
    await addToList(db, listId, listed.userTuneId)
    await addToList(db, listId, other.userTuneId)

    const result = await importTunes(
      db,
      plan(
        [
          merge('a', unlisted.userTuneId),
          newTune('Cluck Old Hen'),
          merge('b', listed.userTuneId),
          merge('c', unlisted.userTuneId),
        ],
        { list: { kind: 'existing', listId } },
      ),
    )
    expect(result).toMatchObject({ added: 1, merged: 3, listId, listCreated: false })
    const [, added] = result.userTuneIds
    expect(result.userTuneIds).toEqual([unlisted.userTuneId, added, listed.userTuneId])
    expect((await activeItems(db, listId)).map((item) => item.user_tune_id)).toEqual([
      listed.userTuneId,
      other.userTuneId,
      unlisted.userTuneId,
      added,
    ])
  })

  it.each<{
    name: string
    onList: boolean | 'removed'
    list: 'new' | 'existing'
    rows: number
    listed: number
  }>([
    { name: 'a tune already on the list', onList: true, list: 'existing', rows: 1, listed: 0 },
    {
      name: 'a tune removed from the list',
      onList: 'removed',
      list: 'existing',
      rows: 1,
      listed: 1,
    },
    { name: 'two rows merged into one tune', onList: false, list: 'existing', rows: 2, listed: 1 },
    { name: 'two such rows and a new list', onList: false, list: 'new', rows: 2, listed: 1 },
  ])('counts the tunes it put on the list: $name', async ({ onList, list, rows, listed }) => {
    const { userTuneId } = await catalogTune('Lost Girl')
    const listId = await createList(db, 'Jam')
    if (onList) {
      const itemId = await addToList(db, listId, userTuneId)
      if (onList === 'removed') await removeFromList(db, itemId)
    }
    const tunes = Array.from({ length: rows }, (_, index) => merge(`row ${index}`, userTuneId))

    const result = await importTunes(
      db,
      plan(tunes, {
        list: list === 'new' ? { kind: 'new', name: 'Set' } : { kind: 'existing', listId },
      }),
    )
    expect(result.listed).toBe(listed)
  })

  it('a deleted merge target writes nothing and names its row', async () => {
    const live = await catalogTune('Lost Girl')
    const deleted = await catalogTune('Sally Ann')
    await deleteTune(db, deleted.tuneId, { deleteRecordings: false })
    const before = await stored()

    const refused = importTunes(
      db,
      plan(
        [
          newTune('Angeline'),
          merge('deleted', deleted.userTuneId),
          merge('live', live.userTuneId, { genre: 'Old-time' }),
          merge('missing', 'no-such-tune'),
        ],
        { list: { kind: 'new', name: 'Jam' }, turnOn: ['violin'] },
      ),
    )
    await expect(refused).rejects.toBeInstanceOf(TuneGoneError)
    await expect(refused).rejects.toMatchObject({ rows: ['deleted', 'missing'] })
    expect(await stored()).toEqual(before)
  })

  it.each<{ name: string; title: string; tune?: Partial<TuneInput>; archived?: boolean }>([
    { name: 'title', title: 'LOST GIRL' },
    { name: 'alternate title', title: 'The Girl', tune: { alternate_titles: ['Lost Girl'] } },
    { name: 'title, and is archived', title: 'Lost Girl', archived: true },
  ])(
    'writes nothing when a tune that the review did not know has the same $name',
    async ({ title, tune, archived = false }) => {
      const { userTuneId } = await catalogTune(title, tune)
      await setArchived(db, userTuneId, archived)
      const before = await stored()
      const planned = [newTune('Angeline'), newTune('Lost Girl')]
      const refused = importTunes(
        db,
        plan(planned, { list: { kind: 'new', name: 'Jam' }, turnOn: ['violin'] }),
      )
      await expect(refused).rejects.toBeInstanceOf(UnansweredNameError)
      await expect(refused).rejects.toMatchObject({ rows: ['Lost Girl'] })
      expect(await stored()).toEqual(before)

      const reviewedUserTuneIds = new Set([userTuneId])
      expect(await importTunes(db, plan(planned, { reviewedUserTuneIds }))).toMatchObject({
        added: 2,
      })
    },
  )

  it('adds a tune with the name of a tune that was deleted', async () => {
    const { tuneId } = await catalogTune('Lost Girl')
    await deleteTune(db, tuneId, { deleteRecordings: false })
    expect(await importTunes(db, plan([newTune('Lost Girl')]))).toMatchObject({ added: 1 })
  })

  it('a merge uses the tune as it is now, not as reviewed', async () => {
    const { tuneId, userTuneId } = await catalogTune('Lost Girl')
    const reviewedLink = await addLink(db, tuneId, { ...YOUTUBE, url: YOUTUBE_STORED })
    const planned = plan([
      merge('first', userTuneId, { key: 'G', modes: ['minor'], genre: 'Irish' }, [PAGE]),
      merge('second', userTuneId, { genre: 'Old-time', tuneType: 'Reel' }, [PAGE, YOUTUBE]),
    ])
    await updateTune(db, tuneId, { key: 'A' })
    await removeLink(db, reviewedLink)

    await importTunes(db, planned)
    expect(await db.tunes.get(tuneId)).toMatchObject({
      key: 'A',
      modes: [],
      genre: 'Irish',
      tune_type: 'Reel',
    })
    expect(await urlsOf(tuneId)).toEqual([PAGE_STORED, YOUTUBE_STORED])
  })

  it('a merge that adds nothing queues no change', async () => {
    const { userTuneId } = await catalogTune('Lost Girl', { genre: 'Irish' })
    await db.outbox.clear()
    await importTunes(db, plan([merge('a', userTuneId, { genre: 'Old-time' })]))
    expect(await db.outbox.count()).toBe(0)
  })

  it('brings an archived tune back', async () => {
    const { userTuneId } = await catalogTune('Lost Girl')
    await setArchived(db, userTuneId, true)
    await importTunes(db, plan([merge('a', userTuneId, { notes: 'Two parts' })]))
    expect(await db.user_tunes.get(userTuneId)).toMatchObject({
      archived_at: null,
      notes: 'Two parts',
    })
  })

  it.each<{ on: Instrument[]; turnOn: Instrument[]; after: Instrument[]; writes: boolean }>([
    { on: ['guitar'], turnOn: ['violin'], after: ['violin', 'guitar'], writes: true },
    { on: ['violin', 'guitar'], turnOn: ['violin'], after: ['violin', 'guitar'], writes: false },
    { on: ['guitar'], turnOn: [], after: ['guitar'], writes: false },
  ])(
    'turns on instruments and keeps the others: $turnOn with $on',
    async ({ on, turnOn, after, writes }) => {
      await setInstruments(db, USER, on)
      await db.outbox.clear()
      await importTunes(db, plan([newTune('Angeline')], { turnOn }))
      const id = settingsId(USER)
      expect((await db.user_settings.get(id))?.instruments).toEqual(after)
      expect((await pendingFor(db, 'user_settings', id)) !== undefined).toBe(writes)
    },
  )

  it.each<{ name: string; tunes: PlannedTune[]; list: ImportPlan['list']; message?: string }>([
    {
      name: 'the list is gone',
      tunes: [newTune('A')],
      list: { kind: 'existing', listId: 'missing' },
      message: LIST_NOT_FOUND,
    },
    {
      name: 'the new list has no name',
      tunes: [newTune('A')],
      list: { kind: 'new', name: '   ' },
      message: LIST_NAME_REQUIRED,
    },
    { name: 'one title is blank', tunes: [newTune('A'), newTune('   ')], list: { kind: 'none' } },
    {
      name: 'there are no tunes',
      tunes: [],
      list: { kind: 'new', name: 'Jam' },
      message: NOTHING_TO_IMPORT,
    },
  ])('writes nothing when $name', async ({ tunes, list, message }) => {
    const before = await stored()
    await expect(importTunes(db, plan(tunes, { list }))).rejects.toThrow(message)
    expect(await stored()).toEqual(before)
  })
})
