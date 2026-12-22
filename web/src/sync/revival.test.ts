import { describe, expect, it } from 'vitest'
import type { ChangeResult, PullRow, RecordingRow, TuneRow } from '../api/types'
import { deleteTune, updateUserTune } from '../commands/tunes'
import { enqueue, pendingFor } from '../db/outbox'
import type { CrosstuneDb } from '../db/schema'
import type { OutboxEntry } from '../db/types'
import { openTestDb } from '../test/db'
import { serverRecording, serverTune, serverUserTune } from '../test/fakeApi'
import { linkRow, recordingRow, tuneRow, userTuneRow } from '../test/rows'
import { queuedEntries } from '../test/syncCases'
import { applyPullPage, applyPushResults, type InvalidChange } from './apply'
import { newRevivalPushState } from './revival'
import { changeRevivalHolds, heldTuneIds, readRevivalHolds, withHolds } from './revivalHolds'

/** Every row the holds keep, across tunes. */
async function keptRows(db: CrosstuneDb) {
  return (await readRevivalHolds(db)).flatMap((hold) => hold.kept_rows)
}

const DELETED_AT = '2026-11-03T08:00:00.000Z'
const BEFORE_DELETE = '2026-11-03T07:00:00.000Z'
const AFTER_DELETE = '2026-11-03T09:00:00.000Z'
const LIST_ITEM = {
  id: 'item-1',
  created_at: '2026-01-01T00:00:00.000Z',
  updated_at: '2026-01-01T00:00:00.000Z',
  deleted_at: null,
  server_seq: 0,
  list_id: 'list-1',
  user_tune_id: 'user-tune-1',
  position: 0,
}

describe('applyPullPage revival holds', () => {
  it.each<[string, Omit<OutboxEntry, 'seq'>]>([
    [
      'a tune edit older than the delete',
      { table: 'tunes', row_id: 'tune-1', op: 'upsert', updated_at: BEFORE_DELETE, data: {} },
    ],
    [
      'a user tune edit older than the delete',
      {
        table: 'user_tunes',
        row_id: 'user-tune-1',
        op: 'upsert',
        updated_at: BEFORE_DELETE,
        data: {},
      },
    ],
    [
      'a newer queued delete of the tune',
      { table: 'tunes', row_id: 'tune-1', op: 'delete', updated_at: AFTER_DELETE, data: null },
    ],
  ])('applies the tune delete and holds nothing for %s', async (_name, queued) => {
    const db = openTestDb()
    await db.tunes.put(tuneRow('tune-1', "Cooley's"))
    await db.user_tunes.put(userTuneRow('user-tune-1', 'tune-1'))
    await enqueue(db, queued)
    const tombstone = { updated_at: DELETED_AT, deleted_at: DELETED_AT }

    await applyPullPage(
      db,
      [
        { table: 'tunes', row: serverTune({ id: 'tune-1', server_seq: 10, ...tombstone }) },
        {
          table: 'user_tunes',
          row: serverUserTune({
            id: 'user-tune-1',
            tune_id: 'tune-1',
            server_seq: 11,
            ...tombstone,
          }),
        },
      ] as PullRow[],
      11,
    )

    expect([...(await heldTuneIds(db))]).toEqual([])
    expect((await db.user_tunes.get('user-tune-1'))?.deleted_at).toBe(DELETED_AT)
  })

  it.each<
    [
      string,
      PullRow,
      {
        table: 'user_tunes' | 'recording_links' | 'list_items' | 'recordings'
        fields: Record<string, unknown>
      },
    ]
  >([
    [
      'a recording filed under another tune keeps the pulled tune',
      {
        table: 'recordings',
        row: serverRecording({ id: 'rec-1', tune_id: 'tune-2', updated_at: AFTER_DELETE }),
      },
      { table: 'recordings', fields: { tune_id: 'tune-2' } },
    ],
    [
      'a live user tune',
      {
        table: 'user_tunes',
        row: serverUserTune({
          id: 'user-tune-1',
          tune_id: 'tune-1',
          notes: 'Pulled',
          updated_at: AFTER_DELETE,
        }),
      },
      { table: 'user_tunes', fields: { notes: 'Pulled' } },
    ],
    [
      'a live link',
      {
        table: 'recording_links',
        row: {
          ...linkRow('link-1', 'tune-1', { title: 'Pulled', updated_at: AFTER_DELETE }),
          provider: 'other',
          mode: null,
          added_by_user_id: 'user-1',
        },
      },
      { table: 'recording_links', fields: { title: 'Pulled' } },
    ],
    [
      'a live list item',
      {
        table: 'list_items',
        row: { ...LIST_ITEM, position: 3, updated_at: AFTER_DELETE },
      },
      { table: 'list_items', fields: { position: 3 } },
    ],
    [
      'a recording tombstone as pulled',
      {
        table: 'recordings',
        row: serverRecording({
          id: 'rec-1',
          tune_id: null,
          updated_at: AFTER_DELETE,
          deleted_at: AFTER_DELETE,
        }),
      },
      { table: 'recordings', fields: { tune_id: null, deleted_at: AFTER_DELETE } },
    ],
  ])('under a held tune, a pull applies %s', async (_name, pulled, stored) => {
    const db = openTestDb()
    await db.tunes.put(tuneRow('tune-1', "Cooley's"))
    await db.user_tunes.put(userTuneRow('user-tune-1', 'tune-1'))
    await db.recording_links.put(linkRow('link-1', 'tune-1'))
    await db.list_items.put(LIST_ITEM)
    await db.recordings.put(recordingRow('rec-1', { tune_id: 'tune-1' }))
    await enqueue(db, {
      table: 'tunes',
      row_id: 'tune-1',
      op: 'upsert',
      updated_at: AFTER_DELETE,
      data: {},
    })
    await changeRevivalHolds(db, (holds) => withHolds(holds, ['tune-1']))

    await applyPullPage(db, [pulled], 12)

    const row = (await db.table(stored.table).get(pulled.row.id)) as Record<string, unknown>
    for (const [field, value] of Object.entries(stored.fields)) expect(row[field]).toEqual(value)
    expect(await keptRows(db)).toEqual([])
  })
})

