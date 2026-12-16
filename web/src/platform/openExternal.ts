/** Opens an outside page in a new tab that gets neither a handle back to this one nor a referrer. */
export function openExternal(url: string): void {
  window.open(url, '_blank', 'noopener,noreferrer')
}

/** Only a page, never a script or a local scheme, may be opened from a stored URL. */
export function isWebUrl(value: string): boolean {
  try {
    const { protocol } = new URL(value)
    return protocol === 'http:' || protocol === 'https:'
  } catch {
    return false
  }
}
