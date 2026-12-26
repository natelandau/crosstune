import type { MouseEvent } from 'react'

/** Whether a click on a link opens it in place, rather than in a new tab or window. */
export function isPlainClick(event: MouseEvent): boolean {
  const isModified = event.metaKey || event.ctrlKey || event.shiftKey || event.altKey
  return !event.defaultPrevented && event.button === 0 && !isModified
}
