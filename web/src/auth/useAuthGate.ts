import { useAuth, useSessionList } from '@clerk/react'
import * as Sentry from '@sentry/react'
import Dexie from 'dexie'
import {
  useCallback,
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
  useSyncExternalStore,
  type RefObject,
} from 'react'
import { markedForDeletion, settleMarkedDeletion } from '../db/deletion'
import { saveSessionToken } from '../db/meta'
import { openDatabaseYieldingToDelete } from '../db/existingDatabase'
import { clearRememberedLocations } from '../layout/destinations'
import { clearSessionState } from '../ui/clearSessionState'
import { useLatest } from '../ui/useLatest'
import { SIGN_IN_PATH } from './links'
import {
  accountDeletedHere,
  clearAccountDeletedHere,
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

/** The token last saved for each user, so a token Clerk hands out again is not written again. */
const savedTokens = new Map<string, string>()

/** Saves a session token in that user's database, through a connection of its own, since the
 * gate sits above the session's database. */
function saveSessionTokenFor(userId: string, token: string): void {
  if (savedTokens.get(userId) === token) return
  // A user forgotten or marked is signing out, and a write could recreate the deleted database.
  if (rememberedUser() !== userId || markedForDeletion().includes(userId)) return
  savedTokens.set(userId, token)
  const db = openDatabaseYieldingToDelete(userId)
  saveSessionToken(db, token)
    .catch((error: unknown) => {
      savedTokens.delete(userId)
      // A delete closes this connection on purpose, so a write it cuts off is expected.
      if (error instanceof Dexie.DatabaseClosedError) return
      Sentry.captureException(error)
    })
    .finally(() => db.close())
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

  const remembered = rememberedUser()
  // A user marked for deletion may have finished signing out: only Clerk can tell.
  const offlineUser =
    !isLoaded &&
    remembered &&
    !markedForDeletion().includes(remembered) &&
    (!navigator.onLine || graceOver)
      ? remembered
      : null
  const admittedUser = signedIn && userId ? userId : offlineUser
  // The account whose searches, places, and address this tab can still hold.
  const [lastUser, setLastUser] = useState(rememberedUser)
  const isOtherUser = admittedUser !== null && lastUser !== null && admittedUser !== lastUser
  // A sign-out, or a sign-in after one. The address stays, as a link can have opened it.
  if (!isOtherUser && admittedUser !== lastUser && (admittedUser || isLoaded))
    setLastUser(admittedUser)

  // The gate shows the splash until this has run, so the other account's app is never drawn with
  // what the last one left.
  useLayoutEffect(() => {
    if (!isOtherUser) return
    clearSessionState()
    clearRememberedLocations()
    // The router finds how far a Back went by this index. The rest belongs to the last account.
    const entry = history.state as { idx?: number } | null
    history.replaceState(entry?.idx === undefined ? null : { idx: entry.idx }, '', SIGN_IN_PATH)
    // Must follow the clearing, which a render cannot do, and before the next paint.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setLastUser(admittedUser)
  }, [isOtherUser, admittedUser])

  useEffect(() => {
    if (!isLoaded) return
    // Once Clerk has let go of that user too, the local sign-out has nothing left to cover.
    if (!isSignedIn || userId !== signedOutUser) clearLocalSignOut()
    if (signedIn && userId) {
      rememberUser(userId)
      // Another person may be at the keyboard, and must never see the deleted account's titles.
      const deletedHere = accountDeletedHere()
      if (deletedHere !== null && deletedHere !== userId) clearAccountDeletedHere()
    } else {
      forgetUser()
      clearSessionState()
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

  // Every token is saved as it arrives: Clerk can end a session without warning, and the token is
  // what later shows whether the account was deleted.
  const tokenSourceRef = useLatest<() => Promise<string | null>>(
    signedIn && userId
      ? async () => {
          const token = await getToken()
          if (token) saveSessionTokenFor(userId, token)
          return token
        }
      : async () => null,
  )
  const stableGetToken = useCallback(() => tokenSourceRef.current(), [tokenSourceRef])

  const common = { getToken: stableGetToken, staleSession }
  if (isOtherUser) return { state: 'splash', userId: null, ...common }
  if (signedIn && userId) return { state: 'signedIn', userId, ...common }
  if (sessionActivating && !activationGraceOver) return { state: 'splash', userId: null, ...common }
  if (isLoaded) return { state: 'signIn', userId: null, ...common }
  if (offlineUser) return { state: 'offline', userId: offlineUser, ...common }
  return { state: 'splash', userId: null, ...common }
}
