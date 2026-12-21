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

// The widest screen on which a long archived title beside its chip, the longest key, and Play
// still breaks mid-word at the Regular text size.
const NARROW_SCREEN_QUERY = '(max-width: 360px)'

/** Whether the screen is as narrow as the smallest phones, so a row can move parts under its title. */
export function useNarrowScreen(): boolean {
  return useMediaQuery(NARROW_SCREEN_QUERY)
}
