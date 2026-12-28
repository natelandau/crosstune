// With the `u` flag, a surrogate that has its partner is part of one character and does not match.
const UNSTORABLE = /[\0\p{Surrogate}]/gu

/**
 * Replace what the server cannot store: each U+0000, and each surrogate with no partner. Call it
 * where a text enters the import, so no reader has to.
 */
export function replaceUnstorableCharacters(text: string): string {
  return text.replace(UNSTORABLE, '\ufffd')
}
