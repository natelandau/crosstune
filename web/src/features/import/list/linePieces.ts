import { isWhitespaceOrSeparator, trimWhitespaceAndSeparators } from './characters'
import { isOnlyEndings, leadingEndingsLength } from './endings'
import { textOf, type LineCharacter } from './lineCharacters'
import { isLabelText } from './links'

/** A title or a link on a line, in order. A Markdown link is both. */
interface LinePart {
  kind: 'title' | 'address' | 'markdownLink'
  start: number
  end: number
}

const OPENING_BRACKETS: ReadonlySet<string> = new Set('([<')
const CLOSING_BRACKETS: ReadonlySet<string> = new Set(')]>')

const JOINER_WORDS: ReadonlySet<string> = new Set(['and', 'or', 'into', 'then'])
const JOINER_SIGNS: ReadonlySet<string> = new Set(['&', '+', '>', '->', '→'])
const LONGEST_JOINER = 4

const isLinked = (character: LineCharacter | undefined) =>
  character !== undefined && (character.address !== null || character.markdownLink !== null)

const isJoiner = (text: string) => JOINER_WORDS.has(text) || JOINER_SIGNS.has(text)

/** True when the text holds only words and signs that join two titles, such as "and". */
function isOnlyJoiners(text: string): boolean {
  return text.split(/[\s|,;:/\-–—·•&+]+/).every((word) => word === '' || isJoiner(word))
}

function isTitleText(text: string): boolean {
  const trimmed = trimWhitespaceAndSeparators(text)
  return !isLabelText(trimmed) && !isOnlyEndings(trimmed) && !isOnlyJoiners(trimmed)
}

function cutAt(line: readonly LineCharacter[], cuts: readonly number[]): LineCharacter[][] {
  return [0, ...cuts].map((start, index) => line.slice(start, cuts[index]))
}

function cutBeforeMarkdownLinks(line: readonly LineCharacter[]): LineCharacter[][] {
  const cuts: number[] = []
  let current: LineCharacter['markdownLink'] = null
  line.forEach(({ markdownLink }, index) => {
    if (!markdownLink || markdownLink === current) return
    if (current) {
      const before = line[index - 1]
      const isInBracket =
        !isLinked(before) && (before?.character === '(' || before?.character === '[')
      cuts.push(isInBracket ? index - 1 : index)
    }
    current = markdownLink
  })
  return cutAt(line, cuts)
}

/** The titles and links of a piece in order, without the text that names no tune. */
function readParts(piece: readonly LineCharacter[]): LinePart[] {
  const parts: LinePart[] = []
  let afterMarkdownLink = false
  let start = 0
  while (start < piece.length) {
    const first = piece[start]
    let end = start + 1
    if (first?.markdownLink) {
      while (piece[end]?.markdownLink === first.markdownLink) end += 1
      parts.push({ kind: 'markdownLink', start, end })
      afterMarkdownLink = true
    } else if (first?.address) {
      parts.push({ kind: 'address', start, end })
    } else {
      while (end < piece.length && !isLinked(piece[end])) end += 1
      // Text from a linked title up to a label link is a note about that title.
      const isNote = afterMarkdownLink && piece[end]?.address?.isLabel === true
      if (!isNote && isTitleText(textOf(piece.slice(start, end)))) {
        parts.push({ kind: 'title', start, end })
      }
    }
    start = end
  }
  return parts
}

/** Where to cut after a link: its closing brackets and the endings after it stay with it. */
function cutAfterLink(piece: readonly LineCharacter[], linkEnd: number): number {
  let start = linkEnd
  while (!isLinked(piece[start]) && CLOSING_BRACKETS.has(piece[start]?.character ?? '')) start += 1
  let end = start
  while (end < piece.length && !isLinked(piece[end])) end += 1
  // An ending holds only single UTF-16 units, so its length also counts the characters.
  return start + leadingEndingsLength(textOf(piece.slice(start, end)), end < piece.length)
}

