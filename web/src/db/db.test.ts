import Dexie from 'dexie'
import { beforeEach, describe, expect, it } from 'vitest'
import openapi from '../../../api/openapi.json'
import { SLIPPERY_HILL_SOURCE_NAME } from '../constants'
import { noopAnalytics } from '../usage/client'
import { openTestDb } from '../test/db'
import { createFakeApi } from '../test/fakeApi'
import {
  entitlementRow,
  linkRow,
  loopRow,
  playEventRow,
  practiceSessionRow,
  recordingFile,
  recordingRow,
  scanFile,
  scanRow,
  scanViewRow,
  userSettingsRow,
  userTuneRow,
} from '../test/rows'
import { transfersSettled } from '../test/transfers'
import { createSyncEngine } from '../sync/engine'
import { isLiveHandoff } from '../sync/transfers'
import {
  getKeepOffline,
  getMeta,
  getPullCursor,
  META_AI_TURNED_OFF,
  META_KEEP_OFFLINE,
  META_PULL_CURSOR,
  META_SCAN_INVERT,
  setMeta,
  setPullCursor,
} from './meta'
import { enqueue, pendingBatch, pendingFor } from './outbox'
import { SCAN_STORAGE_FULL_ERROR } from './scans'
import {
  CrosstuneDb,
  databaseName,
  deleteDatabase,
  eventTables,
  NewerDatabaseError,
  openDatabase,
  repull,
  rowsTable,
  syncTables,
} from './schema'
import { stripOwnership, toChangeData, type LocalList, type LocalTune } from './types'

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
})

const tune: LocalTune = {
  id: '018f0000-0000-7000-8000-000000000001',
  created_at: '2026-09-11T00:00:00.000Z',
  updated_at: '2026-09-11T00:00:00.000Z',
  deleted_at: null,
  server_seq: 0,
  title: "Soldier's Joy",
  alternate_titles: [],
  genre: null,
  tune_type: null,
  modes: ['major'],
  composer: null,
  composer_names: [],
  lyrics: null,
  key: 'D',
  tunings: {},
  part_structure: 'AABB',
  time_signature: '4/4',
  is_crooked: false,
}

const ISOLATE_DEFAULTS = {
  is_mono: null,
  isolate_effect: 'solo',
  isolate_pan_start: -100,
  isolate_pan_end: 100,
  isolate_low_hz: 40,
  isolate_high_hz: 16000,
}

