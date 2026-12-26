import { useEffect } from 'react'
import { Outlet, useLocation, useMatches } from 'react-router'
import { useAnalytics } from '../usage/AnalyticsProvider'
import { screenFor } from '../usage/screens'
import { useBackHistory } from '../layout/backHistory'
import { destinationOf, rememberLocation } from '../layout/destinations'
import { isNotFound } from './notFound'

/**
 * Root layout: records where each destination last was, so switching back returns there, and
 * what each history entry was pushed from, so a back link can tell history back from a push.
 */
export function DestinationTracker() {
  const { pathname, search } = useLocation()
  const notFound = useMatches().some((match) => isNotFound(match.handle))
  const analytics = useAnalytics()
  useBackHistory()
  const screen = screenFor(pathname, notFound, search)
  // Never the search itself, so a search or filter change is not a new screen view.
  useEffect(() => {
    if (screen) analytics.screen(screen)
  }, [pathname, screen, analytics])
  useEffect(() => {
    const destination = destinationOf(pathname)
    if (destination && !notFound) rememberLocation(destination, pathname + search)
  }, [pathname, search, notFound])
  return <Outlet />
}
