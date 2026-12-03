import * as Sentry from '@sentry/react'
import type { AnalyticsClient } from '../../usage/client'
import { forgetUser } from '../../auth/session'
import { clearSearchQueries } from '../../ui/searchSession'
import { scansLive } from '../../db/scans'
import { readFileDeleteStates } from '../../db/fileDeletes'
import { countUnsentChanges, unsentChangesAreHeldRecordings } from '../../db/outbox'
import { NOT_UPLOADED_STATES } from '../../db/recordings'
import { deleteMarkedDatabase, markForDeletion, unmarkForDeletion } from '../../db/deletion'
import type { CrosstuneDb } from '../../db/schema'
import type { SyncEngine } from '../../sync/types'
import { clearExportStaging } from './export/staging'

export const UNSYNCED_CHANGES_ERROR = 'Some changes have not synced yet. Try again once they have.'

export const UNSYNCED_RECORDINGS_ERROR =
  'Some recordings have not uploaded yet. Delete them in Recordings, or wait until they upload.'

export const UNSYNCED_SCANS_ERROR =
  'Some scans have not uploaded yet. Delete them from their tune, or wait until they upload.'

/** The catalog is the user's private data on a possibly shared phone: gone with a sign-out. */
export async function forgetLocalData({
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
  // First, so the person is forgotten even when deleting the database fails. Forgetting the
  // user is also what tells this user's other tabs to close the database before it is deleted.
  analytics.reset()
  forgetUser()
  db.close()
  // Staged export files hold this user's audio, so they go even when the database delete fails.
  // A failure here must not keep the person signed in, and clearing releases this page's locks,
  // so the next sweep removes whatever is left.
  await clearStaging().catch((error: unknown) => Sentry.captureException(error))
  await deleteMarkedDatabase(userId)
  clearSearchQueries()
}

/** A captured scan the server has not received exists only in this database. The file of a scan
 * that is deleted, or whose tune is, is dropped by the next transfer pass anyway, so it never
 * holds up a sign-out, unless this device deleted it and the server has not confirmed that. */
async function hasUnuploadedScan(db: CrosstuneDb): Promise<boolean> {
  const captured = await db.scan_files.where('origin').equals('captured').primaryKeys()
  const scans = await db.scans.bulkGet(captured)
  const live = await scansLive(db, scans)
  const { waiting } = await readFileDeleteStates(db, 'scans')
  return scans.some(
    (scan, i) => (live[i] && scan?.state === 'pending_upload') || waiting.has(captured[i]!),
  )
}

/** A recording the server has never received exists only in this database, unless the server
 * confirmed this device's delete of it and the next transfer pass drops its file. */
async function hasUnuploadedRecording(db: CrosstuneDb): Promise<boolean> {
  const ids = await db.recording_files.where('local_state').anyOf(NOT_UPLOADED_STATES).primaryKeys()
  const { confirmed } = await readFileDeleteStates(db, 'recordings')
  return ids.some((id) => !confirmed.has(id))
}

const UNSENT_WORK_ERRORS = {
  recordings: UNSYNCED_RECORDINGS_ERROR,
  scans: UNSYNCED_SCANS_ERROR,
  edits: UNSYNCED_CHANGES_ERROR,
}

/** The first kind of work that exists only in this database, or null when a sign-out would lose none.
 * Files come first: a file can wait for room with its queued row, and only its message says how to
 * make that wait end. */
async function readUnsentWork(db: CrosstuneDb): Promise<keyof typeof UNSENT_WORK_ERRORS | null> {
  if (await hasUnuploadedRecording(db)) return 'recordings'
  if (await hasUnuploadedScan(db)) return 'scans'
  if ((await countUnsentChanges(db)) === 0) return null
  return (await unsentChangesAreHeldRecordings(db)) ? 'recordings' : 'edits'
}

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
  // The catalog is deleted below, so anything still queued would go with it. Unsent plays and
  // other events go with it too: a few events are not worth blocking a sign-out.
  await engine.sync()
  const unsent = await readUnsentWork(db)
  if (unsent !== null) throw new Error(UNSENT_WORK_ERRORS[unsent])
  // A stopped engine ignores the triggers, so no sync can reopen the database being deleted.
  engine.stop()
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
  await forgetLocalData({ db, userId, analytics })
}
