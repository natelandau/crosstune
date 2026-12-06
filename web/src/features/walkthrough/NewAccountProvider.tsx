import { createContext, useContext, useEffect, useMemo, useState, type ReactNode } from 'react'
import { useAuthSession } from '../../auth/AuthContext'
import { SyncProvider } from '../../sync/SyncProvider'
import { NEW_ACCOUNT_HOLD_MS } from '../../theme/motion'
import { useLatest } from '../../ui/useLatest'
import { isNewClerkAccount } from './newAccount'
import { markWalkthroughPending } from './pendingWalkthrough'

export interface NewAccountSignal {
  /** The API created the account on this request. */
  accountCreated(): void
  /** The API answered without an error for the first time. */
  responded(): void
}

const SignalContext = createContext<NewAccountSignal | null>(null)
const HoldContext = createContext<boolean | null>(null)

/**
 * Decide whether the signed-in account is brand new, from Clerk's `createdAt` and the API's
 * account-created answer, and hold the catalog back while a new account waits for that answer.
 */
export function NewAccountProvider({
  children,
  now = Date.now,
}: {
  children: ReactNode
  now?: () => number
}) {
  const { userId, createdAt } = useAuthSession()
  const [startedAt] = useState(now)
  const [held, setHeld] = useState(() => isNewClerkAccount(createdAt, startedAt))
  const sessionRef = useLatest({ userId, createdAt, now })
  const signal = useMemo<NewAccountSignal>(
    () => ({
      accountCreated() {
        const current = sessionRef.current
        if (isNewClerkAccount(current.createdAt, current.now())) {
          markWalkthroughPending(current.userId)
        }
      },
      responded() {
        setHeld(false)
      },
    }),
    [sessionRef],
  )
  useEffect(() => {
    if (!held) return
    const remainingMs = Math.max(0, startedAt + NEW_ACCOUNT_HOLD_MS - sessionRef.current.now())
    const timer = setTimeout(() => setHeld(false), remainingMs)
    return () => clearTimeout(timer)
  }, [held, startedAt, sessionRef])
  return (
    <SignalContext.Provider value={signal}>
      <HoldContext.Provider value={held}>{children}</HoldContext.Provider>
    </SignalContext.Provider>
  )
}

/** A `SyncProvider` whose API client reports its answers to the enclosing `NewAccountProvider`. */
export function NewAccountSyncProvider({ children }: { children: ReactNode }) {
  const { accountCreated, responded } = useNewAccountSignal()
  return (
    <SyncProvider onAccountCreated={accountCreated} onFirstResponse={responded}>
      {children}
    </SyncProvider>
  )
}

// This file pairs a provider component with its hooks, the point of a context module.
// eslint-disable-next-line react-refresh/only-export-components
export function useNewAccountSignal(): NewAccountSignal {
  const signal = useContext(SignalContext)
  if (!signal) throw new Error('useNewAccountSignal must be used inside NewAccountProvider')
  return signal
}

/** Report whether a new account's catalog still waits for the API's first answer. */
// eslint-disable-next-line react-refresh/only-export-components
export function useCatalogHold(): boolean {
  const held = useContext(HoldContext)
  if (held === null) throw new Error('useCatalogHold must be used inside NewAccountProvider')
  return held
}
