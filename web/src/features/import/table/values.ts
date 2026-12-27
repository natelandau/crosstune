import {
  TIME_SIGNATURES,
  TUNE_LIMITS,
  type Mode,
  type TimeSignature,
  type TuneStatus,
} from '../../../api/vocabulary'
import { foldPhrase, lowerAscii } from '../list/characters'
import { MARKED_STATUS_HEADINGS, STATUS_HEADINGS } from '../list/headings'
import { MODE_SPELLINGS, wholeKey, type KeyAndModes } from '../list/keys'
import { wholeTuningLetters } from '../list/tunings'

const STATUSES_BY_NAME = new Map([...STATUS_HEADINGS, ...MARKED_STATUS_HEADINGS])
const MODES_BY_SPELLING = new Map(Object.entries(MODE_SPELLINGS))

const MODE_SEPARATOR = /[,;/&]/
const PART_LETTERS = 'abcd'
const PART_AND_MODE = /^([a-d])\s*:\s*(.*)$/
const TIME_SIGNATURE = /^(\d+)\s*\/\s*(\d+)$/

export function readStatus(text: string): TuneStatus | null {
  return STATUSES_BY_NAME.get(foldPhrase(text).replaceAll('’', "'")) ?? null
}

export function readKey(text: string): KeyAndModes | null {
  return wholeKey(text, 'heading')
}

function readMode(word: string): Mode | undefined {
  // One letter is a mode only directly after a key, as in "Am".
  return word.length > 1 ? MODES_BY_SPELLING.get(word) : undefined
}

/**
 * Read one mode word for each part of the tune, or return null when any other text is there.
 * Every word can have the letter of its part before it, as in `A: Mixolydian; B: Other`.
 */
export function readModes(text: string): Mode[] | null {
  const words = text.split(MODE_SEPARATOR).map((word) => lowerAscii(word.trim()))
  if (words.length > TUNE_LIMITS.modes) return null
  const namesParts = PART_AND_MODE.test(words[0] ?? '')
  const modes = words.flatMap((word, index) => {
    if (!namesParts) return readMode(word) ?? []
    const [, letter, name = ''] = PART_AND_MODE.exec(word) ?? []
    if (letter !== PART_LETTERS[index]) return []
    return name === 'other' ? 'other' : (readMode(name) ?? [])
  })
  return modes.length === words.length ? modes : null
}

export function readTimeSignature(text: string): TimeSignature | null {
  const [, beats, unit] = TIME_SIGNATURE.exec(text) ?? []
  return TIME_SIGNATURES.find((signature) => signature === `${beats}/${unit}`) ?? null
}

/** True for the letters of any suggested tuning, also with whitespace or "-" anywhere around them. */
export function isTuningInLetters(text: string): boolean {
  return wholeTuningLetters(text.replace(/[\s-]+/g, '')) !== null
}
