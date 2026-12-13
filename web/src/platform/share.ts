/** Whether this browser has a system share sheet, so a Share action can be offered. */
export function canShare(): boolean {
  return typeof navigator.share === 'function'
}

/** Whether a share failed only because the person closed the share sheet, which is a choice. */
export function isShareCancelled(cause: unknown): boolean {
  return cause instanceof DOMException && cause.name === 'AbortError'
}

/**
 * Opens the system share sheet for `data`. Closing the sheet resolves like a share; any other
 * failure rejects. The browser opens the sheet only during the person's tap.
 */
export async function shareUnlessCancelled(data: ShareData): Promise<void> {
  try {
    await navigator.share(data)
  } catch (caught) {
    if (!isShareCancelled(caught)) throw caught
  }
}
