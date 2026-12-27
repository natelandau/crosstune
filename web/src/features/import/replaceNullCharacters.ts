/**
 * Replace each U+0000, which the server cannot store. Call it where a text enters the import, so
 * no reader has to.
 */
export function replaceNullCharacters(text: string): string {
  return text.replaceAll('\0', '\ufffd')
}
