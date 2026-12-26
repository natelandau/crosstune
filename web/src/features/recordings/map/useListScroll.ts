import { useCallback, useEffect, useLayoutEffect, useRef, type RefObject } from 'react'

/**
 * Opens a place at the top of the column that it shares with the list, and puts the list back
 * where it was once the place, or a map in the list's own column, goes. Returns a call that has
 * the list come back at its top instead, for when it comes back with other rows.
 */
export function useListScroll(
  scroller: RefObject<HTMLElement | null> | undefined,
  { isListShown, isPlaceShown }: { isListShown: boolean; isPlaceShown: boolean },
): () => void {
  const listOffset = useRef(0)
  const keepsOffset = useRef(true)
  useLayoutEffect(() => {
    const isInView = isListShown && !isPlaceShown
    const comesBack = isInView && !keepsOffset.current
    keepsOffset.current = isInView
    if (isPlaceShown) scroller?.current?.scrollTo(0, 0)
    else if (comesBack) scroller?.current?.scrollTo(0, listOffset.current)
  }, [scroller, isListShown, isPlaceShown])

  // After layout effects, since the column's element is not there yet in a child's first one.
  useEffect(() => {
    const column = scroller?.current
    if (!column) return
    const keepOffset = () => {
      if (keepsOffset.current) listOffset.current = column.scrollTop
    }
    column.addEventListener('scroll', keepOffset)
    return () => column.removeEventListener('scroll', keepOffset)
  }, [scroller])

  return useCallback(() => {
    listOffset.current = 0
  }, [])
}
