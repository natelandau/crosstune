import { isWhitespace, isWordCharacter } from './characters'
import type { LineCharacter } from './lineCharacters'

// Longer marks come first, so "**" is never read as two "*".
const MARKS = ['**', '__', '~~', '*', '_', '`']

/** Remove each pair of Markdown marks and keep the text between them. */
export function removeMarks(line: readonly LineCharacter[]): LineCharacter[] {
  let characters = [...line]
  for (const mark of MARKS) {
    const first = mark.charAt(0)
    if (characters.some(({ character }) => character === first)) {
      characters = removePairs(characters, first, mark.length)
    }
  }
  return characters
}

/**
 * Remove the pairs of one mark, the leftmost opening mark first, each with its nearest closing
 * mark. Removing a pair never makes a new mark to the left of the opening one or between it and
 * the closing one, so both searches only move forward and the time grows with the line's length.
 */
function removePairs(
  line: readonly LineCharacter[],
  markCharacter: string,
  markLength: number,
): LineCharacter[] {
  // Links between the characters that are left. Index 0 and the last index are the line's ends.
  const last = line.length + 1
  const next = Array.from({ length: last + 1 }, (_, index) => index + 1)
  const previous = Array.from({ length: last + 1 }, (_, index) => index - 1)
  const removed = new Set<number>()
  const after = (index: number) => next[index] ?? last
  const before = (index: number) => previous[index] ?? 0
  const characterAt = (index: number) => line[index - 1]?.character

  /** The index after the mark that starts at `index`, or null when no mark does. */
  const markEnd = (index: number): number | null => {
    let end = index
    for (let count = 0; count < markLength; count += 1) {
      if (characterAt(end) !== markCharacter) return null
      end = after(end)
    }
    return end
  }
  const removeMark = (start: number, end: number) => {
    for (let index = start; index !== end; index = after(index)) removed.add(index)
    const left = before(start)
    next[left] = end
    previous[end] = left
  }
  const isContent = (index: number) =>
    isWordCharacter(characterAt(index)) || Boolean(line[index - 1]?.address)

  let opening = after(0)
  let closing = opening
  let content = opening
  while (opening < last) {
    const textStart = markEnd(opening)
    const opens =
      textStart !== null &&
      !isWordCharacter(characterAt(before(opening))) &&
      !isWhitespace(characterAt(textStart))
    if (!opens) {
      opening = after(opening)
      continue
    }

    content = Math.max(content, textStart)
    while (content < last && !isContent(content)) content = after(content)
    closing = Math.max(closing, content)
    let closingEnd: number | null = null
    while (closing < last) {
      closingEnd = markEnd(closing)
      const closes =
        closingEnd !== null &&
        !isWhitespace(characterAt(before(closing))) &&
        !isWordCharacter(characterAt(closingEnd))
      if (closes) break
      closingEnd = null
      closing = after(closing)
    }
    // Any closing mark for a later opening mark would also close this one.
    if (closingEnd === null) break

    removeMark(closing, closingEnd)
    removeMark(opening, textStart)
    closing = closingEnd
    opening = textStart
  }

  return line.filter((_, index) => !removed.has(index + 1))
}
