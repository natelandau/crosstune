import { hasWordCharacter, isWhitespace, lowerAscii, openingOfLastBracket } from './list/characters'

const DASHES: ReadonlySet<string> = new Set('-–—')

// Each is matched against text in lowercase. With the `i` and `u` flags together, "ſ" is an "s".
const NOTE_TEXTS = [
  /(?:^|[^\p{L}\p{N}\p{M}])remaster(?:ed)?(?![\p{L}\p{N}\p{M}])/u,
  /^live$/,
  /^live\s+(?:at|from|in|on|recording|session|version|[0-9]{4})(?![\p{L}\p{N}\p{M}])/u,
  /^(?:feat\.?|ft\.?|featuring)\s+\S/,
]

function isNote(text: string): boolean {
  const lowercase = lowerAscii(text.trim())
  return NOTE_TEXTS.some((note) => note.test(lowercase))
}

/** The index of the last dash with whitespace on both sides, or -1. */
function lastSpacedDash(title: string): number {
  for (let index = title.length - 2; index > 0; index -= 1) {
    const isDash = DASHES.has(title.charAt(index))
    if (isDash && isWhitespace(title[index - 1]) && isWhitespace(title[index + 1])) return index
  }
  return -1
}

/** The title before the note that ends it, or null when no note does. */
function withoutLastNote(title: string): string | null {
  const bracket = openingOfLastBracket(title)
  if (bracket >= 0 && isNote(title.slice(bracket + 1, -1))) {
    const rest = title.slice(0, bracket).trim()
    if (hasWordCharacter(rest)) return rest
  }
  const dash = lastSpacedDash(title)
  if (dash >= 0 && isNote(title.slice(dash + 1))) {
    const rest = title.slice(0, dash).trim()
    if (hasWordCharacter(rest)) return rest
  }
  return null
}

/**
 * Remove what a music service adds to the end of a track's title, such as "(Remastered 2015)" or
 * "- Live", so the title that is left names the tune.
 */
export function cleanTrackTitle(title: string): string {
  let rest = title.trim()
  for (let next = withoutLastNote(rest); next !== null; next = withoutLastNote(rest)) rest = next
  return rest
}
