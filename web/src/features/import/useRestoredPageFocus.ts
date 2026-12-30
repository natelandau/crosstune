import { useLayoutEffect, useRef, type RefObject } from 'react'
import { restoreFocusIfLost } from '../../ui/paneFocus'

/**
 * Give the focus back to the import's page when the button that had it leaves. Put the returned
 * ref on an element of the page.
 *
 * @param changed - The value whose change can take the button away.
 */
export function useRestoredPageFocus(changed: unknown): RefObject<HTMLDivElement | null> {
  const content = useRef<HTMLDivElement>(null)
  // Try Again leaves the page as it is pressed, with the focus on it.
  useLayoutEffect(() => {
    restoreFocusIfLost(() =>
      content.current?.closest<HTMLElement>('[data-pane-focus]')?.focus({ preventScroll: true }),
    )
  }, [changed])
  return content
}
