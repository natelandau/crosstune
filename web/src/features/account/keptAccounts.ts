import * as Sentry from '@sentry/react'
import Dexie from 'dexie'
import { ApiError, createApiClient, NetworkError, NoTokenError } from '../../api/client'
import type { SyncApi } from '../../api/types'
import { API_ORIGIN } from '../../config'
import { rememberedUser } from '../../auth/session'
import { keptAccountIds, listKeptAccountContents } from '../../db/localData'
import { readAccountDeletedAt, readSessionToken, saveAccountDeletedAt } from '../../db/meta'
import { openDatabaseYieldingToDelete, openExistingDatabase } from '../../db/existingDatabase'
import { databaseName, NewerDatabaseError, type CrosstuneDb } from '../../db/schema'
import { listUnfinishedCaptures, type LocalOnlyItem } from '../../db/unsentWork'
import { recoverInterruptedCaptures } from '../../sync/transfers'
import { APP_VERSION } from '../../version'

/** An account whose database this browser kept, and whether the server said it was deleted. */
export interface KeptAccount {
  userId: string
  deleted: boolean
}

export type AccountStatusApi = Pick<SyncApi, 'accountStatus'>

/** Builds a client that asks about `userId` with the session token saved for it. */
export type AccountStatusApiFor = (userId: string, token: string) => AccountStatusApi

const savedTokenApi: AccountStatusApiFor = (userId, token) =>
  createApiClient({
    baseUrl: API_ORIGIN,
    getToken: () => Promise.resolve(token),
    userId,
    clientVersion: APP_VERSION,
  })

// Answers that leave the deletion unknown. The data stays as it is, and asking again on the same
// page would get the same answer.
const UNANSWERED_STATUSES: ReadonlySet<number> = new Set([401, 429])

const answeredThisPage = new Set<string>()
const markedDeletedThisPage = new Set<string>()
// Each check in flight, so a second caller waits for its mark instead of reading before it.
const asking = new Map<string, Promise<void>>()

/** A kept database that failed to open. `listKeptAccountContents` reports these as it lists them. */
class KeptDatabaseOpenError extends Error {
  override readonly name = 'KeptDatabaseOpenError'
  constructor(userId: string, cause: unknown) {
    super(`Kept database for ${userId} failed to open; expected it to open`, { cause })
  }
}

/**
 * Runs `read` on `userId`'s database, or resolves null when the database does not exist, so a
 * read never creates one. A database a newer build wrote also resolves null: this build cannot
 * read it. Any other failure to open rejects with `KeptDatabaseOpenError`.
 */
async function withKeptDatabase<T>(
  userId: string,
  read: (db: CrosstuneDb) => Promise<T>,
): Promise<T | null> {
  const db = await openExistingDatabase(userId).catch((error: unknown) => {
    throw new KeptDatabaseOpenError(userId, error)
  })
  if (!db) return null
  try {
    return await read(db)
  } finally {
    db.close()
  }
}

/**
 * Lists the accounts whose data this browser kept while no one is signed in, so the sign-in
 * screen can say that kept work waits here and which notice applies. An account kept only for
 * edits waiting to send is left out: it holds nothing to review, and signing in sends them. A
 * deleted account, and one this build cannot read, is always listed.
 */
export async function listKeptAccounts(): Promise<KeptAccount[]> {
  return (await listKeptAccountContents(null)).flatMap(({ userId, reasons }) =>
    reasons === null || reasons.deleted || reasons.holdsWorkServerLacks
      ? [{ userId, deleted: reasons?.deleted ?? false }]
      : [],
  )
}

/**
 * Asks the server whether each kept account was deleted while online, and marks the ones it
 * deleted so the sign-in screen leads to the account-deleted screen. An account the server
 * answered for is not asked again on this page; one whose request failed is asked at the next
 * check. Any answer short of "deleted" leaves the data as it is. Never rejects.
 * `signedInUserId` names the account in use, which is never asked about. Resolves true when a
 * kept account was marked deleted on this page, by this check or an earlier one, so a list read
 * before the mark can be read again.
 */
