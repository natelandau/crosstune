import { useSyncExternalStore } from 'react'
import { useMediaQuery } from './mediaQuery'

export type Frame = 'phone' | 'split' | 'wide'

// A short window stays a phone frame: a landscape phone is wide but has no room for panes.
const SPLIT_QUERY = '(min-width: 768px) and (min-height: 600px)'
const WIDE_QUERY = '(min-width: 1100px) and (min-height: 600px)'

export function useFrame(): Frame {
  const wide = useMediaQuery(WIDE_QUERY)
  const split = useMediaQuery(SPLIT_QUERY)
  if (wide) return 'wide'
  return split ? 'split' : 'phone'
}

// Wider than any upright phone, so a keyboard that shortens the window of one never matches.
const SIDEWAYS_QUERY = '(orientation: landscape) and (min-width: 560px) and (max-height: 599.98px)'

// Safari before 16.4 has none.
const screenOrientation = () => window.screen.orientation as ScreenOrientation | undefined

function subscribeScreenOrientation(onChange: () => void): () => void {
  const orientation = screenOrientation()
  orientation?.addEventListener('change', onChange)
  return () => orientation?.removeEventListener('change', onChange)
}

/**
 * Whether a phone frame is short and wide, as on a phone held sideways, so a screen can put two
 * columns side by side where a map or a panel under its controls would have no height left.
 */
export function useIsSideways(): boolean {
  const isShortAndWide = useMediaQuery(SIDEWAYS_QUERY)
  // A keyboard can make an upright tablet's window short and wide too. The device itself knows.
  const isUpright = useSyncExternalStore(
    subscribeScreenOrientation,
    () => screenOrientation()?.type.startsWith('portrait') ?? false,
  )
  return isShortAndWide && !isUpright
}

// The widest screen on which a long archived title beside its chip, the longest key, and Play
// still breaks mid-word at the Regular text size.
const NARROW_SCREEN_QUERY = '(max-width: 360px)'

/** Whether the screen is as narrow as the smallest phones, so a row can move parts under its title. */
export function useNarrowScreen(): boolean {
  return useMediaQuery(NARROW_SCREEN_QUERY)
}