const REVIVED_AT = '2026-11-03T10:00:00.000Z'
const RESTORED_AT = '2026-11-03T11:00:00.000Z'

/** A tune with a user tune, a list item, and a link, and a queued edit of the tune newer than
 * the delete a first pull page brings, which holds them live. */
async function seedHeldTune(db: CrosstuneDb): Promise<void> {
  await db.tunes.put(tuneRow('tune-1', "Cooley's"))
  await db.user_tunes.put(userTuneRow('user-tune-1', 'tune-1'))
  await db.list_items.put(LIST_ITEM)
  await db.recording_links.put(linkRow('link-1', 'tune-1'))
  await enqueue(db, {
    table: 'tunes',
    row_id: 'tune-1',
    op: 'upsert',
    updated_at: AFTER_DELETE,
    data: { title: "Cooley's" },
  })
  const tombstone = { updated_at: DELETED_AT, deleted_at: DELETED_AT }
  await applyPullPage(
    db,
    [
      { table: 'tunes', row: serverTune({ id: 'tune-1', server_seq: 10, ...tombstone }) },
      {
        table: 'user_tunes',
        row: serverUserTune({ id: 'user-tune-1', tune_id: 'tune-1', server_seq: 11, ...tombstone }),
      },
      { table: 'list_items', row: { ...LIST_ITEM, server_seq: 12, ...tombstone } },
      {
        table: 'recording_links',
        row: {
          ...linkRow('link-1', 'tune-1', { server_seq: 13, ...tombstone }),
          provider: 'other',
          mode: null,
          added_by_user_id: 'user-1',
        },
      },
    ],
    13,
  )
  expect([...(await heldTuneIds(db))]).toEqual(['tune-1'])
}

describe('releasing a revival hold on pull', () => {
  it('drops the kept rows no pull restored once no reviving edit is queued', async () => {
    const db = openTestDb()
    await seedHeldTune(db)
    const restored = { updated_at: RESTORED_AT, deleted_at: null }

    // Another device brought the tune back first: its newer tune row supersedes the queued
    // edit, and it restored the user tune and the link but not the list item.
    await applyPullPage(
      db,
      [
        { table: 'tunes', row: serverTune({ id: 'tune-1', server_seq: 20, ...restored }) },
        {
          table: 'user_tunes',
          row: serverUserTune({
            id: 'user-tune-1',
            tune_id: 'tune-1',
            server_seq: 21,
            ...restored,
          }),
        },
        {
          table: 'recording_links',
          row: {
            ...linkRow('link-1', 'tune-1', { server_seq: 22, ...restored }),
            provider: 'other',
            mode: null,
            added_by_user_id: 'user-1',
          },
        },
      ],
      22,
    )

    expect([...(await heldTuneIds(db))]).toEqual([])
    expect(await queuedEntries(db)).toEqual([])
    expect((await db.tunes.get('tune-1'))?.deleted_at).toBeNull()
    expect((await db.user_tunes.get('user-tune-1'))?.deleted_at).toBeNull()
    expect((await db.recording_links.get('link-1'))?.deleted_at).toBeNull()
    expect((await db.list_items.get('item-1'))?.deleted_at).toBe(DELETED_AT)
  })

  it('applies a tune delete newer than every reviving edit and drops the kept rows', async () => {
    const db = openTestDb()
    await seedHeldTune(db)
    const deletedAgain = { updated_at: RESTORED_AT, deleted_at: RESTORED_AT }

    await applyPullPage(
      db,
      [{ table: 'tunes', row: serverTune({ id: 'tune-1', server_seq: 20, ...deletedAgain }) }],
      20,
    )

    expect([...(await heldTuneIds(db))]).toEqual([])
    expect((await db.tunes.get('tune-1'))?.deleted_at).toBe(RESTORED_AT)
    expect((await db.user_tunes.get('user-tune-1'))?.deleted_at).toBe(DELETED_AT)
    expect((await db.list_items.get('item-1'))?.deleted_at).toBe(DELETED_AT)
    expect((await db.recording_links.get('link-1'))?.deleted_at).toBe(DELETED_AT)
  })
})