function cutBeforeLink(piece: readonly LineCharacter[], linkStart: number): number {
  let start = linkStart
  while (
    start > 0 &&
    !isLinked(piece[start - 1]) &&
    OPENING_BRACKETS.has(piece[start - 1]?.character ?? '')
  ) {
    start -= 1
  }
  return start
}

/** Cut a piece where one title with its own address ends and the next one starts. */
function cutBetweenTitles(piece: readonly LineCharacter[]): LineCharacter[][] {
  const parts = readParts(piece)
  const cuts: number[] = []
  if (parts[0]?.kind === 'address') {
    const lastTitle = parts.findLastIndex(({ kind }) => kind !== 'address')
    parts.forEach(({ kind, start }, index) => {
      const followsTitle = index > 0 && parts[index - 1]?.kind !== 'address'
      const startsTitle = kind === 'markdownLink' || (kind === 'address' && index < lastTitle)
      if (followsTitle && startsTitle) cuts.push(cutBeforeLink(piece, start))
    })
  } else {
    const lastLink = parts.findLastIndex(({ kind }) => kind !== 'title')
    parts.forEach(({ kind }, index) => {
      const link = parts[index - 1]
      if (!link || link.kind === 'title') return
      if (kind === 'markdownLink' || (kind === 'title' && index < lastLink)) {
        cuts.push(cutAfterLink(piece, link.end))
      }
    })
  }
  return cutAt(piece, cuts)
}

/** True when the `>` at `index` closes a `<` directly before an address. */
function closesAddress(piece: readonly LineCharacter[], index: number): boolean {
  return (
    piece[index]?.character === '>' &&
    Boolean(piece[index - 1]?.address) &&
    piece[index - 2]?.character === '<'
  )
}

/** The length of a joiner that ends at `end` or starts at `start`, or 0. */
function joinerLength(
  piece: readonly LineCharacter[],
  start: number,
  end: number,
  side: 'start' | 'end',
): number {
  const isBoundary = (index: number) =>
    index < start ||
    index >= end ||
    isLinked(piece[index]) ||
    isWhitespaceOrSeparator(piece[index]?.character)

  for (let length = Math.min(LONGEST_JOINER, end - start); length > 0; length -= 1) {
    const from = side === 'start' ? start : end - length
    const joiner = piece.slice(from, from + length)
    if (joiner.some(isLinked) || !isJoiner(textOf(joiner))) continue
    if (!isBoundary(from - 1) || !isBoundary(from + length)) continue
    if (closesAddress(piece, from)) continue
    return length
  }
  return 0
}

const isRemovedAtEnd = (character: LineCharacter | undefined) =>
  !isLinked(character) && isWhitespaceOrSeparator(character?.character)

const isRemovedAtStart = (character: LineCharacter | undefined) =>
  isRemovedAtEnd(character) ||
  (!isLinked(character) && ['.', '!', '?'].includes(character?.character ?? ''))

/** Remove what only joins two titles from the sides of a piece where the line was cut. */
function cleanCuts(
  piece: readonly LineCharacter[],
  isCutBefore: boolean,
  isCutAfter: boolean,
): LineCharacter[] {
  let start = 0
  let end = piece.length
  while (isCutAfter && start < end) {
    const length = isRemovedAtEnd(piece[end - 1]) ? 1 : joinerLength(piece, start, end, 'end')
    if (length === 0) break
    end -= length
  }
  while (isCutBefore && start < end) {
    const length = isRemovedAtStart(piece[start]) ? 1 : joinerLength(piece, start, end, 'start')
    if (length === 0) break
    start += length
  }
  return piece.slice(start, end)
}

/** Cut a line into pieces, one for each title that has an address of its own. */
export function cutIntoPieces(line: readonly LineCharacter[]): LineCharacter[][] {
  const pieces = cutBeforeMarkdownLinks(line).flatMap(cutBetweenTitles)
  return pieces.map((piece, index) => cleanCuts(piece, index > 0, index < pieces.length - 1))
}
