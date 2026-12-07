import * as Sentry from '@sentry/react'
import { useCallback, useEffect, useState } from 'react'
import { checkKeptAccounts, listKeptAccounts, type KeptAccount } from './keptAccounts'

/**
 * The accounts whose data this browser kept, for the sign-in screen's notice. Lists them at
 * once, then asks the server which were deleted, at mount and each time the browser comes back
 * online, and lists them again when an answer marked one deleted. `refresh` lists them again
 * after a Review changed what is kept.
 */
export function useKeptAccounts(): { accounts: KeptAccount[]; refresh: () => void } {
  const [accounts, setAccounts] = useState<KeptAccount[]>([])
  const [listing, setListing] = useState(0)
  const refresh = useCallback(() => setListing((n) => n + 1), [])

  useEffect(() => {
    let live = true
    listKeptAccounts().then(
      (kept) => {
        if (live) setAccounts(kept)
      },
      (error: unknown) => Sentry.captureException(error),
    )
    return () => {
      live = false
    }
  }, [listing])

  useEffect(() => {
    const check = () =>
      void checkKeptAccounts().then((marked) => {
        if (marked) refresh()
      })
    check()
    window.addEventListener('online', check)
    return () => window.removeEventListener('online', check)
  }, [refresh])

  return { accounts, refresh }
}
