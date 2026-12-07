import type { AnalyticsClient } from '../../usage/client'
import { markForDeletion, unmarkForDeletion } from '../../db/deletion'
import { clearAccountData } from '../../db/localData'
import type { CrosstuneDb } from '../../db/schema'
import type { SyncEngine } from '../../sync/types'
import { clearExportStaging } from './export/staging'

/**
 * Clears everything this user has on this device, unsent work included. Call it only after the
 * person confirmed; `clearAccountData` with `keepWorkServerLacks` is the path that keeps unsent
 * work in the browser profile. `clearStaging` is replaceable for tests.
 */
export async function deleteConfirmedData({
  db,
  userId,
  analytics,
  clearStaging = clearExportStaging,
}: {
  db: CrosstuneDb
  userId: string
  analytics: AnalyticsClient
  clearStaging?: () => Promise<void>
}): Promise<void> {
  await clearAccountData({ db, userId, analytics, clearStaging, consent: 'personConfirmed' })
}

/**
 * Signs out of Clerk, then clears this user's local data, keeping the database when it holds work
 * the server lacks so that work is back on the next sign-in. Never refuses: people expect to sign
 * out and walk away.
 */
export async function signOutAndForget({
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
  // Sends what it can first, so less stays behind in a kept database. Unsent plays and other
  // events are not worth keeping one for, so they go with a cleared database.
  await engine.sync()
  // A stopped engine ignores the triggers, so no sync can reopen the database being cleared.
  engine.stop()
  // Set before Clerk's sign-out, so a page closed before the clear below still finishes it on the
  // next load. A kept database is unmarked by the clear.
  markForDeletion(userId)
  try {
    await signOut()
  } catch (error) {
    unmarkForDeletion(userId)
    engine.resume()
    throw error
  }
  // Before the reset, which detaches the event from the person.
  analytics.send('signed_out', {})
  // Only after Clerk confirms the sign-out: a failed sign-out leaves the person signed in, and
  // their database must still be here.
  await clearAccountData({
    db,
    userId,
    analytics,
    consent: 'keepWorkServerLacks',
    clearStaging: clearExportStaging,
  })
}
