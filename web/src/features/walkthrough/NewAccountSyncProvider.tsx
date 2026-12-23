import { useCallback, type ReactNode } from 'react'
import { useAuthSession } from '../../auth/AuthContext'
import { SyncProvider } from '../../sync/SyncProvider'
import { useLatest } from '../../ui/useLatest'
import { isNewClerkAccount } from './newAccount'
import { markWalkthroughPending } from './pendingWalkthrough'

/**
 * A `SyncProvider` that marks the walkthrough pending when the API says a request created the
 * signed-in account and Clerk's `createdAt` agrees that the account is new.
 */
export function NewAccountSyncProvider({
  children,
  now = Date.now,
}: {
  children: ReactNode
  now?: () => number
}) {
  const { userId, createdAt } = useAuthSession()
  const sessionRef = useLatest({ userId, createdAt, now })
  const accountCreated = useCallback(() => {
    const current = sessionRef.current
    if (isNewClerkAccount(current.createdAt, current.now())) {
      markWalkthroughPending(current.userId)
      // Fetched while the tunes download, so the walkthrough opens without a second wait. The
      // gate imports it again and reports a failure.
      import('./Walkthrough').catch(() => {})
    }
  }, [sessionRef])
  return <SyncProvider onAccountCreated={accountCreated}>{children}</SyncProvider>
}
