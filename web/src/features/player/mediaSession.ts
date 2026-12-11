/** The device's lock-screen and media-key controls, or undefined where the browser has none. */
export function deviceMediaSession(): MediaSession | undefined {
  return typeof navigator !== 'undefined' && 'mediaSession' in navigator
    ? navigator.mediaSession
    : undefined
}

/** Registers or clears `action`. Not every browser supports every action, and one that does not
 * know `action` throws TypeError; the control then just does not appear. */
export function setActionHandler(
  session: MediaSession,
  action: MediaSessionAction,
  handler: MediaSessionActionHandler | null,
): void {
  try {
    session.setActionHandler(action, handler)
  } catch (error) {
    if (!(error instanceof TypeError)) throw error
  }
}
