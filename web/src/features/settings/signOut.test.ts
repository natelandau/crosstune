import { noopAnalytics } from '../../usage/client'
import Dexie from 'dexie'
import { describe, expect, it, onTestFinished, vi } from 'vitest'
import { rememberedUser, rememberUser } from '../../auth/session'
import { recordEvent } from '../../commands/events'
import { addScans, deleteScan } from '../../commands/scans'
import { addUploadedFile, deleteRecording, setFileState } from '../../commands/recordings'
import { createTune, deleteTune } from '../../commands/tunes'
import { deleteMarkedDatabase, markedForDeletion } from '../../db/deletion'
import { addLocalOnlyRows } from '../../db/meta'
import { enqueue } from '../../db/outbox'
import { databaseName, openDatabase, type CrosstuneDb } from '../../db/schema'
import { readSearchQuery, writeSearchQuery } from '../../ui/searchSession'
import { serverRecording, serverTune } from '../../test/fakeApi'
import { fakeEngine } from '../../test/providers'
import { applyPullPage, applyPushResults } from '../../sync/apply'
import { playEventRow, recordingRow, scanViewRow } from '../../test/rows'
import {
  forgetLocalData,
  signOutAndForget,
  UNSYNCED_CHANGES_ERROR,
  UNSYNCED_SCANS_ERROR,
  UNSYNCED_RECORDINGS_ERROR,
} from './signOut'

vi.mock('../../db/deletion', { spy: true })

function freshUser() {
  const userId = `user_${crypto.randomUUID()}`
  rememberUser(userId)
  onTestFinished(() => Dexie.delete(databaseName(userId)))
  return { userId, db: openDatabase(userId) }
}

