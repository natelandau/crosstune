import { formatCount } from '../../text/format'

/** The full player's own copy, which the phone bar shares for where the queue is. */

export const OPEN_RECORDING_PAGE = 'Open Recording'
/** The chevron that lowers the full player back into the bar, leaving playback as it is. */
export const HIDE_PLAYER = 'Hide Player'
/** The panel's button that hides it, leaving playback as it is. */
export const HIDE_NOW_PLAYING = 'Hide Now Playing'

/** `Thursday jam · 3 of 14`, the list or tune that plays and where in it. */
export function QUEUE_PLACE(name: string, position: number, count: number): string {
  return `${name}${QUEUE_POSITION(position, count)}`
}

/** ` · 3 of 14`, where the queue is, after the list or tune's name. */
export function QUEUE_POSITION(position: number, count: number): string {
  return ` · ${formatCount(position)} of ${formatCount(count)}`
}

export const UP_NEXT = 'Up Next'
export const NOW_PLAYING = 'Now Playing'

/** `Old Joe Clark, Now Playing panel`, the accessible name of the dock's title on wide. */
export function NOW_PLAYING_PANEL_LABEL(title: string): string {
  return `${title}, ${NOW_PLAYING} panel`
}
export const REMOVE_FROM_LIST = 'Remove from List'
