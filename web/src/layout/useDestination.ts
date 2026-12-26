import { useCallback, useContext } from 'react'
import { useLocation, useNavigate } from 'react-router'
import { AppRouterContext, latestLocation } from './appRouterContext'
import { keepRecordingsView } from './recordingsView'
import { DESTINATIONS, destinationOf, rememberedLocation, type Destination } from './destinations'

const ROOTS = Object.fromEntries(DESTINATIONS.map((d) => [d.id, d.root])) as Record<
  Destination,
  string
>

/**
 * The destination the current location belongs to, and the two ways to switch. `current` is
 * null for paths outside every destination, such as `/gallery`, where no destination reads as current.
 */
export function useDestination(): {
  current: Destination | null
  go: (to: Destination) => void
  root: (to: Destination) => void
} {
  const { pathname, search } = useLocation()
  const navigate = useNavigate()
  const router = useContext(AppRouterContext)
  const current = destinationOf(pathname)

  // Choosing the present destination again keeps the view that its address holds.
  const rootPath = useCallback(
    (to: Destination) => {
      // The router commits a navigation in a transition, so the screen can still show the old
      // destination after a tap. A second tap must answer to where the router is going, not to
      // the screen, or a double tap reopens the remembered page instead of the root. Reading the
      // router, rather than navigating with flushSync, keeps the page transition.
      const latest = router ? latestLocation(router) : { pathname, search }
      const isHere = destinationOf(latest.pathname) === to
      return { isHere, path: isHere ? keepRecordingsView(ROOTS[to], latest.search) : ROOTS[to] }
    },
    [router, pathname, search],
  )
  const root = useCallback(
    (to: Destination) => void navigate(rootPath(to).path),
    [navigate, rootPath],
  )
  const go = useCallback(
    (to: Destination) => {
      const { isHere, path } = rootPath(to)
      void navigate(isHere ? path : (rememberedLocation(to) ?? path))
    },
    [navigate, rootPath],
  )
  return { current, go, root }
}
