import * as Sentry from '@sentry/react'
import Dexie from 'dexie'
import { beforeEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import { ApiError, NetworkError } from '../../api/client'
import type { AccountStatus } from '../../api/types'
import { addUploadedFile, setFileState } from '../../commands/recordings'
import { createTune } from '../../commands/tunes'
import { readAccountDeletedAt, saveAccountDeletedAt, saveSessionToken } from '../../db/meta'
import { CrosstuneDb, databaseName, openDatabase } from '../../db/schema'
import { listAudioOnDevice } from '../../db/unsentWork'
import { recoverInterruptedCaptures } from '../../sync/transfers'
import { interruptedCapture } from '../../test/interruptedCapture'
import { sessionToken } from '../../test/sessionToken'
import { forgetUser, rememberUser } from '../../auth/session'
import {
  checkKeptAccounts,
  checkKeptAccountsAtLaunch,
  listKeptAccounts,
  openAccountForReview,
  type AccountStatusApiFor,
} from './keptAccounts'

vi.mock('@sentry/react', { spy: true })
vi.mock('../../sync/transfers', { spy: true })

beforeEach(() => {
  vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(true)
  vi.mocked(Sentry.captureException).mockClear()
})

/** A signed-out account's database, closed, kept for a recording that never uploaded. */
async function keptAccount({ withToken = true }: { withToken?: boolean } = {}) {
  const userId = `user_${crypto.randomUUID()}`
  onTestFinished(() => Dexie.delete(databaseName(userId)))
  const db = openDatabase(userId)
  const id = await addUploadedFile(db, new File(['abc'], 'a.m4a', { type: 'audio/mp4' }), {
    tuneId: null,
    label: null,
    durationMs: null,
  })
  await setFileState(db, id, 'blocked_quota')
  if (withToken) await saveSessionToken(db, sessionToken(userId))
  db.close()
  return userId
}

/** An API whose every answer comes from `answer`, recording which accounts asked. */
function statusApi(answer: () => Promise<AccountStatus>) {
  const asked: string[] = []
  const apiFor: AccountStatusApiFor = (userId) => ({
    accountStatus: () => {
      asked.push(userId)
      return answer()
    },
  })
  return { apiFor, asked }
}

async function deletedAt(userId: string): Promise<string | null> {
  const db = openDatabase(userId)
  try {
    return await readAccountDeletedAt(db)
  } finally {
    db.close()
  }
}

describe('checkKeptAccounts', () => {
  it('marks a kept account the server deleted', async () => {
    const userId = await keptAccount()
    const { apiFor } = statusApi(async () => ({ deleted: true }))
    await checkKeptAccounts({ apiFor })
    expect(await deletedAt(userId)).not.toBeNull()
    expect(await listKeptAccounts()).toContainEqual({ userId, deleted: true })
  })

  it.each([
    ['the server cannot verify the token', () => Promise.reject(new ApiError(401, null))],
    ['the server limits the request', () => Promise.reject(new ApiError(429, null))],
    ['the request never reaches the server', () => Promise.reject(new NetworkError(null))],
    ['the server says it was not deleted', () => Promise.resolve({ deleted: false })],
  ])('leaves the account kept and unmarked when %s', async (_, answer) => {
    const userId = await keptAccount()
    await expect(checkKeptAccounts({ apiFor: statusApi(answer).apiFor })).resolves.toBe(false)
    expect(await listKeptAccounts()).toContainEqual({ userId, deleted: false })
    expect(Sentry.captureException).not.toHaveBeenCalled()
  })

  it('reports an unexpected failure and leaves the account unmarked', async () => {
    const userId = await keptAccount()
    const failure = new ApiError(500, null)
    await checkKeptAccounts({ apiFor: statusApi(() => Promise.reject(failure)).apiFor })
    expect(await deletedAt(userId)).toBeNull()
    expect(Sentry.captureException).toHaveBeenCalledWith(failure)
  })

  it.each([
    ['offline', async () => keptAccount(), false],
    ['the account has no saved token', async () => keptAccount({ withToken: false }), true],
  ])('asks nothing when %s', async (_, setUp, online) => {
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(online)
    const userId = await setUp()
    const { apiFor, asked } = statusApi(async () => ({ deleted: true }))
    await checkKeptAccounts({ apiFor })
    expect(asked).not.toContain(userId)
    expect(await deletedAt(userId)).toBeNull()
  })

  it.each([
    ['answered', () => Promise.resolve({ deleted: false }), 1],
    ['refused as unverifiable', () => Promise.reject(new ApiError(401, null)), 1],
    ['limited', () => Promise.reject(new ApiError(429, null)), 1],
    ['unreachable', () => Promise.reject(new NetworkError(null)), 2],
  ])('asks again on the same page only when the request was not %s', async (_, answer, asks) => {
    const userId = await keptAccount()
    const { apiFor, asked } = statusApi(answer)
    await checkKeptAccounts({ apiFor })
    await checkKeptAccounts({ apiFor })
    expect(asked.filter((id) => id === userId)).toHaveLength(asks)
  })

  it('at launch, marks a deleted kept account and never asks about the signed-in one', async () => {
    const signedIn = await keptAccount()
    const other = await keptAccount()
    rememberUser(signedIn)
    onTestFinished(forgetUser)
    const { apiFor, asked } = statusApi(async () => ({ deleted: true }))
    await checkKeptAccountsAtLaunch(apiFor)
    expect(asked).not.toContain(signedIn)
    expect(await deletedAt(other)).not.toBeNull()
    expect(await deletedAt(signedIn)).toBeNull()
  })

  it('never recreates a database deleted while it asked', async () => {
    const userId = await keptAccount()
    const { apiFor } = statusApi(async () => {
      await Dexie.delete(databaseName(userId))
      return { deleted: true }
    })
    await checkKeptAccounts({ apiFor })
    expect(await Dexie.exists(databaseName(userId))).toBe(false)
  })
  it('makes one request for two checks at once, and the second resolves after the mark', async () => {
    const userId = await keptAccount()
    let answer: (status: AccountStatus) => void = () => {}
    const { apiFor, asked } = statusApi(
      () => new Promise<AccountStatus>((resolve) => (answer = resolve)),
    )
    const launch = checkKeptAccounts({ apiFor })
    await vi.waitFor(() => expect(asked).toContain(userId))
    let signInDone = false
    const signIn = checkKeptAccounts({ apiFor }).then(() => (signInDone = true))
    await new Promise((resolve) => setTimeout(resolve, 20))
    expect(signInDone).toBe(false)
    answer({ deleted: true })
    await signIn
    expect(await deletedAt(userId)).not.toBeNull()
    await launch
    expect(asked.filter((id) => id === userId)).toHaveLength(1)
  })

  it('shares the record of answered accounts between the launch and sign-in checks', async () => {
    const userId = await keptAccount()
    const { apiFor, asked } = statusApi(async () => ({ deleted: false }))
    await checkKeptAccountsAtLaunch(apiFor)
    await checkKeptAccounts({ apiFor })
    expect(asked.filter((id) => id === userId)).toHaveLength(1)
  })
})

describe('listKeptAccounts', () => {
  /** Runs `keep` on `userId`'s database, then closes it. */
  const inDatabase =
    (keep: (db: CrosstuneDb) => Promise<unknown>) =>
    async (userId: string): Promise<void> => {
      const db = openDatabase(userId)
      await keep(db)
      db.close()
    }

  it.each<[string, (userId: string) => Promise<void>, boolean | null]>([
    [
      'only an unsent tune edit',
      inDatabase((db) =>
        createTune(
          db,
          { composer_names: [], title: 'X' },
          { learned_from_names: [], status: 'known' },
        ),
      ),
      null,
    ],
    [
      'an unuploaded recording',
      inDatabase(async (db) => {
        const id = await addUploadedFile(db, new File(['abc'], 'a.m4a', { type: 'audio/mp4' }), {
          tuneId: null,
          label: null,
          durationMs: null,
        })
        await setFileState(db, id, 'blocked_quota')
      }),
      false,
    ],
    [
      'a deleted mark and nothing else',
      inDatabase((db) => saveAccountDeletedAt(db, new Date())),
      true,
    ],
    [
      'a database a newer build wrote',
      async (userId) => {
        const newer = new Dexie(databaseName(userId))
        newer.version(29).stores({ tunes: 'id', meta: 'key' })
        await newer.table('tunes').put({ id: 't1' })
        newer.close()
      },
      false,
    ],
  ])('lists an account kept with %s only when it has work to review', async (_, keep, deleted) => {
    const userId = `user_${crypto.randomUUID()}`
    onTestFinished(() => Dexie.delete(databaseName(userId)))
    await keep(userId)
    const listed = (await listKeptAccounts()).filter((account) => account.userId === userId)
    expect(listed).toEqual(deleted === null ? [] : [{ userId, deleted }])
    expect(await Dexie.exists(databaseName(userId))).toBe(true)
  })

  it('reports a database that fails to open once per page, and lists it as kept', async () => {
    const userId = await keptAccount()
    const failure = new Error('open failed')
    const realOpen = CrosstuneDb.prototype.open
    vi.spyOn(CrosstuneDb.prototype, 'open').mockImplementation(function (this: CrosstuneDb) {
      return this.name === databaseName(userId)
        ? Dexie.Promise.reject(failure)
        : realOpen.call(this)
    })
    expect(await listKeptAccounts()).toContainEqual({ userId, deleted: false })
    expect(await listKeptAccounts()).toContainEqual({ userId, deleted: false })
    expect(Sentry.captureException).toHaveBeenCalledOnce()
    expect(Sentry.captureException).toHaveBeenCalledWith(failure)
  })
})

describe('openAccountForReview', () => {
  it.each<[string, () => Error | null, () => number | undefined]>([
    ['is still in progress', () => null, () => Date.now()],
    [
      'fails to recover',
      () => {
        const error = new Error('disk full')
        vi.mocked(recoverInterruptedCaptures).mockRejectedValueOnce(error)
        return error
      },
      () => undefined,
    ],
  ])('lists a capture with chunks that %s', async (_, arrange, lastChunkAt) => {
    const userId = `user_${crypto.randomUUID()}`
    onTestFinished(() => Dexie.delete(databaseName(userId)))
    await interruptedCapture(userId, { lastChunkAt: lastChunkAt() })
    const failure = arrange()
    const account = await openAccountForReview(userId, listAudioOnDevice)
    onTestFinished(() => account?.db.close())
    expect(account?.items).toEqual([expect.objectContaining({ kind: 'recording' })])
    expect(vi.mocked(Sentry.captureException).mock.calls).toEqual(failure ? [[failure]] : [])
  })

  it('lists nothing and reports nothing for a database a newer build wrote', async () => {
    const userId = `user_${crypto.randomUUID()}`
    onTestFinished(() => Dexie.delete(databaseName(userId)))
    const newer = new Dexie(databaseName(userId))
    newer.version(29).stores({ tunes: 'id', meta: 'key' })
    await newer.table('tunes').put({ id: 't1' })
    newer.close()
    const account = await openAccountForReview(userId, listAudioOnDevice)
    onTestFinished(() => account?.db.close())
    expect(account).toMatchObject({ items: [], writtenByNewerBuild: true })
    expect(Sentry.captureException).not.toHaveBeenCalled()
  })
})
