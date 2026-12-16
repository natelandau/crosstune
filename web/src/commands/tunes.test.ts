import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { getMeta, addLocalOnlyRows, META_LOCAL_ONLY_ROWS } from '../db/meta'
import { pendingBatch, pendingFor } from '../db/outbox'
import type { CrosstuneDb } from '../db/schema'
import { openTestDb } from '../test/db'
import { loopRow, recordingFile, recordingRow } from '../test/rows'
import { addLink } from './links'
import { addToList, createList } from './lists'
import { addScans } from './scans'
import { TUNE_NOT_FOUND } from './messages'
import { appendChunk, beginCapture, finishCapture } from './recordings'
import {
  createTune,
  deleteTune,
  setArchived,
  setPlaySource,
  updateTune,
  updateTuneEntry,
  updateUserTune,
} from './tunes'

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date('2026-09-11T10:00:00.000Z'))
})

afterEach(async () => {
  vi.useRealTimers()
})

describe('createTune', () => {
  it('writes the tune and the user tune with defaults and queues both', async () => {
    const { tuneId, userTuneId } = await createTune(
      db,
      { composer_names: [], title: ' Cluck Old Hen ' },
      { learned_from_names: [], status: 'learning' },
    )
    const tune = await db.tunes.get(tuneId)
    const userTune = await db.user_tunes.get(userTuneId)
    expect(tune).toMatchObject({
      title: 'Cluck Old Hen',
      alternate_titles: [],
      is_crooked: false,
      time_signature: null,
      deleted_at: null,
      server_seq: 0,
      created_at: '2026-09-11T10:00:00.000Z',
      updated_at: '2026-09-11T10:00:00.000Z',
    })
    expect(userTune).toMatchObject({ tune_id: tuneId, status: 'learning', archived_at: null })
    const queued = await pendingBatch(db)
    expect(queued.map((e) => [e.table, e.op])).toEqual([
      ['tunes', 'upsert'],
      ['user_tunes', 'upsert'],
    ])
    expect(Object.keys(queued[0]!.data!)).not.toContain('id')
    expect(Object.keys(queued[1]!.data!)).not.toContain('user_id')
  })

  it('creates a tune with its tunings map, or an empty one', async () => {
    const withMap = await createTune(
      db,
      { composer_names: [], title: 'Sally Ann', tunings: { guitar: { capo: 2 } } },
      { learned_from_names: [], status: 'known' },
    )
    expect((await db.tunes.get(withMap.tuneId))!.tunings).toEqual({ guitar: { capo: 2 } })
    const without = await createTune(
      db,
      { composer_names: [], title: 'Sally Goodin' },
      { learned_from_names: [], status: 'known' },
    )
    expect((await db.tunes.get(without.tuneId))!.tunings).toEqual({})
  })

  it('creates a tune with a type, part modes, and a composer', async () => {
    const { tuneId } = await createTune(
      db,
      {
        title: 'The Kesh',
        tune_type: 'Jig',
        modes: ['major', 'mixolydian'],
        composer_names: ['Ed Haley', 'Traditional'],
      },
      { learned_from_names: [], status: 'known' },
    )
    expect(await db.tunes.get(tuneId)).toMatchObject({
      tune_type: 'Jig',
      modes: ['major', 'mixolydian'],
      composer_names: ['Ed Haley', 'Traditional'],
      composer: 'Ed Haley, Traditional',
    })
  })

  it('creates a tune with no type, modes, or composer as empty values', async () => {
    const { tuneId } = await createTune(
      db,
      { composer_names: [], title: 'Sally Ann' },
      { learned_from_names: [], status: 'known' },
    )
    expect(await db.tunes.get(tuneId)).toMatchObject({ tune_type: null, modes: [], composer: null })
  })

  it('rejects an empty title', async () => {
    await expect(
      createTune(
        db,
        { composer_names: [], title: '  ' },
        { learned_from_names: [], status: 'known' },
      ),
    ).rejects.toThrow()
    expect(await db.tunes.count()).toBe(0)
  })
})

