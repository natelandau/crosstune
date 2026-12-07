import { useEffect } from 'react'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { useAuthSession } from '../../auth/AuthContext'
import { useDb } from '../../db/DbProvider'
import { useSyncEngine } from '../../sync/SyncProvider'
import { keepDeletedAccount } from './deleteAccount'

/** Signs out to the account-deleted screen, keeping this device's copy, when the server says
 * the account was deleted elsewhere. */
export function useAccountDeletedElsewhere(signOut: () => Promise<unknown>): void {
  const db = useDb()
  const engine = useSyncEngine()
  const { userId } = useAuthSession()
  const analytics = useAnalytics()
  useEffect(
    () =>
      engine.onAccountDeleted(
        () =>
          void keepDeletedAccount({
            db,
            userId,
            engine,
            signOut: async () => void (await signOut()),
            analytics,
          }),
      ),
    [engine, db, userId, signOut, analytics],
  )
}
