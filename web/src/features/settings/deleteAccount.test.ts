import { noopAnalytics } from '../../usage/client'
import Dexie from 'dexie'
import { afterEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import {
  accountDeletedHere,
  clearAccountDeletedHere,
  clearLocalSignOut,
  locallySignedOutUser,
  rememberedUser,
  rememberUser,
} from '../../auth/session'
import { ApiError, NetworkError, NoTokenError } from '../../api/client'
import { ACCOUNT_DELETED_PROBLEM } from '../../sync/errors'
import { addUploadedFile, deleteRecording } from '../../commands/recordings'
import { createList, deleteList } from '../../commands/lists'
import { createTune, deleteTune } from '../../commands/tunes'
import { markedForDeletion } from '../../db/deletion'
import { readAccountDeletedAt } from '../../db/meta'
import { databaseName, openDatabase } from '../../db/schema'
import { fakeEngine } from '../../test/providers'
import {
  confirmMatches,
  countAccountData,
  deleteAccountAndForget,
  deleteOutcomeUnknown,
  keepDeletedAccount,
} from './deleteAccount'
import { DELETE_CONFIRMATION_TEXT } from './deleteAccountCopy'

function freshUser() {
  const userId = `user_${crypto.randomUUID()}`
  rememberUser(userId)
  onTestFinished(() => Dexie.delete(databaseName(userId)))
  return { userId, db: openDatabase(userId) }
}

describe('deleteAccountAndForget', () => {
  afterEach(() => {
    clearAccountDeletedHere()
    clearLocalSignOut()
  })

  it('stops sync before the request and deletes the database after it', async () => {
    const { userId, db } = freshUser()
    await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    const stop = vi.fn()
    const deleteAccount = vi.fn(async () => {})
    let markedAtSignOut: string[] = []
    const signOut = vi.fn(async () => {
      markedAtSignOut = markedForDeletion()
    })
    await deleteAccountAndForget({
      db,
      userId,
      engine: fakeEngine({ stop, deleteAccount }),
      signOut,
      analytics: noopAnalytics,
    })
    expect(stop.mock.invocationCallOrder[0]).toBeLessThan(
      deleteAccount.mock.invocationCallOrder[0]!,
    )
    expect(deleteAccount.mock.invocationCallOrder[0]).toBeLessThan(
      signOut.mock.invocationCallOrder[0]!,
    )
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
    expect(markedAtSignOut).toEqual([userId])
    expect(markedForDeletion()).toEqual([])
    expect(deleteAccount).toHaveBeenCalledWith({})
  })

  it('passes an Apple code on to the request', async () => {
    const { userId, db } = freshUser()
    const deleteAccount = vi.fn(async () => {})
    await deleteAccountAndForget({
      db,
      userId,
      engine: fakeEngine({ deleteAccount }),
      signOut: async () => {},
      analytics: noopAnalytics,
      appleAuthorizationCode: 'c1',
    })
    expect(deleteAccount).toHaveBeenCalledWith({ appleAuthorizationCode: 'c1' })
  })

  it('skips the unsynced guard', async () => {
    const { userId, db } = freshUser()
    await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    expect(await db.outbox.count()).toBeGreaterThan(0)
    const signOut = vi.fn(async () => {})
    await expect(
      deleteAccountAndForget({
        db,
        userId,
        engine: fakeEngine(),
        signOut,
        analytics: noopAnalytics,
      }),
    ).resolves.toBeUndefined()
  })

  it('keeps the database and resumes sync when the request fails', async () => {
    const { userId, db } = freshUser()
    await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    const resume = vi.fn()
    const deleteAccount = vi.fn(async () => {
      throw new Error('server unreachable')
    })
    const signOut = vi.fn(async () => {})
    await expect(
      deleteAccountAndForget({
        db,
        userId,
        engine: fakeEngine({ resume, deleteAccount }),
        signOut,
        analytics: noopAnalytics,
      }),
    ).rejects.toThrow('server unreachable')
    expect(resume).toHaveBeenCalledOnce()
    expect(signOut).not.toHaveBeenCalled()
    expect(await Dexie.exists(databaseName(userId))).toBe(true)
    await db.delete()
  })

  it('forgets local data even when ending the session fails', async () => {
    const { userId, db } = freshUser()
    await createTune(
      db,
      { composer_names: [], title: 'X' },
      { learned_from_names: [], status: 'known' },
    )
    const signOut = vi.fn(async () => {
      throw new Error('Clerk unreachable')
    })
    await expect(
      deleteAccountAndForget({
        db,
        userId,
        engine: fakeEngine(),
        signOut,
        analytics: noopAnalytics,
      }),
    ).resolves.toBeUndefined()
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
    expect(locallySignedOutUser()).toBe(userId)
  })

  it('forgets local data when another device already deleted the account', async () => {
    const { userId, db } = freshUser()
    const deleteAccount = vi.fn(async () => {
      throw new ApiError(401, {
        type: ACCOUNT_DELETED_PROBLEM,
        title: 'Unauthorized',
        status: 401,
        detail: 'This account was deleted',
      })
    })
    await expect(
      deleteAccountAndForget({
        db,
        userId,
        engine: fakeEngine({ deleteAccount }),
        signOut: async () => {},
        analytics: noopAnalytics,
      }),
    ).resolves.toBeUndefined()
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
    expect(accountDeletedHere()).toBeNull()
  })

  it('still reports the account deleted when forgetting local data fails', async () => {
    const { userId, db } = freshUser()
    const close = db.close.bind(db)
    db.close = () => {
      throw new Error('database busy')
    }
    await expect(
      deleteAccountAndForget({
        db,
        userId,
        engine: fakeEngine(),
        signOut: async () => {},
        analytics: noopAnalytics,
      }),
    ).resolves.toBeUndefined()
    expect(locallySignedOutUser()).toBe(userId)
    close()
    await Dexie.delete(databaseName(userId))
  })
})

describe('keepDeletedAccount', () => {
  afterEach(() => {
    clearAccountDeletedHere()
    clearLocalSignOut()
  })

  it('stops sync, signs out, and keeps the database marked for the account-deleted screen', async () => {
    const { userId, db } = freshUser()
    await db.open()
    const stop = vi.fn()
    const deleteAccount = vi.fn(async () => {})
    let deletedHereAtSignOut: string | null = null
    const signOut = vi.fn(async () => {
      deletedHereAtSignOut = accountDeletedHere()
      throw new Error('Clerk unreachable')
    })
    await keepDeletedAccount({
      db,
      userId,
      engine: fakeEngine({ stop, deleteAccount }),
      signOut,
      analytics: noopAnalytics,
    })
    expect(stop).toHaveBeenCalled()
    expect(deleteAccount).not.toHaveBeenCalled()
    // Set before the sign-out, so the gate shows the screen rather than the sign-in form.
    expect(deletedHereAtSignOut).toBe(userId)
    expect(locallySignedOutUser()).toBe(userId)
    expect(rememberedUser()).toBeNull()
    expect(db.isOpen()).toBe(false)
    expect(await Dexie.exists(databaseName(userId))).toBe(true)
    const reopened = openDatabase(userId)
    expect(await readAccountDeletedAt(reopened)).not.toBeNull()
    reopened.close()
  })

  it('saves the account-deleted mark on a second try when the first write fails', async () => {
    const { userId, db } = freshUser()
    await db.open()
    vi.spyOn(db.meta, 'put').mockRejectedValueOnce(new Error('database busy'))
    await keepDeletedAccount({
      db,
      userId,
      engine: fakeEngine(),
      signOut: async () => {},
      analytics: noopAnalytics,
    })
    const reopened = openDatabase(userId)
    expect(await readAccountDeletedAt(reopened)).not.toBeNull()
    reopened.close()
  })
})

describe('confirmMatches', () => {
  const lower = DELETE_CONFIRMATION_TEXT.toLowerCase()
  const titleCase = lower[0]!.toUpperCase() + lower.slice(1)

  it.each([DELETE_CONFIRMATION_TEXT, ` ${lower} `, titleCase])('accepts %j', (text) => {
    expect(confirmMatches(text)).toBe(true)
  })

  it.each([DELETE_CONFIRMATION_TEXT.slice(0, -1), `${DELETE_CONFIRMATION_TEXT} IT`, ''])(
    'refuses %j',
    (text) => {
      expect(confirmMatches(text)).toBe(false)
    },
  )
})

describe('countAccountData', () => {
  it('ignores soft-deleted rows', async () => {
    const { db } = freshUser()
    await createTune(
      db,
      { composer_names: [], title: 'Keep' },
      { learned_from_names: [], status: 'known' },
    )
    const { tuneId: goneTune } = await createTune(
      db,
      { composer_names: [], title: 'Gone' },
      { learned_from_names: [], status: 'known' },
    )
    await deleteTune(db, goneTune, { deleteRecordings: false })

    await createList(db, 'Keep')
    const goneList = await createList(db, 'Gone')
    await deleteList(db, goneList)

    await addUploadedFile(db, new File(['a'], 'a.m4a', { type: 'audio/mp4' }), {
      tuneId: null,
      label: null,
      durationMs: null,
    })
    const goneRecording = await addUploadedFile(
      db,
      new File(['b'], 'b.m4a', { type: 'audio/mp4' }),
      { tuneId: null, label: null, durationMs: null },
    )
    await deleteRecording(db, goneRecording)

    expect(await countAccountData(db)).toEqual({ tunes: 1, lists: 1, recordings: 1 })
    await db.delete()
  })
})

describe('deleteOutcomeUnknown', () => {
  const problem = (status: number) => ({ type: 'about:blank', title: 'Error', status, detail: '' })

  it('knows nothing changed when the API itself refused the delete', () => {
    expect(deleteOutcomeUnknown(new ApiError(401, problem(401)))).toBe(false)
    expect(deleteOutcomeUnknown(new ApiError(422, null))).toBe(false)
    expect(deleteOutcomeUnknown(new ApiError(502, problem(502)))).toBe(false)
    expect(deleteOutcomeUnknown(new ApiError(503, problem(503)))).toBe(false)
  })

  it('cannot tell when no answer from the API came back', () => {
    expect(deleteOutcomeUnknown(new NetworkError(new TypeError()))).toBe(true)
    expect(deleteOutcomeUnknown(new NoTokenError())).toBe(true)
    expect(deleteOutcomeUnknown(new ApiError(502, null))).toBe(true)
    expect(deleteOutcomeUnknown(new ApiError(504, null))).toBe(true)
  })

  it('cannot tell after a server error that may follow the Clerk delete', () => {
    expect(deleteOutcomeUnknown(new ApiError(500, problem(500)))).toBe(true)
  })
})
