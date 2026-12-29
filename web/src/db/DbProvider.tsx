import { createContext, useContext, useEffect, useMemo, useState, type ReactNode } from 'react'
import { NewerDatabaseError, openDatabase, type CrosstuneDb } from './schema'

// Exported so tests can inject a database without going through DbProvider.
// eslint-disable-next-line react-refresh/only-export-components
export const DbContext = createContext<CrosstuneDb | null>(null)

/**
 * `whenNewer` replaces the children when a newer build wrote this user's database, also when
 * another tab does so while this one is open.
 */
export function DbProvider({
  userId,
  whenNewer = null,
  children,
}: {
  userId: string
  whenNewer?: ReactNode
  children: ReactNode
}) {
  const db = useMemo(() => openDatabase(userId), [userId])
  // A StrictMode remount runs this cleanup and then keeps using the same instance, so the
  // close must leave auto-open on for the next query. Only an open database is closed: a
  // soft close would also undo a deliberate hard close, such as sign-out's, and let a
  // straggling write recreate the database that was just deleted.
  useEffect(
    () => () => {
      if (db.isOpen()) db.close({ disableAutoOpen: false })
    },
    [db],
  )
  // Opening up front, not on the first query, so a newer database replaces the app at once.
  const [newerDatabase, setNewerDatabase] = useState<CrosstuneDb | null>(null)
  useEffect(() => {
    let current = true
    db.open().catch((error: unknown) => {
      // Any other failure reaches the queries, which open the database again and reject.
      if (current && error instanceof NewerDatabaseError) setNewerDatabase(db)
    })
    // At once, so no query of the app runs on the upgraded database.
    const onVersionChange = (event: IDBVersionChangeEvent) => {
      if (db.newerVersionOf(event) !== null) setNewerDatabase(db)
    }
    db.on('versionchange', onVersionChange)
    return () => {
      current = false
      db.on('versionchange').unsubscribe(onVersionChange)
    }
  }, [db])
  if (newerDatabase === db) return whenNewer
  return <DbContext.Provider value={db}>{children}</DbContext.Provider>
}

// This file pairs a provider component with its hook, the point of a context module.
/**
 * The signed-in user's local database. Read it through live queries and write only through
 * `src/commands`. Throws outside `DbProvider`.
 */
// eslint-disable-next-line react-refresh/only-export-components
export function useDb(): CrosstuneDb {
  const db = useContext(DbContext)
  if (!db) throw new Error('useDb must be used inside DbProvider')
  return db
}
