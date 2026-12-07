import type { AnalyticsClient } from '../../usage/client'
import { ApiError } from '../../api/client'
import { countLiveRecordings } from '../../db/recordings'
import type { CrosstuneDb } from '../../db/schema'
import { isAccountDeleted } from '../../sync/errors'
import type { SyncEngine } from '../../sync/types'
import * as Sentry from '@sentry/react'
import { markAccountDeletedHere, markSignedOutLocally } from '../../auth/session'
import { markForDeletion } from '../../db/deletion'
import { releaseAccountData } from '../../db/localData'
import { saveAccountDeletedAt } from '../../db/meta'
import { DELETE_CONFIRMATION_TEXT } from './deleteAccountCopy'
import { clearExportStaging } from './export/staging'
import { deleteConfirmedData } from './signOut'

export function confirmMatches(text: string): boolean {
  return text.trim().toUpperCase() === DELETE_CONFIRMATION_TEXT
}

/**
 * True when a failed delete may still have gone through. Only an answer from the API itself
 * proves the transaction rolled back: a refusal, or a problem-bearing 502 or 503 raised before
 * anything committed. A dropped connection, a gateway's bare 502 or 504, or a 500 that may
 * follow Clerk's delete leaves the outcome unknown.
 */
export function deleteOutcomeUnknown(error: unknown): boolean {
  if (!(error instanceof ApiError)) return true
  if (error.status < 500) return false
  return !(error.problem && (error.status === 502 || error.status === 503))
}

export async function countAccountData(
  db: CrosstuneDb,
): Promise<{ tunes: number; lists: number; recordings: number }> {
  const [tunes, lists, recordings] = await Promise.all([
    db.user_tunes.filter((row) => !row.deleted_at).count(),
    db.lists.filter((row) => !row.deleted_at).count(),
    countLiveRecordings(db),
  ])
  return { tunes, lists, recordings }
}

export async function deleteAccountAndForget({
  db,
  userId,
  engine,
  signOut,
  analytics,
  appleAuthorizationCode,
}: {
  db: CrosstuneDb
  userId: string
  engine: SyncEngine
  signOut: () => Promise<void>
  analytics: AnalyticsClient
  appleAuthorizationCode?: string
}): Promise<void> {
  // A stopped engine cannot retry against an account the request below is about to erase.
  engine.stop()
  try {
    await engine.deleteAccount(appleAuthorizationCode ? { appleAuthorizationCode } : {})
  } catch (error) {
    // Another device already deleted it, which is the outcome this request asked for.
    if (!isAccountDeleted(error)) {
      engine.resume()
      throw error
    }
  }
  // The person confirmed the delete on this device, so its copy goes now.
  markForDeletion(userId, 'personConfirmed')
  await signOutOfDeletedAccount({ db, userId, signOut, analytics, localData: 'delete' })
}

/**
 * What a device does when the server says the account was deleted elsewhere. Keeps the database,
 * marked so no clear removes it, and signs out to the account-deleted screen, where only the
 * person's Delete removes it. It never throws: the account is already gone.
 */
export async function keepDeletedAccount({
  db,
  userId,
  engine,
  signOut,
  analytics,
}: {
  db: CrosstuneDb
  userId: string
  engine: SyncEngine
  signOut: () => Promise<void>
  analytics: AnalyticsClient
}): Promise<void> {
  // First, while the database is surely open: without the mark, a later clear could remove it.
  await saveAccountDeletedAt(db, new Date())
    .catch(() => saveAccountDeletedAt(db, new Date()))
    .catch((error: unknown) => Sentry.captureException(error))
  // A stopped engine never syncs the account again while the screen waits.
  engine.stop()
  // Before the sign-out, so the gate shows the screen rather than the sign-in form.
  markAccountDeletedHere(userId)
  await signOutOfDeletedAccount({ db, userId, signOut, analytics, localData: 'keep' })
}

/**
 * Signs out of an account the server no longer holds, then deletes or keeps its local data.
 * Never throws: the account is already gone.
 */
async function signOutOfDeletedAccount({
  db,
  userId,
  signOut,
  analytics,
  localData,
}: {
  db: CrosstuneDb
  userId: string
  signOut: () => Promise<void>
  analytics: AnalyticsClient
  localData: 'delete' | 'keep'
}): Promise<void> {
  // Clerk's copy of the user is already gone server-side, so a failed sign-out changes
  // nothing that matters; the local sign-out below covers the session it leaves behind.
  await signOut().catch(() => {})
  try {
    await (localData === 'delete'
      ? deleteConfirmedData({ db, userId, analytics })
      : releaseAccountData({ db, analytics, clearStaging: clearExportStaging }))
  } catch (error) {
    Sentry.captureException(error)
  }
  // After the reset, so the event does not tie the deletion to the person.
  analytics.send('account_deleted', {})
  markSignedOutLocally(userId)
}
