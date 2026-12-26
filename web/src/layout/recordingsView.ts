import { useCallback } from 'react'
import { useLocation, useNavigate } from 'react-router'
import { destinationOf } from './destinations'
import { useLatest } from '../ui/useLatest'

/** How the Recordings screen shows its recordings. */
export type RecordingsView = 'list' | 'map'

const PARAM = 'view'

/** The view an address's search asks for. */
export function recordingsViewOf(search: string): RecordingsView {
  return new URLSearchParams(search).get(PARAM) === 'map' ? 'map' : 'list'
}

/** `path`, with or without a search of its own, showing `view`. */
export function withRecordingsView(path: string, view: RecordingsView): string {
  const [pathname = '', search] = path.split('?')
  const params = new URLSearchParams(search)
  if (view === 'map') params.set(PARAM, view)
  else params.delete(PARAM)
  const query = params.toString()
  return query ? `${pathname}?${query}` : pathname
}

/**
 * `path`, keeping the view that the present address's `search` asks for when `path` is a
 * Recordings address, so the way back from it matches the address left behind.
 */
export function keepRecordingsView(path: string, search: string): string {
  return destinationOf(path) === 'recordings'
    ? withRecordingsView(path, recordingsViewOf(search))
    : path
}

/** The view the address shows, and the function that changes it without a new history entry. */
export function useRecordingsView(): [RecordingsView, (next: RecordingsView) => void] {
  const navigate = useNavigate()
  const location = useLocation()
  const locationRef = useLatest(location)
  const setView = useCallback(
    (next: RecordingsView) => {
      const { pathname, search, state } = locationRef.current
      void navigate(withRecordingsView(pathname + search, next), { replace: true, state })
    },
    [navigate, locationRef],
  )
  return [recordingsViewOf(location.search), setView]
}