describe('updateTune / updateUserTune', () => {
  it('bumps updated_at, keeps one outbox entry per row, and ignores undefined', async () => {
    const { tuneId, userTuneId } = await createTune(
      db,
      { composer_names: [], title: 'Angeline', key: 'A' },
      { learned_from_names: [], status: 'known' },
    )
    vi.setSystemTime(new Date('2026-09-11T10:05:00.000Z'))
    await updateTune(db, tuneId, {
      tunings: { violin: { tuning: 'AEAE' }, five_string_banjo: { tuning: 'gDGBD' } },
      key: undefined,
    })
    await updateUserTune(db, userTuneId, { notes: 'from Bruce' })
    const tune = await db.tunes.get(tuneId)
    expect(tune).toMatchObject({
      key: 'A',
      tunings: { violin: { tuning: 'AEAE' }, five_string_banjo: { tuning: 'gDGBD' } },
      updated_at: '2026-09-11T10:05:00.000Z',
    })
    expect((await db.user_tunes.get(userTuneId))?.notes).toBe('from Bruce')
    expect(await pendingBatch(db)).toHaveLength(2)
    expect((await pendingFor(db, 'tunes', tuneId))?.data?.tunings).toEqual({
      violin: { tuning: 'AEAE' },
      five_string_banjo: { tuning: 'gDGBD' },
    })
  })

  it('archives and unarchives through archived_at', async () => {
    const { userTuneId } = await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    await setArchived(db, userTuneId, true)
    expect((await db.user_tunes.get(userTuneId))?.archived_at).toBe('2026-09-11T10:00:00.000Z')
    await setArchived(db, userTuneId, false)
    expect((await db.user_tunes.get(userTuneId))?.archived_at).toBeNull()
  })
})

describe('updateTuneEntry', () => {
  it('saves the tune and the user tune together', async () => {
    const ids = await createTune(
      db,
      { composer_names: [], title: 'Angeline' },
      { learned_from_names: [], status: 'known' },
    )
    await updateTuneEntry(db, ids, { key: 'A' }, { notes: 'from Bruce' })
    expect((await db.tunes.get(ids.tuneId))?.key).toBe('A')
    expect((await db.user_tunes.get(ids.userTuneId))?.notes).toBe('from Bruce')
  })

  it('writes neither row when the user tune write fails', async () => {
    const { tuneId, userTuneId } = await createTune(
      db,
      { composer_names: [], title: 'Angeline' },
      { learned_from_names: [], status: 'known' },
    )
    await db.outbox.clear()
    await db.user_tunes.delete(userTuneId)
    await expect(
      updateTuneEntry(db, { tuneId, userTuneId }, { key: 'A' }, { notes: 'from Bruce' }),
    ).rejects.toThrow(TUNE_NOT_FOUND)
    expect((await db.tunes.get(tuneId))?.key).toBeNull()
    expect(await pendingBatch(db)).toHaveLength(0)
  })
})

