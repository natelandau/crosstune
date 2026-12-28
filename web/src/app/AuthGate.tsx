import { useUser } from '@clerk/react'
import { useMemo, useState, useSyncExternalStore, type ReactNode } from 'react'
import { AuthProvider } from '../auth/AuthContext'
import { accountDeletedHere, subscribeAccountDeletedHere } from '../auth/session'
import { AccountDeletedScreen } from '../features/account/AccountDeletedScreen'
import { useAuthGate, type AuthGateResult } from '../auth/useAuthGate'
import { SIGN_UP_PATH } from '../auth/links'
import { AppMotion } from '../theme/motion'
import { ConfirmProvider } from '../ui/Confirm'
import { SignIn } from './SignIn'
import { SignUp } from './SignUp'
import { Splash } from './Splash'
import { useSplashHold } from './useSplashHold'

/** The sign-in gate, which makes its decisions through `useAuthGate`. */
export function AuthGate({ children }: { children: ReactNode }) {
  const { state, userId, getToken, staleSession } = useAuthGate()
  const { user } = useUser()
  const name = user?.fullName ?? null
  // Held as a number so a fresh Date for the same moment keeps the session unchanged.
  const createdAtMs = user?.createdAt?.getTime() ?? null
  const offline = state === 'offline'
  // Only for the signed-out screens. The signed-in app starts at once and holds the splash itself.
  const splashHeld = useSplashHold(state === 'splash')
  const deletedHere = useSyncExternalStore(subscribeAccountDeletedHere, accountDeletedHere)
  // Closing keeps everything and the mark, so the sign-in screen can lead back to it; only a
  // reload opens it here again.
  const [closedFor, setClosedFor] = useState<string | null>(null)
  // Held across renders, so the app under it re-renders only when the session changes.
  const session = useMemo(
    () =>
      userId
        ? {
            userId,
            getToken,
            offline,
            name,
            createdAt: createdAtMs === null ? null : new Date(createdAtMs),
          }
        : null,
    [userId, getToken, offline, name, createdAtMs],
  )
  if ((state === 'signedIn' || offline) && session) {
    // Clerk can load with another account than the remembered one that was admitted offline. The app
    // then starts anew, so nothing that one person gave reaches the account of the other.
    return (
      <AuthProvider key={session.userId} value={session}>
        {children}
      </AuthProvider>
    )
  }
  // The signed-in app brings its own providers; the screens before it ask before deleting too.
  return (
    <AppMotion>
      <ConfirmProvider>
        <SignedOutScreen
          state={splashHeld ? 'splash' : state}
          deletedHere={closedFor === deletedHere ? null : deletedHere}
          staleSession={staleSession}
          onCloseDeleted={() => setClosedFor(deletedHere)}
        />
      </ConfirmProvider>
    </AppMotion>
  )
}

function SignedOutScreen({
  state,
  deletedHere,
  staleSession,
  onCloseDeleted,
}: {
  state: AuthGateResult['state']
  deletedHere: string | null
  staleSession: boolean
  onCloseDeleted: () => void
}) {
  if (state === 'signIn' && deletedHere) {
    return (
      <AccountDeletedScreen
        key={deletedHere}
        userId={deletedHere}
        showTitles
        onClose={onCloseDeleted}
      />
    )
  }
  if (state === 'signIn') {
    // Clerk's footer links leave by a full page load, so the address read here stays current.
    return location.pathname.replace(/\/$/, '') === SIGN_UP_PATH ? (
      <SignUp staleSession={staleSession} />
    ) : (
      <SignIn staleSession={staleSession} />
    )
  }
  return <Splash />
}