describe('schema', () => {
  it('opens with every synced and event table plus outbox and meta', async () => {
    await db.open()
    expect(db.tables.map((t) => t.name).sort()).toEqual([
      'entitlements',
      'list_items',
      'lists',
      'meta',
      'outbox',
      'places',
      'play_events',
      'practice_sessions',
      'recording_chunks',
      'recording_files',
      'recording_links',
      'recording_loops',
      'recordings',
      'scan_files',
      'scan_views',
      'scans',
      'status_changes',
      'tunes',
      'user_settings',
      'user_tunes',
    ])
  })

  it('names the database after the user and deletes it on request', async () => {
    const other = openDatabase('user_abc')
    await other.open()
    other.close()
    expect(databaseName('user_abc')).toBe('crosstune-user_abc')
    await deleteDatabase('user_abc')
    expect(await Dexie.exists('crosstune-user_abc')).toBe(false)
  })

  it('opens at the current version with the recording tables', async () => {
    const db = openTestDb()
    await db.open()
    expect(db.tables.map((t) => t.name)).toEqual(
      expect.arrayContaining(['recordings', 'recording_files', 'recording_chunks']),
    )
    expect(db.verno).toBe(30)
  })

  const CURRENT_STORES = [
    'entitlements',
    'list_items',
    'lists',
    'meta',
    'outbox',
    'places',
    'play_events',
    'practice_sessions',
    'recording_chunks',
    'recording_files',
    'recording_links',
    'recording_loops',
    'recordings',
    'scan_files',
    'scan_views',
    'scans',
    'status_changes',
    'tunes',
    'user_settings',
    'user_tunes',
  ]

  it('starts a version 4 database over in tune names and keeps local preferences', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v4 = new Dexie(name)
    v4.version(4).stores({
      songs: 'id, title',
      user_songs: 'id, song_id',
      recording_links: 'id, song_id',
      lists: 'id',
      list_items: 'id, list_id, user_song_id',
      user_settings: 'id',
      recordings: 'id, song_id',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const filters = { status: 'learning', key: 'D' }
    await v4.table('songs').put({ id: tune.id, title: tune.title })
    await v4.table('user_songs').put({ id: 'us-1', song_id: tune.id, status: 'known' })
    await v4.table('recording_links').put({ id: 'link-1', song_id: tune.id })
    await v4.table('lists').put({ id: 'list-1', name: 'Friday' })
    await v4.table('list_items').put({ id: 'item-1', list_id: 'list-1', user_song_id: 'us-1' })
    await v4.table('user_settings').put({ id: 'settings-1', instruments: ['violin'] })
    await v4.table('recordings').put({ id: 'rec-1', song_id: tune.id })
    await v4
      .table('recording_files')
      .put({ id: 'rec-2', local_state: 'captured', song_id: tune.id })
    await v4.table('recording_chunks').put({ recording_id: 'rec-2', idx: 0, blob: 'chunk' })
    // Version 4's outbox store is '++seq, &[table+row_id]': seq is autoincrement, so omit it on insert.
    await v4.table('outbox').add({
      table: 'user_songs',
      row_id: 'us-1',
      op: 'upsert',
      updated_at: tune.updated_at,
      data: { song_id: tune.id, status: 'known' },
    })
    await v4.table('meta').bulkPut([
      { key: META_PULL_CURSOR, value: 42 },
      { key: 'catalog_filters', value: filters },
      { key: META_KEEP_OFFLINE, value: true },
    ])
    v4.close()

    const upgraded = new CrosstuneDb(name)
    try {
      await upgraded.open()
      expect(upgraded.verno).toBe(30)
      expect(Array.from(upgraded.backendDB().objectStoreNames).sort()).toEqual(CURRENT_STORES)
      const kept = ['meta', 'recording_files', 'recording_chunks']
      for (const table of upgraded.tables) {
        if (!kept.includes(table.name)) expect(await table.count(), table.name).toBe(0)
      }
      expect((await upgraded.recording_files.toArray()).map((f) => f.id)).toEqual(['rec-2'])
      expect(await upgraded.recording_chunks.count()).toBe(1)
      expect(await getPullCursor(upgraded)).toBe(0)
      expect(await getMeta(upgraded, 'catalog_filters', null)).toEqual(filters)
      expect(await getKeepOffline(upgraded)).toBe(true)
    } finally {
      await upgraded.delete()
    }
  })

  it('starts a version 1 database over with every current store', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v1 = new Dexie(name)
    v1.version(1).stores({
      songs: 'id, title',
      user_songs: 'id, song_id',
      recording_links: 'id, song_id',
      lists: 'id',
      list_items: 'id, list_id, user_song_id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    await v1.table('songs').put({ id: tune.id, title: tune.title, tuning: 'AEAE' })
    await v1.table('meta').put({ key: META_PULL_CURSOR, value: 7 })
    v1.close()

    const upgraded = new CrosstuneDb(name)
    try {
      await upgraded.open()
      expect(Array.from(upgraded.backendDB().objectStoreNames).sort()).toEqual(CURRENT_STORES)
      expect(await upgraded.tunes.count()).toBe(0)
      expect(await getPullCursor(upgraded)).toBe(0)
    } finally {
      await upgraded.delete()
    }
  })

  it('keeps unsent changes and unuploaded recordings when a version 6 database opens', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v6 = new Dexie(name)
    v6.version(6).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    await v6
      .table('recordings')
      .bulkPut([recordingRow('rec-captured'), recordingRow('rec-uploading')])
    await v6.table('recording_files').bulkPut([
      { id: 'rec-captured', local_state: 'captured' },
      { id: 'rec-uploading', local_state: 'uploading' },
    ])
    await v6.table('recording_chunks').bulkPut([
      { recording_id: 'rec-uploading', idx: 0, blob: 'chunk-0' },
      { recording_id: 'rec-uploading', idx: 1, blob: 'chunk-1' },
    ])
    for (const [table, rowId] of [
      ['recordings', 'rec-captured'],
      ['tunes', tune.id],
    ]) {
      await v6.table('outbox').add({
        table,
        row_id: rowId,
        op: 'upsert',
        updated_at: tune.updated_at,
        data: {},
      })
    }
    await v6.table('meta').put({ key: META_PULL_CURSOR, value: 42 })
    v6.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      expect((await opened.recordings.toArray()).map((r) => r.id).sort()).toEqual([
        'rec-captured',
        'rec-uploading',
      ])
      expect((await opened.recording_files.toArray()).map((f) => f.id).sort()).toEqual([
        'rec-captured',
        'rec-uploading',
      ])
      expect(
        await opened.recording_chunks.where('recording_id').equals('rec-uploading').count(),
      ).toBe(2)
      expect((await opened.outbox.orderBy('seq').toArray()).map((e) => e.row_id)).toEqual([
        'rec-captured',
        tune.id,
      ])
      expect(await getPullCursor(opened)).toBe(0)
      expect(await opened.recording_loops.count()).toBe(0)
      expect(opened.verno).toBe(30)
    } finally {
      await opened.delete()
    }
  })

  it('drops the label from stored and queued links when a version 7 database opens', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v7 = new Dexie(name)
    v7.version(7).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id',
      recording_loops: 'id, recording_id',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const link = { ...linkRow('link-1', tune.id), label: 'slow version' }
    await v7.table('recording_links').put(link)
    await v7.table('outbox').bulkAdd([
      {
        table: 'recording_links',
        row_id: link.id,
        op: 'upsert',
        updated_at: link.updated_at,
        data: toChangeData(link, 'recording_links'),
      },
      {
        table: 'recordings',
        row_id: 'rec-1',
        op: 'upsert',
        updated_at: link.updated_at,
        data: { label: 'A part' },
      },
    ])
    await v7.table('meta').put({ key: META_PULL_CURSOR, value: 42 })
    v7.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      expect(await opened.recording_links.get(link.id)).toEqual(linkRow('link-1', tune.id))
      const [linkChange, recordingChange] = await opened.outbox.orderBy('seq').toArray()
      expect(linkChange?.data).toEqual(toChangeData(linkRow('link-1', tune.id), 'recording_links'))
      expect(recordingChange?.data).toEqual({
        label: 'A part',
        origin: 'own',
        origin_url: null,
        notes: null,
        players: null,
        place_name: null,
        place_lat: null,
        place_lon: null,
        place_accuracy_m: null,
        split_from_id: null,
        split_id: null,
        split_size: null,
        created_by_split_id: null,
        ...ISOLATE_DEFAULTS,
      })
      expect(await getPullCursor(opened)).toBe(0)
    } finally {
      await opened.delete()
    }
  })

  it('version 11 resets the pull cursor', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v10 = new Dexie(name)
    v10.version(10).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    await v10.table('outbox').add({
      table: 'tunes',
      row_id: tune.id,
      op: 'upsert',
      updated_at: tune.updated_at,
      data: {},
    })
    await v10.table('meta').put({ key: META_PULL_CURSOR, value: 42 })
    v10.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      expect(await getPullCursor(opened)).toBe(0)
      expect((await opened.outbox.toArray()).map((e) => e.row_id)).toEqual([tune.id])
      expect(await opened.scans.count()).toBe(0)
    } finally {
      await opened.delete()
    }
  })

  it('version 16 resets the pull cursor and adds the entitlements store', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v15 = new Dexie(name)
    v15.version(15).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    await v15.table('outbox').add({
      table: 'tunes',
      row_id: tune.id,
      op: 'upsert',
      updated_at: tune.updated_at,
      data: {},
    })
    await v15.table('meta').put({ key: META_PULL_CURSOR, value: 42 })
    v15.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      expect(await getPullCursor(opened)).toBe(0)
      expect((await opened.outbox.toArray()).map((e) => e.row_id)).toEqual([tune.id])
      expect(await opened.entitlements.count()).toBe(0)
    } finally {
      await opened.delete()
    }
  })

  it('version 17 indexes scan files by their error', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v16 = new Dexie(name)
    v16.version(16).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      entitlements: 'id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const file = (id: string, error: string | null) => ({
      id,
      blob: new Blob(['jpeg']),
      origin: 'captured',
      error,
      next_attempt_at: null,
      upload_attempts: 0,
    })
    await v16
      .table('scan_files')
      .bulkPut([file('refused', SCAN_STORAGE_FULL_ERROR), file('waiting', null)])
    await v16.table('meta').put({ key: META_PULL_CURSOR, value: 42 })
    v16.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      // Version 22 starts the next pull over.
      expect(await getPullCursor(opened)).toBe(0)
      expect(
        await opened.scan_files.where('error').equals(SCAN_STORAGE_FULL_ERROR).primaryKeys(),
      ).toEqual(['refused'])
    } finally {
      await opened.delete()
    }
  })

  it('version 18 fills a missing trial start with null, keeps a synced one', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v17 = new Dexie(name)
    v17.version(17).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin, error',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      entitlements: 'id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const legacy: Record<string, unknown> = entitlementRow({
      trial_ends_at: '2026-11-01T00:00:00.000Z',
    })
    delete legacy.trial_starts_at
    const synced = entitlementRow({
      id: 'entitlement-2',
      trial_starts_at: '2026-10-01T00:00:00.000Z',
      trial_ends_at: '2026-11-01T00:00:00.000Z',
    })
    await v17.table('entitlements').bulkPut([legacy, synced])
    await v17.table('meta').put({ key: META_PULL_CURSOR, value: 42 })
    v17.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      // Version 22 starts the next pull over.
      expect(await getPullCursor(opened)).toBe(0)
      expect(await opened.entitlements.get(legacy.id as string)).toEqual(
        entitlementRow({ trial_ends_at: '2026-11-01T00:00:00.000Z' }),
      )
      expect(await opened.entitlements.get(synced.id)).toEqual(synced)
    } finally {
      await opened.delete()
    }
  })

  it('version 19 fills missing paid grants with none, keeps synced ones', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v18 = new Dexie(name)
    v18.version(18).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin, error',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      entitlements: 'id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const legacy: Record<string, unknown> = entitlementRow({ premium_source: 'comp' })
    delete legacy.paid_grants
    const synced = entitlementRow({
      id: 'entitlement-2',
      premium_source: 'comp',
      paid_grants: [{ source: 'stripe', expires_at: null, auto_renews: true }],
    })
    await v18.table('entitlements').bulkPut([legacy, synced])
    await v18.table('meta').put({ key: META_PULL_CURSOR, value: 42 })
    v18.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      // Version 22 starts the next pull over.
      expect(await getPullCursor(opened)).toBe(0)
      expect(await opened.entitlements.get(legacy.id as string)).toEqual(
        entitlementRow({ premium_source: 'comp' }),
      )
      expect(await opened.entitlements.get(synced.id)).toEqual(synced)
    } finally {
      await opened.delete()
    }
  })

  it('version 20 drops the scan requeue list', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v19 = new Dexie(name)
    v19.version(19).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin, error',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      entitlements: 'id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    await v19.table('meta').bulkPut([
      { key: META_PULL_CURSOR, value: 42 },
      { key: 'scan_requeues', value: { basis: 'tune none', ids: ['scan-1'] } },
    ])
    v19.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      // Version 22 starts the next pull over.
      expect(await getPullCursor(opened)).toBe(0)
      expect(await opened.meta.get('scan_requeues')).toBeUndefined()
    } finally {
      await opened.delete()
    }
  })

  it('version 21 fills the notes, players, and place of stored and queued recordings with null', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v20 = new Dexie(name)
    v20.version(20).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin, error',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      entitlements: 'id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const keys = ['notes', 'players', 'place_name', 'place_lat', 'place_lon', 'place_accuracy_m']
    const legacy: Record<string, unknown> = recordingRow('rec-1')
    for (const key of keys) delete legacy[key]
    await v20.table('recordings').put(legacy)
    await v20.table('outbox').add({
      table: 'recordings',
      row_id: 'rec-1',
      op: 'upsert',
      updated_at: '2026-01-01T00:00:00.000Z',
      data: { label: 'A part' },
    })
    await v20.table('meta').put({ key: META_PULL_CURSOR, value: 42 })
    v20.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      // Version 22 starts the next pull over.
      expect(await getPullCursor(opened)).toBe(0)
      expect(await opened.recordings.get('rec-1')).toEqual(recordingRow('rec-1'))
      const [change] = await opened.outbox.orderBy('seq').toArray()
      expect(change?.data).toEqual({
        label: 'A part',
        notes: null,
        players: null,
        place_name: null,
        place_lat: null,
        place_lon: null,
        place_accuracy_m: null,
        place_id: null,
        place_origin: null,
        split_from_id: null,
        split_id: null,
        split_size: null,
        created_by_split_id: null,
        ...ISOLATE_DEFAULTS,
      })
    } finally {
      await opened.delete()
    }
  })

  it('version 23 adds the split columns', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v22 = new Dexie(name)
    v22.version(22).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin, error',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      entitlements: 'id',
      places: 'id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const legacy = (id: string) => {
      const row: Record<string, unknown> = recordingRow(id)
      for (const key of [
        'split_from_id',
        'split_id',
        'split_size',
        'created_by_split_id',
        'split_completed_id',
      ]) {
        delete row[key]
      }
      return row
    }
    await v22.table('recordings').bulkPut([legacy('rec-1'), legacy('rec-2')])
    await v22.table('outbox').add({
      table: 'recordings',
      row_id: 'rec-1',
      op: 'upsert',
      updated_at: '2026-01-01T00:00:00.000Z',
      data: { label: 'A part' },
    })
    v22.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      expect(await opened.recordings.get('rec-1')).toEqual(recordingRow('rec-1'))
      expect(await opened.recordings.where('split_from_id').equals('none').count()).toBe(0)
      const [change] = await opened.outbox.orderBy('seq').toArray()
      expect(change?.data).toEqual({
        label: 'A part',
        split_from_id: null,
        split_id: null,
        split_size: null,
        created_by_split_id: null,
        ...ISOLATE_DEFAULTS,
      })
    } finally {
      await opened.delete()
    }
  })

  it('version 24 adds the isolate columns', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v23 = new Dexie(name)
    v23.version(23).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state, split_from_id',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin, error',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      entitlements: 'id',
      places: 'id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const legacy = (id: string) => {
      const row: Record<string, unknown> = recordingRow(id)
      for (const key of Object.keys(ISOLATE_DEFAULTS)) {
        delete row[key]
      }
      return row
    }
    await v23.table('recordings').bulkPut([legacy('rec-1'), legacy('rec-2')])
    await v23.table('outbox').add({
      table: 'recordings',
      row_id: 'rec-1',
      op: 'upsert',
      updated_at: '2026-01-01T00:00:00.000Z',
      data: { label: 'A part' },
    })
    v23.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      expect(await opened.recordings.get('rec-1')).toEqual(recordingRow('rec-1'))
      expect(await opened.recordings.get('rec-2')).toEqual(recordingRow('rec-2'))
      const [change] = await opened.outbox.orderBy('seq').toArray()
      expect(change?.data).toEqual({
        label: 'A part',
        ...ISOLATE_DEFAULTS,
      })
    } finally {
      await opened.delete()
    }
  })

  it('version 25 indexes recordings by deletion and keeps every row', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v24 = new Dexie(name)
    v24.version(24).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state, split_from_id',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin, error',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      entitlements: 'id',
      places: 'id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    await v24
      .table('recordings')
      .bulkPut([
        recordingRow('live'),
        recordingRow('gone', { deleted_at: '2026-02-01T00:00:00.000Z' }),
      ])
    v24.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      expect(await opened.recordings.count()).toBe(2)
      expect(await opened.recordings.orderBy('deleted_at').primaryKeys()).toEqual(['gone'])
    } finally {
      await opened.delete()
    }
  })

  it('a recording file stored before version 26 reads as no hand-off', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v25 = new Dexie(name)
    v25.version(25).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state, split_from_id, deleted_at',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin, error',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      entitlements: 'id',
      places: 'id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const stored = recordingFile('rec-1', {
      local_state: 'uploading',
      bytes: 3,
      mime: 'audio/mp4',
      upload_attempts: 2,
      next_attempt_at: 1000,
    })
    const legacy: Record<string, unknown> = { ...stored }
    delete legacy.handoff
    await v25.table('recording_files').put(legacy)
    v25.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      const file = await opened.recording_files.get('rec-1')
      expect(file).toEqual(legacy)
      expect(isLiveHandoff(file, 0)).toBe(false)
    } finally {
      await opened.delete()
    }
  })

  it('version 27 gives stored and queued plays and practice sessions the play history defaults', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v26 = new Dexie(name)
    v26.version(26).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state, split_from_id, deleted_at',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin, error',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      entitlements: 'id',
      places: 'id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const play: Record<string, unknown> = { ...playEventRow('play-1') }
    for (const key of ['timed', 'skipped', 'repeated', 'opened_externally', 'service']) {
      delete play[key]
    }
    const session: Record<string, unknown> = { ...practiceSessionRow('session-1') }
    delete session.isolate
    await v26.table('play_events').put(play)
    await v26.table('practice_sessions').put(session)
    await v26.table('outbox').bulkAdd([
      { table: 'play_events', row_id: 'play-1', op: 'upsert', updated_at: '', data: play },
      {
        table: 'practice_sessions',
        row_id: 'session-1',
        op: 'upsert',
        updated_at: '',
        data: session,
      },
    ])
    v26.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      const playDefaults = {
        timed: true,
        skipped: false,
        repeated: false,
        opened_externally: false,
        service: null,
      }
      expect(await opened.play_events.get('play-1')).toEqual({ ...play, ...playDefaults })
      expect(await opened.practice_sessions.get('session-1')).toEqual({ ...session, isolate: null })
      expect((await opened.outbox.orderBy('seq').toArray()).map((e) => e.data)).toEqual([
        { ...play, ...playDefaults },
        { ...session, isolate: null },
      ])
    } finally {
      await opened.delete()
    }
  })

  it('version 28 gives stored recordings, tunes, and user tunes their name lists and the recording source and key', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v27 = new Dexie(name)
    v27.version(27).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state, split_from_id, deleted_at',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin, error',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      entitlements: 'id',
      places: 'id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const withoutKeys = (row: object, keys: readonly string[]) => {
      const copy: Record<string, unknown> = { ...row }
      for (const key of keys) delete copy[key]
      return copy
    }
    const recordingKeys = ['player_names', 'source_name', 'source_url', 'key']
    const before = {
      recording: withoutKeys(recordingRow('rec-old', { players: 'A and B' }), recordingKeys),
      // More names than a list holds: the list keeps the first 50, as the API's migration does.
      crowdedRecording: withoutKeys(
        recordingRow('rec-crowded', {
          players: Array.from({ length: 60 }, (_, i) => `P${i}`).join(','),
        }),
        recordingKeys,
      ),
      // Pulled from the server before this build, so it already holds the list.
      pulledRecording: withoutKeys(
        recordingRow('rec-pulled', { players: 'A and B', player_names: ['A and B'] }),
        ['source_name', 'source_url', 'key'],
      ),
      tune: withoutKeys({ ...tune, composer: 'Ed Haley; Trad.' }, ['composer_names']),
      pulledTune: { ...tune, id: 'tune-pulled', composer: 'A & B', composer_names: ['A & B'] },
      userTune: withoutKeys(userTuneRow('ut-old', tune.id, { learned_from: 'C / D' }), [
        'learned_from_names',
      ]),
      pulledUserTune: userTuneRow('ut-pulled', tune.id, {
        learned_from: 'C / D',
        learned_from_names: ['C / D'],
      }),
    }
    const pageUrl = 'https://www.slippery-hill.com/recording/7'
    const imports = {
      live: withoutKeys(
        recordingRow('rec-import', { origin: 'slippery_hill', origin_url: pageUrl }),
        recordingKeys,
      ),
      deleted: withoutKeys(
        recordingRow('rec-import-gone', {
          origin: 'slippery_hill',
          origin_url: pageUrl,
          deleted_at: '2026-02-01T00:00:00.000Z',
        }),
        recordingKeys,
      ),
      pulled: withoutKeys(
        recordingRow('rec-import-pulled', {
          origin: 'slippery_hill',
          origin_url: pageUrl,
          source_name: 'Field recordings',
          source_url: null,
        }),
        ['player_names', 'key'],
      ),
    }
    await v27
      .table('recordings')
      .bulkPut([
        before.recording,
        before.crowdedRecording,
        before.pulledRecording,
        ...Object.values(imports),
      ])
    await v27.table('tunes').bulkPut([before.tune, before.pulledTune])
    await v27.table('user_tunes').bulkPut([before.userTune, before.pulledUserTune])
    const queued = [
      {
        table: 'recordings',
        row_id: 'rec-old',
        op: 'upsert',
        updated_at: '',
        data: before.recording,
      },
      { table: 'tunes', row_id: tune.id, op: 'upsert', updated_at: '', data: before.tune },
      {
        table: 'user_tunes',
        row_id: 'ut-old',
        op: 'upsert',
        updated_at: '',
        data: before.userTune,
      },
    ]
    await v27.table('outbox').bulkAdd(queued)
    await v27.table('meta').bulkPut([
      { key: META_PULL_CURSOR, value: 42 },
      { key: 'recordings_origin', value: 'own' },
    ])
    v27.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      const recordingDefaults = { source_name: null, source_url: null, key: null }
      expect(await opened.recordings.get('rec-old')).toEqual({
        ...before.recording,
        ...recordingDefaults,
        player_names: ['A', 'B'],
      })
      expect((await opened.recordings.get('rec-crowded'))?.player_names).toEqual(
        Array.from({ length: 50 }, (_, i) => `P${i}`),
      )
      expect(await opened.recordings.get('rec-pulled')).toEqual({
        ...before.pulledRecording,
        ...recordingDefaults,
      })
      expect(await opened.recordings.get('rec-import')).toMatchObject({
        source_name: SLIPPERY_HILL_SOURCE_NAME,
        source_url: pageUrl,
      })
      expect(await opened.recordings.get('rec-import-gone')).toMatchObject({
        source_name: null,
        source_url: null,
      })
      expect(await opened.recordings.get('rec-import-pulled')).toMatchObject({
        source_name: 'Field recordings',
        source_url: null,
      })
      expect(await opened.tunes.get(tune.id)).toEqual({
        ...before.tune,
        composer_names: ['Ed Haley', 'Trad.'],
      })
      expect(await opened.tunes.get('tune-pulled')).toEqual(before.pulledTune)
      expect(await opened.user_tunes.get('ut-old')).toEqual({
        ...before.userTune,
        learned_from_names: ['C', 'D'],
      })
      expect(await opened.user_tunes.get('ut-pulled')).toEqual(before.pulledUserTune)
      expect((await opened.outbox.orderBy('seq').toArray()).map((e) => e.data)).toEqual(
        queued.map((e) => e.data),
      )
      expect(await opened.meta.get('recordings_origin')).toBeUndefined()
      expect(await getPullCursor(opened)).toBe(0)
    } finally {
      await opened.delete()
    }
  })

  it('version 29 gives stored recordings their tunings and links their key and tunings', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v28 = new Dexie(name)
    v28.version(28).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state, split_from_id, deleted_at',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin, error',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      entitlements: 'id',
      places: 'id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const recording: Record<string, unknown> = { ...recordingRow('rec-old') }
    delete recording.tunings
    const link: Record<string, unknown> = { ...linkRow('link-old', tune.id) }
    for (const key of ['key', 'mode', 'tunings']) delete link[key]
    // Pulled from the server before this build, so each already holds its values.
    const tunings = { violin: { tuning: 'GDAD' } }
    const pulledRecording = recordingRow('rec-pulled', { tunings })
    const pulledLink = linkRow('link-pulled', tune.id, { key: 'G', mode: 'major', tunings })
    await v28.table('recordings').bulkPut([recording, pulledRecording])
    await v28.table('recording_links').bulkPut([link, pulledLink])
    const queued = [
      { table: 'recordings', row_id: 'rec-old', op: 'upsert', updated_at: '', data: recording },
      { table: 'recording_links', row_id: 'link-old', op: 'upsert', updated_at: '', data: link },
    ]
    await v28.table('outbox').bulkAdd(queued)
    await v28.table('meta').put({ key: META_PULL_CURSOR, value: 42 })
    v28.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      expect(await opened.recordings.get('rec-old')).toEqual({ ...recording, tunings: {} })
      expect(await opened.recording_links.get('link-old')).toEqual({
        ...link,
        key: null,
        mode: null,
        tunings: {},
      })
      expect(await opened.recordings.get('rec-pulled')).toEqual(pulledRecording)
      expect(await opened.recording_links.get('link-pulled')).toEqual(pulledLink)
      expect((await opened.outbox.orderBy('seq').toArray()).map((e) => e.data)).toEqual(
        queued.map((e) => e.data),
      )
      expect(await getPullCursor(opened)).toBe(0)
    } finally {
      await opened.delete()
    }
  })

  it('migrates the places table', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v21 = new Dexie(name)
    v21.version(21).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin, error',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      scan_views: 'id, started_at',
      entitlements: 'id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const legacy = (id: string, extra: Record<string, unknown>) => {
      const row: Record<string, unknown> = recordingRow(id, extra)
      delete row.place_id
      delete row.place_origin
      return row
    }
    const rows = [
      legacy('none', {}),
      legacy('device', { place_lat: 1, place_lon: 2, place_accuracy_m: 9 }),
      legacy('named', { place_lat: 1, place_lon: 2, place_name: 'Galax, VA', source: 'upload' }),
      legacy('file', { place_lat: 1, place_lon: 2, source: 'upload' }),
      legacy('unnamed', { place_lat: 1, place_lon: 2 }),
    ]
    await v21.table('recordings').bulkPut(rows)
    await v21.table('outbox').add({
      table: 'recordings',
      row_id: 'device',
      op: 'upsert',
      updated_at: '2026-01-01T00:00:00.000Z',
      data: { label: 'A part' },
    })
    await v21.table('meta').put({ key: META_PULL_CURSOR, value: 42 })
    v21.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      // The next pull starts over to fetch the places the old build skipped.
      expect(await getPullCursor(opened)).toBe(0)
      expect(await opened.places.count()).toBe(0)
      const origins = Object.fromEntries(
        (await opened.recordings.toArray()).map((r) => [r.id, [r.place_id, r.place_origin]]),
      )
      expect(origins).toEqual({
        none: [null, null],
        device: [null, 'device'],
        named: [null, 'picked'],
        file: [null, 'file'],
        unnamed: [null, 'picked'],
      })
      const [change] = await opened.outbox.orderBy('seq').toArray()
      expect(change?.data).toEqual({
        label: 'A part',
        place_id: null,
        place_origin: 'device',
        split_from_id: null,
        split_id: null,
        split_size: null,
        created_by_split_id: null,
        ...ISOLATE_DEFAULTS,
      })
    } finally {
      await opened.delete()
    }
  })

  it.each([
    { isTurnedOff: false, photos: true, text: false, kept: { ai_photos_allowed: true } },
    {
      isTurnedOff: true,
      photos: false,
      text: false,
      kept: { ai_photos_allowed: false, ai_text_allowed: false },
    },
  ])(
    'version 30 keeps the queued yeses, and a no only when AI was turned off: $isTurnedOff',
    async ({ isTurnedOff, photos, text, kept }) => {
      const name = `crosstune-test-${crypto.randomUUID()}`
      const v29 = new Dexie(name)
      v29.version(29).stores({
        tunes: 'id, title',
        user_tunes: 'id, tune_id',
        recording_links: 'id, tune_id',
        lists: 'id',
        list_items: 'id, list_id, user_tune_id',
        user_settings: 'id',
        recordings: 'id, tune_id, state, split_from_id, deleted_at',
        recording_loops: 'id, recording_id',
        scans: 'id, tune_id, state',
        scan_files: 'id, origin, error',
        recording_files: 'id, local_state',
        recording_chunks: '[recording_id+idx], recording_id',
        play_events: 'id, started_at',
        practice_sessions: 'id, started_at',
        status_changes: 'id, changed_at',
        scan_views: 'id, started_at',
        entitlements: 'id',
        places: 'id',
        outbox: '++seq, &[table+row_id]',
        meta: 'key',
      })
      const row = userSettingsRow('settings-1', {
        ai_photos_allowed: photos,
        ai_text_allowed: text,
      })
      await v29.table('user_settings').put(row)
      await v29.table('outbox').add({
        table: 'user_settings',
        row_id: row.id,
        op: 'upsert',
        updated_at: row.updated_at,
        data: toChangeData(row, 'user_settings'),
      })
      if (isTurnedOff) await v29.table('meta').put({ key: META_AI_TURNED_OFF, value: true })
      v29.close()

      const upgraded = new CrosstuneDb(name)
      try {
        const data = { ...toChangeData(row, 'user_settings') }
        delete data.ai_photos_allowed
        delete data.ai_text_allowed
        expect((await pendingFor(upgraded, 'user_settings', row.id))?.data).toEqual({
          ...data,
          ...kept,
        })
        // A later change of another setting keeps what waits.
        await enqueue(upgraded, {
          table: 'user_settings',
          row_id: row.id,
          op: 'upsert',
          updated_at: '2026-09-12T10:00:00.000Z',
          data: { ...toChangeData(row, 'user_settings'), tuner_a4_hz: 442 },
        })
        expect((await pendingFor(upgraded, 'user_settings', row.id))?.data).toEqual({
          ...data,
          ...kept,
          tuner_a4_hz: 442,
        })
      } finally {
        await upgraded.delete()
      }
    },
  )

  it('version 12 splits a recording date into when it was added and when it was played', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v11 = new Dexie(name)
    v11.version(11).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
      notation_pages: 'id, tune_id, state',
      notation_files: 'id, origin',
    })
    // A version 11 row holds its one date as recorded_at and has no precision.
    const legacy = (id: string, source: string, recordedAt: string) => {
      const row: Record<string, unknown> = recordingRow(id, { source, recorded_at: recordedAt })
      delete row.added_at
      delete row.recorded_precision
      return row as { id: string; updated_at: string }
    }
    const rows = [
      legacy('microphone', 'microphone', '2026-01-01T12:00:00.000Z'),
      legacy('upload', 'upload', '2026-02-01T12:00:00.000Z'),
      legacy('import', 'import', '2026-03-01T12:00:00.000Z'),
    ]
    await v11.table('recordings').bulkPut(rows)
    await v11.table('outbox').bulkAdd([
      ...rows.map((row) => ({
        table: 'recordings',
        row_id: row.id,
        op: 'upsert',
        updated_at: row.updated_at,
        data: { ...row },
      })),
      {
        table: 'recordings',
        row_id: 'gone',
        op: 'delete',
        updated_at: '2026-04-01T00:00:00.000Z',
        data: null,
      },
    ])
    v11.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      const expected = {
        microphone: {
          added_at: '2026-01-01T12:00:00.000Z',
          recorded_at: '2026-01-01T12:00:00.000Z',
          recorded_precision: 'time',
        },
        upload: {
          added_at: '2026-02-01T12:00:00.000Z',
          recorded_at: null,
          recorded_precision: null,
        },
        import: {
          added_at: '2026-03-01T12:00:00.000Z',
          recorded_at: null,
          recorded_precision: null,
        },
      }
      for (const [id, dates] of Object.entries(expected)) {
        expect(await opened.recordings.get(id)).toMatchObject(dates)
        expect((await pendingFor(opened, 'recordings', id))?.data).toMatchObject(dates)
      }
      expect((await pendingFor(opened, 'recordings', 'gone'))?.data).toBeNull()
    } finally {
      await opened.delete()
    }
  })

  it('version 12 leaves a recording already in the new shape alone', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v11 = new Dexie(name)
    v11.version(11).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
      notation_pages: 'id, tune_id, state',
      notation_files: 'id, origin',
    })
    const dated = recordingRow('import', {
      source: 'import',
      added_at: '2026-03-01T12:00:00.000Z',
      recorded_at: '1937-01-01T00:00:00.000Z',
      recorded_precision: 'year',
    })
    const queued = recordingRow('upload', {
      source: 'upload',
      added_at: '2026-02-01T12:00:00.000Z',
      recorded_at: '1998-05-01T00:00:00.000Z',
      recorded_precision: 'month',
    })
    await v11.table('recordings').bulkPut([dated, queued])
    await v11.table('outbox').add({
      table: 'recordings',
      row_id: queued.id,
      op: 'upsert',
      updated_at: queued.updated_at,
      data: toChangeData(queued, 'recordings'),
    })
    v11.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      expect(await opened.recordings.get(dated.id)).toEqual(dated)
      expect(await opened.recordings.get(queued.id)).toEqual(queued)
      expect((await pendingFor(opened, 'recordings', queued.id))?.data).toEqual(
        toChangeData(queued, 'recordings'),
      )
    } finally {
      await opened.delete()
    }
  })

  it('reads stored and queued recordings as own when a version 9 database opens', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v9 = new Dexie(name)
    v9.version(9).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const { origin, origin_url, ...legacy } = recordingRow('rec-1')
    expect([origin, origin_url]).toEqual(['own', null])
    await v9.table('recordings').put(legacy)
    await v9.table('outbox').bulkAdd([
      {
        table: 'recordings',
        row_id: 'rec-1',
        op: 'upsert',
        updated_at: legacy.updated_at,
        data: legacy,
      },
      {
        table: 'tunes',
        row_id: 'tune-1',
        op: 'upsert',
        updated_at: legacy.updated_at,
        data: { title: 'Untouched' },
      },
    ])
    v9.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      expect(await opened.recordings.get('rec-1')).toMatchObject({
        origin: 'own',
        origin_url: null,
      })
      const [recordingChange, tuneChange] = await opened.outbox.orderBy('seq').toArray()
      expect(recordingChange?.data).toMatchObject({ origin: 'own', origin_url: null })
      expect(tuneChange?.data).toEqual({ title: 'Untouched' })
    } finally {
      await opened.delete()
    }
  })

  it('a v12 database keeps rows and outbox and gains the event stores', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v12 = new Dexie(name)
    v12.version(12).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      notation_pages: 'id, tune_id, state',
      notation_files: 'id, origin',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    await v12.table('tunes').put(tune)
    await v12.table('outbox').add({
      table: 'tunes',
      row_id: tune.id,
      op: 'upsert',
      updated_at: tune.updated_at,
      data: toChangeData(tune, 'tunes'),
    })
    await v12.table('meta').put({ key: META_PULL_CURSOR, value: 42 })
    v12.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      expect(await opened.tunes.get(tune.id)).toEqual(tune)
      expect((await opened.outbox.toArray()).map((e) => e.row_id)).toEqual([tune.id])
      expect(await getPullCursor(opened)).toBe(0)
      const backend = opened.backendDB()
      expect(Array.from(backend.objectStoreNames).sort()).toEqual(CURRENT_STORES)
      const tx = backend.transaction(['play_events', 'practice_sessions', 'status_changes'])
      expect(Array.from(tx.objectStore('play_events').indexNames)).toEqual(['started_at'])
      expect(Array.from(tx.objectStore('practice_sessions').indexNames)).toEqual(['started_at'])
      expect(Array.from(tx.objectStore('status_changes').indexNames)).toEqual(['changed_at'])
    } finally {
      await opened.delete()
    }
  })

  it('moves notation pages, their files, queued changes, and invert to scans at v14', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v13 = new Dexie(name)
    v13.version(13).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      notation_pages: 'id, tune_id, state',
      notation_files: 'id, origin',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const pending = scanRow('scan-1', tune.id, {
      server_seq: 0,
      state: 'pending_upload',
      file_bytes: null,
    })
    const file = scanFile('scan-1', new Blob(['jpeg'], { type: 'image/jpeg' }), {
      origin: 'captured',
    })
    await v13.table('tunes').put(tune)
    await v13.table('notation_pages').put(pending)
    await v13.table('notation_files').put(file)
    await v13.table('outbox').bulkAdd([
      {
        table: 'tunes',
        row_id: tune.id,
        op: 'upsert',
        updated_at: tune.updated_at,
        data: toChangeData(tune, 'tunes'),
      },
      {
        table: 'notation_pages',
        row_id: pending.id,
        op: 'upsert',
        updated_at: pending.updated_at,
        data: toChangeData(pending, 'scans'),
      },
    ])
    await v13.table('meta').bulkPut([
      { key: 'notation_invert', value: true },
      { key: META_PULL_CURSOR, value: 42 },
    ])
    v13.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      expect(Array.from(opened.backendDB().objectStoreNames).sort()).toEqual(CURRENT_STORES)
      expect(await opened.scans.get(pending.id)).toEqual(pending)
      expect(await opened.scans.where('state').equals('pending_upload').primaryKeys()).toEqual([
        pending.id,
      ])
      const moved = await opened.scan_files.where('origin').equals('captured').toArray()
      expect(moved.map((f) => f.id)).toEqual([file.id])
      expect(await moved[0]?.blob.text()).toBe('jpeg')
      const queued = await opened.outbox.orderBy('seq').toArray()
      expect(queued.map((e) => [e.seq, e.table, e.row_id])).toEqual([
        [1, 'tunes', tune.id],
        [2, 'scans', pending.id],
      ])
      expect(await pendingFor(opened, 'scans', pending.id)).toMatchObject({ op: 'upsert' })
      expect(await getMeta(opened, META_SCAN_INVERT, false)).toBe(true)
      expect(await opened.meta.get('notation_invert')).toBeUndefined()
      expect(await getPullCursor(opened)).toBe(0)

      // The moved scan still pushes and uploads.
      const fake = createFakeApi()
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db: opened,
        api: fake.api,
        isOnline: () => true,
      })
      await engine.sync()
      await transfersSettled(engine)
      engine.stop()
      expect(fake.pushes.flat().map((c) => c.table)).toContain('scans')
      expect(await fake.objects.get(`${pending.id}/scan.jpg`)?.text()).toBe('jpeg')
      expect(await opened.scan_files.get(pending.id)).toMatchObject({ origin: 'downloaded' })
    } finally {
      await opened.delete()
    }
  })

  it('a v14 database keeps rows, outbox, and events and gains the scan views store', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const v14 = new Dexie(name)
    v14.version(14).stores({
      tunes: 'id, title',
      user_tunes: 'id, tune_id',
      recording_links: 'id, tune_id',
      lists: 'id',
      list_items: 'id, list_id, user_tune_id',
      user_settings: 'id',
      recordings: 'id, tune_id, state',
      recording_loops: 'id, recording_id',
      recording_files: 'id, local_state',
      recording_chunks: '[recording_id+idx], recording_id',
      scans: 'id, tune_id, state',
      scan_files: 'id, origin',
      play_events: 'id, started_at',
      practice_sessions: 'id, started_at',
      status_changes: 'id, changed_at',
      outbox: '++seq, &[table+row_id]',
      meta: 'key',
    })
    const play = playEventRow('play-1')
    await v14.table('tunes').put(tune)
    await v14.table('play_events').put(play)
    await v14.table('outbox').add({
      table: 'play_events',
      row_id: play.id,
      op: 'upsert',
      updated_at: play.created_at,
      data: toChangeData(play, 'play_events'),
    })
    await v14.table('meta').put({ key: META_PULL_CURSOR, value: 42 })
    v14.close()

    const opened = new CrosstuneDb(name)
    try {
      await opened.open()
      expect(await opened.tunes.get(tune.id)).toEqual(tune)
      expect(await opened.play_events.get(play.id)).toEqual(play)
      expect((await opened.outbox.toArray()).map((e) => [e.table, e.row_id])).toEqual([
        ['play_events', play.id],
      ])
      expect(await getPullCursor(opened)).toBe(0)
      const backend = opened.backendDB()
      expect(Array.from(backend.objectStoreNames).sort()).toEqual(CURRENT_STORES)
      const tx = backend.transaction(['scan_views'])
      expect(Array.from(tx.objectStore('scan_views').indexNames)).toEqual(['started_at'])
    } finally {
      await opened.delete()
    }
  })

  it('reopens a database at the current version with every row as it was stored', async () => {
    const list: LocalList = {
      id: 'list-1',
      created_at: tune.created_at,
      updated_at: tune.updated_at,
      deleted_at: null,
      server_seq: 3,
      name: 'Tuesday jam',
      position: 0,
    }
    await db.tunes.put(tune)
    await db.user_tunes.put(userTuneRow('ut-1', tune.id))
    await db.lists.put(list)
    await db.list_items.put({
      id: 'item-1',
      created_at: tune.created_at,
      updated_at: tune.updated_at,
      deleted_at: null,
      server_seq: 4,
      list_id: list.id,
      user_tune_id: 'ut-1',
      position: 0,
    })
    await db.recording_links.put(linkRow('link-1', tune.id))
    await db.recordings.put(recordingRow('rec-1', { tune_id: tune.id, label: 'Jam' }))
    await db.recording_files.put(recordingFile('rec-1'))
    await db.recording_loops.put(loopRow({ id: 'loop-1', recording_id: 'rec-1' }))
    await db.scans.put(scanRow('scan-1', tune.id))
    await db.scan_views.put(scanViewRow('view-1'))
    await db.play_events.put(playEventRow('play-1'))
    await db.practice_sessions.put(practiceSessionRow('session-1'))
    await db.status_changes.put({
      id: 'change-1',
      server_seq: 5,
      changed_at: tune.updated_at,
      user_tune_id: 'ut-1',
      from_status: 'want_to_learn',
      to_status: 'learning',
    })
    await db.user_settings.put({
      id: 'settings-1',
      created_at: tune.created_at,
      updated_at: tune.updated_at,
      deleted_at: null,
      server_seq: 6,
      instruments: ['violin'],
      audio_quality: 'standard',
      play_first: 'recordings',
      new_tune_genre: null,
      new_tune_status: 'want_to_learn',
      tuner_a4_hz: 440,
      ai_photos_allowed: false,
      ai_text_allowed: false,
    })
    await db.recording_chunks.put({ recording_id: 'rec-1', idx: 0, blob: new Blob(['abc']) })
    await db.scan_files.put(scanFile('scan-1', new Blob(['jpg'], { type: 'image/jpeg' })))
    await enqueue(db, {
      table: 'tunes',
      row_id: tune.id,
      op: 'upsert',
      updated_at: tune.updated_at,
      data: toChangeData(tune, 'tunes'),
    })
    await setPullCursor(db, 42)
    await setMeta(db, META_SCAN_INVERT, true)
    const stored = async (opened: CrosstuneDb) =>
      Object.fromEntries(
        await Promise.all(opened.tables.map(async (t) => [t.name, await t.toArray()] as const)),
      )
    const before = await stored(db)
    const { name, verno } = db
    db.close()

    const reopened = new CrosstuneDb(name)
    try {
      await reopened.open()
      expect(reopened.verno).toBe(verno)
      expect(await stored(reopened)).toEqual(before)
      // Every store holds a row, so none can come back empty unnoticed.
      expect(Object.values(before).filter((rows) => rows.length > 0)).toHaveLength(18)
      // A Blob compares equal to any other, so the unuploaded audio is read back by its bytes.
      const chunk = await reopened.recording_chunks.get(['rec-1', 0])
      expect(await chunk!.blob.text()).toBe('abc')
    } finally {
      reopened.close()
    }
  })

  it('repull forgets only the pull cursor', async () => {
    await db.tunes.put(tune)
    await enqueue(db, {
      table: 'tunes',
      row_id: tune.id,
      op: 'upsert',
      updated_at: tune.updated_at,
      data: toChangeData(tune, 'tunes'),
    })
    await setPullCursor(db, 9)
    await setMeta(db, META_KEEP_OFFLINE, true)

    await db.transaction('rw', db.meta, (tx) => repull(tx))

    expect(await getPullCursor(db)).toBe(0)
    expect(await getKeepOffline(db)).toBe(true)
    expect(await db.tunes.count()).toBe(1)
    expect(await db.outbox.count()).toBe(1)
  })

  it('refuses to open a database a newer client wrote and leaves its rows', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const newer = new Dexie(name)
    newer.version(31).stores({ tunes: 'id, title', pieces: 'id', meta: 'key' })
    await newer.table('tunes').put({ id: tune.id, title: tune.title })
    await newer.table('meta').put({ key: META_PULL_CURSOR, value: 42 })
    newer.close()

    const older = new CrosstuneDb(name)
    try {
      await expect(older.open()).rejects.toThrow(NewerDatabaseError)
      // A query auto-opens, the path the app takes, and must not hang.
      await expect(older.tunes.count()).rejects.toThrow(Dexie.DatabaseClosedError)
    } finally {
      older.close()
    }
    const survivor = new Dexie(name)
    try {
      await survivor.open()
      expect(survivor.verno).toBe(31)
      expect(await survivor.table('tunes').count()).toBe(1)
      expect(await survivor.table('meta').get(META_PULL_CURSOR)).toEqual({
        key: META_PULL_CURSOR,
        value: 42,
      })
    } finally {
      await survivor.delete()
    }
  })

  it('does not recreate a database deleted while the newer check is pending', async () => {
    const name = `crosstune-test-${crypto.randomUUID()}`
    const pending = new CrosstuneDb(name)
    const opening = pending.open()
    await pending.delete()
    await expect(opening).rejects.toThrow(Dexie.DatabaseClosedError)
    const names = (await indexedDB.databases()).map((info) => info.name)
    expect(names).not.toContain(name)
  })

  it('opens again after a close that came during the newer check', async () => {
    const reopened = openTestDb()
    const first = reopened.open()
    reopened.close()
    await expect(first).rejects.toThrow(Dexie.DatabaseClosedError)
    await reopened.open()
    expect(reopened.isOpen()).toBe(true)
  })

  it('rejects queries that auto-opened during the newer check on close', async () => {
    const closing = openTestDb()
    let timer: ReturnType<typeof setTimeout> | undefined
    try {
      const opening = closing.open()
      const query = closing.tunes.count()
      const transaction = closing.transaction('r', closing.tunes, () => closing.tunes.count())
      closing.close()
      await expect(opening).rejects.toThrow(Dexie.DatabaseClosedError)
      const hung = new Promise((resolve) => {
        timer = setTimeout(() => resolve('hung'), 1000)
      })
      await expect(Promise.race([query, hung])).rejects.toThrow(Dexie.DatabaseClosedError)
      await expect(Promise.race([transaction, hung])).rejects.toThrow(Dexie.DatabaseClosedError)
    } finally {
      clearTimeout(timer)
    }
  })
})