describe('a local delete of a held tune', () => {
  it('clears the hold, so a revived result in flight re-sends nothing', async () => {
    const db = openTestDb()
    await seedHeldTune(db)
    const sent = (await pendingFor(db, 'tunes', 'tune-1'))!

    await deleteTune(db, 'tune-1', { deleteRecordings: false })
    expect([...(await heldTuneIds(db))]).toEqual([])

    await applyPushResults(
      db,
      [sent],
      [
        {
          table: 'tunes',
          id: 'tune-1',
          status: 'applied',
          revived: true,
          row: serverTune({ id: 'tune-1', server_seq: 30, updated_at: AFTER_DELETE }),
        },
      ],
      { at: REVIVED_AT },
    )

    const queued = await queuedEntries(db)
    expect(queued.map((entry) => [entry.table, entry.row_id, entry.op])).toEqual([
      ['tunes', 'tune-1', 'delete'],
    ])
  })
})

describe('a released hold and its kept recording', () => {
  it.each<[string, string | null]>([
    ['unfiles the recording while it is still the kept row', null],
    ['leaves the recording filed again by a newer pull', 'tune-1'],
  ])('%s', async (_name, refiledTo) => {
    const db = openTestDb()
    await db.recordings.put(recordingRow('rec-1', { tune_id: 'tune-1', updated_at: BEFORE_DELETE }))
    await seedHeldTune(db)
    await applyPullPage(
      db,
      [
        {
          table: 'recordings',
          row: serverRecording({ id: 'rec-1', tune_id: null, updated_at: BEFORE_DELETE }),
        },
      ],
      14,
    )
    expect((await db.recordings.get('rec-1'))?.tune_id).toBe('tune-1')

    const restored = { updated_at: RESTORED_AT, deleted_at: null }
    await applyPullPage(
      db,
      [
        { table: 'tunes', row: serverTune({ id: 'tune-1', server_seq: 20, ...restored }) },
        ...(refiledTo === null
          ? []
          : [
              {
                table: 'recordings' as const,
                row: serverRecording({ id: 'rec-1', tune_id: refiledTo, ...restored }),
              },
            ]),
      ],
      21,
    )

    expect([...(await heldTuneIds(db))]).toEqual([])
    expect((await db.recordings.get('rec-1'))?.tune_id).toBe(refiledTo)
  })
})

/** A tune with a user tune, a list item, and a link, live and filed. */
async function seedTuneRows(db: CrosstuneDb, tune = tuneRow('tune-1', "Cooley's")): Promise<void> {
  await db.tunes.put(tune)
  await db.user_tunes.put(userTuneRow('user-tune-1', 'tune-1'))
  await db.list_items.put(LIST_ITEM)
  await db.recording_links.put(linkRow('link-1', 'tune-1'))
  await db.recordings.put(recordingRow('rec-1', { tune_id: 'tune-1' }))
}

/** The sent entries, with their queued seqs, for the rows the outbox holds. */
async function sentEntries(db: CrosstuneDb): Promise<OutboxEntry[]> {
  return db.outbox.orderBy('seq').toArray()
}

const userTuneTombstone = serverUserTune({
  id: 'user-tune-1',
  tune_id: 'tune-1',
  updated_at: DELETED_AT,
  deleted_at: DELETED_AT,
})

