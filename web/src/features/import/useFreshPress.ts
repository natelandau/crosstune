import { useLayoutEffect, useRef } from 'react'

/**
 * Tell whether a press started after the page last changed. A sheet's primary keeps its place
 * from page to page, so the second click of a double click lands on the next page's primary.
 */
export function useFreshPress(page: string): () => boolean {
  const isFresh = useRef(false)
  useLayoutEffect(() => {
    isFresh.current = false
    const refresh = (event: MouseEvent | KeyboardEvent) => {
      if (event instanceof KeyboardEvent ? !event.repeat : event.detail <= 1) isFresh.current = true
    }
    document.addEventListener('click', refresh, true)
    document.addEventListener('keydown', refresh, true)
    return () => {
      document.removeEventListener('click', refresh, true)
      document.removeEventListener('keydown', refresh, true)
    }
  }, [page])
  return () => isFresh.current
}