describe('outbox', () => {
  it('keeps one entry per row, replacing data in place', async () => {
    await enqueue(db, {
      table: 'tunes',
      row_id: tune.id,
      op: 'upsert',
      updated_at: tune.updated_at,
      data: toChangeData(tune, 'tunes'),
    })
    await enqueue(db, {
      table: 'tunes',
      row_id: tune.id,
      op: 'upsert',
      updated_at: '2026-09-11T00:00:01.000Z',
      data: toChangeData({ ...tune, title: "Soldier's Joy (D)" }, 'tunes'),
    })
    const entries = await pendingBatch(db)
    expect(entries).toHaveLength(1)
    expect(entries[0]?.data?.title).toBe("Soldier's Joy (D)")
    expect(entries[0]?.updated_at).toBe('2026-09-11T00:00:01.000Z')
  })

  it('orders entries by first enqueue and honors the batch limit', async () => {
    for (let i = 0; i < 3; i++) {
      await enqueue(db, {
        table: 'lists',
        row_id: `list-${i}`,
        op: 'upsert',
        updated_at: tune.updated_at,
        data: { name: `L${i}`, position: i, created_at: tune.created_at },
      })
    }
    const two = await pendingBatch(db, 2)
    expect(two.map((e) => e.row_id)).toEqual(['list-0', 'list-1'])
    expect(await pendingFor(db, 'lists', 'list-2')).toBeDefined()
  })
})