describe('a revivable user tune result', () => {
  // Queued entries as [table, row id, updated_at, re-send].
  it.each<
    [
      string,
      { tuneDeleted: boolean; tuneQueued: boolean; linkEdited?: boolean },
      ChangeResult[],
      [string, string, string, boolean][],
    ]
  >([
    [
      'the same push applied the tune, so its rows are sent once, the edit keeps its own stamp, and nothing stays held',
      { tuneDeleted: false, tuneQueued: true },
      [
        {
          table: 'user_tunes',
          id: 'user-tune-1',
          status: 'stale',
          revivable_tune_id: 'tune-1',
          row: userTuneTombstone,
        },
        {
          table: 'tunes',
          id: 'tune-1',
          status: 'applied',
          revived: true,
          row: serverTune({ id: 'tune-1', updated_at: AFTER_DELETE }),
        },
      ],
      [
        ['user_tunes', 'user-tune-1', AFTER_DELETE, false],
        ['list_items', 'item-1', AFTER_DELETE, true],
        ['recording_links', 'link-1', AFTER_DELETE, true],
        ['recordings', 'rec-1', AFTER_DELETE, true],
      ],
    ],
    [
      'the same push applied the tune and a link edit is queued, so the link edit keeps its own stamp too',
      { tuneDeleted: false, tuneQueued: true, linkEdited: true },
      [
        {
          table: 'user_tunes',
          id: 'user-tune-1',
          status: 'stale',
          revivable_tune_id: 'tune-1',
          row: userTuneTombstone,
        },
        {
          table: 'tunes',
          id: 'tune-1',
          status: 'applied',
          revived: true,
          row: serverTune({ id: 'tune-1', updated_at: AFTER_DELETE }),
        },
      ],
      [
        ['user_tunes', 'user-tune-1', AFTER_DELETE, false],
        ['recording_links', 'link-1', AFTER_DELETE, false],
        ['list_items', 'item-1', AFTER_DELETE, true],
        ['recordings', 'rec-1', AFTER_DELETE, true],
      ],
    ],
    [
      'the local tune is deleted, so nothing is queued',
      { tuneDeleted: true, tuneQueued: false },
      [
        {
          table: 'user_tunes',
          id: 'user-tune-1',
          status: 'stale',
          revivable_tune_id: 'tune-1',
          row: userTuneTombstone,
        },
      ],
      [],
    ],
  ])('when %s', async (_name, { tuneDeleted, tuneQueued, linkEdited }, results, expectedQueued) => {
    const db = openTestDb()
    await seedTuneRows(
      db,
      tuneRow('tune-1', "Cooley's", tuneDeleted ? { deleted_at: DELETED_AT } : {}),
    )
    await enqueue(db, {
      table: 'user_tunes',
      row_id: 'user-tune-1',
      op: 'upsert',
      updated_at: AFTER_DELETE,
      data: { notes: 'Long B part' },
    })
    if (linkEdited) {
      await enqueue(db, {
        table: 'recording_links',
        row_id: 'link-1',
        op: 'upsert',
        updated_at: AFTER_DELETE,
        data: { title: 'Live' },
      })
    }
    if (tuneQueued) {
      await enqueue(db, {
        table: 'tunes',
        row_id: 'tune-1',
        op: 'upsert',
        updated_at: AFTER_DELETE,
        data: { title: "Cooley's" },
      })
      await changeRevivalHolds(db, (holds) => withHolds(holds, ['tune-1']))
    }

    await applyPushResults(db, await sentEntries(db), results, { at: REVIVED_AT })

    expect([...(await heldTuneIds(db))]).toEqual([])
    const queued = await queuedEntries(db)
    expect(
      queued.map((entry) => [entry.table, entry.row_id, entry.updated_at, entry.resend === true]),
    ).toEqual(expectedQueued)
  })
})

describe('a refused change', () => {
  it.each<[string, { resend: boolean }, InvalidChange[]]>([
    ['a re-send settles without a report', { resend: true }, []],
    [
      "the musician's own edit is reported as lost",
      { resend: false },
      [{ table: 'recording_links', id: 'link-1', reason: null }],
    ],
  ])('when invalid: %s', async (_name, { resend }, expectedInvalid) => {
    const db = openTestDb()
    await db.recording_links.put(linkRow('link-1', 'tune-1'))
    await enqueue(db, {
      table: 'recording_links',
      row_id: 'link-1',
      op: 'upsert',
      updated_at: AFTER_DELETE,
      data: { title: 'Live' },
      ...(resend && { resend: true }),
    })

    const { invalid } = await applyPushResults(
      db,
      await sentEntries(db),
      [{ table: 'recording_links', id: 'link-1', status: 'invalid' }],
      { at: REVIVED_AT },
    )

    expect(invalid).toEqual(expectedInvalid)
    expect(await queuedEntries(db)).toEqual([])
  })
})

describe('a revivable user tune result with no tune result in the push', () => {
  it.each<[string, { ownTuneEditAt: string | null }, { updated_at: string; title: string }]>([
    [
      'queues the tune stamped with the user tune edit',
      { ownTuneEditAt: null },
      { updated_at: AFTER_DELETE, title: "Cooley's" },
    ],
    [
      "keeps the tune's own later queued edit as it is",
      { ownTuneEditAt: RESTORED_AT },
      { updated_at: RESTORED_AT, title: "Cooley's Reel" },
    ],
  ])('%s and holds the tune', async (_name, { ownTuneEditAt }, expectedTuneEntry) => {
    const db = openTestDb()
    await seedTuneRows(db)
    await enqueue(db, {
      table: 'user_tunes',
      row_id: 'user-tune-1',
      op: 'upsert',
      updated_at: AFTER_DELETE,
      data: { notes: 'Long B part' },
    })
    const sent = await sentEntries(db)
    if (ownTuneEditAt !== null) {
      await enqueue(db, {
        table: 'tunes',
        row_id: 'tune-1',
        op: 'upsert',
        updated_at: ownTuneEditAt,
        data: { title: "Cooley's Reel" },
      })
    }

    await applyPushResults(
      db,
      sent,
      [
        {
          table: 'user_tunes',
          id: 'user-tune-1',
          status: 'stale',
          revivable_tune_id: 'tune-1',
          row: userTuneTombstone,
        },
      ],
      { at: REVIVED_AT },
    )

    expect([...(await heldTuneIds(db))]).toEqual(['tune-1'])
    const tuneEntry = await pendingFor(db, 'tunes', 'tune-1')
    expect({ updated_at: tuneEntry?.updated_at, title: tuneEntry?.data?.title }).toEqual(
      expectedTuneEntry,
    )
    expect(await pendingFor(db, 'user_tunes', 'user-tune-1')).toMatchObject({
      updated_at: AFTER_DELETE,
    })
  })
})

