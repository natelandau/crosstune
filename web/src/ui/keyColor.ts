import { floorMod } from '../math'

/** Semitones above C for each note name. */
const NOTES = new Map([
  ['C', 0],
  ['D', 2],
  ['E', 4],
  ['F', 5],
  ['G', 7],
  ['A', 9],
  ['B', 11],
])

const ACCIDENTALS = new Map([
  ['', 0],
  ['#', 1],
  ['♯', 1],
  ['b', -1],
  ['♭', -1],
])

/**
 * The pitch class a stored key names, or null when the string is not one.
 *
 * The note is read from the first character and the accidental from the rest, so a leading `b`
 * is the note B while a trailing one is a flat. Mode lives in its own field, so anything past an
 * accidental (`Am`, `Dm7`) is not a key and gets no color rather than a guessed one. Lookups go
 * through a Map so an input such as `Bconstructor` cannot reach an inherited property.
 */
export function pitchClass(value: string): number | null {
  const text = value.trim()
  if (!text) return null
  const note = NOTES.get(text.slice(0, 1).toUpperCase())
  const accidental = ACCIDENTALS.get(text.slice(1))
  if (note === undefined || accidental === undefined) return null
  return floorMod(note + accidental, 12)
}

/** The parts of a key's colors, as the token files name them. */
export type KeyColorPart = 'background' | 'text' | 'selected-background' | 'selected-text'

/** A pitch class's color for `part` as a CSS value, so a key paints alike everywhere. */
export function keyColor(pitch: number, part: KeyColorPart): string {
  return `var(--key-${pitch}-${part})`
}

/** A key's resting background and text, so every unselected key shape paints alike. */
export interface KeyColors {
  background: string
  text: string
}

/** The resting colors for `pitch`, or the neutral field for text that names no pitch. */
export function restingKeyColors(pitch: number | null): KeyColors {
  return pitch === null
    ? { background: 'var(--field)', text: 'var(--text-primary)' }
    : { background: keyColor(pitch, 'background'), text: keyColor(pitch, 'text') }
}
