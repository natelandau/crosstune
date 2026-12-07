import Dexie from 'dexie'
import { databaseName, NewerDatabaseError, openDatabase, type CrosstuneDb } from './schema'

/**
 * Opens `userId`'s database on a connection of its own, without creating it. Use it to reach an
 * account's database apart from the session's connection; close the result when done. Resolves
 * undefined when the database does not exist, and null when a newer build wrote it, since this
 * build cannot read it. Any other failure to open rejects.
 */
export async function openExistingDatabase(
  userId: string,
): Promise<CrosstuneDb | null | undefined> {
  if (!(await Dexie.exists(databaseName(userId)))) return undefined
  const db = openDatabase(userId)
  try {
    await db.open()
    return db
  } catch (error) {
    db.close()
    if (error instanceof NewerDatabaseError) return null
    throw error
  }
}

/**
 * Runs `read` on `userId`'s database through `openExistingDatabase`, and closes the connection
 * once `read` settles. Resolves undefined or null as `openExistingDatabase` does.
 */
export async function withExistingDatabase<T>(
  userId: string,
  read: (db: CrosstuneDb) => Promise<T>,
): Promise<T | null | undefined> {
  const db = await openExistingDatabase(userId)
  if (!db) return db
  try {
    return await read(db)
  } finally {
    db.close()
  }
}

/**
 * Opens `userId`'s database on a connection that closes for good when another connection
 * deletes or upgrades it. Use it for a connection the session does not own, so a delete never
 * waits on it and a pending write never reopens what the delete removed.
 */
export function openDatabaseYieldingToDelete(userId: string): CrosstuneDb {
  const db = openDatabase(userId)
  db.on('versionchange', () => {
    db.close()
    return false
  })
  return db
}