describe('a stale tune result beside a newer user tune edit', () => {
  it('queues the tune from before the push, stamped with the edit, instead of storing its tombstone', async () => {
    const db = openTestDb()
    await seedTuneRows(db)
    await enqueue(db, {
      table: 'tunes',
      row_id: 'tune-1',
      op: 'upsert',
      updated_at: BEFORE_DELETE,
      data: { title: "Cooley's" },
    })
    await enqueue(db, {
      table: 'user_tunes',
      row_id: 'user-tune-1',
      op: 'upsert',
      updated_at: AFTER_DELETE,
      data: { notes: 'Long B part' },
    })

    await applyPushResults(
      db,
      await sentEntries(db),
      [
        {
          table: 'tunes',
          id: 'tune-1',
          status: 'stale',
          row: serverTune({
            id: 'tune-1',
            title: 'deleted',
            updated_at: DELETED_AT,
            deleted_at: DELETED_AT,
          }),
        },
        {
          table: 'user_tunes',
          id: 'user-tune-1',
          status: 'stale',
          revivable_tune_id: 'tune-1',
          row: userTuneTombstone,
        },
      ],
      { at: REVIVED_AT },
    )

    const tune = await db.tunes.get('tune-1')
    expect(tune?.deleted_at).toBeNull()
    expect(tune?.title).toBe("Cooley's")
    expect((await db.user_tunes.get('user-tune-1'))?.deleted_at).toBeNull()
    expect([...(await heldTuneIds(db))]).toEqual(['tune-1'])
    const queued = await queuedEntries(db)
    expect(queued.map((entry) => [entry.table, entry.row_id, entry.updated_at])).toEqual([
      ['tunes', 'tune-1', AFTER_DELETE],
      ['user_tunes', 'user-tune-1', AFTER_DELETE],
    ])
  })
})

describe('a re-sent user tune answered as able to bring its tune back', () => {
  const SECOND_PUSH_AT = '2026-11-03T12:00:00.000Z'

  it.each<
    [
      string,
      {
        editedLocally: boolean
        tuneDeleted: boolean
        holds: string[]
        queued: [string, string, boolean][]
      },
    ]
  >([
    [
      'queues no tune and drops the copies when the re-send is untouched',
      { editedLocally: false, tuneDeleted: true, holds: [], queued: [] },
    ],
    [
      'queues the tune again once the musician edits the re-sent row',
      {
        editedLocally: true,
        tuneDeleted: false,
        holds: ['tune-1'],
        // [table, row id, re-send]: the edit replaced the user tune's entry and its mark.
        queued: [
          ['user_tunes', 'user-tune-1', false],
          ['list_items', 'item-1', true],
          ['recording_links', 'link-1', true],
          ['tunes', 'tune-1', false],
        ],
      },
    ],
  ])('%s', async (_name, expected) => {
    const db = openTestDb()
    await seedHeldTune(db)
    await applyPushResults(
      db,
      await sentEntries(db),
      [
        {
          table: 'tunes',
          id: 'tune-1',
          status: 'applied',
          revived: true,
          row: serverTune({ id: 'tune-1', updated_at: AFTER_DELETE }),
        },
      ],
      { at: REVIVED_AT },
    )
    expect((await pendingFor(db, 'user_tunes', 'user-tune-1'))?.resend).toBe(true)
    if (expected.editedLocally) await updateUserTune(db, 'user-tune-1', { notes: 'Play twice' })
    const sent = (await pendingFor(db, 'user_tunes', 'user-tune-1'))!

    // Another device deleted the tune again after the revival.
    await applyPushResults(
      db,
      [sent],
      [
        {
          table: 'user_tunes',
          id: 'user-tune-1',
          status: 'stale',
          revivable_tune_id: 'tune-1',
          row: userTuneTombstone,
        },
      ],
      { at: SECOND_PUSH_AT },
    )

    expect((await db.tunes.get('tune-1'))?.deleted_at != null).toBe(expected.tuneDeleted)
    expect((await db.list_items.get('item-1'))?.deleted_at != null).toBe(expected.tuneDeleted)
    expect((await db.recording_links.get('link-1'))?.deleted_at != null).toBe(expected.tuneDeleted)
    expect([...(await heldTuneIds(db))]).toEqual(expected.holds)
    const queued = await queuedEntries(db)
    expect(queued.map((entry) => [entry.table, entry.row_id, entry.resend === true])).toEqual(
      expected.queued,
    )
  })
})

