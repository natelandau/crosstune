import type { Mode } from '../../../api/vocabulary'
import {
  closingOfBracketAt,
  hasLetterOrNumber,
  isSeparator,
  isWhitespace,
  lastWords,
  lowerAscii,
  openingOfLastBracket,
  skipWhitespaceAndSeparators,
  trimEndWhitespaceAndSeparators,
} from './characters'
import { endOfKeyAt, keyAtEnd, wholeKey, type KeyAndModes } from './keys'
import {
  GAP_IN_BRACKETS,
  endOfTuningLettersAt,
  removeTuningName,
  wholeTuning,
  wholeTuningLetters,
} from './tunings'

export interface TitleWithEndings {
  title: string
  key: string | null
  modes: Mode[]
  tuning: string | null
}

/** What an ending says. At least one of the two is set. */
interface EndingValues {
  key: KeyAndModes | null
  tuning: string | null
}

interface Ending extends EndingValues {
  start: number
  /** The ending is a tuning's letters alone, so a name of that tuning can stand before it. */
  isTuningLetters: boolean
}

// Directly after one of these words, a key or a tuning is part of the title: "Waltz in A".
const WORDS_THAT_KEEP_AN_ENDING: ReadonlySet<string> = new Set(
  (
    'an the my i and or & + as at en for from in of to with ' +
    'chord class exhibit grade key letter model no no. number part plan section side string type ' +
    'version vitamin mr mr. mrs mrs. ms ms. cross double drop open standard'
  ).split(' '),
)

// "A AEAE" is a key and a tuning, so "a" keeps only a key.
const WORD_THAT_KEEPS_A_KEY = 'a'

// A key and a tuning together hold fewer gaps than this, however they are written.
const MAX_GAPS_IN_BRACKETS = 8
const GAPS = new RegExp(`${GAP_IN_BRACKETS}+`, 'g')

function valuesInBrackets(content: string): EndingValues | null {
  const key = wholeKey(content)
  if (key) return { key, tuning: null }
  const tuning = wholeTuning(content)
  if (tuning !== null) return { key: null, tuning }

  let gaps = 0
  for (const gap of content.matchAll(GAPS)) {
    gaps += 1
    if (gaps > MAX_GAPS_IN_BRACKETS) return null
    const left = content.slice(0, gap.index)
    const right = content.slice(gap.index + gap[0].length)
    const keyFirst = { key: wholeKey(left), tuning: wholeTuning(right) }
    if (keyFirst.key && keyFirst.tuning !== null) return keyFirst
    const tuningFirst = { key: wholeKey(right), tuning: wholeTuning(left) }
    if (tuningFirst.key && tuningFirst.tuning !== null) return tuningFirst
  }
  return null
}

function wordBefore(text: string, index: number): string {
  return lowerAscii(lastWords(text.slice(0, index), 1)[0]?.word ?? '')
}

/** The key or tuning that ends the title, in brackets or bare. */
function endingOf(title: string): Ending | null {
  const opening = openingOfLastBracket(title)
  if (opening >= 0) {
    const content = title.slice(opening + 1, -1).trim()
    const values = valuesInBrackets(content)
    if (!values) return null
    return { ...values, start: opening, isTuningLetters: wholeTuningLetters(content) !== null }
  }

  const lastWord = lastWords(title, 1)[0]
  if (lastWord && lastWord.start > 0) {
    const tuning = wholeTuningLetters(lastWord.word)
    if (tuning !== null) {
      if (WORDS_THAT_KEEP_AN_ENDING.has(wordBefore(title, lastWord.start))) return null
      return { key: null, tuning, start: lastWord.start, isTuningLetters: true }
    }
  }

  const key = keyAtEnd(title)
  if (!key) return null
  const before = wordBefore(title, key.start)
  if (before === WORD_THAT_KEEPS_A_KEY || WORDS_THAT_KEEP_AN_ENDING.has(before)) return null
  return { key, tuning: null, start: key.start, isTuningLetters: false }
}

/**
 * Take the key and the tuning off the end of a title. A title whose end can be read in more than
 * one way, such as "Cluck Old Hen G D", stays whole and gives neither.
 */
export function readEndings(title: string): TitleWithEndings {
  let rest = title
  let key: KeyAndModes | null = null
  let tuning: string | null = null

  let ending = endingOf(rest)
  while (ending) {
    const before = trimEndWhitespaceAndSeparators(rest.slice(0, ending.start))
    const isRepeated = (ending.key && key) || (ending.tuning !== null && tuning !== null)
    if (isRepeated || !hasLetterOrNumber(before)) break
    rest = before
    key ??= ending.key
    tuning ??= ending.tuning
    if (ending.isTuningLetters && ending.tuning !== null) {
      const unnamed = trimEndWhitespaceAndSeparators(removeTuningName(rest, ending.tuning))
      if (hasLetterOrNumber(unnamed)) rest = unnamed
    }
    ending = endingOf(rest)
  }

  if (ending || wholeKey(rest) || wholeTuningLetters(rest) !== null) {
    return { title, key: null, modes: [], tuning: null }
  }
  return { title: rest, key: key?.key ?? null, modes: key?.modes ?? [], tuning }
}

/** The key, tuning letters, or ending in brackets that starts at `from`. */
function endingAt(text: string, from: number): { end: number; inBrackets: boolean } | null {
  const closing = closingOfBracketAt(text, from)
  if (closing >= 0) {
    const isEnding = isEndingInBrackets(text.slice(from + 1, closing))
    return isEnding ? { end: closing + 1, inBrackets: true } : null
  }
  const end = Math.max(endOfTuningLettersAt(text, from), endOfKeyAt(text, from))
  return end >= 0 ? { end, inBrackets: false } : null
}

/** True when brackets that hold only this text are an ending, such as `A / AEAE`. */
export function isEndingInBrackets(content: string): boolean {
  return valuesInBrackets(content.trim()) !== null
}

/** True when the text holds one or more endings and nothing else. */
export function isOnlyEndings(text: string): boolean {
  let index = skipWhitespaceAndSeparators(text, 0)
  if (index === text.length) return false
  for (;;) {
    const ending = endingAt(text, index)
    if (!ending) return false
    index = skipWhitespaceAndSeparators(text, ending.end)
    if (index === text.length) return true
    if (index === ending.end) return false
  }
}

/**
 * The length of the endings that start the text and still belong to the title before it. The last
 * one is in brackets, or a separator sets it apart from the words after it. The text runs up to
 * the next link, or to the end of the line when `linkFollows` is false.
 */
export function leadingEndingsLength(text: string, linkFollows: boolean): number {
  let length = 0
  let index = skipWhitespaceAndSeparators(text, 0)
  while (index < text.length) {
    const ending = endingAt(text, index)
    if (!ending) break
    index = skipWhitespaceAndSeparators(text, ending.end)
    if (ending.inBrackets || hasSetApartSeparator(text, ending.end, index, linkFollows)) {
      length = ending.end
    }
    if (index === ending.end) break
  }
  return length
}

/** True when a separator from `start` to `end` has whitespace or a link directly after it. */
function hasSetApartSeparator(
  text: string,
  start: number,
  end: number,
  linkFollows: boolean,
): boolean {
  for (let index = start; index < end; index += 1) {
    if (!isSeparator(text[index])) continue
    if (index + 1 === text.length ? linkFollows : isWhitespace(text[index + 1])) return true
  }
  return false
}
