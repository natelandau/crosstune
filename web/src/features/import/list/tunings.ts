import { INSTRUMENTS, type Instrument } from '../../../api/vocabulary'
import { TUNINGS } from '../../../constants'
import { foldPhrase, isWhitespaceOrSeparator, lastWords, lowerAscii } from './characters'

interface KnownTuning {
  letters: string
  /** Every name the app gives these strings, folded. */
  names: Set<string>
}

const NAME_AND_LETTERS = /^(.+) \((.+)\)$/

/** The strings of a tuning that the app suggests, and its folded name when it has one. */
function partsOfSuggestion(suggestion: string): { name: string | null; letters: string } {
  const [, name, letters = suggestion] = NAME_AND_LETTERS.exec(suggestion) ?? []
  return { name: name === undefined ? null : foldPhrase(name), letters }
}

// A tuning of three strings is only read in its exact case, because "Dad" is a word.
const MIN_STRINGS_IN_ANY_CASE = 4

function readsInAnyCase(letters: string): boolean {
  return letters.replace('#', '').length >= MIN_STRINGS_IN_ANY_CASE
}

// "Irish" names a genre more often than it names a tuning.
const NAMES_WITH_ANOTHER_MEANING: ReadonlySet<string> = new Set(['irish'])

// These names are also words in tune titles, so they stay in a title.
const NAMES_KEPT_IN_TITLES: ReadonlySet<string> = new Set([
  'calico',
  'dead man',
  'sawmill',
  'irish',
])

function readKnownTunings(): Map<string, KnownTuning> {
  const tunings = new Map<string, KnownTuning>()
  for (const suggestion of Object.values(TUNINGS).flat()) {
    const { name, letters } = partsOfSuggestion(suggestion)
    const tuning = tunings.get(letters) ?? { letters, names: new Set<string>() }
    if (name !== null) tuning.names.add(name)
    tunings.set(letters, tuning)
  }
  return tunings
}

const KNOWN_TUNINGS = readKnownTunings()

const TUNINGS_IN_ANY_CASE = new Map(
  [...KNOWN_TUNINGS.values()]
    .filter(({ letters }) => readsInAnyCase(letters))
    .map((tuning) => [lowerAscii(tuning.letters), tuning]),
)

const LONGEST_LETTERS = Math.max(...[...KNOWN_TUNINGS.keys()].map((letters) => letters.length))

/** The names that mean one tuning with no letters beside them. "Standard" and "Open G" do not. */
function readUnambiguousNames(): Map<string, KnownTuning> {
  const byName = new Map<string, KnownTuning>()
  const shared = new Set(NAMES_WITH_ANOTHER_MEANING)
  for (const tuning of KNOWN_TUNINGS.values()) {
    for (const name of tuning.names) {
      if (byName.has(name)) shared.add(name)
      byName.set(name, tuning)
    }
  }
  for (const name of shared) byName.delete(name)
  return byName
}

const UNAMBIGUOUS_NAMES = readUnambiguousNames()

function knownTuning(text: string): KnownTuning | undefined {
  if (text.length > LONGEST_LETTERS) return undefined
  const letters = text.replaceAll('♯', '#')
  return KNOWN_TUNINGS.get(letters) ?? TUNINGS_IN_ANY_CASE.get(lowerAscii(letters))
}

/** Read a text that is a tuning's letters and nothing else, spelled as the app spells them. */
export function wholeTuningLetters(text: string): string | null {
  return knownTuning(text)?.letters ?? null
}

/** What can stand between a key, a tuning's name, and a tuning's letters in brackets. */
export const GAP_IN_BRACKETS = String.raw`[\s,;/]`
const IS_GAP = new RegExp(`^${GAP_IN_BRACKETS}$`)