describe('a recording returned unfiled from a tune coming back', () => {
  const unfiledRow = serverRecording({ id: 'rec-1', tune_id: null, updated_at: AFTER_DELETE })
  // The generated type allows the key to be left out; a server that does reads as unfiled.
  const withoutTuneId = ({ tune_id: _tuneId, ...rest }: RecordingRow): RecordingRow => rest

  it.each<
    [
      string,
      {
        sendTune: boolean
        editedInFlight: boolean
        noTuneIdKey?: boolean
        returnedAt?: string
        sentAsResend?: boolean
      },
      { entry: [string, boolean] | null; keptRows: number },
    ]
  >([
    [
      'is sent again when the same push brings the tune back',
      { sendTune: true, editedInFlight: false },
      { entry: ['2026-11-03T09:00:00.001Z', true], keptRows: 0 },
    ],
    [
      'is stored filed and kept while the tune is held',
      { sendTune: false, editedInFlight: false },
      { entry: null, keptRows: 1 },
    ],
    [
      'is stored filed and kept while the tune is held when the row has no tune_id',
      { sendTune: false, editedInFlight: false, noTuneIdKey: true },
      { entry: null, keptRows: 1 },
    ],
    [
      'stays filed under its newer edit when it changed in flight',
      { sendTune: false, editedInFlight: true },
      { entry: [RESTORED_AT, false], keptRows: 0 },
    ],
    [
      'stays filed under its edit made in flight when the returned row is newer than that edit',
      { sendTune: true, editedInFlight: true, returnedAt: '2026-11-03T12:00:00.000Z' },
      { entry: [RESTORED_AT, false], keptRows: 0 },
    ],
    [
      'stays filed under the edit of a re-sent row made in flight when the returned row is newer',
      {
        sendTune: true,
        editedInFlight: true,
        returnedAt: '2026-11-03T12:00:00.000Z',
        sentAsResend: true,
      },
      { entry: [RESTORED_AT, false], keptRows: 0 },
    ],
  ])(
    '%s',
    async (
      _name,
      { sendTune, editedInFlight, noTuneIdKey, returnedAt, sentAsResend },
      expected,
    ) => {
      const returnedRow = { ...unfiledRow, updated_at: returnedAt ?? unfiledRow.updated_at }
      const unfiledRecording: ChangeResult = {
        table: 'recordings',
        id: 'rec-1',
        status: 'applied',
        row: noTuneIdKey ? withoutTuneId(returnedRow) : returnedRow,
      }
      const db = openTestDb()
      await db.tunes.put(tuneRow('tune-1', "Cooley's"))
      await db.recordings.put(
        recordingRow('rec-1', { tune_id: 'tune-1', updated_at: AFTER_DELETE }),
      )
      await enqueue(db, {
        table: 'tunes',
        row_id: 'tune-1',
        op: 'upsert',
        updated_at: AFTER_DELETE,
        data: { title: "Cooley's" },
      })
      await enqueue(db, {
        table: 'recordings',
        row_id: 'rec-1',
        op: 'upsert',
        updated_at: AFTER_DELETE,
        data: { tune_id: 'tune-1' },
        ...(sentAsResend && { resend: true }),
      })
      await changeRevivalHolds(db, (holds) => withHolds(holds, ['tune-1']))
      const sent = (await sentEntries(db)).filter(
        (entry) => sendTune || entry.table === 'recordings',
      )
      if (editedInFlight) {
        await db.recordings.update('rec-1', { label: 'Session', updated_at: RESTORED_AT })
        await enqueue(db, {
          table: 'recordings',
          row_id: 'rec-1',
          op: 'upsert',
          updated_at: RESTORED_AT,
          data: { tune_id: 'tune-1', label: 'Session' },
        })
      }
      const tuneBack: ChangeResult = {
        table: 'tunes',
        id: 'tune-1',
        status: 'applied',
        revived: true,
        row: serverTune({ id: 'tune-1', updated_at: AFTER_DELETE }),
      }

      await applyPushResults(
        db,
        sent,
        sendTune ? [unfiledRecording, tuneBack] : [unfiledRecording],
        {
          at: REVIVED_AT,
        },
      )

      expect((await db.recordings.get('rec-1'))?.tune_id).toBe('tune-1')
      const entry = await pendingFor(db, 'recordings', 'rec-1')
      expect(entry === undefined ? null : [entry.updated_at, entry.resend === true]).toEqual(
        expected.entry,
      )
      const kept = (await keptRows(db)).filter((row) => row.table === 'recordings')
      expect(kept).toHaveLength(expected.keptRows)
    },
  )
})

