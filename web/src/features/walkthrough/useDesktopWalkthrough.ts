import { useMediaQuery } from '../../platform/mediaQuery'
import { WALKTHROUGH_DESKTOP_MIN_PX } from '../../theme/shape'

const DESKTOP_QUERY = `(min-width: ${WALKTHROUGH_DESKTOP_MIN_PX.width}px) and (min-height: ${WALKTHROUGH_DESKTOP_MIN_PX.height}px)`

/**
 * Report whether the window has room for the walkthrough's desktop layout, a dialog card over
 * the app, tracked live so the walkthrough switches layouts on the same page.
 */
export function useDesktopWalkthrough(): boolean {
  return useMediaQuery(DESKTOP_QUERY)
}

/** The walkthrough's two layouts: the whole window on a phone, a dialog card on a desktop window. */
export type WalkthroughLayout = 'phone' | 'desktop'
