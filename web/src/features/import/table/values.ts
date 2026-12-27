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

const MODE_SEPARATOR = /\s*[,;/&]\s*/
const TIME_SIGNATURE = /^(\d+)\s*\/\s*(\d+)$/
const STARTS_OR_ENDS_WITH_HYPHEN = /^-|-$/

export function readStatus(text: string): TuneStatus | null {
  return STATUSES_BY_NAME.get(foldPhrase(text).replaceAll('’', "'")) ?? null
}

export function readKey(text: string): KeyAndModes | null {
  return wholeKey(text, 'heading')
}

/** Read one mode word for each part of the tune, or return null when any other text is there. */
export function readModes(text: string): Mode[] | null {
  const modes: Mode[] = []
  for (const written of text.split(MODE_SEPARATOR)) {
    const word = lowerAscii(written)
    // One letter is a mode only directly after a key, as in "Am".
    const mode = word.length > 1 ? MODES_BY_SPELLING.get(word) : undefined
    if (!mode) return null
    modes.push(mode)
  }
  return modes.length <= TUNE_LIMITS.modes ? modes : null
}

export function readTimeSignature(text: string): TimeSignature | null {
  const [, beats, unit] = TIME_SIGNATURE.exec(text) ?? []
  return TIME_SIGNATURES.find((signature) => signature === `${beats}/${unit}`) ?? null
}

/** True for the letters of any suggested tuning, also with whitespace or "-" between them. */
export function isTuningInLetters(text: string): boolean {
  if (STARTS_OR_ENDS_WITH_HYPHEN.test(text)) return false
  return wholeTuningLetters(text.replace(/[\s-]+/g, '')) !== null
}