describe('a refused tune result', () => {
  it.each<['stale' | 'invalid']>([['stale'], ['invalid']])(
    'deletes nothing for a %s tune that is not held',
    async (status) => {
      const db = openTestDb()
      await seedTuneRows(db)
      await enqueue(db, {
        table: 'tunes',
        row_id: 'tune-1',
        op: 'upsert',
        updated_at: AFTER_DELETE,
        data: { title: "Cooley's" },
      })

      await applyPushResults(
        db,
        await sentEntries(db),
        [{ table: 'tunes', id: 'tune-1', status }],
        { at: REVIVED_AT },
      )

      expect((await db.user_tunes.get('user-tune-1'))?.deleted_at).toBeNull()
      expect((await db.list_items.get('item-1'))?.deleted_at).toBeNull()
      expect((await db.recording_links.get('link-1'))?.deleted_at).toBeNull()
      expect((await db.recordings.get('rec-1'))?.tune_id).toBe('tune-1')
    },
  )

  it.each<[string, { linkStampedAt: string | null }, { link: string; listItem: string }]>([
    [
      'the sent change, not the edit queued while it was in flight, when the result has no row',
      { linkStampedAt: null },
      { link: AFTER_DELETE, listItem: AFTER_DELETE },
    ],
    [
      "1 ms past a row's own stamp when that is not earlier",
      { linkStampedAt: RESTORED_AT },
      { link: '2026-11-03T11:00:00.001Z', listItem: AFTER_DELETE },
    ],
  ])('stamps re-sends with %s', async (_name, { linkStampedAt }, expected) => {
    const db = openTestDb()
    await seedHeldTune(db)
    if (linkStampedAt !== null) {
      await db.recording_links.update('link-1', { updated_at: linkStampedAt })
    }
    const sent = (await pendingFor(db, 'tunes', 'tune-1'))!
    await enqueue(db, {
      table: 'tunes',
      row_id: 'tune-1',
      op: 'upsert',
      updated_at: RESTORED_AT,
      data: { title: "Cooley's Reel" },
    })

    await applyPushResults(
      db,
      [sent],
      [{ table: 'tunes', id: 'tune-1', status: 'applied', revived: true }],
      { at: REVIVED_AT },
    )

    expect((await pendingFor(db, 'recording_links', 'link-1'))?.updated_at).toBe(expected.link)
    expect((await pendingFor(db, 'list_items', 'item-1'))?.updated_at).toBe(expected.listItem)
  })

  const liveTune = serverTune({ id: 'tune-1', updated_at: RESTORED_AT })
  const withoutDeletedAt = ({ deleted_at: _deletedAt, ...rest }: TuneRow) => rest
  const liveTuneWithoutDeletedAt = withoutDeletedAt(liveTune)

  it.each<[string, TuneRow]>([
    ['a live row', liveTune],
    // The generated type requires the key; a server that leaves it out must still read as live.
    ['a row with no deleted_at', liveTuneWithoutDeletedAt as TuneRow],
  ])('re-sends the kept rows once for a stale result whose tune is %s', async (_name, row) => {
    const db = openTestDb()
    await seedHeldTune(db)

    await applyPushResults(
      db,
      await sentEntries(db),
      [
        {
          table: 'tunes',
          id: 'tune-1',
          status: 'stale',
          row,
        },
      ],
      { at: REVIVED_AT },
    )

    expect([...(await heldTuneIds(db))]).toEqual([])
    const queued = await queuedEntries(db)
    expect(queued.map((entry) => [entry.table, entry.row_id, entry.updated_at])).toEqual([
      ['user_tunes', 'user-tune-1', RESTORED_AT],
      ['list_items', 'item-1', RESTORED_AT],
      ['recording_links', 'link-1', RESTORED_AT],
    ])
    expect((await db.tunes.get('tune-1'))?.deleted_at ?? null).toBeNull()
  })

  it.each<
    [
      string,
      { newerEdit: boolean; tuneDeletedAt: string | null; holds: string[]; queued: string[][] },
    ]
  >([
    [
      'deletes the held tune locally once no reviving edit is left',
      { newerEdit: false, tuneDeletedAt: REVIVED_AT, holds: [], queued: [] },
    ],
    [
      'keeps the held tune live while a newer edit is queued',
      {
        newerEdit: true,
        tuneDeletedAt: null,
        holds: ['tune-1'],
        queued: [['tunes', 'tune-1', 'upsert']],
      },
    ],
  ])('for an invalid result with no row, %s', async (_name, expected) => {
    const db = openTestDb()
    await seedHeldTune(db)
    const sent = (await pendingFor(db, 'tunes', 'tune-1'))!
    if (expected.newerEdit) {
      await enqueue(db, {
        table: 'tunes',
        row_id: 'tune-1',
        op: 'upsert',
        updated_at: RESTORED_AT,
        data: { title: "Cooley's Reel" },
      })
    }

    await applyPushResults(db, [sent], [{ table: 'tunes', id: 'tune-1', status: 'invalid' }], {
      at: REVIVED_AT,
    })

    expect((await db.tunes.get('tune-1'))?.deleted_at).toBe(expected.tuneDeletedAt)
    expect([...(await heldTuneIds(db))]).toEqual(expected.holds)
    const queued = await queuedEntries(db)
    expect(queued.map((entry) => [entry.table, entry.row_id, entry.op])).toEqual(expected.queued)
  })

  it('a stale result keeps the hold while a newer edit is queued', async () => {
    const db = openTestDb()
    await seedHeldTune(db)
    const sent = (await pendingFor(db, 'tunes', 'tune-1'))!
    await enqueue(db, {
      table: 'tunes',
      row_id: 'tune-1',
      op: 'upsert',
      updated_at: RESTORED_AT,
      data: { title: "Cooley's Reel" },
    })
    const keptBefore = await keptRows(db)

    await applyPushResults(
      db,
      [sent],
      [
        {
          table: 'tunes',
          id: 'tune-1',
          status: 'stale',
          row: serverTune({ id: 'tune-1', updated_at: REVIVED_AT, deleted_at: REVIVED_AT }),
        },
      ],
      { at: REVIVED_AT },
    )

    expect([...(await heldTuneIds(db))]).toEqual(['tune-1'])
    expect(await keptRows(db)).toEqual(keptBefore)
    expect((await db.user_tunes.get('user-tune-1'))?.deleted_at).toBeNull()
    expect((await db.list_items.get('item-1'))?.deleted_at).toBeNull()
    expect((await db.recording_links.get('link-1'))?.deleted_at).toBeNull()
  })
})

