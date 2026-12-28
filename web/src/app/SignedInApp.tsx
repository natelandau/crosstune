import { useAuthSession } from '../auth/AuthContext'
import { AppData } from './AppData'
import { createAppRouter, type AppRouter } from './router'

let current: { userId: string; router: AppRouter } | undefined

/**
 * The router of an account, kept for the page's life. Another account gets a new one, which reads
 * the address again, as the gate can have changed it.
 */
function routerFor(userId: string): AppRouter {
  if (current?.userId !== userId) {
    current?.router.dispose()
    current = { userId, router: createAppRouter() }
  }
  return current.router
}

/**
 * The app behind the sign-in gate, on one browser router for each account. A browser router
 * runs its redirects as soon as it exists, so one made before sign-in would move the address
 * off the sign-up path before AuthGate reads it.
 */
export function SignedInApp() {
  const { userId } = useAuthSession()
  return <AppData router={routerFor(userId)} />
}