export async function checkKeptAccounts({
  apiFor = savedTokenApi,
  signedInUserId = null,
}: { apiFor?: AccountStatusApiFor; signedInUserId?: string | null } = {}): Promise<boolean> {
  if (!navigator.onLine) return false
  const userIds = await keptAccountIds(signedInUserId).catch((error: unknown) => {
    Sentry.captureException(error)
    return []
  })
  await Promise.all(
    userIds
      .filter((userId) => !answeredThisPage.has(userId))
      .map((userId) => {
        const inFlight = asking.get(userId)
        if (inFlight) return inFlight
        const check = askOnce(userId, apiFor).finally(() => asking.delete(userId))
        asking.set(userId, check)
        return check
      }),
  )
  return userIds.some((userId) => markedDeletedThisPage.has(userId))
}

async function askOnce(userId: string, apiFor: AccountStatusApiFor): Promise<void> {
  try {
    if (await checkAccount(userId, apiFor)) answeredThisPage.add(userId)
  } catch (error) {
    if (error instanceof ApiError && UNANSWERED_STATUSES.has(error.status)) {
      answeredThisPage.add(userId)
    } else if (!(error instanceof NetworkError || error instanceof NoTokenError)) {
      Sentry.captureException(error)
    }
  }
}

/**
 * Runs the deleted check once as the page starts, beside whoever is signed in, so a kept
 * account deleted elsewhere is marked before the sign-in screen next shows. The signed-in app
 * shows nothing of it.
 */
export async function checkKeptAccountsAtLaunch(apiFor?: AccountStatusApiFor): Promise<void> {
  await checkKeptAccounts({ apiFor, signedInUserId: rememberedUser() })
}

/** Resolves true once the server answered, false when there was nothing to ask. */
async function checkAccount(userId: string, apiFor: AccountStatusApiFor): Promise<boolean> {
  const saved = await withKeptDatabase(userId, async (db) => ({
    token: await readSessionToken(db),
    deleted: (await readAccountDeletedAt(db)) !== null,
  })).catch((error: unknown) => {
    // `listKeptAccountContents` reported this database's open failure, so it only skips the account.
    if (error instanceof KeptDatabaseOpenError) return null
    throw error
  })
  if (!saved?.token || saved.deleted) return false
  const { deleted } = await apiFor(userId, saved.token).accountStatus()
  if (deleted) {
    await withKeptDatabase(userId, (db) => saveAccountDeletedAt(db, new Date()))
    markedDeletedThisPage.add(userId)
  }
  return true
}

/** An account's database opened for a screen that reviews it, with what the screen lists. */
export interface ReviewedAccount {
  userId: string
  db: CrosstuneDb
  items: LocalOnlyItem[]
  /** True when a newer build wrote the database, so it lists nothing and takes no write. */
  writtenByNewerBuild: boolean
}

/**
 * Opens a kept account's database on a connection of its own, since no session's database is
 * open while signed out, and lists what `list` finds in it. It first finishes the captures a
 * closed page left, as startup does, since an account that never syncs again never runs that
 * recovery. A capture still unfinished after that is listed too, so a Delete never removes
 * chunks the person was not shown. Resolves null when the database is already gone, without
 * recreating it. Close the returned database when the screen leaves.
 */
export async function openAccountForReview(
  userId: string,
  list: (db: CrosstuneDb) => Promise<LocalOnlyItem[]>,
): Promise<ReviewedAccount | null> {
  if (!(await Dexie.exists(databaseName(userId)))) return null
  const db = openDatabaseYieldingToDelete(userId)
  try {
    // Opened up front: once a newer database fails the open, every query rejects as closed, so
    // only this open tells a newer build's database from a failure.
    await db.open()
    await recoverInterruptedCaptures(db).catch((error: unknown) => Sentry.captureException(error))
    const items = await list(db)
    const listedIds = new Set(items.map((item) => `${item.kind}:${item.id}`))
    const unfinished = (await listUnfinishedCaptures(db)).filter(
      (item) => !listedIds.has(`${item.kind}:${item.id}`),
    )
    return { userId, db, items: [...items, ...unfinished], writtenByNewerBuild: false }
  } catch (error) {
    // An unreadable database, such as one a newer build wrote, still offers Delete.
    const writtenByNewerBuild = error instanceof NewerDatabaseError
    if (!writtenByNewerBuild) Sentry.captureException(error)
    return { userId, db, items: [], writtenByNewerBuild }
  }
}