describe('meta', () => {
  it('returns the fallback until a value is set', async () => {
    expect(await getMeta(db, 'x', 'fallback')).toBe('fallback')
    await setMeta(db, 'x', { a: 1 })
    expect(await getMeta(db, 'x', null)).toEqual({ a: 1 })
    expect(await getPullCursor(db)).toBe(0)
    await setPullCursor(db, 42)
    expect(await getPullCursor(db)).toBe(42)
  })
})

describe('transaction errors', () => {
  it('keep their Dexie type and carry the stack of the code that started the transaction', async () => {
    async function waitPastCommit() {
      await db.transaction('rw', db.meta, async (tx) => {
        // Waiting on anything but a database request lets the transaction commit first.
        await new Promise((resolve) => tx.idbtrans.addEventListener('complete', resolve))
      })
    }
    const error = await waitPastCommit().then(
      () => null,
      (rejection: unknown) => rejection,
    )
    expect(error).toBeInstanceOf(Dexie.PrematureCommitError)
    // The first frame, after the name and message, is the caller's.
    expect((error as Error).stack?.split('\n')[1]).toContain('waitPastCommit')
  })
})

describe('table helpers', () => {
  it('rowsTable resolves the right table for a name', async () => {
    const list: LocalList = {
      id: 'list-1',
      name: 'Session set',
      position: 0,
      created_at: tune.created_at,
      updated_at: tune.updated_at,
      deleted_at: null,
      server_seq: 0,
    }
    await rowsTable(db, 'lists').put(list)
    expect(await rowsTable(db, 'lists').get(list.id)).toEqual(list)
  })

  it('eventTables lists every event store', () => {
    expect(eventTables(db).map((t) => t.name)).toEqual([
      'play_events',
      'practice_sessions',
      'scan_views',
      'status_changes',
    ])
  })

  it('syncTables lists every synced table', () => {
    expect(syncTables(db).map((t) => t.name)).toEqual([
      'tunes',
      'user_tunes',
      'lists',
      'list_items',
      'recording_links',
      'places',
      'recordings',
      'scans',
      'recording_loops',
      'user_settings',
    ])
  })
})

