import * as Sentry from '@sentry/react'
import Dexie from 'dexie'

/** Report a failed local read or write that the caller handles without showing its error. */
export function captureDatabaseFailure(error: unknown): void {
  // Expected when signing out closes the database under a save that still runs. Dexie also raises
  // it for a database that did not open, where the save itself fails and says so.
  if (!(error instanceof Dexie.DatabaseClosedError)) Sentry.captureException(error)
}
