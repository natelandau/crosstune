import type { ConfirmQuestion } from '../../ui/confirmQuestion'
import { REMOVE_FROM_TUNE } from '../recording/recordingPageCopy'

export const ADD_RECORDING = 'Add Recording'

/** The start card an empty Recordings section shows in place of its rows. */
export const FIRST_RECORDING_TITLE = 'Add the first recording'
export const FIRST_RECORDING_HINT = 'Record it, add one you have, or find one online.'
export const RECORD = 'Record'
export const SEARCH_ONLINE = 'Search Online'
/** A recording or link row's Remove, which asks first with `removeRowQuestion`. */
export const REMOVE = 'Remove'
/** The confirm button of a link row's Remove, which deletes the link. */
export const REMOVE_LINK = 'Remove Link'
export const COPY_LINK = 'Copy Link'
/** The toast that confirms Copy Link. */
export const LINK_COPIED = 'Link Copied'
export { PASTE_LINK } from '../links/pasteLinkCopy'

/**
 * What Remove on a row of tune `tuneTitle` asks. A link is deleted everywhere; a recording only
 * leaves the tune.
 */
export function removeRowQuestion(kind: 'recording' | 'link', tuneTitle: string): ConfirmQuestion {
  return kind === 'link'
    ? {
        title: `Remove this link from "${tuneTitle}"?`,
        message: 'It is removed from every device.',
        action: REMOVE_LINK,
      }
    : {
        title: `Remove this recording from "${tuneTitle}"?`,
        message: 'It stays in Recordings.',
        action: REMOVE_FROM_TUNE,
      }
}

/** The playing row's time, counting up: 1:12 of 3:04. */
export const playingTime = (elapsed: string, length: string) => `${elapsed} of ${length}`
