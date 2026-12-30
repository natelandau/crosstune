const WHITESPACE = /^\s$/
const LETTER_OR_NUMBER = /[\p{L}\p{N}]/u
const WORD_CHARACTER = /[\p{L}\p{N}\p{M}]/u

/** The hyphen is last, so the string can also stand inside a regular expression's `[...]`. */
export const SEPARATOR_CHARACTERS = '|,;:/–—·•&+-'
const SEPARATORS: ReadonlySet<string> = new Set(SEPARATOR_CHARACTERS)

const CLOSING_BRACKETS: Readonly<Record<string, string>> = { '(': ')', '[': ']' }
const OPENING_BRACKETS: Readonly<Record<string, string>> = { ')': '(', ']': '[' }

export function isWhitespace(character: string | undefined): boolean {
  return character !== undefined && WHITESPACE.test(character)
}

export function isWordCharacter(character: string | undefined): boolean {
  return character !== undefined && WORD_CHARACTER.test(character)
}

export function isSeparator(character: string | undefined): boolean {
  return character !== undefined && SEPARATORS.has(character)
}

export function isWhitespaceOrSeparator(character: string | undefined): boolean {
  return isSeparator(character) || isWhitespace(character)
}

export function hasLetterOrNumber(text: string): boolean {
  return LETTER_OR_NUMBER.test(text)
}

export function hasWordCharacter(text: string): boolean {
  return WORD_CHARACTER.test(text)
}

/** Lowercase only A to Z, so no letter of another script ever equals one of these. */
export function lowerAscii(text: string): string {
  return text.replace(/[A-Z]+/g, (letters) => letters.toLowerCase())
}

/** Fold a phrase for comparison: A to Z in lowercase, and each run of whitespace as one space. */
export function foldPhrase(text: string): string {
  return lowerAscii(text.trim().replace(/\s+/g, ' '))
}

/** The first index at or after `from` that holds neither whitespace nor a separator. */
export function skipWhitespaceAndSeparators(text: string, from: number): number {
  let index = from
  while (index < text.length && isWhitespaceOrSeparator(text[index])) index += 1
  return index
}

export function trimEndWhitespaceAndSeparators(text: string): string {
  let end = text.length
  while (end > 0 && isWhitespaceOrSeparator(text[end - 1])) end -= 1
  return text.slice(0, end)
}

export function trimWhitespaceAndSeparators(text: string): string {
  const trimmed = trimEndWhitespaceAndSeparators(text)
  return trimmed.slice(skipWhitespaceAndSeparators(trimmed, 0))
}

/**
 * The index of the bracket that opens the `)` or `]` at the end of the text, or -1 when the text
 * does not end with one or nothing opens it.
 */
export function openingOfLastBracket(text: string): number {
  const closing = text.at(-1) ?? ''
  const opening = OPENING_BRACKETS[closing]
  if (opening === undefined) return -1
  let depth = 0
  for (let index = text.length - 1; index >= 0; index -= 1) {
    if (text[index] === closing) depth += 1
    else if (text[index] === opening) depth -= 1
    if (depth === 0) return index
  }
  return -1
}

/** The index of the bracket that closes the `(` or `[` at `from`, or -1 when there is none. */
export function closingOfBracketAt(text: string, from: number): number {
  const opening = text[from] ?? ''
  const closing = CLOSING_BRACKETS[opening]
  if (closing === undefined) return -1
  let depth = 0
  for (let index = from; index < text.length; index += 1) {
    if (text[index] === opening) depth += 1
    else if (text[index] === closing) depth -= 1
    if (depth === 0) return index
  }
  return -1
}

export interface LastWord {
  start: number
  word: string
}

/** The last `count` words between whitespace, the last one first. */
export function lastWords(text: string, count: number): LastWord[] {
  const words: LastWord[] = []
  let end = text.length
  while (words.length < count) {
    while (end > 0 && isWhitespace(text[end - 1])) end -= 1
    if (end === 0) break
    let start = end
    while (start > 0 && !isWhitespace(text[start - 1])) start -= 1
    words.push({ start, word: text.slice(start, end) })
    end = start
  }
  return words
}

/** True for a text over the limit, in code points, as the API counts them. */
export function isTooLong(text: string, limit: number): boolean {
  // A text never has more code points than UTF-16 units.
  return text.length > limit && Array.from(text).length > limit
}