describe('signOutAndForget', () => {
  it('flushes the outbox, stops sync, signs out of Clerk, then deletes the local database', async () => {
    const { userId, db } = freshUser()
    await createTune(db, { title: 'X' }, { status: 'known' })
    writeSearchQuery('catalog', 'X')
    writeSearchQuery('recordings', 'jig')
    const sync = vi.fn(async () => {
      await db.outbox.clear()
    })
    const stop = vi.fn()
    let markedAtSignOut: string[] = []
    const signOut = vi.fn(async () => {
      expect(await Dexie.exists(databaseName(userId))).toBe(true)
      markedAtSignOut = markedForDeletion()
    })
    const otherTab = openDatabase(userId)
    await otherTab.open()
    let rememberedAtDelete: string | null | undefined
    otherTab.on('versionchange', () => {
      rememberedAtDelete = rememberedUser()
    })
    onTestFinished(() => otherTab.close())
    await signOutAndForget({
      db,
      userId,
      engine: fakeEngine({ sync, stop }),
      signOut,
      analytics: noopAnalytics,
    })
    expect(sync.mock.invocationCallOrder[0]).toBeLessThan(stop.mock.invocationCallOrder[0]!)
    expect(stop.mock.invocationCallOrder[0]).toBeLessThan(signOut.mock.invocationCallOrder[0]!)
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
    expect(rememberedUser()).toBeNull()
    expect(rememberedAtDelete).toBeNull()
    expect(markedAtSignOut).toEqual([userId])
    expect(markedForDeletion()).toEqual([])
    expect(readSearchQuery('catalog')).toBe('')
    expect(readSearchQuery('recordings')).toBe('')
  })

  it('refuses while edits are still queued so the deletion cannot take them', async () => {
    const { userId, db } = freshUser()
    await createTune(db, { title: 'X' }, { status: 'known' })
    const stop = vi.fn()
    const signOut = vi.fn(async () => {})
    await expect(
      signOutAndForget({
        db,
        userId,
        engine: fakeEngine({ stop }),
        signOut,
        analytics: noopAnalytics,
      }),
    ).rejects.toThrow(UNSYNCED_CHANGES_ERROR)
    expect(stop).not.toHaveBeenCalled()
    expect(signOut).not.toHaveBeenCalled()
    expect(await db.tunes.count()).toBe(1)
    expect(rememberedUser()).toBe(userId)
    await db.delete()
  })

  it('sign-out ignores event rows when counting unsent changes', async () => {
    const { userId, db } = freshUser()
    await recordEvent(db, 'play_events', playEventRow('play-1'))
    await recordEvent(db, 'scan_views', scanViewRow('view-1'))
    const signOut = vi.fn(async () => {})
    await signOutAndForget({ db, userId, engine: fakeEngine(), signOut, analytics: noopAnalytics })
    expect(signOut).toHaveBeenCalled()
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
  })

  it('still refuses a real edit queued beside an event', async () => {
    const { userId, db } = freshUser()
    await recordEvent(db, 'play_events', playEventRow('play-1'))
    await createTune(db, { title: 'X' }, { status: 'known' })
    const signOut = vi.fn(async () => {})
    await expect(
      signOutAndForget({ db, userId, engine: fakeEngine(), signOut, analytics: noopAnalytics }),
    ).rejects.toThrow(UNSYNCED_CHANGES_ERROR)
    expect(signOut).not.toHaveBeenCalled()
    await db.delete()
  })

  it('refuses while a recording has not uploaded so the deletion cannot take it', async () => {
    const { userId, db } = freshUser()
    const id = await addUploadedFile(db, new File(['abc'], 'jam.m4a', { type: 'audio/mp4' }), {
      tuneId: null,
      label: null,
      durationMs: null,
    })
    await setFileState(db, id, 'blocked_quota')
    await db.outbox.clear()
    const stop = vi.fn()
    const signOut = vi.fn(async () => {})
    await expect(
      signOutAndForget({
        db,
        userId,
        engine: fakeEngine({ stop }),
        signOut,
        analytics: noopAnalytics,
      }),
    ).rejects.toThrow(UNSYNCED_RECORDINGS_ERROR)
    expect(stop).not.toHaveBeenCalled()
    expect(signOut).not.toHaveBeenCalled()
    expect(await Dexie.exists(databaseName(userId))).toBe(true)
    expect(await db.recording_files.count()).toBe(1)
    await db.delete()
  })

  /** A recording refused for the free limit, with no file here, such as one added from a link. */
  const holdRecording = async (db: CrosstuneDb) => {
    const row = recordingRow('rec-1', { server_seq: 0 })
    const updated_at = row.updated_at
    await db.recordings.put(row)
    await enqueue(db, { table: 'recordings', row_id: 'rec-1', op: 'upsert', updated_at, data: {} })
    await enqueue(db, {
      table: 'recording_loops',
      row_id: 'loop-1',
      op: 'upsert',
      updated_at,
      data: { recording_id: 'rec-1' },
    })
    await addLocalOnlyRows(db, ['rec-1'])
  }
  const addTune = async (db: CrosstuneDb) =>
    (await createTune(db, { title: 'X' }, { status: 'known' })).tuneId

  it.each([
    ['recordings, when every edit waits for a held one', UNSYNCED_RECORDINGS_ERROR, holdRecording],
    [
      'edits, when one does not wait for a held recording',
      UNSYNCED_CHANGES_ERROR,
      async (db: CrosstuneDb) => {
        await holdRecording(db)
        await addTune(db)
      },
    ],
    [
      'recordings before edits',
      UNSYNCED_RECORDINGS_ERROR,
      async (db: CrosstuneDb) => {
        await addTune(db)
        await addUploadedFile(db, new File(['abc'], 'jam.m4a', { type: 'audio/mp4' }), {
          tuneId: null,
          label: null,
          durationMs: null,
        })
      },
    ],
    [
      'scans before edits',
      UNSYNCED_SCANS_ERROR,
      async (db: CrosstuneDb) => {
        await addScans(db, await addTune(db), [{ blob: new Blob(['jpeg']), width: 10, height: 20 }])
      },
    ],
  ])('a refused sign-out names %s', async (_case, error, queue) => {
    const { userId, db } = freshUser()
    await queue(db)
    const signOut = vi.fn(async () => {})
    await expect(
      signOutAndForget({ db, userId, engine: fakeEngine(), signOut, analytics: noopAnalytics }),
    ).rejects.toThrow(error)
    expect(signOut).not.toHaveBeenCalled()
    await db.delete()
  })

  it('refuses sign-out while a captured scan is not uploaded', async () => {
    const { userId, db } = freshUser()
    const { tuneId } = await createTune(db, { title: 'X' }, { status: 'known' })
    const [scanId] = await addScans(db, tuneId, [
      { blob: new Blob(['jpeg']), width: 10, height: 20 },
    ])
    await db.outbox.clear()
    const stop = vi.fn()
    const signOut = vi.fn(async () => {})
    await expect(
      signOutAndForget({
        db,
        userId,
        engine: fakeEngine({ stop }),
        signOut,
        analytics: noopAnalytics,
      }),
    ).rejects.toThrow(UNSYNCED_SCANS_ERROR)
    expect(stop).not.toHaveBeenCalled()
    expect(signOut).not.toHaveBeenCalled()
    expect(await db.scan_files.count()).toBe(1)

    // Once uploaded, the file is only a cache of what the server holds.
    await db.scan_files.update(scanId!, { origin: 'downloaded' })
    await signOutAndForget({
      db,
      userId,
      engine: fakeEngine({ stop }),
      signOut,
      analytics: noopAnalytics,
    })
    expect(signOut).toHaveBeenCalledOnce()
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
  })

  it('signs out past a captured scan whose tune was deleted on another device', async () => {
    const { userId, db } = freshUser()
    const { tuneId } = await createTune(db, { title: 'X' }, { status: 'known' })
    await addScans(db, tuneId, [{ blob: new Blob(['jpeg']), width: 10, height: 20 }])
    await db.outbox.clear()
    const deletedAt = '2026-10-03T21:00:00.000Z'
    await applyPullPage(
      db,
      [
        {
          table: 'tunes',
          row: serverTune({ id: tuneId, deleted_at: deletedAt, updated_at: deletedAt }),
        },
      ],
      10,
    )
    const signOut = vi.fn(async () => {})
    await signOutAndForget({
      db,
      userId,
      engine: fakeEngine({}),
      signOut,
      analytics: noopAnalytics,
    })
    expect(signOut).toHaveBeenCalledOnce()
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
  })

  it('signs out past an unsent recording whose delete the server applied', async () => {
    const { userId, db } = freshUser()
    const id = await addUploadedFile(db, new File(['abc'], 'jam.m4a', { type: 'audio/mp4' }), {
      tuneId: null,
      label: null,
      durationMs: null,
    })
    await deleteRecording(db, id)
    await applyPushResults(db, await db.outbox.toArray(), [
      { table: 'recordings', id, status: 'applied' },
    ])
    const signOut = vi.fn(async () => {})
    await signOutAndForget({
      db,
      userId,
      engine: fakeEngine({}),
      signOut,
      analytics: noopAnalytics,
    })
    expect(signOut).toHaveBeenCalledOnce()
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
  })

  /** A server row newer than any delete made now. */
  const newerThanNow = () => new Date(Date.now() + 60_000).toISOString()

  it.each([
    {
      kept: 'a scan image whose tune delete the server refused',
      error: UNSYNCED_SCANS_ERROR,
      refuseDelete: async (db: CrosstuneDb) => {
        const { tuneId } = await createTune(db, { title: 'X' }, { status: 'known' })
        await addScans(db, tuneId, [{ blob: new Blob(['jpeg']), width: 10, height: 20 }])
        await db.outbox.clear()
        await db.scans.toCollection().modify({ server_seq: 1 })
        await deleteTune(db, tuneId, { deleteRecordings: false })
        // The scan comes back only with the next pull.
        await applyPushResults(db, await db.outbox.toArray(), [
          {
            table: 'tunes',
            id: tuneId,
            status: 'stale',
            row: serverTune({ id: tuneId, updated_at: newerThanNow(), server_seq: 8 }),
          },
        ])
      },
    },
    {
      kept: 'recording audio whose delete the server refused',
      error: UNSYNCED_RECORDINGS_ERROR,
      refuseDelete: async (db: CrosstuneDb) => {
        const file = new File(['abc'], 'jam.m4a', { type: 'audio/mp4' })
        const id = await addUploadedFile(db, file, { tuneId: null, label: null, durationMs: null })
        await db.outbox.clear()
        await db.recordings.update(id, { server_seq: 1 })
        await deleteRecording(db, id)
        await applyPushResults(db, await db.outbox.toArray(), [
          {
            table: 'recordings',
            id,
            status: 'stale',
            row: serverRecording({ id, updated_at: newerThanNow(), server_seq: 8 }),
          },
        ])
      },
    },
  ])('refuses sign-out while it keeps $kept', async ({ error, refuseDelete }) => {
    const { userId, db } = freshUser()
    await refuseDelete(db)
    const signOut = vi.fn(async () => {})
    await expect(
      signOutAndForget({
        db,
        userId,
        engine: fakeEngine({}),
        signOut,
        analytics: noopAnalytics,
      }),
    ).rejects.toThrow(error)
    expect(signOut).not.toHaveBeenCalled()
    expect(await Dexie.exists(databaseName(userId))).toBe(true)
    await db.delete()
  })

  it('signs out past the unsent image of a scan deleted elsewhere and again here', async () => {
    const { userId, db } = freshUser()
    const { tuneId } = await createTune(db, { title: 'X' }, { status: 'known' })
    const [scanId] = await addScans(db, tuneId, [
      { blob: new Blob(['jpeg']), width: 10, height: 20 },
    ])
    await db.outbox.clear()
    const deletedAt = newerThanNow()
    await applyPullPage(
      db,
      [
        {
          table: 'scans',
          row: {
            id: scanId!,
            tune_id: tuneId,
            created_at: deletedAt,
            updated_at: deletedAt,
            deleted_at: deletedAt,
            server_seq: 9,
            user_id: 'server-user',
            position: 0,
            width: 10,
            height: 20,
            state: 'pending_upload',
            file_bytes: 4,
          },
        },
      ],
      9,
    )
    await deleteScan(db, scanId!)
    const signOut = vi.fn(async () => {})
    await signOutAndForget({
      db,
      userId,
      engine: fakeEngine({}),
      signOut,
      analytics: noopAnalytics,
    })
    expect(signOut).toHaveBeenCalledOnce()
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
  })

  it('keeps the catalog and resumes sync when Clerk sign-out fails', async () => {
    const { userId, db } = freshUser()
    await createTune(db, { title: 'X' }, { status: 'known' })
    await db.outbox.clear()
    const resume = vi.fn()
    const signOut = vi.fn(async () => {
      throw new Error('Clerk unreachable')
    })
    await expect(
      signOutAndForget({
        db,
        userId,
        engine: fakeEngine({ resume }),
        signOut,
        analytics: noopAnalytics,
      }),
    ).rejects.toThrow('Clerk unreachable')
    expect(resume).toHaveBeenCalledOnce()
    expect(await db.tunes.count()).toBe(1)
    expect(rememberedUser()).toBe(userId)
    expect(markedForDeletion()).toEqual([])
    await db.delete()
  })
})

describe('forgetLocalData', () => {
  it('deletes the staged export files with the database', async () => {
    const { userId, db } = freshUser()
    const clearStaging = vi.fn(async () => {})
    await forgetLocalData({ db, userId, analytics: noopAnalytics, clearStaging })
    expect(clearStaging).toHaveBeenCalledOnce()
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
  })

  it('deletes the staged export files even when the database delete fails', async () => {
    const { userId, db } = freshUser()
    vi.mocked(deleteMarkedDatabase).mockRejectedValueOnce(new Error('blocked'))
    const clearStaging = vi.fn(async () => {})
    await expect(
      forgetLocalData({ db, userId, analytics: noopAnalytics, clearStaging }),
    ).rejects.toThrow('blocked')
    expect(clearStaging).toHaveBeenCalledOnce()
  })

  it('still forgets the user when the staged files cannot be deleted', async () => {
    const { userId, db } = freshUser()
    const clearStaging = vi.fn(async () => {
      throw new DOMException('busy', 'NoModificationAllowedError')
    })
    await expect(
      forgetLocalData({ db, userId, analytics: noopAnalytics, clearStaging }),
    ).resolves.toBeUndefined()
    expect(rememberedUser()).toBeNull()
  })
})