/** Read a text that is a tuning as brackets can hold it: letters, a name, or a name and letters. */
export function wholeTuning(text: string): string | null {
  const letters = wholeTuningLetters(text)
  if (letters !== null) return letters
  const named = UNAMBIGUOUS_NAMES.get(foldPhrase(text))
  if (named) return named.letters

  // The letters can have brackets of their own, and then no gap is needed before them.
  const last = text.at(-1)
  const opening = last === ')' ? text.lastIndexOf('(') : last === ']' ? text.lastIndexOf('[') : -1
  let start = opening >= 0 ? opening : text.length
  while (opening < 0 && start > 0 && !IS_GAP.test(text.charAt(start - 1))) start -= 1
  const tuning = knownTuning(opening >= 0 ? text.slice(opening + 1, -1).trim() : text.slice(start))
  if (!tuning) return null

  let nameEnd = start
  while (nameEnd > 0 && IS_GAP.test(text.charAt(nameEnd - 1))) nameEnd -= 1
  return tuning.names.has(foldPhrase(text.slice(0, nameEnd))) ? tuning.letters : null
}

/** The end of the tuning letters that start at `from`, or -1. */
export function endOfTuningLettersAt(text: string, from: number): number {
  let end = from
  while (end < text.length && !isWhitespaceOrSeparator(text[end])) {
    end += 1
    if (end - from > LONGEST_LETTERS) return -1
  }
  return wholeTuningLetters(text.slice(from, end)) === null ? -1 : end
}

/**
 * Remove a name of the tuning that ends the title, with whitespace before it: "Cluck Old Hen
 * Cross A" with `AEAE` is "Cluck Old Hen".
 */
export function removeTuningName(title: string, letters: string): string {
  const names = KNOWN_TUNINGS.get(letters)?.names
  if (!names) return title
  for (const { start } of lastWords(title, 2)) {
    const name = foldPhrase(title.slice(start))
    if (start > 0 && names.has(name) && !NAMES_KEPT_IN_TITLES.has(name))
      return title.slice(0, start)
  }
  return title
}

interface InstrumentTuning {
  /** The text a tune holds for this tuning, such as `Cross A (AEAE)`. */
  value: string
  name: string | null
  letters: string
}

const INSTRUMENT_TUNINGS = new Map(
  INSTRUMENTS.map((instrument) => [
    instrument,
    TUNINGS[instrument].map((value): InstrumentTuning => ({ value, ...partsOfSuggestion(value) })),
  ]),
)

/** Leave out what does not count in a tuning's letters: whitespace and "-", anywhere. */
function joinLetters(text: string): string {
  return text.replace(/[\s-]+/g, '').replaceAll('♯', '#')
}

/** True when the text is the letters, also with whitespace or "-" anywhere around them. */
function spellsLetters(text: string, letters: string): boolean {
  const joined = joinLetters(text)
  return (
    joined === letters || (readsInAnyCase(letters) && lowerAscii(joined) === lowerAscii(letters))
  )
}

/**
 * Read a text as a tuning of one instrument, by its letters, its name, or both, and give the
 * text a tune holds for it. "Standard" is a different tuning on a violin and on a guitar.
 */
export function tuningOfInstrument(text: string, instrument: Instrument): string | null {
  const plain = text
    .replace(/[()[\]]/g, ' ')
    .trim()
    .replace(/\s+/g, ' ')
  const folded = lowerAscii(plain)
  const tuning = INSTRUMENT_TUNINGS.get(instrument)?.find(
    ({ name, letters }) =>
      spellsLetters(plain, letters) ||
      (name !== null &&
        (folded === name ||
          (folded.startsWith(`${name} `) && spellsLetters(plain.slice(name.length + 1), letters)))),
  )
  return tuning?.value ?? null
}

/**
 * True when two texts give one tuning of the instrument, such as `Cross A (AEAE)` and `AEAE`. Two
 * texts that the app does not suggest for it are the same when their letters are.
 */
export function isSameTuning(a: string, b: string, instrument: Instrument): boolean {
  const known = tuningOfInstrument(a, instrument)
  return (
    known === tuningOfInstrument(b, instrument) &&
    (known !== null || spellsLetters(a, joinLetters(b)))
  )
}
