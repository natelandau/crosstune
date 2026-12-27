const MARKER = String.raw`(?:[-*•◦▪]|\d+[.)]|#\d+|\[[ xX]\]|[☐☑✓✔])`

const ONLY_A_MARKER = new RegExp(`^${MARKER}$`)

/** True when the text is one list marker, such as `-`, `1.`, or `[x]`. */
export function isMarker(text: string): boolean {
  return ONLY_A_MARKER.test(text)
}

/**
 * The length of the list markers that start the text, with the whitespace after them. A marker
 * counts only before whitespace or the end, so "1952 Waltz" and "-Sally" keep their text.
 */
export function leadingMarkersLength(text: string): number {
  const marker = new RegExp(String.raw`${MARKER}(?:\s+|$)`, 'y')
  let length = 0
  while (marker.test(text)) length = marker.lastIndex
  return length
}
