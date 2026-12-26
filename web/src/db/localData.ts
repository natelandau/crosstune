import * as Sentry from '@sentry/react'
import Dexie from 'dexie'
import { forgetUser } from '../auth/session'
import { clearSessionState } from '../ui/clearSessionState'
import type { AnalyticsClient } from '../usage/client'
import { deleteMarkedDatabase, markedForDeletion, unmarkForDeletion } from './deletion'
import { DATABASE_NAME_PREFIX } from './names'
import { withExistingDatabase } from './existingDatabase'
import type { CrosstuneDb } from './schema'
import { mustKeepDatabase, readKeepReasons, type KeepReasons } from './unsentWork'

/**
 * `keepWorkServerLacks`: clear only when the server holds everything and the database does not
 * wait on the account-deleted screen, else keep it.
 * `personConfirmed`: the person chose to delete, so clear regardless.
 */
export type ClearConsent = 'keepWorkServerLacks' | 'personConfirmed'

/**
 * Clears one account's local data. Every path that clears local data calls this, so nothing the
 * server lacks is removed without the person's consent. Kept data stays in the browser profile,
 * in that account's own database.
 */
export async function clearAccountData({
  db,
  userId,
  analytics,
  consent,
  clearStaging,
}: {
  db: CrosstuneDb
  userId: string
  analytics: AnalyticsClient
  consent: ClearConsent
  /** Removes the staged export files, which a feature owns. */
  clearStaging: () => Promise<void>
}): Promise<'cleared' | 'kept'> {
  // Not atomic with the clear: work another tab adds between this read and the close is deleted
  // with the database.
  const keep = consent === 'keepWorkServerLacks' && (await mustKeepDatabase(db))
  await releaseAccountData({ db, analytics, clearStaging })
  if (keep) {
    // A kept database must not stay marked, or the next page load would delete it.
    unmarkForDeletion(userId)
  } else {
    await deleteMarkedDatabase(userId)
  }
  return keep ? 'kept' : 'cleared'
}

/**
 * Lets go of the signed-in account on this page without deleting its database: forgets the
 * person, closes the database, and removes staged export files. A clear runs it before its
 * delete, and the account-deleted path runs it alone, since that database waits for the person.
 */
export async function releaseAccountData({
  db,
  analytics,
  clearStaging,
}: {
  db: CrosstuneDb
  analytics: AnalyticsClient
  /** Removes the staged export files, which a feature owns. */
  clearStaging: () => Promise<void>
}): Promise<void> {
  // The first goes first so the person is forgotten even when a later step fails; forgetting the
  // user also tells this user's other tabs to close the database.
  analytics.reset()
  forgetUser()
  db.close()
  clearSessionState()
  // Staged export files hold this user's audio, so they go even when the database stays. A
  // failure here must not keep the person signed in, and clearing releases this page's locks,
  // so the next sweep removes whatever is left.
  await clearStaging().catch((error: unknown) => Sentry.captureException(error))
}

/** A kept account, with why it is kept, or null reasons when this build cannot read its database. */
export interface KeptAccountContents {
  userId: string
  reasons: KeepReasons | null
}

/**
 * Lists the accounts whose local database this browser kept after their session ended because
 * it holds work the server lacks or waits on the account-deleted screen, so the sign-in screen
 * can say that kept work waits here. A
 * database marked for deletion is on its way out, and the signed-in account's is in use, so
 * neither counts.
 */
export async function keptAccountIds(signedInUserId: string | null): Promise<string[]> {
  return (await listKeptAccountContents(signedInUserId)).map(({ userId }) => userId)
}

/**
 * Like `keptAccountIds`, with each database's keep reasons from the same read, for a screen
 * that shows only some kept accounts. A database this build cannot read is listed with null
 * reasons, since its data is kept.
 */
export async function listKeptAccountContents(
  signedInUserId: string | null,
): Promise<KeptAccountContents[]> {
  const marked = new Set(markedForDeletion())
  const candidates = (await Dexie.getDatabaseNames()).flatMap((name) => {
    if (!name.startsWith(DATABASE_NAME_PREFIX)) return []
    const userId = name.slice(DATABASE_NAME_PREFIX.length)
    return userId === signedInUserId || marked.has(userId) ? [] : [userId]
  })
  const read = await Promise.all(
    candidates.map((userId) =>
      readAccountKeepReasons(userId).catch((error: unknown) => {
        // One unreadable database must not hide the others, and its data is kept, not deleted.
        // Every sign-in screen lists again, so each database is reported once per page.
        if (!reportedUnreadable.has(userId)) {
          reportedUnreadable.add(userId)
          Sentry.captureException(error)
        }
        return null
      }),
    ),
  )
  return candidates.flatMap((userId, i) => {
    const reasons = read[i]
    if (reasons === undefined || reasons?.mustKeep === false) return []
    return [{ userId, reasons: reasons ?? null }]
  })
}

const reportedUnreadable = new Set<string>()

/** Undefined when the database is gone, null when a newer build wrote it. */
function readAccountKeepReasons(userId: string): Promise<KeepReasons | null | undefined> {
  return withExistingDatabase(userId, readKeepReasons)
}
