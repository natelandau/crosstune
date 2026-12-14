import { Pin } from 'lucide-react'
import type { RowAction } from '../../ui/rowTypes'

export const PLAY_FIRST_IN_LISTS = 'Play First in Lists'
/** The swipe and hover action that pins a row; the same pin as Play First in Lists. */
export const PLAY_FIRST = 'Play First'
export const PLAYS_FIRST = 'Plays first in lists'

/**
 * The row action that pins a recording or link as what lists play first. The pinned one offers
 * none: the musician moves the pin by pinning another. A menu names where the pin plays first;
 * a swipe or hover button, with less room, takes `PLAY_FIRST`.
 */
export function pinRowAction(
  onPress: () => void,
  label: typeof PLAY_FIRST_IN_LISTS | typeof PLAY_FIRST = PLAY_FIRST_IN_LISTS,
): RowAction {
  return { label, short: PLAY_FIRST, icon: Pin, tone: 'neutral', onPress }
}
