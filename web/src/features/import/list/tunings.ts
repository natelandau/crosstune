import { TUNINGS } from '../../../constants'
import { foldPhrase, isWhitespaceOrSeparator, lastWords, lowerAscii } from './characters'

interface KnownTuning {
  letters: string
  /** Every name the app gives these strings, folded. */
  names: Set<string>
}

const NAME_AND_LETTERS = /^(.+) \((.+)\)$/

// A tuning of three strings is only read in its exact case, because "Dad" is a word.
const MIN_STRINGS_IN_ANY_CASE = 4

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
    const [, name, letters = suggestion] = NAME_AND_LETTERS.exec(suggestion) ?? []
    const tuning = tunings.get(letters) ?? { letters, names: new Set<string>() }
    if (name !== undefined) tuning.names.add(foldPhrase(name))
    tunings.set(letters, tuning)
  }
  return tunings
}

const KNOWN_TUNINGS = readKnownTunings()

const TUNINGS_IN_ANY_CASE = new Map(
  [...KNOWN_TUNINGS.values()]
    .filter(({ letters }) => letters.replace('#', '').length >= MIN_STRINGS_IN_ANY_CASE)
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

/** Read a text that is a tuning as brackets can hold it: letters, a name, or a name and letters. */
export function wholeTuning(text: string): string | null {
  const letters = wholeTuningLetters(text)
  if (letters !== null) return letters
  const named = UNAMBIGUOUS_NAMES.get(foldPhrase(text))
  if (named) return named.letters

  const last = text.at(-1)
  const opening = last === ')' ? text.lastIndexOf('(') : last === ']' ? text.lastIndexOf('[') : -1
  const start = opening >= 0 ? opening : (lastWords(text, 1)[0]?.start ?? 0)
  const tuning = knownTuning(opening >= 0 ? text.slice(opening + 1, -1).trim() : text.slice(start))
  return tuning?.names.has(foldPhrase(text.slice(0, start))) ? tuning.letters : null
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
