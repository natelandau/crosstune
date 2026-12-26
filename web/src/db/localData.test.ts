import * as Sentry from '@sentry/react'
import { act, renderHook } from '@testing-library/react'
import Dexie from 'dexie'
import { describe, expect, it, onTestFinished, vi } from 'vitest'
import { rememberedUser, rememberUser } from '../auth/session'
import { heldMapRegion, holdMapRegion } from '../ui/mapRegionSession'
import { setOpenPlace, useOpenPlace } from '../ui/openPlaceSession'
import { readSearchQuery, writeSearchQuery } from '../ui/searchSession'
import { addScans } from '../commands/scans'
import { addUploadedFile, setFileState } from '../commands/recordings'
import { createTune } from '../commands/tunes'
import { noopAnalytics } from '../usage/client'
import { markedForDeletion, markForDeletion, unmarkForDeletion } from './deletion'
import { keepFilesUntilDeleteConfirmed } from './fileDeletes'
import { saveAccountDeletedAt } from './meta'
import { clearAccountData, keptAccountIds } from './localData'
import { CrosstuneDb, databaseName, openDatabase } from './schema'
import { createNewerDatabase } from '../test/db'

vi.mock('@sentry/react', { spy: true })

function freshUser() {
  const userId = `user_${crypto.randomUUID()}`
  onTestFinished(() => Dexie.delete(databaseName(userId)))
  return { userId, db: openDatabase(userId) }
}

const audio = () => new File(['abc'], 'jam.m4a', { type: 'audio/mp4' })
const NO_TUNE = { tuneId: null, label: null, durationMs: null }

async function addUnuploadedRecording(db: CrosstuneDb) {
  const id = await addUploadedFile(db, audio(), NO_TUNE)
  await setFileState(db, id, 'blocked_quota')
  await db.outbox.clear()
}

const UNSENT_WORK: [string, (db: CrosstuneDb) => Promise<void>][] = [
  ['an unuploaded recording', addUnuploadedRecording],
  [
    'a pending scan',
    async (db) => {
      const { tuneId } = await createTune(
        db,
        { composer_names: [], title: 'X' },
        { learned_from_names: [], status: 'known' },
      )
      await addScans(db, tuneId, [{ blob: new Blob(['jpeg']), width: 10, height: 20 }])
      await db.outbox.clear()
    },
  ],
]

/** Every kind of work that keeps a database, including the kinds no review lists. */
const KEPT_WORK: [string, (db: CrosstuneDb) => Promise<void>][] = [
  ...UNSENT_WORK,
  [
    'an unsent tune edit',
    async (db) => {
      await createTune(
        db,
        { composer_names: [], title: 'X' },
        { learned_from_names: [], status: 'known' },
      )
    },
  ],
  [
    'a scan delete the server has not confirmed',
    async (db) => {
      const { tuneId } = await createTune(
        db,
        { composer_names: [], title: 'X' },
        { learned_from_names: [], status: 'known' },
      )
      const [scanId] = await addScans(db, tuneId, [
        { blob: new Blob(['jpeg']), width: 10, height: 20 },
      ])
      await db.scans.update(scanId!, { server_seq: 5, deleted_at: '2026-12-01T00:00:00.000Z' })
      await db.outbox.clear()
      await keepFilesUntilDeleteConfirmed(db, 'scans', [scanId!])
    },
  ],
]

