import type { TuneStatus } from '../../../api/vocabulary'
import { foldPhrase, isWhitespace } from './characters'
import { wholeKey, type KeyAndModes } from './keys'

export interface Heading {
  /** The number of `#` before a Markdown heading, or null for any other heading. */
  level: number | null
  /** At most one of the two is set. */
  status: TuneStatus | null
  key: KeyAndModes | null
}

export const STATUS_HEADINGS: ReadonlyMap<string, TuneStatus> = new Map([
  ['known', 'known'],
  ['known tunes', 'known'],
  ['learned', 'known'],
  ['learned tunes', 'known'],
  ['tunes i know', 'known'],
  ["tunes i've learned", 'known'],
  ['learning', 'learning'],
  ['currently learning', 'learning'],
  ['working on', 'learning'],
  ['currently working on', 'learning'],
  ["tunes i'm learning", 'learning'],
  ['tunes i am learning', 'learning'],
  ["tunes i'm working on", 'learning'],
  ['tunes i am working on', 'learning'],
  ['unknown', 'want_to_learn'],
  ['want to learn', 'want_to_learn'],
  ['want_to_learn', 'want_to_learn'],
  ['to learn', 'want_to_learn'],
  ['tunes to learn', 'want_to_learn'],
  ['i want to learn', 'want_to_learn'],
  ['tunes i want to learn', 'want_to_learn'],
])

// Without a `#` or a `:`, these are as likely to be tune titles.
export const MARKED_STATUS_HEADINGS: ReadonlyMap<string, TuneStatus> = new Map([
  ['know', 'known'],
  ['i know', 'known'],
  ['in progress', 'learning'],
])

const KEY_HEADING_START = /^(?:key of |tunes in |key ?: ?|key )/
const KEY_HEADING_END = ' tunes'

function readKeyHeading(phrase: string, isMarked: boolean): KeyAndModes | null {
  const start = KEY_HEADING_START.exec(phrase)?.[0]
  if (start !== undefined) return wholeKey(phrase.slice(start.length), 'heading')
  if (phrase.endsWith(KEY_HEADING_END)) {
    return wholeKey(phrase.slice(0, -KEY_HEADING_END.length), 'heading')
  }
  return isMarked ? wholeKey(phrase, 'heading') : null
}

/** Remove the `#` that can also end a Markdown heading, as in `## Key of G ##`. */
function removeClosingHashes(text: string): string {
  let end = text.length
  while (text[end - 1] === '#') end -= 1
  return end < text.length && isWhitespace(text[end - 1]) ? text.slice(0, end).trim() : text
}

/** Read a line's text as a heading, or return null when it is not one. */
export function readHeading(text: string): Heading | null {
  let level = 0
  while (text[level] === '#') level += 1

  let name = level > 0 ? removeClosingHashes(text.slice(level).trim()) : text
  const isMarked = level > 0 || name.endsWith(':')
  if (name.endsWith(':')) name = name.slice(0, -1)

  const phrase = foldPhrase(name).replaceAll('’', "'")
  const status =
    STATUS_HEADINGS.get(phrase) ?? (isMarked ? MARKED_STATUS_HEADINGS.get(phrase) : undefined)
  const key = status === undefined ? readKeyHeading(phrase, isMarked) : null
  if (!isMarked && status === undefined && !key) return null
  return { level: level > 0 ? level : null, status: status ?? null, key }
}

/** The headings that still apply after a new one, the outer one first. */
export function addHeading(inForce: readonly Heading[], heading: Heading): Heading[] {
  const { level, status, key } = heading
  const namesValue = status !== null || key !== null
  if (level !== null) {
    const outer = inForce.filter((other) => other.level !== null && other.level < level)
    return namesValue ? [...outer, heading] : outer
  }
  if (!namesValue) return []
  const sameKind = inForce.findIndex((other) =>
    status !== null ? other.status !== null : other.key !== null,
  )
  return [...(sameKind < 0 ? inForce : inForce.slice(0, sameKind)), heading]
}
