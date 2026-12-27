import type { Mode } from '../../../api/vocabulary'
import { ALL_KEYS } from '../../../constants'
import { lastWords, lowerAscii, SEPARATOR_CHARACTERS } from './characters'

export interface KeyAndModes {
  key: string
  modes: Mode[]
}

/** In a title only a capital letter is a key. A heading has no other words, so any case is one. */
export type KeyCase = 'title' | 'heading'

export const MODE_SPELLINGS: Readonly<Record<string, Mode>> = {
  major: 'major',
  maj: 'major',
  minor: 'minor',
  min: 'minor',
  m: 'minor',
  mixolydian: 'mixolydian',
  mixo: 'mixolydian',
  mix: 'mixolydian',
  dorian: 'dorian',
  dor: 'dorian',
  modal: 'modal',
}

const SIGN_SPELLINGS: Readonly<Record<string, string>> = {
  '#': '#',
  '♯': '#',
  sharp: '#',
  b: 'b',
  '♭': 'b',
  flat: 'b',
}

const KEYS: ReadonlySet<string> = new Set(ALL_KEYS)

// A key has at most three words, such as "B flat minor".
const KEY_WORDS = 3

const KEY_PATTERN =
  '(?<letter>[A-G])(?:' +
  '(?<attachedSign>[#♯b♭])?(?<attachedMode>maj|min|m)|' +
  '(?:(?<sign>[#♯b♭])|(?:\\s+|-)(?<signWord>sharp|flat))?' +
  '(?:(?:\\s+|-)(?<mode>major|maj|minor|min|mixolydian|mixo|mix|dorian|dor|modal))?)'

// With no `u` flag, `i` never matches a letter outside ASCII to one inside it.
const WHOLE_KEY = new RegExp(`^${KEY_PATTERN}$`, 'i')
const KEY_BEFORE_BREAK = `${KEY_PATTERN}(?=[\\s${SEPARATOR_CHARACTERS}]|$)`

const isLowercase = (text: string) => text === text.toLowerCase()

function keyFromMatch(match: RegExpExecArray, keyCase: KeyCase): KeyAndModes | null {
  const { letter = '', attachedSign, attachedMode, sign, signWord, mode } = match.groups ?? {}
  const signCharacter = attachedSign ?? sign ?? ''
  if (keyCase === 'title') {
    const attached = signCharacter + (attachedMode ?? '')
    if (isLowercase(letter) || !isLowercase(attached)) return null
  }

  const signName = signWord === undefined ? signCharacter : lowerAscii(signWord)
  const key = letter.toUpperCase() + (SIGN_SPELLINGS[lowerAscii(signName)] ?? '')
  if (!KEYS.has(key)) return null
  const spelledMode = MODE_SPELLINGS[lowerAscii(attachedMode ?? mode ?? '')]
  return { key, modes: spelledMode === undefined ? [] : [spelledMode] }
}

/** Read a text that is a key and nothing else, such as `A`, `Bb mixo`, or `F sharp minor`. */
export function wholeKey(text: string, keyCase: KeyCase = 'title'): KeyAndModes | null {
  const match = WHOLE_KEY.exec(text)
  return match && keyFromMatch(match, keyCase)
}

/** Find a key that ends the text, with whitespace before it. */
export function keyAtEnd(text: string): (KeyAndModes & { start: number }) | null {
  for (const { start } of lastWords(text, KEY_WORDS)) {
    if (start === 0) return null
    const key = wholeKey(text.slice(start))
    if (key) return { ...key, start }
  }
  return null
}

/** The end of the key that starts at `from`, or -1. Whitespace, a separator, or the end follows. */
export function endOfKeyAt(text: string, from: number): number {
  const pattern = new RegExp(KEY_BEFORE_BREAK, 'yi')
  pattern.lastIndex = from
  const match = pattern.exec(text)
  return match && keyFromMatch(match, 'title') ? pattern.lastIndex : -1
}
