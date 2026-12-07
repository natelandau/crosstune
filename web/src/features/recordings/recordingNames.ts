import { CLOSE_PLAYER, PAUSE } from '../player/transportCopy'

/**
 * The action labels and names a recording's controls carry wherever they show: its play control, and
 * the tune line and Go to tune action that open its tune.
 */

export const PLAY = 'Play'
export const DOWNLOAD = 'Download'
export const GO_TO_TUNE = 'Go to Tune'

export function playName(title: string): string {
  return `${PLAY} ${title}`
}

/** `Pause Soldier's Joy`, the control on the tune a playing list is on. */
export function pauseName(title: string): string {
  return `${PAUSE} ${title}`
}

export function downloadName(title: string): string {
  return `${DOWNLOAD} ${title}`
}

export function downloadingName(title: string): string {
  return `Downloading ${title}`
}

export function closeRecordingName(title: string): string {
  return `${CLOSE_PLAYER} ${title}`
}

/** The name of a recording row's slot control, which plays, stops, or downloads `title`. */
export function slotName(control: 'play' | 'close' | 'download', title: string): string {
  return control === 'close'
    ? closeRecordingName(title)
    : control === 'play'
      ? playName(title)
      : downloadName(title)
}

export function openTuneName(title: string): string {
  return `Open ${title}`
}

/** What a screen reader says of a row whose recording the plan does not play. */
export const LOCKED = 'Locked'

export const RETRY = 'Retry'

/** The name of a stuck recording's Retry, which says which of its steps it retries. */
export function retryName(kind: 'upload' | 'transcode', title: string): string {
  return kind === 'upload' ? `${RETRY} uploading ${title}` : `${RETRY} ${title}`
}
