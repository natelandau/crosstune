const COMBINING_MARKS = /\p{Mn}/gu

const LONG_TEXT = 1_000
const PIECES = /.{1,1000}/gsu

/**
 * Decompose a text. Normalizing sorts a run of marks, which takes the square of its length, so a
 * long text is decomposed in pieces.
 */
function decompose(text: string): string {
  if (text.length <= LONG_TEXT) return text.normalize('NFD')
  return text.replace(PIECES, (piece) => piece.normalize('NFD'))
}

/**
 * The one rule every client uses to decide that two pieces of text are the same, ignoring case,
 * accents, and outer whitespace. It never reads the reader's locale, so every device and the
 * Swift client fold a value to the same key; `fixtures/text/fold.json` pins it. Final sigma
 * becomes plain sigma: engines disagree on where a word ends, and a word's stem must still be found
 * inside a longer word.
 *
 * Ordering is a separate question: lists still sort with a locale collator.
 */
export function foldText(text: string): string {
  // Most marks go before the text is decomposed, which is slow with many. The rest go after it.
  return decompose(text.trim().replace(COMBINING_MARKS, ''))
    .replace(COMBINING_MARKS, '')
    .toLowerCase()
    .replaceAll('\u03c2', '\u03c3')
}

/** True when two values fold to the same key. */
export function sameText(a: string, b: string): boolean {
  return foldText(a) === foldText(b)
}

/** True when the folded needle appears anywhere in the folded haystack. */
export function containsText(haystack: string, needle: string): boolean {
  return foldText(haystack).includes(foldText(needle))
}