describe('row shaping', () => {
  it('strips bookkeeping from change data and ownership from server rows', () => {
    const data = toChangeData(tune, 'tunes')
    expect(Object.keys(data).sort()).toEqual([
      'alternate_titles',
      'composer',
      'composer_names',
      'created_at',
      'genre',
      'is_crooked',
      'key',
      'lyrics',
      'modes',
      'part_structure',
      'time_signature',
      'title',
      'tune_type',
      'tunings',
    ])
    const local = stripOwnership({ ...tune, owner_user_id: 'u', server_seq: 9 })
    expect('owner_user_id' in local).toBe(false)
    expect(local.server_seq).toBe(9)
  })

  it('recording change data carries only fields RecordingData accepts', () => {
    const allowed = new Set(Object.keys(openapi.components.schemas.RecordingData.properties))
    const row = recordingRow('r1', {
      state: 'ready',
      duration_ms: 4000,
      playback_mime: 'audio/mp4',
      playback_bytes: 512,
      error: null,
      source_duration_ms: 4200,
      playback_start_ms: 0,
      playback_end_ms: 4000,
      playback_rev: 'abc12345',
      peaks_rev: 'def67890',
    })
    const data = toChangeData(row, 'recordings')
    for (const key of Object.keys(data)) expect(allowed).toContain(key)
  })

  it('scan view change data carries exactly the fields ScanViewData accepts', () => {
    const allowed = Object.keys(openapi.components.schemas.ScanViewData.properties).sort()
    const data = toChangeData(scanViewRow('view-1', { server_seq: 3 }), 'scan_views')
    expect(Object.keys(data).sort()).toEqual(allowed)
  })

  it('scan change data leaves out the server-owned file columns', () => {
    const data = toChangeData(
      scanRow('scan-1', 'tune-1', { state: 'pending_upload', file_bytes: null }),
      'scans',
    )
    expect(Object.keys(data).sort()).toEqual([
      'created_at',
      'height',
      'position',
      'tune_id',
      'width',
    ])
  })
})
