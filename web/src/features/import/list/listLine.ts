import { isSeparator, isWhitespace, isWhitespaceOrSeparator } from './characters'
import {
  addressCharacter,
  plainCharacters,
  textOf,
  type LineCharacter,
  type LineLink,
} from './lineCharacters'
import { readLinks } from './links'
import { removeMarks } from './marks'
import { leadingMarkersLength } from './markers'

export interface ListLine {
  /** The line with no marks or markers, and with each address as one character. */
  characters: LineCharacter[]
  /** The line's words, with the addresses taken out. */
  text: string
}

const CLOSING_FOR_OPENING: Readonly<Record<string, string>> = { '(': ')', '[': ']', '<': '>' }
const OPENS_BEFORE_ADDRESS: ReadonlySet<string> = new Set('([<')
const JOINS_WORD_BEFORE: ReadonlySet<string> = new Set('.!?)]>')

/** Give the lines of a list that are not blank, trimmed, so a reader can stop at a limit. */
export function* eachListLine(text: string): Generator<string> {
  for (const [line] of text.matchAll(/[^\r\n]+/g)) {
    const trimmed = line.trim()
    if (trimmed !== '') yield trimmed
  }
}

/** The lines of a list that are not blank, trimmed. */
export function listLines(text: string): string[] {
  return [...eachListLine(text)]
}

export function trimCharacters(characters: readonly LineCharacter[]): LineCharacter[] {
  let start = 0
  let end = characters.length
  while (start < end && isWhitespace(characters[start]?.character)) start += 1
  while (end > start && isWhitespace(characters[end - 1]?.character)) end -= 1
  return characters.slice(start, end)
}

/**
 * Remove the list markers that start the line. A Markdown link can lose its whole text this way, as
 * in `[1](...). Lost Girl`. Its address is then kept at the start of the line.
 */
function removeLeadingMarkers(line: readonly LineCharacter[]): LineCharacter[] {
  // Every marker is made of single UTF-16 units, so this length also counts the characters.
  const length = leadingMarkersLength(textOf(line))
  const rest = line.slice(length)
  const linksInRest = new Set(rest.map(({ markdownLink }) => markdownLink))
  const linksWithNoText = new Set<LineLink>()
  for (const { markdownLink } of line.slice(0, length)) {
    if (markdownLink && !linksInRest.has(markdownLink)) linksWithNoText.add(markdownLink)
  }
  return [...Array.from(linksWithNoText, (link) => addressCharacter(link)), ...rest]
}

/**
 * Take the addresses out of a line, with the brackets around them and all but one of the
 * separators beside them, so the words left read as if no address was there.
 */
export function withoutAddresses(line: readonly LineCharacter[]): string {
  const kept: LineCharacter[] = []

  /** Take the whitespace and separators off the end of what is kept. */
  const takeRunBefore = (): LineCharacter[] => {
    let start = kept.length
    while (start > 0 && isWhitespaceOrSeparator(kept[start - 1]?.character)) start -= 1
    return kept.splice(start)
  }

  let index = 0
  while (index < line.length) {
    const current = line[index]
    index += 1
    if (!current) break
    if (!current.address) {
      kept.push(current)
      continue
    }

    let runBefore = takeRunBefore()
    let runAfter: LineCharacter[]
    for (;;) {
      const runStart = index
      while (isWhitespaceOrSeparator(line[index]?.character)) index += 1
      runAfter = line.slice(runStart, index)

      const following = line[index]
      const opening = kept.at(-1)?.character ?? ''
      if (following?.address) {
        index += 1
      } else if (following && CLOSING_FOR_OPENING[opening] === following.character) {
        kept.pop()
        index += 1
        runBefore = takeRunBefore()
      } else {
        break
      }
    }

    const left = kept.at(-1)?.character
    const right = line[index]?.character
    if (left === undefined || right === undefined) continue
    if (OPENS_BEFORE_ADDRESS.has(left) || JOINS_WORD_BEFORE.has(right)) continue
    const separated = [runAfter, runBefore].find((run) =>
      run.some(({ character }) => isSeparator(character)),
    )
    for (const character of separated ?? plainCharacters(' ')) kept.push(character)
  }
  return textOf(kept).trim()
}

/** Read one trimmed line of a list: set its addresses aside, then remove its marks and markers. */
export function readListLine(line: string): ListLine {
  const characters = removeLeadingMarkers(trimCharacters(removeMarks(readLinks(line))))
  return { characters, text: withoutAddresses(characters) }
}