describe('clearAccountData', () => {
  it.each(KEPT_WORK)(
    'keeps the database when %s waits, under keepWorkServerLacks',
    async (_case, queue) => {
      const { userId, db } = freshUser()
      await queue(db)
      markForDeletion(userId)
      const result = await clearAccountData({
        db,
        userId,
        analytics: noopAnalytics,
        clearStaging: async () => {},
        consent: 'keepWorkServerLacks',
      })
      expect(result).toBe('kept')
      expect(await Dexie.exists(databaseName(userId))).toBe(true)
      expect(db.isOpen()).toBe(false)
      expect(markedForDeletion()).not.toContain(userId)
    },
  )

  it('still forgets the person and resets analytics when it keeps the database', async () => {
    const { userId, db } = freshUser()
    await addUnuploadedRecording(db)
    rememberUser(userId)
    writeSearchQuery('catalog', 'X')
    const openPlace = renderHook(() => useOpenPlace())
    act(() => setOpenPlace({ key: 'name:the barn', recordingIds: ['r1'] }))
    holdMapRegion({
      area: { latitude: 38, longitude: -81, latitudeDelta: 1, longitudeDelta: 1 },
      narrowing: '[]',
      openKey: null,
      followsOpenPin: false,
    })
    const reset = vi.fn()
    const clearStaging = vi.fn(async () => {})
    await clearAccountData({
      db,
      userId,
      analytics: { ...noopAnalytics, reset },
      consent: 'keepWorkServerLacks',
      clearStaging,
    })
    expect(reset).toHaveBeenCalled()
    expect(clearStaging).toHaveBeenCalled()
    expect(rememberedUser()).toBeNull()
    expect(readSearchQuery('catalog')).toBe('')
    expect(openPlace.result.current).toBeNull()
    expect(heldMapRegion()).toBeNull()
  })

  it('clears when the server holds everything', async () => {
    const { userId, db } = freshUser()
    await db.open()
    markForDeletion(userId)
    const result = await clearAccountData({
      db,
      userId,
      analytics: noopAnalytics,
      clearStaging: async () => {},
      consent: 'keepWorkServerLacks',
    })
    expect(result).toBe('cleared')
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
  })

  it('clears unsent work once the person confirmed', async () => {
    const { userId, db } = freshUser()
    await addUnuploadedRecording(db)
    await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    markForDeletion(userId)
    const result = await clearAccountData({
      db,
      userId,
      analytics: noopAnalytics,
      clearStaging: async () => {},
      consent: 'personConfirmed',
    })
    expect(result).toBe('cleared')
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
  })
})

describe('a database waiting on the account-deleted screen', () => {
  it('is kept by a clear and listed as kept, though nothing in it is unsent', async () => {
    const { userId, db } = freshUser()
    await saveAccountDeletedAt(db, new Date('2026-12-01T00:00:00Z'))
    const result = await clearAccountData({
      db,
      userId,
      analytics: noopAnalytics,
      clearStaging: async () => {},
      consent: 'keepWorkServerLacks',
    })
    expect(result).toBe('kept')
    expect(await Dexie.exists(databaseName(userId))).toBe(true)
    expect(await keptAccountIds(null)).toContain(userId)
  })
})

describe('keptAccountIds', () => {
  it.each(KEPT_WORK)('lists a database kept for %s', async (_case, queue) => {
    const { userId, db } = freshUser()
    await queue(db)
    db.close()
    expect(await keptAccountIds(null)).toContain(userId)
  })

  it('lists the databases holding unsent work, but not the signed-in or marked one', async () => {
    const users = [freshUser(), freshUser(), freshUser(), freshUser()]
    const [signedIn, kept, marked, empty] = users
    for (const { db } of [signedIn!, kept!, marked!]) await addUnuploadedRecording(db)
    await empty!.db.open()
    for (const { db } of users) db.close()
    markForDeletion(marked!.userId)
    onTestFinished(() => unmarkForDeletion(marked!.userId))
    const ids = await keptAccountIds(signedIn!.userId)
    expect(ids).toContain(kept!.userId)
    expect(ids).not.toContain(signedIn!.userId)
    expect(ids).not.toContain(marked!.userId)
    expect(ids).not.toContain(empty!.userId)
  })

  it('lists a database a newer build wrote as kept, without failing the others', async () => {
    const { userId: newerUser } = freshUser()
    onTestFinished(() => Dexie.delete(databaseName(newerUser)))
    await createNewerDatabase(newerUser)
    const other = freshUser()
    await addUnuploadedRecording(other.db)
    other.db.close()
    const ids = await keptAccountIds(null)
    expect(ids).toContain(newerUser)
    expect(ids).toContain(other.userId)
  })

  it('reports a database that fails to open, lists it as kept, and still lists the others', async () => {
    const broken = freshUser()
    await addUnuploadedRecording(broken.db)
    broken.db.close()
    const healthy = freshUser()
    await addUnuploadedRecording(healthy.db)
    healthy.db.close()
    const failure = new Error('open failed')
    const realOpen = CrosstuneDb.prototype.open
    const openSpy = vi.spyOn(CrosstuneDb.prototype, 'open').mockImplementation(function (
      this: CrosstuneDb,
    ) {
      return this.name === databaseName(broken.userId)
        ? Dexie.Promise.reject(failure)
        : realOpen.call(this)
    })
    onTestFinished(() => openSpy.mockRestore())
    vi.mocked(Sentry.captureException).mockClear()

    const ids = await keptAccountIds(null)

    expect(ids).toEqual(expect.arrayContaining([broken.userId, healthy.userId]))
    expect(Sentry.captureException).toHaveBeenCalledWith(failure)
  })
})
