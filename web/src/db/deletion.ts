import { readStored, writeStored } from '../platform/storage'
import { mustKeepDatabase } from './unsentWork'
import { withExistingDatabase } from './existingDatabase'
import type { ClearConsent } from './localData'
import { deleteDatabase } from './schema'

const KEY = 'crosstune.databasesToDelete'
// The marked users whose delete the person confirmed, which no keep rule may stop.
const CONFIRMED_KEY = 'crosstune.confirmedDatabaseDeletes'

/**
 * Records that `userId`'s database is to be deleted, before Clerk's sign-out. A page closed
 * before the delete finishes leaves it to `settleMarkedDeletion` on the next load, and the user
 * is not admitted offline until then. `consent` is the clear's: a delete the person confirmed
 * finishes even when the database holds work the server lacks.
 */
export function markForDeletion(
  userId: string,
  consent: ClearConsent = 'keepWorkServerLacks',
): void {
  const marked = markedForDeletion()
  if (!marked.includes(userId)) writeIds(KEY, [...marked, userId])
  const confirmed = readIds(CONFIRMED_KEY)
  if (consent === 'personConfirmed' && !confirmed.includes(userId)) {
    writeIds(CONFIRMED_KEY, [...confirmed, userId])
  }
}

/** Every user whose database still waits for its delete. */
export function markedForDeletion(): string[] {
  return readIds(KEY)
}

/** Drops the mark for `userId`, as when the sign-out that set it fails. */
export function unmarkForDeletion(userId: string): void {
  writeIds(
    KEY,
    markedForDeletion().filter((id) => id !== userId),
  )
  writeIds(
    CONFIRMED_KEY,
    readIds(CONFIRMED_KEY).filter((id) => id !== userId),
  )
}

function readIds(key: string): string[] {
  try {
    const parsed: unknown = JSON.parse(readStored(key) ?? '[]')
    return Array.isArray(parsed) ? parsed.filter((id): id is string => typeof id === 'string') : []
  } catch {
    return []
  }
}

function writeIds(key: string, ids: string[]): void {
  writeStored(key, ids.length > 0 ? JSON.stringify(ids) : null)
}

const deleting = new Map<string, Promise<void>>()

/** Sign-out and the gate both finish a delete; a second caller shares the first one's. */
export function deleteMarkedDatabase(userId: string): Promise<void> {
  const inFlight = deleting.get(userId)
  if (inFlight) return inFlight
  const attempt = deleteDatabase(userId)
    .then(() => unmarkForDeletion(userId))
    .finally(() => deleting.delete(userId))
  deleting.set(userId, attempt)
  return attempt
}

/**
 * Finishes the deletes that a closed page left undone, once Clerk has loaded. A user Clerk still
 * holds never finished signing out, so that database stays. So does one `mustKeepDatabase`
 * keeps, unless the person confirmed its delete: it is unmarked and kept.
 */
export async function settleMarkedDeletion(signedInUser: string | null): Promise<void> {
  const confirmed = new Set(readIds(CONFIRMED_KEY))
  await Promise.all(
    markedForDeletion().map((userId) => {
      if (userId === signedInUser) return unmarkForDeletion(userId)
      return confirmed.has(userId) ? deleteMarkedDatabase(userId) : deleteUnlessKept(userId)
    }),
  )
}

async function deleteUnlessKept(userId: string): Promise<void> {
  // A database a newer build wrote resolves null: this build cannot read it, so it is kept.
  const keep = await withExistingDatabase(userId, mustKeepDatabase)
  if (keep === null || keep === true) return unmarkForDeletion(userId)
  await deleteMarkedDatabase(userId)
}
