import { useAuth, useSessionList } from '@clerk/react'
import * as Sentry from '@sentry/react'
import {
  useCallback,
  useEffect,
  useRef,
  useState,
  useSyncExternalStore,
  type RefObject,
} from 'react'
import { markedForDeletion, settleMarkedDeletion } from '../db/deletion'
import { clearSearchQueries } from '../ui/searchSession'
import { useLatest } from '../ui/useLatest'
import {
  clearAccountDeletedNotice,
  clearLocalSignOut,
  forgetUser,
  locallySignedOutUser,
  rememberedUser,
  rememberUser,
  subscribeLocalSignOut,
} from './session'

// A phone on a flaky jam-site network can take this long to learn Clerk is unreachable.
export const CLERK_LOAD_GRACE_MS = 5000

export interface GateClock {
  setTimer: (callback: () => void, ms: number) => unknown
  clearTimer: (handle: unknown) => void
}

const REAL_CLOCK: GateClock = {
  setTimer: (callback, ms) => setTimeout(callback, ms),
  clearTimer: (handle) => clearTimeout(handle as ReturnType<typeof setTimeout>),
}

export interface AuthGateResult {
  /** `offline` is a remembered musician admitted without Clerk. */
  state: 'splash' | 'signIn' | 'signedIn' | 'offline'
  /** The signed-in or remembered user; null in `splash` and `signIn`. */
  userId: string | null
  getToken: () => Promise<string | null>
  /** Clerk still holds a session for a user this device signed out locally. */
  staleSession: boolean
}

/**
 * Whether `active` has held for `CLERK_LOAD_GRACE_MS` without a break, for a wait that must end
 * rather than hold the splash for good. False again once `active` ends.
 */
function useGraceElapsed(active: boolean, clockRef: RefObject<GateClock>): boolean {
  const [elapsed, setElapsed] = useState(false)
  useEffect(() => {
    if (!active) return
    const { setTimer, clearTimer } = clockRef.current
    const timer = setTimer(() => setElapsed(true), CLERK_LOAD_GRACE_MS)
    return () => {
      clearTimer(timer)
      setElapsed(false)
    }
  }, [active, clockRef])
  return elapsed
}

/**
 * Every decision between Clerk's state and what the app shows. `clock` is injectable so a test
 * runs the grace period on fake time.
 */
export function useAuthGate(clock: GateClock = REAL_CLOCK): AuthGateResult {
  const { isLoaded, isSignedIn, userId, getToken, signOut } = useAuth()
  const signedOutUser = useSyncExternalStore(subscribeLocalSignOut, locallySignedOutUser)
  const signedIn = isLoaded && isSignedIn && !!userId && userId !== signedOutUser
  const staleSession = isLoaded && !signedIn && !!isSignedIn && userId === signedOutUser
  // Clerk loads the redirect page before it makes a just-created session current, so this page
  // would show the signed-out screen, its form already gone, until that load finishes.
  const { sessions } = useSessionList()
  const sessionActivating =
    isLoaded && !isSignedIn && !!sessions?.some((session) => session.status === 'active')
  // Read through a ref so a caller passing a fresh object each render cannot restart the timer.
  const clockRef = useLatest(clock)
  const graceOver = useGraceElapsed(!isLoaded, clockRef)
  // An activation that never finishes falls through to sign-in, so the splash never stays.
  const activationGraceOver = useGraceElapsed(sessionActivating, clockRef)
  const deletionSettled = useRef(false)

  useEffect(() => {
    if (!isLoaded) return
    // Once Clerk has let go of that user too, the local sign-out has nothing left to cover.
    if (!isSignedIn || userId !== signedOutUser) clearLocalSignOut()
    if (signedIn && userId) {
      rememberUser(userId)
      clearAccountDeletedNotice()
    } else {
      forgetUser()
      clearSearchQueries()
    }
    // Once per load: a sign-out in this page finishes its own delete, and a delete started here
    // mid sign-out would let the still-open connection reopen the database.
    if (!deletionSettled.current) {
      deletionSettled.current = true
      settleMarkedDeletion(signedIn ? userId : null).catch((error: unknown) =>
        Sentry.captureException(error),
      )
    }
  }, [isLoaded, isSignedIn, userId, signedOutUser, signedIn])

  // Clerk's form redirects instead of rendering while a session is active, so a stale session
  // is ended here. A failed attempt tries again when the window regains focus or the device
  // comes back online, so the screen never stays without a form until a reload.
  const signingOut = useRef(false)
  useEffect(() => {
    if (!staleSession) return
    const attempt = () => {
      if (signingOut.current) return
      signingOut.current = true
      void signOut()
        .catch(() => {})
        .finally(() => {
          signingOut.current = false
        })
    }
    attempt()
    window.addEventListener('focus', attempt)
    window.addEventListener('online', attempt)
    return () => {
      window.removeEventListener('focus', attempt)
      window.removeEventListener('online', attempt)
    }
  }, [staleSession, signOut])

  const tokenSource = useLatest<() => Promise<string | null>>(
    signedIn ? () => getToken() : async () => null,
  )
  const stableGetToken = useCallback(() => tokenSource.current(), [tokenSource])

  const common = { getToken: stableGetToken, staleSession }
  if (signedIn && userId) return { state: 'signedIn', userId, ...common }
  if (sessionActivating && !activationGraceOver) return { state: 'splash', userId: null, ...common }
  if (isLoaded) return { state: 'signIn', userId: null, ...common }

  const remembered = rememberedUser()
  // A user marked for deletion may have finished signing out: only Clerk can tell.
  if (remembered && !markedForDeletion().includes(remembered) && (!navigator.onLine || graceOver)) {
    return { state: 'offline', userId: remembered, ...common }
  }
  return { state: 'splash', userId: null, ...common }
}
