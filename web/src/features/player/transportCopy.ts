/** The player's transport labels, shared by every screen that drives the one engine. */

export const CLOSE_PLAYER = 'Close Player'
export const PLAY = 'Play'
export const PAUSE = 'Pause'
/** In place of Pause for a link that plays in an embed, which the player can only unload. */
export const STOP = 'Stop'
export const PITCH_UNAVAILABLE = "Pitch shift isn't available here"

/** `Repeat B part`, what selecting a loop does. */
export function REPEAT_LOOP(name: string): string {
  return `Repeat ${name}`
}

/** `Repeating B part`, the line above the transport while a loop repeats. */
export function REPEATING(name: string): string {
  return `Repeating ${name}`
}

/** `Stop repeating and play the whole recording`, the button that ends a loop. */
export const STOP_REPEATING = 'Stop repeating and play the whole recording'

/**
 * `Stopped repeating B part`, announced when a mark, the Repeating line's button, or Escape stops
 * the loop, since the line it was read from goes away.
 */
export function STOPPED_REPEATING(name: string): string {
  return `Stopped repeating ${name}`
}

/** `Stop repeating B part`, the accessible name of a loop mark while it repeats. */
export function STOP_REPEATING_MARK(name: string): string {
  return `Stop repeating ${name}`
}

export function OPEN_RECORDING(title: string): string {
  return `Open ${title}`
}

/** `Jam recording progress`, the name of the line that shows and moves the place. */
export function PROGRESS(title: string): string {
  return `${title} progress`
}
