import { useEffect, useMemo, useState, useSyncExternalStore, type ReactNode } from 'react'
import { Splash } from '../../app/Splash'
import { useAuthSession } from '../../auth/AuthContext'
import { AppMotion } from '../../theme/motion'
import { FirstRunContext } from '../../ui/firstRunSignal'
import { useCatalogHold } from './NewAccountProvider'
import { isWalkthroughPending, subscribeWalkthroughPending } from './pendingWalkthrough'
import type { Walkthrough as WalkthroughComponent } from './Walkthrough'

type WalkthroughLoad =
  | { status: 'idle' }
  | { status: 'loaded'; Walkthrough: typeof WalkthroughComponent }
  | { status: 'failed' }

// Only a new account sees the walkthrough, so its drawings stay out of the main bundle. The
// loaded component renders directly: a `lazy` one would suspend on its first render and show
// the catalog alone until React reveals it.
let walkthroughLoad: WalkthroughLoad = { status: 'idle' }
const loadWalkthrough = () =>
  import('./Walkthrough').then(
    (module): WalkthroughLoad => {
      walkthroughLoad = { status: 'loaded', Walkthrough: module.Walkthrough }
      return walkthroughLoad
    },
    (error: unknown) => {
      walkthroughLoad = { status: 'failed' }
      throw error
    },
  )

/** Keep a new account on the splash screen until the API answers, then show its walkthrough. */
export function WalkthroughGate({ children }: { children: ReactNode }) {
  const { userId } = useAuthSession()
  const held = useCatalogHold()
  const pending = useSyncExternalStore(subscribeWalkthroughPending, () =>
    isWalkthroughPending(userId),
  )
  const [load, setLoad] = useState(walkthroughLoad)
  const [catalogShown, setCatalogShown] = useState(false)
  // A walkthrough whose code failed to load never shows, so the screens under it must not wait
  // for it to close.
  const walkthroughOpen = pending && load.status !== 'failed'
  const firstRunSignal = useMemo(() => ({ walkthroughOpen }), [walkthroughOpen])
  const loadNeeded = (held || pending) && load.status === 'idle'

  useEffect(() => {
    if (!loadNeeded) return
    loadWalkthrough().then(setLoad, (error: unknown) => {
      // No error boundary sits above the gate, so a failed load opens the catalog without the
      // walkthrough. It stays pending, so the next page load shows it.
      console.warn('walkthrough: could not load its code; expected the chunk to import', error)
      setLoad({ status: 'failed' })
    })
  }, [loadNeeded])

  // A walkthrough pending as the hold ends keeps the splash until its code arrives, so the
  // catalog never shows under it first. Once the catalog shows, it stays mounted.
  if (held || (pending && load.status === 'idle' && !catalogShown)) return <Splash />
  if (!catalogShown) setCatalogShown(true)
  return (
    <FirstRunContext.Provider value={firstRunSignal}>
      {children}
      {/* Outside the app shell, so it brings its own motion settings. */}
      {pending && load.status === 'loaded' && (
        <AppMotion>
          <load.Walkthrough userId={userId} />
        </AppMotion>
      )}
    </FirstRunContext.Provider>
  )
}