describe('deleteTune', () => {
  it("tombstones the tune and its dependents, turning their queued changes into deletes but dropping its user tune's, and unfiles its recordings", async () => {
    const { tuneId, userTuneId } = await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    const linkId = await addLink(db, tuneId, { url: 'https://youtu.be/abc', provider: 'youtube' })
    const [scanId] = await addScans(db, tuneId, [
      { blob: new Blob(['jpeg']), width: 10, height: 20 },
    ])
    const listId = await createList(db, 'Tuesday')
    const itemId = await addToList(db, listId, userTuneId)
    const recordingId = 'recording-1'
    await beginCapture(db, recordingId, { tuneId: null, recordedAt: new Date().toISOString() })
    await appendChunk(db, recordingId, 0, new Blob(['x']))
    await finishCapture(db, recordingId, {
      tuneId,
      mime: 'audio/mp4',
      durationMs: 1000,
      recordedAt: '2026-09-11T10:00:00.000Z',
      peaks: null,
    })
    vi.setSystemTime(new Date('2026-09-11T11:00:00.000Z'))
    await deleteTune(db, tuneId, { deleteRecordings: false })

    for (const row of [
      await db.tunes.get(tuneId),
      await db.user_tunes.get(userTuneId),
      await db.recording_links.get(linkId),
      await db.list_items.get(itemId),
      await db.scans.get(scanId!),
    ]) {
      expect(row?.deleted_at).toBe('2026-09-11T11:00:00.000Z')
    }
    expect(await db.recordings.get(recordingId)).toMatchObject({ tune_id: null, deleted_at: null })
    const queued = await pendingBatch(db)
    expect(queued.map((e) => [e.table, e.op, e.op === 'delete' ? e.updated_at : null])).toEqual([
      ['tunes', 'delete', '2026-09-11T11:00:00.000Z'],
      ['recording_links', 'delete', '2026-09-11T11:00:00.000Z'],
      ['scans', 'delete', '2026-09-11T11:00:00.000Z'],
      ['lists', 'upsert', null],
      ['list_items', 'delete', '2026-09-11T11:00:00.000Z'],
      ['recordings', 'upsert', null],
    ])
  })

  it("with deleteRecordings queues each recording's own delete", async () => {
    const { tuneId } = await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    await db.recordings.bulkPut([
      recordingRow('rec-1', { tune_id: tuneId }),
      recordingRow('rec-2', { tune_id: tuneId, position: 1 }),
    ])
    await db.recording_loops.put(loopRow({ id: 'loop-1', recording_id: 'rec-1' }))
    await db.recording_files.bulkPut([recordingFile('rec-1'), recordingFile('rec-2')])

    await deleteTune(db, tuneId, { deleteRecordings: true })

    for (const id of ['rec-1', 'rec-2']) {
      expect((await db.recordings.get(id))?.deleted_at).toBe('2026-09-11T10:00:00.000Z')
      expect(await pendingFor(db, 'recordings', id)).toMatchObject({ op: 'delete' })
      expect(await db.recording_files.get(id)).toBeUndefined()
    }
    expect((await pendingFor(db, 'recordings', 'rec-1'))?.cascaded).toEqual([
      { table: 'recording_loops', id: 'loop-1' },
    ])
    const tuneDelete = await pendingFor(db, 'tunes', tuneId)
    expect(tuneDelete?.cascaded?.some((ref) => ref.table === 'recordings')).toBe(false)
  })

  it('keeps a held split parent unfiled when recordings are chosen', async () => {
    const { tuneId } = await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    await db.recordings.bulkPut([
      recordingRow('parent', { tune_id: tuneId }),
      recordingRow('piece', { state: 'processing', split_from_id: 'parent' }),
    ])
    await db.outbox.clear()

    await deleteTune(db, tuneId, { deleteRecordings: true })

    expect(await db.recordings.get('parent')).toMatchObject({
      tune_id: null,
      deleted_at: null,
      updated_at: '2026-01-01T00:00:00.000Z',
    })
    expect(await pendingFor(db, 'recordings', 'parent')).toBeUndefined()
    expect((await db.recordings.get('piece'))?.deleted_at).toBeNull()
  })

  it('keeps the unsent files of the scans the delete takes with it and releases their holds', async () => {
    const { tuneId } = await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    const [scanId] = await addScans(db, tuneId, [
      { blob: new Blob(['jpeg']), width: 10, height: 20 },
    ])
    await addLocalOnlyRows(db, [scanId!, 'other-recording'])

    await deleteTune(db, tuneId, { deleteRecordings: false })

    expect(await db.scan_files.get(scanId!)).toBeDefined()
    expect(await getMeta<string[]>(db, META_LOCAL_ONLY_ROWS, [])).toEqual(['other-recording'])
  })
})

describe('setPlaySource', () => {
  it('writes one column, clears the other, and queues the user tune', async () => {
    const { userTuneId } = await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    await db.outbox.clear()
    await setPlaySource(db, userTuneId, { kind: 'recording', id: 'rec-1' })
    expect(await db.user_tunes.get(userTuneId)).toMatchObject({
      play_recording_id: 'rec-1',
      play_link_id: null,
    })
    expect(await pendingFor(db, 'user_tunes', userTuneId)).toBeDefined()

    await setPlaySource(db, userTuneId, { kind: 'link', id: 'link-1' })
    expect(await db.user_tunes.get(userTuneId)).toMatchObject({
      play_recording_id: null,
      play_link_id: 'link-1',
    })

    await setPlaySource(db, userTuneId, null)
    expect(await db.user_tunes.get(userTuneId)).toMatchObject({
      play_recording_id: null,
      play_link_id: null,
    })
  })

  it('throws for a missing user tune', async () => {
    await expect(setPlaySource(db, 'nope', null)).rejects.toThrow(TUNE_NOT_FOUND)
  })

  it('throws for a soft-deleted user tune and leaves it unqueued', async () => {
    const { userTuneId } = await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    await db.user_tunes.update(userTuneId, { deleted_at: '2026-09-11T09:00:00.000Z' })
    await db.outbox.clear()
    await expect(setPlaySource(db, userTuneId, { kind: 'recording', id: 'rec-1' })).rejects.toThrow(
      TUNE_NOT_FOUND,
    )
    expect(await pendingFor(db, 'user_tunes', userTuneId)).toBeUndefined()
  })
})