describe('a held tune refused and then brought back in one push', () => {
  it.each<[ChangeResult['status']]>([['stale'], ['invalid']])(
    'ends live and released, its rows sent again, after a %s refusal',
    async (status) => {
      const db = openTestDb()
      await seedHeldTune(db)
      const revivalPush = newRevivalPushState()
      const refusedChange = (await pendingFor(db, 'tunes', 'tune-1'))!
      await enqueue(db, {
        table: 'tunes',
        row_id: 'tune-1',
        op: 'upsert',
        updated_at: RESTORED_AT,
        data: { title: "Cooley's Reel" },
      })
      const tombstone = { updated_at: REVIVED_AT, deleted_at: REVIVED_AT }
      const refusal: ChangeResult =
        status === 'invalid'
          ? { table: 'tunes', id: 'tune-1', status }
          : {
              table: 'tunes',
              id: 'tune-1',
              status,
              row: serverTune({ id: 'tune-1', ...tombstone }),
            }
      await applyPushResults(db, [refusedChange], [refusal], { at: REVIVED_AT, revivalPush })
      const revivingChange = (await pendingFor(db, 'tunes', 'tune-1'))!

      await applyPushResults(
        db,
        [revivingChange],
        [
          {
            table: 'tunes',
            id: 'tune-1',
            status: 'applied',
            revived: true,
            row: serverTune({ id: 'tune-1', updated_at: RESTORED_AT }),
          },
        ],
        { at: RESTORED_AT, revivalPush },
      )

      expect((await db.tunes.get('tune-1'))?.deleted_at).toBeNull()
      expect([...(await heldTuneIds(db))]).toEqual([])
      expect(await keptRows(db)).toEqual([])
      const queued = await queuedEntries(db)
      expect(
        queued.map((entry) => [
          entry.table,
          entry.row_id,
          entry.op,
          entry.updated_at,
          entry.resend === true,
        ]),
      ).toEqual([
        ['user_tunes', 'user-tune-1', 'upsert', RESTORED_AT, true],
        ['list_items', 'item-1', 'upsert', RESTORED_AT, true],
        ['recording_links', 'link-1', 'upsert', RESTORED_AT, true],
      ])
    },
  )
})

describe('releasing a revival hold on push', () => {
  it('releases a hold once no reviving edit is left, keeping the rows a result confirmed', async () => {
    const db = openTestDb()
    await db.tunes.put(tuneRow('tune-1', "Cooley's"))
    await db.user_tunes.put(userTuneRow('user-tune-1', 'tune-1'))
    await db.recording_links.put(linkRow('link-1', 'tune-1', { updated_at: BEFORE_DELETE }))
    await enqueue(db, {
      table: 'user_tunes',
      row_id: 'user-tune-1',
      op: 'upsert',
      updated_at: AFTER_DELETE,
      data: { notes: 'Long B part' },
    })
    // In flight before the delete: the pull keeps the link instead of superseding the edit.
    await enqueue(db, {
      table: 'recording_links',
      row_id: 'link-1',
      op: 'upsert',
      updated_at: BEFORE_DELETE,
      data: { title: 'Live' },
    })
    const tombstone = { updated_at: DELETED_AT, deleted_at: DELETED_AT }
    const link = {
      ...linkRow('link-1', 'tune-1'),
      provider: 'other' as const,
      mode: null,
      added_by_user_id: 'user-1',
    }
    await applyPullPage(
      db,
      [
        { table: 'tunes', row: serverTune({ id: 'tune-1', server_seq: 10, ...tombstone }) },
        { table: 'recording_links', row: { ...link, server_seq: 11, ...tombstone } },
      ],
      11,
    )
    expect([...(await heldTuneIds(db))]).toEqual(['tune-1'])

    // Another device brought the tune back first, so both edits apply with no tune result.
    await applyPushResults(
      db,
      await sentEntries(db),
      [
        {
          table: 'user_tunes',
          id: 'user-tune-1',
          status: 'applied',
          row: serverUserTune({ id: 'user-tune-1', tune_id: 'tune-1', updated_at: AFTER_DELETE }),
        },
        {
          table: 'recording_links',
          id: 'link-1',
          status: 'applied',
          row: { ...link, updated_at: BEFORE_DELETE },
        },
      ],
      { at: REVIVED_AT },
    )

    expect([...(await heldTuneIds(db))]).toEqual([])
    expect((await db.recording_links.get('link-1'))?.deleted_at).toBeNull()
    expect((await db.tunes.get('tune-1'))?.deleted_at).toBeNull()

    const deletedAgain = { updated_at: RESTORED_AT, deleted_at: RESTORED_AT }
    await applyPullPage(
      db,
      [{ table: 'tunes', row: serverTune({ id: 'tune-1', server_seq: 20, ...deletedAgain }) }],
      20,
    )
    expect((await db.tunes.get('tune-1'))?.deleted_at).toBe(RESTORED_AT)
  })
})
