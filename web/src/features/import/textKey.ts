/**
 * What tells one text from another in an import. The style of line ends, white space at line
 * ends, and empty lines around the text change nothing in it, so they are not in the key.
 */
export function textKey(text: string): string {
  const lines = text.split(/\r\n|\r|\n/).map((line) => line.trimEnd())
  const isFilled = (line: string) => line !== ''
  const first = lines.findIndex(isFilled)
  return first < 0 ? '' : lines.slice(first, lines.findLastIndex(isFilled) + 1).join('\n')
}
